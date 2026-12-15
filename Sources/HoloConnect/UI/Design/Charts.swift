import SwiftUI

/// The phone's last 24 hours as a barcode: every line is a few minutes, colored by what the
/// phone was doing (charging, in use, idle), with the battery level running over it. Pointing at
/// it reads out the moment.
struct DayBarcode: View {
    let insights: PhoneInsights
    @State private var pointer: CGFloat?
    @State private var shown = false

    private static let hours = 24.0

    var body: some View {
        TimelineView(.everyMinute) { context in
            let end = context.date
            let start = end.addingTimeInterval(-Self.hours * 3600)
            GeometryReader { geo in
                let width = geo.size.width
                let axis: CGFloat = 26
                let band = min(54, geo.size.height * 0.34)
                let chart = geo.size.height - axis
                ZStack(alignment: .topLeading) {
                    Canvas { canvas, _ in
                        grid(canvas, width: width, height: chart, band: band)
                        bars(canvas, width: width, top: chart - band, height: band, start: start, end: end)
                        level(canvas, width: width, height: chart, band: band, start: start)
                        hours(canvas, width: width, top: chart, start: start, end: end)
                    }
                    .opacity(shown ? 1 : 0)
                    if let pointer { cursor(at: pointer, width: width, height: chart, band: band, start: start) }
                }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    if case .active(let point) = phase { pointer = min(width, max(0, point.x)) } else { pointer = nil }
                }
            }
        }
        .onAppear { withAnimation(.easeOut(duration: 0.6)) { shown = true } }
        .accessibilityElement()
        .accessibilityLabel("Battery and use over the last 24 hours")
    }

    private func y(_ level: Double, height: CGFloat, band: CGFloat) -> CGFloat {
        // The line keeps clear of the barcode underneath.
        let top: CGFloat = 8, bottom = height - band - 12
        return bottom - (bottom - top) * level / 100
    }

    private func grid(_ canvas: GraphicsContext, width: CGFloat, height: CGFloat, band: CGFloat) {
        for level in [0.0, 50, 100] {
            var line = Path()
            let y = y(level, height: height, band: band)
            line.move(to: CGPoint(x: 0, y: y))
            line.addLine(to: CGPoint(x: width, y: y))
            canvas.stroke(line, with: .color(.white.opacity(0.09)), lineWidth: 1)
        }
    }

    private func bars(_ canvas: GraphicsContext, width: CGFloat, top: CGFloat, height: CGFloat, start: Date, end: Date) {
        let step: CGFloat = 3
        let count = Int(width / step)
        let slot = Self.hours * 3600 / Double(count)
        for index in 0..<count {
            let from = start.addingTimeInterval(Double(index) * slot)
            let span = DateInterval(start: from, duration: slot)
            let use = insights.screenOnSeconds(in: span) / slot
            let charging = insights.batterySample(at: span.end)?.charging == true
            // Idle minutes are faint; the more the screen was on, the stronger the line.
            let color: Color = use > 0.04 ? Style.gold : (charging ? Style.teal : Style.violet)
            let grain = 0.5 + 0.5 * abs(sin(Double(index) * 12.9898)) // a little unevenness, like print
            let opacity = use > 0.04 ? 0.35 + 0.65 * min(1, use) : (charging ? 0.55 + 0.35 * grain : 0.24 + 0.3 * grain)
            let rect = CGRect(x: CGFloat(index) * step, y: top, width: use > 0.5 ? 2 : 1.25, height: height)
            canvas.fill(Path(rect), with: .color(color.opacity(opacity)))
        }
    }

    private func level(_ canvas: GraphicsContext, width: CGFloat, height: CGFloat, band: CGFloat, start: Date) {
        let span = Self.hours * 3600
        var points: [CGPoint] = []
        if let before = insights.battery.last(where: { $0.date <= start }) {
            points.append(CGPoint(x: 0, y: y(Double(before.level), height: height, band: band)))
        }
        for sample in insights.battery where sample.date > start {
            points.append(CGPoint(x: width * sample.date.timeIntervalSince(start) / span, y: y(Double(sample.level), height: height, band: band)))
        }
        guard let last = points.last, points.count > 1 else { return }
        points.append(CGPoint(x: width, y: last.y))
        var line = Path()
        line.addLines(points)
        var area = line
        area.addLine(to: CGPoint(x: width, y: height - band - 12))
        area.addLine(to: CGPoint(x: points[0].x, y: height - band - 12))
        area.closeSubpath()
        canvas.fill(area, with: .linearGradient(Gradient(colors: [.white.opacity(0.1), .white.opacity(0)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: height - band)))
        canvas.stroke(line, with: .color(.white.opacity(0.85)), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        canvas.fill(Path(ellipseIn: CGRect(x: width - 8, y: last.y - 4, width: 8, height: 8)), with: .color(Style.lime))
    }

    private func hours(_ canvas: GraphicsContext, width: CGFloat, top: CGFloat, start: Date, end: Date) {
        let calendar = Calendar.current
        guard var hour = calendar.nextDate(after: start, matching: DateComponents(minute: 0), matchingPolicy: .nextTime) else { return }
        while hour < end {
            let x = width * hour.timeIntervalSince(start) / (Self.hours * 3600)
            let number = calendar.component(.hour, from: hour)
            let major = number % 3 == 0
            var tick = Path()
            tick.move(to: CGPoint(x: x, y: top + 5))
            tick.addLine(to: CGPoint(x: x, y: top + (major ? 11 : 8)))
            canvas.stroke(tick, with: .color(.white.opacity(major ? 0.4 : 0.18)), lineWidth: 1)
            if major, x > 14, x < width - 18 {
                canvas.draw(Text(hour, format: .dateTime.hour()).font(.system(size: 10)).foregroundStyle(.white.opacity(0.42)), at: CGPoint(x: x, y: top + 19))
            }
            guard let next = calendar.date(byAdding: .hour, value: 1, to: hour) else { break }
            hour = next
        }
    }

    private func cursor(at x: CGFloat, width: CGFloat, height: CGFloat, band: CGFloat, start: Date) -> some View {
        let date = start.addingTimeInterval(Self.hours * 3600 * x / width)
        let sample = insights.batterySample(at: date)
        let inUse = insights.screenOn.contains { $0.contains(date) }
        let what = inUse ? "In use" : (sample?.charging == true ? "Charging" : "Idle")
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(Style.lime).frame(width: 1, height: height - 22).offset(x: x, y: 22)
            HStack(spacing: 6) {
                Text(date, format: .dateTime.hour().minute())
                if let sample { Text("\(sample.level)%").fontWeight(.semibold) }
                Text(what).opacity(0.65)
            }
            .font(.system(size: 11.5, weight: .medium)).monospacedDigit()
            .foregroundStyle(Style.onLime)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background(Style.lime, in: Capsule())
            .fixedSize()
            .alignmentGuide(.leading) { size in -min(max(0, x - size.width / 2), width - size.width) }
        }
        .allowsHitTesting(false)
    }
}

