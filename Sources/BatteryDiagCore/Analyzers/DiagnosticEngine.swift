import Foundation

public struct DiagnosticEngine: Sendable {
    public init() {}

    public func run(
        collector: any PowerDataCollecting = SystemDataCollector(),
        windowHours: Int = 72,
        now: Date = Date()
    ) -> DiagnosticReport {
        let raw = collector.collect()
        return analyze(raw: raw, windowHours: windowHours, now: now)
    }

    public func analyze(
        raw: RawSystemPowerData,
        windowHours: Int = 72,
        now: Date = Date()
    ) -> DiagnosticReport {
        let cutoff = now.addingTimeInterval(-TimeInterval(windowHours) * 3600)

        let battery = BatteryInfoParser.parse(
            ioregOutput: raw.ioregBattery,
            pmsetBattOutput: raw.pmsetBatt,
            spPowerDataOutput: raw.spPowerData,
            ioregClamshellOutput: raw.ioregClamshell
        )
        let assertions = AssertionsParser.parse(raw.pmsetAssertions)
        let settings = PowerSettingsParser.parse(raw.pmsetCustom)
        let events = PmsetLogParser.parse(raw.pmsetLog, since: cutoff)

        let allLiveProcesses = ProcessInspector.parseProcessList(raw.psSnapshot)
        let liveProcessMap = Dictionary(uniqueKeysWithValues: allLiveProcesses.map { ($0.pid, $0) })
        let topEnergyProcesses = ProcessInspector.topEnergyProcesses(from: allLiveProcesses, limit: 8)
        let runawayProcesses = detectRunawayProcesses(from: allLiveProcesses)

        let historicalBlockers = extractHistoricalBlockers(
            events: events,
            liveAssertions: assertions,
            currentPowerSource: battery.powerSource,
            now: now
        )

        var sessions = buildTimelineSessions(
            events: events,
            historicalBlockers: historicalBlockers,
            runawayProcesses: runawayProcesses,
            battery: battery,
            now: now
        )

        let batterySamples = buildBatterySamples(events: events, sessions: sessions, historicalBlockers: historicalBlockers, battery: battery, now: now)

        let anomalies = detectAnomalies(
            battery: battery,
            assertions: assertions,
            settings: settings,
            sessions: &sessions,
            historicalBlockers: historicalBlockers,
            runawayProcesses: runawayProcesses,
            liveProcessMap: liveProcessMap
        )

        let verdict = buildVerdict(
            battery: battery,
            sessions: sessions,
            anomalies: anomalies
        )

        return DiagnosticReport(
            generatedAt: now,
            windowHours: windowHours,
            macOSVersion: raw.macOSVersion,
            verdict: verdict,
            battery: battery,
            assertions: assertions,
            settings: settings,
            sessions: sessions,
            batterySamples: batterySamples,
            historicalBlockers: historicalBlockers,
            topEnergyProcesses: topEnergyProcesses,
            liveProcessMetrics: liveProcessMap,
            anomalies: anomalies,
            warnings: raw.warnings
        )
    }

    // MARK: - Historical Sleep Blockers Extraction

    private static let blockingAssertionTypes: Set<String> = [
        "PreventUserIdleSystemSleep",
        "PreventSystemSleep",
        "NoIdleSleepAssertion",
        "PreventUserIdleDisplaySleep",
        "NoDisplaySleepAssertion"
    ]

