import OatsCore
import SwiftUI

struct WeeklyMeetingHours: View {
    let intervals: [DateInterval]
    @State private var selected: Date?

    struct Week: Identifiable {
        let start: Date
        var seconds: TimeInterval = 0
        var tracked = 0
        var id: Date { start }
    }

    static func weeks(_ intervals: [DateInterval], now: Date, calendar: Calendar) -> [Week] {
        guard let current = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return [] }
        var weeks = (-4...4).compactMap { offset in
            calendar.date(byAdding: .weekOfYear, value: offset, to: current).map { Week(start: $0) }
        }
        for i in weeks.indices {
            guard let span = calendar.dateInterval(of: .weekOfYear, for: weeks[i].start) else { continue }
            for event in intervals {
                guard let overlap = span.intersection(with: event), overlap.duration > 0 else { continue }
                weeks[i].seconds += overlap.duration
                weeks[i].tracked += 1
            }
        }
        return weeks
    }

    var body: some View {
        let weeks = Self.weeks(intervals, now: .now, calendar: .current)
        if weeks.count == 9 {
            let current = weeks[4]
            let week = weeks.first { $0.start == selected } ?? current
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Meeting hours").font(Theme.heading)
                    Spacer()
                    Text(week.tracked == 1 ? "1 meeting" : "\(week.tracked) meetings").font(Theme.meta).foregroundStyle(Theme.ink2)
                }
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Duration.seconds(week.seconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))
                        .font(Theme.display).monospacedDigit()
                    Text(week.id == current.id ? "this week" : "week of " + week.start.formatted(.dateTime.month(.abbreviated).day()))
                        .font(Theme.ui).foregroundStyle(Theme.ink2)
                }
                let peak = max(3600, weeks.map(\.seconds).max() ?? 0)
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach(weeks) { bucket in
                        let isSelected = bucket.id == week.id
                        let duration = Duration.seconds(bucket.seconds).formatted(.units(allowed: [.hours, .minutes]))
                        Button { selected = bucket.start } label: {
                            VStack(spacing: 6) {
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(isSelected ? Theme.accent : Theme.ink3)
                                    .frame(maxWidth: 16).frame(height: bucket.seconds > 0 ? max(3, 54 * bucket.seconds / peak) : 1)
                                    .frame(height: 54, alignment: .bottom)
                                Text(bucket.id == current.id ? "Now" : bucket.start.formatted(.dateTime.day()))
                                    .font(Theme.caption).lineLimit(1)
                                    .foregroundStyle(isSelected ? Theme.ink : Theme.ink2)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(isSelected ? Theme.raised : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Week of " + bucket.start.formatted(date: .abbreviated, time: .omitted))
                        .accessibilityValue(duration)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .help(duration)
                    }
                }
            }.padding(12).background {
                ZStack {
                    Theme.sidebar
                    LinearGradient(colors: [Theme.accent.opacity(0.09), .clear], startPoint: .topTrailing, endPoint: .bottomLeading)
                    Canvas { context, size in
                        SurfaceGrain.draw(in: context, size: size, color: Theme.ink.opacity(0.10))
                    }
                }.clipShape(RoundedRectangle(cornerRadius: 10)).allowsHitTesting(false)
            }
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.line).allowsHitTesting(false) }
        }
    }
}
