import Foundation
import CryptoKit

struct PiModel:Codable,Hashable,Sendable {
    let provider,id:String
    init?(_ object:Any?) {
        guard let row = object as? [String:Any],let name = row["provider"] as? String,
              let model = row["id"] as? String else {return nil}
        let valid = CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-.:/+")
        guard [name,model].allSatisfy({!$0.isEmpty && $0.utf8.count <= 200 && !$0.hasPrefix("-") && $0.unicodeScalars.allSatisfy(valid.contains)}) else {return nil}
        provider = name
        id = model
    }
    var title:String {provider+" / "+id}
}

struct PiInspection:Codable,Sendable {
    let model:PiModel
    let listed:Bool
    var summary:String {
        "起動モデル · "+model.title+"\n"+(listed
            ? "Pi の利用可能な一覧にあります。API への接続は未確認です。"
            : "Pi の利用可能な一覧にありません。接続先でプロバイダーの設定とログイン状態を確認してください。")
    }
}

enum PiSelection:Sendable {
    case standard, catalog, diagnostic, selected(PiModel), inspect(PiModel?)
    var arguments:[String] {
        switch self {
        case .selected(let model),.inspect(.some(let model)):return ["--provider",model.provider,"--model",model.id]
        default:return []
        }
    }
}

extension Harness {
    func piArguments(host:String?,cwd:String,previous:HarnessLink?) throws -> [String] {
        var args = ["--mode","rpc","--no-extensions","--no-skills","--no-tools"]
        if let previous {
            guard previous.host == host,previous.cwd.utf8.elementsEqual(cwd.utf8),UUID(uuidString:previous.thread) != nil else {
                throw Failure("Pi の保存先を確認できません。")
            }
            args += ["--session",previous.thread]
        } else if host == nil {args.append("--no-session")}
        return args
    }
}

// Before Pi returns an entry ID, bind the exact outgoing text to the
// previous leaf. Never store the expanded prompt in the recovery record.
enum PiRecovery {
    static func marker(_ text:String,after:String?) -> String {
        "pending:"+(after ?? "")+":"+Data(SHA256.hash(data:Data(text.utf8))).base64EncodedString()
    }
    static func answer(_ data:[String:Any],leaf:String,expected:String) throws -> String {
        let unknown = Failure("Pi の質問と完了済みの回答を照合できません。質問は再送していません。")
        guard let rows = data["entries"] as? [[String:Any]],rows.count >= 2,
              let last = rows.last,last["id"] as? String == leaf,last["type"] as? String == "message",
              let message = last["message"] as? [String:Any],message["role"] as? String == "assistant",
              message["stopReason"] as? String == "stop",let parts = message["content"] as? [[String:Any]]
        else {throw unknown}
        let ids = rows.compactMap{$0["id"] as? String}
        guard ids.count == rows.count,Set(ids).count == ids.count,!ids.contains("") else {throw unknown}
        let question = rows[rows.count-2]
        guard last["parentId"] as? String == ids[ids.count-2],question["type"] as? String == "message",
              let user = question["message"] as? [String:Any],user["role"] as? String == "user" else {throw unknown}
        if expected.hasPrefix("pending:") {
            let text:String
            if let plain = user["content"] as? String {text = plain}
            else if let blocks = user["content"] as? [[String:Any]],blocks.count == 1,
                    blocks[0]["type"] as? String == "text",let plain = blocks[0]["text"] as? String {text = plain}
            else {throw unknown}
            let previous = expected.split(separator:":",omittingEmptySubsequences:false)
            guard previous.count == 3,expected == marker(text,after:String(previous[1])) else {throw unknown}
            if previous[1].isEmpty {
                guard rows.dropLast(2).allSatisfy({["model_change","thinking_level_change"].contains($0["type"] as? String ?? "")}) else {throw unknown}
            } else {
                guard rows.count >= 3,ids[ids.count-3] == String(previous[1]),
                      question["parentId"] as? String == String(previous[1]) else {throw unknown}
            }
        } else if expected != leaf {throw unknown}
        let result = parts.filter{$0["type"] as? String == "text"}.compactMap{$0["text"] as? String}.joined()
        guard !result.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {throw unknown}
        return result
    }
}

struct AgentProtocol {
    private enum PiPhase {case initial, checking, running, saving}
    var selection:PiSelection = .standard
    private var inspecting:PiModel?
    private var piPhase = PiPhase.initial
    let agent: Harness
    let cwd: String
    let prompt: String?
    private(set) var thread = ""
    private(set) var answer = ""
    private(set) var done = false
    private(set) var log = ExecutionLog()
    private var started = false
    private var finalText = ""
    let editing:Bool
    let remote:Bool
    var requireReadOnly = false
    let editFolder:RemoteFolder?
    var saveHost:String?
    var previous:HarnessLink?
    private(set) var turn = ""
    private var piMarker:String?

