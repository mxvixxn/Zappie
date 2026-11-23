import Foundation

/// Main window flow, top to bottom: sources (adapter, battery) → system → every USB-C port.
struct PowerTree: Equatable {
    enum BatteryLink: Equatable {
        /// Adapter power flows up into the battery.
        case charging
        /// Battery feeds the system.
        case discharging
        case idle
    }

    struct Port: Equatable {
        var name: String
        /// Something is plugged in (charging, or a data device still waiting for its watts).
        var connected: Bool = false
        /// Power is flowing to it.
        var active: Bool
        var watts: String
        var detail: String
        var icon: DeviceIcon = .generic
        /// The charger is plugged into this port.
        var isInput = false
    }

    var adapterActive: Bool
    var adapterTitle: String
    var adapterText: String
    var batteryLink: BatteryLink
    var batteryText: String
    var batteryPercent: String
    /// "41.2 °C · 뜨거움" while the battery runs hot; nil otherwise.
    var batteryHeat: String?
    var heat: TemperatureWatch.Level
    var thermalLimited: Bool
    var systemText: String
    /// "Mac 본체 12.2 W" when some of the system load goes out over USB.
    var macText: String?
    var usbActive: Bool
    var ports: [Port]
    var anyPortConnected: Bool { ports.contains { $0.connected && !$0.isInput } }

    // Only parts that are working right now get their color; idle ones stay clear (nil).
    // The system node is never lit.
    var adapterTint: Tint? { adapterActive ? .adapter : nil }
    var batteryTint: Tint? { batteryLink != .idle ? .battery : nil }
    func portTint(_ port: Port) -> Tint? {
        if port.isInput { return adapterActive ? .adapter : nil }
        return port.active ? .usb : nil
    }
    /// Links follow the same rule: blue only while power flows, gray dashed otherwise
    /// (a device that is plugged in but drawing nothing included).
    func portLinkLit(_ port: Port) -> Bool { port.active }
    var portsTrunkLit: Bool { usbActive }

    /// A data device seen this recently without watts is still waiting for the battery driver's
    /// refresh; after that it is simply not drawing power.
    static let pendingWindow: TimeInterval = 75

    /// - Parameter connectedSince: When each port's USB device first appeared (`PowerMonitor`).
    init(snapshot s: PowerSnapshot, state: PowerState, connectedSince: [Int: Date] = [:], now: Date = .now,
         heat: TemperatureWatch.Level = .normal, thermalLimited: Bool = false) {
        self.heat = heat
        self.thermalLimited = thermalLimited
        let temperature = s.temperatureC.map { String(format: "%.1f °C", $0) }
        batteryHeat = switch (heat, thermalLimited) {
        case (.normal, false): nil
        case (.normal, true): "온도로 충전 조절 중"
        case (_, true): temperature.map { "\($0) · 충전 조절 중" } ?? "온도로 충전 조절 중"
        case (.hot, false): temperature.map { "\($0) · 매우 뜨거움" }
        case (_, false): temperature.map { "\($0) · 뜨거움" }
        }
        adapterActive = state != .battery
        adapterText = adapterActive ? Format.watts(s.adapterInW) : "—"
        adapterTitle = s.powerInput.map { "어댑터 · \($0.portName(in: s.portLayout))" } ?? "어댑터"
        batteryLink = switch state {
        case .charging: .charging
        case .battery, .assisted: .discharging
        case .hold: .idle
        }
        batteryText = Format.signedWatts(s.batteryW)
        batteryPercent = s.percent.map { "\($0)%" } ?? "—"
        systemText = Format.watts(s.systemLoadW)

        let usb = s.usbOutW
        usbActive = usb > 0
        macText = !s.telemetryValid ? "갱신 대기 중"
            : usbActive ? s.systemLoadW.map { "Mac 본체 \(Format.watts(max($0 - usb, 0)))" } : nil

        let outputs = Dictionary(s.portOutputs.map { ($0.port, $0) }, uniquingKeysWith: { a, _ in a })
        let indices = Set(s.portLayout.ports).union(outputs.keys).union(s.usbDevices.keys).sorted()
        let inputPort: Int? = if case let .usbC(n)? = s.powerInput?.port { n } else { nil }
        ports = indices.map { index in
            let name = s.portLayout.name(for: index)
            if index == inputPort, let input = s.powerInput {
                let limit = input.negotiatedW.map { " · 최대 \(Format.wholeWatts($0))" } ?? ""
                return Port(name: name, connected: true, active: false, watts: Format.watts(s.adapterInW),
                            detail: "전원 입력\(limit)", icon: .charger, isInput: true)
            }
            if let out = outputs[index], out.watts > 0 {
                return Port(name: name, connected: true, active: true, watts: Format.watts(out.watts),
                            detail: PortOutput.describeDevice(out), icon: DeviceIcon(out))
            }
            if let device = s.usbDevices[index] {
                let waiting = connectedSince[index].map { now.timeIntervalSince($0) < Self.pendingWindow } ?? true
                return Port(name: name, connected: true, active: false, watts: "—",
                            detail: "\(device) · \(waiting ? "전력 확인 중" : "충전 안 함")",
                            icon: DeviceIcon(PortOutput(port: index, watts: 0, deviceName: device)))
            }
            return Port(name: name, active: false, watts: "—", detail: "출력 없음")
        }
    }
}

/// Icon for what is plugged into a port. The name comes from USB (data-connected devices only),
/// so AirPods cases usually show up as an unnamed Apple device.
enum DeviceIcon: Equatable {
    case iphone, ipad, airpods, watch, macbook, desktopMac, apple, charger, generic

    init(_ p: PortOutput) {
        let name = p.deviceName?.lowercased() ?? ""
        if name.contains("iphone") { self = .iphone }
        else if name.contains("ipad") { self = .ipad }
        else if name.contains("airpods") { self = .airpods }
        else if name.contains("watch") { self = .watch }
        else if name.contains("macbook") { self = .macbook }
        else if name.contains("imac") || name.hasPrefix("mac ") { self = .desktopMac }
        else if p.deviceIsApple { self = .apple }
        else { self = .generic }
    }

    var symbol: String {
        switch self {
        case .iphone: "iphone"
        case .ipad: "ipad"
        case .airpods: "airpods"
        case .watch: "applewatch"
        case .macbook: "laptopcomputer"
        case .desktopMac: "desktopcomputer"
        case .apple: "apple.logo"
        case .charger: "powerplug"
        case .generic: "cable.connector"
        }
    }
}

extension PortOutput {
    /// e.g. "iPhone · 88%", "Apple 기기 · 100%". With no name or battery level (a USB-C lamp, an
    /// earbuds case) it may have no battery at all, so it is "전원만 받는 기기", not "충전 중".
    static func describeDevice(_ p: PortOutput) -> String {
        let name = p.deviceName ?? (p.deviceIsApple ? "Apple 기기" : nil)
        switch (name, p.deviceBatteryPercent) {
        case let (name?, percent?): return "\(name) · \(percent)%"
        case let (name?, nil): return name
        case let (nil, percent?): return "기기 · \(percent)%"
        case (nil, nil): return "전원만 받는 기기"
        }
    }
}
