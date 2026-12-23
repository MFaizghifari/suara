import Foundation

/// Settings stored in ~/.suara/config.json (readable only by the current
/// user, because it holds API keys).
final class Config {
    static let path = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".suara/config.json")

    private var dict: [String: Any]
    private let lock = NSLock()

    static let defaults: [String: Any] = [
        "backend": "groq",
        "language": "auto",
        "hotkey": "right_option",
        "structure_hotkey": "right_command",
        "format_model": "openai/gpt-oss-120b",
        "openai_model": "gpt-4o-transcribe",
        "groq_model": "whisper-large-v3-turbo",
        "vision_model": "meta-llama/llama-4-scout-17b-16e-instruct",
        "gemini_vision_model": "gemini-3.1-flash-lite",
        "openai_api_key": "",
        "groq_api_key": "",
        "gemini_api_key": "",
        "restore_clipboard": true,
        "sounds": true,
        "pause_media": true,
        "skills": ["structurize": true, "screen_assist": true],
        "screen_trigger": ["layar", "screen"],
        "cost_per_call": ["gemini": 0.002, "openai": 0.004, "groq": 0.0, "local": 0.0],
        // Balanced EN/ID mix: a mostly-Indonesian prompt biases Whisper's
        // language guess toward Indonesian on short English clips.
        "prompt":
            "Can you send me the report today? I need to check the numbers "
            + "before our meeting. Oke siap, nanti aku follow up ke tim ya. "
            + "Layar, tolong rangkum dokumen ini. We will share the update "
            + "about the project besok pagi.",
        "replacements": [
            // "what Whisper hears": "what you want typed"
            "git hub": "GitHub"
        ],
    ]

    init() {
        var merged = Config.defaults
        if let data = try? Data(contentsOf: Config.path),
            let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        {
            for (k, v) in saved { merged[k] = v }
            // keep defaults for skills added after the file was written
            var skills = Config.defaults["skills"] as? [String: Bool] ?? [:]
            for (k, v) in saved["skills"] as? [String: Bool] ?? [:] { skills[k] = v }
            merged["skills"] = skills
        }
        dict = merged
    }

    func string(_ key: String) -> String {
        lock.lock(); defer { lock.unlock() }
        return dict[key] as? String ?? ""
    }

    func bool(_ key: String, default def: Bool = false) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return dict[key] as? Bool ?? def
    }

    func stringList(_ key: String) -> [String] {
        lock.lock(); defer { lock.unlock() }
        return dict[key] as? [String] ?? []
    }

    func stringMap(_ key: String) -> [String: String] {
        lock.lock(); defer { lock.unlock() }
        return dict[key] as? [String: String] ?? [:]
    }

    func doubleMap(_ key: String) -> [String: Double] {
        lock.lock(); defer { lock.unlock() }
        var out: [String: Double] = [:]
        for (k, v) in dict[key] as? [String: Any] ?? [:] {
            if let d = v as? Double { out[k] = d } else if let i = v as? Int { out[k] = Double(i) }
        }
        return out
    }

    func skill(_ name: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return (dict["skills"] as? [String: Bool])?[name] ?? false
    }

    func setSkill(_ name: String, _ value: Bool) {
        lock.lock()
        var skills = dict["skills"] as? [String: Bool] ?? [:]
        skills[name] = value
        dict["skills"] = skills
        lock.unlock()
        save()
    }

    func set(_ key: String, _ value: Any) {
        lock.lock()
        dict[key] = value
        lock.unlock()
        save()
    }

    private func save() {
        lock.lock(); defer { lock.unlock() }
        try? FileManager.default.createDirectory(
            at: Config.path.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? JSONSerialization.data(
            withJSONObject: dict, options: [.prettyPrinted, .sortedKeys])
        {
            try? data.write(to: Config.path)
            try? FileManager.default.setAttributes(
                [.posixPermissions: 0o600], ofItemAtPath: Config.path.path)
        }
    }
}
