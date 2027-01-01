import Foundation

enum WorkspacePath {
    static func component(_ part:String) -> Bool {
        let name = part.lowercased()
        return !name.isEmpty && !name.hasPrefix(".") && !name.contains("/") &&
            name.rangeOfCharacter(from:.controlCharacters) == nil &&
            !["id_rsa","id_ed25519","id_dsa","id_ecdsa","credentials","credentials.json","secrets.json"].contains(name) &&
            !["pem","key","p12","pfx","mobileprovision"].contains((name as NSString).pathExtension)
    }
    static func allows(_ relative:String) -> Bool {
        relative.components(separatedBy:"/").allSatisfy(component)
    }
    static func check(_ path:String, under root:String) throws {
        if path == root {return}
        let prefix = root == "/" ? "/" : root + "/"
        guard path.utf8.starts(with:prefix.utf8),
              allows(String(decoding:path.utf8.dropFirst(prefix.utf8.count),as:UTF8.self)) else {
            throw Failure("保護対象または Workspace 外のパスです。")
        }
    }
}

struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}