    private func extractHistoricalBlockers(
        events: [PowerLogEvent],
        liveAssertions: AssertionsSnapshot,
        currentPowerSource: PowerSource,
        now: Date
    ) -> [HistoricalAssertionRecord] {
        struct OpenAssertion {
            let pid: Int
            let processName: String
            let assertionType: String
            let reason: String
            let startTime: Date
            let startPowerSource: PowerSource
            let startCharge: Int?
        }

        var openByKey: [String: OpenAssertion] = [:]
        var records: [HistoricalAssertionRecord] = []
        var latestPowerSource: PowerSource = .unknown
        var latestCharge: Int?

        for ev in events {
            if ev.powerSource != .unknown {
                latestPowerSource = ev.powerSource
            }
            if let ch = ev.chargePercent {
                latestCharge = ch
            }

            guard let assertionType = ev.assertionType,
                  Self.blockingAssertionTypes.contains(assertionType),
                  let pid = ev.pid,
                  let proc = ev.processName else {
                continue
            }

            let reason = ev.reason ?? ""
            let key = ev.assertionId ?? "\(pid)|\(proc)|\(assertionType)|\(reason)"

            switch ev.kind {
            case .assertionCreated:
                openByKey[key] = OpenAssertion(
                    pid: pid,
                    processName: proc,
                    assertionType: assertionType,
                    reason: reason,
                    startTime: ev.timestamp,
                    startPowerSource: latestPowerSource,
                    startCharge: latestCharge
                )

            case .assertionReleased, .assertionTimedOut, .assertionClientDied:
                let reportedDuration = ev.durationSeconds ?? 0
                if let opened = openByKey.removeValue(forKey: key) {
                    let wallDuration = max(0, ev.timestamp.timeIntervalSince(opened.startTime))
                    let duration = max(reportedDuration, wallDuration)
                    let drop: Int? = {
                        guard let s = opened.startCharge, let e = latestCharge, s > e else { return nil }
                        return s - e
                    }()
                    records.append(HistoricalAssertionRecord(
                        pid: pid,
                        processName: proc,
                        assertionType: assertionType,
                        reason: reason,
                        startTime: opened.startTime,
                        endTime: ev.timestamp,
                        durationSeconds: duration,
                        powerSource: opened.startPowerSource != .unknown ? opened.startPowerSource : latestPowerSource,
                        chargeDrop: drop,
                        stillActive: false
                    ))
                } else if reportedDuration >= 600 {
                    // Assertion started before our log window, but pmset reports its full held duration on release
                    let startEstimate = ev.timestamp.addingTimeInterval(-reportedDuration)
                    records.append(HistoricalAssertionRecord(
                        pid: pid,
                        processName: proc,
                        assertionType: assertionType,
                        reason: reason,
                        startTime: startEstimate,
                        endTime: ev.timestamp,
                        durationSeconds: reportedDuration,
                        powerSource: latestPowerSource,
                        chargeDrop: nil,
                        stillActive: false
                    ))
                }

            default:
                break
            }
        }

        // Merge live assertions from `pmset -g assertions` (captures stuck assertions that never released!)
        var seenLiveKeys = Set<String>()
        for live in liveAssertions.processAssertions where live.blocksSystemSleep {
            let liveKey = "\(live.pid)|\(live.processName)|\(live.assertionType)|\(live.reason)"
            seenLiveKeys.insert(liveKey)

            // Remove any matching open entry to prevent duplicates
            let matchedOpenKey = openByKey.first(where: {
                $0.value.pid == live.pid &&
                $0.value.processName == live.processName &&
                $0.value.assertionType == live.assertionType
            })?.key
            let opened = matchedOpenKey.flatMap { openByKey.removeValue(forKey: $0) }

            let startTime = opened?.startTime ?? now.addingTimeInterval(-live.durationSeconds)
            let duration = max(live.durationSeconds, now.timeIntervalSince(startTime))
            let drop: Int? = {
                guard let s = opened?.startCharge, let e = latestCharge, s > e else { return nil }
                return s - e
            }()

            records.append(HistoricalAssertionRecord(
                pid: live.pid,
                processName: live.processName,
                assertionType: live.assertionType,
                reason: live.reason,
                startTime: startTime,
                endTime: nil,
                durationSeconds: duration,
                powerSource: currentPowerSource != .unknown ? currentPowerSource : (opened?.startPowerSource ?? latestPowerSource),
                chargeDrop: drop,
                stillActive: true
            ))
        }

        // Remaining unclosed assertions in log (e.g., power died before Release!)
        for (_, opened) in openByKey {
            let fallbackEnd = events.last?.timestamp ?? now
            let duration = max(0, fallbackEnd.timeIntervalSince(opened.startTime))
            if duration >= 1800 {
                let drop: Int? = {
                    guard let s = opened.startCharge, let e = latestCharge, s > e else { return nil }
                    return s - e
                }()
                records.append(HistoricalAssertionRecord(
                    pid: opened.pid,
                    processName: opened.processName,
                    assertionType: opened.assertionType,
                    reason: opened.reason,
                    startTime: opened.startTime,
                    endTime: fallbackEnd,
                    durationSeconds: duration,
                    powerSource: opened.startPowerSource,
                    chargeDrop: drop,
                    stillActive: false
                ))
            }
        }

        // Keep meaningful blockers (>= 5 minutes) and sort longest first
        return records
            .filter { $0.durationSeconds >= 300 }
            .sorted { $0.durationSeconds > $1.durationSeconds }
    }

    // MARK: - Live Runaway Process Check (Dynamic for ANY known or unknown process)

    private func detectRunawayProcesses(from processes: [LiveProcessMetrics]) -> [RunawayProcessInfo] {
        var result: [RunawayProcessInfo] = []

        for p in processes {
            let lower = p.processName.lowercased()
            if lower == "batterydiag" || lower == "battery-diag" || lower == "kernel_task" { continue }

            let isNotificationWidget = lower.contains("notificationcenter") || lower.contains("chronod") || p.isWidgetOrExtension
            // Dynamic thresholds:
            // 1. Any notification/widget process spinning >= 25% CPU OR bloating >= 250 MB RAM
            // 2. ANY unknown/third-party/system process spinning >= 55% CPU right now
            if (isNotificationWidget && (p.cpuPercent >= 25.0 || p.memoryMB >= 250.0)) || p.cpuPercent >= 55.0 {
                result.append(RunawayProcessInfo(
                    pid: p.pid,
                    processName: p.processName,
                    cpuPercent: p.cpuPercent,
                    memoryMB: p.memoryMB
                ))
            }
        }

        return result.sorted { $0.cpuPercent > $1.cpuPercent }
    }

    /// Prioritizes known high-drain/widget-hang suspects and active runaway processes ahead of passive remote daemons,
    /// while preserving ALL overlapping suspects so none are hidden.
    private func rankSuspects(_ names: [String], runawayProcesses: [RunawayProcessInfo]) -> [String] {
        let runawaySet = Set(runawayProcesses.map { $0.processName.lowercased() })
        var unique: [String] = []
        for n in names where !unique.contains(n) {
            unique.append(n)
        }
        return unique.sorted { a, b in
            let scoreA = suspectPriority(a, runawaySet: runawaySet)
            let scoreB = suspectPriority(b, runawaySet: runawaySet)
            if scoreA != scoreB { return scoreA > scoreB }
            return false
        }
    }

    private func suspectPriority(_ name: String, runawaySet: Set<String>) -> Int {
        let lower = name.lowercased()
        var score = 0
        if runawaySet.contains(lower) { score += 100 }
        if lower.contains("notificationcenter") || lower.contains("chronod") || lower.contains("widget") { score += 50 }
        if lower.contains("uuremote") || lower.contains("todesk") || lower.contains("sunlogin") || lower.contains("teamviewer") { score += 30 }
        if lower.contains("coreaudiod") { score += 20 }
        return score
    }

