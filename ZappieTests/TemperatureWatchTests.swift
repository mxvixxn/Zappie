import Foundation
import Testing
@testable import Zappie

/// Heat warning only (Zappie stays read-only; it never stops charging itself).
/// Warn at 40 °C, high at 45 °C, clear below 38 °C; notify once per hot spell, at most every 30 min.
struct TemperatureWatchTests {
    let t0 = Date(timeIntervalSince1970: 1_791_020_000)

    @Test func normalTemperatureIsQuiet() {
        var w = TemperatureWatch()
        #expect(w.update(33.4, at: t0) == nil)
        #expect(w.level == .normal)
    }

    @Test func crossingFortyWarnsOnce() {
        var w = TemperatureWatch()
        #expect(w.update(40.2, at: t0) == .warm)
        #expect(w.level == .warm)
        #expect(w.update(40.8, at: t0 + 60) == nil)
    }

    @Test func fortyFiveEscalates() {
        var w = TemperatureWatch()
        _ = w.update(41, at: t0)
        #expect(w.update(45.3, at: t0 + 60) == .hot)
        #expect(w.level == .hot)
    }

    @Test func staysWarnUntilBelowThirtyEight() {
        var w = TemperatureWatch()
        _ = w.update(40.5, at: t0)
        _ = w.update(39, at: t0 + 60)
        #expect(w.level == .warm)
        _ = w.update(37.9, at: t0 + 120)
        #expect(w.level == .normal)
    }

    @Test func noRepeatNotificationWithinThirtyMinutes() {
        var w = TemperatureWatch()
        _ = w.update(40.5, at: t0)
        _ = w.update(37, at: t0 + 300)
        #expect(w.update(40.5, at: t0 + 600) == nil)
        #expect(w.level == .warm)
        _ = w.update(37, at: t0 + 1200)
        #expect(w.update(40.5, at: t0 + 1801) == .warm)
    }

    @Test func missingTemperatureChangesNothing() {
        var w = TemperatureWatch()
        _ = w.update(41, at: t0)
        #expect(w.update(nil, at: t0 + 60) == nil)
        #expect(w.level == .warm)
    }
}

struct TemperatureDisplayTests {
    @Test func batteryNodeShowsHeat() {
        let s = PowerSnapshot(isExternalConnected: true, adapterInW: 40, systemLoadW: 20, batteryW: 20, temperatureC: 41.24)
        let tree = PowerTree(snapshot: s, state: .charging, heat: .warm)
        #expect(tree.batteryHeat == "41.2 °C · 뜨거움")

        let hot = PowerTree(snapshot: s, state: .charging, heat: .hot)
        #expect(hot.batteryHeat == "41.2 °C · 매우 뜨거움")
    }

    @Test func noHeatLineWhenNormal() {
        let s = PowerSnapshot(isExternalConnected: true, adapterInW: 40, systemLoadW: 20, batteryW: 20, temperatureC: 33)
        #expect(PowerTree(snapshot: s, state: .charging).batteryHeat == nil)
    }

    @Test func notificationText() {
        #expect(TemperatureWatch.message(for: .warm, temperatureC: 40.6, charging: true)
                == .init(title: "배터리 온도가 높습니다 (40.6 °C)",
                         body: "충전 중 배터리가 뜨거워졌습니다. 통풍이 잘되는 곳에 두거나 무거운 작업을 잠시 줄여 주세요."
                             + " 온도가 너무 높으면 macOS가 충전을 늦추거나 잠시 멈출 수 있습니다."))
        #expect(TemperatureWatch.message(for: .hot, temperatureC: 45.2, charging: false).title
                == "배터리 온도가 매우 높습니다 (45.2 °C)")
    }
}

@MainActor
struct TemperatureMonitorTests {
    @Test func monitorNotifiesOnHotSpell() {
        var sent: [TemperatureWatch.Message] = []
        var reading = PowerSnapshot(isExternalConnected: true, batteryW: 10, temperatureC: 33)
        var now = Date(timeIntervalSince1970: 1_791_020_000)
        let monitor = PowerMonitor(read: { reading }, now: { now }, logReason: { _ in },
                                   notify: { sent.append($0) })
        monitor.refresh()
        reading.temperatureC = 40.6
        now += 60
        monitor.refresh()
        now += 60
        monitor.refresh()
        #expect(sent.count == 1)
        #expect(monitor.heat == .warm)
    }
}

