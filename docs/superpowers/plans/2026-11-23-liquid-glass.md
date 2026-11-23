# Liquid Glass Main Window and Dropdown Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn the main window into Apple-style floating Liquid Glass over full-bleed content, color only the parts that are active, then carry the same rules into the menu bar dropdown.

**Architecture:** Two pure, tested decisions (which node is lit and with what tint; what the bottom summary bar says) feed SwiftUI views. All glass goes through one `glassSurface` modifier that uses `glassEffect` on macOS 26+ and today's solid fills below. Nothing in `Zappie/Power/` changes.

**Tech Stack:** Swift 6, SwiftUI (macOS 14 target, `glassEffect` on 26+), Swift Testing, XcodeGen.

**Spec:** `docs/superpowers/specs/2026-11-23-liquid-glass-design.md` (mockups in `docs/superpowers/specs/2026-11-23-liquid-glass/`).

## Global Constraints

- Deployment target stays macOS 14.0; every Liquid Glass API call is inside `if #available(macOS 26, *)`.
- Below macOS 26: same layout, solid fills (`Theme.card`, `Theme.border`), same active-only tint rule.
- Glass variant: clear (the user chose the clearer strength). Node tint opacity ≈ 0.18 (system node: none).
- Colors: adapter `#967CEC`, battery `#0FAA7B`, USB `#2563C9` (existing `Theme`). Dark only.
- No colored gradients or glows behind glass. Flow lines end at node edges.
- User-facing strings Korean; identifiers/comments English. Conventional Commits, one commit per task, attribution line per system reminder.
- `scripts/test.sh` must pass at the end of every task. Install with `scripts/install.sh` only in Task 6/7.
- Main-window CPU target: not noticeably above 2.56 % (overview open, 60 s average).

## Review Focus

1. **Hold state with different reasons** (charge limit / fully charged / other pause): the summary bar's last item must stay short and correct for each → tests in Task 2.
2. **Telemetry not valid yet** (`telemetryValid == false`, values nil): summary bar shows "—", nothing crashes, nothing is lit as if active → test in Task 2 and Task 1.
3. **Charger plugged into a USB-C port** (`isInput` port): lit with the adapter tint, not USB, and only while the adapter is active → test in Task 1.
4. **Minimum window width 960 pt:** sidebar (≈216 pt with inset) + a 780 pt summary bar does not fit; the bar must shrink to the content width minus 32 pt, never overlap the sidebar → checked in `main-overview-narrow.png` (Task 5).
5. **Assisted state** (adapter connected, battery helping): both adapter and battery lit at once → test in Task 1.

---

### Task 1: Which flow nodes are lit

**Files:**
- Modify: `Zappie/UI/PowerTree.swift` (add computed properties after `anyPortConnected`)
- Test: `ZappieTests/PowerTreeTests.swift`

**Interfaces:**
- Produces: `PowerTree.adapterTint: Tint?`, `PowerTree.batteryTint: Tint?`, `PowerTree.portTint(_ port: PowerTree.Port) -> Tint?`. `nil` = not lit (clear glass, gray icon). The system node is never lit, so it has no property.

- [ ] **Step 1: Write the failing tests** in `PowerTreeTests`:

```swift
@Test func onlyActiveSourcesAreLit() {
    let charging = tree(.charging, PowerSnapshot(isExternalConnected: true, adapterInW: 45, systemLoadW: 12, batteryW: 31))
    #expect(charging.adapterTint == .adapter)
    #expect(charging.batteryTint == .battery)
    let battery = tree(.battery, PowerSnapshot(isExternalConnected: false, adapterInW: 0, systemLoadW: 12, batteryW: -12))
    #expect(battery.adapterTint == nil)
    #expect(battery.batteryTint == .battery)
    let hold = tree(.hold, PowerSnapshot(isExternalConnected: true, adapterInW: 12, systemLoadW: 12, batteryW: 0))
    #expect(hold.adapterTint == .adapter)
    #expect(hold.batteryTint == nil)
    let assisted = tree(.assisted, PowerSnapshot(isExternalConnected: true, adapterInW: 30, systemLoadW: 38, batteryW: -8))
    #expect(assisted.adapterTint == .adapter)
    #expect(assisted.batteryTint == .battery)
}

@Test func onlyPortsSendingPowerAreLit() {
    let s = PowerSnapshot(isExternalConnected: true, adapterInW: 20, systemLoadW: 20, batteryW: 0,
                          portOutputs: [PortOutput(port: 2, watts: 9.0, deviceName: "iPhone")],
                          usbDevices: [3: "SSD"])
    let t = tree(.hold, s)
    #expect(t.portTint(t.ports[1]) == .usb)       // port 2: drawing 9 W
    #expect(t.portTint(t.ports[0]) == nil)        // port 1: empty
    #expect(t.portTint(t.ports[2]) == nil)        // port 3: device, no watts
}

@Test func chargerPortIsLitAsAdapterOnlyWhileAdapterActive() {
    let input = PowerInput(port: .usbC(1), source: "USB-PD", negotiatedW: 68)
    let on = tree(.hold, PowerSnapshot(isExternalConnected: true, adapterInW: 22, systemLoadW: 22, batteryW: 0,
                                       powerInput: input))
    #expect(on.portTint(on.ports[0]) == .adapter)
}
```

(If the fixture layout gives different port indices, look the port up by `name`/`isInput` instead of index; the expectations stay the same.)

- [ ] **Step 2: Run** `scripts/test.sh` → FAIL: `value of type 'PowerTree' has no member 'adapterTint'`.
- [ ] **Step 3: Implement** the three members in `PowerTree.swift`: `adapterTint` is `.adapter` iff `adapterActive`; `batteryTint` is `.battery` iff `batteryLink != .idle`; `portTint` returns `.adapter` for `isInput` when `adapterActive`, `.usb` when `active`, else `nil`.
- [ ] **Step 4: Run** `scripts/test.sh` → all pass.
- [ ] **Step 5: Commit** `feat: decide which flow nodes are lit from the power state`.

### Task 2: Summary bar content

**Files:**
- Modify: `Zappie/UI/OverviewPresentation.swift` (new nested type + property)
- Test: `ZappieTests/OverviewPresentationTests.swift`

**Interfaces:**
- Consumes: `PowerTree.adapterTint`, `PowerTree.batteryTint` (Task 1) — or the same rules from `PowerState` directly.
- Produces:

```swift
struct SummaryBar: Equatable {
    enum Dot: Equatable { case adapter, battery, usb, system, idle, none }
    struct Item: Equatable { var label: String; var value: String; var dot: Dot }
    var items: [Item]   // always 5, in order: 입력, 시스템, 배터리, USB 기기, state item
    init(snapshot: PowerSnapshot, state: PowerState)
}
```

- [ ] **Step 1: Write the failing tests:**