    // MARK: - Timeline Session Builder

    private func buildTimelineSessions(
        events: [PowerLogEvent],
        historicalBlockers: [HistoricalAssertionRecord],
        runawayProcesses: [RunawayProcessInfo],
        battery: BatteryHardwareInfo,
        now: Date
    ) -> [TimelineSession] {
        // Focus on state-bearing events: sleep, wake, darkWake, summary, systemStart, shutdown
        let stateEvents = events.filter {
            switch $0.kind {
            case .sleep, .wake, .darkWake, .summary, .systemStart, .shutdown:
                return true
            default:
                return false
            }
        }

        guard !stateEvents.isEmpty else { return [] }

        var sessions: [TimelineSession] = []
        var current: TimelineSession?

        func isClamshellReason(_ reason: String?) -> Bool {
            guard let r = reason?.lowercased() else { return false }
            return r.contains("clamshell") || r.contains("lid")
        }

        func isLidOpenReason(_ reason: String?, rawLine: String) -> Bool {
            let combined = "\(reason ?? "") \(rawLine)".lowercased()
            return combined.contains("lidopen") || combined.contains("lid open") || combined.contains("ec.lidopen")
        }

        func triggerLabelForSleep(_ reason: String?) -> String? {
            guard let r = reason?.lowercased() else { return nil }
            if r.contains("clamshell") { return "合盖进入休眠" }
            if r.contains("idle") { return "闲置自动休眠" }
            if r.contains("software") { return "手动休眠" }
            if r.contains("low power") { return "低电量休眠" }
            return nil
        }

        func finalizeCurrent(endTime: Date, endCharge: Int?, endTrigger: String? = nil, clampEnd: Bool = false) {
            guard var s = current else { return }
            if clampEnd && endTime >= s.start {
                s.end = endTime
            } else if endTime > s.end {
                s.end = endTime
            }
            if let ec = endCharge {
                s.endCharge = ec
            }
            if let trig = endTrigger {
                s.endTrigger = trig
            }
            if s.durationSeconds >= 60 {
                sessions.append(s)
            }
            current = nil
        }

        for ev in stateEvents {
            let evPower = ev.powerSource
            let evCharge = ev.chargePercent

            switch ev.kind {
            case .sleep:
                let clamshell = isClamshellReason(ev.reason)
                if current?.kind == .sleep, var cur = current {
                    // Continuation of a sleep session (e.g., after brief DarkWake returning to Maintenance Sleep)
                    let nextEnd = ev.timestamp.addingTimeInterval(ev.durationSeconds ?? 0)
                    if nextEnd > cur.end { cur.end = nextEnd }
                    if let c = evCharge { cur.endCharge = c }
                    if evPower != .unknown { cur.powerSource = evPower }
                    if clamshell {
                        cur.isClamshell = true
                        cur.startTrigger = cur.startTrigger ?? "合盖进入休眠"
                    }
                    current = cur
                } else {
                    finalizeCurrent(endTime: ev.timestamp, endCharge: evCharge, clampEnd: true)
                    let estimatedEnd = ev.timestamp.addingTimeInterval(ev.durationSeconds ?? 0)
                    current = TimelineSession(
                        kind: .sleep,
                        start: ev.timestamp,
                        end: estimatedEnd,
                        powerSource: evPower,
                        startCharge: evCharge,
                        endCharge: evCharge,
                        isClamshell: clamshell,
                        startTrigger: triggerLabelForSleep(ev.reason)
                    )
                }

            case .darkWake:
                if var cur = current, cur.kind == .sleep {
                    cur.darkWakeCount += 1
                    if let r = ev.reason, !r.isEmpty, !cur.wakeReasons.contains(r) {
                        cur.wakeReasons.append(r)
                    }
                    let dwEnd = ev.timestamp.addingTimeInterval(ev.durationSeconds ?? 0)
                    if dwEnd > cur.end { cur.end = dwEnd }
                    if let c = evCharge { cur.endCharge = c }
                    current = cur
                } else {
                    finalizeCurrent(endTime: ev.timestamp, endCharge: evCharge, clampEnd: true)
                    let dwEnd = ev.timestamp.addingTimeInterval(ev.durationSeconds ?? 0)
                    current = TimelineSession(
                        kind: .sleep,
                        start: ev.timestamp,
                        end: dwEnd,
                        powerSource: evPower,
                        startCharge: evCharge,
                        endCharge: evCharge,
                        darkWakeCount: 1,
                        wakeReasons: ev.reason.map { [$0] } ?? []
                    )
                }

            case .wake:
                let lidOpen = isLidOpenReason(ev.reason, rawLine: ev.rawLine)
                let wakeLabel = lidOpen ? "开盖唤醒" : "唤醒使用"

                // Close any ongoing sleep session at the exact Wake timestamp
                if current?.kind == .sleep {
                    if let r = ev.reason, !r.isEmpty, !(current?.wakeReasons.contains(r) ?? false) {
                        current?.wakeReasons.append(r)
                    }
                    finalizeCurrent(endTime: ev.timestamp, endCharge: evCharge, endTrigger: wakeLabel, clampEnd: true)
                } else if let cur = current, cur.powerSource != evPower && evPower != .unknown {
                    finalizeCurrent(endTime: ev.timestamp, endCharge: evCharge, clampEnd: true)
                }

                let nextKind: TimelineSessionKind = (evPower == .ac) ? .charging : .activeOnBattery
                if current == nil {
                    current = TimelineSession(
                        kind: nextKind,
                        start: ev.timestamp,
                        end: ev.timestamp,
                        powerSource: evPower,
                        startCharge: evCharge,
                        endCharge: evCharge,
                        startTrigger: lidOpen ? "开盖使用" : nil
                    )
                } else if var cur = current {
                    cur.end = max(cur.end, ev.timestamp)
                    if let c = evCharge { cur.endCharge = c }
                    current = cur
                }

            case .summary:
                // Summary lines track charge & PrevIdle state even when Mac never enters Sleep!
                let hasPrevIdle = ev.systemFlags.contains("PrevIdle") || ev.systemFlags.contains("PrevSleep")
                let targetKind: TimelineSessionKind
                if evPower == .ac {
                    targetKind = .charging
                } else if hasPrevIdle && !ev.systemFlags.contains("DeclUser") {
                    targetKind = .sleepPrevented
                } else {
                    targetKind = .activeOnBattery
                }

                if var cur = current {
                    if cur.kind == .sleep {
                        // A Summary line during sleep updates charge without splitting the sleep block
                        cur.end = max(cur.end, ev.timestamp)
                        if let c = evCharge { cur.endCharge = c }
                        current = cur
                    } else if cur.kind == targetKind && (evPower == .unknown || cur.powerSource == evPower || cur.powerSource == .unknown) {
                        cur.end = max(cur.end, ev.timestamp)
                        if cur.startCharge == nil { cur.startCharge = evCharge }
                        if let c = evCharge { cur.endCharge = c }
                        if cur.powerSource == .unknown { cur.powerSource = evPower }
                        current = cur
                    } else {
                        finalizeCurrent(endTime: ev.timestamp, endCharge: evCharge, clampEnd: true)
                        current = TimelineSession(
                            kind: targetKind,
                            start: ev.timestamp,
                            end: ev.timestamp,
                            powerSource: evPower,
                            startCharge: evCharge,
                            endCharge: evCharge
                        )
                    }
                } else {
                    current = TimelineSession(
                        kind: targetKind,
                        start: ev.timestamp,
                        end: ev.timestamp,
                        powerSource: evPower,
                        startCharge: evCharge,
                        endCharge: evCharge
                    )
                }

            case .systemStart, .shutdown:
                finalizeCurrent(endTime: ev.timestamp, endCharge: evCharge, clampEnd: true)

            default:
                break
            }
        }

        // Close trailing session up to `now` (if within reasonable recency) or last event
        if let cur = current {
            let endRef = (now.timeIntervalSince(cur.end) <= 1800) ? now : cur.end
            let endPct = (now.timeIntervalSince(cur.end) <= 1800) ? (battery.currentPercent ?? cur.endCharge) : cur.endCharge
            finalizeCurrent(endTime: endRef, endCharge: endPct)
        }

        // Coalesce adjacent sleep blocks & absorb tiny brief gaps (< 5 min) between sleep sessions
        sessions = coalesceSessions(sessions)

        // Enrich sessions with overlapping historical sleep blockers ONLY when relevant
        for idx in sessions.indices {
            let s = sessions[idx]
            let overlapping = historicalBlockers.filter { blocker in
                let bEnd = blocker.endTime ?? now
                return blocker.startTime <= s.end && bEnd >= s.start
            }
            let rawNames = Array(NSOrderedSet(array: overlapping.map { $0.processName })) as? [String] ?? []
            let names = rankSuspects(rawNames, runawayProcesses: runawayProcesses)
            let drop = -(s.chargeDelta ?? 0)
            let rate = s.drainRatePerHour ?? 0

            // Upgrade activeOnBattery to sleepPrevented if a long-running blocker (>1h) overlaps & charge dropped heavily
            if s.kind == .activeOnBattery,
               let longBlocker = overlapping.first(where: { $0.durationSeconds >= 3600 && $0.powerSource == .battery }),
               drop >= 10 {
                sessions[idx].kind = .sleepPrevented
                sessions[idx].sleepBlockers = names.isEmpty ? [longBlocker.processName] : names
                continue
            }

            // Only surface blocker tags on sessions that actually had sleep prevention OR meaningful drain!
            // Healthy low-drain sleep (e.g. 86% -> 86% or 86% -> 84% overnight) stays clean and noise-free.
            let isHealthySleep = (s.kind == .sleep) && (drop < 5) && (rate < 1.5)
            let isCharging = (s.kind == .charging)
            if !isHealthySleep && !isCharging {
                sessions[idx].sleepBlockers = names
            }
        }

        return sessions
    }

