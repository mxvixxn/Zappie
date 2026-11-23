# Liquid Glass for the main window and dropdown — design

Date: 2026-11-23. Mockups the user approved: `2026-11-23-liquid-glass/mockup-{charging,battery,bypass}.png`
(drawn off-screen by `mockup-render.swift`; the glass there is imitated, not the real effect).

## Intent

The user loves Liquid Glass and wants Zappie's main window to feel like an Apple app on macOS 26+:
glass that **floats over content**, not tinted cards on a gradient. Their words while reviewing:
mockup 2 (glass cards on a colored gradient) "looks like an Android gradient, not Liquid Glass";
"make the glass clearer"; "the flow diagram is the most important part — it should float too";
"color should appear only on what is active right now, for readability".

Success: opening the main window on this Mac (macOS 27) shows floating glass panels with the
content visibly passing under them, the flow diagram reads at a glance which parts are working,
and nothing got harder to read than today.

## Approaches considered

1. **Frame only** — native glass sidebar, toolbar and segmented control; cards stay solid.
   Safe, but the user wanted more.
2. **Glass cards on a colored gradient backdrop** — rejected by the user: reads as a gradient
   theme, not as Apple's floating glass.
3. **Floating glass layer over full-bleed content (chosen)** — Apple's own model: glass is the
   layer you act on and read from (navigation, controls, the flow nodes, a summary bar);
   content sits on a plain dark canvas and scrolls under it.

## Goals

**Window shell (all tabs)**
- Traffic lights stay where macOS puts them, on the window itself, **outside** the glass.
- Sidebar becomes a floating glass panel starting below the traffic lights, inset from the
  window edges, with an SF Symbol per item (개요, 기록, 어댑터, 배터리, 설정).
- Top of the content: a floating glass "title pill" — tab name, state badge, "방금 갱신".
- Content is full-bleed on the plain dark background and scrolls under the floating panels.

**Overview tab**
- Flow diagram (`PowerTreeView`) loses its outer card; each node is its own floating glass panel.
- **Color only when active** (from existing `PowerTree` data, no new logic in `Power/`):
  - adapter node tinted lavender only when `adapterActive`;
  - battery node tinted emerald only when `batteryLink != .idle`;
  - each port tinted cobalt only when `port.active`;
  - system node never tinted;
  - inactive nodes: clear glass, gray icon, content at reduced opacity; their links gray dashed.
- Flow lines stop at node edges (nothing smears through the glass); no glow behind nodes.
- Glass is the clear variant (the user picked the clearer of two strengths).
- History chart: no card; it spans the content width, and the 1시간/6시간/24시간 picker moves into
  a floating glass pill top-right.
- The "입력 전력 구성" card is replaced by a **floating glass summary bar** pinned to the bottom
  center (large: ~780×90 pt, values 21 pt): 입력 · 시스템 · 배터리 · USB 기기 · last item by state
  (충전 중 "완료까지", on battery "남은 시간", at the limit "충전 한도"). Each label has a colored
  dot, gray when that part is idle; values are white.
- The sections below the chart (USB 기기 출력, 어댑터, 배터리 tiles) stay as content and scroll
  under the summary bar; extra bottom padding so the last one can scroll clear of it.

**Dropdown (menu bar)** — after the main window is done
- Same rules at dropdown scale: flow nodes as glass with the active-only tint, footer buttons as
  glass. Header and layout otherwise unchanged. Shown to the user before it is considered done.

## Non-goals

- No change to data, polling, state rules, or anything in `Zappie/Power/`.
- History / 어댑터 / 배터리 / 설정 tab *contents* are not redesigned this round (they get the new
  shell only).
- No light mode, no English, no new settings.

## Anti-goals (a failure even if it "works")

- Numbers harder to read than today, or color on parts that are idle.
- Colored gradients or glows behind the glass (the rejected "Android" look).
- Main-window CPU noticeably above today's 2.56% (overview open, 60 s average).

## Constraints

- Deployment target macOS 14. Liquid Glass APIs (`glassEffect`, `GlassEffectContainer`) exist on
  macOS 26+, so every glass surface goes through one modifier with an `#available(macOS 26, *)`
  check; **below 26 it falls back to today's solid surfaces** (`Theme.card` / `Theme.background`),
  keeping the active-only tint rule.
- `ImageRenderer` (render snapshot tests) cannot draw real glass and draws ScrollView contents
  blank, so snapshots only prove layout. The real look must be checked on the running app,
  which needs a screenshot of its window: Screen Recording permission or a computer-use grant,
  i.e. the user at the Mac. Until then, say the glass itself is unverified.
- Project rules (CLAUDE.md): TDD for pure presentation logic, commit per change, install with
  `scripts/install.sh`, send renders after UI changes, update `docs/SPEC.md` §4–5.

## Calls made by Claude (user may overrule)

- The mockup's refresh + settings button pill is **dropped**: data refreshes every second on its
  own, and 설정 is already in the sidebar. The title pill and range pill stay.
- The tint decision ("is this node active?") goes into a small pure, tested function on
  `PowerTree` (or its presentation), so views don't re-derive it.
- Below macOS 26 the floating layout stays (inset sidebar, pills, summary bar) with solid fills,
  rather than keeping two different layouts.

## Left to the builder

Exact spacing, corner radii, glass variant/tint opacities after seeing the real effect, how the
chart's x-axis labels sit under the summary bar, the dropdown's exact node sizes.
