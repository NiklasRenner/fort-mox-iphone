import Foundation

/// What GitHub's Mac runs in a simulator before a build may go out: the real card list, and scans of drawn photos.
enum SimulatorCheck {
    private static let cards = [("ltr", "322"), ("5ed", "388"), ("mh3", "226"), ("aer", "175"), ("jou", "65"), ("dom", "241")]

    static func runIfAsked() {
        guard CommandLine.arguments.contains("--self-test") else { return }
        Task.detached {
            do {
                print("SELF-TEST\n\(SelfTest.run())")
                let list = try await CardListStore.update { _ in }
                print("Card list: \(list.printings) printings, downloaded in \(list.downloadSeconds) s, read in \(list.readSeconds) s")
                let scanner = try SendableScanner.make().value
                for (set, number) in cards {
                    let r = try scanner.scanDrawnPhoto(of: set, number: number)
                    let found = r.versions.map { "\($0.set) \($0.number)" }
                    print("\(set) \(number): sure \(r.verdict == .sure), found \(found), asks \(r.askVersion), \(Int(truncating: r.milliseconds["total"] ?? 0)) ms, \(r.picturesDownloaded) downloads")
                    guard r.verdict == .sure, found.contains("\(set) \(number)"), r.askVersion || found.first == "\(set) \(number)" else {
                        throw Problem(errorDescription: "wrong answer for \(set) \(number)")
                    }
                }
                print("SELF-TEST END")
                exit(0)
            } catch {
                print("Failed: \(error.localizedDescription)\nSELF-TEST END")
                exit(1)
            }
        }
    }
}
