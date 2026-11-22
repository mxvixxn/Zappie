import Foundation
import IOKit
import IOKit.ps
import Observation

/// Polls `PowerReader` and also refreshes immediately when IOKit reports a change: power source
/// switches, USB devices attaching or detaching, and the battery driver publishing new values.
@Observable
@MainActor
final class PowerMonitor {
    private(set) var snapshot: PowerSnapshot?
    private(set) var state: PowerState?
    private(set) var isSupported = true
    private(set) var history: PowerHistory
    /// Writes the history to disk (`HistoryStore`); about 9 ms when full, so it runs inline.
    private let saveHistory: (HistoryArchive) -> Void
    @ObservationIgnored private var historySavedAt: Date?
    static let historySaveInterval: TimeInterval = 60
    /// What the menu bar shows. Small wobbles are held back (see `updateMenuBar`) because every
    /// menu bar redraw costs CPU, and live SMC watts change every second.
    private(set) var menuBarItem: PowerPresentation.MenuBar?
    @ObservationIgnored private var menuBarWatts: Double?
    @ObservationIgnored private var menuBarShownAt: Date?
    static let menuBarMinChangeW = 0.5
    static let menuBarMaxAge: TimeInterval = 5

    /// When each port's data-connected USB device first appeared.
    private(set) var usbConnectedSince: [Int: Date] = [:]

    var pollInterval: Duration = .seconds(1)

    private let read: () -> PowerSnapshot?
    private let now: () -> Date
    private let logReason: (ChargeReasonSighting) -> Void
    private var reasonTracker: ChargeReasonTracker

    struct LiveWattsCheck: Equatable {
        var matches: Int
        var disabled: Bool
    }

    /// How SMC watts compare with the battery driver on this Mac (see `SMCValidator`).
    private(set) var liveWattsCheck: LiveWattsCheck
    @ObservationIgnored private var validator = SMCValidator()
    private let disableLiveWatts: () -> Void

    /// Battery heat level (see `TemperatureWatch`).
    private(set) var heat: TemperatureWatch.Level = .normal
    @ObservationIgnored private var temperatureWatch = TemperatureWatch()
    /// macOS is limiting charging because of heat (see `ThermalLimitTracker`).
    private(set) var thermalLimited = false
    @ObservationIgnored private var thermalTracker = ThermalLimitTracker()
    private let notify: (TemperatureWatch.Message) -> Void
    /// "배터리 보조" alert (see `AssistWatch`).
    @ObservationIgnored private var assistWatch = AssistWatch()
    private let notifyAssist: (AlertMessage) -> Void
    private var debouncer = StateDebouncer(delay: 2)
    @ObservationIgnored private var timeToEmptyCheck = TimeToEmptyCheck()
    private var connectionChangedAt: Date?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var runLoopSource: CFRunLoopSource?
    @ObservationIgnored private var notifyPort: IONotificationPortRef?
    @ObservationIgnored private var notifications: [io_object_t] = []

    init(read: @escaping () -> PowerSnapshot? = PowerReader.read, now: @escaping () -> Date = Date.init,
         logReason: @escaping (ChargeReasonSighting) -> Void = ChargeReasonLog.append,
         alreadyLogged: Set<String> = [],
         disableLiveWatts: @escaping () -> Void = LiveWattsGuard.disable,
         liveWattsDisabled: Bool = false,
         notify: @escaping (TemperatureWatch.Message) -> Void = HeatNotifier.send,
         notifyAssist: @escaping (AlertMessage) -> Void = AssistNotifier.send,
         history: PowerHistory = PowerHistory(),
         saveHistory: @escaping (HistoryArchive) -> Void = { _ in }) {
        self.read = read
        self.now = now
        self.logReason = logReason
        reasonTracker = ChargeReasonTracker(alreadyLogged: alreadyLogged)
        self.disableLiveWatts = disableLiveWatts
        self.notify = notify
        self.notifyAssist = notifyAssist
        self.history = history
        self.saveHistory = saveHistory
        liveWattsCheck = LiveWattsCheck(matches: 0, disabled: liveWattsDisabled)
    }

