import Foundation
import BatteryDiagCore

private var passed = 0
private var failed = 0

private func check(_ condition: Bool, _ message: String, file: String = #fileID, line: Int = #line) {
    if condition {
        passed += 1
    } else {
        failed += 1
        fputs("FAIL [\(file):\(line)] \(message)\n", stderr)
    }
}

private func runTest(_ name: String, _ block: () throws -> Void) {
    let beforeFail = failed
    do {
        try block()
    } catch {
        failed += 1
        fputs("ERROR [\(name)]: \(error)\n", stderr)
    }
    let status = (failed == beforeFail) ? "PASS" : "FAIL"
    print("[\(status)] \(name)")
}

// 1. BatteryInfoParser
runTest("Apple Silicon battery info & signed 64-bit negative amperage") {
    let ioreg = """
    +-o AppleSmartBattery  <class AppleSmartBattery, id 0x10000038f>
      {
        "CycleCount" = 168
        "DesignCapacity" = 5103
        "AppleRawMaxCapacity" = 4695
        "MaxCapacity" = 100
        "CurrentCapacity" = 74
        "AppleRawCurrentCapacity" = 3474
        "IsCharging" = No
        "ExternalConnected" = No
        "FullyCharged" = No
        "Voltage" = 11850
        "InstantAmperage" = 18446744073709550916
        "Temperature" = 3040
        "TimeRemaining" = 318
        "AdapterDetails" = {"Watts"=67}
      }
    """
    let batt = """
    Now drawing from 'Battery Power'
     -InternalBattery-0 (id=12345678)\t74%; discharging; 5:18 remaining present: true
    """

    let info = BatteryInfoParser.parse(ioregOutput: ioreg, pmsetBattOutput: batt)
    check(info.currentPercent == 74, "currentPercent == 74")
    check(info.cycleCount == 168, "cycleCount == 168")
    check(info.designCapacityMAh == 5103, "designCapacityMAh == 5103")
    check(info.maxCapacityMAh == 4695, "maxCapacityMAh == 4695")
    check(abs((info.healthPercent ?? 0) - 92.0) < 0.1, "healthPercent ~= 92.0")
    check(info.healthStatus == .healthy, "healthStatus == .healthy")
    check(info.powerSource == .battery, "powerSource == .battery")
    check(info.chargingState == .discharging, "chargingState == .discharging")
    check(info.amperageMA == -700, "amperageMA == -700")
    check(abs((info.powerWatts ?? 0) - (-8.30)) < 0.05, "powerWatts ~= -8.30")
    check(abs((info.temperatureCelsius ?? 0) - 30.4) < 0.1, "temperatureCelsius ~= 30.4")
    check(info.adapterWatts == 67, "adapterWatts == 67")
}

// 2. AssertionsParser
runTest("Assertions parser extracts process and kernel assertions") {
    let input = """
    2026-12-11 16:00:00 +0800
    Assertion status system-wide:
       BackgroundTask                 1
       PreventUserIdleSystemSleep     1
       UserIsActive                   1
    Listed by owning process:
       pid 512(NotificationCenter): [0x0000123400018a12] 06:32:14 PreventUserIdleSystemSleep named: "com.apple.notificationcenter.widget.update"
       Details: Widget refresh stuck
       pid 145(WindowServer): [0x0000abcd00090001] 00:12:03 UserIsActive named: "com.apple.iohideventsystem.queue.tickle"
    Kernel Assertions: 0x104=USB,MAGICWAKE
       id=501  level=255 0x4=USB creat=2026/12/11 10:00 description=com.apple.usb.externaldevice owner=IOUSBHostDevice
    """

    let snap = AssertionsParser.parse(input)
    check(snap.timestamp != nil, "timestamp parsed")
    check(snap.systemWideFlags["PreventUserIdleSystemSleep"] == 1, "systemWideFlags parsed")
    check(snap.processAssertions.count == 2, "2 process assertions")
    let first = snap.processAssertions[0]
    check(first.pid == 512, "pid == 512")
    check(first.processName == "NotificationCenter", "processName == NotificationCenter")
    check(abs(first.durationSeconds - Double(6 * 3600 + 32 * 60 + 14)) < 1, "durationSeconds accurate")
    check(first.blocksSystemSleep, "blocksSystemSleep == true")
    check(first.details == "Details: Widget refresh stuck", "details captured")
    check(snap.kernelAssertions.count == 1, "1 kernel assertion")
    check(snap.kernelAssertions[0].type == "USB", "kernel type == USB")
}