    private func coalesceSessions(_ input: [TimelineSession]) -> [TimelineSession] {
        guard !input.isEmpty else { return [] }
        var result: [TimelineSession] = []

        for s in input {
            guard var prev = result.last else {
                result.append(s)
                continue
            }

            let gap = s.start.timeIntervalSince(prev.end)

            // Merge consecutive Sleep sessions separated by <= 5 min (e.g. DarkWake / Maintenance cycles)
            if prev.kind == .sleep && s.kind == .sleep && gap <= 300 && prev.powerSource == s.powerSource {
                prev.end = max(prev.end, s.end)
                if prev.startCharge == nil { prev.startCharge = s.startCharge }
                if let ec = s.endCharge { prev.endCharge = ec }
                prev.darkWakeCount += s.darkWakeCount
                for r in s.wakeReasons where !prev.wakeReasons.contains(r) {
                    prev.wakeReasons.append(r)
                }
                prev.isClamshell = prev.isClamshell || s.isClamshell
                if prev.startTrigger == nil { prev.startTrigger = s.startTrigger }
                if let et = s.endTrigger { prev.endTrigger = et }
                result[result.count - 1] = prev
                continue
            }

            // Merge consecutive Charging or SleepPrevented sessions separated by <= 5 min
            if (prev.kind == .charging || prev.kind == .sleepPrevented) && prev.kind == s.kind && gap <= 300 {
                prev.end = max(prev.end, s.end)
                if prev.startCharge == nil { prev.startCharge = s.startCharge }
                if let ec = s.endCharge { prev.endCharge = ec }
                result[result.count - 1] = prev
                continue
            }

            result.append(s)
        }

        return result
    }

