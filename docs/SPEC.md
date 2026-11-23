# Zappie — 구현 명세 (Claude Code 작업용)

macOS 메뉴 막대 앱. 어댑터 입력 → 시스템 / 배터리로 흐르는 전력을 실시간으로 보여준다.
디자인 시안: claude.ai 캔버스 "Power Flow 메뉴 막대 앱" (드롭다운 3상태, 메인 창, 메뉴 막대 아이템). 아래에 필요한 수치를 모두 옮겨 두었다.

> ⚠️ 이 문서의 IOKit 키 이름·단위는 공개 오픈소스 예제를 근거로 정리한 것이며 Apple 공식 문서가 없다. **M0 단계에서 실제 기기 출력으로 반드시 검증**하고, 다르면 이 문서를 고친 뒤 진행할 것.

---

## 방향 (2026-10-03 결정)

Zappie는 **읽기 전용 모니터링 앱**이다. 충전 한도·방전·충전 차단처럼 SMC에 값을 쓰는 제어 기능은 넣지 않는다.
- 이유: 관리자 권한 도우미가 필요하고, 이 Mac(M5 Pro, macOS 27)에는 다른 도구들이 쓰던 충전 차단 키(`CH0B`, `CH0C`, `CHTE`)가 없어 시험 쓰기가 필요하며, macOS 기본 충전 한도·잠자기·비정상 종료와 충돌할 위험이 있다.
- 충전 한도는 macOS 기본 기능(설정 → 배터리), 충전 제어가 필요하면 AlDente 등과 함께 쓴다.
- macOS는 배터리가 너무 뜨거우면 충전을 스스로 늦추거나 멈춘다. Zappie는 `ChargerData.TimeChargingThermallyLimited`가 늘어나는 동안(3분 안에 증가)을 "온도로 충전 조절 중"으로 보여 주고, 시작될 때마다 `charge-reasons.jsonl`에 기록한다. 값의 정확한 의미(현재 상태 / 누적 시간)는 아직 관찰하지 못함(이 Mac에서 계속 0).
- 열 보호는 **경고만** 한다: 배터리 40 °C 이상 경고, 45 °C 이상 높은 경고, 38 °C 미만 해제(높은 경고는 43 °C 미만에서 경고로). 알림은 단계가 오를 때, 같은 단계는 30분에 한 번.

## 0. 환경

| 항목 | 값 |
|---|---|
| 언어 / UI | Swift 6, SwiftUI (+ Swift Charts) |
| 대상 | macOS 14+, **Apple Silicon 전용** (Intel은 `PowerTelemetryData` 없음). 13 이하는 `@Observable`·`chartXSelection`·`NSApp.activate()` 등 14 전용 API 때문에 미지원 |
| 메뉴 막대 | `MenuBarExtra` + `.menuBarExtraStyle(.window)` |
| 메인 창 | `Window` scene, 드롭다운 버튼에서 `openWindow(id:)` |
| App Sandbox | **끔** (개인용). 샌드박스에서 IORegistry 읽기 가능 여부는 미확인 |
| 배포 | 개인 빌드. App Store 대상 아님 |

Deprecated 주의: `kIOMasterPortDefault`는 macOS 12부터 deprecated → `kIOMainPortDefault` 사용.

---

## 1. 데이터 소스

`IOServiceMatching("AppleSmartBattery")` → `IORegistryEntryCreateCFProperties`로 딕셔너리를 통째로 읽는다.
일부 값(온도, raw 용량)은 자식 노드 `AppleSmartBatteryPack`의 `BatteryData`에만 있으므로 그 노드도 함께 읽는다.

> M0 검증 완료 (2026-10-02, Mac17,9 M5 Pro, macOS 27, 70W USB-C 어댑터). 원본 출력은 `docs/m0/`.

