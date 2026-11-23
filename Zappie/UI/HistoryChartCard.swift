import Charts
import SwiftUI

/// "전력 기록": adapter input and system load over 1 h / 6 h / 24 h.
struct HistoryChartCard: View {
    let history: PowerHistory
    var now: Date = .now
    var chartHeight: CGFloat = 170
    var showsSummary = false
    /// Set by the overview, whose range picker floats in a glass pill instead of sitting in the card.
    var selectedRange: Binding<HistoryRange>? = nil
    /// `false` draws no card background and no picker (the overview's full-width chart).
    var chrome = true
    @State private var ownRange: HistoryRange = .hour

    private var range: HistoryRange {
        get { selectedRange?.wrappedValue ?? ownRange }
        nonmutating set { if let selectedRange { selectedRange.wrappedValue = newValue } else { ownRange = newValue } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("전력 기록")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.secondaryText)
                HStack(spacing: 14) {
                    legend("어댑터 입력", Theme.adapter)
                    legend("시스템 소비", Theme.systemLine)
                    if hasUSB {
                        legend("USB 기기 출력", Theme.usb)
                    }
                }
                .padding(.leading, 4)
                Spacer()
                if chrome { rangePicker }
            }

            let samples = visibleSamples
            if samples.isEmpty {
                Text("기록을 모으는 중…")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(maxWidth: .infinity, minHeight: chartHeight)
            } else {
                HistoryChart(points: range.chartPoints(samples), range: range, tick: range.chartTick(now),
                             showsUSB: hasUSB)
                    .equatable()
                    .frame(height: chartHeight)
            }
            if showsSummary, let summary = HistorySummary(samples) {
                HStack(spacing: 10) {
                    ForEach(summary.items, id: \.label) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.label).font(.system(size: 11)).foregroundStyle(Theme.secondaryText)
                            Text(item.value).font(.system(size: 15, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .background(Theme.background, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
        .padding(chrome ? 18 : 0)
        .background(chrome ? Theme.card : .clear, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(chrome ? Theme.border : .clear))
    }

    private var hasUSB: Bool { visibleSamples.contains { $0.usbW > 0 } }

    private var visibleSamples: [PowerSample] {
        let start = now.addingTimeInterval(-range.duration)
        return history.samples(range).filter { $0.date >= start }
    }

    private func legend(_ label: String, _ color: Color) -> some View {
        HStack(spacing: 5) {
            Capsule().fill(color).frame(width: 12, height: 2)
            Text(label)
        }
        .font(.system(size: 12))
        .foregroundStyle(Theme.secondaryText)
    }

    private var rangePicker: some View {
        HStack(spacing: 0) {
            ForEach(HistoryRange.allCases) { item in
                let selected = item == range
                Button {
                    range = item
                } label: {
                    Text(item.rawValue)
                        .font(.system(size: 12, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Theme.text : Theme.secondaryText)
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background(selected ? Theme.border : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Theme.background, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
    }
}

/// The overview's 1시간 / 6시간 / 24시간 picker, floating in a glass capsule.
struct RangePill: View {
    @Binding var range: HistoryRange

    var body: some View {
        HStack(spacing: 0) {
            ForEach(HistoryRange.allCases) { item in
                let selected = item == range
                Button {
                    range = item
                } label: {
                    Text(item.rawValue)
                        .font(.system(size: 12, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Theme.text : Theme.secondaryText)
                        .frame(width: 66, height: Theme.pillHeight - 10)
                        .background {
                            if selected {
                                Capsule().fill(Color.white.opacity(0.12))
                                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.6))
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 5)
        .frame(height: Theme.pillHeight)
        .glassSurface(Capsule())
    }
}

/// Redrawn only when `tick` moves (once per drawn point, see `HistoryRange.chartTick`), not on
/// every one-second sample: rebuilding ~1,000 marks each second was most of the main window's CPU.
private struct HistoryChart: View, Equatable {
    /// Each segment is drawn as its own line, so gaps (sleep, app not running) stay empty.
    let points: [ChartPoint]
    let range: HistoryRange
    let tick: Date
    let showsUSB: Bool
    @State private var hovered: Date?

    private var now: Date { tick }

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.range == b.range && a.tick == b.tick && a.showsUSB == b.showsUSB && a.points.isEmpty == b.points.isEmpty
    }

    private enum Series: String {
        case input = "어댑터 입력"
        case system = "시스템 소비"
        case usb = "USB 기기 출력"

        func line(_ segment: Int) -> String { "\(rawValue) \(segment)" }
    }

    private var samples: [PowerSample] { points.map(\.sample) }

    var body: some View {
        let start = now.addingTimeInterval(-range.duration)
        let axisDates = [start, now.addingTimeInterval(-range.duration / 2), now]

        Chart {
            ForEach(points, id: \.sample.date) { point in
                let s = point.sample
                LineMark(x: .value("시간", s.date), y: .value("전력", s.inputW),
                         series: .value("항목", Series.input.line(point.segment)))
                    .foregroundStyle(Theme.adapter)
                LineMark(x: .value("시간", s.date), y: .value("전력", s.systemW),
                         series: .value("항목", Series.system.line(point.segment)))
                    .foregroundStyle(Theme.systemLine)
                if showsUSB {
                    LineMark(x: .value("시간", s.date), y: .value("전력", s.usbW),
                             series: .value("항목", Series.usb.line(point.segment)))
                        .foregroundStyle(Theme.usb)
                }
            }
            .lineStyle(StrokeStyle(lineWidth: 2))

            if let point = nearest {
                RuleMark(x: .value("시간", point.date))
                    .foregroundStyle(Theme.secondaryText.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(position: .top, spacing: 4,
                                overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        tooltip(point)
                    }
                PointMark(x: .value("시간", point.date), y: .value("전력", point.inputW))
                    .foregroundStyle(Theme.adapter)
                    .symbolSize(40)
                PointMark(x: .value("시간", point.date), y: .value("전력", point.systemW))
                    .foregroundStyle(Theme.systemLine)
                    .symbolSize(40)
            }
        }
        .chartLegend(.hidden)
        .chartXScale(domain: start...now)
        .chartYScale(domain: 0...HistoryRange.yAxisMax(for: samples))
        .chartXAxis {
            AxisMarks(values: axisDates) { value in
                if let index = value.index as Int?, index < range.axisLabels.count {
                    AxisValueLabel(anchor: anchor(index)) {
                        Text(range.axisLabels[index])
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.secondaryText)
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(Theme.border)
                AxisValueLabel {
                    if let w = value.as(Double.self) {
                        Text("\(Int(w)) W")
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(Theme.secondaryText)
            }
        }
        .chartXSelection(value: $hovered)
        .chartPlotStyle { $0.clipped() }
    }

    private var nearest: PowerSample? {
        guard let hovered else { return nil }
        return samples.min { abs($0.date.timeIntervalSince(hovered)) < abs($1.date.timeIntervalSince(hovered)) }
    }

    private func anchor(_ index: Int) -> UnitPoint {
        switch index {
        case 0: .topLeading
        case 2: .topTrailing
        default: .top
        }
    }

    private func tooltip(_ s: PowerSample) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(s.date, format: .dateTime.hour().minute().second())
                .foregroundStyle(Theme.secondaryText)
            row("어댑터 입력", s.inputW, Theme.adapter)
            row("시스템 소비", s.systemW, Theme.systemLine)
            if showsUSB {
                row("USB 기기 출력", s.usbW, Theme.usb)
            }
        }
        .font(.system(size: 11))
        .monospacedDigit()
        .padding(8)
        .background(Theme.background, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border))
    }

    private func row(_ label: String, _ w: Double, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label).foregroundStyle(Theme.secondaryText)
            Spacer(minLength: 8)
            Text(Format.watts(w)).fontWeight(.semibold).foregroundStyle(Theme.text)
        }
    }
}