    // MARK: - Battery Sample Curve

    private func buildBatterySamples(
        events: [PowerLogEvent],
        sessions: [TimelineSession],
        historicalBlockers: [HistoricalAssertionRecord],
        battery: BatteryHardwareInfo,
        now: Date
    ) -> [BatterySamplePoint] {
        var points: [BatterySamplePoint] = []
        var lastTimestamp: Date?
        var lastCharge: Int?
        var lastState: TimelineSessionKind?

        func activeBlockers(at time: Date) -> [String] {
            let raw = historicalBlockers.filter { b in
                let end = b.endTime ?? now
                return b.startTime <= time && end >= time
            }.map { $0.processName }
            return rankSuspects(raw, runawayProcesses: [])
        }

        for ev in events {
            guard let pct = ev.chargePercent else { continue }

            let state: TimelineSessionKind
            if ev.powerSource == .ac {
                state = .charging
            } else if ev.kind == .sleep {
                state = .sleep
            } else if ev.kind == .darkWake {
                state = .darkWake
            } else if ev.systemFlags.contains("PrevIdle") && !ev.systemFlags.contains("DeclUser") {
                state = .sleepPrevented
            } else {
                state = .activeOnBattery
            }

            // Downsample dense identical points to keep curve crisp while preserving state/charge transitions
            if let lt = lastTimestamp, let lc = lastCharge, let ls = lastState,
               lc == pct, ls == state, ev.timestamp.timeIntervalSince(lt) < 600 {
                continue
            }

            let blockers = (state == .sleepPrevented || state == .activeOnBattery) ? activeBlockers(at: ev.timestamp) : []

            points.append(BatterySamplePoint(
                timestamp: ev.timestamp,
                chargePercent: pct,
                powerSource: ev.powerSource,
                state: state,
                blockerProcesses: blockers
            ))
            lastTimestamp = ev.timestamp
            lastCharge = pct
            lastState = state
        }

        if let curPct = battery.currentPercent {
            let shouldAppend = lastTimestamp.map { now.timeIntervalSince($0) > 60 } ?? true
            if shouldAppend {
                let state: TimelineSessionKind = battery.powerSource == .ac ? .charging : .activeOnBattery
                points.append(BatterySamplePoint(
                    timestamp: now,
                    chargePercent: curPct,
                    powerSource: battery.powerSource,
                    state: state,
                    blockerProcesses: activeBlockers(at: now)
                ))
            }
        }

        return points
    }

    // MARK: - Anomaly Detection Engine

