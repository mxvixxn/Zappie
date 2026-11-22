import Foundation
import Testing
@testable import Zappie

/// Scripted reader and clock so the monitor can be stepped deterministically.
@MainActor
private final class Rig {
    var reading: PowerSnapshot?
    var now = Date(timeIntervalSince1970: 1_790_950_000)
    var logged: [ChargeReasonSighting] = []
    var liveDisabled = 0
    lazy var monitor = PowerMonitor(read: { [unowned self] in reading }, now: { [unowned self] in now },
                                    logReason: { [unowned self] in logged.append($0) },
                                    disableLiveWatts: { [unowned self] in liveDisabled += 1 },
                                    notify: { _ in }, notifyAssist: { _ in })

    func step(_ seconds: TimeInterval, _ reading: PowerSnapshot?) {
        now += seconds
        self.reading = reading
        monitor.refresh()
    }
}

@MainActor
struct PowerMonitorTests {
    @Test func publishesSnapshotAndState() {
        let rig = Rig()
        let s = PowerSnapshot(isExternalConnected: true, adapterInW: 40, batteryW: 25)
        rig.step(0, s)
        #expect(rig.monitor.snapshot == s)
        #expect(rig.monitor.state == .charging)
        #expect(rig.monitor.isSupported)
    }

    @Test func unsupportedWhenReaderReturnsNil() {
        let rig = Rig()
        rig.step(0, nil)
        #expect(!rig.monitor.isSupported)
        #expect(rig.monitor.state == nil)
    }

    @Test func unplugSwitchesToBatteryOnNextRefresh() {
        let rig = Rig()
        rig.step(0, PowerSnapshot(isExternalConnected: true, batteryW: 0))
        rig.step(1, PowerSnapshot(isExternalConnected: false, batteryW: 0))
        #expect(rig.monitor.state == .battery)
    }

    /// After replug the driver keeps publishing discharge watts until its next refresh.
    @Test func replugIgnoresStaleDischargeTelemetry() {
        let rig = Rig()
        let lastUpdate = rig.now
        rig.step(0, PowerSnapshot(isExternalConnected: false, batteryW: -16.8, updateTime: lastUpdate))
        rig.step(1, PowerSnapshot(isExternalConnected: true, batteryW: -16.8, updateTime: lastUpdate))
        #expect(rig.monitor.state == .hold)

        rig.step(1, PowerSnapshot(isExternalConnected: true, batteryW: 30, updateTime: rig.now))
        rig.step(2, PowerSnapshot(isExternalConnected: true, batteryW: 30, updateTime: rig.now))
        #expect(rig.monitor.state == .charging)
    }

    @Test func refreshRecordsHistory() {
        let rig = Rig()
        rig.step(0, PowerSnapshot(isExternalConnected: true, adapterInW: 20, systemLoadW: 8))
        rig.step(1, PowerSnapshot(isExternalConnected: true, adapterInW: 20, systemLoadW: 8))
        #expect(rig.monitor.history.samples(.hour).map(\.inputW) == [20])
    }

    @Test func tracksWhenUSBDevicesWereConnected() {
        let rig = Rig()
        let start = rig.now
        rig.step(0, PowerSnapshot(isExternalConnected: true, usbDevices: [2: "iPhone"]))
        rig.step(3, PowerSnapshot(isExternalConnected: true, usbDevices: [2: "iPhone"]))
        #expect(rig.monitor.usbConnectedSince == [2: start])

        rig.step(1, PowerSnapshot(isExternalConnected: true))
        #expect(rig.monitor.usbConnectedSince.isEmpty)
    }

    @Test func logsUnknownChargeReasons() {
        let rig = Rig()
        rig.step(0, PowerSnapshot(isExternalConnected: true, batteryW: 0, notChargingReason: 0x4))
        rig.step(1, PowerSnapshot(isExternalConnected: true, batteryW: 0, notChargingReason: 0x4))
        #expect(rig.logged.map(\.value) == [0x4])
    }