    var recovery:HarnessLink?
    private var savedTurn = false
    private var savedUsage:ExecutionLog.Usage?
    private var savedCommands:[ExecutionLog.Receipt] = []
    private var checkedRevision = 0

    mutating func checkpointTurn(_ ledger:RunLedger?) throws {
        if let ledger,recovery == nil,log.revision != checkedRevision {
            let commands = log.receipts
            if commands != savedCommands || log.usage != savedUsage {
                try ledger.checkpointCommands(commands,usage:log.usage)
                savedUsage = log.usage
                savedCommands = commands
            }
            checkedRevision = log.revision
        }
        if agent == .pi,piMarker == nil,piPhase == .running,let saveHost,let prompt {
            guard let ledger,!thread.isEmpty else {throw Failure("Pi の送信先を保存できません。")}
            let marker = PiRecovery.marker(prompt,after:previous?.turn)
            try ledger.bind(HarnessLink(host:saveHost,cwd:cwd,thread:thread,turn:marker),agent:.pi)
            piMarker = marker
        }
        guard agent == .codex,let saveHost,!turn.isEmpty,!savedTurn else {return}
        guard let ledger,!thread.isEmpty else {throw Failure("実行 ID を保存できません。")}
        try ledger.bind(HarnessLink(host:saveHost,cwd:cwd,thread:thread,turn:turn))
        savedTurn = true
    }

    func saveLink(_ ledger:RunLedger?) throws {
        if savedTurn {return}
        guard let saveHost else {return}
        guard let ledger,done,!turn.isEmpty,!thread.isEmpty else {throw Failure("会話の完了を確認できません。")}
        if let piMarker {
            try ledger.completePi(marker:piMarker,leaf:turn)
        } else {
            try ledger.bind(HarnessLink(host:saveHost,cwd:cwd,thread:thread,turn:turn),agent:agent)
        }
    }
    private var proposals:[String:EditReview] = [:]
    private var consumed:Set<String> = []
    private(set) var pending:EditReview?
    private var requestID:Any?
    // Codex can persist /private/var/... even when thread/start echoed /var/...
    private func matchesWorkspace(_ value:Any?) -> Bool {
        guard let path = value as? String else {return false}
        if path.utf8.elementsEqual(cwd.utf8) {return true}
        guard !remote else {return false}
        for alias in ["/var","/tmp"] {
            let short = path.hasPrefix("/private/") ? cwd : path
            let long = short == cwd ? path : cwd
            guard short == alias || short.hasPrefix(alias + "/"),
                  long.utf8.elementsEqual(("/private" + short).utf8),
                  !short.split(separator:"/").contains("..") else {continue}
            return (try? FileManager.default.destinationOfSymbolicLink(atPath:alias)) == "private" + alias
        }
        return false
    }