/// A striped swatch and a name, over a number: the key to the barcode.
struct LegendStat: View {
    let color: Color
    let title: String
    let value: BigNumber

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                VStack(spacing: 2) { ForEach(0..<4, id: \.self) { _ in Rectangle().fill(color).frame(width: 14, height: 1.5) } }
                Text(title).caption()
            }
            value
        }
        .fixedSize()
    }
}

/// Seven rounded bars, one per day. Today is lime with its number on top; pointing at another
/// day moves the light there.
struct WeekBars: View {
    /// Oldest first, today last.
    let days: [(date: Date, count: Int)]
    let unit: String
    @State private var hovered: Int?
    @State private var grown = false

    var body: some View {
        let most = max(1, days.map(\.count).max() ?? 1)
        let lit = hovered ?? days.count - 1
        GeometryReader { geo in
            let room = geo.size.height - 22 - 32
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                    VStack(spacing: 8) {
                        Spacer(minLength: 0)
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(index == lit ? Style.lime : Style.soft)
                            .frame(height: max(22, room * CGFloat(day.count) / CGFloat(most)) * (grown ? 1 : 0.15))
                            .overlay(alignment: .top) {
                                if index == lit {
                                    Tag(text: "\(day.count)", tone: .lime)
                                        .offset(y: -28)
                                        .transition(.opacity)
                                }
                            }
                        Text(day.date, format: .dateTime.weekday(.abbreviated))
                            .font(.system(size: 11)).foregroundStyle(index == lit ? Style.black : Style.secondary)
                            .lineLimit(1).fixedSize()
                            .frame(height: 14)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            if inside { hovered = index } else if hovered == index { hovered = nil }
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(day.date.formatted(.dateTime.weekday(.wide))): \(day.count) \(unit)")
                }
            }
        }
        .onAppear { withAnimation(.spring(response: 0.8, dampingFraction: 0.8)) { grown = true } }
    }
}

