import Foundation

public enum MeetingActions {
    public static func isActionHeading(_ heading: String) -> Bool {
        let name = heading.trimmingCharacters(in: CharacterSet(charactersIn: "#* :")).lowercased()
        return ["action items", "next steps", "follow-ups", "tasks", "action points"].contains(name)
    }

    public static func openLines(in markdown: String) -> [String] {
        var active = false
        var results: [String] = []
        for raw in Frontmatter.body(markdown).components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") {
                let name = line.trimmingCharacters(in: CharacterSet(charactersIn: "#* :")).lowercased()
                if name == "transcript" { break }
                active = isActionHeading(name)
            } else if active, let match = line.firstMatch(of: /^[-*+]\s+\[ \]\s+(.+)$/) {
                results.append("- [ ] " + String(match.1))
            }
        }
        return results
    }

    public static func emailText(_ line: String) -> String {
        String(line.dropFirst(6))
            .replacing(/(?i)\[owner::\s*([^\]]+)\]/) { " (owner: " + $0.1 + ")" }
            .replacing(/(?i)\[due::\s*([^\]]+)\]/) { " (due: " + $0.1 + ")" }
            .replacingOccurrences(of: "  (", with: " (")
    }
}
