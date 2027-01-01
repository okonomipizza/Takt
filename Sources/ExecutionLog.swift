import Foundation

struct ExecutionLog: Sendable, Equatable {
    struct Usage:Equatable,Sendable {
        enum Source:String,Sendable {case codex = "Codex · last", pi = "Pi · message_end"}
        let source:Source
        let total:Int
        var label:String {"直近の報告値 · \(total.formatted()) トークン（\(source.rawValue)）"}
    }
    private static func integer(_ value:Any?) -> Int? {
        guard let n = value as? NSNumber,CFGetTypeID(n) != CFBooleanGetTypeID() else {return nil}
        return Int(n.stringValue)
    }
    private(set) var usage:Usage?
    private mutating func report(_ value:Any?,from source:Usage.Source) {
        guard let total = Self.integer(value),total >= 0 else {return}
        let next = Usage(source:source,total:total)
        if next != usage {usage = next; revision += 1}
    }
    enum Status:String,Sendable {case running="実行中",success="成功",failed="失敗",declined="拒否",unknown="状態不明"}
    struct Entry:Identifiable,Sendable,Equatable {
        let id:String
        var command:String
        var output = ""
        #if TAKT_GHOSTTY
        var rawOutput = ""
        #endif
        var status = Status.running
        var exit:Int?
        var duration:Int?
        var summary:String {
            let code = exit.map{"exit \($0)"} ?? (status == .running ? nil : "終了コード未取得")
            return [status.rawValue,code,duration.map{"\($0) ms"}].compactMap{$0}.joined(separator:" · ")
        }
        mutating func write(_ text:String,append:Bool=false) {
            #if TAKT_GHOSTTY
            let combined = (append ? rawOutput : "") + text
            rawOutput = combined.utf8.count > 32768 ? "… 末尾のみ表示\n"+String(decoding:combined.utf8.suffix(32768),as:UTF8.self) : combined
            output = TerminalText.render(rawOutput)
            #else
            let combined = (append ? output : "") + text
            output = combined.utf8.count > 32768 ? "… 末尾のみ表示\n"+String(decoding:combined.utf8.suffix(32768),as:UTF8.self) : combined
            #endif
        }
    }
    struct Receipt:Sendable,Equatable {
        let status:Status
        let exit,duration:Int?
        var label:String {
            [status.rawValue,exit.map{"exit "+String($0)} ?? "終了コード未取得",duration.map{String($0)+" ms"}].compactMap{$0}.joined(separator:" · ")
        }
    }
    var receipts:[Receipt] {
        entries.map{Receipt(status:$0.status == .running ? .unknown : $0.status,exit:$0.exit,duration:$0.duration)}
    }
    private(set) var entries:[Entry] = []
    private(set) var revision = 0
    private(set) var accepted = false
    mutating func acknowledge() {
        guard !accepted else {return}
        accepted = true
        revision += 1
    }
    func terminalSummary(_ entry:Entry?,active:Bool) -> String {
        if let entry {return entry.summary}
        if !active {return "待機"}
        return accepted ? "コマンド記録なし" : "応答待ち"
    }
    var latest:Entry? {entries.last(where:{$0.status == .running}) ?? entries.last}
    func jobSelection(_ intent:TaktIntent,pinned:String?) throws -> String? {
        switch intent {
        case .followJob:return nil
        case .failedJob:
            guard let failed = entries.last(where:{$0.status == .failed}) else {
                throw Failure("今回の端末表示に失敗したコマンドはありません。")
            }
            return failed.id
        case .priorJob,.nextJob:
            guard let current = pinned ?? latest?.id,let index = entries.firstIndex(where:{$0.id == current}) else {
                throw Failure("端末に対象のコマンドがありません。")
            }
            let next = index + (intent == .priorJob ? -1:1)
            guard entries.indices.contains(next) else {throw Failure("この方向にコマンドはありません。")}
            return entries[next].id
        default:throw Failure("端末の表示操作を指定してください。")
        }
    }
    var runningCount:Int {entries.filter{$0.status == .running}.count}
    var problems:[Entry] {entries.reversed().filter{[.failed,.declined,.unknown].contains($0.status)}}
    mutating func disconnect() {
        for i in entries.indices where entries[i].status == .running {
            entries[i].status = .unknown
            revision += 1
        }
    }
    private mutating func edit(_ id:String,_ command:String?,_ update:(inout Entry)->Void) {
        guard !id.isEmpty,id.utf8.count <= 512 else {return}
        if !entries.contains(where:{$0.id == id}) {
            if entries.count == 20 {
                // Keep long-running commands visible while short tasks finish.
                entries.remove(at:entries.firstIndex(where:{$0.status != .running}) ?? 0)
            }
            entries.append(Entry(id:id,command:String((command ?? "コマンド").prefix(2048))))
        }
        guard let i = entries.firstIndex(where:{$0.id == id}),entries[i].status == .running else {return}
        if let command {entries[i].command = String(command.prefix(2048))}
        update(&entries[i])
        revision += 1
    }
    mutating func codex(_ method:String,_ params:[String:Any]) {
        if method == "thread/tokenUsage/updated",
           let counts = params["tokenUsage"] as? [String:Any],let last = counts["last"] as? [String:Any] {
            report(last["totalTokens"],from:.codex)
            return
        }
        if method == "item/commandExecution/outputDelta",let id = params["itemId"] as? String,
           let delta = params["delta"] as? String {
            edit(id,nil){$0.write(delta,append:true)}
            return
        }
        guard ["item/started","item/completed"].contains(method),
              let item = params["item"] as? [String:Any],item["type"] as? String == "commandExecution",
              let id = item["id"] as? String else {return}
        edit(id,item["command"] as? String){ entry in
            if let output = item["aggregatedOutput"] as? String,!output.isEmpty {entry.write(output)}
            guard method == "item/completed" else {return}
            entry.duration = Self.integer(item["durationMs"]).flatMap{$0 >= 0 ? $0:nil}
            entry.exit = Self.integer(item["exitCode"])
            switch item["status"] as? String {
            case "completed":entry.status = entry.exit.map{$0 == 0 ? .success:.failed} ?? .unknown
            case "failed":entry.status = .failed
            case "declined":entry.status = .declined
            default:entry.status = .unknown
            }
        }
    }
    mutating func pi(_ json:[String:Any]) {
        if json["type"] as? String == "message_end",let message = json["message"] as? [String:Any],
           message["role"] as? String == "assistant",let counts = message["usage"] as? [String:Any] {
            report(counts["totalTokens"],from:.pi)
            return
        }
        guard json["toolName"] as? String == "bash",let id = json["toolCallId"] as? String,
              let type = json["type"] as? String,["tool_execution_start","tool_execution_update","tool_execution_end"].contains(type) else {return}
        let args = json["args"] as? [String:Any]
        edit(id,args?["command"] as? String){entry in
            if let payload = (json["partialResult"] ?? json["result"]) as? [String:Any],
               let blocks = payload["content"] as? [[String:Any]] {
                entry.write(blocks.filter{$0["type"] as? String == "text"}.compactMap{$0["text"] as? String}.joined(separator:"\n"))
            }
            if type == "tool_execution_end" {
                entry.duration = Self.integer(json["durationMs"]).flatMap{$0 >= 0 ? $0:nil}
                guard let flag = json["isError"] as? NSNumber,CFGetTypeID(flag) == CFBooleanGetTypeID() else {
                    entry.status = .unknown
                    return
                }
                entry.status = flag.boolValue ? .failed:.success
            }
        }
    }
}

