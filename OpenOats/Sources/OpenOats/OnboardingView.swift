import SwiftUI
import Contacts
import UserNotifications

/// The one onboarding screen, shown at launch until the recording-consent acknowledgement is stored.
struct OnboardingView: View {
    static let windowID = "onboarding"
    @ObservedObject var model: SettingsModel
    @ObservedObject private var app = AppModel.shared
    @State private var consent = false
    @State private var appeared = false
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            OatMark(size: 44).padding(.bottom, Theme.s4)
            Text("Workspace access").font(Theme.display).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            Text("Allow each service to open your workspace. macOS will ask you to confirm access.")
                .font(Theme.ui).foregroundStyle(Theme.ink2).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                .padding(.top, Theme.s2).padding(.bottom, Theme.s5)
            VStack(spacing: 0) {
                step(1, "Microphone", model.mic == .denied ? "Allow OpenOats in System Settings › Privacy & Security › Microphone." : "Records You, on the Mic track.",
                     done: model.mic == .authorized, button: "Allow", action: { if model.mic == .denied { privacy("Microphone") } else { model.requestMic() } })
                Theme.line.frame(height: 1).padding(.leading, 56)
                step(2, "System audio", model.systemAudio.flatMap { $0.isEmpty ? nil : $0 } ?? "Records Them, from your meeting app, on the System track.",
                     done: model.systemAudio == "", button: model.testingAudio ? "Checking…" : "Check access", action: model.requestSystemAudio)
                Theme.line.frame(height: 1).padding(.leading, 56)
                step(3, "Notes folder", model.settings.notesFolder.path(percentEncoded: false), done: model.notesWritable, button: "Choose…",
                     action: model.chooseNotesFolder)
                Theme.line.frame(height: 1).padding(.leading, 56)
                step(4, "Calendar", model.calendarDenied ? "Allow OpenOats in System Settings › Privacy & Security › Calendars."
                        : "Names each Meeting after the calendar event it happened in.",
                     done: model.calendarAllowed, button: model.calendarDenied ? "Open Settings" : "Allow") {
                    if model.calendarDenied { NSWorkspace.shared.open(CalendarTitles.privacySettings) } else { Task { _ = await CalendarTitles.requestAccess(); model.refreshCalendarAccess() } }
                }
                Divider()
                step(5, "Contacts", "Shows participant names and photos.", done: model.contactsAllowed, button: "Allow") {
                    if model.contacts == .denied { privacy("Contacts") }
                    else { Task { _ = try? await CNContactStore().requestAccess(for: .contacts); model.refreshCalendarAccess() } }
                }
                Divider()
                step(6, "Apple Mail", model.mailError.isEmpty ? "Finds messages related to a meeting." : model.mailError, done: model.mailAllowed, button: "Connect") {
                    model.requestMail()
                    if !model.mailAllowed { privacy("Automation") }
                }
                Divider()
                step(7, "Notifications", "Shows recording prompts and processing updates.", done: model.alerts == .authorized, button: "Allow") {
                    if model.alerts == .denied { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!) }
                    else { Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]); model.refreshCalendarAccess() } }
                }
            }.calendarGlass(radius: 18)
            Toggle(isOn: $consent.animation(Theme.snappy)) {
                Text("I'll tell people when I record them, as the law where I live requires.")
                    .font(Theme.ui).foregroundStyle(Theme.ink).fixedSize(horizontal: false, vertical: true)
            }
            .toggleStyle(.checkbox).tint(Theme.accent)
            .accessibilityIdentifier("onboarding.consent")
            .padding(.top, Theme.s5)
            HStack(spacing: Theme.s2) {
                if let status = app.modelDownload {
                    Image(systemName: status.hasSuffix("ready.") ? "checkmark.circle.fill" : "arrow.down.circle")
                        .foregroundStyle(status.hasSuffix("ready.") ? Theme.accent : Theme.ink3)
                    Text(status).font(Theme.meta).foregroundStyle(Theme.ink2).transition(.opacity)
                }
                Spacer()
                Button("Open workspace") {
                    app.onboarded = true
                    AppActions.openMainWindow()
                }
                .buttonStyle(PillButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(!consent || !model.ready)
            }
            .padding(.top, Theme.s6)
            .animation(Theme.gentle, value: app.modelDownload)
        }
        .padding([.horizontal, .bottom], Theme.s6).padding(.top, Theme.s3)
        .frame(width: 520)
        .background(Theme.canvas.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.root")
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in model.refreshCalendarAccess() }
        .onAppear {
            model.refreshCalendarAccess()
            consent = app.onboarded
            app.downloadModel()
            withAnimation(Theme.gentle) { appeared = true }
        }
    }

    private func privacy(_ pane: String) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane)!) }

    private func step(_ n: Int, _ title: String, _ detail: String, done: Bool, button: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: Theme.s4) {
            ZStack {
                Circle().strokeBorder(Theme.line, lineWidth: 1.5).opacity(done ? 0 : 1)
                Text("\(n)").font(Theme.meta.weight(.semibold)).foregroundStyle(Theme.ink2).opacity(done ? 0 : 1)
                if done {
                    Circle().fill(Theme.accent)
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.onFill)
                        .transition(Theme.reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity))
                }
            }
            .frame(width: 24, height: 24)
            .animation(Theme.lively, value: done)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Theme.uiStrong).foregroundStyle(Theme.ink)
                Text(detail).font(Theme.meta).foregroundStyle(Theme.ink2)
                    .lineLimit(n == 3 ? 1 : 3).truncationMode(n == 3 ? .middle : .tail).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Theme.s2)
            if done {
                Text("Allowed").font(Theme.meta.weight(.medium)).foregroundStyle(Theme.accent).transition(.opacity)
            } else {
                Button(button, action: action).buttonStyle(PillButtonStyle(filled: false)).controlSize(.small)
            }
        }
        .padding(.horizontal, Theme.s4).padding(.vertical, Theme.s3)
        .accessibilityElement(children: .contain)
        .opacity(appeared ? 1 : 0)
        .offset(y: appeared || Theme.reduceMotion ? 0 : 8)
        .animation(Theme.gentle.delay(0.06 * Double(n)), value: appeared)
    }
}