    init(_ agent: Harness, cwd:String, prompt:String?, editing:Bool = false,remote:Bool = false,editFolder:RemoteFolder? = nil) {
        self.editFolder = remote ? editFolder:nil
        self.remote = remote
        self.editing = editing && agent == .codex && (!remote || editFolder?.path == cwd)
        self.agent = agent
        self.cwd = cwd
        self.prompt = prompt
    }
    var dispatch:AgentChannel.Dispatch {
        .init(thread:thread,host:saveHost,marker:piMarker,previous:previous?.turn,editing:editing)
    }
    mutating func restore(_ info:AgentChannel.Dispatch,existing:HarnessLink?)throws {
        guard info.editing==editing,info.host==nil || info.host==TaktLocal.identity,
              existing==nil || (existing?.thread==info.thread && existing?.host==info.host && existing?.cwd==cwd)
        else {throw Failure("実行の保存先が変わりました。")}
        thread=info.thread
        started=true
        saveHost=info.host
        if agent == .pi {
            piPhase = .running
            piMarker=info.marker
            if info.host != nil {
                guard let marker=piMarker,marker==existing?.turn else {throw Failure("Pi の送信を照合できません。")}
                if let old=info.previous {previous=HarnessLink(host:info.host!,cwd:cwd,thread:thread,turn:old)}
            }
        } else if let existing {
            turn=existing.turn
            savedTurn=true
        }
    }
    mutating func skipDeliveredApproval() {pending=nil;requestID=nil}
    private func encode(_ object:[String:Any]) throws -> String {
        String(decoding:try JSONSerialization.data(withJSONObject:object),as:UTF8.self)
    }
    mutating func resolve(_ id:UUID,allow:Bool,ledger:RunLedger? = nil,read:EditReview.ReadRemote = {_,_ in throw Failure("リモート未接続")}) throws -> String {
        guard let review = pending,review.id == id,let rpc = requestID else {throw Failure("承認対象が変わりました。")}
        pending = nil
        requestID = nil
        let accept = allow && review.thread == thread && review.turn == turn && review.unchanged(read:read)
        try ledger?.decide(review,decision:accept ? .accept : allow ? .recheckFailed : .decline)
        return try encode(["id":rpc,"result":["decision":accept ? "accept":"decline"]])
    }
    func nextInstruction(_ ledger:RunLedger?) throws -> [String] {
        guard !done,log.accepted,pending == nil,prompt != nil,recovery == nil,
              let ledger,let item = ledger.instruction,item.state == .waiting else {return []}
        let frame:String
        switch agent {
        case .codex:
            guard !turn.isEmpty,!thread.isEmpty else {return []}
            frame = try encode(["id":item.id,"method":"turn/steer","params":[
                "threadId":thread,"expectedTurnId":turn,"input":[["type":"text","text":item.body]]]])
        case .pi:
            guard piPhase == .running else {return []}
            frame = try encode(["id":item.id,"type":"steer","message":item.body])
        }
        // Cancellation may win while encoding. Never publish a frame twice.
        do {try ledger.transition(item,to:.dispatching)}
        catch {if ledger.instruction != item {return []};throw error}
        return [frame]
    }
    mutating func receive(_ line:Data,ledger:RunLedger? = nil,read:EditReview.ReadRemote = {_,_ in throw Failure("リモート未接続")}) throws -> [String] {
        guard !done, let json = try JSONSerialization.jsonObject(with:line) as? [String:Any] else {return []}
        if let ledger,let item = ledger.instruction,item.state == .dispatching,
           json["id"] as? String == item.id,json["method"] == nil {
            let status:Instruction.State
            if agent == .codex {
                let result = json["result"] as? [String:Any]
                status = json["error"] != nil ? .rejected :
                    (result?["turnId"] as? String == turn ? .accepted:.unknown)
            } else {
                guard json["type"] as? String == "response",json["command"] as? String == "steer" else {return []}
                let data = json["data"] as? [String:Any]
                status = json["success"] as? Bool == false ? .rejected :
                    (json["success"] as? Bool == true && data?["disposition"] as? String == "queued" ? .accepted:.unknown)
            }
            try ledger.transition(item,to:status)
            return []
        }
        if agent == .pi {
            if started {log.pi(json)}
            if piPhase == .running {
                switch json["type"] as? String {
                case "response" where json["id"] as? String == "question" && json["command"] as? String == "prompt" && json["success"] as? Bool == true:
                    log.acknowledge()
                case "agent_start","message_update":log.acknowledge()
                default:break
                }
            }
            if json["success"] as? Bool == false {throw Failure("Pi が要求を拒否しました。モデル設定を確認してください。")}
            switch json["type"] as? String {
            case "response" where json["id"] as? String == "takt" && !started:
                _ = try agent.check(line)
                if let recovery {
                    guard recovery.cwd.utf8.elementsEqual(cwd.utf8),prompt == nil,saveHost == nil,previous == nil,
                          let data = json["data"] as? [String:Any],data["sessionId"] as? String == recovery.thread,
                          data["sessionFile"] is String,data["isStreaming"] as? Bool == false,
                          data["pendingMessageCount"] as? Int == 0 else {throw Failure("Pi の会話を確認できません。")}
                    started = true
                    return [try encode(["id":"recover","type":"get_entries"])]
                }
                switch selection {
                case .inspect(let expected):
                    guard prompt == nil,saveHost == nil,previous == nil,
                          let data = json["data"] as? [String:Any],let actual = PiModel(data["model"]) else {
                        throw Failure("Pi の起動モデルを確認できません。プロバイダーとモデルの設定を確認してください。")
                    }
                    guard expected == nil || expected == actual else {
                        throw Failure("Pi の起動モデルが指定と異なります。")
                    }
                    inspecting = actual
                    fallthrough
                case .diagnostic,.catalog:
                    if case .diagnostic = selection {
                        guard previous == nil else {throw Failure("既存の会話では診断できません。")}
                        inspecting = PiModel((json["data"] as? [String:Any])?["model"])
                    }
                    guard prompt == nil,saveHost == nil else {throw Failure("一覧取得に質問を添付できません。")}
                    started = true
                    return [try encode(["id":"models","type":"get_available_models"])]
                case .selected(let expected):
                    guard let data = json["data"] as? [String:Any],PiModel(data["model"]) == expected else {
                        throw Failure("Pi の実行モデルが選択と異なるため、送信を停止しました。")
                    }
                case .standard:break
                }
                guard let prompt else {done = true;return []}
                if saveHost != nil {
                    guard let data = json["data"] as? [String:Any],let id = data["sessionId"] as? String,
                          UUID(uuidString:id) != nil,data["sessionFile"] is String,
                          data["isStreaming"] as? Bool == false,data["pendingMessageCount"] as? Int == 0
                    else {throw Failure("Pi の保存状態を確認できません。")}
                    thread = id
                    if let previous {
                        guard id == previous.thread else {throw Failure("Pi の会話 ID が異なります。")}
                        piPhase = .checking
                        started = true
                        return [try encode(["id":"check","type":"get_entries","since":previous.turn])]
                    }
                    guard data["messageCount"] as? Int == 0 else {throw Failure("Pi に既存の会話があります。")}
                }
                started = true
                piPhase = .running
                return [try encode(["id":"question","type":"prompt","message":prompt])]
            case "response" where json["id"] as? String == "models":
                guard started,json["command"] as? String == "get_available_models",
                      json["success"] as? Bool == true,let data = json["data"] as? [String:Any],
                      let rows = data["models"] as? [[String:Any]] else {throw Failure("Pi のモデル一覧を取得できません。")}
                let options = Set(rows.compactMap(PiModel.init)).sorted{$0.title < $1.title}
                switch selection {
                case .diagnostic:
                    answer = Rex.piReport(startup:inspecting,models:options,skipped:rows.filter{PiModel($0) == nil}.count)
                case .catalog:
                    answer = String(decoding:try JSONEncoder().encode(options),as:UTF8.self)
                case .inspect:
                    guard let inspecting else {throw Failure("Pi の起動モデルが未確認です。")}
                    let report = PiInspection(model:inspecting,listed:options.contains(inspecting))
                    answer = String(decoding:try JSONEncoder().encode(report),as:UTF8.self)
                default:throw Failure("Pi から要求していない一覧が届きました。")
                }
                done = true
            case "response" where json["command"] as? String == "get_entries":
                guard json["success"] as? Bool == true,let data = json["data"] as? [String:Any],
                      let leaf = data["leafId"] as? String,!leaf.isEmpty else {throw Failure("Pi の履歴を取得できません。")}
                if let recovery,started,json["id"] as? String == "recover" {
                    answer = try PiRecovery.answer(data,leaf:leaf,expected:recovery.turn)
                    turn = leaf
                    done = true
                    return []
                }
                if piPhase == .checking, json["id"] as? String == "check",let prompt {
                    guard leaf == previous?.turn,(data["entries"] as? [Any])?.isEmpty == true
                    else {throw Failure("Pi 側の履歴が変わったため送信を停止しました。")}
                    piPhase = .running
                    return [try encode(["id":"question","type":"prompt","message":prompt])]
                }
                guard piPhase == .saving,json["id"] as? String == "save",leaf != previous?.turn
                else {throw Failure("Pi の会話の更新を確認できません。")}
                turn = leaf
                done = true
            case "message_update" where piPhase == .running:
                if let update = json["assistantMessageEvent"] as? [String:Any],update["type"] as? String == "text_delta" {
                    answer += update["delta"] as? String ?? ""
                }
            case "message_end":
                if let message = json["message"] as? [String:Any],message["stopReason"] as? String == "error" {
                    throw Failure("Pi の応答に失敗しました。モデルの認証と接続を確認してください。")
                }
            case "agent_settled" where piPhase == .running:
                guard json["aborted"] as? Bool == false else {throw Failure("Pi が処理を中断しました。")}
                if saveHost != nil {
                    piPhase = .saving
                    var request = ["id":"save","type":"get_entries"]
                    request["since"] = previous?.turn
                    return [try encode(request)]
                }
                done = true
            default: break
            }
            return []
        }
        if json["error"] != nil {throw Failure("Codex が要求を拒否しました（ID \(json["id"] as? Int ?? -1)）。")}
        if let id = json["id"], json["method"] != nil {
            if json["method"] as? String == "item/fileChange/requestApproval" {
                if editing, pending == nil, let p = json["params"] as? [String:Any],
                   p["threadId"] as? String == thread, p["turnId"] as? String == turn,
                   let key = p["itemId"] as? String,let proposal = proposals.removeValue(forKey:key),
                   consumed.insert(key).inserted, p["grantRoot"] == nil || p["grantRoot"] is NSNull,
                   proposal.unchanged(read:read) {
                    pending = proposal
                    requestID = id
                    return []
                }
                return [try encode(["id":id,"result":["decision":"decline"]])]
            }
            return [try encode(["id":id,"error":["code":-32601,"message":"Interactive requests unavailable"]])]
        }
        let result = json["result"] as? [String:Any]
        switch json["id"] as? Int {
        case 1 where !started:
            _ = try agent.check(line)
            started = true
            if let recovery {
                guard recovery.cwd.utf8.elementsEqual(cwd.utf8),!recovery.thread.isEmpty,!recovery.turn.isEmpty,
                      prompt == nil,!editing,saveHost == nil,previous == nil else {throw Failure("履歴の照合条件が不正です。")}
                return [#"{"method":"initialized"}"#,try encode(["id":2,"method":"thread/read",
                    "params":["threadId":recovery.thread,"includeTurns":true]])]
            }
            var params:[String:Any] = ["cwd":cwd,"sandbox":"read-only","approvalPolicy":editing ? "on-request":"never","approvalsReviewer":"user"]
            if let previous {
                guard previous.host == saveHost,previous.cwd.utf8.elementsEqual(cwd.utf8) else {throw Failure("会話の保存先が変わりました。")}
                params["threadId"] = previous.thread
                params["excludeTurns"] = false
            } else {params["ephemeral"] = saveHost == nil}
            return [#"{"method":"initialized"}"#,try encode(["id":2,"method":previous == nil ? "thread/start":"thread/resume","params":params])]
        case 2 where started && thread.isEmpty:
            guard let meta = result?["thread"] as? [String:Any],let id = meta["id"] as? String else {throw Failure("会話 ID がありません。")}
            if let recovery {
                guard id == recovery.thread,matchesWorkspace(meta["cwd"]),meta["ephemeral"] as? Bool == false,
                      let turns = meta["turns"] as? [[String:Any]] else {throw Failure("保存した会話と一致しません。")}
                let matches = turns.filter{$0["id"] as? String == recovery.turn}
                guard matches.count == 1,let match = matches.first,match["status"] as? String == "completed",
                      let items = match["items"] as? [[String:Any]],
                      let last = items.last(where:{$0["type"] as? String == "agentMessage"}),
                      last["phase"] as? String != "commentary",let text = last["text"] as? String,
                      !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
                    throw Failure("この実行の完了と最終回答を確認できません。再送はしていません。")
                }
                answer = text
                done = true
                return []
            }
            if saveHost != nil {
                guard !id.isEmpty,meta["ephemeral"] as? Bool == false,matchesWorkspace(meta["cwd"]),
                      matchesWorkspace(result?["cwd"]) else {throw Failure("Codex の保存先を確認できません。")}
                if let previous {
                    guard id == previous.thread,let turns = meta["turns"] as? [[String:Any]],
                          turns.last?["id"] as? String == previous.turn,turns.last?["status"] as? String == "completed"
                    else {throw Failure("Codex 側の履歴が変わったため送信を停止しました。継続をオフにして新規に質問できます。")}
                }
            }
            if (remote || saveHost != nil || requireReadOnly) && !editing {
                guard matchesWorkspace(result?["cwd"]),let sandbox = result?["sandbox"] as? [String:Any],
                      sandbox["type"] as? String == "readOnly",sandbox["networkAccess"] as? Bool != true,
                      result?["approvalPolicy"] as? String == "never" else {throw Failure("作業範囲と読み取り専用設定を確認できません。")}
            }
            if editing {
                guard let sandbox = result?["sandbox"] as? [String:Any],sandbox["type"] as? String == "readOnly",
                      sandbox["networkAccess"] as? Bool != true,
                      result?["approvalPolicy"] as? String == "on-request",
                      result?["approvalsReviewer"] as? String == "user",
                      let path = result?["cwd"] as? String,
                      (remote ? path.utf8.elementsEqual(cwd.utf8) : URL(fileURLWithPath:path).resolvingSymlinksInPath().path == URL(fileURLWithPath:cwd).resolvingSymlinksInPath().path)
                else {throw Failure("Codex の手動承認または作業範囲を確認できません。")}
            }
            thread = id
            guard let prompt else {done = true;return []}
            let params:[String:Any] = ["threadId":id,"input":[["type":"text","text":prompt]]]
            return [try encode(["id":3,"method":"turn/start","params":params])]
        case 3 where !thread.isEmpty:
            if let info = result?["turn"] as? [String:Any],let id = info["id"] as? String {
                guard turn.isEmpty || turn == id else {throw Failure("実行 ID が変わりました。")}
                turn = id
                if !id.isEmpty {log.acknowledge()}
            }
        default: break
        }
        guard let params = json["params"] as? [String:Any], !thread.isEmpty,
              params["threadId"] as? String == thread else {return []}
        if editing, let key = params["turnId"] as? String,key == turn,
           let item = params["item"] as? [String:Any],item["type"] as? String == "fileChange",
           let itemID = item["id"] as? String {
            if json["method"] as? String == "item/started", let changes = item["changes"] as? [[String:Any]],
               proposals.count < 20, !consumed.contains(itemID) {
                proposals[itemID] = EditReview(root:URL(fileURLWithPath:cwd),thread:thread,turn:key,item:itemID,changes:changes,remote:editFolder,read:read)
            } else {proposals[itemID] = nil}
        }
        let method = json["method"] as? String ?? ""
        if method != "thread/tokenUsage/updated" || (!turn.isEmpty && params["turnId"] as? String == turn) {
            log.codex(method,params)
        }
        switch json["method"] as? String {
        case "item/agentMessage/delta": log.acknowledge(); answer += params["delta"] as? String ?? ""
        case "item/completed":
            if let item = params["item"] as? [String:Any],item["type"] as? String == "agentMessage",
               let text = item["text"] as? String {finalText = text}
        case "turn/completed":
            guard let turn = params["turn"] as? [String:Any],turn["status"] as? String == "completed" else {
                throw Failure("Codex が処理を完了できませんでした。")
            }
            if saveHost != nil && (self.turn.isEmpty || turn["id"] as? String != self.turn) {
                throw Failure("Codex の回答 ID が一致しません。")
            }
            if !finalText.isEmpty {answer = finalText}
            done = true
        default: break
        }
        return []
    }
}

