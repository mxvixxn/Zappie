import AppKit
import SwiftUI
import Testing
@testable import Zappie

/// Writes PNGs of the dropdown in each state for visual review against the design.
/// Opt-in: `TEST_RUNNER_ZAPPIE_RENDER_DIR=/path scripts/test.sh`
@MainActor
struct RenderSnapshots {
    nonisolated static let outputDir = ProcessInfo.processInfo.environment["ZAPPIE_RENDER_DIR"]

    static let cases: [(String, PowerSnapshot)] = [
        ("charging", PowerSnapshot(isExternalConnected: true, adapterInW: 45.2, systemLoadW: 12.3, batteryW: 31.4,
                                   percent: 62, timeToFullMin: 24)),
        ("hold", PowerSnapshot(isExternalConnected: true, adapterInW: 12.3, systemLoadW: 12.3, batteryW: 0, percent: 80)),
        ("battery", PowerSnapshot(isExternalConnected: false, adapterInW: 0, systemLoadW: 11.8, batteryW: -11.8,
                                  percent: 80, timeToEmptyMin: 290)),
        ("hub", PowerSnapshot(isExternalConnected: true, adapterInW: 24.4, systemLoadW: 24.4, batteryW: 0, percent: 80,
                              portOutputs: [
                                  PortOutput(port: 1, watts: 2.9, deviceBatteryPercent: 100, deviceIsApple: true),
                                  PortOutput(port: 2, watts: 9.0, voltageV: 9, currentA: 1, deviceName: "iPhone",
                                             deviceBatteryPercent: 88, deviceIsApple: true),
                              ])),
        ("pending", PowerSnapshot(isExternalConnected: true, adapterInW: 44.1, systemLoadW: 44.4, batteryW: -0.3,
                                  percent: 80, usbDevices: [2: "iPhone"])),
        ("waiting", PowerSnapshot(isExternalConnected: false, percent: 78, telemetryValid: false)),
        ("usbc-charging", PowerSnapshot(isExternalConnected: true, adapterInW: 22.2, systemLoadW: 22, batteryW: 0,
                                        percent: 80, powerInput: PowerInput(port: .usbC(1), source: "USB-PD",
                                                                            negotiatedW: 68))),
        ("no-magsafe", PowerSnapshot(isExternalConnected: true, adapterInW: 18.5, systemLoadW: 9.5, batteryW: 9.0,
                                     percent: 64,
                                     powerInput: PowerInput(port: .usbC(1), source: "USB-PD", negotiatedW: 30),
                                     portLayout: .make(model: "MacBookAir10,1",
                                                       deviceTreeNodes: ["port-usb-c-1", "port-usb-c-2"]))),
        ("hot", PowerSnapshot(isExternalConnected: true, adapterInW: 61.4, systemLoadW: 18.2, batteryW: 43.2,
                              temperatureC: 41.2, percent: 54, timeToFullMin: 38)),
        ("assisted", PowerSnapshot(isExternalConnected: true, adapterInW: 30, systemLoadW: 38, batteryW: -8,
                                   percent: 55, timeToEmptyMin: 400)),
        // 2026-11-22 screenshots: drift at the 80% limit, and the driver's lag right after unplugging.
        ("limit-drift", PowerSnapshot(isExternalConnected: true, adapterInW: 33.1, systemLoadW: 33.4, batteryW: -0.3,
                                      percent: 80, timeToEmptyMin: 14605,
                                      notChargingReason: ChargeReason.chargeLimit)),
        ("unplug-lag", PowerSnapshot(isExternalConnected: false, adapterInW: 0, systemLoadW: 25.0, batteryW: -26.3,
                                     batteryVoltageV: 12.3, percent: 80, remainingCapacitymAh: 4626,
                                     timeToEmptyMin: 15019)),
    ]

    @Test(.enabled(if: outputDir != nil)) func renderDropdowns() throws {
        let dir = URL(fileURLWithPath: try #require(Self.outputDir))
        for (name, snapshot) in Self.cases {
            let monitor = PowerMonitor(read: { snapshot }, logReason: { _ in }, notify: { _ in })
            monitor.refresh()
            let renderer = ImageRenderer(content: DropdownView(monitor: monitor).environment(\.solidGlass, true))
            renderer.scale = 2
            let image = try #require(renderer.nsImage)
            let tiff = try #require(image.tiffRepresentation)
            let rep = try #require(NSBitmapImageRep(data: tiff))
            let png = try #require(rep.representation(using: .png, properties: [:]))
            try png.write(to: dir.appendingPathComponent("dropdown-\(name).png"))
        }
    }

    @Test(.enabled(if: outputDir != nil)) func renderMainWindow() throws {
        let dir = URL(fileURLWithPath: try #require(Self.outputDir))
        let adapter = AdapterInfo(watts: 68, voltageV: 20, currentA: 3.39, name: "70W USB-C Power Adapter")
        var snapshot = Self.cases[0].1
        snapshot.portOutputs = [PortOutput(port: 1, watts: 2.9, voltageV: 5.2, currentA: 0.55,
                                           deviceBatteryPercent: 100, deviceIsApple: true),
                                PortOutput(port: 2, watts: 9.0, voltageV: 9, currentA: 1, deviceName: "iPhone",
                                           deviceBatteryPercent: 88, deviceIsApple: true)]
        snapshot.adapter = adapter
        snapshot.adapterLossW = 0.233
        snapshot.batteryVoltageV = 12.71
        snapshot.batteryCurrentA = 2.47
        snapshot.temperatureC = 33.4
        snapshot.cycleCount = 66
        snapshot.designCapacitymAh = 6249
        snapshot.maxCapacityPercent = 100
        snapshot.updateTime = .now
        // 50 minutes of synthetic history ending now, with a 10-minute sleep in the middle.
        let end = Date.now
        var clock = end.addingTimeInterval(-3_000)
        let monitor = PowerMonitor(read: { snapshot }, now: { clock }, logReason: { _ in }, notify: { _ in })
        for second in 0..<3_000 where !(1_200..<1_800).contains(second) {
            let t = Double(second)
            snapshot.adapterInW = 44 + 2 * sin(t / 300)
            snapshot.systemLoadW = 12 + 6 * max(0, sin(t / 200))
            clock = end.addingTimeInterval(-3_000 + t)
            monitor.refresh()
        }
        // Own defaults so the render shows the chosen tab, not the one last opened in the real app.
        let defaults = try #require(UserDefaults(suiteName: "ZappieRenderSnapshots"))
        defaults.removePersistentDomain(forName: "ZappieRenderSnapshots")
        // Default window size, and the minimum width where cards are tightest.
        // Other tabs are ScrollViews, which ImageRenderer draws blank.
        defaults.set(MainSection.overview.rawValue, forKey: AppSettings.sectionKey)
        for (name, width, height) in [("main-overview", 1200.0, 908.0), ("main-overview-narrow", 960.0, 1300.0)] {
            let renderer = ImageRenderer(content: MainWindow(monitor: monitor, scrolls: false)
                .frame(width: width, height: height)
                .defaultAppStorage(defaults)
                .environment(\.solidGlass, true))
            renderer.scale = 1
            let image = try #require(renderer.nsImage)
            let tiff = try #require(image.tiffRepresentation)
            let rep = try #require(NSBitmapImageRep(data: tiff))
            let png = try #require(rep.representation(using: .png, properties: [:]))
            try png.write(to: dir.appendingPathComponent("\(name).png"))
        }
    }
}
