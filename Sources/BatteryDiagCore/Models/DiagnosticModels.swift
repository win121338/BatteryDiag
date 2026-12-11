import Foundation

// MARK: - Power Source & Battery Hardware

public enum PowerSource: String, Codable, Sendable, Equatable {
    case battery = "Battery"
    case ac = "AC"
    case unknown = "Unknown"

    public var displayName: String {
        switch self {
        case .battery: return "电池供电"
        case .ac: return "电源适配器"
        case .unknown: return "未知电源"
        }
    }
}

public enum ChargingState: String, Codable, Sendable, Equatable {
    case charging
    case discharging
    case charged
    case acNotCharging
    case unknown

    public var displayName: String {
        switch self {
        case .charging: return "充电中"
        case .discharging: return "放电中"
        case .charged: return "已充满"
        case .acNotCharging: return "已插电（未充电）"
        case .unknown: return "未知"
        }
    }
}

public enum BatteryHealthStatus: String, Codable, Sendable, Equatable {
    case healthy
    case aging
    case serviceRecommended
    case unknown

    public var displayName: String {
        switch self {
        case .healthy: return "健康"
        case .aging: return "轻度老化"
        case .serviceRecommended: return "建议检修"
        case .unknown: return "未知"
        }
    }
}

public struct BatteryHardwareInfo: Codable, Sendable, Equatable {
    public var currentPercent: Int?
    public var cycleCount: Int?
    public var designCycleLimit: Int
    public var designCapacityMAh: Int?
    public var maxCapacityMAh: Int?
    public var nominalCapacityMAh: Int?
    public var currentCapacityMAh: Int?
    /// Official macOS "Maximum Capacity" from System Report (`system_profiler SPPowerDataType`), matching System Settings.
    public var systemHealthPercent: Double?
    /// Raw cell capacity ratio (`AppleRawMaxCapacity / DesignCapacity`) from IORegistry.
    public var rawCapacityHealthPercent: Double?
    /// Primary displayed health percent: prefers official macOS System Report value to avoid confusion, falls back to raw ratio.
    public var healthPercent: Double?
    public var healthStatus: BatteryHealthStatus
    public var conditionText: String?
    public var deviceName: String?
    public var isClamshellClosedNow: Bool?
    public var powerSource: PowerSource
    public var chargingState: ChargingState
    public var isExternalConnected: Bool?
    public var voltageMV: Int?
    public var amperageMA: Int?
    public var powerWatts: Double?
    public var temperatureCelsius: Double?
    public var adapterWatts: Int?
    public var timeRemainingMinutes: Int?

    public init(
        currentPercent: Int? = nil,
        cycleCount: Int? = nil,
        designCycleLimit: Int = 1000,
        designCapacityMAh: Int? = nil,
        maxCapacityMAh: Int? = nil,
        nominalCapacityMAh: Int? = nil,
        currentCapacityMAh: Int? = nil,
        systemHealthPercent: Double? = nil,
        rawCapacityHealthPercent: Double? = nil,
        healthPercent: Double? = nil,
        healthStatus: BatteryHealthStatus = .unknown,
        conditionText: String? = nil,
        deviceName: String? = nil,
        isClamshellClosedNow: Bool? = nil,
        powerSource: PowerSource = .unknown,
        chargingState: ChargingState = .unknown,
        isExternalConnected: Bool? = nil,
        voltageMV: Int? = nil,
        amperageMA: Int? = nil,
        powerWatts: Double? = nil,
        temperatureCelsius: Double? = nil,
        adapterWatts: Int? = nil,
        timeRemainingMinutes: Int? = nil
    ) {
        self.currentPercent = currentPercent
        self.cycleCount = cycleCount
        self.designCycleLimit = designCycleLimit
        self.designCapacityMAh = designCapacityMAh
        self.maxCapacityMAh = maxCapacityMAh
        self.nominalCapacityMAh = nominalCapacityMAh
        self.currentCapacityMAh = currentCapacityMAh
        self.systemHealthPercent = systemHealthPercent
        self.rawCapacityHealthPercent = rawCapacityHealthPercent
        self.healthPercent = healthPercent
        self.healthStatus = healthStatus
        self.conditionText = conditionText
        self.deviceName = deviceName
        self.isClamshellClosedNow = isClamshellClosedNow
        self.powerSource = powerSource
        self.chargingState = chargingState
        self.isExternalConnected = isExternalConnected
        self.voltageMV = voltageMV
        self.amperageMA = amperageMA
        self.powerWatts = powerWatts
        self.temperatureCelsius = temperatureCelsius
        self.adapterWatts = adapterWatts
        self.timeRemainingMinutes = timeRemainingMinutes
    }
}