extension Rex {
    func recoverSaved(_ agent:Harness,root:URL,expected:Snapshot,folder:RemoteFolder?,link:HarnessLink) async throws -> (text:String,turn:String) {
        guard expected.host == link.host,root.path.utf8.elementsEqual(link.cwd.utf8) else {
            throw Failure("元の作業場所と一致しません。")
        }
        func verify() throws {
            try Task.checkCancellation()
            let actual = try folder.map {try connectRemote($0)} ?? connect()
            guard actual.sameTerminal(as:expected) else {
                throw Failure("回答の照合中に Takt Server の端末が変わりました。質問は再送していません。")
            }
        }
        try verify()
        let answer = try await exchange(agent,root:root,session:expected.session,prompt:nil,
                                        remote:folder,recovery:link){_,_ in}
        try verify()
        return answer
    }

    func inspectPiModel(root:URL,session:String,remote:RemoteFolder?,model:PiModel?) async throws -> PiInspection {
        let result = try await ask(.pi,root:root,session:session,prompt:nil,remote:remote,selection:.inspect(model)){_,_ in}
        return try JSONDecoder().decode(PiInspection.self,from:Data(result.utf8))
    }

    func piModels(root:URL,session:String,remote:RemoteFolder?) async throws -> [PiModel] {
        let result = try await ask(.pi,root:root,session:session,prompt:nil,remote:remote,selection:.catalog){_,_ in}
        return try JSONDecoder().decode([PiModel].self,from:Data(result.utf8))
    }

