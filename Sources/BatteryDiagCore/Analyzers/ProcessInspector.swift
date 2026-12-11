import Foundation

public struct LiveProcessMetrics: Codable, Sendable, Equatable, Identifiable {
    public var id: Int { pid }
    public var pid: Int
    public var processName: String
    public var executablePath: String
    public var appBundleName: String?
    public var isWidgetOrExtension: Bool
    public var isSystemProcess: Bool
    public var cpuPercent: Double
    public var cpuTimeSeconds: TimeInterval
    public var memoryMB: Double

    public init(
        pid: Int,
        processName: String,
        executablePath: String,
        appBundleName: String? = nil,
        isWidgetOrExtension: Bool = false,
        isSystemProcess: Bool = false,
        cpuPercent: Double,
        cpuTimeSeconds: TimeInterval,
        memoryMB: Double
    ) {
        self.pid = pid
        self.processName = processName
        self.executablePath = executablePath
        self.appBundleName = appBundleName
        self.isWidgetOrExtension = isWidgetOrExtension
        self.isSystemProcess = isSystemProcess
        self.cpuPercent = cpuPercent
        self.cpuTimeSeconds = cpuTimeSeconds
        self.memoryMB = memoryMB
    }

    public var sourceLabel: String {
        if let app = appBundleName {
            return isWidgetOrExtension ? "扩展/小组件：\(app)" : "应用：\(app)"
        }
        return isSystemProcess ? "系统服务" : "后台进程"
    }
}

public enum SampleDiagnosisKind: String, Codable, Sendable, Equatable {
    case uiLayoutSpin = "界面布局 / 渲染死循环"
    case audioProcessing = "音频通道持续占用"
    case networkActivity = "网络请求 / 长连接阻塞"
    case diskDatabaseIO = "磁盘 I/O / 数据库高频读写"
    case webScriptSpin = "网页脚本 / 渲染引擎高负载"
    case lockContention = "线程锁等待 / 疑似死锁"
    case cpuComputeLoop = "后台计算高负载 / 死循环"
    case idleWaiting = "主线程空闲（当前未卡死）"
    case unavailable = "无法采样（可能为受系统保护进程或已退出）"
}

public struct ProcessSampleAnalysis: Codable, Sendable, Equatable {
    public var pid: Int
    public var processName: String
    public var sampledAt: Date
    public var kind: SampleDiagnosisKind
    public var isAbnormal: Bool
    public var physicalFootprintMB: Double?
    public var mainThreadBusy: Bool
    public var summary: String
    public var recommendation: String
    public var hotFrames: [String]
    public var rawError: String?

    public init(
        pid: Int,
        processName: String,
        sampledAt: Date = Date(),
        kind: SampleDiagnosisKind,
        isAbnormal: Bool,
        physicalFootprintMB: Double? = nil,
        mainThreadBusy: Bool = false,
        summary: String,
        recommendation: String,
        hotFrames: [String] = [],
        rawError: String? = nil
    ) {
        self.pid = pid
        self.processName = processName
        self.sampledAt = sampledAt
        self.kind = kind
        self.isAbnormal = isAbnormal
        self.physicalFootprintMB = physicalFootprintMB
        self.mainThreadBusy = mainThreadBusy
        self.summary = summary
        self.recommendation = recommendation
        self.hotFrames = hotFrames
        self.rawError = rawError
    }
}