    private func detectAnomalies(
        battery: BatteryHardwareInfo,
        assertions: AssertionsSnapshot,
        settings: PowerSettings,
        sessions: inout [TimelineSession],
        historicalBlockers: [HistoricalAssertionRecord],
        runawayProcesses: [RunawayProcessInfo],
        liveProcessMap: [Int: LiveProcessMetrics]
    ) -> [DiagnosticAnomaly] {
        var anomalies: [DiagnosticAnomaly] = []

        // Rule 0: Live Runaway CPU/Memory Process (Dynamic — catches ANY spinning process, known or unknown!)
        for proc in runawayProcesses {
            let liveMeta = liveProcessMap[proc.pid]
            let info = ProcessKnowledgeBase.explainProcess(proc.processName, executablePath: liveMeta?.executablePath)
            let sourceNote = liveMeta.map { "（\($0.sourceLabel)）" } ?? ""
            anomalies.append(DiagnosticAnomaly(
                severity: .critical,
                category: .sleepBlocker,
                title: "实时检测到进程异常卡死/高耗电：\(proc.processName)",
                detail: "进程 `\(proc.processName)` (PID \(proc.pid))\(sourceNote) 当前占用 CPU \(String(format: "%.1f", proc.cpuPercent))%、内存 \(String(format: "%.0f", proc.memoryMB)) MB，呈现明显的后台高负载或卡死特征。",
                suspectProcess: proc.processName,
                suspectProcesses: [proc.processName],
                probableCause: "\(info.categoryTitle)：\(info.probableCause)",
                recommendation: info.recommendation,
                timestamp: Date()
            ))
        }

        // Rule 1: Abnormal Sleep Drain & Sleep-Prevented Sessions
        for idx in sessions.indices {
            let session = sessions[idx]

            if session.kind == .sleep && session.powerSource == .battery && session.durationSeconds >= 1800 {
                let drop = -(session.chargeDelta ?? 0)
                let rate = session.drainRatePerHour ?? 0

                if drop >= 10 || (session.durationSeconds >= 3600 && rate >= 1.5) {
                    let severity: AnomalySeverity = (drop >= 20 || rate >= 4.0) ? .critical : .warning
                    let suspect = session.sleepBlockers.first
                    let causeInfo: ProcessExplanation
                    if let proc = suspect {
                        causeInfo = ProcessKnowledgeBase.explainProcess(proc)
                    } else if session.darkWakeCount >= 3, let topReason = session.wakeReasons.first {
                        causeInfo = ProcessExplanation(
                            categoryTitle: "睡眠期间频繁暗唤醒",
                            probableCause: "休眠期间共触发 \(session.darkWakeCount) 次 DarkWake，主要唤醒原因为「\(ProcessKnowledgeBase.explainWakeReason(topReason))」（\(topReason)）。",
                            recommendation: "排查外接设备、关闭电池模式下的 Power Nap / 网络唤醒（`tcpkeepalive`），或检查对应唤醒源。"
                        )
                    } else {
                        causeInfo = ProcessExplanation(
                            categoryTitle: "睡眠异常耗电",
                            probableCause: "合盖/休眠期间系统未能保持深度低功耗状态，存在后台唤醒或外设漏电。",
                            recommendation: "检查合盖前是否有外接 USB/扩展坞未拔出，并关注本工具列出的阻止休眠进程。"
                        )
                    }

                    let summaryText = "休眠 \(DurationFormatter.format(session.durationSeconds)) 掉电 \(drop)%（\(String(format: "%.1f", rate))%/h）"
                    sessions[idx].isAnomalous = true
                    sessions[idx].anomalySummary = summaryText

                    anomalies.append(DiagnosticAnomaly(
                        severity: severity,
                        category: .sleepDrain,
                        title: "睡眠期间异常掉电：-\(drop)%",
                        detail: "\(TimeFormatter.range(session.start, session.end))，休眠持续 \(DurationFormatter.format(session.durationSeconds))，电量从 \(session.startCharge ?? 0)% 降至 \(session.endCharge ?? 0)%（平均 \(String(format: "%.1f", rate))%/小时），期间暗唤醒 \(session.darkWakeCount) 次。",
                        suspectProcess: suspect,
                        probableCause: causeInfo.probableCause,
                        recommendation: causeInfo.recommendation,
                        timestamp: session.start,
                        durationSeconds: session.durationSeconds,
                        chargeDrop: drop
                    ))
                }

                // Rule 3: DarkWake Storm (only flag when it actually caused noticeable drain >= 3%, avoiding Apple Silicon routine 0%-drain heartbeat noise)
                let hours = max(1.0, session.durationSeconds / 3600.0)
                let wakesPerHour = Double(session.darkWakeCount) / hours
                if session.darkWakeCount >= 5 && wakesPerHour >= 3.0 && drop >= 3 {
                    let reasonsText = session.wakeReasons.prefix(3).map { "\($0)（\(ProcessKnowledgeBase.explainWakeReason($0))）" }.joined(separator: "；")
                    sessions[idx].isAnomalous = true
                    if sessions[idx].anomalySummary == nil {
                        sessions[idx].anomalySummary = "暗唤醒频繁（\(session.darkWakeCount) 次）"
                    }

                    anomalies.append(DiagnosticAnomaly(
                        severity: wakesPerHour >= 6.0 ? .critical : .warning,
                        category: .darkWakeStorm,
                        title: "休眠期间高频暗唤醒（\(session.darkWakeCount) 次）",
                        detail: "\(TimeFormatter.range(session.start, session.end)) 共唤醒 \(session.darkWakeCount) 次（约 \(String(format: "%.1f", wakesPerHour)) 次/小时）。主要触发源：\(reasonsText.isEmpty ? "未知" : reasonsText)。",
                        suspectProcess: session.wakeReasons.first,
                        probableCause: "系统在休眠期间被网络推送、外设中断或系统定时任务反复唤醒进入 DarkWake。",
                        recommendation: "若主要原因为 ARPT/Wi-Fi，可在电池设置中关闭网络唤醒或 `tcpkeepalive`；若为 USB/XHC，请排查扩展坞与外设。",
                        timestamp: session.start,
                        durationSeconds: session.durationSeconds,
                        chargeDrop: drop > 0 ? drop : nil
                    ))
                }
            }

            if session.kind == .sleepPrevented && session.durationSeconds >= 1800 {
                let drop = -(session.chargeDelta ?? 0)
                let suspects = Array(session.sleepBlockers.prefix(3))
                let suspectLabel = suspects.joined(separator: "、")
                sessions[idx].isAnomalous = true
                sessions[idx].anomalySummary = suspects.isEmpty
                    ? "疑似被阻止休眠（\(DurationFormatter.format(session.durationSeconds))）"
                    : "疑似由 \(suspectLabel) 共同阻止休眠（\(DurationFormatter.format(session.durationSeconds))）"

                if drop >= 5 || session.durationSeconds >= 3600 {
                    let combinedCause: String
                    let combinedRec: String
                    if suspects.count > 1 {
                        let causeParts = suspects.map { proc -> String in
                            let info = ProcessKnowledgeBase.explainProcess(proc)
                            return "【\(proc) · \(info.categoryTitle)】\(info.probableCause)"
                        }
                        let recParts = suspects.map { proc -> String in
                            let info = ProcessKnowledgeBase.explainProcess(proc)
                            return "针对 \(proc)：\(info.recommendation)"
                        }
                        combinedCause = "该时段同时存在多个防休眠嫌疑进程：" + causeParts.joined(separator: "；")
                        combinedRec = recParts.joined(separator: " ")
                    } else if let first = suspects.first {
                        let info = ProcessKnowledgeBase.explainProcess(first)
                        combinedCause = "\(info.categoryTitle)：\(info.probableCause)"
                        combinedRec = info.recommendation
                    } else {
                        combinedCause = "某后台进程长时间持有防休眠锁，导致电脑合盖或闲置后完全无法进入睡眠。"
                        combinedRec = "检查「进程与配置」页的阻止休眠进程列表并结束异常进程。"
                    }

                    anomalies.append(DiagnosticAnomaly(
                        severity: (drop >= 15 || session.durationSeconds >= 7200) ? .critical : .warning,
                        category: .sleepBlocker,
                        title: "长时间未能休眠\(suspectLabel.isEmpty ? "" : "：\(suspectLabel)")",
                        detail: "\(TimeFormatter.range(session.start, session.end))，电池供电且无用户活跃操作，但系统持续处于 PrevIdle 阻止休眠状态达 \(DurationFormatter.format(session.durationSeconds))\(drop > 0 ? "，期间掉电 \(drop)%" : "")。",
                        suspectProcess: suspects.first,
                        suspectProcesses: suspects,
                        probableCause: combinedCause,
                        recommendation: combinedRec,
                        timestamp: session.start,
                        durationSeconds: session.durationSeconds,
                        chargeDrop: drop > 0 ? drop : nil
                    ))
                }
            }
        }

        // Rule 2: Long-running Sleep Blocker Processes (Historical + Live)
        var reportedBlockerProcs = Set<String>()
        for blocker in historicalBlockers {
            // Threshold: >= 30 min on battery OR >= 2 hours overall OR currently active >= 30 min
            let isSuspicious = (blocker.powerSource == .battery && blocker.durationSeconds >= 1800)
                || (blocker.stillActive && blocker.durationSeconds >= 1800)
                || (blocker.durationSeconds >= 7200)
            guard isSuspicious else { continue }

            let dedupKey = "\(blocker.processName)|\(blocker.assertionType)"
            guard !reportedBlockerProcs.contains(dedupKey) else { continue }
            reportedBlockerProcs.insert(dedupKey)

            let liveMeta = liveProcessMap[blocker.pid]
            let info = ProcessKnowledgeBase.explainProcess(blocker.processName, reason: blocker.reason, executablePath: liveMeta?.executablePath)
            let isSevere = blocker.durationSeconds >= 7200 || (blocker.powerSource == .battery && blocker.durationSeconds >= 3600) || (blocker.chargeDrop ?? 0) >= 15
            let statusTag = blocker.stillActive ? "【当前仍在阻止休眠】" : ""
            let runtimeNote: String = {
                guard let m = liveMeta else { return "" }
                return String(format: "，当前 CPU %.1f%% / 内存 %.0f MB（%@）", m.cpuPercent, m.memoryMB, m.sourceLabel)
            }()

            anomalies.append(DiagnosticAnomaly(
                severity: isSevere ? .critical : .warning,
                category: .sleepBlocker,
                title: "\(statusTag)\(blocker.processName) 持续阻止休眠 \(DurationFormatter.format(blocker.durationSeconds))",
                detail: "进程 `\(blocker.processName)` (PID \(blocker.pid)) 持有 `\(blocker.assertionType)`（原因：\(blocker.reason.isEmpty ? "未注明" : blocker.reason)），持续 \(DurationFormatter.format(blocker.durationSeconds))\(blocker.chargeDrop.map { "，关联掉电 \($0)%" } ?? "")\(runtimeNote)。",
                suspectProcess: blocker.processName,
                probableCause: "\(info.categoryTitle)：\(info.probableCause)",
                recommendation: info.recommendation,
                timestamp: blocker.startTime,
                durationSeconds: blocker.durationSeconds,
                chargeDrop: blocker.chargeDrop
            ))
        }

        // Rule 4: Suboptimal Battery Power Settings
        if settings.intValue(for: "powernap", onBattery: true) == 1 {
            anomalies.append(DiagnosticAnomaly(
                severity: .info,
                category: .powerConfig,
                title: "电池模式下开启了电能小憩（Power Nap）",
                detail: "`pmset -g custom` 显示电池供电时 `powernap = 1`，合盖期间系统会定期唤醒同步邮件、iCloud 与照片。",
                probableCause: "Power Nap 在电池供电时会增加夜间 DarkWake 次数与待机耗电。",
                recommendation: "如希望最大化合盖续航，可执行 `sudo pmset -b powernap 0` 关闭电池模式下的 Power Nap。"
            ))
        }
        if settings.intValue(for: "womp", onBattery: true) == 1 {
            anomalies.append(DiagnosticAnomaly(
                severity: .info,
                category: .powerConfig,
                title: "电池模式下开启了网络唤醒（womp）",
                detail: "`pmset -g custom` 显示电池供电时 `womp = 1`，局域网数据包可能唤醒休眠中的 Mac。",
                probableCause: "启用电池网络唤醒会增加非预期唤醒概率。",
                recommendation: "可在「系统设置 → 电池 → 选项」关闭电池模式下的网络唤醒，或执行 `sudo pmset -b womp 0`。"
            ))
        }
        if settings.intValue(for: "tcpkeepalive", onBattery: true) == 1 &&
            anomalies.contains(where: { $0.category == .darkWakeStorm || $0.category == .sleepDrain }) {
            anomalies.append(DiagnosticAnomaly(
                severity: .info,
                category: .powerConfig,
                title: "电池模式下开启了 TCPKeepAlive",
                detail: "检测到睡眠掉电或暗唤醒偏多，且当前电池配置 `tcpkeepalive = 1`（休眠期间保持网络连接与「查找」在线）。",
                probableCause: "TCPKeepAlive 会每隔一段时间唤醒 Wi-Fi 维持心跳，在弱信号环境或部分路由器下容易导致明显掉电。",
                recommendation: "若排除进程卡死后仍掉电，可测试 `sudo pmset -b tcpkeepalive 0`（注意会降低合盖时的「查找我的 Mac」实时性）。"
            ))
        }

        // Rule 5: Battery Hardware Health Check
        if let health = battery.healthPercent {
            if health < 80 {
                anomalies.append(DiagnosticAnomaly(
                    severity: health < 70 ? .critical : .warning,
                    category: .batteryHealth,
                    title: "电池硬件最大容量已降至 \(String(format: "%.1f", health))%",
                    detail: "当前满充容量 \(battery.maxCapacityMAh ?? 0) mAh / 设计容量 \(battery.designCapacityMAh ?? 0) mAh，循环次数 \(battery.cycleCount ?? 0) 次。",
                    probableCause: "锂电池自然化学老化导致可用容量下降，续航缩短属于硬件正常衰减。",
                    recommendation: "若日常续航明显不足或出现意外关机，建议联系 Apple 官方或正规渠道更换电池。"
                ))
            }
        }

        // Sort anomalies by severity desc, then timestamp desc
        anomalies.sort { lhs, rhs in
            if lhs.severity != rhs.severity {
                return lhs.severity > rhs.severity
            }
            return (lhs.timestamp ?? .distantPast) > (rhs.timestamp ?? .distantPast)
        }

        return anomalies
    }