// 3. PowerSettingsParser
runTest("Power settings parser separates Battery and AC") {
    let input = """
    Battery Power:
     powernap             1
     tcpkeepalive         1
     womp                 0
    AC Power:
     powernap             1
     womp                 1
    """
    let settings = PowerSettingsParser.parse(input)
    check(settings.intValue(for: "powernap", onBattery: true) == 1, "battery powernap == 1")
    check(settings.intValue(for: "womp", onBattery: true) == 0, "battery womp == 0")
    check(settings.intValue(for: "womp", onBattery: false) == 1, "ac womp == 1")
}

// 4. Notification widget stuck scenario end-to-end
runTest("Notification widget stuck scenario end-to-end") {
    let refNow = Date(timeIntervalSince1970: 1_796_976_000)
    let raw = SampleDataProvider.notificationWidgetStuckScenario(referenceNow: refNow)
    let report = DiagnosticEngine().analyze(raw: raw, windowHours: 48, now: refNow)

    check(report.battery.healthStatus == .healthy, "hardware healthy")
    check(report.verdict.hardwareSummary.contains("电池本身没有损坏"), "hardware verdict clarifies battery not broken")
    check(report.verdict.overallSeverity == .critical, "overallSeverity == .critical")
    check(report.verdict.topSuspect == "NotificationCenter", "topSuspect == NotificationCenter")

    let blockerAnomalies = report.anomalies.filter { $0.category == .sleepBlocker }
    check(!blockerAnomalies.isEmpty, "sleepBlocker anomaly exists")
    check(blockerAnomalies.contains(where: { $0.suspectProcess == "NotificationCenter" }), "suspect is NotificationCenter")
    check(blockerAnomalies.contains(where: { $0.probableCause.contains("小组件") }), "cause mentions widget")
    check(report.sessions.contains(where: { $0.kind == .charging }), "charging session exists")
    check(report.sessions.contains(where: { $0.kind == .sleep }), "sleep session exists")
    check(report.sessions.contains(where: { $0.kind == .sleepPrevented && $0.isAnomalous }), "sleepPrevented flagged")

    let md = ReportExporter.toMarkdown(report)
    check(md.contains("NotificationCenter"), "markdown contains NotificationCenter")
    let json = try ReportExporter.toJSON(report)
    check(json.contains("NotificationCenter"), "json contains NotificationCenter")
}

// 5. DarkWake storm & sleep drain
runTest("DarkWake storm and sleep drain detection") {
    let refNow = Date(timeIntervalSince1970: 1_796_976_000)
    let fmt = DateFormatter()
    fmt.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
    fmt.locale = Locale(identifier: "en_US_POSIX")
    fmt.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
    func ts(_ hoursAgo: Double) -> String { fmt.string(from: refNow.addingTimeInterval(-hoursAgo * 3600)) }

    var logLines = [
        "\(ts(4.0)) Sleep               \tEntering Sleep state due to 'Clamshell Sleep':TCPKeepAlive=active Using Batt (Charge:90%) 14400 secs"
    ]
    for i in 1...16 {
        let h = 4.0 - Double(i) * 0.22
        let pct = 90 - i
        logLines.append("\(ts(h)) DarkWake            \tDarkWake from Deep Idle [CDNP] : due to ARPT/Network Using BATT (Charge:\(pct)%) 30 secs")
        logLines.append("\(ts(h - 0.01)) Sleep               \tEntering Sleep state due to 'Maintenance Sleep':TCPKeepAlive=active Using Batt (Charge:\(pct)%) 600 secs")
    }
    logLines.append("\(ts(0.2)) Wake                \tWake from Deep Idle [CDNVA] : due to EC.LidOpen/Lid Open Using BATT (Charge:62%)")

    let raw = RawSystemPowerData(
        pmsetLog: logLines.joined(separator: "\n"),
        pmsetAssertions: "",
        pmsetBatt: "Now drawing from 'Battery Power'\n -InternalBattery-0 (id=1)\t62%; discharging; 4:00 remaining present: true",
        pmsetCustom: "Battery Power:\n tcpkeepalive 1\n",
        ioregBattery: "\"CycleCount\" = 90\n\"DesignCapacity\" = 5000\n\"AppleRawMaxCapacity\" = 4800\n\"MaxCapacity\" = 100\n\"CurrentCapacity\" = 62\n\"ExternalConnected\" = No\n\"IsCharging\" = No\n"
    )

    let report = DiagnosticEngine().analyze(raw: raw, windowHours: 24, now: refNow)
    check(report.anomalies.contains(where: { $0.category == .sleepDrain && $0.severity == .critical }), "critical sleepDrain detected")
    check(report.anomalies.contains(where: { $0.category == .darkWakeStorm }), "darkWakeStorm detected")
    check(report.anomalies.contains(where: { $0.category == .powerConfig && $0.title.contains("TCPKeepAlive") }), "TCPKeepAlive hint added")
}