public enum ProcessInspector {
    /// Parses `ps -axo pid=,pcpu=,cputime=,rss=,comm=` output into structured metrics for every live process.
    public static func parseProcessList(_ psOutput: String) -> [LiveProcessMetrics] {
        guard !psOutput.isEmpty else { return [] }
        var list: [LiveProcessMetrics] = []

        for rawLine in psOutput.split(separator: "\n") {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            let parts = trimmed.split(maxSplits: 4, whereSeparator: { $0.isWhitespace })
            guard parts.count == 5,
                  let pid = Int(parts[0]),
                  let cpu = Double(parts[1]),
                  let rssKB = Double(parts[3]) else {
                continue
            }

            let cpuTimeSecs = parsePsCpuTime(String(parts[2]))
            let path = String(parts[4]).trimmingCharacters(in: .whitespaces)
            let name = (path as NSString).lastPathComponent
            guard !name.isEmpty else { continue }

            let memMB = (rssKB / 1024.0 * 10).rounded() / 10
            let isExt = path.contains(".appex/") || name.lowercased().contains("widget") || name.lowercased().contains("extension")
            let isSys = path.hasPrefix("/System/") || path.hasPrefix("/usr/") || path.hasPrefix("/sbin/")
            let bundleName = extractBundleName(from: path)

            list.append(LiveProcessMetrics(
                pid: pid,
                processName: name,
                executablePath: path,
                appBundleName: bundleName,
                isWidgetOrExtension: isExt,
                isSystemProcess: isSys,
                cpuPercent: cpu,
                cpuTimeSeconds: cpuTimeSecs,
                memoryMB: memMB
            ))
        }

        return list
    }

    /// Selects notable live energy consumers dynamically (works for ANY known or unknown process).
    public static func topEnergyProcesses(from all: [LiveProcessMetrics], limit: Int = 8) -> [LiveProcessMetrics] {
        let filtered = all.filter { p in
            // Ignore our own app & kernel_task idle noise
            let lower = p.processName.lowercased()
            if lower == "batterydiag" || lower == "battery-diag" || lower == "kernel_task" { return false }
            let isNotifOrWidget = lower.contains("notificationcenter") || lower.contains("chronod") || p.isWidgetOrExtension
            return p.cpuPercent >= 8.0
                || (isNotifOrWidget && (p.cpuPercent >= 5.0 || p.memoryMB >= 180.0))
                || p.cpuTimeSeconds >= 1800 // >= 30 min cumulative CPU time
        }

        return Array(filtered.sorted { lhs, rhs in
            let scoreL = lhs.cpuPercent * 10.0 + min(lhs.cpuTimeSeconds / 60.0, 200.0) + (lhs.memoryMB >= 300 ? 40 : 0)
            let scoreR = rhs.cpuPercent * 10.0 + min(rhs.cpuTimeSeconds / 60.0, 200.0) + (rhs.memoryMB >= 300 ? 40 : 0)
            return scoreL > scoreR
        }.prefix(limit))
    }

    /// Parses `cputime` strings such as `12:34.56`, `1:02:34`, or `0:05.12`.
    public static func parsePsCpuTime(_ text: String) -> TimeInterval {
        let parts = text.split(separator: ":")
        if parts.count == 2 {
            let mins = Double(parts[0]) ?? 0
            let secs = Double(parts[1]) ?? 0
            return mins * 60 + secs
        } else if parts.count == 3 {
            let hrs = Double(parts[0]) ?? 0
            let mins = Double(parts[1]) ?? 0
            let secs = Double(parts[2]) ?? 0
            return hrs * 3600 + mins * 60 + secs
        }
        return 0
    }

    private static func extractBundleName(from path: String) -> String? {
        let components = path.split(separator: "/")
        for comp in components.reversed() {
            let s = String(comp)
            if s.hasSuffix(".appex") {
                return String(s.dropLast(6))
            }
            if s.hasSuffix(".app") {
                return String(s.dropLast(4))
            }
        }
        return nil
    }
}

