import Foundation

/// One scan, as it is kept on the phone.
struct ScanRecord: Codable, Identifiable {
    struct Version: Codable, Hashable {
        let key, name, set, number, address: String
        var printing: String?
        var label: String { "\(name), \(set.uppercased()) \(number)" }
    }
    /// What the scanner thought of its answer.
    enum Verdict: String, Codable { case none, check, sure }
    enum Mark: String, Codable { case none, wrongCard, wrongVersion }

    let id: UUID
    let date: Date
    let verdict: Verdict
    let versions: [Version]
    let askVersion, nameDisagrees: Bool
    let namesRead: [String]
    let milliseconds: [String: Double]
    let picturesChecked, picturesDownloaded: Int
    let zoom: Double
    let lens, heat: String
    let megabytes: Int
    /// For the report: what became of it.
    private(set) var mark = Mark.none
    /// For the report: the version you picked when the scanner asked.
    private(set) var picked: Version?

    /// Nothing about it needs you.
    var isClear: Bool { verdict == .sure && !nameDisagrees && !askVersion }
    /// The printings you are asked to choose from, when it can't tell; empty when there is nothing to ask.
    var choices: [String] {
        var different: [String] = []
        for case let printing? in versions.map(\.printing) where askVersion && !different.contains(printing) { different.append(printing) }
        return different.count > 1 ? different : []
    }

    /// Compared with the card it is now. `asks`: you haven't said yet which version it is.
    func judged(printing: String, name: String, asks: Bool) -> ScanRecord {
        var judged = self
        if !choices.isEmpty, !asks { judged.picked = versions.first { $0.printing == printing } }
        guard judged.mark == .none, let said = judged.picked ?? versions.first, let saw = said.printing, saw != printing else { return judged }
        judged.mark = said.name == name ? .wrongVersion : .wrongCard
        return judged
    }
}

/// How the last weeks' scans went, for a report when something is wrong. The scans themselves are in the database.
enum ScanLog {
    static let folder = Files.scans, daysKept = 14.0
    private static let file = folder.appending(path: "scans.json")

    static func photo(_ id: String) -> URL { folder.appending(path: "\(id).jpg") }
    /// Only the card, cut out of the photo and straight. Not there when it wasn't clear where the card lies.
    static func card(_ id: String) -> URL { folder.appending(path: "\(id)-card.jpg") }

    static func load() -> [ScanRecord] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([ScanRecord].self, from: data)) ?? []
    }

    static func save(_ records: [ScanRecord]) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(records).write(to: file, options: .atomic)
    }

    /// Forgets scans, and their photos, of more than two weeks ago, unless they still wait to be added.
    static func tidy(_ records: [ScanRecord], waiting: Set<String>) -> [ScanRecord] {
        let kept = records.filter { waiting.contains($0.id.uuidString) || Date.now.timeIntervalSince($0.date) < daysKept * 24 * 3600 }
        let names = waiting.union(kept.map(\.id.uuidString))
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where file.pathExtension == "jpg" && !names.contains(String(file.lastPathComponent.prefix(UUID().uuidString.count))) {
            try? FileManager.default.removeItem(at: file)
        }
        return kept
    }

    /// A text to paste in the chat: counts, times and every scan that wasn't simply right.
    static func report(_ records: [ScanRecord], about phone: String) -> String {
        func percentile(_ values: [Double], _ p: Double) -> Int {
            let sorted = values.sorted()
            return sorted.isEmpty ? 0 : Int(sorted[min(sorted.count - 1, Int(Double(sorted.count) * p))])
        }
        func times(_ records: [ScanRecord], _ step: String) -> String {
            let values = records.compactMap { $0.milliseconds[step] }
            return "\(percentile(values, 0.5)) / \(percentile(values, 0.9)) / \(Int(values.max() ?? 0))"
        }
        let known = records.filter { $0.picturesDownloaded == 0 }
        var lines = [
            "Fort Mox scans, \(phone)",
            "Scans: \(records.count), sure \(records.count { $0.verdict == .sure }), check \(records.count { $0.verdict == .check }), not found \(records.count { $0.verdict == .none })",
            "Asked for the version: \(records.count { $0.askVersion })",
            "Marked wrong card: \(records.count { $0.mark == .wrongCard }) (sure: \(records.count { $0.mark == .wrongCard && $0.verdict == .sure })), wrong version: \(records.count { $0.mark == .wrongVersion }) (without asking: \(records.count { $0.mark == .wrongVersion && !$0.askVersion }))",
            "Milliseconds, middle / 9 in 10 / slowest:",
            "  all scans: \(times(records, "total"))",
            "  nothing to download (\(known.count)): \(times(known, "total"))",
        ]
        for step in Set(records.flatMap { $0.milliseconds.keys }).subtracting(["total"]).sorted() { lines.append("  \(step): \(times(records, step))") }
        lines.append("Pictures compared: \(percentile(records.map { Double($0.picturesChecked) }, 0.5)) / \(percentile(records.map { Double($0.picturesChecked) }, 0.9))")
        lines.append("Heat: \(Set(records.map(\.heat)).sorted().joined(separator: ", ")), most memory \(records.map(\.megabytes).max() ?? 0) MB")
        lines.append("Lenses: \(Set(records.map { "\($0.lens) \($0.zoom)x" }).sorted().joined(separator: ", "))")
        lines.append("Not simply right:")
        for r in records where r.verdict != .sure || r.mark != .none || r.askVersion || r.nameDisagrees {
            lines.append("  \(r.id.uuidString.prefix(4)) \(r.verdict.rawValue), \(r.versions.first?.label ?? "-")"
                + (r.mark == .none ? "" : ", \(r.mark.rawValue)")
                + (r.askVersion ? ", asked among \(r.versions.count)" + (r.picked.map { ", picked \($0.set.uppercased()) \($0.number)" } ?? "") : "")
                + (r.nameDisagrees ? ", name differs" : "")
                + (r.namesRead.isEmpty ? "" : ", read \(r.namesRead.prefix(2).joined(separator: " | "))"))
        }
        return lines.joined(separator: "\n")
    }
}