    func ask(_ agent:Harness,root:URL,session:String,prompt:String?,
             remote:RemoteFolder? = nil,editing:Bool = false,ledger:RunLedger? = nil,saveHost:String? = nil,previous:HarnessLink? = nil,selection:PiSelection = .standard,
             editSources:[QuoteSource] = [],review:@Sendable (EditReview) async throws -> Bool = {_ in false},
             progress:@Sendable (String,ExecutionLog) async -> Void) async throws -> String {
        let quoted = editing && agent.usesQuotedEdit(editSources)
        let localEdit = try quoted && remote == nil ? connect() : nil
        let destination = try quoted ? remote.map {try connectRemote($0)} : nil
        if let destination {
            guard destination.session == session,ledger != nil,prompt != nil,editSources.contains(where:{$0.allowsProposal}) else {
                throw Failure("リモートの編集対象が不明です。")
            }
        }
        // Keep direct file approvals off when Takt must enforce a selection.
        let answer = try await exchange(agent,root:root,session:session,prompt:prompt,remote:remote,editing:editing && !quoted,requireReadOnly:quoted,
                           ledger:ledger,saveHost:saveHost,previous:previous,selection:selection,
                           review:review,progress:progress).text
        guard quoted,let ledger,answer.contains("```takt-edit") else {return answer}
        func read(_ file:URL,_ operation:String)throws -> Data? {
            guard let remote,let destination,try connectRemote(remote).sameTerminal(as:destination) else {
                throw Failure("リモート端末が変わりました。")
            }
            return Data(try remoteRead(file,folder:remote,session:session,diff:false,reviewOperation:operation).utf8)
        }
        func readDiff(_ file:URL)throws -> String {
            if let remote {return try remoteRead(file,folder:remote,session:session,diff:true)}
            return try diff(file,root:root,session:session)
        }
        guard let proposal = try? QuotedEdit(answer:answer,root:root,sources:editSources,run:ledger.id,agent:agent,remote:remote,read:read),
              proposal.verifyDiff(readDiff) else {
            return answer+"\n\nTakt · 提案の書式または引用元を確認できず、適用しませんでした。"
        }
        try ledger.checkpoint(answer)
        try ledger.request(proposal.review)
        let accepted = try await review(proposal.review)
        try Task.checkCancellation()
        if accepted,let localEdit {
            guard try connect().sameTerminal(as:localEdit) else {throw Failure("承認中に Takt Server の端末が変わりました。")}
            try Task.checkCancellation()
        }
        let applied = try proposal.apply(ledger:ledger,accepted:accepted,read:read,publish:{file,output in
            guard let remote,let destination else {throw Failure("リモート端末が不明です。")}
            try publishQuotedEdit(file,output:output,folder:remote,destination:destination)
        },readDiff:readDiff)
        if applied {return answer+"\n\nTakt · 承認した変更を適用しました。"}
        return answer+(accepted ? "\n\nTakt · 引用元の一致を確認できず、適用しませんでした。最新のコードや Diff を確認してください。" :
            "\n\nTakt · 変更を拒否したため適用しませんでした。")
    }