// 6. Healthy overnight sleep
runTest("Healthy overnight sleep produces no warnings") {
    let refNow = Date(timeIntervalSince1970: 1_796_976_000)
    let fmt = DateFormatter()
    fmt.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
    fmt.locale = Locale(identifier: "en_US_POSIX")
    fmt.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
    func ts(_ hoursAgo: Double) -> String { fmt.string(from: refNow.addingTimeInterval(-hoursAgo * 3600)) }

    let log = """
    \(ts(9.0)) Sleep               \tEntering Sleep state due to 'Clamshell Sleep':TCPKeepAlive=active Using Batt (Charge:88%) 28800 secs
    \(ts(1.0)) Wake                \tWake from Deep Idle [CDNVA] : due to EC.LidOpen/Lid Open Using BATT (Charge:86%)
    """

    let raw = RawSystemPowerData(
        pmsetLog: log,
        pmsetAssertions: "No assertions.",
        pmsetBatt: "Now drawing from 'Battery Power'\n -InternalBattery-0 (id=1)\t86%; discharging; 10:00 remaining present: true",
        pmsetCustom: "Battery Power:\n powernap 0\n womp 0\n tcpkeepalive 1\n",
        ioregBattery: "\"CycleCount\" = 45\n\"DesignCapacity\" = 5100\n\"AppleRawMaxCapacity\" = 5020\n\"MaxCapacity\" = 100\n\"CurrentCapacity\" = 86\n\"ExternalConnected\" = No\n\"IsCharging\" = No\n"
    )

    let report = DiagnosticEngine().analyze(raw: raw, windowHours: 24, now: refNow)
    check(report.verdict.overallSeverity == .info, "overallSeverity == .info")
    check(report.anomalies.isEmpty, "anomalies is empty")
}

// 7. system_profiler official health vs raw ioreg capacity ratio & clamshell state
runTest("system_profiler official health (100%) vs raw cell ratio (97.1%) & UURemote") {
    let spPower = """
    Power:
      Battery Information:
        Health Information:
          Cycle Count: 57
          Condition: Normal
          Maximum Capacity: 100%
    """
    let ioreg = """
    "CycleCount" = 57
    "DesignCapacity" = 5103
    "AppleRawMaxCapacity" = 4955
    "NominalChargeCapacity" = 4980
    "CurrentCapacity" = 69
    "MaxCapacity" = 100
    """
    let clamshell = """
    |   "AppleClamshellState" = No
    """
    let info = BatteryInfoParser.parse(ioregOutput: ioreg, pmsetBattOutput: "", spPowerDataOutput: spPower, ioregClamshellOutput: clamshell)
    check(info.cycleCount == 57, "cycleCount == 57")
    check(abs((info.systemHealthPercent ?? 0) - 100.0) < 0.1, "systemHealthPercent == 100")
    check(abs((info.rawCapacityHealthPercent ?? 0) - 97.1) < 0.1, "rawCapacityHealthPercent == 97.1")
    check(abs((info.healthPercent ?? 0) - 100.0) < 0.1, "primary healthPercent prefers official 100%")
    check(info.isClamshellClosedNow == false, "AppleClamshellState == No -> open")
    check(info.healthStatus == .healthy, "healthStatus == .healthy")

    let explain = ProcessKnowledgeBase.explainProcess("UURemote")
    check(explain.categoryTitle.contains("远程桌面"), "UURemote identified as remote desktop")
}