    // MARK: - Executive Verdict

    private func buildVerdict(
        battery: BatteryHardwareInfo,
        sessions: [TimelineSession],
        anomalies: [DiagnosticAnomaly]
    ) -> DiagnosticVerdict {
        let hardwareSummary: String
        if let health = battery.healthPercent {
            let cycleText = battery.cycleCount.map { "，循环 \($0) 次" } ?? ""
            let label = battery.systemHealthPercent != nil ? "系统最大容量" : "电芯实测容量比"
            let healthStr = health.rounded() == health ? String(format: "%.0f%%", health) : String(format: "%.1f%%", health)
            switch battery.healthStatus {
            case .healthy:
                hardwareSummary = "电池硬件健康（\(label) \(healthStr)\(cycleText)），电池本身没有损坏。"
            case .aging:
                hardwareSummary = "电池存在一定老化（\(label) \(healthStr)\(cycleText)），建议结合下方软件耗电一起判断。"
            case .serviceRecommended:
                hardwareSummary = "电池老化较明显（\(label) \(healthStr)\(cycleText)），建议考虑检修更换。"
            case .unknown:
                hardwareSummary = "暂未读取到完整电池硬件健康度。"
            }
        } else {
            hardwareSummary = "未读取到电池硬件健康度（可能为台式电脑或受权限限制）。"
        }

        let softwareAnomalies = anomalies.filter { $0.category != .batteryHealth && $0.category != .powerConfig }
        var allSuspects: [String] = []
        for a in softwareAnomalies {
            for p in a.suspectProcesses where !allSuspects.contains(p) {
                allSuspects.append(p)
            }
        }
        let rankedSuspects = rankSuspects(allSuspects, runawayProcesses: [])
        let topSuspect = rankedSuspects.first
        let criticalCount = anomalies.filter { $0.severity == .critical }.count
        let warningCount = anomalies.filter { $0.severity == .warning }.count

        let overallSeverity: AnomalySeverity
        let headline: String
        let sleepSummary: String

        if criticalCount > 0 {
            overallSeverity = .critical
            if rankedSuspects.count >= 2 {
                let pair = rankedSuspects.prefix(2).map { "「\($0)」" }.joined(separator: " / ")
                headline = "发现严重异常耗电：疑似 \(pair) 共同影响"
            } else if let suspect = topSuspect {
                headline = "发现严重异常耗电：头号嫌疑进程「\(suspect)」"
            } else {
                headline = "发现 \(criticalCount) 项严重休眠/耗电异常"
            }
            sleepSummary = "共检测到 \(softwareAnomalies.count) 项异常休眠或防休眠阻断事件，建议优先排查上述全部嫌疑进程。"
        } else if warningCount > 0 {
            overallSeverity = .warning
            if rankedSuspects.count >= 2 {
                let pair = rankedSuspects.prefix(2).map { "「\($0)」" }.joined(separator: " / ")
                headline = "检测到潜在耗电异常：请关注 \(pair)"
            } else if let suspect = topSuspect {
                headline = "检测到潜在耗电异常：请关注「\(suspect)」"
            } else {
                headline = "检测到 \(warningCount) 项值得关注的耗电警告"
            }
            sleepSummary = "休眠记录中存在偏高掉电或较长防休眠锁，建议按下方排查建议优化。"
        } else {
            overallSeverity = .info
            let sleepCount = sessions.filter { $0.kind == .sleep }.count
            headline = "电池与休眠状态整体正常"
            sleepSummary = sleepCount > 0
                ? "在分析窗口内共识别 \(sleepCount) 次休眠记录，未发现明显的软件阻止休眠或异常掉电。"
                : "当前分析窗口内未检测到严重异常耗电或阻止休眠项。"
        }

        return DiagnosticVerdict(
            overallSeverity: overallSeverity,
            headline: headline,
            hardwareSummary: hardwareSummary,
            sleepSummary: sleepSummary,
            topSuspect: topSuspect,
            topSuspects: rankedSuspects
        )
    }
}