| 용도 | 키 | 단위 | 비고 |
|---|---|---|---|
| 어댑터 입력 | `PowerTelemetryData.SystemPowerIn` | mW | ✅ 확인. `SystemVoltageIn`(mV) × `SystemCurrentIn`(mA)와 일치 |
| 시스템 소비 | `PowerTelemetryData.SystemLoad` | mW | ✅ 확인 |
| 배터리 전력 | `PowerTelemetryData.BatteryPower` | mW | ✅ 충전 +, 방전 −. 방전 시 −16,860 = `SystemLoad`와 같음. (`BatteryData.BatteryPower`는 −13,822로 V×I와 일치 — 셀 단자 기준) |
| 어댑터 손실 | `PowerTelemetryData.AdapterEfficiencyLoss` | mW | M0에서 새로 발견. 손실 계산에 직접 사용 가능 |
| 배터리 전압 | `Voltage` | mV | ✅ 확인 |
| 배터리 전류 | `InstantAmperage` | mA | ✅ 방전 −1,124 |
| 온도 | **Pack** `BatteryData.Temperature` | 0.01 °C | ⚠️ 최상위 `Temperature` 없음. Pack 노드에만 있음 (`VirtualTemperature`도 동일 값) |
| 사이클 | `CycleCount` | 회 | ✅ 확인 |
| 설계 용량 | `BatteryData.DesignCapacity` | mAh | ✅ 확인 |
| 성능 최대치 | `MaxCapacity` (최상위) | % | ✅ 2026-10-11: macOS 설정 → 배터리 "성능 최대치"·`system_profiler` Maximum Capacity와 같은 100. `BatteryData.FullChargeCapacity`(mAh)는 배터리 칩 추정치라 하루 사이 6,004 → 6,060처럼 오르내려 표시하지 않는다 |
| 전원 연결 | `ExternalConnected` | Bool | ✅ 확인 |
| 어댑터 정보 | `AdapterDetails` (`Watts`, `AdapterVoltage`, `Current`, `Manufacturer`, `Name`, `Description`) | W / mV / mA | ✅ 70W 어댑터인데 `Watts`=68. 프로토콜은 `Description`("pd charger") |
| 배터리 % | `CurrentCapacity` | % | ✅ 확인. raw mAh는 `BatteryData.RemainingCapacity` (Pack에는 `AppleRawCurrentCapacity`) |
| 남은 용량 | `BatteryData.RemainingCapacity` | mAh | ✅ 2026-11-22: 80%일 때 4,626~4,736 |
| 남은 시간 | `AvgTimeToFull` / `AvgTimeToEmpty` | 분 | 65535 = 계산 중/없음 처리. ⚠️ `AvgTimeToEmpty`는 분리·연결 직후 최대 약 60초 동안 이전 값이 남는다 (아래) |
| 충전 중 여부 | `IsCharging`, `ChargerData.NotChargingReason` | Bool / 비트마스크 | 한도 유지 중 `NotChargingReason`=16777216 (0이 아님) |

**실시간 와트: SMC** (2026-10-03, 읽기 전용 · 비공개 인터페이스)
배터리 드라이버 값은 1~60초마다만 바뀌고 갱신을 앞당길 방법이 없다(`pmset`, `system_profiler` 등 시험). SMC 센서는 약 1.5초마다 바뀐다.

| 의미 | SMC 키 | 형식 | 확인 |
|---|---|---|---|
| (불채택) 어댑터 입력 `PDTR` | | `flt ` | `PSTR`보다 한 칸(~1초) 앞서 갱신: 배터리 대기 중 `PSTR(t) = PDTR(t−1)`. 같은 시점에 읽으면 입력 ≠ 시스템으로 보여서, 입력은 드라이버처럼 **시스템 + 배터리**로 계산 |
| 시스템 전체 W | `PSTR` | `flt ` | 배터리 모드 ~15 (드라이버 15.7), 충전 중 ~25 |
| 배터리 전압 mV | `B0AV` | `ui16` LE | 12632 |
| 배터리 전류 mA | `B0AC` | `si16` LE | 충전 +3430, 방전 −1370 → 배터리 W = V × I (충전 중 +43 W ≈ 66.9 − 25) |
| (불채택) `PPBR` | | | 배터리에서 꺼내 쓰는 전력만 (충전 중 0.7) |

- Apple Silicon의 SMC 정수·실수는 **little-endian**. `SMCKeyData_t`는 80바이트(keyInfo 뒤 3바이트 패딩), 선택자 2, 명령 9 = keyInfo, 5 = readKey.
- 와트 3개만 SMC로 대체하고 나머지(잔량·온도·용량·포트·이유 값)는 드라이버. 연결 여부는 드라이버 `ExternalConnected`를 따른다.
- SMC 실패 시 드라이버 값으로 자동 전환. 설정 "실시간 전력"으로 끌 수 있다.
- `PSTR`은 USB 출력을 포함한다: 아이폰 8 W 충전 중 `PSTR` 22.1~22.8 W ≈ 드라이버 `SystemLoad` 23.2 W (제외라면 ~15 W). → "Mac 본체 = PSTR − USB 출력".
- **자동 교차 검증** (`SMCValidator`, 2026-10-03): SMC 키 의미는 Mac17,9에서만 검증됐으므로, 다른 Mac에서도 앱이 스스로 확인한다.
  드라이버가 새 값을 낸 지 3초 이내일 때, 그 값이 최근 30초 SMC 값의 최소~최대 범위(여유 3 W 또는 15%) 안에 있으면 일치.
  플러그 변경 후 5초 이내·감춰진 드라이버 값은 비교하지 않는다. 최근 10회 중 8회 이상 불일치면 그 Mac에서 SMC를 끄고 드라이버 값 사용(설정에서 "다시 켜기").
  순간값끼리 비교하면 안 되는 근거: 이 Mac에서 빌드 중 드라이버 입력 36.7 W vs SMC 순간값 19.1 W (`docs/m0/smc-vs-driver.log`).
