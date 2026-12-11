# Mac Battery Diagnostics (`mac-battery-diag`) — 技术调研与开发方案

> 一个极致轻量、开源的 macOS 电池与休眠诊断小工具。  
> 核心目标：一眼区分「电池硬件老化」还是「软件/进程阻止休眠」，将休眠、充电、唤醒、锁屏耗电与电源阻止（Assertion）记录条理化呈现，自动标记异常项并给出可能原因与排查建议。

---

## 1. 背景与核心痛点

macOS 出现合盖/夜间异常掉电时，用户往往难以判断是**电池硬件坏了**还是**某个后台进程/小组件卡死阻止休眠**。  
系统自带的 `pmset -g log`、`pmset -g assertions`、`ioreg -rn AppleSmartBattery` 等命令信息非常丰富，但原始日志动辄数万行、格式晦涩，普通用户甚至开发者都需要反复查命令、逐行对照时间戳才能定位元凶（如 `NotificationCenter` / 桌面小组件卡死导致的持续 `PreventUserIdleSystemSleep`）。

本工具的目标就是把这套命令行排查流程自动化、结构化、可视化，同时保持**极致轻量（超小体积、超低内存、零常驻负担）**。

---

## 2. 技术栈调研与对比

针对「超级轻量化、超小体积、超低内存占用、面向 macOS 开源发布」的核心要求，对主流技术栈对比如下：

| 方案 | 技术栈 | 安装包/二进制体积 | 运行内存占用 | 后台常驻 | macOS 原生体验 | 适合场景 |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **方案 A（推荐）** | **纯 Swift + SwiftUI（SwiftPM）**<br>内核独立库 + 原生 App（可选附带 CLI） | **~1.5 – 3 MB**（复用系统 Swift/SwiftUI/Charts 运行时） | **~15 – 30 MB**（打开即用，关掉即 0） | 0（按需打开） | ⭐⭐⭐⭐⭐ 原生质感、暗黑模式、原生图表 | GitHub 面向广大 Mac 用户的开源小工具，双击即用 |
| **方案 B** | **Rust CLI / TUI**（`clap` + `ratatui`）<br>+ 可选 `--html` 导出单页可视化报告 | **~1 – 2.5 MB**（单二进制文件） | **~3 – 10 MB**（毫秒级跑完即退） | 0 | ⭐⭐⭐ 终端彩色报告 / TUI，支持 Homebrew | 极客向、终端重度用户、极致的体积与内存 |
| **方案 C** | **Tauri 2（Rust + 系统 WKWebView）** | ~6 – 12 MB | ~50 – 90 MB（WebView 进程开销） | 0 | ⭐⭐⭐⭐ 前端样式自由度高 | 熟悉 Web 前端、需要复杂自定义 ECharts 交互 |
| **不推荐** | Electron / Python 打包 | 80 – 200 MB | 150 – 300 MB | 高 | ⭐⭐⭐ | 违背“超轻量”初衷 |

### 推荐结论：**方案 A（纯 Swift：核心引擎 `BatteryDiagCore` + 原生 SwiftUI App + 可选 CLI）**

理由：
1. **体积极小**：macOS 系统已内置 Swift 标准库、Foundation、SwiftUI、Charts、IOKit，无需打包任何运行时，最终 `.app` 仅 **1–3 MB**。
2. **内存极低**：无浏览器内核（无 Chromium/WebView），按需打开分析仅占 **~15–30 MB**，分析完关闭即 **0 占用**（不做多余的常驻后台守护进程，自己绝不耗电！）。
3. **本机工具链就绪**：当前 Mac 已安装 Swift 6.3.2 Command Line Tools，无需重型工程配置，直接用 SwiftPM 即可构建、测试与打包。
4. **一核两用**：将日志解析和异常诊断逻辑沉淀在纯 Swift 库 `BatteryDiagCore` 中，既可打包成普通用户双击即用的 **macOS `.app`**，也能直接编出一个 **< 1 MB 的 CLI 工具**（方便开发调试、Homebrew 安装、或导出 Markdown/JSON 给 AI 继续分析）。

> 如果你更偏好**纯命令行 + 浏览器打开离线 HTML 报告**的形态（方案 B），使用 Rust 或 Swift CLI 同样非常合适，可在确认阶段二选一。

---

## 3. 核心功能规划

### 3.1 数据采集层（只读、无需 root 权限即可覆盖 95% 信息）

| 数据源 | 获取方式 | 提取的核心信息 |
| :--- | :--- | :--- |
| **电源与休眠事件日志** | `pmset -g log` | 休眠（Sleep）、唤醒（Wake）、暗唤醒（DarkWake）、合盖/开盖、充放电切换、电量百分比变化、历史 Assertion 申请与释放 |
| **当前阻止休眠项** | `pmset -g assertions` | 当前正在阻止系统/屏幕休眠的进程 PID、名称、Assertion 类型、持续时间、原因说明 |
| **电池硬件健康信息** | `ioreg -rn AppleSmartBattery` / `IOKit` | 循环次数、设计容量 vs 实际最大容量（健康度 %）、当前功率/电压/电流、温度、适配器功率 |
| **系统电源配置** | `pmset -g custom` / `pmset -g sched` | `tcpkeepalive`、`powernap`、`womp`（网络唤醒）、`hibernatemode`、定时唤醒任务 |

### 3.2 结构化展示模块

1. **顶部「一句话体检结论」卡片**
   - 明确回答两个关键问题：
     - **电池硬件是否正常？**（如：健康度 91%，循环 165 次，硬件正常）
     - **近期是否存在异常掉电？**（如：近 48 小时发现 1 次异常睡眠掉电，头号嫌疑进程 `NotificationCenter`）