// MARK: - Power Assertions

public struct ActiveAssertion: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(pid)-\(assertionType)-\(reason)" }
    public var pid: Int
    public var processName: String
    public var assertionType: String
    public var reason: String
    public var durationSeconds: TimeInterval
    public var details: String?

    public init(
        pid: Int,
        processName: String,
        assertionType: String,
        reason: String,
        durationSeconds: TimeInterval,
        details: String? = nil
    ) {
        self.pid = pid
        self.processName = processName
        self.assertionType = assertionType
        self.reason = reason
        self.durationSeconds = durationSeconds
        self.details = details
    }

    public var blocksSystemSleep: Bool {
        let blockingTypes: Set<String> = [
            "PreventUserIdleSystemSleep",
            "PreventSystemSleep",
            "NoIdleSleepAssertion",
            "PreventUserIdleDisplaySleep",
            "NoDisplaySleepAssertion"
        ]
        return blockingTypes.contains(assertionType)
    }

    public var blocksSystemIdleSleepSpecifically: Bool {
        let types: Set<String> = [
            "PreventUserIdleSystemSleep",
            "PreventSystemSleep",
            "NoIdleSleepAssertion"
        ]
        return types.contains(assertionType)
    }
}

public struct KernelAssertion: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(assertionId)-\(owner)-\(description)" }
    public var assertionId: String
    public var type: String
    public var owner: String
    public var description: String

    public init(assertionId: String, type: String, owner: String, description: String) {
        self.assertionId = assertionId
        self.type = type
        self.owner = owner
        self.description = description
    }
}

public struct AssertionsSnapshot: Codable, Sendable, Equatable {
    public var timestamp: Date?
    public var systemWideFlags: [String: Int]
    public var processAssertions: [ActiveAssertion]
    public var kernelAssertions: [KernelAssertion]

    public init(
        timestamp: Date? = nil,
        systemWideFlags: [String: Int] = [:],
        processAssertions: [ActiveAssertion] = [],
        kernelAssertions: [KernelAssertion] = []
    ) {
        self.timestamp = timestamp
        self.systemWideFlags = systemWideFlags
        self.processAssertions = processAssertions
        self.kernelAssertions = kernelAssertions
    }
}

// MARK: - Power Log Events

public enum PowerEventKind: String, Codable, Sendable, Equatable {
    case sleep
    case wake
    case darkWake
    case assertionCreated
    case assertionReleased
    case assertionTimedOut
    case assertionClientDied
    case summary
    case systemStart
    case shutdown
}

public struct PowerLogEvent: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var timestamp: Date
    public var kind: PowerEventKind
    public var powerSource: PowerSource
    public var chargePercent: Int?
    public var durationSeconds: TimeInterval?
    public var reason: String?
    public var pid: Int?
    public var processName: String?
    public var assertionType: String?
    public var assertionId: String?
    public var systemFlags: [String]
    public var rawLine: String

    public init(
        id: String = UUID().uuidString,
        timestamp: Date,
        kind: PowerEventKind,
        powerSource: PowerSource = .unknown,
        chargePercent: Int? = nil,
        durationSeconds: TimeInterval? = nil,
        reason: String? = nil,
        pid: Int? = nil,
        processName: String? = nil,
        assertionType: String? = nil,
        assertionId: String? = nil,
        systemFlags: [String] = [],
        rawLine: String = ""
    ) {
        self.id = id
        self.timestamp = timestamp
        self.kind = kind
        self.powerSource = powerSource
        self.chargePercent = chargePercent
        self.durationSeconds = durationSeconds
        self.reason = reason
        self.pid = pid
        self.processName = processName
        self.assertionType = assertionType
        self.assertionId = assertionId
        self.systemFlags = systemFlags
        self.rawLine = rawLine
    }
}

// MARK: - Timeline Sessions & Battery Points

public enum TimelineSessionKind: String, Codable, Sendable, Equatable {
    case charging
    case activeOnBattery
    case sleep
    case darkWake
    case sleepPrevented

    public var displayName: String {
        switch self {
        case .charging: return "充电 / 插电"
        case .activeOnBattery: return "电池使用中"
        case .sleep: return "休眠"
        case .darkWake: return "暗唤醒"
        case .sleepPrevented: return "疑似阻止休眠"
        }
    }
}