/// How much of a day's hours the screen was on: a column of dots per hour, each dot ten minutes.
struct HourDots: View {
    let insights: PhoneInsights
    var color: Color = Style.black

    var body: some View {
        TimelineView(.everyMinute) { context in
            let end = context.date
            Canvas { canvas, size in
                let columns = 24, rows = 6
                let pitch = size.width / CGFloat(columns)
                let dot = min(pitch * 0.5, size.height / CGFloat(rows) * 0.56)
                let rise = size.height / CGFloat(rows)
                for column in 0..<columns {
                    let from = end.addingTimeInterval(Double(column - columns) * 3600)
                    let minutes = insights.screenOnSeconds(in: DateInterval(start: from, duration: 3600)) / 60
                    let filled = minutes < 2 ? 0 : max(1, Int((minutes / 10).rounded()))
                    for row in 0..<rows {
                        let rect = CGRect(x: CGFloat(column) * pitch + (pitch - dot) / 2, y: size.height - CGFloat(row + 1) * rise + (rise - dot) / 2, width: dot, height: dot)
                        if row < filled {
                            canvas.fill(Path(ellipseIn: rect), with: .color(color))
                        } else if row == 0 {
                            canvas.fill(Path(ellipseIn: rect.insetBy(dx: dot * 0.2, dy: dot * 0.2)), with: .color(color.opacity(0.22)))
                        }
                    }
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Screen time by hour over the last 24 hours")
    }
}

/// Rounded bars whose lengths are their share, with the percentage inside.
struct ShareBars: View {
    let items: [(title: String, share: Double, detail: String)]
    @State private var grown = false
    @State private var hovered: Int?

    var body: some View {
        let most = max(0.01, items.map(\.share).max() ?? 1)
        GeometryReader { geo in
            let height = min(54, (geo.size.height - CGFloat(items.count - 1) * 5) / CGFloat(max(1, items.count)))
            VStack(spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack(spacing: 8) {
                        Text(item.title).font(.system(size: 12)).lineLimit(1).frame(width: 52, alignment: .leading)
                        ZStack(alignment: .leading) {
                            Color.clear
                            let room = geo.size.width - 60
                            RoundedRectangle(cornerRadius: min(12, height / 2), style: .continuous)
                                .fill(index == (hovered ?? 0) ? Style.lime : Style.soft)
                                .frame(width: grown ? max(48, room * item.share / most) : 48)
                                .overlay(alignment: .leading) {
                                    HStack(alignment: .firstTextBaseline, spacing: 1) {
                                        Text("\(Int((item.share * 100).rounded()))").font(.system(size: 13, weight: .medium))
                                        Text("%").font(.system(size: 9.5))
                                    }
                                    .foregroundStyle(index == (hovered ?? 0) ? Style.onLime : Style.black)
                                    .monospacedDigit()
                                    .padding(.leading, 11)
                                    .fixedSize()
                                }
                        }
                        .frame(height: height)
                    }
                    .contentShape(Rectangle())
                    .onHover { inside in
                        withAnimation(.easeOut(duration: 0.18)) { if inside { hovered = index } else if hovered == index { hovered = nil } }
                    }
                    .help("\(item.title): \(item.detail)")
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(item.title): \(item.detail)")
                }
            }
        }
        .onAppear { withAnimation(.spring(response: 0.9, dampingFraction: 0.85)) { grown = true } }
    }
}
