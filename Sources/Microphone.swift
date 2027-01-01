import Foundation
import CoreAudio

struct Microphone:Identifiable,Equatable,Sendable {
    let id,name:String
    let device:AudioDeviceID
    static let preference = "takt.inputDevice"

    static func available() throws -> [Self] {
        try AudioHardwareSystem.shared.devices.compactMap { device in
            do {
                guard try device.isAlive,try device.streams.contains(where:{try $0.direction == .input}),
                      try !device.uid.isEmpty else {return nil}
                return try Self(id:device.uid,name:device.name,device:device.id)
            } catch {return nil}
        }.sorted{$0.name.localizedStandardCompare($1.name) == .orderedAscending}
    }

    static func defaultID() throws -> AudioDeviceID {
        var property = AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyDefaultInputDevice,
            mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(kAudioObjectUnknown)
        var bytes = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),&property,0,nil,&bytes,&id) == noErr,
              id != kAudioObjectUnknown else {throw Failure("システムの入力マイクを確認できません。")}
        return id
    }
    static func systemInput(_ id:AudioDeviceID,devices:[Self]) throws -> Self {
        let matches = devices.filter{$0.device == id}
        guard id != kAudioObjectUnknown,matches.count == 1,let device = matches.first else {
            throw Failure("システムの入力マイクを確認できません。")
        }
        try device.verify(id,devices:devices)
        return device
    }

    static func resolve(_ id:String,devices:[Self]) throws -> Self? {
        if id.isEmpty {return nil}
        let matches = devices.filter{$0.id == id}
        guard matches.count == 1 else {throw Failure("指定したマイクを確認できません。接続するか、設定の「音声」で選び直してください。")}
        return matches[0]
    }
    func verify(_ current:AudioDeviceID,devices:[Self]) throws {
        guard device == current,try Self.resolve(id,devices:devices)?.device == current else {
            throw Failure("入力マイクが変わったため録音を中止しました。")
        }
    }
}

struct InputInventory:Equatable {
    var devices:[Microphone] = []
    var standard:Microphone?
    var message = ""

    static func read() -> Self {
        do {
            return Self(devices:try Microphone.available(),defaultID:try? Microphone.defaultID())
        } catch {
            return Self(devices:[],defaultID:nil,error:"マイクの一覧を取得できません。")
        }
    }
    init(devices:[Microphone],defaultID:AudioDeviceID?,error:String = "") {
        let groups = Dictionary(grouping:devices,by:{$0.id})
        self.devices = devices.filter{groups[$0.id]?.count == 1}
        if let defaultID {standard = try? Microphone.systemInput(defaultID,devices:devices)}
        message = self.devices.count == devices.count ? error : "識別できないマイクを一覧から除外しました。"
    }
    func input(_ uid:String)->Microphone? {
        uid.isEmpty ? standard : devices.first{$0.id == uid}
    }
    func label(_ uid:String)->String {
        if uid.isEmpty {return "システム設定 · "+(standard?.name ?? "未確認")}
        return input(uid)?.name ?? "選択したマイクが未接続"
    }

    @MainActor static func observe(_ refresh:()->Void) async {
        let system = AudioObjectID(kAudioObjectSystemObject)
        let (events,signal) = AsyncStream<Void>.makeStream(bufferingPolicy:.bufferingNewest(1))
        let listener:AudioObjectPropertyListenerBlock = {_,_ in signal.yield(())}
        var registered:[AudioObjectPropertyAddress] = []
        for selector in [kAudioHardwarePropertyDevices,kAudioHardwarePropertyDefaultInputDevice] {
            var address = AudioObjectPropertyAddress(mSelector:selector,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
            if AudioObjectAddPropertyListenerBlock(system,&address,.main,listener) == noErr {
                registered.append(address)
            }
        }
        defer {
            for var address in registered {
                AudioObjectRemovePropertyListenerBlock(system,&address,.main,listener)
            }
            signal.finish()
        }
        refresh()
        if registered.count < 2 {
            while !Task.isCancelled {
                do {try await Task.sleep(for:.seconds(2))} catch {return}
                refresh()
            }
            return
        }
        for await _ in events {
            guard !Task.isCancelled else {return}
            refresh()
            // Some USB devices publish streams shortly after the device appears.
            do {try await Task.sleep(for:.milliseconds(500))} catch {return}
            refresh()
        }
    }
}
