<div align="center">
  <img src="Assets/AppLogo.png" width="88" height="88" alt="Battery Diag Logo" />
  <h1>Battery Diag</h1>
  <p><strong>极致轻量的 macOS 电池与休眠诊断小工具</strong></p>
  <p>纯 Swift + 原生 SwiftUI 构建 · 仅 ~2.6 MB · 离线只读 · 零后台常驻</p>
  <p>
    <img src="https://img.shields.io/badge/macOS-13.0%2B-0F766E?style=flat-square" alt="macOS 13+" />
    <img src="https://img.shields.io/badge/Swift-Pure%20Native-F05138?style=flat-square" alt="Pure Swift" />
    <img src="https://img.shields.io/badge/Size-~2.6%20MB-2D8A62?style=flat-square" alt="Size" />
    <img src="https://img.shields.io/badge/License-MIT-blue?style=flat-square" alt="MIT License" />
  </p>
</div>

---

## 为什么做这个工具？

电脑合盖或闲置半天突然莫名掉光了电，很多人第一反应是「电池坏了 / 主板漏电」，甚至差点跑去走售后。  
其实 macOS 绝大多数异常掉电并不是硬件故障，而是**某个后台进程、远程软件、音频通道或桌面小组件卡死，持续阻止系统休眠并在后台空转吃 CPU**。

系统自带的 `pmset -g log`、`pmset -g assertions`、`ioreg`、`sample` 等命令能查出全部真相，但原始日志动辄几万行、非常难读。**Battery Diag** 把这套排查流程做成了一个极简原生小工具：

- **一眼区分「电池硬件问题」还是「软件异常耗电」**
- **用完即关、0 常驻内存**——工具本身绝不额外耗电

---

## 核心功能与界面预览

### 1. 体检总览 & 交互式电量趋势图
- **一句话体检结论**：先明确给出硬件健康状态（与「系统设置」完全一致的官方最大容量 + 循环次数），再列出异常掉电的头号嫌疑进程。
- **鼠标悬停精确追踪**：趋势图以柔和色带标出「充电 / 休眠 / 阻止休眠」区间，鼠标移到任意位置即可查看**精确日期时间、电量百分比、供电状态与当时阻止休眠的嫌疑进程**。

![体检总览与电量趋势图](docs/screenshots/overview.jpg)

### 2. 分析优先的休眠时间线
- **状态分布总览条**：顶部按时间比例展示整段时间的状态分布，悬停色块即可快速预览时段与掉电量。
- **自动合并正常休眠**：自动归并 Apple Silicon 每隔 15 分钟的例行低耗电维护唤醒，把一整晚正常休眠清爽聚合成一条记录，同时识别**合盖休眠（Clamshell Sleep）**与**开盖唤醒（Lid Open）**。
- **一眼锁定异常段**：异常掉电或阻止休眠区间自动高亮并标出 `%/h` 掉电速率，点击任意记录即可展开**多嫌疑进程联合归因与处理建议**。

![休眠时间线](docs/screenshots/timeline.jpg)

![时间线多嫌疑进程展开详情](docs/screenshots/timeline-detail.jpg)

### 3. 实时高耗能动态扫描 & 内置「深度诊断」
- **不依赖固定名单**：自动扫描全系统进程的实时 CPU%、累计 CPU 耗时、内存占用与所属 `.app` / `.appex`（小组件/扩展）路径，即使遇到从未见过的第三方软件也能动态抓出元凶。
- **一键调用栈采样（无需手敲终端命令）**：在任意进程右侧点击 **「深度诊断」**，后台执行 2 秒非侵入式 `/usr/bin/sample` 采样并自动分析调用栈，识别界面布局/渲染死循环（如 `NotificationCenter` SwiftUI 死循环）、音频占用、网络阻塞、磁盘 I/O 或线程锁等待。

![实时高耗能进程动态扫描](docs/screenshots/processes.jpg)

### 4. 独立「电池硬件」数据页
- **双口径清晰区分，拒绝误导**：并列展示「系统最大容量（与 macOS 系统设置一致的官方值）」与「电芯实测容量比（`AppleRawMaxCapacity ÷ DesignCapacity`）」，并说明二者差异原因。
- 完整展示循环寿命进度、实时功率（W）、电池温度（°C）、电压（V）、电流（mA）、适配器功率与物理开合盖状态。

