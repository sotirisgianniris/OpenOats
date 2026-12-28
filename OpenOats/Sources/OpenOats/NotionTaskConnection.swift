import OatsCore
import SwiftUI

@MainActor
final class NotionTaskConnection: ObservableObject {
    static let shared = NotionTaskConnection()
    static let policyKey = "workspace.notion.policyFolder"
    static let tokenKey = "workspace.notion.tasksToken"

    @Published private(set) var client: NotionTasks?
    @Published private(set) var policyFolder: String
    private let settings = SettingsStore()

    private init() {
        policyFolder = settings.defaults.string(forKey: Self.policyKey) ?? ""
        if let token = settings.secrets.secret(Self.tokenKey), let policy = try? policy() {
            client = NotionTasks(policy: policy, token: token)
        }
    }

    private func policy() throws -> NotionTaskPolicy {
        guard !policyFolder.isEmpty else { throw NotionTaskError("Choose your workspace system folder.") }
        return try NotionTaskPolicy(folder: URL(fileURLWithPath: policyFolder, isDirectory: true))
    }

    func chooseFolder(_ url: URL) throws {
        _ = try NotionTaskPolicy(folder: url)
        if url.path != policyFolder {
            disconnect()
            policyFolder = url.path
            settings.defaults.set(url.path, forKey: Self.policyKey)
        }
    }

    func connect(_ input: String) async throws {
        let token = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, !token.contains(where: \.isWhitespace)
        else { throw NotionTaskError("Enter the internal connection token from Notion.") }
        let candidate = try NotionTasks(policy: policy(), token: token)
        try await candidate.verify()
        settings.secrets.setSecret(token, Self.tokenKey)
        guard settings.secrets.secret(Self.tokenKey) == token
        else { throw NotionTaskError("The token could not be saved in the Mac Keychain.") }
        client = candidate
    }

    func disconnect() {
        settings.secrets.setSecret(nil, Self.tokenKey)
        client = nil
    }
}

struct NotionTaskConnectionSettings: View {
    @ObservedObject private var connection = NotionTaskConnection.shared
    @State private var token = ""
    @State private var pending = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()
            Text("Notion Tasks").font(Theme.uiStrong)
            if connection.client != nil {
                HStack {
                    Label("Connected to Notion Tasks", systemImage: "checkmark.circle")
                    Spacer()
                    Button("Disconnect", action: connection.disconnect)
                }
            } else {
                Text("Link meeting action items to existing tasks and update them in Notion.")
                    .font(Theme.meta).foregroundStyle(Theme.ink2)
                HStack {
                    Text(connection.policyFolder.isEmpty ? "Workspace system folder" : connection.policyFolder)
                        .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Choose Folder…", action: chooseFolder)
                }.disabled(pending)
                SecureField("Notion integration token", text: $token)
                    .disabled(pending)
                HStack {
                    Link("Notion developer connections", destination: URL(string: "https://www.notion.so/profile/integrations")!)
                    Spacer()
                    if pending { ProgressView().controlSize(.small) }
                    Button("Connect", action: connect)
                        .disabled(pending || connection.policyFolder.isEmpty || token.isEmpty)
                }
            }
            if let error { Text(error).font(Theme.meta).foregroundStyle(Theme.attention) }
        }
        .onChange(of: connection.client == nil) { error = nil }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url {
            do { try connection.chooseFolder(url); error = nil }
            catch { self.error = error.localizedDescription }
        }
    }

    private func connect() {
        pending = true
        error = nil
        Task {
            defer { pending = false }
            do { try await connection.connect(token); token = "" }
            catch { self.error = error.localizedDescription }
        }
    }
}

struct NotionActionLinkSheet: View {
    let title: String
    let client: NotionTasks
    let link: (NotionTask) async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @FocusState private var editing: Bool
    @State private var input = ""
    @State private var preview: NotionTask?
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Link to a Notion task").font(Theme.heading)
            Text(title).lineLimit(3).foregroundStyle(Theme.ink2)
            TextField("Paste a Notion task link", text: $input).focused($editing)
                .onChange(of: input) { preview = nil; error = nil }
                .disabled(busy)
            if let preview { Label(preview.title, systemImage: "doc.text") }
            if let error { Text(error).font(Theme.meta).foregroundStyle(Theme.attention) }
            Spacer(minLength: 0)
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(busy)
                Button(preview == nil ? "Find task" : "Link task", action: submit)
                    .keyboardShortcut(.defaultAction).disabled(busy || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .resizableDialog(minimum: CGSize(width: 440, height: 245), ideal: CGSize(width: 480, height: 260))
        .interactiveDismissDisabled(busy)
        .onAppear { editing = true }
    }

    private func submit() {
        guard let id = NotionTask.parseID(input) else {
            error = "Paste the link to a task page in your Notion Tasks database."
            return
        }
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                if let preview {
                    try await link(preview)
                    dismiss()
                } else {
                    preview = try await client.task(id)
                }
            } catch { self.error = error.localizedDescription }
        }
    }
}
