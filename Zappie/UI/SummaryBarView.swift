import SwiftUI

/// The overview's floating glass bar: 입력 · 시스템 · 배터리 · USB 기기 · state item.
/// Values stay white for contrast; a small dot carries the color, gray while that part is idle.
struct SummaryBarView: View {
    let bar: SummaryBar
    /// Width the bar may use; it never grows past 780 pt and keeps 16 pt clear on each side.
    let available: CGFloat

    static let height: CGFloat = 90

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(bar.items.enumerated()), id: \.offset) { index, item in
                if index > 0 {
                    Rectangle().fill(Color.white.opacity(0.14)).frame(width: 1, height: 40)
                }
                VStack(spacing: 4) {
                    HStack(spacing: 6) {
                        if let color = dotColor(item.dot) {
                            Circle().fill(color).frame(width: 8, height: 8)
                        }
                        Text(item.label)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.text.opacity(0.75))
                    }
                    Text(item.value)
                        .font(.system(size: 21, weight: .bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity)
            }
        }
        .frame(width: min(780, available - 32), height: Self.height)
        .glassSurface(Capsule())
    }

    private func dotColor(_ dot: SummaryBar.Dot) -> Color? {
        switch dot {
        case .adapter: Theme.adapter
        case .battery: Theme.battery
        case .usb: Theme.usb
        case .system: Theme.systemLine
        case .idle: Theme.inactive
        case .none: nil
        }
    }
}