    /// Redrawing the menu bar every second (live SMC watts) cost ~2% CPU. Small wobbles are
    /// batched; real changes still show at once.
    @Test func menuBarIgnoresSmallWobbleForFiveSeconds() {
        let rig = Rig()
        rig.step(0, PowerSnapshot(isExternalConnected: true, adapterInW: 22.2, systemLoadW: 22, batteryW: 0))
        #expect(rig.monitor.menuBarItem?.text == "22.2W")
        rig.step(1, PowerSnapshot(isExternalConnected: true, adapterInW: 22.4, systemLoadW: 22, batteryW: 0))
        #expect(rig.monitor.menuBarItem?.text == "22.2W")
        rig.step(4, PowerSnapshot(isExternalConnected: true, adapterInW: 22.4, systemLoadW: 22, batteryW: 0))
        #expect(rig.monitor.menuBarItem?.text == "22.4W")
    }

    @Test func menuBarShowsBigChangesAtOnce() {
        let rig = Rig()
        rig.step(0, PowerSnapshot(isExternalConnected: true, adapterInW: 22.2, systemLoadW: 22, batteryW: 0))
        rig.step(1, PowerSnapshot(isExternalConnected: true, adapterInW: 30.0, systemLoadW: 30, batteryW: 0))
        #expect(rig.monitor.menuBarItem?.text == "30.0W")
    }

    @Test func menuBarFollowsStateChangesAtOnce() {
        let rig = Rig()
        rig.step(0, PowerSnapshot(isExternalConnected: true, adapterInW: 22.2, systemLoadW: 22, batteryW: 0))
        rig.step(1, PowerSnapshot(isExternalConnected: false, adapterInW: 0, systemLoadW: 22.3, batteryW: -22.3))
        #expect(rig.monitor.menuBarItem?.icon == .battery)
        #expect(rig.monitor.menuBarItem?.text == "−22.3W")
    }

    /// A Mac whose SMC keys mean something else: live watts keep disagreeing with the driver.
    @Test func disagreeingSMCTurnsLiveWattsOff() {
        let rig = Rig()
        for _ in 0..<10 {
            var s = PowerSnapshot(isExternalConnected: false, adapterInW: 0, systemLoadW: 2, batteryW: 40)
            s.liveSample = LivePower(systemLoadW: 2, batteryW: 40)
            s.driverWatts = DriverWatts(adapterInW: 0, systemLoadW: 15, batteryW: -15,
                                        updateTime: rig.now + 59, valid: true)
            rig.step(60, s)
        }
        #expect(rig.liveDisabled == 1)
        #expect(rig.monitor.liveWattsCheck == .init(matches: 0, disabled: true))
    }

    @Test func agreeingSMCCountsMatches() {
        let rig = Rig()
        var s = PowerSnapshot(isExternalConnected: false, adapterInW: 0, systemLoadW: 15.1, batteryW: -14.8)
        s.liveSample = LivePower(systemLoadW: 15.1, batteryW: -14.8)
        s.driverWatts = DriverWatts(adapterInW: 0, systemLoadW: 15.7, batteryW: -15.7, updateTime: rig.now, valid: true)
        rig.step(1, s)
        #expect(rig.monitor.liveWattsCheck == .init(matches: 1, disabled: false))
        #expect(rig.liveDisabled == 0)
    }

    /// 2026-11-22: right after unplugging from the 80% hold the driver still published its
    /// pre-unplug 15,019 min (250 h) while the battery delivered 26.3 W (≈ 130 min).
    @Test func replacesLaggingTimeToEmptyWithMeasured() {
        let rig = Rig()
        rig.step(0, PowerSnapshot(isExternalConnected: false, batteryW: -26.3, batteryVoltageV: 12.3,
                                  remainingCapacitymAh: 4626, timeToEmptyMin: 15019))
        #expect(rig.monitor.snapshot?.timeToEmptyMin == 130)
    }

    @Test func keepsAgreeingTimeToEmpty() {
        let rig = Rig()
        rig.step(0, PowerSnapshot(isExternalConnected: false, batteryW: -26.3, batteryVoltageV: 12.3,
                                  remainingCapacitymAh: 4626, timeToEmptyMin: 138))
        #expect(rig.monitor.snapshot?.timeToEmptyMin == 138)
    }