- 비용: 값 읽기(`refresh`, SMC 포함)는 CPU ~0.2%. 매초 바뀌는 숫자로 메뉴 막대를 다시 그리는 비용이 더 커서(합계 ~2.1%),
  메뉴 막대는 상태·아이콘 변화나 0.5 W 이상 변화는 즉시, 그 밖의 흔들림은 5초에 한 번만 반영 → 메뉴 막대만 있을 때 CPU 0.77%.
  차트는 그릴 때만 최대 360점으로 평균 축약(저장 기록은 원본 유지).

**값 검증** (2026-10-03): 어댑터를 뽑는 순간 드라이버가 `SystemLoad` −48.6 W, `BatteryPower` +48.6 W를 내놓고 다음 갱신(~60초)까지 유지했다.
- 불가능한 값(시스템 소비 < 0, 입력 < 0, 배터리 모드인데 충전 방향)은 W를 감추고 "갱신 대기 중" 표시.
- 연결 상태가 바뀐 뒤 `UpdateTime`이 그보다 이른 값도 감춘다 (뽑을 때·꽂을 때 모두 이전 전원 값이 섞여 나옴).
- 감춘 값은 기록(차트)에 남기지 않는다. 상태(배지·선 방향)는 `ExternalConnected`로 즉시 바꾼다.

**충전 이유 값** (2026-10-03): 바이패스 상태의 아래 줄에 이유를 붙인다.
- `ChargerData.NotChargingReason` = `0x1000000` → "N% 한도에서 유지 중" (80% 한도에서 확인)
- `NotChargingReason` = `0x80` → 외부 전원 없음 (배터리 사용 중 79%에서 확인, 배터리 상태라 화면 영향 없음)
- `FullyCharged` = Yes → "완충" / 그 밖의 0이 아닌 값 → "N%에서 충전 일시 중지"
- `ChargerData.SlowChargingReason` ≠ 0 → 충전 중 아래 줄에 "· 느린 충전"
- 처음 보는 값은 잔량·전력과 함께 `~/Library/Application Support/Zappie/charge-reasons.jsonl`에 값마다 한 번만 기록(재실행해도 중복 없음, 테스트 실행 중에는 기록 안 함) → 의미를 확인하면 `ChargeReason.known`에 추가.

**음수 값**: `BatteryPower`, `InstantAmperage` 등 음수는 **UInt64 비트 패턴**으로 온다(예: 18446744073709534756 = −16,860). `NSNumber.int64Value`로 재해석한다.

**갱신 주기**: IORegistry 값은 1초마다 바뀌지 않는다. `UpdateTime` 관찰 결과 유휴 시 최대 약 60초, 부하 변화 시 1~7초 간격. 전원을 분리하면 `ExternalConnected`는 즉시 바뀌지만 전력 값은 다음 갱신까지 이전 값이 남는다. → 상태 판정은 `ExternalConnected`를 우선하고, 전력 값의 신선도는 `UpdateTime`으로 판단한다.

**USB 출력 (허브 사용)** — 2026-10-03 확인, 기록은 `docs/m0/usb-out-experiment.log`
- `PowerOutDetails`: 다른 기기에 전력을 공급 중인 포트마다 항목 하나. `PortIndex`, `Watts`(**실제 단위 mW** = `AdapterVoltage`(mV) × `Current`(mA)), `ConfiguredVoltage`, `PDPowermW`(포트 한도).
- **USB 출력은 `SystemLoad`에 포함된다.** 5.3 W 기기를 뽑자 시스템 소비 평균 약 17 W → 11 W. 따라서 "Mac 본체" = `SystemLoad` − USB 출력 합.
- 기기 분리 시 2초 안에 목록에서 사라짐 (다른 전력 값보다 빠름).
- Mac17,9는 전원 포트 컨트롤러 4개(USB-C 3 + MagSafe). 어댑터가 MagSafe면 USB-C 3개 모두 출력 가능.
- 포트 매핑 (아이폰을 옮겨 꽂아 확인, `docs/m0/port-mapping.log`): `PortIndex` 1 = 왼쪽 뒤, 2 = 왼쪽 앞, 3 = 오른쪽.
  `PortIndex − 1` = `FedDetails` 칸 번호 = USB 버스(`locationID` 최상위 바이트). `PortControllerInfo` 순서는 이와 달라 쓰지 않는다.