    func exchange(_ agent:Harness,root:URL,session:String,prompt:String?,resuming:RunRecord? = nil,
             remote:RemoteFolder? = nil,editing:Bool = false,requireReadOnly:Bool = false,ledger:RunLedger? = nil,saveHost:String? = nil,previous:HarnessLink? = nil,selection:PiSelection = .standard,
             recovery:HarnessLink? = nil,review:@Sendable (EditReview) async throws -> Bool = {_ in false},
             progress:@Sendable (String,ExecutionLog) async -> Void) async throws -> (text:String,turn:String) {
        if let recovery {
            guard prompt == nil,ledger == nil,!editing,previous == nil,saveHost == nil,
                  recovery.cwd.utf8.elementsEqual(root.path.utf8) else {throw Failure("照合対象が不正です。")}
            let actual = try remote.map{try connectRemote($0)} ?? connect()
            guard actual.host == recovery.host,actual.session == session else {throw Failure("接続先が変わりました。")}
        }
        if let remote {
            guard remote.path.utf8.elementsEqual(root.path.utf8),!editing || (agent == .codex && ledger != nil && prompt != nil) else {throw Failure("作業範囲が不正です。")}
            return try await askRemote(agent,folder:remote,session:session,prompt:prompt,ledger:ledger,saveHost:saveHost,previous:previous,selection:selection,recovery:recovery,editing:editing,review:review,progress:progress)
        }
        #if PROBE
        let executable = fixtureHarness?.path ?? agent.executable
        #elseif APP_RESTART_TEST
        guard remote == nil,Bundle.main.bundleIdentifier?.hasPrefix("local.takt.restart.") == true else {
            throw Failure("検証用 CLI 以外は起動できません。")
        }
        let executable:String? = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent(agent == .pi ? "fixture-pi":"fixture-codex").path
        #else
        let executable = agent.executable
        #endif
        guard let binary = executable else { throw Failure("CLI が見つかりません。") }
        let initial = try connect()
        guard initial.session == session,saveHost == nil || saveHost == initial.host,
              recovery == nil || recovery?.host == initial.host else {throw Failure("Takt Server の接続先が変更されました。")}
        func requireOriginalTerminal() throws {
            try Task.checkCancellation()
            guard try connect().sameTerminal(as:initial) else {throw Failure("実行開始時の Takt Serverと一致しません。")}
            try Task.checkCancellation()
        }
        let channel = try AgentChannel(run:ledger?.id ?? UUID().uuidString,kind:agent.rawValue,path:root.path)
        var consumed=0
        var sent=false
        func send(_ lines:[String],metadata:AgentChannel.Dispatch? = nil) throws {
            guard !lines.isEmpty else {return}
            try Task.checkCancellation()
            let question = lines.contains { line in
                guard let msg=try? JSONSerialization.jsonObject(with:Data(line.utf8)) as? [String:Any] else {return false}
                return msg["method"] as? String=="turn/start" || msg["type"] as? String=="prompt"
            }
            guard !question || (!sent && resuming==nil && metadata != nil) else {throw Failure("質問の重複送信を停止しました。")}
            if question {try requireOriginalTerminal()}
            try channel.write(lines,consumed:consumed,dispatch:question ? metadata:nil)
            if question {sent=true}
        }
        var state = AgentProtocol(agent,cwd:root.path,prompt:prompt,editing:editing)
        state.requireReadOnly = requireReadOnly
        state.recovery = recovery
        state.selection = selection
        state.saveHost = saveHost
        state.previous = previous
        if let run=resuming {
            guard run.id==ledger?.id,run.agent==agent.rawValue,run.outcome=="pending",prompt==nil,recovery==nil else {throw Failure("実行の照合に失敗しました。")}
            let info=try channel.attach()
            consumed=channel.offset
            sent=true
            state=AgentProtocol(agent,cwd:root.path,prompt:"",editing:info.editing)
            guard !info.editing || run.editing else {throw Failure("承認条件が一致しません。")}
            try state.restore(info,existing:run.recovery)
        } else {
            let args = agent == .codex ? ["app-server","--listen","stdio://"] :
                (try agent.piArguments(host:recovery?.host ?? saveHost,cwd:root.path,previous:recovery ?? previous)) + selection.arguments
            try channel.start([binary]+args)
        }
        defer {channel.stop()}
        if resuming==nil {try send([agent.handshake])}
        var buffer = Data(), total = 0
        let deadline = ContinuousClock.now.advanced(by:.seconds(prompt == nil && resuming == nil ? 15 : 600))
        var nextWrite = ContinuousClock.now.advanced(by:.milliseconds(500))
        var dirty = false
        while !state.done {
            try Task.checkCancellation()
            try send(state.nextInstruction(ledger))
            if dirty && ContinuousClock.now >= nextWrite {
                try ledger?.checkpoint(state.answer)
                nextWrite = ContinuousClock.now.advanced(by:.milliseconds(500))
                dirty = false
            }
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else {throw Failure("応答がタイムアウトしました。実行結果は不明です。")}
            let chunk = try channel.read()
            if chunk.isEmpty {
                if channel.ended {
                    if case .inspect(let expected) = selection {
                        throw Failure(expected == nil ? "Pi の既定モデルを取得する前に接続が終了しました。" :
                            "指定したモデルで Pi の起動を確認できません。接続先の Pi でプロバイダーとモデル ID を確認してください。")
                    }
                    throw Failure("Agent 接続が終了しました。実行結果は不明です。")
                }
                try await Task.sleep(for:.milliseconds(100))
                continue
            }
            total += chunk.count
            guard total <= 32_000_000 else {throw Failure("応答の上限を超えました。")}
            buffer.append(chunk)
            let revision = state.log.revision
            let before = state.answer
            while let end = buffer.firstIndex(of:10) {
                let line = Data(buffer[..<end])
                buffer.removeSubrange(...end)
                consumed += line.count+1
                if !line.isEmpty {
                    let outputs = try state.receive(line,ledger:ledger)
                    if consumed<=channel.replayThrough {
                        state.skipDeliveredApproval()
                        continue
                    }
                    try state.checkpointTurn(ledger)
                    try send(outputs,metadata:state.dispatch)
                }
                if let change = state.pending {
                    await progress(state.answer,state.log)
                    if dirty {try ledger?.checkpoint(state.answer);dirty = false}
                    try ledger?.request(change,resuming:resuming != nil)
                    let allowed = try await review(change)
                    try Task.checkCancellation()
                    guard ContinuousClock.now < deadline else {throw Failure("承認期限を過ぎました。")}
                    try requireOriginalTerminal()
                    try send([state.resolve(change.id,allow:allowed,ledger:ledger)])
                }
            }
            if state.answer != before {dirty = true}
            if state.answer != before || revision != state.log.revision {await progress(state.answer,state.log)}
        }
        guard (prompt == nil && resuming==nil) || !state.answer.isEmpty else {throw Failure("回答が空です。")}
        try requireOriginalTerminal()
        try state.saveLink(ledger)
        return (state.answer,state.turn)
    }
}

