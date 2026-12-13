import AppKit
import Darwin
import DisplayAppCore
import DisplayAppServices
import Foundation
import InputConfiguration
import SwiftUI

@main
struct DisplayerEntry {
    @MainActor static func main() {
        signal(SIGPIPE, SIG_IGN) // 취소된 작업 pipe는 앱 종료 대신 오류로 처리한다.
        let args = Array(CommandLine.arguments.dropFirst())
        if args.first == "--app-worker" || args.first == "--display-worker" {
            guard args.count == 2, let nonce = UUID(uuidString: args[1]) else { exit(64) }
            if args.first == "--display-worker" { AppWorkerHost.adjust(nonce: nonce) }
            else { AppWorkerHost.run(nonce: nonce) }; return
        }
        let preview = args.count == 2 && args.contains("--read-only") && (args.contains("--preview-menu") || args.contains("--preview-settings"))
        guard args.isEmpty || args == ["--read-only"] || preview || args.allSatisfy({ $0.hasPrefix("-psn_") }) else { exit(64) }
        if args.contains("--read-only") { setenv("DISPLAYER_DISABLE_WRITES", "1", 1) }
        NSApplication.shared.setActivationPolicy(.accessory)
        DisplayerMenuApp.main()
    }
}

@MainActor
private final class AppEnvironment {
    static let shared = AppEnvironment()
    let catalog: DisplayCatalog
    let coordinator: DisplayCoordinator
    private var observers: [NSObjectProtocol] = []
    private var recovery: Task<Void, Never>?
    private var statusItem: NSStatusItem?
    private let panel = NSPopover()
    var openPreferences: (() -> Void)?
    private init() {
        let catalog = DisplayCatalog(); self.catalog = catalog
        let client = AppWorkerClient(executable: Bundle.main.executableURL!)
        let coordinator = DisplayCoordinator(catalog: catalog, backend: client,
            readOnly: ProcessInfo.processInfo.environment["DISPLAYER_DISABLE_WRITES"] == "1")
        self.coordinator = coordinator
        catalog.onChange { [weak self] in
            Task { @MainActor in
                self?.coordinator.connectionDidChange()
                self?.scheduleRecovery()
            }
        }
        for event in [NSWorkspace.didWakeNotification, NSWorkspace.willSleepNotification] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: event, object: nil, queue: .main) { [weak catalog] _ in catalog?.invalidate() })
        }
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in client.cancelAll() })
    }
    func start() {
        panel.behavior = .transient
        let host = NSHostingController(rootView: MenuPanelView(openSettings: { [weak self] in
            self?.panel.performClose(nil)
            self?.openPreferences?()
        }).environment(coordinator).modifier(AppLocale()))
        host.sizingOptions = [.preferredContentSize]
        panel.contentViewController = host
        trackVisibility()
        Task {
            await coordinator.refresh(queryInputs: false)
            if coordinator.readOnly, CommandLine.arguments.contains("--preview-menu") {
                // 실제 메뉴 막대 버튼이 등록된 뒤 같은 클릭 경로로 패널을 점검한다.
                for _ in 0..<100 {
                    if let button = statusItem?.button, button.window?.isVisible == true, (button.window?.frame.height ?? 0) > 0 {
                        togglePanel()
                        try? await Task.sleep(for: .milliseconds(350))
                        print("메뉴 막대 패널 표시:", panel.isShown, "크기:", panel.contentSize)
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(100))
                }
                print("메뉴 막대 점검 시간 초과 · 외장 화면 수:", coordinator.displays.count, "항목 생성:", statusItem != nil)
            }
        }
        scheduleRecovery()
        if coordinator.readOnly {
            if CommandLine.arguments.contains("--preview-settings") { openPreferences?() }
        }
    }
    private func scheduleRecovery() {
        recovery?.cancel()
        recovery = Task {
            // 로그인·복귀 직후 WindowServer가 외장 화면을 늦게 보고하는 경우만 다시 열거한다.
            for delay in [1, 2, 5] {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard coordinator.displays.isEmpty else { return }
                await coordinator.refresh(queryInputs: false)
            }
        }
    }
    private func trackVisibility() {
        let visible = withObservationTracking {
            coordinator.showsMenuIcon
        } onChange: { [weak self] in
            Task { @MainActor in self?.trackVisibility() }
        }
        if visible, statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.image = NSImage(systemSymbolName: "display", accessibilityDescription: "Displayer")
            item.button?.target = self
            item.button?.action = #selector(togglePanel)
            item.isVisible = true
            statusItem = item
        } else if !visible, let item = statusItem {
            panel.performClose(nil)
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }
    @objc private func togglePanel() {
        guard let button = statusItem?.button else { return }
        if panel.isShown { panel.performClose(nil) }
        else {
            if let view = panel.contentViewController?.view { panel.contentSize = view.fittingSize }
            NSApp.activate(ignoringOtherApps: true)
            panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
    }

}

private final class ReopenDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) { AppEnvironment.shared.start() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows visible: Bool) -> Bool {
        if !visible { AppEnvironment.shared.openPreferences?() }
        return false
    }
}

private struct DisplayerMenuApp: App {
    @NSApplicationDelegateAdaptor(ReopenDelegate.self) private var delegate
    @Environment(\.openWindow) private var openWindow
    private let environment = AppEnvironment.shared
    var body: some Scene {
        let language = InterfacePreferences.shared.language
        let _ = environment.openPreferences = {
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: "settings")
        }
        Window(language.title("Displayer 설정"), id: "settings") {
            SettingsRootView().environment(environment.coordinator).modifier(AppLocale())
        }
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .windowResizability(.contentMinSize)
        .defaultSize(width: 600, height: 405)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button(language.title("설정…")) { environment.openPreferences?() }.keyboardShortcut(",")
            }
        }
        WindowGroup(language.title("입력 소스 관리"), for: DisplayKey.self) { $key in
            if let key { InputManagementView(key: key).environment(environment.coordinator).modifier(AppLocale()) }
        }.defaultSize(width: 720, height: 430).defaultLaunchBehavior(.suppressed)
    }
}