    /// Settings "다시 켜기": forget the verdict and start checking again.
    func resetLiveWattsCheck() {
        LiveWattsGuard.reset()
        validator = SMCValidator()
        liveWattsCheck = LiveWattsCheck(matches: 0, disabled: false)
    }

    func refresh() {
        guard var reading = read() else {
            isSupported = false
            snapshot = nil
            state = nil
            menuBarItem = nil
            return
        }
        isSupported = true

        let time = now()
        if let previous = snapshot, previous.isExternalConnected != reading.isExternalConnected {
            connectionChangedAt = time
        }
        if let live = reading.liveSample {
            validator.record(live, at: time)
        }
        if !liveWattsCheck.disabled, let driver = reading.driverWatts {
            switch validator.check(driver: driver, now: time, connectionChangedAt: connectionChangedAt) {
            case .match:
                liveWattsCheck.matches = validator.matches
            case .disable:
                liveWattsCheck.disabled = true
                disableLiveWatts()
            case .mismatch, .skipped:
                break
            }
        }

        // The driver's first publication after a plug change mixes in the old power source.
        if let changed = connectionChangedAt, let updated = reading.updateTime, updated < changed {
            reading = reading.withHiddenWatts()
        }
        timeToEmptyCheck.record(reading, at: time)
        reading.timeToEmptyMin = timeToEmptyCheck.checked(reading)
        snapshot = reading
        state = debouncer.update(PowerState.classify(reading, connectionChangedAt: connectionChangedAt), at: time)
        history.record(reading, at: time)
        if let saved = historySavedAt {
            if time.timeIntervalSince(saved) >= Self.historySaveInterval || time < saved {
                saveHistoryNow()
            }
        } else {
            historySavedAt = time
        }
        if let state {
            updateMenuBar(PowerPresentation(snapshot: reading, state: state).menuBar, reading, at: time)
        }
        reasonTracker.newSightings(in: reading, at: time).forEach(logReason)
        if let level = temperatureWatch.update(reading.temperatureC, at: time), let t = reading.temperatureC {
            notify(TemperatureWatch.message(for: level, temperatureC: t, charging: state == .charging))
        }
        if assistWatch.update(state, reading, at: time) {
            notifyAssist(AssistWatch.message(for: reading))
        }
        if temperatureWatch.level != heat {
            heat = temperatureWatch.level
        }
        if thermalTracker.update(reading.thermallyLimitedTime, at: time), let value = reading.thermallyLimitedTime {
            logReason(ChargeReasonSighting(key: "TimeChargingThermallyLimited", value: value, date: time,
                                           percent: reading.percent, batteryW: reading.batteryW,
                                           adapterInW: reading.adapterInW, connected: reading.isExternalConnected))
        }
        if thermalTracker.isLimiting != thermalLimited {
            thermalLimited = thermalTracker.isLimiting
        }

        var since = usbConnectedSince.filter { reading.usbDevices[$0.key] != nil }
        for port in reading.usbDevices.keys where since[port] == nil {
            since[port] = time
        }
        if since != usbConnectedSince {
            usbConnectedSince = since
        }
    }

    /// Also called before sleep and quit.
    func saveHistoryNow() {
        saveHistory(history.archive)
        historySavedAt = now()
    }

    private func updateMenuBar(_ item: PowerPresentation.MenuBar, _ s: PowerSnapshot, at time: Date) {
        let watts = item.icon == .plug ? s.adapterInW : s.batteryW
        guard item != menuBarItem else { return }
        if let shown = menuBarItem, shown.icon == item.icon, shown.tint == item.tint,
           let old = menuBarWatts, let new = watts, abs(new - old) < Self.menuBarMinChangeW,
           let at = menuBarShownAt, time.timeIntervalSince(at) < Self.menuBarMaxAge {
            return
        }
        menuBarItem = item
        menuBarWatts = watts
        menuBarShownAt = time
    }