public enum ProcessSampler {
    /// Runs `/usr/bin/sample <pid> <durationSeconds> 5 -mayDie -file <tmp>` on demand
    /// and dynamically diagnoses the stack trace.
    /// Using 5ms sampling interval (instead of default 1ms) cuts symbolication time by ~5x
    /// while remaining fully accurate for detecting hangs, layout loops, audio/IO/lock blocks.
    public static func sampleAndAnalyze(pid: Int, processName: String, durationSeconds: Int = 1) -> ProcessSampleAnalysis {
        let tempPath = NSTemporaryDirectory() + "batterydiag_sample_\(pid)_\(UUID().uuidString).txt"
        defer { try? FileManager.default.removeItem(atPath: tempPath) }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        process.arguments = ["\(pid)", "\(max(1, durationSeconds))", "5", "-mayDie", "-file", tempPath]

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        final class Box: @unchecked Sendable { var data = Data() }
        let outBox = Box()
        let errBox = Box()
        let group = DispatchGroup()

        do {
            try process.run()
        } catch {
            return ProcessSampleAnalysis(
                pid: pid,
                processName: processName,
                kind: .unavailable,
                isAbnormal: false,
                summary: "无法启动系统采样工具：\(error.localizedDescription)",
                recommendation: "可检查「活动监视器」确认该进程是否仍在运行。",
                rawError: error.localizedDescription
            )
        }

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            outBox.data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            errBox.data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        // Allow generous time for macOS CoreSymbolication on large GUI apps (up to 20s)
        let wait = group.wait(timeout: .now() + TimeInterval(max(18, durationSeconds + 18)))
        if wait == .timedOut {
            process.terminate()
            return ProcessSampleAnalysis(
                pid: pid,
                processName: processName,
                kind: .unavailable,
                isAbnormal: false,
                summary: "符号化耗时过长已中止，该进程可能加载了大量动态库或处于不可中断内核态。",
                recommendation: "如该进程 CPU 持续异常偏高，可在活动监视器中查看或尝试重启该应用。"
            )
        }
        process.waitUntilExit()

        let fileText = (try? String(contentsOfFile: tempPath, encoding: .utf8)) ?? ""
        let stdoutText = String(data: outBox.data, encoding: .utf8) ?? ""
        let errText = (String(data: errBox.data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let sampleContent = fileText.contains("Call graph:") ? fileText : stdoutText

        if !sampleContent.contains("Call graph:") {
            let lowerErr = errText.lowercased()
            let friendlySummary: String
            let friendlyRec: String
            if lowerErr.contains("insufficient") || lowerErr.contains("permission") || lowerErr.contains("not permitted") || lowerErr.contains("root") || lowerErr.contains("cannot examine") || lowerErr.contains("privilege") {
                friendlySummary = "「\(processName)」属于系统特权/受保护进程（root 或 SIP 保护），普通权限下无法读取其内部调用栈。"
                friendlyRec = "这属于 macOS 正常安全限制；可结合该进程的实时 CPU/内存与防休眠声明判断，或使用 `sudo sample \(pid) 1` 查看。"
            } else if lowerErr.contains("no process") || lowerErr.contains("does not exist") {
                friendlySummary = "进程「\(processName)」(PID \(pid)) 已经退出，无需再采样。"
                friendlyRec = "点击右上角「刷新」更新最新进程列表。"
            } else {
                friendlySummary = "未能获取进程调用栈：\(errText.isEmpty ? "目标进程受系统保护或已退出" : errText)"
                friendlyRec = "可结合上方实时 CPU%、累计耗时与防休眠声明进行排查。"
            }

            return ProcessSampleAnalysis(
                pid: pid,
                processName: processName,
                kind: .unavailable,
                isAbnormal: false,
                summary: friendlySummary,
                recommendation: friendlyRec,
                rawError: errText
            )
        }

        return analyzeSampleOutput(sampleContent, pid: pid, processName: processName)
    }

    /// Dynamically parses any `/usr/bin/sample` text output to identify hangs, layout loops, I/O, audio, or normal idle.
    public static func analyzeSampleOutput(_ sampleText: String, pid: Int, processName: String) -> ProcessSampleAnalysis {
        // 1. Parse Physical footprint (e.g. "Physical footprint:         484.5M" or "1.2G")
        let footprintMB = parsePhysicalFootprintMB(sampleText)

        // 2. Isolate main thread call graph section (up to the next Thread_ or "Total number in stack")
        var mainThreadLines: [String] = []
        var inMainThread = false
        for rawLine in sampleText.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine)
            if line.contains("com.apple.main-thread") {
                inMainThread = true
                continue
            }
            if inMainThread {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty || trimmed.hasPrefix("Total number in stack") || (trimmed.contains("Thread_") && !trimmed.hasPrefix("+") && !trimmed.hasPrefix("!") && !trimmed.hasPrefix(":")) {
                    break
                }
                mainThreadLines.append(line)
            }
        }

        let mainText = mainThreadLines.joined(separator: "\n")
        let fullSearchText = mainText.isEmpty ? sampleText : mainText
        let lower = fullSearchText.lowercased()

        // 3. Determine if main thread is calmly sleeping/idle in kernel wait vs actively burning CPU
        let idleWaitMarkers = ["mach_msg2_trap", "mach_msg_trap", "__psynch_cvwait", "kevent_id", "kevent_qos", "__semwait_signal", "__select"]
        let isMainIdle = idleWaitMarkers.contains { marker in
            // Only consider idle if the deepest main-thread lines sit inside a kernel wait trap
            mainThreadLines.suffix(12).contains(where: { $0.contains(marker) })
        }
        let mainThreadBusy = !mainThreadLines.isEmpty && !isMainIdle

        // 4. Extract top human-readable hot frames (most informative framework frames)
        let hotFrames = extractKeyFrames(from: mainThreadLines)

        // 5. Dynamic pattern classification (works for ANY process!)
        let kind: SampleDiagnosisKind
        let isAbnormal: Bool
        let summary: String
        let recommendation: String

        let footprintText = footprintMB.map { String(format: "（物理内存 %.1f MB）", $0) } ?? ""

        if mainThreadBusy && (lower.contains("nshostingview") || lower.contains("viewgraph") || lower.contains("focusbridge") || lower.contains("ca::transaction") || lower.contains("layoutsubtreeifneeded") || lower.contains("quartzcore") || lower.contains("swiftuicore")) {
            kind = .uiLayoutSpin
            isAbnormal = true
            summary = "检测到「\(processName)」主线程陷入界面布局/渲染死循环\(footprintText)，采样期间主线程持续满载未进入空闲等待，这是导致发热与不休眠掉电的直接根源。"
            recommendation = processName.lowercased().contains("notificationcenter")
                ? "立即执行 `killall NotificationCenter` 重启通知中心；同时排查并移除近期异常的桌面/通知中心小组件。"
                : "建议立即重启或强制退出「\(processName)」（`killall \(processName)`），并检查该应用是否有卡死的窗口或插件。"
        } else if mainThreadBusy && (lower.contains("coreaudio") || lower.contains("audiotoolbox") || lower.contains("audiohal") || lower.contains("avfoundation")) {
            kind = .audioProcessing
            isAbnormal = true
            summary = "检测到「\(processName)」持续占用音频处理管线\(footprintText)，音频流未释放会导致系统阻止进入休眠。"
            recommendation = "检查并关闭正在播放或挂起的音视频/会议标签页，必要时退出「\(processName)」。"
        } else if mainThreadBusy && (lower.contains("javascriptcore") || lower.contains("webcore") || lower.contains("blink") || lower.contains("v8::")) {
            kind = .webScriptSpin
            isAbnormal = true
            summary = "检测到「\(processName)」的网页/脚本渲染引擎处于高负载死循环\(footprintText)，会持续耗电并阻碍休眠。"
            recommendation = "检查该应用或浏览器内占用最高的标签页并关闭，或重启「\(processName)」。"
        } else if mainThreadBusy && (lower.contains("cfnetwork") || lower.contains("nsurlsession") || lower.contains("boringssl") || lower.contains("nw_connection")) {
            kind = .networkActivity
            isAbnormal = true
            summary = "检测到「\(processName)」主线程持续进行高频网络通信或连接重试\(footprintText)。"
            recommendation = "检查该应用的同步/下载/远程连接任务是否卡住，不用时可完全退出。"
        } else if mainThreadBusy && (lower.contains("sqlite") || lower.contains("coredata") || lower.contains("mdimporter") || lower.contains("fsgetpath") || lower.contains("pread")) {
            kind = .diskDatabaseIO
            isAbnormal = true
            summary = "检测到「\(processName)」正在频繁执行磁盘/数据库读写\(footprintText)，可能正在重建索引或卡在损坏缓存上。"
            recommendation = "若持续超过 30 分钟仍未结束，建议重启「\(processName)」或排查其缓存/索引目录。"
        } else if mainThreadBusy && (lower.contains("os_unfair_lock") || lower.contains("pthread_mutex_lock") || lower.contains("semaphore_wait")) {
            kind = .lockContention
            isAbnormal = true
            summary = "检测到「\(processName)」主线程卡在锁等待状态\(footprintText)，疑似发生线程死锁或资源争用。"
            recommendation = "建议强制退出并重新打开「\(processName)」。"
        } else if mainThreadBusy {
            kind = .cpuComputeLoop
            isAbnormal = true
            summary = "检测到「\(processName)」主线程采样全程忙等未休眠\(footprintText)，存在后台高负载或异常循环。"
            recommendation = "如当前未使用该功能，建议退出「\(processName)」观察耗电是否立刻恢复正常。"
        } else if let mem = footprintMB, mem >= 300 && processName.lowercased().contains("notificationcenter") {
            kind = .uiLayoutSpin
            isAbnormal = true
            summary = "虽然采样瞬间主线程处于等待，但「\(processName)」物理内存已异常膨胀至 \(String(format: "%.1f", mem)) MB（正常仅 30～80 MB），极可能存在小组件内存泄漏或间歇卡死。"
            recommendation = "建议执行 `killall NotificationCenter` 释放异常内存，并排查桌面小组件。"
        } else {
            kind = .idleWaiting
            isAbnormal = false
            summary = "采样期间「\(processName)」主线程处于正常空闲等待状态\(footprintText)，当前时刻未出现主线程死循环卡死。"
            recommendation = "若它仍持有防休眠锁，说明是程序逻辑主动阻止休眠（例如保持在线或后台任务），不用时可退出该软件。"
        }

        return ProcessSampleAnalysis(
            pid: pid,
            processName: processName,
            kind: kind,
            isAbnormal: isAbnormal,
            physicalFootprintMB: footprintMB,
            mainThreadBusy: mainThreadBusy,
            summary: summary,
            recommendation: recommendation,
            hotFrames: hotFrames
        )
    }