```swift
@Test func summaryBarWhileCharging() {
    let bar = SummaryBar(snapshot: PowerSnapshot(isExternalConnected: true, adapterInW: 42.9, systemLoadW: 15.9,
                                                 batteryW: 31.4, percent: 62, timeToFullMin: 24,
                                                 portOutputs: [PortOutput(port: 2, watts: 11.9)]),
                         state: .charging)
    #expect(bar.items.map(\.label) == ["입력", "시스템", "배터리", "USB 기기", "완료까지"])
    #expect(bar.items.map(\.value) == ["42.9 W", "15.9 W", "+31.4 W", "11.9 W", "약 24분"])
    #expect(bar.items.map(\.dot) == [.adapter, .system, .battery, .usb, .none])
}

@Test func summaryBarOnBattery() {
    let bar = SummaryBar(snapshot: PowerSnapshot(isExternalConnected: false, adapterInW: 0, systemLoadW: 28.1,
                                                 batteryW: -28.1, percent: 62, timeToEmptyMin: 190), state: .battery)
    #expect(bar.items[0] == .init(label: "입력", value: "—", dot: .idle))
    #expect(bar.items[2].dot == .battery)
    #expect(bar.items[3] == .init(label: "USB 기기", value: "0.0 W", dot: .idle))
    #expect(bar.items[4] == .init(label: "남은 시간", value: "약 3시간 10분", dot: .none))
}

@Test func summaryBarStateItemWhileHeld() {
    func last(_ s: PowerSnapshot) -> SummaryBar.Item { SummaryBar(snapshot: s, state: .hold).items[4] }
    let base = PowerSnapshot(isExternalConnected: true, adapterInW: 28, systemLoadW: 28, batteryW: 0, percent: 80)
    var limit = base; limit.notChargingReason = ChargeReason.chargeLimit
    #expect(last(limit) == .init(label: "충전 한도", value: "80%", dot: .none))
    var full = base; full.fullyCharged = true
    #expect(last(full) == .init(label: "상태", value: "완충", dot: .none))
    #expect(last(base) == .init(label: "상태", value: "80% 유지", dot: .none))
    #expect(SummaryBar(snapshot: base, state: .hold).items[2].dot == .idle)
}

@Test func summaryBarBeforeTelemetry() {
    let bar = SummaryBar(snapshot: PowerSnapshot(isExternalConnected: false, percent: 78, telemetryValid: false),
                         state: .battery)
    #expect(bar.items[1].value == "—")
    #expect(bar.items[2].value == "—")
}
```