    func start() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled, let self {
                refresh()
                try? await Task.sleep(for: pollInterval)
            }
        }
        subscribeToPowerSourceChanges()
        subscribeToIOKitChanges()
    }

    func stop() {
        pollTask?.cancel()
        pollTask = nil
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .defaultMode)
        }
        runLoopSource = nil
        notifications.forEach { IOObjectRelease($0) }
        notifications = []
        if let notifyPort {
            IONotificationPortDestroy(notifyPort)
        }
        notifyPort = nil
    }

    private func subscribeToPowerSourceChanges() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOPowerSourceCallbackType = { context in
            guard let context else { return }
            let monitor = Unmanaged<PowerMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.refresh() }
        }
        guard let source = IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        runLoopSource = source
    }

    /// USB attach/detach shows data devices (iPhone, iPad, Macs) on their port at once;
    /// battery-driver interest messages pick up new `PowerOutDetails` without waiting for the poll.
    private func subscribeToIOKitChanges() {
        guard notifyPort == nil, let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        IONotificationPortSetDispatchQueue(port, .main)
        notifyPort = port
        let context = Unmanaged.passUnretained(self).toOpaque()

        let usbChanged: IOServiceMatchingCallback = { context, iterator in
            PowerMonitor.drain(iterator)
            guard let context else { return }
            let monitor = Unmanaged<PowerMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.refresh() }
        }
        for type in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            if IOServiceAddMatchingNotification(port, type, IOServiceMatching("IOUSBHostDevice"), usbChanged,
                                                context, &iterator) == KERN_SUCCESS {
                Self.drain(iterator) // arms the notification
                notifications.append(iterator)
            }
        }

        let battery = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard battery != IO_OBJECT_NULL else { return }
        defer { IOObjectRelease(battery) }
        let batteryChanged: IOServiceInterestCallback = { context, _, _, _ in
            guard let context else { return }
            let monitor = Unmanaged<PowerMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { monitor.refresh() }
        }
        var interest: io_object_t = 0
        if IOServiceAddInterestNotification(port, battery, kIOGeneralInterest, batteryChanged, context,
                                            &interest) == KERN_SUCCESS {
            notifications.append(interest)
        }
    }

    private nonisolated static func drain(_ iterator: io_iterator_t) {
        while case let object = IOIteratorNext(iterator), object != IO_OBJECT_NULL {
            IOObjectRelease(object)
        }
    }
}

/// Cross-checks the driver's `AvgTimeToEmpty` against the battery drain measured live.
///
/// After an unplug the driver keeps publishing its pre-unplug values until its next refresh
/// (up to ~60 s): it read 15,019 min (250 h), computed from the charge-limit drift, while the
/// battery delivered 26.3 W (2026-11-22). Until the driver catches up, the estimate measured
/// here is shown instead; the first refresh after that unplug matched it exactly (147 min).
struct TimeToEmptyCheck {
    /// Drain is averaged over this long to smooth out load spikes.
    static let window: TimeInterval = 60
    /// How many times apart the driver and measured estimates may be before the measured one is
    /// shown. Steady use agrees within 10% (`ioreg-replugged.txt`); the lag is ~100×.
    static let tolerance = 3.0

    private var drainW: [(date: Date, watts: Double)] = []
    private var connected: Bool?

    mutating func record(_ s: PowerSnapshot, at date: Date) {
        if s.isExternalConnected != connected {
            drainW.removeAll()
            connected = s.isExternalConnected
        }
        drainW.removeAll { date.timeIntervalSince($0.date) > Self.window || $0.date > date }
        guard s.telemetryValid, let w = s.batteryW, w < -PowerState.idleThresholdW else { return }
        drainW.append((date, -w))
    }

    /// The driver's minutes while they agree with the measured drain; otherwise (stale or
    /// missing) the measured estimate. Nil until a drain is measured. The driver's as is when the
    /// remaining charge or voltage is unknown, since there is nothing to measure with.
    func checked(_ s: PowerSnapshot) -> Int? {
        guard let mAh = s.remainingCapacitymAh, let volts = s.batteryVoltageV else { return s.timeToEmptyMin }
        guard !drainW.isEmpty else { return nil }
        let watts = drainW.reduce(0) { $0 + $1.watts } / Double(drainW.count)
        let measured = Double(mAh) * volts * 0.06 / watts  // mAh × V = mWh; ÷ 1000 → Wh; × 60 → min
        if let driver = s.timeToEmptyMin, (1 / Self.tolerance...Self.tolerance).contains(Double(driver) / measured) {
            return driver
        }
        return Int(measured.rounded())
    }
}
