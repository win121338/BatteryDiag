import SwiftUI
import AppKit
import BatteryDiagCore

@main
struct BatteryDiagApplication: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var vm = AppViewModel()

    var body: some Scene {
        WindowGroup("Battery Diag") {
            MainDashboardView(vm: vm)
                .frame(minWidth: 920, minHeight: 620)
                .tint(AppTheme.brand)
        }
        .windowStyle(.titleBar)
        .defaultSize(width: 1080, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) {
                Button("重新扫描电源日志") {
                    vm.refresh()
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("复制 Markdown 报告") {
                    vm.copyMarkdownReport()
                }
                .keyboardShortcut("c", modifiers: [.command, .shift])
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.regular)
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: url) {
            NSApplication.shared.applicationIconImage = icon
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

struct MainDashboardView: View {
    @ObservedObject var vm: AppViewModel

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                // Sidebar Brand Header with App Logo
                HStack(spacing: 10) {
                    AppLogoView(size: 36)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Battery Diag")
                            .font(.system(size: 14, weight: .bold))
                        Text("电池与休眠诊断")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)
                .padding(.bottom, 12)

                Divider()
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)

                List(SidebarTab.allCases, selection: $vm.selectedTab) { tab in
                    HStack(spacing: 8) {
                        Label(tab.rawValue, systemImage: tab.icon)
                            .font(.system(size: 13, weight: .medium))
                        Spacer()
                        if tab == .anomalies,
                           let count = vm.report?.anomalies.filter({ $0.severity >= .warning }).count,
                           count > 0 {
                            Text("\(count)")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2)
                                .background(vm.selectedTab == .anomalies ? Color.white.opacity(0.24) : AppTheme.critical.opacity(0.12))
                                .foregroundStyle(vm.selectedTab == .anomalies ? .white : AppTheme.critical)
                                .clipShape(Capsule())
                        }
                    }
                    .padding(.vertical, 3)
                    .tag(tab)
                }
                .listStyle(.sidebar)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 205, max: 230)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 5) {
                    Divider()
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 7, height: 7)
                        Text("离线只读 · 零后台常驻")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if let gen = vm.report?.generatedAt {
                        Text("扫描于 \(TimeFormatter.compact(gen))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        } detail: {
            ZStack(alignment: .bottom) {
                AppTheme.canvasBackground
                    .ignoresSafeArea()

                Group {
                    if vm.isLoading && vm.report == nil {
                        VStack(spacing: 14) {
                            ProgressView()
                                .controlSize(.large)
                            Text("正在解析电源与休眠日志...")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let report = vm.report {
                        switch vm.selectedTab {
                        case .overview:
                            OverviewView(report: report, onJumpToTab: { vm.selectedTab = $0 })
                        case .timeline:
                            TimelineView(
                                sessions: report.sessions,
                                samples: report.batterySamples,
                                windowHours: report.windowHours
                            )
                        case .anomalies:
                            AnomaliesView(anomalies: report.anomalies, onCopyCommand: { cmd in
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(cmd, forType: .string)
                                vm.showToast("已复制命令：\(cmd)")
                            })
                        case .hardware:
                            HardwareView(battery: report.battery)
                        case .live:
                            AssertionsSettingsView(
                                assertions: report.assertions,
                                historicalBlockers: report.historicalBlockers,
                                topEnergyProcesses: report.topEnergyProcesses,
                                liveProcessMetrics: report.liveProcessMetrics,
                                settings: report.settings,
                                samplingPid: vm.samplingPid,
                                sampleResults: vm.sampleResults,
                                onDeepSample: { pid, name in
                                    vm.runDeepSample(pid: pid, processName: name)
                                },
                                onCopyCommand: { cmd in
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(cmd, forType: .string)
                                    vm.showToast("已复制：\(cmd)")
                                }
                            )
                        }
                    } else {
                        Text("点击右上角刷新以开始诊断")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if let toast = vm.toastMessage {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                        Text(toast)
                            .font(.callout)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(.regularMaterial)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(Color.primary.opacity(0.1), lineWidth: 1))
                    .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.2), value: vm.toastMessage)
        }
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                Picker("时间范围", selection: $vm.windowRange) {
                    ForEach(WindowRangeOption.allCases) { opt in
                        Text(opt.title).tag(opt)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: vm.windowRange) { _ in
                    vm.refresh()
                }

                Menu {
                    Button("复制 Markdown 报告", action: { vm.copyMarkdownReport() })
                    Button("导出 Markdown 文件...", action: { vm.saveReportPanel(asJSON: false) })
                    Button("导出 JSON 数据...", action: { vm.saveReportPanel(asJSON: true) })
                } label: {
                    Label("导出", systemImage: "square.and.arrow.up")
                }

                Button {
                    vm.refresh()
                } label: {
                    if vm.isLoading {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(vm.isLoading)
            }
        }
    }
}