(Adjust field names to `PowerSnapshot`'s real initializer labels if they differ; keep the expected strings.)

- [ ] **Step 2: Run** `scripts/test.sh` → FAIL: `cannot find 'SummaryBar'`.
- [ ] **Step 3: Implement** `SummaryBar` in `OverviewPresentation.swift`. Values via `Format.watts` / `Format.signedWatts` / `Format.duration`. Dots: 입력 `.adapter` iff state ≠ `.battery`; 배터리 `.battery` iff state ≠ `.hold`; USB `.usb` iff `usbOutW > 0`; 시스템 always `.system`. State item: `.charging` → "완료까지"/time-to-full; `.battery`, `.assisted` → "남은 시간"/time-to-empty; `.hold` → as in the test (chargeLimit → "충전 한도"/percent; fullyCharged → "상태"/"완충"; otherwise "상태"/"<percent> 유지").
- [ ] **Step 4: Run** `scripts/test.sh` → all pass.
- [ ] **Step 5: Commit** `feat: summary bar content for the main window`.

### Task 3: Glass surface primitive

**Files:**
- Create: `Zappie/UI/Glass.swift`

**Interfaces:**
- Produces:
  - `extension View { func glassSurface<S: Shape>(_ shape: S, tint: Tint? = nil) -> some View }` — macOS 26+: `glassEffect(Glass.clear.tint(tint.map { Theme.color($0).opacity(0.18) }), in: shape)`; below: `background(Theme.card, in: shape)` + `Theme.color(tint).opacity(0.12)` fill when tinted + `overlay(shape.stroke(Theme.border))`.
  - `struct GlassGroup<Content: View>: View` — wraps content in `GlassEffectContainer` on 26+ (so neighbouring glass blends correctly), plain `content` below.
  - `extension Theme { static let pillHeight: CGFloat = 44 }`.

- [ ] **Step 1:** Write `Glass.swift` with the two members above. No unit test (pure view code; availability can't be unit-tested).
- [ ] **Step 2: Run** `scripts/test.sh` → builds, all tests pass. Note in the commit body that the `< 26` branch is compile-checked only (no macOS 14 machine).
- [ ] **Step 3: Commit** `feat: glassSurface modifier with a solid fallback below macOS 26`.

### Task 4: Window shell — floating sidebar and title pill

**Files:**
- Modify: `Zappie/ZappieApp.swift:37-40` (window style), `Zappie/UI/MainWindow.swift` (sidebar, layout), `Zappie/UI/DetailTabs.swift` (`TabPage` header)
- Create: `Zappie/UI/TitlePill.swift`

**Interfaces:**
- Consumes: `glassSurface`, `GlassGroup` (Task 3).
- Produces:
  - `MainSection.symbol: String` — 개요 `bolt.horizontal.circle`, 기록 `chart.xyaxis.line`, 어댑터 `powerplug.portrait`, 배터리 `battery.75percent`, 설정 `gearshape`.
  - `struct TitlePill: View { init(title: String, badge: String? = nil, badgeTint: Tint = .inactive, updated: Date? = nil) }` — glass capsule, height `Theme.pillHeight`; shows "방금 갱신" via `Format.updatedAgo` in a 1 s `TimelineView` when `updated` is given.
  - `MainWindow.contentInset: EdgeInsets` (static) — leading = sidebar width 206 + 2×10 inset, top = 16 + pill height + 12; tabs pad their content by it.

- [ ] **Step 1:** `Window(...)` gets `.windowStyle(.hiddenTitleBar)` so content runs under the title bar and the traffic lights stay where macOS puts them.
- [ ] **Step 2:** `MainWindow` becomes a `ZStack(alignment: .topLeading)`: the selected tab fills the window (`Theme.background`, `.ignoresSafeArea()`), and on top a floating sidebar: width 206, inset 10 pt left/bottom, top at 44 pt (below the traffic lights), `glassSurface(RoundedRectangle(cornerRadius: 24, style: .continuous))`, items as `Label(item.rawValue, systemImage: item.symbol)`, selected item in a capsule `Color.white.opacity(0.10)` with a 0.6 pt `white.opacity(0.22)` stroke. Remove the old divider and `Theme.sidebar` fill.
- [ ] **Step 3:** `TabPage` replaces its 22 pt title `Text` with a pinned `TitlePill(title:)` (16 pt from the top, leading edge at the content inset) and pads its scroll content by `contentInset`.
- [ ] **Step 4: Run** `TEST_RUNNER_ZAPPIE_RENDER_DIR=<scratchpad>/r4 scripts/test.sh` → pass; open `main-overview.png` and check the sidebar floats inset with icons and no traffic-light overlap (glass itself will not render — expect the solid fallback look).
- [ ] **Step 5: Commit** `feat: floating glass sidebar and title pill`.

### Task 5: Overview — glass flow nodes, bare chart, summary bar

**Files:**
- Modify: `Zappie/UI/PowerTreeView.swift` (node surface + tint), `Zappie/UI/OverviewView.swift` (layout), `Zappie/UI/HistoryChartCard.swift` (external range, bare style)
- Modify: `Zappie/UI/OverviewPresentation.swift`, `ZappieTests/OverviewPresentationTests.swift` — delete `Composition` and its three tests (`compositionSplits…`, `compositionClamps…`, `noCompositionOnBattery`); the summary bar replaces that card.
- Create: `Zappie/UI/SummaryBarView.swift`

**Interfaces:**
- Consumes: `PowerTree.adapterTint/batteryTint/portTint` (Task 1), `SummaryBar` (Task 2), `glassSurface`/`GlassGroup` (Task 3), `TitlePill`, `MainWindow.contentInset` (Task 4).
- Produces:
  - `HistoryChartCard(history:, range: Binding<HistoryRange>? = nil, chrome: Bool = true, …)` — with `range == nil` it keeps its own `@State` and picker (기록 tab unchanged); with a binding and `chrome == false` it draws no card background and no picker.
  - `struct RangePill: View { @Binding var range: HistoryRange }` — glass capsule with the three segments.
  - `struct SummaryBarView: View { let bar: SummaryBar }` — glass capsule, height 90, width `min(780, available − 32)`, values 21 pt bold white, labels 13 pt with an 8 pt dot (`.idle` → `Theme.inactive`, `.system` → `Theme.systemLine`, `.none` → no dot).

- [ ] **Step 1: PowerTreeView nodes.** `node(...)` takes `lit: Tint?` instead of deciding color itself: background `glassSurface(RoundedRectangle(cornerRadius: metrics.radius + 8, style: .continuous), tint: lit)`; icon color `Theme.color(lit)` when lit, else `Theme.secondaryText` (system node keeps `Theme.text`); content opacity 1 when lit, 0.6 when not (empty ports keep 0.55). Battery heat `alert` still recolors the detail line and adds its 1.5 pt stroke. Wrap the node layer in `GlassGroup`. Connectors are unchanged (they already end at node edges).
- [ ] **Step 2: OverviewView layout.** Remove the "전력 흐름" `Card` (tree sits directly on the canvas, max width ~760, centered) and the composition card. `TitlePill(title: "개요", badge: p.badge, badgeTint: p.badgeTint, updated: s.updateTime)` pinned top-left; `RangePill` pinned top-right (16 pt from top and right). Chart: `HistoryChartCard(history:, range: $range, chrome: false)`, `@State range` owned by `OverviewView`. USB / 어댑터 / 배터리 cards stay below as today. `SummaryBarView` overlaid at the bottom center, 16 pt from the bottom; scroll content gets bottom padding 90 + 32 so the last card can scroll clear.
- [ ] **Step 3: Run** `TEST_RUNNER_ZAPPIE_RENDER_DIR=<scratchpad>/r5 scripts/test.sh` → pass. Check `main-overview.png` (1200 wide) and `main-overview-narrow.png` (960 wide): summary bar inside the content area, not under the sidebar; lit/unlit nodes match the charging fixture; dropdown renders still sane (they share `PowerTreeView`).
- [ ] **Step 4: Commit** `feat: floating glass flow nodes and summary bar on the overview`.

### Task 6: Install and check the real glass

- [ ] **Step 1: Run** `scripts/install.sh` → Release build, installs, relaunches `/Applications/Zappie.app`.
- [ ] **Step 2:** Screenshot the real main window (computer-use `app_screenshot` of Zappie, or `screencapture -l` if Screen Recording is granted). Needs the user at the Mac to approve; if they are away, say so and send the Task 5 renders labeled "배치만 확인, 유리는 미확인".
- [ ] **Step 3:** Measure CPU with the overview open: `ps -o %cpu -p <pid>` sampled every second for 60 s, average. Compare to 2.56 %. If clearly higher, note it and propose the fix (e.g. fewer glass layers) rather than silently shipping.
- [ ] **Step 4:** Send renders/screenshots to the user with `SendUserFile`.

### Task 7: Dropdown

**Files:**
- Modify: `Zappie/UI/DropdownView.swift`

**Interfaces:**
- Consumes: `glassSurface`, `GlassGroup` (Task 3); node tinting already comes through `PowerTreeView` (Task 5).

- [ ] **Step 1:** Remove the card background/stroke around `PowerTreeView(…, metrics: .compact)` so its glass nodes sit on the dropdown background. 상세 버튼: macOS 26+ `.buttonStyle(.glassProminent).tint(Theme.adapter)`; below, today's look. Settings menu button: `glassSurface(RoundedRectangle(cornerRadius: 12, style: .continuous))`.
- [ ] **Step 2: Run** `TEST_RUNNER_ZAPPIE_RENDER_DIR=<scratchpad>/r7 scripts/test.sh` → pass; check `dropdown-charging/battery/hold/hub.png`.
- [ ] **Step 3:** `scripts/install.sh`; screenshot the real dropdown if the user is at the Mac.
- [ ] **Step 4:** Update `docs/SPEC.md` §4 (glass tokens: clear variant, tint 0.18, radii) and §5 (5-2 dropdown, 5-3 main window layout: floating sidebar, pills, summary bar, active-only tint).
- [ ] **Step 5: Commit** `feat: glass flow nodes and buttons in the dropdown` (SPEC change in the same commit), then send the dropdown renders/screenshots to the user.