    private static func parsePhysicalFootprintMB(_ text: String) -> Double? {
        guard let regex = try? NSRegularExpression(pattern: #"Physical footprint:\s*([0-9.]+)\s*([KMG])"#) else {
            return nil
        }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges >= 3,
              let valR = Range(match.range(at: 1), in: text),
              let unitR = Range(match.range(at: 2), in: text),
              let val = Double(text[valR]) else {
            return nil
        }
        switch text[unitR] {
        case "G": return (val * 1024.0 * 10).rounded() / 10
        case "K": return (val / 1024.0 * 10).rounded() / 10
        default: return (val * 10).rounded() / 10
        }
    }

    private static func extractKeyFrames(from lines: [String]) -> [String] {
        var frames: [String] = []
        let interestingTokens = ["(in SwiftUI)", "(in SwiftUICore)", "(in AppKit)", "(in QuartzCore)", "(in CoreAudio)", "(in CFNetwork)", "(in WebCore)", "(in JavaScriptCore)", "(in libsqlite3"]
        for line in lines {
            if interestingTokens.contains(where: { line.contains($0) }) {
                // Strip tree drawing prefix (+ ! : |) and leading sample count
                let cleaned = line.replacingOccurrences(of: #"^[\s+!:|]+\d+\s+"#, with: "", options: .regularExpression)
                    .replacingOccurrences(of: #"\s+\[0x[0-9a-fA-F,]+\].*$"#, with: "", options: .regularExpression)
                    .trimmingCharacters(in: .whitespaces)
                if !cleaned.isEmpty && !cleaned.hasPrefix("???") && !cleaned.hasPrefix("<deduplicated") && !frames.contains(cleaned) {
                    frames.append(cleaned)
                }
            }
        }
        // Return the deepest (most specific) 4 frames
        return Array(frames.suffix(4))
    }
}
