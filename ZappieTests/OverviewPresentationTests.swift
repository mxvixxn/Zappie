import Foundation
import Testing
@testable import Zappie

struct OverviewPresentationTests {
    let adapter = AdapterInfo(watts: 68, voltageV: 20, currentA: 3.39, name: "70W USB-C Power Adapter",
                              manufacturer: "Apple Inc.", protocolDescription: "pd charger")

    var charging: PowerSnapshot {
        PowerSnapshot(isExternalConnected: true, adapterInW: 45.2, systemLoadW: 12.3, batteryW: 31.4, adapterLossW: 0.233,
                      batteryVoltageV: 12.71, batteryCurrentA: 2.47, temperatureC: 33.42, percent: 62, cycleCount: 66,
                      designCapacitymAh: 6249, maxCapacityPercent: 100, timeToFullMin: 24, adapter: adapter)
    }

    var battery: PowerSnapshot {
        PowerSnapshot(isExternalConnected: false, adapterInW: 0, systemLoadW: 11.8, batteryW: -11.8,
                      batteryVoltageV: 12.3, batteryCurrentA: -1.124, percent: 80, timeToEmptyMin: 290)
    }

    @Test func compositionSplitsInputIntoSystemChargeAndOther() throws {
        let c = try #require(OverviewPresentation(snapshot: charging, state: .charging).composition)
        #expect(c.totalText == "45.2 W")
        #expect(c.rows.map(\.label) == ["시스템 소비", "배터리 충전", "기타·손실 (계산값)"])
        #expect(c.rows.map(\.valueText) == ["12.3 W · 27%", "31.4 W · 69%", "1.5 W · 3%"])
        #expect(abs(c.rows.map(\.fraction).reduce(0, +) - 1) < 0.0001)
    }

    @Test func compositionClampsNegativeOtherToZero() throws {
        let s = PowerSnapshot(isExternalConnected: true, adapterInW: 14.9, systemLoadW: 15.0, batteryW: 0)
        let c = try #require(OverviewPresentation(snapshot: s, state: .hold).composition)
        #expect(c.rows[2].valueText == "0.0 W · 0%")
        #expect(c.rows[1].valueText == "0.0 W · 0%")
    }

    @Test func noCompositionOnBattery() {
        #expect(OverviewPresentation(snapshot: battery, state: .battery).composition == nil)
    }

    @Test func adapterCard() throws {
        let a = try #require(OverviewPresentation(snapshot: charging, state: .charging).adapter)
        #expect(a.ratedText == "68 W")
        #expect(a.subtitle == "70W USB-C Power Adapter")
        #expect(a.usageText == "66%")
        #expect(abs(a.usageFraction - 45.2 / 68) < 0.0001)
        #expect(a.negotiatedText == "20.0 V × 3.39 A")
        #expect(a.lossText == "0.2 W")
    }

    @Test func adapterCardNamesInputPort() throws {
        var s = charging
        s.powerInput = PowerInput(port: .usbC(1), source: "USB-PD", negotiatedW: 68)
        let a = try #require(OverviewPresentation(snapshot: s, state: .charging).adapter)
        #expect(a.subtitle == "70W USB-C Power Adapter · 왼쪽 뒤")
    }

    @Test func usageFractionIsClampedToOne() throws {
        var s = charging
        s.adapterInW = 80
        let a = try #require(OverviewPresentation(snapshot: s, state: .charging).adapter)
        #expect(a.usageFraction == 1)
    }

    @Test func noAdapterCardOnBattery() {
        #expect(OverviewPresentation(snapshot: battery, state: .battery).adapter == nil)
    }

    @Test func batteryTiles() {
        let tiles = OverviewPresentation(snapshot: charging, state: .charging).batteryTiles
        #expect(tiles.map(\.label) == ["전압", "전류", "온도", "사이클", "성능 최대치", "충전 한도"])
        #expect(tiles.map(\.value) == ["12.71 V", "+2.47 A", "33.4 °C", "66", "100%", "—"])

        let discharging = OverviewPresentation(snapshot: battery, state: .battery).batteryTiles
        #expect(discharging[1].value == "−1.12 A")
        #expect(discharging[2].value == "—")
    }

