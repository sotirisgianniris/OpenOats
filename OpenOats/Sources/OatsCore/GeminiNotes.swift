import Foundation

/// The Gemini Notes backend: `POST …/models/<model>:generateContent` with the notes prompt as the system instruction.
public struct GeminiNotes: NotesBackend {
    public static let defaultModel = "gemini-helium"
    public var address: String
    public var model: String
    public var apiKey: String?
    public var contextTokens: Int
    public var client: CloudClient

    public var name: String { "gemini:\(model)" }

    public init(_ setup: BackendSetup<NotesBackendType>, session: URLSession = URLSession(configuration: .ephemeral)) {
        address = setup.address ?? GeminiTranscription.defaultAddress
        model = setup.model ?? Self.defaultModel
        apiKey = setup.apiKey?.isEmpty == false ? setup.apiKey : nil
        contextTokens = setup.contextTokens
        client = CloudClient(backend: "Gemini", session: session)
    }

    public func complete(system: String, user: String) async throws -> String {
        try await answer(system: system, user: user, tools: []) { _, _ in
            throw CloudError.badResponse(backend: "Gemini")
        }
    }

    /// Only the read-only meeting tools supplied by the caller are available to chat.
    public func answer(system: String, user: String, tools: [(name: String, description: String, schema: Data)],
                       run: @MainActor @Sendable (String, String) async throws -> String) async throws -> String {
        var base = address.trimmingCharacters(in: .whitespaces)
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: base), url.scheme?.hasPrefix("http") == true, url.host() != nil else { throw CloudError.badAddress(address) }
        guard let apiKey else { throw CloudError.invalidKey(backend: client.backend) }
        let declarations: [[String: Any]] = try tools.map { tool in
            let schema = try JSONSerialization.jsonObject(with: tool.schema) as? [String: Any]
            guard var schema else { throw CloudError.badResponse(backend: client.backend) }
            schema.removeValue(forKey: "x-order")
            return ["name": tool.name, "description": tool.description, "parametersJsonSchema": schema]
        }
        var contents: [[String: Any]] = [["role": "user", "parts": [["text": user]]]]
        var request = URLRequest(url: url.appendingPathComponent("models/\(model):generateContent"), timeoutInterval: 600)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")

        for round in 0...4 {
            try Task.checkCancellation()
            var body: [String: Any] = [
                "systemInstruction": ["parts": [["text": system]]],
                "contents": contents,
            ]
            if !tools.isEmpty { body["tools"] = [["functionDeclarations": declarations]] }
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let data = try await client.send(request)
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            guard let candidate = (json?["candidates"] as? [[String: Any]])?.first,
                  let content = candidate["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]]
            else { throw CloudError.badResponse(backend: client.backend) }
            let calls = parts.compactMap { $0["functionCall"] as? [String: Any] }
            if calls.isEmpty {
                let text = parts.compactMap { $0["thought"] as? Bool == true ? nil : $0["text"] as? String }.joined()
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { throw NotesError.empty }
                return text
            }
            guard round < 4, calls.count <= 8 else { throw CloudError.badResponse(backend: client.backend) }
            // Replay the complete model turn, including Gemini's opaque thought signatures.
            contents.append(content)
            var replies: [[String: Any]] = []
            for call in calls {
                guard let name = call["name"] as? String, tools.contains(where: { $0.name == name }),
                      let args = call["args"] as? [String: Any] else { throw CloudError.badResponse(backend: client.backend) }
                let arguments = String(decoding: try JSONSerialization.data(withJSONObject: args), as: UTF8.self)
                let result = try await run(name, arguments)
                var reply: [String: Any] = ["name": name, "response": ["result": result]]
                if let id = call["id"] as? String { reply["id"] = id }
                replies.append(["functionResponse": reply])
            }
            contents.append(["role": "user", "parts": replies])
        }
        throw CloudError.badResponse(backend: client.backend)
    }
}