// 8. Regression: Clamshell sleep with 15-min DarkWake + Wake Requests coalesces into ONE clean healthy session
runTest("Clamshell sleep with Wake Requests & 15-min DarkWakes coalesces into one healthy block") {
    let refNow = Date(timeIntervalSince1970: 1_796_976_000)
    let fmt = DateFormatter()
    fmt.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
    fmt.locale = Locale(identifier: "en_US_POSIX")
    fmt.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
    func ts(_ hoursAgo: Double) -> String { fmt.string(from: refNow.addingTimeInterval(-hoursAgo * 3600)) }

    var lines: [String] = [
        "\(ts(7.0)) Sleep               \tEntering Sleep state due to 'Clamshell Sleep':TCPKeepAlive=active Using Batt (Charge:86%) 900 secs",
        "\(ts(6.999)) Wake Requests       \t[process=powerd request=TCPKeepAlive deltaSecs=900 wakeAt=2026-12-11 02:26:00]"
    ]
    // 20 periodic 15-min Apple Silicon DarkWake + Maintenance Sleep + Wake Requests cycles with only 1% total drop
    for i in 1...20 {
        let h = 7.0 - Double(i) * 0.25
        let pct = i < 15 ? 86 : 85
        lines.append("\(ts(h)) DarkWake            \tDarkWake from Deep Idle [CDNP] : due to SMC.OutboxNotEmpty wifibt/ Using BATT (Charge:\(pct)%) 20 secs")
        lines.append("\(ts(h - 0.006)) Sleep               \tEntering Sleep state due to 'Maintenance Sleep':TCPKeepAlive=active Using Batt (Charge:\(pct)%) 880 secs")
        lines.append("\(ts(h - 0.007)) Wake Requests       \t[process=powerd request=TCPKeepAlive deltaSecs=880]")
    }
    lines.append("\(ts(1.5)) Wake                \tWake from Deep Idle [CDNVA] : due to EC.LidOpen/Lid Open Using BATT (Charge:85%)")

    let raw = RawSystemPowerData(
        pmsetLog: lines.joined(separator: "\n"),
        pmsetAssertions: """
        \(ts(0.0))
        Listed by owning process:
           pid 999(UURemote): [0x0001] 10:00:00 PreventUserIdleSystemSleep named: "remote"
        """,
        pmsetBatt: "Now drawing from 'Battery Power'\n -InternalBattery-0 (id=1)\t85%; discharging; 10:00 remaining present: true",
        pmsetCustom: "Battery Power:\n powernap 0\n womp 0\n tcpkeepalive 1\n",
        ioregBattery: "\"CycleCount\" = 57\n\"CurrentCapacity\" = 85\n\"MaxCapacity\" = 100\n",
        spPowerData: "Maximum Capacity: 98%\nCondition: Normal\nCycle Count: 57\n"
    )

    let report = DiagnosticEngine().analyze(raw: raw, windowHours: 24, now: refNow)
    let sleepSessions = report.sessions.filter { $0.kind == .sleep }
    check(sleepSessions.count == 1, "All 20 periodic cycles coalesced into 1 sleep session (got \(sleepSessions.count))")
    if let s = sleepSessions.first {
        check(s.isClamshell == true, "Detected as Clamshell sleep (合盖休眠)")
        check(s.displayTitle == "合盖休眠", "displayTitle == 合盖休眠")
        check(s.startTrigger == "合盖进入休眠", "startTrigger == 合盖进入休眠")
        check(s.endTrigger == "开盖唤醒", "endTrigger == 开盖唤醒")
        check(s.isAnomalous == false, "Low-drain healthy sleep NOT marked anomalous")
        check(s.sleepBlockers.isEmpty, "Healthy 1%-drop sleep NOT polluted with red blocker pills")
        check(s.darkWakeCount == 20, "DarkWake count preserved in details (20)")
    }
    // Verify Wake Requests did NOT create any phantom activeOnBattery sessions during sleep!
    let phantomActive = report.sessions.filter { $0.kind == .activeOnBattery && $0.start < refNow.addingTimeInterval(-1.6 * 3600) }
    check(phantomActive.isEmpty, "No phantom activeOnBattery sessions created by Wake Requests")
}

