import Foundation

public struct RawSystemPowerData: Sendable {
    public var pmsetLog: String
    public var pmsetAssertions: String
    public var pmsetBatt: String
    public var pmsetCustom: String
    public var ioregBattery: String
    public var ioregClamshell: String
    public var spPowerData: String
    public var psSnapshot: String
    public var macOSVersion: String
    public var warnings: [String]

    public init(
        pmsetLog: String = "",
        pmsetAssertions: String = "",
        pmsetBatt: String = "",
        pmsetCustom: String = "",
        ioregBattery: String = "",
        ioregClamshell: String = "",
        spPowerData: String = "",
        psSnapshot: String = "",
        macOSVersion: String = ProcessInfo.processInfo.operatingSystemVersionString,
        warnings: [String] = []
    ) {
        self.pmsetLog = pmsetLog
        self.pmsetAssertions = pmsetAssertions
        self.pmsetBatt = pmsetBatt
        self.pmsetCustom = pmsetCustom
        self.ioregBattery = ioregBattery
        self.ioregClamshell = ioregClamshell
        self.spPowerData = spPowerData
        self.psSnapshot = psSnapshot
        self.macOSVersion = macOSVersion
        self.warnings = warnings
    }
}

public protocol PowerDataCollecting: Sendable {
    func collect() -> RawSystemPowerData
}

public struct SystemDataCollector: PowerDataCollecting {
    public init() {}

    public func collect() -> RawSystemPowerData {
        var warnings: [String] = []

        let logRes = runCommand("/usr/bin/pmset", arguments: ["-g", "log"], timeout: 15)
        if let err = logRes.warning { warnings.append("读取电源日志(pmset -g log)受限: \(err)") }

        let assertRes = runCommand("/usr/bin/pmset", arguments: ["-g", "assertions"], timeout: 5)
        if let err = assertRes.warning { warnings.append("读取电源阻止项(pmset -g assertions)受限: \(err)") }

        let battRes = runCommand("/usr/bin/pmset", arguments: ["-g", "batt"], timeout: 5)
        if let err = battRes.warning { warnings.append("读取实时电量(pmset -g batt)受限: \(err)") }

        let customRes = runCommand("/usr/bin/pmset", arguments: ["-g", "custom"], timeout: 5)
        if let err = customRes.warning { warnings.append("读取电源配置(pmset -g custom)受限: \(err)") }

        let ioregRes = runCommand("/usr/sbin/ioreg", arguments: ["-rn", "AppleSmartBattery"], timeout: 5)
        if let err = ioregRes.warning { warnings.append("读取电池硬件信息(ioreg)受限: \(err)") }

        let clamshellRes = runCommand("/usr/sbin/ioreg", arguments: ["-r", "-k", "AppleClamshellState", "-d", "4"], timeout: 3)
        let spRes = runCommand("/usr/sbin/system_profiler", arguments: ["SPPowerDataType"], timeout: 6)
        let psRes = runCommand("/bin/ps", arguments: ["-axo", "pid=,pcpu=,cputime=,rss=,comm="], timeout: 3)

        if logRes.output.contains("Error - no messages found") || logRes.output.contains("Internal failure") {
            warnings.append("系统未能返回 /var/log/powermanagement 电源日志（可能处于沙盒受限环境或无历史日志）。")
        }

        return RawSystemPowerData(
            pmsetLog: logRes.output,
            pmsetAssertions: assertRes.output,
            pmsetBatt: battRes.output,
            pmsetCustom: customRes.output,
            ioregBattery: ioregRes.output,
            ioregClamshell: clamshellRes.output,
            spPowerData: spRes.output,
            psSnapshot: psRes.output,
            macOSVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            warnings: warnings
        )
    }

    private struct CommandResult {
        let output: String
        let warning: String?
    }

    private func runCommand(_ executablePath: String, arguments: [String], timeout: TimeInterval) -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        // Drain stdout/stderr concurrently to avoid pipe buffer deadlocks on large pmset logs.
        final class DataBox: @unchecked Sendable {
            var data = Data()
        }
        let outBox = DataBox()
        let errBox = DataBox()
        let group = DispatchGroup()

        do {
            try process.run()
        } catch {
            return CommandResult(output: "", warning: error.localizedDescription)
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

        let waitResult = group.wait(timeout: .now() + timeout)
        if waitResult == .timedOut {
            process.terminate()
            return CommandResult(output: String(data: outBox.data, encoding: .utf8) ?? "", warning: "执行超时")
        }

        process.waitUntilExit()
        let stdoutText = String(data: outBox.data, encoding: .utf8) ?? ""
        let stderrText = (String(data: errBox.data, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        if process.terminationStatus != 0 && stdoutText.isEmpty {
            return CommandResult(output: "", warning: stderrText.isEmpty ? "退出码 \(process.terminationStatus)" : stderrText)
        }
        return CommandResult(output: stdoutText, warning: nil)
    }
}