- `FedDetails[PortIndex−1].FedStateOfCharge` = 연결 기기 배터리 % (아이폰 84%일 때 83 — 1%p 이내). `FedVendorID` 1452 = Apple. 완충된 에어팟처럼 전력을 받지 않는 기기는 `PowerOutDetails`에 없다.
- 안드로이드 (2026-10-11, 갤럭시탭, 오른쪽 포트): PD 협상 없이 5 V 2.2 W(0.42 A)만 받고 `FedVendorID`·`FedStateOfCharge` 모두 0 → 잔량 표시 없음. USB 데이터 이름은 "SAMSUNG_Android"(제조사 SAMSUNG, idVendor 1256)로 나와 `PowerReader.displayName`이 "Samsung Android 기기"로 다듬는다. 배터리 없는 USB-C 조명도 5 V 4.0 W, 기기 정보 없음.
- 데이터 연결되는 기기는 `IOUSBHostDevice`의 `USB Product Name`(예: "iPhone")으로 이름을 붙인다.
- 새로 꽂은 포트의 출력은 길게는 약 60초 뒤에 나타난다. `PowerOutDetails`·`FedDetails`는 배터리 드라이버 갱신(`UpdateTime`) 때만 바뀌기 때문.
  `pmset -g batt/ps/rawbatt/accps`, `system_profiler SPPowerDataType`로는 갱신을 앞당길 수 없음을 확인 (수동 새로고침 버튼 불채택).
- 즉시 인식: 데이터 연결 기기는 `IOUSBHostDevice` 연결/해제 알림으로 바로 포트에 "기기 · 전력 확인 중"을 표시하고, 75초 안에 W가 오지 않으면 "충전 안 함". 배터리 드라이버 general-interest 알림으로 새 값은 폴링을 기다리지 않고 반영.
- 충전 전용 연결은 USB 기기 목록에 잡히지 않아 기기 이름은 알 수 없음. `FedDetails`(연결 기기 배터리 잔량 등)는 일부 Apple 기기만 채움.
- 색: USB 강조 코발트 `#2563C9` (배지 글자 `#93C5FD`). 연보라와는 색각 이상에서 색조가 겹치므로 **명도 차로 구분**(CVD ΔE 11.1, 일반 16.8). 배경 대비 2.5:1이라 USB 표시는 항상 글자 라벨을 동반한다. (앰버 `#CC8026`에서 변경, 2026-10-03)

**계산값**
- 배터리 순전력(대체값) = `Voltage × InstantAmperage / 1_000_000` (W). `BatteryPower` 키가 **없을 때만** 사용. (0일 때도 대체하던 초안은 부하 급증 순간 `InstantAmperage`가 −65 mA쯤 흔들려 입력 = 시스템인데도 −0.8 W "보조 방전"으로 오표시됨. 2026-10-03)
- 기타·손실 = 입력 − 시스템 − 배터리(충전 시). 음수면 0으로 클램프, 배터리 모드에선 "—". (`AdapterEfficiencyLoss`와 비교해 어느 쪽을 쓸지 M1에서 결정)
- 정격 대비 사용률 = 입력 W / `AdapterDetails.Watts`.
- 성능 최대치는 `MaxCapacity`를 그대로 쓴다. FullChargeCapacity / 설계 용량(96~97%)으로 계산하면 macOS(100%)와 달라 사용자가 헷갈린다 (2026-10-11 결정).