extension Rex {
    // Use the same relay as a conversation, without a prompt, persistent thread or workspace.
    func diagnoseLocal(_ agent:Harness) async throws -> String {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:root,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer {try? fm.removeItem(at:root)}
        try Task.checkCancellation()
        let session = try connect().session
        let initial = try probeHarness(agent)
        try Task.checkCancellation()
        switch agent {
        case .codex:
            _ = try await ask(.codex,root:root,session:session,prompt:nil,editing:true){_,_ in}
            return initial+" · 双方向通信を確認\n読み取り専用・ユーザーによる個別承認の設定を確認しました。"
        case .pi:
            let report = try await ask(.pi,root:root,session:session,prompt:nil,selection:.diagnostic){_,_ in}
            return initial+" · 双方向通信を確認\n"+report
        }
    }

    static func piReport(startup:PiModel?,models:[PiModel],skipped:Int = 0)->String {
        var lines = [String]()
        if let startup {
            lines.append("起動モデル · "+startup.title)
            lines.append(models.contains(startup) ? "起動モデルは一覧にあります。":"起動モデルは一覧にありません。")
        } else {
            lines.append("起動モデルは未確認です。")
        }
        lines.append(catalogSummary(models))
        lines.append("プロバイダー ID 別の候補数")
        lines.append(providerCounts(models))
        if skipped > 0 {lines.append("ID を扱えない "+String(skipped)+" 件は除外しました。")}
        return lines.joined(separator:"\n")
    }

    static func providerCounts(_ models:[PiModel])->String {
        // Provider IDs only. A DeepSeek model served via Ollama is not a direct DeepSeek connection.
        let ollama = models.filter{$0.provider.lowercased() == "ollama-cloud"}.count
        let deepSeek = models.filter{$0.provider.lowercased() == "deepseek"}.count
        return "ollama-cloud · "+String(ollama)+" 件　deepseek · "+String(deepSeek)+" 件"
    }

    static func catalogSummary(_ models:[PiModel]) -> String {
        guard !models.isEmpty else {
            return "選択可能なモデルは0件です。接続先の Pi でプロバイダーの設定とログイン状態を確認してください。"
        }
        let providers = Set(models.map(\.provider)).sorted()
        let extra = providers.count > 4 ? " ほか \(providers.count-4) 件":""
        return "選択可能なモデル \(models.count) 件 · "+providers.prefix(4).joined(separator:"、")+extra
    }
}