public struct TimelineSession: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var kind: TimelineSessionKind
    public var start: Date
    public var end: Date
    public var powerSource: PowerSource
    public var startCharge: Int?
    public var endCharge: Int?
    public var darkWakeCount: Int
    public var wakeReasons: [String]
    public var sleepBlockers: [String]
    public var isAnomalous: Bool
    public var anomalySummary: String?
    public var isClamshell: Bool
    public var startTrigger: String?
    public var endTrigger: String?

    public init(
        id: String = UUID().uuidString,
        kind: TimelineSessionKind,
        start: Date,
        end: Date,
        powerSource: PowerSource,
        startCharge: Int? = nil,
        endCharge: Int? = nil,
        darkWakeCount: Int = 0,
        wakeReasons: [String] = [],
        sleepBlockers: [String] = [],
        isAnomalous: Bool = false,
        anomalySummary: String? = nil,
        isClamshell: Bool = false,
        startTrigger: String? = nil,
        endTrigger: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.start = start
        self.end = end
        self.powerSource = powerSource
        self.startCharge = startCharge
        self.endCharge = endCharge
        self.darkWakeCount = darkWakeCount
        self.wakeReasons = wakeReasons
        self.sleepBlockers = sleepBlockers
        self.isAnomalous = isAnomalous
        self.anomalySummary = anomalySummary
        self.isClamshell = isClamshell
        self.startTrigger = startTrigger
        self.endTrigger = endTrigger
    }

    public var displayTitle: String {
        if kind == .sleep && isClamshell {
            return "合盖休眠"
        }
        return kind.displayName
    }

    public var durationSeconds: TimeInterval {
        max(0, end.timeIntervalSince(start))
    }

    public var chargeDelta: Int? {
        guard let s = startCharge, let e = endCharge else { return nil }
        return e - s
    }

    /// Positive value represents drain rate in % per hour (only when charge drops).
    public var drainRatePerHour: Double? {
        guard let delta = chargeDelta, delta < 0, durationSeconds >= 300 else { return nil }
        let hours = durationSeconds / 3600.0
        return Double(-delta) / hours
    }
}

public struct BatterySamplePoint: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var timestamp: Date
    public var chargePercent: Int
    public var powerSource: PowerSource
    public var state: TimelineSessionKind
    public var blockerProcesses: [String]

    public init(
        id: String = UUID().uuidString,
        timestamp: Date,
        chargePercent: Int,
        powerSource: PowerSource,
        state: TimelineSessionKind,
        blockerProcesses: [String] = []
    ) {
        self.id = id
        self.timestamp = timestamp
        self.chargePercent = chargePercent
        self.powerSource = powerSource
        self.state = state
        self.blockerProcesses = blockerProcesses
    }
}

public struct RunawayProcessInfo: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(pid)-\(processName)" }
    public var pid: Int
    public var processName: String
    public var cpuPercent: Double
    public var memoryMB: Double

    public init(pid: Int, processName: String, cpuPercent: Double, memoryMB: Double) {
        self.pid = pid
        self.processName = processName
        self.cpuPercent = cpuPercent
        self.memoryMB = memoryMB
    }
}

// MARK: - Power Settings

public struct PowerSettings: Codable, Sendable, Equatable {
    public var battery: [String: String]
    public var ac: [String: String]

    public init(battery: [String: String] = [:], ac: [String: String] = [:]) {
        self.battery = battery
        self.ac = ac
    }

    public func intValue(for key: String, onBattery: Bool) -> Int? {
        let dict = onBattery ? battery : ac
        guard let raw = dict[key] else { return nil }
        return Int(raw)
    }
}

// MARK: - Historical Sleep Blocker Record

public struct HistoricalAssertionRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var pid: Int
    public var processName: String
    public var assertionType: String
    public var reason: String
    public var startTime: Date
    public var endTime: Date?
    public var durationSeconds: TimeInterval
    public var powerSource: PowerSource
    public var chargeDrop: Int?
    public var stillActive: Bool

    public init(
        id: String = UUID().uuidString,
        pid: Int,
        processName: String,
        assertionType: String,
        reason: String,
        startTime: Date,
        endTime: Date? = nil,
        durationSeconds: TimeInterval,
        powerSource: PowerSource = .unknown,
        chargeDrop: Int? = nil,
        stillActive: Bool = false
    ) {
        self.id = id
        self.pid = pid
        self.processName = processName
        self.assertionType = assertionType
        self.reason = reason
        self.startTime = startTime
        self.endTime = endTime
        self.durationSeconds = durationSeconds
        self.powerSource = powerSource
        self.chargeDrop = chargeDrop
        self.stillActive = stillActive
    }
}

// MARK: - Anomalies & Diagnostic Report

public enum AnomalySeverity: String, Codable, Sendable, Equatable, Comparable {
    case critical
    case warning
    case info

    private var rank: Int {
        switch self {
        case .critical: return 3
        case .warning: return 2
        case .info: return 1
        }
    }