**`AvgTimeToEmpty`가 틀리는 두 경우** (2026-11-22 확인)
- 한도 유지 중 드리프트: 80% 한도(`NotChargingReason` = 충전 한도)에서 배터리가 −20~−40 mA(−0.3~−0.5 W)씩 조금 빠진다. 어댑터는 68 W 중 33 W만 쓰는데도 그렇다. 드라이버는 이 전류로 계산해 14,605분(243시간 25분)을 낸다.
- 분리 직후 지연: 배터리가 26.3 W를 내는데도 15,019분(250시간 19분)이 나왔다 (실제는 약 130분). 원인은 긴 평균이 아니라 **드라이버가 아직 갱신되지 않은 것**이다. 3초 간격 측정(2026-11-22): 분리 후 `ExternalConnected`는 바로 0이 되지만, 나머지 값(`AvgTimeToEmpty` 14,142, `BatteryPower` −0.23 W)은 직전 갱신 그대로 약 60초(다음 `UpdateTime`)까지 남았다. 첫 갱신에서 곧바로 147분이 나와 직접 계산한 147분과 같았다. 다시 꽂은 뒤 방전 때 값 138분이 남았던 것도 같은 이유다.
- 정상 방전에선 맞는다: `ioreg-replugged.txt` 4,698 mAh × 12.298 V ÷ 16.86 W ≈ 206분, 드라이버 225분.
- 처리: 연결 중 드리프트는 `.hold`로 보고 시간 대신 유지 이유를 보인다 (§2). 그 밖에는 `TimeToEmptyCheck`가 남은 mAh × 전압 ÷ 최근 60초 평균 방전 W로 직접 계산해, 드라이버 값이 3배 넘게 다르거나 없으면(65535) 직접 계산한 값을 보인다. 드라이버의 다음 갱신(최대 약 60초) 뒤엔 다시 드라이버 값이 나온다. 측정은 연결 상태가 바뀔 때 새로 시작하고, 아직 방전을 한 번도 재지 못했으면 "계산 중". (처음엔 "계산 중"으로만 두었다가, 실제 분리에서 직접 계산값 147분 = 드라이버 147분을 확인하고 2026-11-22 바꿈)

**충전 한도(80%)**: 공개 API로 macOS 충전 한도 설정값을 읽는 방법은 확인하지 못했다. v1에서는 표시하지 않거나 "—"로 둔다.

---

## 2. 상태 판정

```
연결 안 됨 (ExternalConnected == false)            → .battery
연결됨 && batteryW > +0.1                           → .charging
연결됨 && |batteryW| <= 0.1                         → .hold   (바이패스: 배터리 관여 없이 어댑터가 시스템에 직접 공급)
연결됨 && 충전 한도 && −1.0 < batteryW < −0.1       → .hold   (한도 유지 중 드리프트, 2026-11-22)
연결됨 && batteryW < −0.1                           → .assisted (어댑터 부족, 배터리 보조) ※시안에 없음. 배지·헤더 모두 "배터리 보조" (2026-10-03, 배지 "보조 방전"에서 변경)
```
임계값은 0.5 W로 시작했으나 0.1 W로 낮춤 (2026-10-03): 텔레메트리는 대기 시 정확히 0이고, 실제 0.3 W 보조(입력 43.8 + 배터리 0.3 = 시스템 44.1)가 "배터리 대기"로 표시됐다. 깜빡임은 2초 히스테리시스가 막는다.
- 2026-11-22: 80% 한도 유지 중에도 배터리가 −0.3~−0.5 W씩 빠져(어댑터 33/68 W) "배터리 보조"와 "남은 사용 시간 약 243시간"이 떴다. 충전 한도(`NotChargingReason` = 0x1000000)이면서 1 W 미만이면 `.hold`로 본다. 위 10월의 0.3 W도 어댑터에 여유가 있었으니 같은 드리프트였을 수 있다 (미확인).
- 단, `.battery`로 들어가고 나오는 전환(분리/연결)은 히스테리시스 없이 즉시 반영한다 (완료 기준 1초).
- 연결 상태가 바뀐 시각보다 `UpdateTime`이 오래된 스냅샷은 이전 전원의 값이므로 와트를 무시하고 `.hold`로 본다.

---

## 3. 아키텍처

```
PowerReader      IOKit 읽기 → PowerSnapshot (순수 값 타입, Sendable)
PowerMonitor     @Observable @MainActor. 1초 폴링 + 전원 이벤트 구독, 상태 판정, 히스토리 기록
PowerHistory     링 버퍼: 1시간=1초 해상도, 6시간=10초 평균, 24시간=60초 평균
HistoryStore     ~/Library/Application Support/Zappie/history.plist (바이너리 plist)
Views            MenuBarLabel / DropdownView / MainWindow(Overview, History, Adapter, Battery, Settings)
```