    @Test func holdToChargingWaitsForHysteresis() {
        let rig = Rig()
        rig.step(0, PowerSnapshot(isExternalConnected: true, batteryW: 0))
        rig.step(1, PowerSnapshot(isExternalConnected: true, batteryW: 20))
        #expect(rig.monitor.state == .hold)
        rig.step(2, PowerSnapshot(isExternalConnected: true, batteryW: 20))
        #expect(rig.monitor.state == .charging)
    }
}

private let t0 = Date(timeIntervalSince1970: 1_795_329_000)

/// 80% left (4,626 mAh at 12.3 V), as on 2026-11-22. At 26.3 W that lasts about 130 min.
private func reading(connected: Bool = false, batteryW: Double, minutes: Int?,
                     remaining: Int? = 4626) -> PowerSnapshot {
    PowerSnapshot(isExternalConnected: connected, batteryW: batteryW, batteryVoltageV: 12.3,
                  remainingCapacitymAh: remaining, timeToEmptyMin: minutes)
}

struct TimeToEmptyCheckTests {
    /// Just after an unplug the driver still publishes the hold drift's 250 h at 26.3 W.
    @Test func laggingDriverEstimateIsReplacedByMeasured() {
        var check = TimeToEmptyCheck()
        let s = reading(batteryW: -26.3, minutes: 15019)
        check.record(s, at: t0)
        #expect(check.checked(s) == 130)
    }

    /// After an unplug from zero current the driver publishes 65535 ("no estimate") until it refreshes.
    @Test func missingDriverEstimateUsesMeasured() {
        var check = TimeToEmptyCheck()
        let s = reading(batteryW: -26.3, minutes: nil)
        check.record(s, at: t0)
        #expect(check.checked(s) == 130)
    }

    /// 2026-11-22 unplug, first driver refresh: 4,602 mAh, 12.146 V, −22.82 W → both 147 min.
    @Test func measuredMatchesTheDriverAfterItsRefresh() {
        var check = TimeToEmptyCheck()
        let s = PowerSnapshot(isExternalConnected: false, batteryW: -22.82, batteryVoltageV: 12.146,
                              remainingCapacitymAh: 4602, timeToEmptyMin: nil)
        check.record(s, at: t0)
        #expect(check.checked(s) == 147)
    }

    /// `ioreg-replugged.txt`: 4,698 mAh, 12.298 V, −16.86 W, driver 225 min (measured ≈ 206).
    @Test func agreeingDriverEstimateIsKept() {
        var check = TimeToEmptyCheck()
        let s = PowerSnapshot(isExternalConnected: false, batteryW: -16.86, batteryVoltageV: 12.298,
                              remainingCapacitymAh: 4698, timeToEmptyMin: 225)
        check.record(s, at: t0)
        #expect(check.checked(s) == 225)
    }

    @Test func withheldUntilADrainIsMeasured() {
        let check = TimeToEmptyCheck()
        #expect(check.checked(reading(batteryW: -26.3, minutes: 130)) == nil)
    }

    @Test func keptWhenCapacityIsUnknown() {
        var check = TimeToEmptyCheck()
        let s = reading(batteryW: -26.3, minutes: 15019, remaining: nil)
        check.record(s, at: t0)
        #expect(check.checked(s) == 15019)
    }

    /// Drift recorded while plugged in must not dilute the drain measured after the unplug.
    @Test func unplugStartsAFreshMeasurement() {
        var check = TimeToEmptyCheck()
        for i in 0..<10 {
            check.record(reading(connected: true, batteryW: -0.3, minutes: 14605), at: t0 + Double(i))
        }
        let s = reading(batteryW: -26.3, minutes: 130)
        check.record(s, at: t0 + 10)
        #expect(check.checked(s) == 130)
    }

    @Test func oldDrainLeavesTheWindow() {
        var check = TimeToEmptyCheck()
        for i in 0..<10 {
            check.record(reading(batteryW: -1, minutes: 130), at: t0 + Double(i))
        }
        let s = reading(batteryW: -26.3, minutes: 130)
        check.record(s, at: t0 + 80)
        #expect(check.checked(s) == 130)
    }
}