### 5. 一键导出报告 & 配套 CLI
- 应用右上角支持一键复制或保存 **Markdown / JSON** 诊断报告，方便存档或发给 AI/社区进一步分析。
- 同时附带 `< 650 KB` 的命令行版本 `battery-diag`，适合终端用户或脚本调用。

---

## 安装与使用

> 运行环境：macOS 13.0 (Ventura) 及以上（支持 Apple Silicon 与 Intel）。

### 方式一：下载预编译版本（推荐）

前往本仓库 [Releases](https://github.com/win121338/BatteryDiag/releases) 页面下载最新的 `BatteryDiag-x.x.x.zip`，解压后将 `BatteryDiag.app` 拖入「应用程序」文件夹即可。

> **关于首次打开提示“无法验证开发者 / 已损坏”**  
> 本项目为个人免费开源工具，使用本地 Ad-hoc 签名（未购买 $99/年 Apple 开发者公证）。通过浏览器下载解压后首次打开如遇到 macOS Gatekeeper 拦截，在终端执行一行命令移除下载隔离属性即可正常打开：
> ```bash
> xattr -cr /Applications/BatteryDiag.app
> ```

### 方式二：本地从源码一键构建（无需 Xcode，仅需 Command Line Tools）

```bash
git clone https://github.com/win121338/BatteryDiag.git
cd BatteryDiag
chmod +x scripts/package_app.sh
./scripts/package_app.sh

# 打开打包好的原生 App
open dist/BatteryDiag.app
```

### 方式三：使用命令行工具（CLI）

```bash
# 诊断最近 72 小时电源与休眠日志
./dist/battery-diag

# 指定分析最近 24 小时
./dist/battery-diag --hours 24

# 导出 Markdown 或 JSON 诊断报告
./dist/battery-diag --hours 24 --markdown > battery-report.md
./dist/battery-diag --hours 24 --json > battery-report.json
```

---

## 数据来源与隐私承诺

本工具 **100% 本地离线运行、不发起任何网络请求、不安装后台守护进程、不修改系统设置**，仅以只读方式调用以下 macOS 系统自带命令：

| 系统命令 | 用途 |
| :--- | :--- |
| `pmset -g log` | 解析历史休眠、唤醒、合盖/开盖、充放电与防休眠断言记录 |
| `pmset -g assertions` | 查看当前实时阻止休眠的进程与内核断言 |
| `pmset -g batt` / `pmset -g custom` | 获取当前电源状态与电池/插电电源策略配置 |
| `ioreg -rn AppleSmartBattery` / `AppleClamshellState` | 读取电池底层电芯容量、功率、温度、电压、电流与合盖状态 |
| `system_profiler SPPowerDataType` | 读取与「系统设置」一致的官方最大容量与电池状态 |
| `ps` / `sample`（仅点击深度诊断时按需触发） | 动态扫描高耗能进程并分析调用栈卡死原因 |

---

## 开发与测试

项目采用纯 SwiftPM 架构，零第三方依赖，核心解析引擎与 UI 完全解耦：

```text
├── Package.swift                 # SwiftPM 工程定义
├── Sources/
│   ├── BatteryDiagCore/          # 核心采集、解析、归并、动态归因与采样分析引擎
│   ├── BatteryDiagCLI/           # 轻量命令行入口 (battery-diag)
│   └── MacBatteryDiagApp/        # 原生 SwiftUI 桌面界面 (BatteryDiag.app)
├── Tests/
│   ├── BatteryDiagSelfTest/      # 零依赖自测套件（仅 Command Line Tools 可直接运行）
│   └── BatteryDiagCoreTests/     # XCTest 单元测试
├── Assets/                       # 应用图标 (.icns / .png)
└── scripts/package_app.sh        # 本地打包与 Ad-hoc 签名脚本
```

运行测试：

```bash
# 仅需 Command Line Tools（75 项核心断言）
swift run BatteryDiagSelfTest

# 如已安装完整 Xcode
swift test
```

---

## License

[MIT License](LICENSE)