// 9. Multi-suspect co-occurrence (NotificationCenter widget spin + UURemote) & live ps runaway detection
runTest("Multi-suspect ranking preserves both NotificationCenter & UURemote + detects live runaway NotificationCenter") {
    let refNow = Date(timeIntervalSince1970: 1_796_976_000)
    let fmt = DateFormatter()
    fmt.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
    fmt.locale = Locale(identifier: "en_US_POSIX")
    fmt.timeZone = TimeZone(secondsFromGMT: 8 * 3600)
    func ts(_ hoursAgo: Double) -> String { fmt.string(from: refNow.addingTimeInterval(-hoursAgo * 3600)) }

    let log = """
    \(ts(7.0)) Assertions           \tPID 200(UURemote) Created PreventUserIdleSystemSleep "remote keepalive" 00:00:00  id:0x1 [System: PrevIdle]
    \(ts(6.9)) Assertions           \tPID 774(NotificationCenter) Created PreventUserIdleSystemSleep "widget layout" 00:00:00  id:0x2 [System: PrevIdle]
    \(ts(6.8)) Assertions           \tSummary- [System: PrevIdle] Using Batt(Charge: 84)
    \(ts(3.5)) Assertions           \tSummary- [System: PrevIdle] Using Batt(Charge: 42)
    \(ts(0.2)) Assertions           \tSummary- [System: PrevIdle] Using Batt(Charge: 1)
    \(ts(0.1)) Assertions           \tPID 774(NotificationCenter) Released PreventUserIdleSystemSleep "widget layout" 06:48:00  id:0x2 [System: PrevIdle]
    \(ts(0.1)) Assertions           \tPID 200(UURemote) Released PreventUserIdleSystemSleep "remote keepalive" 06:54:00  id:0x1 [System: DeclUser]
    """

    // Mirrors real /Users/win_z/Desktop/NotificationCenter_sample.txt: pid 774, 99.2% CPU, 1:12:05 cputime, 496128 KB (~484.5 MB)
    let psOutput = """
      774  99.2  1:12:05 496128 /System/Library/CoreServices/NotificationCenter.app/Contents/MacOS/NotificationCenter
      200   1.2  0:03:10  42000 /Applications/UURemote.app/Contents/MacOS/UURemote
      888  82.5  0:45:12 180000 /Applications/SomeBrandNewApp.app/Contents/MacOS/UnknownSyncHelper
    """

    let raw = RawSystemPowerData(
        pmsetLog: log,
        pmsetAssertions: "No assertions.",
        pmsetBatt: "Now drawing from 'Battery Power'\n -InternalBattery-0 (id=1)\t1%; discharging; 0:05 remaining present: true",
        pmsetCustom: "",
        ioregBattery: "\"CycleCount\" = 57\n\"CurrentCapacity\" = 1\n\"MaxCapacity\" = 100\n",
        spPowerData: "Maximum Capacity: 100%\nCondition: Normal\nCycle Count: 57\n",
        psSnapshot: psOutput
    )

    let report = DiagnosticEngine().analyze(raw: raw, windowHours: 24, now: refNow)
    check(report.verdict.topSuspects.contains("NotificationCenter"), "topSuspects contains NotificationCenter")
    check(report.verdict.topSuspects.contains("UURemote"), "topSuspects contains UURemote")
    check(report.verdict.headline.contains("NotificationCenter") && report.verdict.headline.contains("UURemote"), "headline surfaces BOTH NotificationCenter and UURemote")

    let blockedSession = report.sessions.first(where: { $0.kind == .sleepPrevented })
    check(blockedSession != nil, "sleepPrevented session detected")
    check(blockedSession?.sleepBlockers.first == "NotificationCenter", "NotificationCenter ranked first due to runaway/widget hang")
    check(blockedSession?.sleepBlockers.contains("UURemote") == true, "UURemote also retained in session blockers")
    check(report.anomalies.contains(where: { $0.title.contains("实时检测到进程异常卡死") && $0.suspectProcess == "NotificationCenter" }), "Live runaway NotificationCenter detected via ps")
    check(report.anomalies.contains(where: { $0.suspectProcess == "UnknownSyncHelper" && $0.probableCause.contains("SomeBrandNewApp") }), "Unknown third-party runaway process dynamically attributed via app bundle path")
    check(report.topEnergyProcesses.count >= 2, "topEnergyProcesses populated dynamically")
}

