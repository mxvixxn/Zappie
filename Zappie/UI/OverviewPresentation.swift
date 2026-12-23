import Foundation

extension Format {
    static func updatedAgo(_ date: Date?, now: Date) -> String {
        guard let date else { return "" }
        let seconds = Int(now.timeIntervalSince(date))
        switch seconds {
        case ..<2: return "방금 갱신"
        case ..<60: return "\(seconds)초 전 갱신"
        default: return "\(seconds / 60)분 전 갱신"
        }
    }

    static func percent(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded()))%"
    }
}

/// Main window "개요" cards, derived from one snapshot.
struct OverviewPresentation: Equatable {
    struct Adapter: Equatable {
        var ratedText: String
        var subtitle: String
        var usageFraction: Double
        var usageText: String
        var negotiatedText: String
        var lossText: String
    }

    struct Port: Equatable {
        var name: String
        var watts: String
        var detail: String
        /// e.g. "iPhone · 83%"; nil when nothing is known about the device.
        var device: String?
    }

    struct Tile: Equatable {
        var label: String
        var value: String
    }

    var adapter: Adapter?
    var batteryTiles: [Tile]
    var ports: [Port]

    init(snapshot s: PowerSnapshot, state: PowerState) {
        let connected = state != .battery
        adapter = connected ? s.adapter.map {
            Self.adapter($0, inputW: s.adapterInW, lossW: s.adapterLossW, port: s.powerInput?.portName(in: s.portLayout))
        } : nil
        batteryTiles = Self.tiles(s)
        ports = s.portOutputs.map { p in
            let detail: String = if let v = p.voltageV, let i = p.currentA {
                String(format: "%.2f V × %.2f A", v, i)
            } else {
                "—"
            }
            return Port(name: s.portLayout.name(for: p.port), watts: Format.watts(p.watts), detail: detail,
                        device: PortOutput.describeDevice(p))
        }

    }

    private static func adapter(_ a: AdapterInfo, inputW: Double?, lossW: Double?, port: String?) -> Adapter {
        // A charger that reports no rating reads as 0 W: there is no share to show.
        let usage = a.watts > 0 ? min(max((inputW ?? 0) / Double(a.watts), 0), 1) : 0
        let negotiated: String = if let v = a.voltageV, let i = a.currentA {
            String(format: "%.1f V × %.2f A", v, i)
        } else {
            "—"
        }
        return Adapter(
            ratedText: "\(a.watts) W",
            subtitle: [a.name ?? a.protocolDescription, port].compactMap { $0 }.joined(separator: " · "),
            usageFraction: usage,
            usageText: a.watts > 0 ? Format.percent(usage) : "—",
            negotiatedText: negotiated,
            lossText: Format.watts(lossW)
        )
    }

    private static func tiles(_ s: PowerSnapshot) -> [Tile] {
        let current: String = s.batteryCurrentA.map { a in
            if abs(a) < 0.005 { return "0.00 A" }
            return (a > 0 ? "+" : "−") + String(format: "%.2f A", abs(a))
        } ?? "—"
        return [
            Tile(label: "전압", value: s.batteryVoltageV.map { String(format: "%.2f V", $0) } ?? "—"),
            Tile(label: "전류", value: current),
            Tile(label: "온도", value: s.temperatureC.map { String(format: "%.1f °C", $0) } ?? "—"),
            Tile(label: "사이클", value: s.cycleCount.map(String.init) ?? "—"),
            Tile(label: "성능 최대치", value: Format.maxCapacity(s)),
            // The macOS charge limit setting is not readable through public API (SPEC §1).
            Tile(label: "충전 한도", value: "—"),
        ]
    }
}

/// The floating bar at the bottom of the overview. Always five items, in order:
/// 입력, 시스템, 배터리, USB 기기, and one that depends on the state.
/// A dot is colored only while that part is working (`.idle` otherwise), like the flow nodes.
struct SummaryBar: Equatable {
    enum Dot: Equatable { case adapter, battery, usb, system, idle, none }

    struct Item: Equatable {
        var label: String
        var value: String
        var dot: Dot
    }

    var items: [Item]

    init(snapshot s: PowerSnapshot, state: PowerState) {
        let adapterOn = state != .battery
        let usb = s.usbOutW
        items = [
            Item(label: "입력", value: adapterOn ? Format.watts(s.adapterInW) : "—", dot: adapterOn ? .adapter : .idle),
            Item(label: "시스템", value: Format.watts(s.systemLoadW), dot: .system),
            Item(label: "배터리", value: Format.signedWatts(s.batteryW), dot: state == .hold ? .idle : .battery),
            Item(label: "USB 기기", value: Format.watts(usb), dot: usb > 0 ? .usb : .idle),
            Self.stateItem(s, state),
        ]
    }

    private static func stateItem(_ s: PowerSnapshot, _ state: PowerState) -> Item {
        let percent = s.percent.map { "\($0)%" } ?? "—"
        return switch state {
        case .charging: Item(label: "완료까지", value: Format.duration(minutes: s.timeToFullMin), dot: .none)
        case .battery, .assisted: Item(label: "남은 시간", value: Format.duration(minutes: s.timeToEmptyMin), dot: .none)
        case .hold:
            if s.notChargingReason == ChargeReason.chargeLimit {
                Item(label: "충전 한도", value: percent, dot: .none)
            } else if s.fullyCharged == true {
                Item(label: "상태", value: "완충", dot: .none)
            } else if let reason = s.notChargingReason, reason != 0 {
                // Same reading as PowerPresentation.bypassReason: an unverified pause, shown generically.
                Item(label: "상태", value: "\(percent) 일시 중지", dot: .none)
            } else {
                Item(label: "상태", value: "\(percent) 유지", dot: .none)
            }
        }
    }
}
