import Foundation
import CryptoKit

struct ReleaseVersion:Comparable {
    let parts:[Int]
    init?(_ input:String) {
        let fields = (input.hasPrefix("v") ? String(input.dropFirst()) : input).components(separatedBy:".")
        guard fields.count == 3,fields.allSatisfy({ value in
            guard let number = Int(value) else {return false}
            return number >= 0 && String(number) == value
        }) else {return nil}
        parts = fields.compactMap{Int($0)}
    }
    static func <(lhs:Self,rhs:Self)->Bool {lhs.parts.lexicographicallyPrecedes(rhs.parts)}
}

struct ReleaseSource:Sendable {
    let repository:String
    init?(_ input:String) {
        let pieces = input.components(separatedBy:"/")
        guard pieces.count == 2, pieces.allSatisfy({part in
            !part.isEmpty && part.count <= 100 && !part.hasPrefix(".") &&
            part.utf8.allSatisfy{(65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || [45,46,95].contains($0)}
        }) else {return nil}
        repository = input
    }
    var endpoint:URL { URL(string:"https://api.github.com/repos/"+repository+"/releases/latest")! }
    func inspect(_ body:Data,installed:String)throws -> String? {
        struct Release:Decodable {let tag_name:String;let draft,prerelease:Bool}
        let release = try JSONDecoder().decode(Release.self,from:body)
        guard let tag = ReleaseVersion(release.tag_name),let current = ReleaseVersion(installed),
              !release.draft,!release.prerelease else {throw Failure("安定版のバージョンを確認できません。")}
        return tag > current ? release.tag_name:nil
    }
    func link(_ tag:String)->URL? {
        guard ReleaseVersion(tag) != nil else {return nil}
        return URL(string:"https://github.com/"+repository+"/releases/tag/"+tag)
    }
    func check(installed:String) async throws -> String? {
        let session = URLSession(configuration:.ephemeral,delegate:NoReleaseRedirect(),delegateQueue:nil)
        defer {session.invalidateAndCancel()}
        var request = URLRequest(url:endpoint,timeoutInterval:12)
        request.setValue("Takt/"+installed,forHTTPHeaderField:"User-Agent")
        let (body,response) = try await session.data(for:request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,body.count <= 2_000_000 else {
            throw Failure("公開リポジトリと安定版の有無を確認してください。")
        }
        return try inspect(body,installed:installed)
    }
}
private final class NoReleaseRedirect:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping @Sendable (URLRequest?)->Void) {
        completionHandler(nil)
    }
}

struct ReleaseReminder {
    enum Action:Equatable {case check,quiet,show(String)}
    let defaults:UserDefaults
    let source:ReleaseSource
    private var prefix:String {"updates.stable."+source.repository+"."}
    private func recent(_ field:String,at now:Date)->Bool {
        let key = prefix+field
        guard defaults.object(forKey:key) != nil else {return false}
        let elapsed = now.timeIntervalSince1970-defaults.double(forKey:key)
        return elapsed >= 0 && elapsed < 86400
    }
    func action(installed:String,at now:Date = Date())->Action {
        guard defaults.string(forKey:prefix+"installed") == installed else {return .check}
        if recent("deferred",at:now) {return .quiet}
        guard recent("checked",at:now) else {return .check}
        guard let tag = defaults.string(forKey:prefix+"tag"),let version = ReleaseVersion(tag),
              let current = ReleaseVersion(installed),version > current else {return .quiet}
        return .show(tag)
    }
    func record(_ tag:String?,installed:String,at now:Date = Date()) {
        defaults.set(installed,forKey:prefix+"installed")
        defaults.set(tag,forKey:prefix+"tag")
        defaults.set(now.timeIntervalSince1970,forKey:prefix+"checked")
        defaults.removeObject(forKey:prefix+"deferred")
    }
    func postpone(at now:Date = Date()) {
        defaults.set(now.timeIntervalSince1970,forKey:prefix+"deferred")
    }
}

struct ReleaseArchive:Sendable {
    let version:String
    let variant:String
    let filename:String
    let digest:String
    var description:String {
        switch variant {
        case "-local":"ローカル用"
        case "-unnotarized":"未公証版"
        default:"配布用のファイル名"
        }
    }
    static func inspect(_ files:[URL],expected:String?) throws -> ReleaseArchive {
        guard files.count == 2,let archive = files.first(where:{$0.pathExtension == "zip"}),
              let checksum = files.first(where:{$0.lastPathComponent == archive.lastPathComponent+".sha256"}),
              files.allSatisfy({$0.isFileURL}) else {
            throw Failure("同じ名前の ZIP と .zip.sha256 を2つ選んでください。")
        }
        let name = archive.lastPathComponent
        guard let match = name.wholeMatch(of:/Takt-([0-9]+\.[0-9]+\.[0-9]+)-arm64(-local|-unnotarized)?\.zip/),
              let version = ReleaseVersion(String(match.1)) else {
            throw Failure("Takt の Apple Silicon 用 ZIP を選んでください。")
        }
        if let expected,ReleaseVersion(expected) != version {
            throw Failure("通知されたバージョンと ZIP の名前が一致しません。")
        }
        for file in files {
            let values = try file.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
            guard values.isRegularFile == true,values.isSymbolicLink == false,
                  let count = values.fileSize,count > 0,count <= (file == checksum ? 512:512*1024*1024) else {
                throw Failure("ファイル形式またはサイズを確認してください。")
            }
        }
        let manifest = try FileHandle(forReadingFrom:checksum)
        defer {try? manifest.close()}
        let line = String(decoding:try manifest.read(upToCount:513) ?? Data(),as:UTF8.self)
        let input = try FileHandle(forReadingFrom:archive)
        defer {try? input.close()}
        var hash = SHA256()
        var total = 0
        while let bytes = try input.read(upToCount:1024*1024),!bytes.isEmpty {
            try Task.checkCancellation()
            total += bytes.count
            guard total <= 512*1024*1024 else {throw Failure("ZIP が大きすぎます。")}
            hash.update(data:bytes)
        }
        let digest = hash.finalize().map{String(format:"%02x",$0)}.joined()
        let record = digest+"  "+name
        guard total > 0,line == record+"\n" || line == record else {
            throw Failure("SHA-256 またはファイル名が一致しません。配布元を確認し、両方を取得し直してください。")
        }
        return Self(version:String(match.1),variant:String(match.2 ?? ""),filename:name,digest:digest)
    }
}