    @Test func updatedAgo() {
        let t = Date(timeIntervalSince1970: 1_790_950_000)
        #expect(Format.updatedAgo(t, now: t.addingTimeInterval(1)) == "방금 갱신")
        #expect(Format.updatedAgo(t, now: t.addingTimeInterval(14)) == "14초 전 갱신")
        #expect(Format.updatedAgo(t, now: t.addingTimeInterval(130)) == "2분 전 갱신")
        #expect(Format.updatedAgo(nil, now: t) == "")
    }
}

/// The floating bar at the bottom of the overview: 입력 · 시스템 · 배터리 · USB 기기 · state item.
struct SummaryBarTests {
    @Test func whileCharging() {
        let bar = SummaryBar(snapshot: PowerSnapshot(isExternalConnected: true, adapterInW: 42.9, systemLoadW: 15.9,
                                                     batteryW: 31.4, percent: 62, timeToFullMin: 24,
                                                     portOutputs: [PortOutput(port: 2, watts: 11.9)]),
                             state: .charging)
        #expect(bar.items.map(\.label) == ["입력", "시스템", "배터리", "USB 기기", "완료까지"])
        #expect(bar.items.map(\.value) == ["42.9 W", "15.9 W", "+31.4 W", "11.9 W", "약 24분"])
        #expect(bar.items.map(\.dot) == [.adapter, .system, .battery, .usb, .none])
    }

    @Test func onBattery() {
        let bar = SummaryBar(snapshot: PowerSnapshot(isExternalConnected: false, adapterInW: 0, systemLoadW: 28.1,
                                                     batteryW: -28.1, percent: 62, timeToEmptyMin: 190),
                             state: .battery)
        #expect(bar.items[0] == .init(label: "입력", value: "—", dot: .idle))
        #expect(bar.items[2].dot == .battery)
        #expect(bar.items[3] == .init(label: "USB 기기", value: "0.0 W", dot: .idle))
        #expect(bar.items[4] == .init(label: "남은 시간", value: "약 3시간 10분", dot: .none))
    }

    @Test func assistedLightsAdapterAndBattery() {
        let bar = SummaryBar(snapshot: PowerSnapshot(isExternalConnected: true, adapterInW: 30, systemLoadW: 38,
                                                     batteryW: -8, timeToEmptyMin: 400),
                             state: .assisted)
        #expect(bar.items[0].dot == .adapter)
        #expect(bar.items[2].dot == .battery)
        #expect(bar.items[4].label == "남은 시간")
    }

    @Test func stateItemWhileHeld() {
        func last(_ s: PowerSnapshot) -> SummaryBar.Item { SummaryBar(snapshot: s, state: .hold).items[4] }
        let base = PowerSnapshot(isExternalConnected: true, adapterInW: 28, systemLoadW: 28, batteryW: 0, percent: 80)
        var limit = base
        limit.notChargingReason = ChargeReason.chargeLimit
        #expect(last(limit) == .init(label: "충전 한도", value: "80%", dot: .none))
        var full = base
        full.fullyCharged = true
        #expect(last(full) == .init(label: "상태", value: "완충", dot: .none))
        #expect(last(base) == .init(label: "상태", value: "80% 유지", dot: .none))
        #expect(SummaryBar(snapshot: base, state: .hold).items[2].dot == .idle)
    }

    @Test func beforeTelemetry() {
        let bar = SummaryBar(snapshot: PowerSnapshot(isExternalConnected: false, percent: 78, telemetryValid: false),
                             state: .battery)
        #expect(bar.items[1].value == "—")
        #expect(bar.items[2].value == "—")
        #expect(bar.items[4].value == "계산 중")
    }
}