struct VoiceFeedback: Equatable, Sendable {
    enum Signal: Sendable {case off, working, confirmed}
    var recording = false
    var classifying = Signal.off
    var sending = Signal.off
    var approval = false
    var error = false

    var signals:[Signal] {
        [classifying,sending,approval ? .working:.off,error ? .working:.off]
    }
    var labels:[String] {
        var result:[String] = []
        if recording {result.append("録音中")}
        if classifying != .off {result.append(classifying == .working ? "意図判定中":"意図判定済み")}
        if sending != .off {result.append(sending == .working ? "送信中":"送信完了")}
        if approval {result.append("承認待ち")}
        if error {result.append("エラー")}
        return result.isEmpty ? ["待機"]:result
    }
    static func conversation(running:Bool,accepted:Bool,approval:Bool,error:Bool) -> Self {
        Self(sending:accepted ? .confirmed : running ? .working:.off,approval:approval,error:error)
    }
    static func example(_ n:Int) -> Self {
        switch n {
        case 1:return Self(recording:true)
        case 2:return Self(classifying:.working)
        case 3:return Self(sending:.confirmed)
        case 4:return Self(approval:true)
        case 5:return Self(error:true)
        case 6:return Self(sending:.working)
        case 7:return Self(sending:.confirmed,approval:true)
        default:return Self()
        }
    }
    static func heartbeat(_ time:Double) -> Double {
        let p = time.truncatingRemainder(dividingBy:3.2)
        return 0.07 + 0.93 * max(exp(-12*pow(p-0.58,2)),exp(-9*pow(p-1.33,2)))
    }
}

extension ExecutionLog.Entry {
    func excerpt(runID:String,range:Range<String.Index>)->String? {
        guard status != .running,!runID.isEmpty,!range.isEmpty,
              range.lowerBound >= output.startIndex,range.upperBound <= output.endIndex else {return nil}
        let selected = output[range]
        let start = output[..<range.lowerBound].filter(\.isNewline).count+1
        let end = start+selected.dropLast().filter(\.isNewline).count
        let span = start == end ? String(start):"\(start)–\(end)"
        let label = "Terminal [表示 \(span) 行目 · \(summary)]"
        let source = "実行 \(runID) · 項目 \(id)"
        let suffix = selected.count > 4000 ? "\n…（抜粋）":""
        return label+"\n"+source+"\n"+String(selected.prefix(4000))+suffix
    }
}
