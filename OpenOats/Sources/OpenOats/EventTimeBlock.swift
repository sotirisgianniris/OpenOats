import SwiftUI

struct EventTimeBlock: View {
    let start: Date
    let end: Date

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.s1) {
            Label {
                Text(start, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day().year())
            } icon: {
                Image(systemName: "calendar").foregroundStyle(Theme.ink2)
            }
            .font(Theme.uiStrong)
            Text(start.formatted(date: .omitted, time: .shortened) + " – " +
                 end.formatted(date: Calendar.current.isDate(start, inSameDayAs: end) ? .omitted : .abbreviated, time: .shortened))
            .font(Theme.meta).monospacedDigit().foregroundStyle(Theme.ink2)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}
