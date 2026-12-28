import CryptoKit
import Foundation

struct NotionTaskError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct NotionActionID: Hashable, Sendable {
    let meeting: String
    let item: String

    static func meetingKey(_ source: String) -> String { "OpenOats action: " + hash(source) + "/" }

    init(meeting: String, text: String, occurrence: Int) {
        self.meeting = meeting
        item = meeting + Self.hash("\(text)\n\(occurrence)")
    }

    private static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

struct NotionTask: Identifiable, Equatable, Sendable {
    let id: UUID
    let title: String
    let status: String
    let revision: String
    let marker: String?
    var done: Bool { status == NotionTasks.done }
    var url: URL {
        URL(string: "https://www.notion.so/" + id.uuidString.replacingOccurrences(of: "-", with: "").lowercased())!
    }

    static func parseID(_ input: String) -> UUID? {
        let input = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = uuid(input) { return id }
        guard let url = URL(string: input), url.scheme == "https",
              let host = url.host?.lowercased(),
              host == "notion.so" || host.hasSuffix(".notion.so") || host.hasSuffix(".notion.site")
        else { return nil }
        return uuid(url.lastPathComponent) ?? uuid(String(url.lastPathComponent.suffix(32)))
    }

    private static func uuid(_ value: String) -> UUID? {
        if let result = UUID(uuidString: value) { return result }
        guard value.count == 32, value.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) })
        else { return nil }
        let chars = Array(value)
        let dashed = [0..<8, 8..<12, 12..<16, 16..<20, 20..<32].map { String(chars[$0]) }.joined(separator: "-")
        return UUID(uuidString: dashed)
    }
}

/// Uses the same policy and revision preflight as the rest of the user's workspace.
struct NotionTaskPolicy: Sendable {
    let folder: URL
    let workspace: UUID
    let source: UUID

    init(folder: URL) throws {
        self.folder = folder
        let config = folder.appendingPathComponent("ownership.json")
        let policy = try JSONSerialization.jsonObject(with: Data(contentsOf: config)) as? [String: Any]
        let entities = policy?["entities"] as? [String: Any]
        let tasks = entities?["tasks"] as? [String: Any]
        let binding = tasks?["binding"] as? [String: Any]
        guard tasks?["owner"] as? String == "notion",
              let workspace = (policy?["notion_workspace"] as? String).flatMap(UUID.init(uuidString:)),
              let source = (binding?["data_source_id"] as? String).flatMap(UUID.init(uuidString:)),
              FileManager.default.isReadableFile(atPath: folder.appendingPathComponent("ownership.py").path)
        else { throw NotionTaskError("Choose the system folder with a verified Notion Tasks binding.") }
        self.workspace = workspace
        self.source = source
    }

    func authorize(expected: NotionTask, current: NotionTask, property: String, value: String) throws {
        let request: [String: Any] = [
            "entity": "tasks", "mode": "canonical", "destination": "notion",
            "actor": "user_action", "operation": "update",
            "canonical": [
                "system": "notion", "workspace_id": workspace.uuidString.lowercased(),
                "data_source_id": source.uuidString.lowercased(), "record_id": current.id.uuidString.lowercased()
            ],
            "expected_revision": expected.revision, "current_revision": current.revision,
            "patch": [property: value]
        ]
        let process = Process()
        let input = Pipe()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = [folder.appendingPathComponent("ownership.py").path, "authorize", "--request", "-"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let data = try JSONSerialization.data(withJSONObject: request)
        try process.run()
        try input.fileHandleForWriting.write(contentsOf: data)
        try input.fileHandleForWriting.close()
        let result = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let response = (try? JSONSerialization.jsonObject(with: result)) as? [String: Any]
        guard process.terminationStatus == 0, response?["allowed"] as? Bool == true
        else {
            throw NotionTaskError(expected.revision != current.revision
                ? "The Notion task changed. Refresh it before trying again."
                : "The workspace ownership check rejected the update.")
        }
    }
}

actor NotionTasks {
    static let done = "done ✅"
    static let backlog = "backlog"
    static let markerPrefix = "OpenOats action: "

    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)
    private let policy: NotionTaskPolicy
    private let token: String
    private let transport: Transport
    private var writing = false

