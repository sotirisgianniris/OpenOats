import Foundation
import EventKit
import OatsCore

enum PostCallEmail {
    static let enabledKey = "postCallEmail.enabled"
    static func prepare(_ folder: MeetingFolder) throws {
        guard UserDefaults.standard.bool(forKey: enabledKey) else { return }
        try Data()
            .write(to: folder.url.appendingPathComponent("action-email.pending"), options: .withoutOverwriting)
    }

    static func deliver(_ folder: MeetingFolder) async throws {
        let pending = folder.url.appendingPathComponent("action-email.pending")
        guard FileManager.default.fileExists(atPath: pending.path),
              let status = try? folder.readStatus(), status.state == .done else { return }
        let notes = folder.readCheckpoint("notes", as: Notes.self)
        let tasks = MeetingActions.openLines(in: notes?.markdown ?? "")
        guard UserDefaults.standard.bool(forKey: enabledKey), !tasks.isEmpty else {
            try FileManager.default.removeItem(at: pending)
            return
        }
        let recipients = accounts(for: status.startedAt, end: status.endedAt ?? status.startedAt)
        guard !recipients.isEmpty else {
            try FileManager.default.removeItem(at: pending)
            throw NSError(domain: "PostCallEmail", code: 1, userInfo: [NSLocalizedDescriptionKey: "Couldn’t identify your account on a matching calendar invitation."])
        }
        let title = status.title ?? notes?.title ?? "Meeting"
        let subject = "Action items · " + title.components(separatedBy: .newlines).joined(separator: " ")
        let body = title + "\n" + status.startedAt.formatted(date: .abbreviated, time: .shortened)
            + "\n\n" + tasks.map { "• " + MeetingActions.emailText($0) }.joined(separator: "\n\n")
        // Claim before contacting Mail. A crash after Mail accepts must never replay a send.
        let claimed = folder.url.appendingPathComponent("action-email.claimed")
        try FileManager.default.moveItem(at: pending, to: claimed)
        try await Task.detached {
            let process = Process(), errors = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-l", "JavaScript", "-e", script, "--", subject, body] + recipients
            process.standardError = errors
            try process.run()
            let detail = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                throw NSError(domain: "PostCallEmail", code: Int(process.terminationStatus),
                              userInfo: [NSLocalizedDescriptionKey: String(decoding: detail, as: UTF8.self)])
            }
        }.value
        try FileManager.default.removeItem(at: claimed)
    }

    private static func accounts(for start: Date, end: Date) -> [String] {
        guard CalendarTitles.allowed, end > start else { return [] }
        let store = EKEventStore()
        let interval = DateInterval(start: start, end: end)
        let events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
        let eligible = events.filter { event in
            guard let candidate = CalendarEvent(event) else { return false }
            return CalendarEvent.title(for: interval, in: [candidate]) != nil
        }
        // Copies of the invitation can live on multiple accounts. Avoid choosing
        // between unrelated invitations overlapping the same recording.
        let groups = Dictionary(grouping: eligible) { event in
            (CalendarTitles.joinURL(for: event)?.absoluteString ?? event.calendarItemExternalIdentifier ?? event.calendarItemIdentifier) + "/" + String(event.startDate.timeIntervalSince1970)
        }
        guard groups.count == 1, let copies = groups.values.first else { return [] }
        var result = Set<String>()
        for event in copies {
            let people = (event.attendees ?? []) + [event.organizer].compactMap { $0 }
            for person in people where person.isCurrentUser && person.participantStatus != .declined {
                let url = person.url
                guard url.scheme?.lowercased() == "mailto",
                      let address = String(url.absoluteString.dropFirst(7)).removingPercentEncoding else { continue }
                result.insert(address.lowercased())
            }
        }
        return result.sorted()
    }

    static let script = #"""
    function run(args) {
        const mail = Application("com.apple.mail");
        const addresses = args.slice(2);
        if (!addresses.length || !addresses.every(a => /^[^\s<>,;@]+@[^\s<>,;@]+\.[^\s<>,;@]+$/.test(a)))
            throw Error("Invalid meeting account address.");
        const message = mail.OutgoingMessage({subject: args[0], content: args[1], visible: false});
        mail.outgoingMessages.push(message);
        for (const address of addresses) message.bccRecipients.push(mail.BccRecipient({address}));
        if (!mail.send(message)) throw Error("Apple Mail did not accept the message.");
    }
    """#
}