- 전원 연결/분리 이벤트: `IOPSNotificationCreateRunLoopSource`로 즉시 갱신 (폴링과 병행).
- 기록 저장 (2026-10-10): 1분마다, 잠자기·종료 직전에 세 범위를 통째로 저장하고 실행할 때 불러온다. 범위를 벗어난 샘플과 현재 시각보다 뒤의 샘플(시계가 뒤로 감)은 버린다. 꽉 찼을 때 245 KB, 저장 9 ms·불러오기 10 ms라 메인 스레드에서 바로 쓴다. 열려 있던 평균 구간(1분 미만)은 저장하지 않는다.
- 차트 선 끊기: 샘플 간격이 `max(30초, 해상도×5)`(1시간 30초 / 6시간 50초 / 24시간 5분)보다 길면 구간을 나눠 각각 따로 그린다(잠자기, 앱 꺼짐, 측정값 없음). 화면용 다운샘플도 구간 안에서만 평균한다.
- `PowerReader`는 딕셔너리 → 스냅샷 파싱을 별도 함수로 분리해서 **고정 딕셔너리로 단위 테스트** 가능하게.

---

## 4. 디자인 토큰

| 토큰 | 값 |
|---|---|
| 배경 | `#1E1E20` |
| 카드 | `#2A2A2D` |
| 테두리 | `#3A3A3D` |
| 본문 텍스트 | `#F5F5F7` |
| 보조 텍스트 | `#A8A8AE` |
| 어댑터/시스템 강조 (연보라) | `#967CEC` |
| 배터리 강조 (에메랄드) | `#0FAA7B` |
| 비활성 선 | `#48484A` (점선) |
| 손실 | `#8E8E93` |
| 폰트 | 시스템 폰트, 숫자는 `.monospacedDigit()` |
| 모서리 | 패널 14 / 카드 12 / 타일 8~10 |

배지: 배터리·배터리 보조 = 에메랄드 배경 16% + `#6EE7B7` 글자 / 바이패스(충전·대기 공통) = 연보라 배경 16% + `#C4B5FD` 글자.
충전 중에도 어댑터가 시스템에 직접 공급하고 남는 전력으로 배터리를 채우므로 배지는 "바이패스", 헤더로 구분: 충전 = "전원 어댑터 · 배터리 충전 중", 대기 = "전원 어댑터 · 바이패스". (2026-10-03)
(대기 상태의 배지는 "한도 유지"였으나, 한도 도달 외에도 완충·충전 일시중지 등에서 나오므로 "바이패스"로 변경. 2026-10-03)
강조 버튼 글자 `#140F2A`. 두 강조색은 어두운 카드(`#2A2A2D`) 위에서 dataviz 팔레트 검증(명도 0.48–0.67, CVD ΔE ≥ 8, 대비 ≥ 3:1)을 통과한 값이다. (2026-10-03, 파랑·주황에서 변경)
다크 모드 기준 시안. 라이트 모드는 v2.

**리퀴드 글래스 (2026-11-23, `Zappie/UI/Glass.swift`)**: 유리는 내용 위에 떠 있는 층(사이드바, 알약, 도식도 칸, 요약 막대, 드롭다운 버튼)에만 쓴다. 카드·배경에는 쓰지 않고, 유리 뒤에 색 그라데이션·빛도 깔지 않는다(사용자가 "안드로이드 그라데이션 같다"며 거절).
- 맑은 유리 `Glass.clear`. 켜진 칸만 자기 색을 18% 섞는다(`Theme.glassTint`). 시스템 칸은 색 없음.
- **켜짐 규칙** (`PowerTree.adapterTint/batteryTint/portTint`): 어댑터 = 어댑터가 공급 중, 배터리 = 충전·방전 중(대기면 끔), 포트 = 전력을 보내는 중(충전기가 꽂힌 포트는 어댑터 색). 꺼진 칸은 무색 유리 + 회색 아이콘, 내용은 어댑터·배터리 60% / 기기만 꽂힌 포트 85% / 빈 포트 55%. 이어지는 선은 회색 점선(기기가 꽂혀 있어도 전력이 안 가면 회색, `PowerTree.portLinkLit`).
- 모서리: 도식도 칸 = 기존 반경 + 6, 사이드바 24, 알약·요약 막대 = 캡슐. 알약 높이 44.
- macOS 26 미만: 같은 배치에 기존 카드색(`#2A2A2D`) + 테두리. 켜진 칸은 자기 색 12%. (macOS 14 실기 미확인, 컴파일만 확인)
- 렌더 테스트(`ImageRenderer`)는 `glassEffect`를 쓴 뷰를 통째로 빼먹어서, 렌더에서는 `solidGlass` 환경값으로 위의 대체 모습을 그린다. 실제 유리 모습은 실행 중인 앱으로만 확인할 수 있다.

---

## 5. 화면

