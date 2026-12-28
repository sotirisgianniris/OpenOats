import SwiftUI
import OatsCore

extension LibraryType {
    var tint: Color {
        switch color {
        case "blue": .blue
        case "green": .green
        case "orange": .orange
        case "pink": .pink
        default: .purple
        }
    }
}

struct TypeEditor: View {
    @State private var types: [LibraryType]
    @State private var confirming = false
    @State private var error: String?
    @FocusState private var focused: String?
    let original: [LibraryType]
    let entries: [MeetingEntry]
    let creating: Bool
    let save: ([LibraryType]) throws -> Void
    @Environment(\.dismiss) private var dismiss

    init(types: [LibraryType], entries: [MeetingEntry], creating: Bool = false,
         save: @escaping ([LibraryType]) throws -> Void) {
        original = types
        self.entries = entries
        self.creating = creating
        self.save = save
        _types = State(initialValue: creating ? [LibraryType(name: "", color: "blue")] : types)
    }

    private var updated: [LibraryType] { (creating ? original : []) + types }
    private var removed: Set<String> { Set(original.map(\.id)).subtracting(updated.map(\.id)) }
    private var affected: Int { entries.filter { removed.contains($0.typeID ?? "") }.count }
    private var warning: String? { LibraryType.validationError(updated) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(creating ? "New tag" : "Manage tags").font(.headline)
            if creating { Text("This tag will replace the current tag on this meeting.").foregroundStyle(.secondary) }
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach($types) { $type in
                            HStack {
                                Circle().fill(type.tint).frame(width: 9, height: 9)
                                TextField("Tag name", text: $type.name).focused($focused, equals: type.id)
                                Picker("Color", selection: $type.color) {
                                    ForEach(["blue","green","orange","pink","purple"], id: \.self) { Text($0.capitalized).tag($0) }
                                }.labelsHidden().frame(width: 105)
                                if !creating {
                                    Button(role: .destructive) {
                                        let id = type.id
                                        types.removeAll { $0.id == id }
                                    } label: { Image(systemName: "trash") }
                                    .buttonStyle(.borderless).help("Delete tag").accessibilityLabel("Delete " + type.name)
                                }
                            }.id(type.id)
                        }
                        if types.isEmpty { Text("No tags yet").foregroundStyle(.secondary) }
                    }.padding(4)
                }
                .onChange(of: types.count) { old, new in
                    if new > old, let id = types.last?.id { reader.scrollTo(id); focused = id }
                }
                .onAppear { if creating { focused = types.first?.id } }
            }
            if let message = error ?? warning {
                Text(message).font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                if !creating {
                    Button("Add tag", systemImage: "plus") { types.append(LibraryType(name: "", color: "blue")) }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(creating ? "Create and apply" : "Save") {
                    if removed.isEmpty { commit() } else { confirming = true }
                }.keyboardShortcut(.defaultAction).disabled(warning != nil)
            }
        }
        .padding(20).resizableDialog(minimum: CGSize(width: 390, height: creating ? 205 : 240), ideal: CGSize(width: 440, height: creating ? 215 : 350))
        .onChange(of: types) { error = nil }
        .alert("Delete tags from the library?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { commit() }
        } message: {
            Text("This removes \(removed.count) tag(s) from the picker and clears them from \(affected) meeting(s). Notes and transcripts stay intact.")
        }
    }

    private func commit() {
        do { try save(updated); dismiss() }
        catch { self.error = error.localizedDescription }
    }
}

extension LibraryType {
    static func validationError(_ tags: [LibraryType]) -> String? {
        let names = tags.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        if names.contains("") { return "Enter a name for each tag." }
        if Set(names).count != names.count { return "Each tag needs a unique name." }
        return nil
    }
}

extension SettingsStore {
    func saveTags(_ tags: [LibraryType], original: [LibraryType], entries: [MeetingEntry], target: MeetingEntry?) throws {
        if let message = LibraryType.validationError(tags) { throw WorkspaceError(message) }
        guard original == libraryTypes else { throw WorkspaceError("Tags changed. Reopen the editor and try again.") }
        var normalized = tags
        for index in normalized.indices {
            normalized[index].name = normalized[index].name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let data = try JSONEncoder().encode(normalized)
        let removed = Set(original.map(\.id)).subtracting(tags.map(\.id))
        let changes = target.map { [$0] } ?? entries.filter { removed.contains($0.typeID ?? "") }
        let replacement = target == nil ? "" : (tags.last?.id ?? "")
        var changed: [MeetingEntry] = []
        do {
            for entry in changes {
                guard !entry.isBusy else { throw MeetingError.busy }
                guard let file = entry.meetingFile, Library.typeID(file) == entry.typeID else {
                    throw WorkspaceError("A meeting changed. Reopen the editor and try again.")
                }
                try Library.setType(replacement, file: file, folder: entry.folder)
                changed.append(entry)
            }
        } catch {
            var failed = false
            for entry in changed.reversed() {
                guard let file = entry.meetingFile, Library.typeID(file) == replacement else { failed = true; continue }
                do { try Library.setType(entry.typeID ?? "", file: file, folder: entry.folder) }
                catch { failed = true }
            }
            if failed { throw WorkspaceError("Some tag changes could not be undone. Review the affected meetings.") }
            throw error
        }
        defaults.set(data, forKey: "libraryTypes")
    }
}

extension SettingsStore {
    var libraryTypes: [LibraryType] {
        defaults.data(forKey: "libraryTypes").flatMap { try? JSONDecoder().decode([LibraryType].self, from: $0) } ?? LibraryType.initial
    }
}

extension View {
    @ViewBuilder func libraryGlass() -> some View {
        if #available(macOS 26, *) { self.glassEffect(.regular, in: .capsule) }
        else { self.background(.regularMaterial, in: Capsule()) }
    }
}

extension View {
    @ViewBuilder func calendarGlass(radius: CGFloat) -> some View {
        if #available(macOS 26, *) {
            glassEffect(.regular, in: RoundedRectangle(cornerRadius:radius))
        } else {
            background(.regularMaterial,in:RoundedRectangle(cornerRadius:radius))
        }
    }
}