    public static func < (lhs: AnomalySeverity, rhs: AnomalySeverity) -> Bool {
        lhs.rank < rhs.rank
    }

    public var displayName: String {
        switch self {
        case .critical: return "严重"
        case .warning: return "警告"
        case .info: return "提示"
        }
    }
}

public enum AnomalyCategory: String, Codable, Sendable, Equatable {
    case sleepDrain = "睡眠异常掉电"
    case sleepBlocker = "进程阻止休眠"
    case darkWakeStorm = "频繁暗唤醒"
    case powerConfig = "电源配置风险"
    case batteryHealth = "电池硬件健康"
}

public struct DiagnosticAnomaly: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var severity: AnomalySeverity
    public var category: AnomalyCategory
    public var title: String
    public var detail: String
    public var suspectProcess: String?
    public var suspectProcesses: [String]
    public var probableCause: String
    public var recommendation: String
    public var timestamp: Date?
    public var durationSeconds: TimeInterval?
    public var chargeDrop: Int?

    public init(
        id: String = UUID().uuidString,
        severity: AnomalySeverity,
        category: AnomalyCategory,
        title: String,
        detail: String,
        suspectProcess: String? = nil,
        suspectProcesses: [String]? = nil,
        probableCause: String,
        recommendation: String,
        timestamp: Date? = nil,
        durationSeconds: TimeInterval? = nil,
        chargeDrop: Int? = nil
    ) {
        self.id = id
        self.severity = severity
        self.category = category
        self.title = title
        self.detail = detail
        self.suspectProcess = suspectProcess ?? suspectProcesses?.first
        self.suspectProcesses = suspectProcesses ?? (suspectProcess.map { [$0] } ?? [])
        self.probableCause = probableCause
        self.recommendation = recommendation
        self.timestamp = timestamp
        self.durationSeconds = durationSeconds
        self.chargeDrop = chargeDrop
    }
}

public struct DiagnosticVerdict: Codable, Sendable, Equatable {
    public var overallSeverity: AnomalySeverity
    public var headline: String
    public var hardwareSummary: String
    public var sleepSummary: String
    public var topSuspect: String?
    public var topSuspects: [String]

    public init(
        overallSeverity: AnomalySeverity,
        headline: String,
        hardwareSummary: String,
        sleepSummary: String,
        topSuspect: String? = nil,
        topSuspects: [String] = []
    ) {
        self.overallSeverity = overallSeverity
        self.headline = headline
        self.hardwareSummary = hardwareSummary
        self.sleepSummary = sleepSummary
        self.topSuspect = topSuspect ?? topSuspects.first
        self.topSuspects = topSuspects.isEmpty ? (topSuspect.map { [$0] } ?? []) : topSuspects
    }
}

public struct DiagnosticReport: Codable, Sendable, Equatable {
    public var generatedAt: Date
    public var windowHours: Int
    public var macOSVersion: String
    public var verdict: DiagnosticVerdict
    public var battery: BatteryHardwareInfo
    public var assertions: AssertionsSnapshot
    public var settings: PowerSettings
    public var sessions: [TimelineSession]
    public var batterySamples: [BatterySamplePoint]
    public var historicalBlockers: [HistoricalAssertionRecord]
    public var topEnergyProcesses: [LiveProcessMetrics]
    public var liveProcessMetrics: [Int: LiveProcessMetrics]
    public var anomalies: [DiagnosticAnomaly]
    public var warnings: [String]

    public init(
        generatedAt: Date = Date(),
        windowHours: Int,
        macOSVersion: String,
        verdict: DiagnosticVerdict,
        battery: BatteryHardwareInfo,
        assertions: AssertionsSnapshot,
        settings: PowerSettings,
        sessions: [TimelineSession],
        batterySamples: [BatterySamplePoint],
        historicalBlockers: [HistoricalAssertionRecord],
        topEnergyProcesses: [LiveProcessMetrics] = [],
        liveProcessMetrics: [Int: LiveProcessMetrics] = [:],
        anomalies: [DiagnosticAnomaly],
        warnings: [String] = []
    ) {
        self.generatedAt = generatedAt
        self.windowHours = windowHours
        self.macOSVersion = macOSVersion
        self.verdict = verdict
        self.battery = battery
        self.assertions = assertions
        self.settings = settings
        self.sessions = sessions
        self.batterySamples = batterySamples
        self.historicalBlockers = historicalBlockers
        self.topEnergyProcesses = topEnergyProcesses
        self.liveProcessMetrics = liveProcessMetrics
        self.anomalies = anomalies
        self.warnings = warnings
    }
}
