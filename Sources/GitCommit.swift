import Foundation

enum CommitMessage {
    static func validated(_ raw:String)->String? {
        let text = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !text.isEmpty,text.utf8.count <= 4096,!text.contains("\0") else {return nil}
        return text
    }

    static func appending(_ speech:String,to original:String,finalized:Bool)->String? {
        guard finalized,let part = validated(speech) else {return nil}
        return validated(original + (original.isEmpty ? "" : "\n") + part)
    }
}

struct CommitTarget:Sendable,Identifiable {
    let id = UUID()
    var staging:[String] = []
    let root:URL
    let folder:RemoteFolder?
    let host,session,block:String
}

struct CommitReview:Sendable {
    let targetID:UUID
    let branch,parent,tree,author:String
    func baseLabel(staging:Bool) -> String {
        let revision = staging ? author : parent
        return revision.allSatisfy{$0 == "0"} ? "初回コミット" : String(revision.prefix(10))
    }
    let files:[String]
    let patch:String

    static func parse(_ data:Data,targetID:UUID)throws -> Self {
        let failure = Failure("ステージ済みのテキスト差分を確認できません。保護対象・バイナリ・空の差分は扱えません。")
        let fields = data.split(separator:0,omittingEmptySubsequences:false)
        guard fields.count >= 6,data.count <= 1_000_000 else {throw failure}
        let values = fields.compactMap{String(data:Data($0),encoding:.utf8)}
        guard values.count == fields.count,values[0].hasPrefix("refs/heads/"),
              [values[1],values[2]].allSatisfy({[40,64].contains($0.count) && $0.allSatisfy(\.isHexDigit)}),
              !values[3].isEmpty,let patch = values.last,patch.hasPrefix("diff --git "),
              !patch.contains("Binary files "),!patch.contains("GIT binary patch") else {throw failure}
        let files = Array(values.dropFirst(4).dropLast())
        guard !files.isEmpty,files.allSatisfy(WorkspacePath.allows) else {throw failure}
        return Self(targetID:targetID,branch:values[0],parent:values[1],tree:values[2],author:values[3],files:files,patch:patch)
    }
}

