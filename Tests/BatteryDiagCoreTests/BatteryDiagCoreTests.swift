import XCTest
@testable import BatteryDiagCore

final class BatteryDiagCoreTests: XCTestCase {
    func testBatteryInfoParserAppleSiliconAndNegativeAmperage() {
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
        XCTAssertEqual(info.currentPercent, 74)
        XCTAssertEqual(info.cycleCount, 168)
        XCTAssertEqual(info.healthPercent ?? 0, 92.0, accuracy: 0.1)
        XCTAssertEqual(info.healthStatus, .healthy)
        XCTAssertEqual(info.amperageMA, -700)
        XCTAssertEqual(info.powerWatts ?? 0, -8.30, accuracy: 0.05)
        XCTAssertEqual(info.temperatureCelsius ?? 0, 30.4, accuracy: 0.1)
    }

    func testNotificationWidgetStuckScenarioEndToEnd() throws {
        let refNow = Date(timeIntervalSince1970: 1_796_976_000)
        let raw = SampleDataProvider.notificationWidgetStuckScenario(referenceNow: refNow)
        let report = DiagnosticEngine().analyze(raw: raw, windowHours: 48, now: refNow)

        XCTAssertEqual(report.battery.healthStatus, .healthy)
        XCTAssertEqual(report.verdict.overallSeverity, .critical)
        XCTAssertEqual(report.verdict.topSuspect, "NotificationCenter")
        XCTAssertTrue(report.anomalies.contains(where: { $0.category == .sleepBlocker && $0.suspectProcess == "NotificationCenter" }))
        XCTAssertTrue(ReportExporter.toMarkdown(report).contains("NotificationCenter"))
        XCTAssertNoThrow(try ReportExporter.toJSON(report))
    }
}