/// Battery assist alert: the adapter falls short and the battery helps by 1 W or more for 10 s.
/// Once per assist spell, at most every 30 min.
struct AssistWatchTests {
    let t0 = Date(timeIntervalSince1970: 1_795_330_000)
    let assist = PowerSnapshot(isExternalConnected: true, adapterInW: 30, systemLoadW: 38, batteryW: -8)

    @Test func notifiesAfterTenSecondsOfAssist() {
        var w = AssistWatch()
        #expect(w.update(.assisted, assist, at: t0) == false)
        #expect(w.update(.assisted, assist, at: t0 + 9) == false)
        #expect(w.update(.assisted, assist, at: t0 + 10) == true)
        #expect(w.update(.assisted, assist, at: t0 + 11) == false)
    }

    @Test func briefAssistRestartsTheCount() {
        var w = AssistWatch()
        _ = w.update(.assisted, assist, at: t0)
        _ = w.update(.hold, assist, at: t0 + 5)
        _ = w.update(.assisted, assist, at: t0 + 6)
        #expect(w.update(.assisted, assist, at: t0 + 15) == false)
        #expect(w.update(.assisted, assist, at: t0 + 16) == true)
    }

    /// Under 1 W is too small to matter, and may be drift not yet seen (e.g. at 100%).
    @Test func smallAssistIsQuiet() {
        var w = AssistWatch()
        var small = assist
        small.batteryW = -0.6
        _ = w.update(.assisted, small, at: t0)
        #expect(w.update(.assisted, small, at: t0 + 60) == false)
    }

    @Test func atMostOnceEveryThirtyMinutes() {
        var w = AssistWatch()
        _ = w.update(.assisted, assist, at: t0)
        #expect(w.update(.assisted, assist, at: t0 + 10) == true)
        _ = w.update(.hold, assist, at: t0 + 20)
        _ = w.update(.assisted, assist, at: t0 + 100)
        #expect(w.update(.assisted, assist, at: t0 + 110) == false)
        // Same spell, past the 30 min: still quiet, it was already passed over.
        #expect(w.update(.assisted, assist, at: t0 + 1900) == false)
        _ = w.update(.hold, assist, at: t0 + 1950)
        _ = w.update(.assisted, assist, at: t0 + 2000)
        #expect(w.update(.assisted, assist, at: t0 + 2010) == true)
    }

    @Test func messageNamesTheShortfall() {
        let m = AssistWatch.message(for: assist)
        #expect(m.title == "배터리가 전력을 보태고 있습니다")
        #expect(m.body == "Mac이 38.0 W를 쓰는데 어댑터는 30.0 W만 공급해 배터리가 8.0 W를 보태고 있습니다."
                    + " 전원이 연결돼 있어도 배터리 잔량이 줄어듭니다.")
    }

    @Test func messageWithoutWatts() {
        let m = AssistWatch.message(for: PowerSnapshot(isExternalConnected: true))
        #expect(m.body == "어댑터 전력이 모자라 배터리가 보태고 있습니다. 전원이 연결돼 있어도 배터리 잔량이 줄어듭니다.")
    }
}

@MainActor
struct AssistMonitorTests {
    private func alerts(for reading: PowerSnapshot, seconds: Int) -> [AlertMessage] {
        var sent: [AlertMessage] = []
        var now = Date(timeIntervalSince1970: 1_795_330_000)
        let monitor = PowerMonitor(read: { reading }, now: { now }, logReason: { _ in }, notify: { _ in },
                                   notifyAssist: { sent.append($0) })
        for _ in 0...seconds {
            monitor.refresh()
            now += 1
        }
        return sent
    }

    @Test func notifiesWhenTheAdapterFallsShort() {
        let s = PowerSnapshot(isExternalConnected: true, adapterInW: 30, systemLoadW: 38, batteryW: -8)
        #expect(alerts(for: s, seconds: 20).count == 1)
    }

    /// The 2026-11-22 case: −0.3 W at the 80% limit is holding, never an alert.
    @Test func chargeLimitDriftNeverNotifies() {
        let s = PowerSnapshot(isExternalConnected: true, adapterInW: 33.1, systemLoadW: 33.4, batteryW: -0.3,
                              notChargingReason: ChargeReason.chargeLimit)
        #expect(alerts(for: s, seconds: 60).isEmpty)
    }
}
