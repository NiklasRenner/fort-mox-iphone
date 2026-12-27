import Foundation
import JavaScriptCore

/// The rules for search, prices, decks, orders and scans, for native pages. They are the same ones the web pages use
/// (web/src/phone), run here by the iPhone's own JavaScript engine without a web page. What can be asked, and the types of
/// the answers, are made from web/src/native/rules.ts: see build/rule-types/RuleTypes.swift.
final class Rules: @unchecked Sendable {
    /// After every change that went through; called on the main thread.
    var onChange: (@MainActor () -> Void)?

    /// What a rule without an answer gives.
    struct Nothing: Decodable {}

    private typealias Answered = @convention(block) (String) -> Void
    private typealias Asked = @convention(block) (String, JSValue, JSValue) -> Void

    private let vault: Vault
    /// Asks the repository of the cloud backup; only App/Cloud.swift has one.
    private let git: ((String) throws -> String)?
    /// Everything in `engine` happens here; the database works elsewhere meanwhile.
    private let queue = DispatchQueue(label: "rules", qos: .userInitiated)
    private lazy var engine = makeEngine()

    init(vault: Vault, git: ((String) throws -> String)? = nil) { (self.vault, self.git) = (vault, git) }

    /// See main.ts for the other side.
    private func makeEngine() -> JSContext {
        let engine = JSContext()!, phone = JSValue(newObjectIn: engine)!
        let query: Asked = { [weak self] request, done, failed in self?.work(done, failed) { try $0.query(request) } }
        let change: Asked = { [weak self] request, done, failed in
            self?.work(done, failed) { vault in
                let answer = try vault.change(request)
                Task { @MainActor in self?.onChange?() }
                return answer
            }
        }
        let git: Asked = { [weak self] request, done, failed in
            self?.work(done, failed) { [weak self] _ in
                guard let git = self?.git else { throw Problem("There is no repository here.") }
                return try git(request)
            }
        }
        let random: @convention(block) () -> Double = { Double(UInt32.random(in: .min ... .max)) }
        for (name, block) in [("query", Self.object(query)), ("change", Self.object(change)), ("git", Self.object(git)), ("random", Self.object(random))] {
            phone.setObject(block, forKeyedSubscript: name as NSString)
        }
        engine.setObject(phone, forKeyedSubscript: "phone" as NSString)
        let script = Bundle.main.resourceURL!.appending(path: "rules/rules.js")
        engine.evaluateScript(try! String(contentsOf: script, encoding: .utf8), withSourceURL: script)
        if let problem = engine.exception { fatalError("rules.js: \(problem)") }
        return engine
    }

    /// JavaScript takes a Swift block only as an object.
    private static func object<Block>(_ block: Block) -> AnyObject { unsafeBitCast(block, to: AnyObject.self) }

    private func work(_ done: JSValue, _ failed: JSValue, _ work: @escaping (Vault) throws -> String) {
        DispatchQueue.global(qos: .userInitiated).async { [vault, queue] in
            let result = Result { try work(vault) }
            queue.async {
                switch result {
                case .success(let answer): done.call(withArguments: [answer])
                case .failure(let why): failed.call(withArguments: [why.localizedDescription])
                }
            }
        }
    }

    /// Asks a rule by name; RuleTypes.swift has a function for each.
    func ask<Answer: Decodable>(_ what: String, _ values: (any Encodable)?...) async throws -> Answer {
        let given = String(decoding: try JSONEncoder().encode(Values(all: values)), as: UTF8.self)
        let answer: String = try await withCheckedThrowingContinuation { waiting in
            queue.async { [self] in
                let done: Answered = { waiting.resume(returning: $0) }
                let failed: Answered = { waiting.resume(throwing: Problem($0)) }
                engine.objectForKeyedSubscript("ask").call(withArguments: [what, given, Self.object(done), Self.object(failed)])
                if let problem = engine.exception {
                    engine.exception = nil
                    waiting.resume(throwing: Problem("\(what): \(problem)"))
                }
            }
        }
        return try JSONDecoder().decode(Answer.self, from: Data(answer.utf8))
    }

    private struct Values: Encodable {
        let all: [(any Encodable)?]
        func encode(to encoder: any Encoder) throws {
            var list = encoder.unkeyedContainer()
            for value in all {
                if let value { try list.encode(value) } else { try list.encodeNil() }
            }
        }
    }
}
