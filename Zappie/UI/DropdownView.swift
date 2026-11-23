import SwiftUI

struct DropdownView: View {
    let monitor: PowerMonitor
    @Environment(\.openWindow) private var openWindow
    @AppStorage(AppSettings.sectionKey) private var section: MainSection = .overview

    var body: some View {
        VStack(spacing: 12) {
            if let snapshot = monitor.snapshot, let state = monitor.state {
                content(PowerPresentation(snapshot: snapshot, state: state), PowerTree(snapshot: snapshot, state: state,
                                                                                    connectedSince: monitor.usbConnectedSince,
                                                                                    heat: monitor.heat,
                                                                                    thermalLimited: monitor.thermalLimited))
            } else {
                unsupported
            }
            footer
                .padding(.top, 2)
        }
        .padding(14)
        .frame(width: 340)
        .background(Theme.background)
        .foregroundStyle(Theme.text)
        .monospacedDigit()
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private func content(_ p: PowerPresentation, _ tree: PowerTree) -> some View {
        header(p)
        // Glass nodes sit straight on the dropdown, lit only while working (same rule as the main window).
        PowerTreeView(tree: tree, metrics: .compact)
            .padding(.vertical, 4)
        HStack {
            Text(p.detailLabel).foregroundStyle(Theme.secondaryText)
            Spacer()
            Text(p.detailValue).fontWeight(.semibold)
        }
        .font(.system(size: 12))
        .padding(.horizontal, 2)
    }

    private func header(_ p: PowerPresentation) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("전원").font(.system(size: 15, weight: .semibold))
                Text(p.source).font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            Badge(text: p.badge, tint: p.badgeTint)
            Text(p.percent).font(.system(size: 22, weight: .semibold))
        }
        .padding([.horizontal, .top], 2)
    }

    private var unsupported: some View {
        VStack(spacing: 8) {
            Image(systemName: "powerplug")
                .font(.system(size: 28))
                .foregroundStyle(Theme.secondaryText)
            Text(monitor.isSupported ? "전원 정보를 읽는 중…" : "지원하지 않는 기기")
                .font(.system(size: 13, weight: .semibold))
            if !monitor.isSupported {
                Text("배터리가 있는 Apple Silicon Mac에서만 동작합니다.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            OpenAppButton {
                openWindow(id: "main")
                NSApp.activate()
            }

            Menu {
                Button("설정…") {
                    section = .settings
                    openWindow(id: "main")
                    NSApp.activate()
                }
                Divider()
                Button("Zappie 종료") { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 15))
                    .frame(width: 44, height: 44)
                    .glassSurface(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .frame(width: 44, height: 44)
            .accessibilityLabel("설정")
        }
    }
}

/// "앱에서 자세히 보기": lavender prominent glass on macOS 26+, today's solid lavender button below.
private struct OpenAppButton: View {
    let action: () -> Void
    @Environment(\.solidGlass) private var solid

    private var label: some View {
        Label("앱에서 자세히 보기", systemImage: "macwindow")
            .font(.system(size: 13, weight: .semibold))
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
    }

    var body: some View {
        if #available(macOS 26, *), !solid {
            Button(action: action) { label }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.roundedRectangle(radius: 12))
                .tint(Theme.adapter)
        } else {
            Button(action: action) {
                label
                    .foregroundStyle(Theme.buttonText)
                    .background(Theme.adapter, in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
        }
    }
}
