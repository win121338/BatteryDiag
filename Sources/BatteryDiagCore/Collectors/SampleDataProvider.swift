import Foundation

public enum SampleDataProvider {
    /// Generates realistic macOS power logs simulating a healthy battery that suffered overnight drain
    /// due to a stuck NotificationCenter widget preventing sleep.
    public static func notificationWidgetStuckScenario(referenceNow: Date = Date()) -> RawSystemPowerData {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.timeZone = TimeZone(secondsFromGMT: 8 * 3600)

        func ts(_ hoursAgo: Double) -> String {
            fmt.string(from: referenceNow.addingTimeInterval(-hoursAgo * 3600))
        }

        let pmsetLog = """
        \(ts(30.0)) Wake                \tWake from Deep Idle [CDNVA] : due to EC.LidOpen/Lid Open Using AC (Charge:42%)
        \(ts(29.5)) Assertions          \tSummary- [System: DeclUser kDisp] Using AC(Charge: 64)
        \(ts(28.5)) Assertions          \tSummary- [System: DeclUser kDisp] Using AC(Charge: 96)
        \(ts(28.0)) Assertions          \tSummary- [System: DeclUser kDisp] Using AC(Charge: 100)
        \(ts(27.0)) Assertions          \tSummary- [System: DeclUser kDisp] Using Batt(Charge: 99)
        \(ts(25.0)) Assertions          \tSummary- [System: DeclUser kDisp] Using Batt(Charge: 88)
        \(ts(24.0)) Sleep               \tEntering Sleep state due to 'Clamshell Sleep':TCPKeepAlive=active Using Batt (Charge:85%) 28800 secs
        \(ts(20.0)) DarkWake            \tDarkWake from Deep Idle [CDNP] : due to SMC.OutboxNotEmpty smc.70070000 wifibt/ Using BATT (Charge:84%) 35 secs
        \(ts(19.99)) Sleep              \tEntering Sleep state due to 'Maintenance Sleep':TCPKeepAlive=active Using Batt (Charge:84%) 14400 secs
        \(ts(16.0)) Wake                \tWake from Deep Idle [CDNVA] : due to EC.LidOpen/Lid Open Using BATT (Charge:83%)
        \(ts(14.0)) Assertions          \tSummary- [System: DeclUser kDisp] Using Batt(Charge: 76)
        \(ts(11.5)) Assertions          \tPID 512(NotificationCenter) Created PreventUserIdleSystemSleep "com.apple.notificationcenter.widget.update" 00:00:00  id:0x0000000100018a12 [System: PrevIdle DeclUser kDisp]
        \(ts(11.0)) Assertions          \tSummary- [System: PrevIdle] Using Batt(Charge: 74)
        \(ts(9.0)) Assertions           \tSummary- [System: PrevIdle] Using Batt(Charge: 58)
        \(ts(7.0)) Assertions           \tSummary- [System: PrevIdle] Using Batt(Charge: 42)
        \(ts(5.0)) Assertions           \tSummary- [System: PrevIdle] Using Batt(Charge: 26)
        \(ts(4.5)) Assertions           \tPID 512(NotificationCenter) Released PreventUserIdleSystemSleep "com.apple.notificationcenter.widget.update" 07:00:00  id:0x0000000100018a12 [System: DeclUser kDisp]
        \(ts(4.4)) Wake                 \tWake from Deep Idle [CDNVA] : due to EC.LidOpen/Lid Open Using BATT (Charge:22%)
        \(ts(4.0)) Assertions           \tSummary- [System: DeclUser kDisp] Using AC(Charge: 35)
        \(ts(2.5)) Assertions           \tSummary- [System: DeclUser kDisp] Using AC(Charge: 82)
        \(ts(1.5)) Assertions           \tSummary- [System: DeclUser kDisp] Using Batt(Charge: 81)
        \(ts(0.8)) Assertions           \tPID 512(NotificationCenter) Created PreventUserIdleSystemSleep "com.apple.notificationcenter.widget.update" 00:00:00  id:0x0000000100019b20 [System: PrevIdle DeclUser kDisp]
        \(ts(0.2)) Assertions           \tSummary- [System: PrevIdle DeclUser kDisp] Using Batt(Charge: 75)
        """

        let pmsetAssertions = """
        \(ts(0.0))
        Assertion status system-wide:
           BackgroundTask                 1
           ApplePushServiceTask           0
           UserIsActive                   1
           PreventUserIdleDisplaySleep    0
           PreventSystemSleep             0
           ExternalMedia                  0
           PreventUserIdleSystemSleep     1
           NetworkClientActive            0
        Listed by owning process:
           pid 512(NotificationCenter): [0x0000000100019b20] 00:48:15 PreventUserIdleSystemSleep named: "com.apple.notificationcenter.widget.update"
           pid 145(WindowServer): [0x0000000900010001] 00:12:03 UserIsActive named: "com.apple.iohideventsystem.queue.tickle"
        No kernel assertions.
        """

        let pmsetBatt = """
        Now drawing from 'Battery Power'
         -InternalBattery-0 (id=12345678)\t74%; discharging; 5:18 remaining present: true
        """

        let pmsetCustom = """
        Battery Power:
         lidwake              1
         lowpowermode         0
         hibernatemode        3
         powernap             1
         displaysleep         2
         womp                 0
         sleep                1
         tcpkeepalive         1
        AC Power:
         lidwake              1
         hibernatemode        3
         powernap             1
         womp                 1
         tcpkeepalive         1
        """

        let ioregBattery = """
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

        return RawSystemPowerData(
            pmsetLog: pmsetLog,
            pmsetAssertions: pmsetAssertions,
            pmsetBatt: pmsetBatt,
            pmsetCustom: pmsetCustom,
            ioregBattery: ioregBattery,
            macOSVersion: "macOS Demo (Sample Data)",
            warnings: []
        )
    }
}