    init(policy: NotionTaskPolicy, token: String, transport: @escaping Transport = { request in
        try await URLSession.shared.data(for: request)
    }) {
        self.policy = policy
        self.token = token
        self.transport = transport
    }

    func verify() async throws {
        let data = try await request("GET", "data_sources/" + policy.source.uuidString.lowercased())
        let fields = data["properties"] as? [String: [String: Any]] ?? [:]
        let status = fields["Status"]?["status"] as? [String: Any]
        let options = status?["options"] as? [[String: Any]] ?? []
        let names = Set(options.compactMap { $0["name"] as? String })
        guard (data["id"] as? String).flatMap(UUID.init(uuidString:)) == policy.source,
              fields["Task"]?["type"] as? String == "title",
              fields["Notes"]?["type"] as? String == "rich_text",
              names.isSuperset(of: [Self.done, Self.backlog])
        else { throw NotionTaskError("The configured Notion Tasks database has an unexpected schema.") }
    }

    func links(meeting: String) async throws -> [String: NotionTask] {
        var links: [String: NotionTask] = [:]
        for task in try await matching(meeting) {
            guard let marker = task.marker, marker.hasPrefix(meeting) else { continue }
            guard links.updateValue(task, forKey: marker) == nil
            else { throw NotionTaskError("Two Notion tasks are linked to the same action item. Resolve the duplicate in Notion.") }
        }
        return links
    }

    func task(_ id: UUID) async throws -> NotionTask {
        try await page(id).task
    }

