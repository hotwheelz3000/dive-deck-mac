import Foundation

enum DecisionService: String, Codable, CaseIterable, Sendable {
    case shared, typeSafe, separate

    var label: String {
        switch self {
        case .shared: "Use task server"
        case .typeSafe: "TypeSafe Jev"
        case .separate: "Separate gateway"
        }
    }

    var defaultID: String { self == .typeSafe ? "jev-latest" : "typesafe/jev-latest" }
}

extension DecisionSettings {
    var source: DecisionService { service ?? .shared }

    var keyScope: String? {
        guard source != .shared, let url = try? endpoint(sharedBase: "") else { return nil }
        return "Jev · " + url.absoluteString
    }

    func endpoint(sharedBase: String) throws -> URL {
        if source == .typeSafe { return URL(string: "https://api.typesafe.ai/v1/systemone")! }
        let base = source == .shared ? sharedBase : gateway ?? ""
        guard let scope = VideoEndpoint.scope(base), var url = URL(string: scope),
              source == .shared || VideoEndpoint.permitsKey(base) else {
            throw ObservationError("Enter an HTTPS gateway base URL or a loopback address.")
        }
        url.deleteLastPathComponent()
        url.deleteLastPathComponent()
        if url.lastPathComponent == "decisions" { url.deleteLastPathComponent() }
        url.appendPathComponent("decisions")
        return url
    }

    static func initial(for provider: ModelProvider) -> Self {
        provider.customServer ? .init() : .init(enabled: false, model: "jev-latest", service: .typeSafe)
    }
}

/// Only categorical observations reach this service. There is deliberately
/// no parameter for task text, OCR, window titles, images or account tokens.
struct DecisionConnection: Sendable {
    let model: String
    let source: DecisionService
    private let request: URLRequest

    init(settings: DecisionSettings, provider: ModelProvider, baseURL: String, planner: String,
         sharedKey: String, separateKey: String) throws {
        guard let model = settings.modelID(for: planner) else {
            throw ObservationError("Enable a decision model and enter its model ID.")
        }
        let source = settings.source
        guard source != .shared || (provider.customServer && provider.accepts(baseURL)) else {
            throw ObservationError("Select TypeSafe or a separate decision gateway with this provider.")
        }
        let url = try settings.endpoint(sharedBase: baseURL)
        let key = (source == .shared ? sharedKey : separateKey).trimmingCharacters(in: .whitespacesAndNewlines)
        guard source != .typeSafe || !key.isEmpty else {
            throw ObservationError("Enter a TypeSafe API key for Jev.")
        }
        let keys = [sharedKey, separateKey].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !keys.contains(where: { !$0.isEmpty && (model.contains($0) || url.absoluteString.contains($0)) }),
              key.isEmpty || (VideoEndpoint.permitsKey(url.absoluteString) &&
                key.rangeOfCharacter(from: .controlCharacters) == nil) else {
            throw ObservationError("Check the decision URL and API key. Remote keys require HTTPS.")
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
        request.httpShouldHandleCookies = false
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !key.isEmpty { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
        self.request = request
        self.model = model
        self.source = source
    }

    func route(_ evidence: RecoveryEvidence, session: URLSession) async throws -> RecoveryRoute {
        var request = request
        let state = String(decoding: try JSONEncoder().encode(evidence), as: UTF8.self)
        let instructions = """
        Choose the next recovery strategy for a Mac assistant. For a blocked or retried action choose replan.
        For a missing window choose wait. For no menu items or unchanged controls choose inspect to gather evidence.
        """
        let body: [String: Any]
        if source == .typeSafe {
            let criteria = ["wait": "Allow a new window time to appear.",
                            "inspect": "Look for more evidence on an unchanged screen or in a menu.",
                            "replan": "Try another approach after a blocked or retried action."]
            let question: [String: Any] = ["type": "choice", "instructions": instructions, "criteria": criteria]
            body = ["model": model, "state": state, "questions": ["next": question]]
        } else {
            let question: [String: Any] = ["name": "next", "type": "choice", "instructions": instructions,
                                           "choices": RecoveryRoute.allCases.map { ["value": $0.rawValue] }]
            body = ["model": model, "questions": [question],
                    "input": [["type": "message", "role": "user", "content": [["type": "input_text", "text": state]]]]]
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        try Task.checkCancellation()
        let data: Data
        let response: URLResponse
        do { (data, response) = try await session.data(for: request, delegate: NoModelRedirects()) }
        catch {
            try Task.checkCancellation()
            throw ObservationError("Couldn’t reach the decision server.")
        }
        try Task.checkCancellation()
        guard let response = response as? HTTPURLResponse else { throw ObservationError("No HTTP response.") }
        guard response.statusCode == 200 else {
            throw ObservationError("Decision service returned HTTP \(response.statusCode). Check the endpoint, model and key.")
        }
        struct Answer: Decodable { let choice: RecoveryRoute }
        struct Direct: Decodable { let answers: [String: Answer] }
        struct Gateway: Decodable { let answers: [Answer] }
        if source == .typeSafe {
            if let result = try? JSONDecoder().decode(Direct.self, from: data),
               let route = result.answers["next"]?.choice { return route }
        } else if let answers = try? JSONDecoder().decode(Gateway.self, from: data).answers,
                  answers.count == 1 { return answers[0].choice }
        throw ObservationError("The service returned no usable decision.")
    }
}
