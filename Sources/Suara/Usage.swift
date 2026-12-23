import Foundation

/// Monthly usage + estimated-cost tracking (~/.suara/usage.json). Call counts are exact; costs are rough per-call USD.
enum Usage {
    static let path = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".suara/usage.json")
    private static let lock = NSLock()

    private static func monthKey() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM"
        return formatter.string(from: Date())
    }

    private static func load() -> [String: Any] {
        guard let data = try? Data(contentsOf: path),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [:] }
        return json
    }

    private static func save(_ data: [String: Any]) {
        try? FileManager.default.createDirectory(
            at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let out = try? JSONSerialization.data(
            withJSONObject: data, options: [.prettyPrinted, .sortedKeys])
        {
            try? out.write(to: path)
        }
    }

    static func record(_ provider: String, config: Config) {
        let cost = config.doubleMap("cost_per_call")[provider] ?? 0
        lock.lock()
        defer { lock.unlock() }
        var data = load()
        var month = data[monthKey()] as? [String: [String: Double]] ?? [:]
        var entry = month[provider] ?? ["calls": 0, "cost": 0]
        entry["calls"] = (entry["calls"] ?? 0) + 1
        entry["cost"] = (((entry["cost"] ?? 0) + cost) * 10000).rounded() / 10000
        month[provider] = entry
        data[monthKey()] = month
        save(data)
    }

    static func summaryText() -> String {
        lock.lock()
        defer { lock.unlock() }
        let month = load()[monthKey()] as? [String: [String: Double]] ?? [:]
        let calls = Int(month.values.compactMap { $0["calls"] }.reduce(0, +))
        let total = month.values.compactMap { $0["cost"] }.reduce(0, +)
        if total <= 0 { return "Bulan ini: \(calls) calls (gratis)" }
        let money = total >= 0.01 ? String(format: "~$%.2f", total) : "< $0.01"
        return "Bulan ini: \(money)  ·  \(calls) calls"
    }
}