    func setLink(_ action: NotionActionID, to expected: NotionTask, linked: Bool) async throws -> NotionTask {
        guard !writing else { throw NotionTaskError("Wait for the current Notion update to finish.") }
        writing = true
        defer { writing = false }

        if linked {
            let existing = try await matching(action.item)
            guard existing.allSatisfy({ $0.id == expected.id })
            else { throw NotionTaskError("This action item is already linked to another task.") }
        }
        let (current, rawNotes) = try await page(expected.id)
        guard current.marker == (linked ? nil : action.item)
        else { throw NotionTaskError("This Notion task already has a link or its link changed. Refresh and try again.") }
        guard rawNotes.count < 25 else { throw NotionTaskError("The Notion Notes property is too long to link safely.") }
        var notes = rawNotes.filter { ($0["plain_text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) != action.item }
            .map { $0.filter { !["plain_text", "href"].contains($0.key) } }
        if linked {
            notes.append(["type": "text", "text": ["content": (notes.isEmpty ? "" : "\n") + action.item],
                          "annotations": ["code": true]])
        }
        return try await update(expected: expected, current: current, property: "Notes",
                                value: notes.compactMap { ($0["text"] as? [String: Any])?["content"] as? String }.joined(),
                                patch: ["rich_text": notes]) {
            $0.marker == (linked ? action.item : nil)
        }
    }

    func complete(_ action: NotionActionID, task expected: NotionTask, done: Bool) async throws -> NotionTask {
        guard !writing else { throw NotionTaskError("Wait for the current Notion update to finish.") }
        writing = true
        defer { writing = false }

        let (current, _) = try await page(expected.id)
        guard current.marker == action.item
        else { throw NotionTaskError("The Notion task link changed. Refresh before trying again.") }
        let status = done ? Self.done : Self.backlog
        return try await update(expected: expected, current: current, property: "Status",
                                value: status, patch: ["status": ["name": status]]) { $0.status == status && $0.marker == action.item }
    }

    private func update(expected: NotionTask, current: NotionTask, property: String, value: String,
                        patch: [String: Any], verified: (NotionTask) -> Bool) async throws -> NotionTask {
        try policy.authorize(expected: expected, current: current, property: property, value: value)
        let path = "pages/" + current.id.uuidString.lowercased()
        _ = try await request("PATCH", path, ["properties": [property: patch]])
        let confirmed = try await page(current.id).task
        guard verified(confirmed) else { throw NotionTaskError("Could not verify the update in Notion. Refresh to check the task.") }
        return confirmed
    }

    private func matching(_ text: String) async throws -> [NotionTask] {
        var results: [NotionTask] = []
        var cursor: String?
        repeat {
            var query: [String: Any] = ["filter": ["property": "Notes", "rich_text": ["contains": text]]]
            if let cursor { query["start_cursor"] = cursor }
            let response = try await request("POST", "data_sources/" + policy.source.uuidString.lowercased() + "/query", query)
            guard let rows = response["results"] as? [[String: Any]], let hasMore = response["has_more"] as? Bool
            else { throw NotionTaskError("Notion returned an invalid list of tasks.") }
            results += try rows.map { try decodePage($0).task }
            let next = response["next_cursor"] as? String
            guard !hasMore || (next != nil && next != cursor)
            else { throw NotionTaskError("Notion returned an incomplete list of tasks.") }
            cursor = hasMore ? next : nil
        } while cursor != nil
        return results
    }

    private func page(_ id: UUID) async throws -> (task: NotionTask, notes: [[String: Any]]) {
        let data = try await request("GET", "pages/" + id.uuidString.lowercased())
        let page = try decodePage(data)
        guard page.task.id == id else { throw NotionTaskError("Notion returned a different task.") }
        return page
    }

    private func decodePage(_ data: [String: Any]) throws -> (task: NotionTask, notes: [[String: Any]]) {
        let parent = data["parent"] as? [String: Any]
        let fields = data["properties"] as? [String: [String: Any]] ?? [:]
        guard (parent?["data_source_id"] as? String).flatMap(UUID.init(uuidString:)) == policy.source,
              let id = (data["id"] as? String).flatMap(UUID.init(uuidString:)),
              let revision = data["last_edited_time"] as? String,
              data["archived"] as? Bool != true, data["in_trash"] as? Bool != true,
              let title = fields["Task"]?["title"] as? [[String: Any]],
              let status = (fields["Status"]?["status"] as? [String: Any])?["name"] as? String,
              let notes = fields["Notes"]?["rich_text"] as? [[String: Any]]
        else { throw NotionTaskError("This page is not an active task in the configured Notion Tasks database.") }
        let name = title.compactMap { $0["plain_text"] as? String }.joined()
        let markers = notes.compactMap { ($0["plain_text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.hasPrefix(Self.markerPrefix) }
        guard markers.count <= 1 else { throw NotionTaskError("This task has more than one OpenOats link.") }
        return (NotionTask(id: id, title: name.isEmpty ? "Untitled task" : name, status: status, revision: revision,
                           marker: markers.first), notes)
    }

    private func request(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> [String: Any] {
        let url = URL(string: "https://api.notion.com/v1/" + path)!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = method
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("2025-09-03", forHTTPHeaderField: "Notion-Version")
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await transport(request)
        guard let http = response as? HTTPURLResponse else { throw NotionTaskError("Notion did not return a response.") }
        switch http.statusCode {
        case 200...299:
            guard let document = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { throw NotionTaskError("Notion returned an unexpected response.") }
            return document
        case 401: throw NotionTaskError("Notion rejected the integration token.")
        case 403, 404:
            let resource = path.hasPrefix("data_sources/") ? "the configured Tasks database" : "this task"
            throw NotionTaskError("Notion could not access " + resource + " (HTTP \(http.statusCode)). Check the token’s workspace and page access.")
        case 409: throw NotionTaskError("The Notion task changed during the update. Refresh before trying again.")
        case 429: throw NotionTaskError("Notion is busy. Try again shortly.")
        default: throw NotionTaskError("Notion request failed (HTTP \(http.statusCode)).")
        }
    }
}