extension Rex {
    private static let commitScript = #"""
    set -eu
    umask 077
    export LC_ALL=C GIT_NO_REPLACE_OBJECTS=1 GIT_TERMINAL_PROMPT=0
    cd -P "$1"
    if test "$3" = git; then
        test "$PWD" = "$1"
    else
        # Local paths can have different physical and Foundation spellings.
        test "$PWD" -ef "$1"
    fi
    mkdir "$2"
    trap 'rm -f "$2/result"; rmdir "$2"' EXIT
    g() { "$git_path" "$@"; }
    git_path=$3
    test "$(g rev-parse --show-toplevel)" = "$PWD"
    branch=$(g symbolic-ref HEAD)
    case "$branch" in refs/heads/*) ;; *) exit 1 ;; esac
    if head=$(g rev-parse --verify -q HEAD); then
        base_commit=$head
        initial=no
    else
        # Never substitute the empty tree for an existing branch.
        if g show-ref --verify --quiet "$branch"; then exit 1; else test "$?" = 1; fi
        base_commit=$(g hash-object -w -t tree --stdin </dev/null)
        head=$(printf '%s' "$base_commit" | sed 's/./0/g')
        initial=yes
    fi
    if test "$4" = prepare-stage || test "$4" = apply-stage; then
        spool=$2
        mode=$4
        expected_branch=$5
        expected_head=$6
        expected_base=$7
        expected_tree=$8
        shift 8
        trap 'rm -f "$spool/result" "$spool/index" "$spool/index.lock" "$spool/patch"; rmdir "$spool"' EXIT
        base=$(g write-tree)
        for path in "$@"; do
            test ! -L "$path"
            test ! -d "$path"
            if test ! -f "$path"; then
                test ! -e "$path"
                g --literal-pathspecs ls-files --error-unmatch -- "$path" >/dev/null
            fi
        done
        candidate=$(
            export GIT_INDEX_FILE="$spool/index"
            g read-tree "$base"
            g --literal-pathspecs add -- "$@"
            g write-tree
        )
        test "$base" != "$candidate"
        g -c core.quotePath=false diff --no-ext-diff --no-textconv --no-color --no-renames --ignore-submodules=none --full-index --src-prefix=a/ --dst-prefix=b/ "$base" "$candidate" -- > "$spool/patch"
        test "$(wc -c < "$spool/patch")" -le 1000000
        if test "$mode" = prepare-stage; then
            {
                printf '%s\0' "$branch" "$base" "$candidate" "$head"
                g diff --ignore-submodules=none --no-renames --name-only -z "$base" "$candidate" --
                cat "$spool/patch"
            } > "$spool/result"
        else
            test "$branch" = "$expected_branch"
            test "$head" = "$expected_head"
            test "$base" = "$expected_base"
            test "$candidate" = "$expected_tree"
            test "$(g write-tree)" = "$base"
            g apply --cached --whitespace=nowarn "$spool/patch"
            test "$(g write-tree)" = "$candidate"
            printf '%s' "$candidate" > "$spool/result"
        fi
        rm -f "$spool/index" "$spool/patch"
        trap - EXIT
        exit 0
    fi
    test -z "$(g config --get core.hooksPath || :)"
    test "$(g config --bool --get commit.gpgsign || echo false)" = false
    for hook in pre-commit prepare-commit-msg commit-msg post-commit reference-transaction; do
        test ! -x "$(g rev-parse --git-path "hooks/$hook")"
    done
    for flag in MERGE_HEAD REVERT_HEAD CHERRY_PICK_HEAD rebase-apply rebase-merge sequencer; do
        test ! -e "$(g rev-parse --git-path "$flag")"
    done
    tree=$(g write-tree)
    author=$(g var GIT_AUTHOR_IDENT | sed 's/> .*$/>/')
    if test "$4" = paths; then
        {
            printf '%s\0' "$head" "$tree"
            g diff --ignore-submodules=none --no-renames --name-only -z "$base_commit" "$tree" --
        } > "$2/result"
        test "$(wc -c < "$2/result")" -le 1000000
    elif test "$4" = review; then
        test "$head" = "$5"
        test "$tree" = "$6"
        {
            printf '%s\0' "$branch" "$head" "$tree" "$author"
            g diff --ignore-submodules=none --no-renames --name-only -z "$base_commit" "$tree" --
            g -c core.quotePath=false diff --no-ext-diff --no-textconv --no-color --no-renames --ignore-submodules=none "$base_commit" "$tree" --
        } > "$2/result"
        test "$(wc -c < "$2/result")" -le 1000000
    else
        test "$branch" = "$5" && test "$head" = "$6" && test "$tree" = "$7" && test "$author" = "$8" || exit 1
        if test "$initial" = yes; then
            new=$(g commit-tree "$tree" -m "$9")
        else
            new=$(g commit-tree "$tree" -p "$head" -m "$9")
        fi
        test "$(g symbolic-ref HEAD)" = "$branch"
        test "$(g write-tree)" = "$tree"
        g update-ref -m "Takt commit" "$branch" "$new" "$head"
        printf '%s' "$new" > "$2/result"
    fi
    trap - EXIT
    """#

    private func commitData(_ target:CommitTarget,args:[String]) throws -> Data {
        let folder = target.folder
        let snapshot = try folder.map{try connectRemote($0)} ?? connect()
        guard target.host == snapshot.host,target.session == snapshot.session,target.block == snapshot.block,
              folder == nil || folder?.path.utf8.elementsEqual(target.root.path.utf8) == true else {throw Failure("接続先が変更されました。")}
        let prefix = try folder.map{try remotePrefix($0)} ?? []
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer {try? FileManager.default.removeItem(at:dir)}
        let spool = folder == nil ? dir.appendingPathComponent("git").path:"/tmp/takt-"+UUID().uuidString
        let run = prefix+["run","-s",target.session,"--shell=none","--focus=false","--wait","--json","--","/bin/sh","-c"]
        let path = folder?.path ?? target.root.resolvingSymlinksInPath().path
        try Task.checkCancellation()
        _ = try call(run+[Self.commitScript,"takt",path,spool,folder == nil ? "/usr/bin/git":"git"]+args)
        if let folder {
            guard try remotePrefix(folder) == prefix else {throw Failure("接続先が変わりました。")}
            defer {
                if (try? remotePrefix(folder)) == prefix {
                    _ = try? call(run+[#"/bin/rm -f "$1/result" && rmdir "$1""#,"takt",spool])
                }
            }
            let result = dir.appendingPathComponent("result")
            _ = try call(prefix+["cp",":"+spool+"/result",result.path])
            return try Data(contentsOf:result)
        }
        return try Data(contentsOf:URL(fileURLWithPath:spool+"/result"))
    }
    func reviewStage(_ target:CommitTarget)throws -> CommitReview {
        let paths = target.staging
        guard !paths.isEmpty,paths.count <= 50,paths.allSatisfy(WorkspacePath.allows),
              paths.reduce(0,{$0+$1.utf8.count}) <= 8000 else {throw Failure("ステージ対象を確認してください。")}
        let review = try CommitReview.parse(commitData(target,args:["prepare-stage","-","-","-","-"]+paths),targetID:target.id)
        guard review.files.allSatisfy({file in paths.contains{$0.utf8.elementsEqual(file.utf8)}})
        else {throw Failure("選択外のファイルが含まれています。")}
        return review
    }
    func applyStage(_ review:CommitReview,target:CommitTarget)throws {
        guard review.targetID == target.id,!target.staging.isEmpty else {throw Failure("対象が変わりました。")}
        let data = try commitData(target,args:["apply-stage",review.branch,review.author,review.parent,review.tree]+target.staging)
        guard String(data:data,encoding:.ascii) == review.tree else {throw Failure("ステージ結果を確認してください。")}
    }
    func reviewCommit(_ target:CommitTarget)throws -> CommitReview {
        guard target.staging.isEmpty else {throw Failure("操作が異なります。")}
        let data = try commitData(target,args:["paths"])
        let parts = data.split(separator:0,omittingEmptySubsequences:false)
        let fields = parts.compactMap{String(data:Data($0),encoding:.utf8)}
        guard fields.count == parts.count,fields.count >= 4,fields.last == "",
              fields.dropFirst(2).dropLast().allSatisfy(WorkspacePath.allows)
        else {throw Failure("ステージ済みの変更がないか、保護対象が含まれています。")}
        let review = try CommitReview.parse(commitData(target,args:["review",fields[0],fields[1]]),targetID:target.id)
        guard review.files == Array(fields.dropFirst(2).dropLast()) else {throw Failure("対象が変わりました。")}
        return review
    }
    func applyCommit(_ review:CommitReview,target:CommitTarget,message:String)throws -> String {
        guard target.staging.isEmpty,review.targetID == target.id else {throw Failure("承認対象が一致しません。")}
        guard let text = CommitMessage.validated(message) else {throw Failure("メッセージを確認してください。")}
        let result = try commitData(target,args:["apply",review.branch,review.parent,review.tree,review.author,text])
        guard let id = String(data:result,encoding:.ascii),id.count == review.parent.count,id.allSatisfy(\.isHexDigit)
        else {throw Failure("コミット結果を確認できません。")}
        return id
    }
}
