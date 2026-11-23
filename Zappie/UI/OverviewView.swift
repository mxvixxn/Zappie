import SwiftUI

struct OverviewView: View {
    let monitor: PowerMonitor
    /// `ImageRenderer` draws ScrollView contents blank, so render snapshots turn scrolling off.
    var scrolls = true
    @State private var range: HistoryRange = .hour

    private let gap: CGFloat = 18
    private var inset: EdgeInsets { MainWindow.contentInset }
    /// Room left under the content so the last card can scroll clear of the summary bar.
    private var bottomRoom: CGFloat { SummaryBarView.height + 16 + 24 }

    var body: some View {
        if let snapshot = monitor.snapshot, let state = monitor.state {
            GeometryReader { geo in
                let contentWidth = geo.size.width - inset.leading - inset.trailing
                let page = content(snapshot, state, column: (contentWidth - gap * 2) / 3)
                    .padding(inset)
                    .padding(.bottom, bottomRoom)
                ZStack(alignment: .topLeading) {
                    if scrolls {
                        ScrollView { page }
                    } else {
                        page
                    }
                    TitleBarDragArea()
                    floating(snapshot, state, size: geo.size)
                }
            }
        } else {
            Text(monitor.isSupported ? "전원 정보를 읽는 중…" : "지원하지 않는 기기입니다. 배터리가 있는 Apple Silicon Mac에서만 동작합니다.")
                .foregroundStyle(Theme.secondaryText)
                .padding(.leading, inset.leading)
        }
    }

    /// The glass layer over the scrolling content: title, range picker, summary bar.
    private func floating(_ s: PowerSnapshot, _ state: PowerState, size: CGSize) -> some View {
        let p = PowerPresentation(snapshot: s, state: state)
        // The summary bar centers in the area right of the sidebar, never under it.
        let left = MainWindow.sidebarWidth + MainWindow.sidebarInset * 2
        return ZStack(alignment: .topLeading) {
            TitlePill(title: "개요", badge: p.badge, badgeTint: p.badgeTint, updated: s.updateTime)
                .offset(x: MainWindow.pillOrigin.x, y: MainWindow.pillOrigin.y)
            RangePill(range: $range)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, inset.trailing)
                .offset(y: MainWindow.pillOrigin.y)
            SummaryBarView(bar: SummaryBar(snapshot: s, state: state), available: size.width - left)
                .frame(width: size.width - left)
                .offset(x: left, y: size.height - SummaryBarView.height - 16)
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    private func content(_ s: PowerSnapshot, _ state: PowerState, column: CGFloat) -> some View {
        let o = OverviewPresentation(snapshot: s, state: state)
        let wide = column * 2 + gap

        return VStack(alignment: .leading, spacing: 28) {
            PowerTreeView(tree: PowerTree(snapshot: s, state: state,
                                          connectedSince: monitor.usbConnectedSince,
                                          heat: monitor.heat,
                                          thermalLimited: monitor.thermalLimited))
                .frame(maxWidth: 760)
                .frame(maxWidth: .infinity)

            HistoryChartCard(history: monitor.history, selectedRange: $range, chrome: false)

            VStack(alignment: .leading, spacing: gap) {
                if !o.ports.isEmpty {
                    usbCard(o.ports, total: Format.watts(s.usbOutW))
                }
                HStack(alignment: .top, spacing: gap) {
                    adapterCard(o.adapter)
                        .frame(width: column)
                    batteryCard(o.batteryTiles)
                        .frame(width: wide)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func adapterCard(_ a: OverviewPresentation.Adapter?) -> some View {
        Card("어댑터") {
            if let a {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.ratedText).font(.system(size: 24, weight: .bold))
                        Text(a.subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    VStack(spacing: 6) {
                        keyValue("정격 대비 사용", a.usageText)
                        GeometryReader { geo in
                            Capsule().fill(Theme.border)
                                .overlay(alignment: .leading) {
                                    Capsule().fill(Theme.adapter).frame(width: geo.size.width * a.usageFraction)
                                }
                        }
                        .frame(height: 6)
                    }
                    keyValue("협상 전압 × 전류", a.negotiatedText)
                    keyValue("어댑터 손실", a.lossText)
                }
            } else {
                Text("연결 안 됨")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.secondaryText)
            }
        }
    }

    private func batteryCard(_ tiles: [OverviewPresentation.Tile]) -> some View {
        Card("배터리") {
            BatteryTiles(tiles: tiles)
        }
    }

    private func usbCard(_ ports: [OverviewPresentation.Port], total: String) -> some View {
        Card("USB 기기 출력", trailing: total) {
            HStack(spacing: 10) {
                ForEach(ports, id: \.name) { port in
                    HStack(spacing: 10) {
                        Image(systemName: "cable.connector")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.usb)
                            .frame(width: 30, height: 30)
                            .background(Theme.usb.opacity(0.16), in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(port.name).font(.system(size: 11)).foregroundStyle(Theme.secondaryText)
                            Text(port.watts).font(.system(size: 15, weight: .semibold))
                            Text(port.detail).font(.system(size: 11)).foregroundStyle(Theme.secondaryText)
                            if let device = port.device {
                                Text(device).font(.system(size: 11, weight: .semibold))
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: 260)
                    .background(Theme.background, in: RoundedRectangle(cornerRadius: 8))
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func keyValue(_ key: String, _ value: String) -> some View {
        HStack {
            Text(key).foregroundStyle(Theme.secondaryText)
            Spacer()
            Text(value).fontWeight(.semibold)
        }
        .font(.system(size: 12))
    }
}

struct Card<Content: View>: View {
    let title: String
    var trailing: String?
    @ViewBuilder let content: Content

    init(_ title: String, trailing: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.trailing = trailing
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.secondaryText)
                Spacer()
                if let trailing {
                    Text(trailing).font(.system(size: 15, weight: .semibold))
                }
            }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border))
    }
}

struct Badge: View {
    let text: String
    let tint: Tint
    var size: CGFloat = 11

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(Theme.badgeText(tint))
            .padding(.horizontal, size == 11 ? 9 : 10)
            .padding(.vertical, size == 11 ? 3 : 4)
            .background(Theme.color(tint).opacity(0.16), in: Capsule())
    }
}
