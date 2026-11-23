import AppKit
import SwiftUI

enum MainSection: String, CaseIterable, Identifiable {
    case overview = "개요"
    case history = "기록"
    case adapter = "어댑터"
    case battery = "배터리"
    case settings = "설정"

    var id: Self { self }

    var symbol: String {
        switch self {
        case .overview: "bolt.horizontal.circle"
        case .history: "chart.xyaxis.line"
        case .adapter: "powerplug.portrait"
        case .battery: "battery.75percent"
        case .settings: "gearshape"
        }
    }
}

struct MainWindow: View {
    let monitor: PowerMonitor
    var scrolls = true
    @AppStorage(AppSettings.sectionKey) private var section: MainSection = .overview

    static let sidebarWidth: CGFloat = 206
    /// The sidebar floats this far from the window edges; its top clears the traffic lights.
    static let sidebarInset: CGFloat = 10
    static let sidebarTop: CGFloat = 44
    /// Where tab content starts, so it begins beside the sidebar and below the title pill.
    /// Content may still scroll under both; they are glass.
    static let contentInset = EdgeInsets(top: 16 + Theme.pillHeight + 16, leading: sidebarWidth + sidebarInset * 2 + 12,
                                         bottom: 24, trailing: 24)
    /// Top-left corner of the floating title pill.
    static let pillOrigin = CGPoint(x: contentInset.leading, y: 16)

    var body: some View {
        ZStack(alignment: .topLeading) {
            Group {
                switch section {
                case .overview: OverviewView(monitor: monitor, scrolls: scrolls)
                case .history: HistoryTab(monitor: monitor)
                case .adapter: AdapterTab(monitor: monitor)
                case .battery: BatteryTab(monitor: monitor)
                case .settings: SettingsTab(monitor: monitor)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            sidebar
        }
        .background(Theme.background)
        .ignoresSafeArea()
        .foregroundStyle(Theme.text)
        .monospacedDigit()
        .preferredColorScheme(.dark)
        .frame(minWidth: 960, minHeight: 760)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(MainSection.allCases) { item in
                let selected = item == section
                Button {
                    section = item
                } label: {
                    Label(item.rawValue, systemImage: item.symbol)
                        .font(.system(size: 13, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Theme.text : Theme.sidebarText)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                        .background {
                            if selected {
                                Capsule().fill(Color.white.opacity(0.10))
                                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.6))
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.top, 18)
        .frame(width: Self.sidebarWidth)
        .frame(maxHeight: .infinity)
        .glassSurface(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(.leading, Self.sidebarInset)
        .padding(.top, Self.sidebarTop)
        .padding(.bottom, Self.sidebarInset)
    }
}

/// Transparent strip over the hidden title bar. Scrolling content now fills that area and would take
/// the mouse-down, so this keeps the window draggable by its top edge. It sits under the floating pills,
/// which stay clickable. macOS 14 has no `WindowDragGesture`; there the strip is absent.
struct TitleBarDragArea: View {
    static let height: CGFloat = 28

    var body: some View {
        if #available(macOS 15, *) {
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: Self.height)
                .contentShape(Rectangle())
                .gesture(WindowDragGesture())
                .allowsWindowActivationEvents(true)
        }
    }
}

/// The main window's scene content. SwiftUI keeps a closed `Window`'s views alive, and they kept
/// following the monitor's one-second updates: after opening and closing the window once, the
/// app idled at ~3% CPU instead of ~1%. Draw nothing while the window is closed.
struct MainWindowScene: View {
    let monitor: PowerMonitor
    @State private var isOpen = true

    var body: some View {
        Group {
            if isOpen {
                MainWindow(monitor: monitor)
            } else {
                Theme.background.frame(minWidth: 960, minHeight: 760)
            }
        }
        .background(WindowLifecycle(isOpen: $isOpen))
    }
}

/// Reports the hosting window closing (`willClose`) and becoming visible again (occlusion),
/// which also covers SwiftUI reusing the closed window when it is reopened.
private struct WindowLifecycle: NSViewRepresentable {
    @Binding var isOpen: Bool

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { context.coordinator.attach(to: view.window) }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.isOpen = $isOpen
        if context.coordinator.window == nil {
            DispatchQueue.main.async { context.coordinator.attach(to: view.window) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(isOpen: $isOpen) }

    @MainActor
    final class Coordinator {
        var isOpen: Binding<Bool>
        private(set) weak var window: NSWindow?
        nonisolated(unsafe) private var observers: [NSObjectProtocol] = []

        init(isOpen: Binding<Bool>) { self.isOpen = isOpen }

        func attach(to window: NSWindow?) {
            guard let window, self.window == nil else { return }
            self.window = window
            let center = NotificationCenter.default
            observers.append(center.addObserver(forName: NSWindow.willCloseNotification, object: window,
                                                queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.set(false) }
            })
            observers.append(center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification,
                                                object: window, queue: .main) { [weak self, weak window] _ in
                MainActor.assumeIsolated {
                    if window?.occlusionState.contains(.visible) == true { self?.set(true) }
                }
            })
        }

        private func set(_ open: Bool) {
            if isOpen.wrappedValue != open { isOpen.wrappedValue = open }
        }

        deinit {
            observers.forEach(NotificationCenter.default.removeObserver)
        }
    }
}