### 5-1. 메뉴 막대 라벨 (설정에서 선택)
- 충전 중: ⚡(에메랄드) `+31.4W` — 배터리로 들어가는 전력
- 바이패스: 플러그(연보라) `12.3W` — 어댑터 입력
- 배터리: 배터리(에메랄드) `−11.8W` — 방전 전력
- 아이콘만 모드

### 5-2. 드롭다운 (폭 340, 높이 약 500)
1. 헤더: "전원" + 소스 문구(예: "전원 어댑터 · 충전 중") / 상태 배지 + 배터리 % (22pt)
2. 전력 흐름: 카드 없이 도식도 칸이 떠 있는 유리(§4 켜짐 규칙)
   - 충전: 모든 선 실선, 세로 화살표 ↓ 에메랄드
   - 바이패스: 배터리 칸 무색, 배터리 선 점선 회색, 라벨 "0.0 W"
   - 배터리: 어댑터 칸 무색, 어댑터 선 점선, 분기점·시스템 선 에메랄드, 세로 화살표 ↑
3. 한 줄: 남은 시간 라벨 + 값
4. 하단: "앱에서 자세히 보기"(macOS 26+ 연보라 유리 버튼, 메인 창 열기) + 설정 아이콘 유리 버튼(44×44)

### 5-3. 메인 창 (1200×960 기준, 최소 960×760, 리퀴드 글래스 2026-11-23)
- 창 제목 막대 숨김(`.hiddenTitleBar`), 신호등은 창 모서리에 그대로(유리 밖).
- 떠 있는 유리 사이드바(폭 206, 창 가장자리에서 10, 신호등 아래 44부터): 아이콘 + 개요 / 기록 / 어댑터 / 배터리 / 설정.
- 각 탭 위에 떠 있는 제목 알약: 탭 이름 (+ 개요는 상태 배지·"방금 갱신"). 내용은 그 밑으로 스크롤된다.
- 개요:
  - 오른쪽 위 유리 알약: 1시간 / 6시간 / 24시간 (전력 기록 기간)
  - 전력 흐름: 카드 없이 도식도 칸이 떠 있는 유리(최대 폭 760, 가운데)
  - 전력 기록: 카드 없이 내용 폭 전체, Swift Charts 라인(어댑터 입력 연보라, 시스템 흰회색, USB 코발트)
  - USB 기기 출력 · 어댑터 · 배터리 카드: 기존과 같음(유리 아님)
  - 아래 가운데 떠 있는 요약 막대(최대 780×90, 사이드바 오른쪽 영역에서 가운데): 입력 · 시스템 · 배터리 · USB 기기 · 상태 항목(충전 "완료까지" / 배터리·보조 "남은 시간" / 대기 "충전 한도"·"상태"). 점은 켜진 것만 색, 값은 흰색. "입력 전력 구성" 카드는 이것으로 대체해 없앴다.
- 기록/어댑터/배터리/설정 탭은 틀(사이드바·제목 알약)만 바뀌고 내용은 그대로(설정: 갱신 주기, 메뉴 막대 라벨 형식, 로그인 시 실행)

---

## 6. 작업 순서

- **M0 검증**: `ioreg -rn AppleSmartBattery` 출력 저장 → 위 표의 키·단위 확인 → 이 문서 수정
- **M1** `PowerReader` + 파싱 단위 테스트 (M0 출력으로 fixture 작성)
- **M2** `PowerMonitor` 상태 판정 + 히스테리시스 + 이벤트 구독
- **M3** 메뉴 막대 라벨 + 드롭다운
- **M4** 메인 창 개요
- **M5** 히스토리 + 차트
- **M6** 설정, 로그인 시 실행(`SMAppService.mainApp`)

## 7. 완료 기준

- 전원 분리/연결 시 1초 이내에 드롭다운 아이콘·선 방향이 바뀐다
- 충전 중일 때 입력 ≈ 시스템 + 배터리 + 손실(±1 W)  ✅ 2026-10-03 확인: 입력 17.103 W = 시스템 16.895 W + 배터리 0.208 W (mW 단위 일치)
- 앱 자체 CPU 사용률이 평상시 1% 미만 (활성 상태 보기로 확인)  ✅ 2026-10-03: SMC 실시간 적용 후 메뉴 막대만 0.77% (60초 측정)
- 키가 없는 기기(데스크톱 Mac 등)에서 크래시 없이 "지원하지 않는 기기" 표시

---

## 8. 백로그 (미뤄 둔 작업)

### 8-1. USB-C 포트로 충전할 때 ✅ 구현 (2026-10-03)

