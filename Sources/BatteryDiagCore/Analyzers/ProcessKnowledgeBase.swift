import Foundation

public struct ProcessExplanation: Sendable, Equatable {
    public var categoryTitle: String
    public var probableCause: String
    public var recommendation: String

    public init(categoryTitle: String, probableCause: String, recommendation: String) {
        self.categoryTitle = categoryTitle
        self.probableCause = probableCause
        self.recommendation = recommendation
    }
}

public enum ProcessKnowledgeBase {
    public static func explainProcess(
        _ processName: String,
        reason: String = "",
        executablePath: String? = nil
    ) -> ProcessExplanation {
        let lowerProc = processName.lowercased()
        let lowerReason = reason.lowercased()
        let lowerPath = (executablePath ?? "").lowercased()
        let combined = "\(lowerProc) \(lowerReason) \(lowerPath)"

        if combined.contains("notificationcenter") || combined.contains("usernoted") || combined.contains("chronod") || combined.contains("widget") {
            return ProcessExplanation(
                categoryTitle: "通知中心 / 桌面小组件卡死",
                probableCause: "通知中心或桌面小组件（Widget）在后台触发布局/渲染死循环（典型表现：主线程 CPU 飙高、内存膨胀至数百 MB，同时持续持有防休眠锁），导致合盖或闲置后系统无法休眠并快速耗尽电量。",
                recommendation: "立即执行 `killall NotificationCenter` 重启通知中心；若复发，建议排查并移除近期添加或异常刷新的桌面/通知中心小组件。"
            )
        }

        if combined.contains("coreaudiod") || combined.contains("audio") || combined.contains("audiocomponent") {
            return ProcessExplanation(
                categoryTitle: "后台音频流未释放",
                probableCause: "系统音频守护进程（coreaudiod）检测到仍有未关闭的音频输出/输入通道（常见于浏览器网页、视频会议软件或蓝牙耳机异常挂起），因此阻止系统休眠。",
                recommendation: "关闭占用音频的浏览器标签页或会议软件；若无声音播放仍持续占位，可执行 `sudo killall coreaudiod` 重置音频服务。"
            )
        }

        if combined.contains("bluetooth") || combined.contains("btle") || combined.contains("hid") || combined.contains("iousb") || combined.contains("xhc") || combined.contains("usb") {
            return ProcessExplanation(
                categoryTitle: "蓝牙 / USB 外设阻止休眠或频繁唤醒",
                probableCause: "外接 USB 扩展坞、鼠标/键盘或蓝牙设备不断触发中断事件，阻止休眠或在休眠后频繁唤醒机器。",
                recommendation: "尝试断开扩展坞或关闭蓝牙外设电源后复测；在「系统设置 → 蓝牙 → 高级」中检查是否允许蓝牙设备唤醒电脑。"
            )
        }

        if combined.contains("sharingd") || combined.contains("cloudd") || combined.contains("bird") || combined.contains("nsurlsessiond") || combined.contains("mdnsresponder") || combined.contains("apsd") || combined.contains("arpt") || combined.contains("wifibt") {
            return ProcessExplanation(
                categoryTitle: "网络唤醒 / iCloud 同步 / Power Nap",
                probableCause: "iCloud、AirDrop、接力（Handoff）、推送服务或 TCPKeepAlive 在电池休眠期间频繁唤醒 Wi-Fi/蓝牙拉取数据。",
                recommendation: "在「系统设置 → 电池 → 选项」中关闭电池模式下的「唤醒以供网络访问」和「电能小憩（Power Nap）」，必要时可尝试 `sudo pmset -b tcpkeepalive 0`。"
            )
        }

        if combined.contains("mds") || combined.contains("mdworker") || combined.contains("spotlight") {
            return ProcessExplanation(
                categoryTitle: "Spotlight 索引重建",
                probableCause: "系统正在后台执行聚焦搜索（Spotlight）磁盘索引，大量读写并暂时阻止空闲休眠。",
                recommendation: "插电等待索引完成即可恢复正常；若持续数天异常，可在「系统设置 → 聚焦」中将大型开发目录（如 node_modules、虚拟机目录）加入隐私排除列表。"
            )
        }

        if combined.contains("backupd") || combined.contains("timemachine") {
            return ProcessExplanation(
                categoryTitle: "时间机器（Time Machine）后台备份",
                probableCause: "Time Machine 正在执行本地快照或网络备份，期间会持有 PreventUserIdleSystemSleep。",
                recommendation: "在「系统设置 → 通用 → 时间机器 → 选项」中关闭「使用电池供电时备份」。"
            )
        }

        if combined.contains("photoanalysisd") || combined.contains("mediaanalysisd") || combined.contains("photolibraryd") {
            return ProcessExplanation(
                categoryTitle: "照片图库后台分析",
                probableCause: "「照片」应用正在后台执行人脸识别、视觉索引或 iCloud 照片同步。",
                recommendation: "建议插电并合盖静置一晚让分析任务一次性完成。"
            )
        }

        if combined.contains("uuremote") || combined.contains("todesk") || combined.contains("sunlogin") || combined.contains("teamviewer") || combined.contains("anydesk") || combined.contains("rustdesk") || combined.contains("parsec") || combined.contains("raylink") {
            return ProcessExplanation(
                categoryTitle: "远程桌面软件保持唤醒",
                probableCause: "远程控制软件（如 `\(processName)`）为保证随时可远程连接，通常会在后台持续持有防休眠锁（PreventUserIdleSystemSleep），即使合盖或未连接也会阻止系统进入休眠。",
                recommendation: "不需要远程访问时彻底退出 `\(processName)`，或在软件设置中关闭「防止电脑休眠 / 保持唤醒」选项。"
            )
        }

        if combined.contains("caffeinate") || combined.contains("amphetamine") || combined.contains("keepingyouawake") || combined.contains("caffeine") {
            return ProcessExplanation(
                categoryTitle: "防休眠工具正在生效",
                probableCause: "你主动开启了防休眠命令行或第三方常亮工具，显式禁止系统进入休眠。",
                recommendation: "合盖或离席前退出对应的防休眠工具，或在终端执行 `killall caffeinate`。"
            )
        }

        if combined.contains("docker") || combined.contains("orbstack") || combined.contains("qemu") || combined.contains("parallels") || combined.contains("utm") || combined.contains("virtualbox") {
            return ProcessExplanation(
                categoryTitle: "虚拟机 / 容器后台运行",
                probableCause: "运行中的虚拟机或容器引擎会持续占用 CPU 并持有防休眠锁，电池模式下掉电极快。",
                recommendation: "离开电脑前暂停虚拟机或退出容器引擎。"
            )
        }

        if combined.contains("safari") || combined.contains("chrome") || combined.contains("firefox") || combined.contains("arc") || combined.contains("edge") || combined.contains("electron") {
            return ProcessExplanation(
                categoryTitle: "浏览器网页阻止休眠",
                probableCause: "浏览器中存在持续播放的媒体、WebRTC 通话或异常脚本，向系统申请了防休眠锁。",
                recommendation: "检查浏览器中带声音/视频或下载中的标签页，离开前关闭或重启浏览器。"
            )
        }

        if combined.contains("softwareupdated") || combined.contains("mobilesoftwareupdate") {
            return ProcessExplanation(
                categoryTitle: "macOS 系统更新后台准备",
                probableCause: "系统正在后台下载或解压 macOS 更新包，期间可能阻止休眠。",
                recommendation: "接通电源等待更新准备完成或直接完成系统升级。"
            )
        }

        if combined.contains("powerd") || combined.contains("windowserver") || combined.contains("hidd") || combined.contains("loginwindow") {
            return ProcessExplanation(
                categoryTitle: "系统电源 / 外接显示或输入设备事件",
                probableCause: "系统底层电源服务或窗口服务检测到外部显示、键鼠活动或未释放的电源锁。",
                recommendation: "检查是否连接了外接显示器、扩展坞或无线鼠标误触；若持续异常建议重启一次系统。"
            )
        }

        // Dynamic inference for unknown processes based on assertion reason & executable bundle path
        if lowerPath.contains(".appex/") {
            return ProcessExplanation(
                categoryTitle: "系统或第三方小组件 / 扩展插件",
                probableCause: "进程 `\(processName)` 是一个扩展插件（.appex，路径：\(executablePath ?? "")），在后台刷新或渲染异常时容易持续耗电或阻止休眠。",
                recommendation: "可使用本工具的「深度采样诊断」定位卡死原因，或在系统设置中暂时关闭/移除对应的小组件或扩展。"
            )
        }

        if lowerReason.contains("download") || lowerReason.contains("upload") || lowerReason.contains("transfer") || lowerReason.contains("sync") {
            return ProcessExplanation(
                categoryTitle: "后台下载 / 文件同步任务",
                probableCause: "进程 `\(processName)` 声明了传输或同步类电源锁（`\(reason)`），在任务完成前会阻止系统进入空闲休眠。",
                recommendation: "检查该软件是否有未完成或卡住的下载/同步任务；不需要时退出即可恢复休眠。"
            )
        }

        if lowerReason.contains("video") || lowerReason.contains("play") || lowerReason.contains("stream") || lowerReason.contains("meeting") || lowerReason.contains("call") || lowerReason.contains("screen") {
            return ProcessExplanation(
                categoryTitle: "音视频播放 / 投屏 / 会议占用",
                probableCause: "进程 `\(processName)` 声明了媒体/屏幕类防休眠锁（`\(reason)`），防止播放或共享期间黑屏休眠。",
                recommendation: "检查该软件是否有未关闭的视频播放、投屏或会议通话，使用完毕后及时退出。"
            )
        }

        if let path = executablePath, path.hasPrefix("/Applications/") {
            let appName = path.split(separator: "/").first(where: { $0.hasSuffix(".app") }).map { String($0.dropLast(4)) } ?? processName
            return ProcessExplanation(
                categoryTitle: "第三方应用「\(appName)」阻止休眠或高耗电",
                probableCause: "第三方应用 `\(appName)`（进程 `\(processName)`）长时间持有防休眠锁或持续消耗 CPU，导致电池模式下无法低功耗休眠。",
                recommendation: "可在「进程与配置」页点击「深度采样诊断」查看它此刻卡在什么任务上，或在不用时彻底退出 `\(appName)`。"
            )
        }

        return ProcessExplanation(
            categoryTitle: "后台进程持续阻止休眠或高耗电",
            probableCause: "进程 `\(processName)` 长时间持有电源防休眠锁或持续占用 CPU，导致系统无法按预期进入低功耗休眠状态。",
            recommendation: "可在「进程与配置」页对该进程点击「深度采样诊断」自动分析其内部调用栈，或在「活动监视器」中结束该进程后观察续航恢复情况。"
        )
    }

    public static func explainWakeReason(_ wakeReason: String) -> String {
        let upper = wakeReason.uppercased()
        if upper.contains("LIDOPEN") || upper.contains("CLAMSHELL") {
            return "开盖/合盖触发"
        }
        if upper.contains("ARPT") || upper.contains("WIFI") || upper.contains("WIFIBT") || upper.contains("EN0") {
            return "Wi-Fi / 蓝牙网络唤醒（常见于 TCPKeepAlive、Power Nap 或推送）"
        }
        if upper.contains("RTC") || upper.contains("SLEEPTIMER") || upper.contains("ALARM") {
            return "系统定时维护唤醒（RTC / SleepTimer / 日历或推送闹钟）"
        }
        if upper.contains("XHC") || upper.contains("USB") || upper.contains("EHC") {
            return "USB / 雷电外设唤醒"
        }
        if upper.contains("EC.ACATTACH") || upper.contains("ACDETACH") || upper.contains("SMC") {
            return "电源插拔或 SMC 系统管理控制器事件"
        }
        if upper.contains("USERACTIVITY") || upper.contains("HID") || upper.contains("PWRB") {
            return "用户操作（按键/触控板/电源键）"
        }
        return wakeReason
    }
}
