import AppKit
import ApplicationServices
import CoreAudio

/// Paste, media pause/resume, and permission helpers.
enum System {
    // MARK: paste

    static func insertText(_ text: String, restoreClipboard: Bool) {
        let pasteboard = NSPasteboard.general
        let old = restoreClipboard ? pasteboard.string(forType: .string) : nil
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        usleep(50_000)
        let source = CGEventSource(stateID: .combinedSessionState)
        let vDown = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true)
        let vUp = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false)
        vDown?.flags = .maskCommand
        vUp?.flags = .maskCommand
        vDown?.post(tap: .cghidEventTap)
        vUp?.post(tap: .cghidEventTap)
        if let old {
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.4) {
                pasteboard.clearContents()
                pasteboard.setString(old, forType: .string)
            }
        }
    }

    // MARK: media pause/resume

    static func isAudioPlaying() -> Bool {
        var device = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        guard
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
                == noErr
        else { return false }
        var running = UInt32(0)
        size = UInt32(MemoryLayout<UInt32>.size)
        address.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running) == noErr
        else { return false }
        return running != 0
    }

    static func sendPlayPause() {
        let keyPlay: Int32 = 16  // NX_KEYTYPE_PLAY
        for down in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
            let data1 = Int((keyPlay << 16) | (Int32(down ? 0x0A : 0x0B) << 8))
            let event = NSEvent.otherEvent(
                with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: 0, context: nil, subtype: 8, data1: data1, data2: -1)
            event?.cgEvent?.post(tap: .cghidEventTap)
        }
    }

    // MARK: permissions

    static func requestPermissions() {
        let options =
            ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options) {
            NSLog("suara: accessibility not granted yet (prompt shown)")
        }
        if !CGPreflightListenEventAccess() {
            CGRequestListenEventAccess()
            NSLog("suara: input monitoring not granted yet (prompt shown)")
        }
    }

    static func playSound(_ name: String) {
        NSSound(named: name)?.play()
    }
}
