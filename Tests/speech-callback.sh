#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
stage="$(mktemp -d)"
# Exercise the actual permission bridge without prompting or opening the microphone.
cat > "$stage/Permission.swift" <<'SWIFT'
import Foundation
@preconcurrency import Speech
enum MockSpeech {
    struct Reply: @unchecked Sendable {
        let call:(SFSpeechRecognizerAuthorizationStatus)->Void
    }
    static func requestAuthorization(_ callback: @escaping (SFSpeechRecognizerAuthorizationStatus)->Void) {
        let reply = Reply(call:callback)
        DispatchQueue.global().async {
            dispatchPrecondition(condition:.notOnQueue(.main))
            reply.call(.authorized)
        }
    }
}
@main @MainActor struct Check {
SWIFT
sed -n '/private func requestSpeech()/,/^    }$/p' Sources/Dictation.swift | sed 's/SFSpeechRecognizer.requestAuthorization/MockSpeech.requestAuthorization/' >> "$stage/Permission.swift"
cat >> "$stage/Permission.swift" <<'SWIFT'
    static func main() async {
        for _ in 0..<100 {
            let granted = await Check().requestSpeech()
            MainActor.preconditionIsolated()
            precondition(granted)
        }
        print("PASS speech authorization / background callback / MainActor resume x100")
    }
}
SWIFT
swiftc -parse-as-library -swift-version 6 -module-cache-path "$PWD/.build/swift-cache" "$stage/Permission.swift" -o "$stage/check"
"$stage/check"
