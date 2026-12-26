import Foundation

/// How the app writes money, changes and days.
enum Format {
    /// 112336 -> "1.123,36 €"; nothing known: "–"
    static func money(_ cents: Int?) -> String {
        guard let cents else { return "–" }
        let amount = abs(cents)
        return "\(cents < 0 ? "−" : "")\(count(amount / 100)),\(amount % 100 < 10 ? "0" : "")\(amount % 100)\u{A0}€"
    }

    /// 97123 -> "97.123"
    static func count(_ number: Int) -> String {
        var digits = String(abs(number)), groups: [String] = []
        while digits.count > 3 {
            groups.insert(String(digits.suffix(3)), at: 0)
            digits.removeLast(3)
        }
        return (number < 0 ? "−" : "") + ([digits] + groups).joined(separator: ".")
    }

    /// "1 card", "3 cards"
    static func plural(_ number: Int, _ word: String) -> String { "\(count(number)) \(word)\(number == 1 ? "" : "s")" }

    /// 2.915 -> "2,92"
    static func decimal(_ value: Double, _ digits: Int = 2) -> String {
        String(format: "%.\(digits)f", value).replacingOccurrences(of: ".", with: ",")
    }

    /// "▲ 1,5%"; a change that rounds to nothing has no mark.
    static func change(_ percent: Double, digits: Int = 1) -> String {
        let text = decimal(abs(percent), digits)
        return "\(text.contains { ("1"..."9").contains($0) } ? percent > 0 ? "▲ " : "▼ " : "")\(text)%"
    }

    /// "▲ 13,64 €"
    static func change(cents: Int) -> String { (cents == 0 ? "" : cents > 0 ? "▲ " : "▼ ") + money(abs(cents)) }

    static func percent(from: Int?, to: Int?) -> Double? {
        guard let from, let to, from != 0 else { return nil }
        return Double(to - from) / Double(from) * 100
    }

    private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    /// "2026-12-25", or a moment on that day -> "25 Dec 2026"; without the year "25 Dec"
    static func day(_ iso: String, year: Bool = true) -> String {
        var text = iso
        if iso.count > 10, let moment = try? Date(iso.replacingOccurrences(of: "\\.\\d+", with: "", options: .regularExpression), strategy: .iso8601) { text = self.iso(moment) }
        let parts = text.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]) else { return iso }
        return "\(parts[2]) \(months[parts[1] - 1])" + (year ? " \(parts[0])" : "")
    }

    /// The calendar day here, as the database has it.
    static func iso(_ date: Date) -> String {
        let d = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", d.year!, d.month!, d.day!)
    }

    /// "12,5" typed as euro -> 1250
    static func cents(typed: String) -> Int? {
        guard let euro = Double(typed.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")), euro >= 0, euro < 1e7 else { return nil }
        return Int((euro * 100).rounded())
    }
}

/// The colour a picture is mostly about: the strongest hue, made deep enough that text stays readable on it.
enum ArtColor {
    /// Side of the tiny copy the colour is read from.
    static let side = 24
    private static let hues = 12

    /// `pixels` is r, g, b, a, r, g, ...
    static func strongest(_ pixels: [UInt8]) -> (red: Double, green: Double, blue: Double) {
        // per hue: red, green and blue summed by weight, and the weight; colourful pixels count most, grey ones hardly
        var sums = Array(repeating: [0.0, 0, 0, 0], count: hues)
        for i in stride(from: 0, to: pixels.count - 3, by: 4) {
            let rgb = pixels[i..<i + 3].map(Double.init), most = rgb.max()!, chroma = most - rgb.min()!, weight = chroma + 1
            let hue = Int(hue(rgb, most, chroma) * Double(hues)) % hues
            for c in 0..<3 { sums[hue][c] += rgb[c] * weight }
            sums[hue][3] += weight
        }
        var best = sums[0]
        for sum in sums where sum[3] > best[3] { best = sum }
        let color = best.prefix(3).map { $0 / max(best[3], 1) }, scale = 150 / max(color.max()!, 1) / 255
        return (color[0] * scale, color[1] * scale, color[2] * scale)
    }

    /// 0 to 1 round the colour circle; 0 for grey.
    private static func hue(_ rgb: [Double], _ most: Double, _ chroma: Double) -> Double {
        guard chroma > 0 else { return 0 }
        let sixth = most == rgb[0] ? (rgb[1] - rgb[2]) / chroma : most == rgb[1] ? (rgb[2] - rgb[0]) / chroma + 2 : (rgb[0] - rgb[1]) / chroma + 4
        return (sixth + 6).truncatingRemainder(dividingBy: 6) / 6
    }
}