// 10. ProcessSampler dynamic stack-trace analysis (real NotificationCenter SwiftUI spin vs normal idle)
runTest("ProcessSampler dynamically diagnoses SwiftUI layout spin & normal idle stack traces") {
    let realSpinSample = """
    Process:         NotificationCenter [774]
    Physical footprint:         484.5M
    Call graph:
        3891 Thread_7264   DispatchQueue_1: com.apple.main-thread  (serial)
        + 3891 start  (in dyld) + 6688
        +   3891 NSApplicationMain  (in AppKit) + 880
        +     3891 CA::Transaction::commit()  (in QuartzCore) + 324
        +       3891 NSHostingView.layout()  (in SwiftUI) + 436
        +         3891 ViewGraphRootValueUpdater.render(interval:updateDisplayList:targetTimestamp:)  (in SwiftUICore) + 608
        +           3891 FocusBridge.invalidateKeyViewLoop()  (in SwiftUI) + 220
    Total number in stack (recursive counted multiple, when >=5):
    """

    let spinAnalysis = ProcessSampler.analyzeSampleOutput(realSpinSample, pid: 774, processName: "NotificationCenter")
    check(spinAnalysis.kind == .uiLayoutSpin, "Detected uiLayoutSpin")
    check(spinAnalysis.isAbnormal == true, "Flagged abnormal")
    check(spinAnalysis.mainThreadBusy == true, "mainThreadBusy == true")
    check(abs((spinAnalysis.physicalFootprintMB ?? 0) - 484.5) < 0.1, "Parsed 484.5 MB physical footprint")
    check(!spinAnalysis.hotFrames.isEmpty, "Extracted hot SwiftUI frames")

    let idleSample = """
    Process:         UURemote [200]
    Physical footprint:         42.1M
    Call graph:
        2000 Thread_100   DispatchQueue_1: com.apple.main-thread  (serial)
        + 2000 start  (in dyld) + 6688
        +   2000 CFRunLoopRunSpecific  (in CoreFoundation) + 488
        +     2000 mach_msg2_trap  (in libsystem_kernel.dylib) + 8
    Total number in stack:
    """
    let idleAnalysis = ProcessSampler.analyzeSampleOutput(idleSample, pid: 200, processName: "UURemote")
    check(idleAnalysis.kind == .idleWaiting, "Normal waiting process classified as idleWaiting")
    check(idleAnalysis.isAbnormal == false, "Idle process not flagged as spinning")
    check(idleAnalysis.mainThreadBusy == false, "mainThreadBusy == false")
}

// 11. Live end-to-end ProcessSampler execution against a real child process (verifies -file output & no timeout!)
runTest("Live ProcessSampler runs against real process without timeout") {
    let child = Process()
    child.executableURL = URL(fileURLWithPath: "/bin/sleep")
    child.arguments = ["10"]
    try child.run()
    defer { child.terminate() }

    let start = Date()
    let result = ProcessSampler.sampleAndAnalyze(pid: Int(child.processIdentifier), processName: "sleep", durationSeconds: 1)
    let elapsed = Date().timeIntervalSince(start)
    check(result.kind != .unavailable, "Live sample succeeded (got \(result.kind.rawValue): \(result.summary))")
    check(result.isAbnormal == false, "Idle sleep process is not flagged abnormal")
    check(elapsed < 10.0, "Completed rapidly without timing out (\(String(format: "%.2f", elapsed))s)")
}

print("\nSummary: \(passed) checks passed, \(failed) failed.")
exit(failed == 0 ? 0 : 1)