2. **时间轴视图（Timeline）**
   - 按时间段清晰拆分为四种状态：**使用中（Active）** / **充电中（Charging）** / **正常休眠（Sleep）** / **异常阻断/频繁唤醒（Anomaly）**。
   - 每段展示：起止时间、持续时长、电量变化（如 `82% → 41% (-41%)`）、掉电速率（`%/h`）。
3. **异常项列表与原因推断（Anomalies & Diagnostics）**
   - 按严重程度（🔴 严重 / 🟠 警告 / 🔵 提示）标出异常记录，点击展开对应时间段的原始唤醒原因（Wake Reason）和阻止休眠进程（Assertions）。
   - 内置常见元凶知识库，自动翻译晦涩的系统进程名并给出可执行建议：
     - `NotificationCenter` / `chronod` / Widget 相关：通知中心或桌面小组件卡死阻止休眠 → 建议排查/移除卡死小组件或重启通知中心（`killall NotificationCenter`）。
     - `coreaudiod` / 浏览器进程：后台音频流未释放阻止休眠。
     - `bluetoothd` / `XHC` / `USB`：`Wake reason` 显示蓝牙或 USB 外设频繁唤醒。
     - `sharingd` / `cloudd` / `mDNSResponder` / `ARPT`：Wi-Fi 网络唤醒、Power Nap、iCloud 同步或 `tcpkeepalive` 导致的频繁 DarkWake。
     - `mds_stores` / `backupd`：Spotlight 索引或 Time Machine 备份。
4. **一键导出诊断报告（Markdown / JSON）**
   - 方便用户提交 GitHub Issue，或直接复制发给 ChatGPT / AI 进一步深挖（自动脱敏用户名/序列号等隐私信息）。

### 3.3 异常检测规则引擎（MVP 规则）

- **规则 1 — 睡眠异常掉电**：休眠区间 ≥ 1 小时，且掉电速率 > `1.5%/h` 或总掉电 > `5%` → 标记异常，并关联该区间内的 Assertions 与 DarkWake。
- **规则 2 — 长时间阻止休眠（Sleep Blocker）**：非充电状态下，某进程持有 `PreventUserIdleSystemSleep` / `PreventSystemSleep` / `NoIdleSleepAssertion` 超过阈值（如 > 30 分钟，或在合盖/息屏后仍持续持有）→ 高亮标记元凶进程与持续时长。
- **规则 3 — 频繁暗唤醒风暴（DarkWake Storm）**：休眠期间平均每小时 DarkWake ≥ 3 次 → 汇总高频 `Wake reason`（如 `RTC`、`ARPT`、`EC.DarkPME`）。
- **规则 4 — 电源配置风险检查**：在电池模式下开启 `powernap=1`、`womp=1` 或异常 `hibernatemode` 时给出温和提示。
- **规则 5 — 电池健康度评估**：健康度 < 80% 或循环次数接近上限时提示硬件老化，与软件漏电区分开。

---

## 4. 拟定目录结构

```text
mac-battery-diag/
├── PLAN.md                     # 本调研与设计方案
├── README.md                   # 中英双语开源说明（后期完善）
├── LICENSE                     # MIT License
├── Package.swift               # SwiftPM 工程定义
├── Sources/
│   ├── BatteryDiagCore/        # 核心引擎（零 UI 依赖，可独立单测）
│   │   ├── Collectors/         # pmset / ioreg 命令与 IOKit 采集器
│   │   ├── Parsers/            # pmset 日志、Assertion、电池信息解析器
│   │   ├── Analyzers/          # 区间聚合、异常检测规则、进程知识库
│   │   └── Models/             # 数据模型与 Markdown/JSON 报告导出
│   ├── BatteryDiagCLI/         # 轻量命令行入口（调试 + CLI 用户）
│   └── BatteryDiagApp/         # 原生 SwiftUI 轻量桌面端
└── Tests/
    └── BatteryDiagCoreTests/   # 基于真实 pmset 日志样本的单元测试
```

---

## 5. 分阶段开发计划

1. **阶段 1：确认方案与采集样本**
   - 确认工具形态（原生 SwiftUI App / CLI / 二者兼顾）、仓库命名与开源定位。
   - 补充你在排查通知小组件卡死时遇到的关键日志样本或命令（便于把该经典 Case 做成核心测试用例）。
2. **阶段 2：搭建 `BatteryDiagCore` 核心解析与规则引擎**
   - 实现 `pmset -g log`、`pmset -g assertions`、`pmset -g custom`、`ioreg -rn AppleSmartBattery` 解析器。
   - 实现时间区间归并（充电 / 使用 / 休眠 / 暗唤醒）与 5 大异常检测规则 + 进程原因知识库。
   - 编写单元测试，确保不同 macOS 版本与中英文系统环境下的解析稳定性。
3. **阶段 3：完成 CLI 与原生 SwiftUI 界面**
   - 先出 CLI 验证数据准确度与终端条理化展示（支持最近 24h / 3 天 / 7 天过滤、一键导出报告）。
   - 构建极简原生 SwiftUI 界面：概览体检卡、电量/状态时间轴、异常诊断列表、当前阻止休眠实时看板。
4. **阶段 4：打包瘦身与开源发布准备**
   - 构建 Universal Binary（Apple Silicon + Intel）`.app` 与 `.dmg`/`.zip`，实测体积与内存占用。
   - 完善 `README.md`（截图、安装方式、原理解释、隐私声明）、MIT License 与 GitHub Actions 自动发布流程。
