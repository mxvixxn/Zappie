import Foundation
import UserNotifications

/// A macOS notification's text.
struct AlertMessage: Equatable, Sendable {
    var title: String
    var body: String
}

/// "배터리 보조" alert: plugged in, but the adapter falls short and the battery helps.
/// Notifies once per assist spell of 10 s or more at 1 W or more, at most every 30 minutes.
struct AssistWatch {
    static let minimumDuration: TimeInterval = 10
    /// Smaller assists don't matter, and may be drift like the charge-limit one (`PowerState`).
    static let minimumW = 1.0
    static let renotifyAfter: TimeInterval = 30 * 60

    private var spellStart: Date?
    private var spellHandled = false
    private var lastNotified: Date?

    /// Returns true when an alert should go out now.
    mutating func update(_ state: PowerState?, _ s: PowerSnapshot, at now: Date) -> Bool {
        guard state == .assisted, let w = s.batteryW, w <= -Self.minimumW else {
            spellStart = nil
            spellHandled = false
            return false
        }
        let start = spellStart.map { min($0, now) } ?? now
        spellStart = start
        guard !spellHandled, now.timeIntervalSince(start) >= Self.minimumDuration else { return false }
        spellHandled = true
        if let last = lastNotified, now >= last, now.timeIntervalSince(last) < Self.renotifyAfter {
            return false
        }
        lastNotified = now
        return true
    }

    static func message(for s: PowerSnapshot) -> AlertMessage {
        let shortfall = if let system = s.systemLoadW, let input = s.adapterInW, let battery = s.batteryW {
            "Mac이 \(Format.watts(system))를 쓰는데 어댑터는 \(Format.watts(input))만 공급해 "
                + "배터리가 \(Format.watts(-battery))를 보태고 있습니다."
        } else {
            "어댑터 전력이 모자라 배터리가 보태고 있습니다."
        }
        return AlertMessage(title: "배터리가 전력을 보태고 있습니다",
                            body: shortfall + " 전원이 연결돼 있어도 배터리 잔량이 줄어듭니다.")
    }
}

/// Battery heat warning. Zappie only warns; it never stops charging (it stays read-only).
/// Warn at 40 °C, high at 45 °C; clear below 38 °C (high drops to warm below 43 °C).
/// Notify when the level rises, at most once per 30 minutes unless it rises further.
struct TemperatureWatch: Sendable {
    enum Level: Int, Comparable, Sendable {
        case normal, warm, hot
        static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }

    typealias Message = AlertMessage

    static let warmC = 40.0
    static let hotC = 45.0
    static let hotClearC = 43.0
    static let clearC = 38.0
    static let renotifyAfter: TimeInterval = 30 * 60

    private(set) var level: Level = .normal
    private var lastNotified: (date: Date, level: Level)?

    /// Returns the level to notify about, or nil.
    mutating func update(_ temperatureC: Double?, at now: Date) -> Level? {
        guard let t = temperatureC else { return nil }
        let next: Level
        if t >= Self.hotC {
            next = .hot
        } else if t >= Self.warmC {
            next = level == .hot && t >= Self.hotClearC ? .hot : .warm
        } else if t >= Self.clearC {
            next = level == .normal ? .normal : .warm
        } else {
            next = .normal
        }
        defer { level = next }
        guard next > level, next != .normal else { return nil }
        if let last = lastNotified, now.timeIntervalSince(last.date) < Self.renotifyAfter, next <= last.level {
            return nil
        }
        lastNotified = (now, next)
        return next
    }

    /// Zappie never stops charging itself; macOS does slow or pause it when the battery is too hot.
    private static let macOSNote = " 온도가 너무 높으면 macOS가 충전을 늦추거나 잠시 멈출 수 있습니다."

    static func message(for level: Level, temperatureC: Double, charging: Bool) -> Message {
        let t = String(format: "%.1f °C", temperatureC)
        switch level {
        case .hot:
            return Message(
                title: "배터리 온도가 매우 높습니다 (\(t))",
                body: charging
                    ? "충전 중 배터리가 매우 뜨겁습니다. 충전기를 잠시 분리하거나 Mac을 서늘한 곳으로 옮겨 주세요."
                        + macOSNote
                    : "배터리가 매우 뜨겁습니다. Mac을 서늘한 곳으로 옮기고 무거운 작업을 멈춰 주세요."
            )
        case .warm, .normal:
            return Message(
                title: "배터리 온도가 높습니다 (\(t))",
                body: (charging ? "충전 중 배터리가 뜨거워졌습니다." : "배터리가 뜨거워졌습니다.")
                    + " 통풍이 잘되는 곳에 두거나 무거운 작업을 잠시 줄여 주세요."
                    + (charging ? macOSNote : "")
            )
        }
    }
}

/// Detects macOS limiting charging for heat from `TimeChargingThermallyLimited`. Its exact meaning
/// (live flag or running total) is unverified, so growth within the last 3 minutes counts.
struct ThermalLimitTracker: Sendable {
    static let quietAfter: TimeInterval = 180

    private(set) var isLimiting = false
    private var last: Int?
    private var lastGrowth: Date?

    /// Returns true when limiting starts.
    mutating func update(_ value: Int?, at now: Date) -> Bool {
        guard let value else { return false }
        defer { last = value }
        if let last, value > last {
            lastGrowth = now
            if !isLimiting {
                isLimiting = true
                return true
            }
            return false
        }
        if let growth = lastGrowth, now.timeIntervalSince(growth) > Self.quietAfter {
            isLimiting = false
        }
        return false
    }
}

/// Posts heat warnings as macOS notifications, if the user keeps them on in settings.
enum HeatNotifier {
    static func send(_ message: TemperatureWatch.Message) {
        Notifier.send(message, id: "zappie.heat", enabledKey: AppSettings.heatAlertsKey)
    }
}

/// Posts the battery assist alert, if the user keeps it on in settings.
enum AssistNotifier {
    static func send(_ message: AlertMessage) {
        Notifier.send(message, id: "zappie.assist", enabledKey: AppSettings.assistAlertsKey)
    }
}

enum Notifier {
    /// - Parameter enabledKey: Settings switch for this alert; on unless turned off.
    static func send(_ message: AlertMessage, id: String, enabledKey: String) {
        guard UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = message.title
            content.body = message.body
            content.sound = .default
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }
}