**검증** (`docs/m0/usb-c-charging.log`, 70 W 어댑터 + 썬더볼트 5 케이블):
| 꽂은 곳 | 전원 노드 (`IOPortFeaturePowerSource`, 이름에 `[*]`) | 포트 번호 |
|---|---|---|
| MagSafe | `Port-MagSafe 3@1/Power In/USB-PD` 67.8 W | — |
| 오른쪽 | `Port-USB-C@3/Power In/USB-PD` 68 W | 3 ✅ |
| 왼쪽 앞 | `Port-USB-C@2/...` — 처음 2초는 `TypeC [*]` 15 W, 이후 `USB-PD [*]` 68 W | 2 ✅ |
| 왼쪽 뒤 | `Port-USB-C@1/...` 68 W | 1 ✅ |
- `Port-USB-C@N`의 N = `PowerOutDetails.PortIndex`. 입력 포트는 `PowerOutDetails`에 나오지 않는다. 꽂은 뒤 2~17초 안에 노드가 생긴다.
- `IOPortFeaturePowerIn.Active`, `FedDetails.FedExternalConnected`는 연결과 무관하게 남아 있어 쓰지 않는다.

**표시**: 어댑터 노드 "어댑터 · MagSafe / 왼쪽 뒤 …", 입력 포트는 🔌 "전원 입력 · 최대 68 W"(연보라, 출력선 없음), 어댑터 카드 부제목에 포트 이름.

**미검증**: 충전기 두 개 동시 연결 (어댑터가 하나뿐). 지금은 `[*]` 공급원 하나만 따르므로 값은 틀리지 않지만, 쓰이지 않는 쪽 충전기의 포트는 "출력 없음"으로 보일 수 있다.

### 8-2. 그 밖의 후보
- ✅ 포트 구성 자동 파악 (2026-10-03): 장치 트리의 `port-usb-c-N`·`port-magsafe…` 노드로 포트 개수를 정하고, 직접 검증한 모델(`PortLayout.verifiedNames`, 현재 Mac17,9)만 위치 이름("왼쪽 뒤")을 쓴다. 그 밖의 모델은 "USB-C N". 검증한 모델이라도 장치 트리 포트가 표와 다르면 표를 쓰지 않는다.
- 다른 MacBook 검증: 위치 이름 추가(기기를 포트마다 옮겨 꽂아 확인). SMC 키(`PSTR`, `B0AV`, `B0AC`)는 앱이 드라이버 값과 자동 교차 검증하므로 직접 검증은 선택 사항
- 실제 macOS 14에서 실행 확인 (컴파일은 통과. SF Symbols 이름은 컴파일러가 검사하지 않음 — 특히 `apple.logo`, `cable.connector`, `powerplug`)
- 정식 서명 빌드를 /Applications에 설치하고 "로그인 시 실행" 확인 (Xcode에서 팀 선택 필요)
- README에 스크린샷·기능 설명
- ✅ 기록을 디스크에 저장, 잠자기 구간에서 차트 선 끊기 (2026-10-10, §3)
- ✅ 메인 창을 연 상태의 CPU (2026-10-10, 개요 탭, 60초): 3.93% → 2.56%. 기록 차트(점 최대 360개 × 선 3개)를 매초 다시 만들던 것이 가장 컸다. 이제 차트는 새 점이 생길 때만(`HistoryRange.chartTick`: 1시간 10초 / 6시간 60초 / 24시간 240초) 다시 그린다. 남은 비용은 흐름도·숫자의 매초 갱신(SwiftUI 갱신 + Core Animation 반영). 같은 날 Release 빌드에 테스트 커버리지 계측이 들어가던 것도 고쳤다(`project.yml` 스킴).
- ✅ 배터리 보조 알림 (2026-11-22, `AssistWatch`): `.assisted`이면서 배터리가 1 W 이상 보태는 상태가 10초 넘게 이어지면 알린다. 보조 구간마다 한 번, 30분 안에는 다시 보내지 않는다(그 구간은 넘긴 것으로 친다). 설정 "배터리 보조 알림"(기본 켜짐). 80% 한도 드리프트(−0.3 W)는 `.hold`이고 1 W 미만이라 울리지 않는다. 1 W 기준은 아직 보지 못한 100% 완충 상태의 드리프트까지 막으려는 것. ⚠️ 이 Mac(70 W 어댑터)에서는 실제 보조를 아직 본 적이 없어, 실제 알림이 뜨는지는 미확인 — 출력이 약한 충전기(예: 20 W)로 확인할 것.
- 알림 (충전 완료), 데스크톱 위젯
- 실시간 와트 (SMC 직접 읽기, 비공개 API — v2)
