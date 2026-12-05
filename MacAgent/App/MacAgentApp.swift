import AppKit
import SwiftUI
import WebKit

final class MacAgentLifecycle: NSObject, NSApplicationDelegate {
    private var timer:Timer?
    func applicationDidFinishLaunching(_ notification:Notification) {
        AutonomyManager.shared.refreshPermission()
        TunnelManager.shared.restore()
        let timer=Timer(timeInterval:2,repeats:true) { _ in
            Task { @MainActor in AutonomyManager.shared.tick(); WorkflowScheduler.shared.tick(); TunnelManager.shared.tick() }
        }
        RunLoop.main.add(timer,forMode:.common)
        self.timer=timer
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool {false}
    func applicationWillTerminate(_ notification:Notification) {timer?.invalidate();AutonomyManager.shared.shutdown();TunnelManager.shared.shutdown()}
}

/// Native macOS shell for a local editable WebKit interface.
@main
struct MacAgentApp: App {
    @NSApplicationDelegateAdaptor(MacAgentLifecycle.self) private var lifecycle
    @StateObject private var updater = UpdateManager()

    var body: some Scene {
        WindowGroup(id:"main") {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text("MacAgent v\(updater.currentVersion)")
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                    Text(updater.status)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Button("Проверить обновления") {
                        Task { await updater.check(silent: false) }
                    }
                    .disabled(updater.isChecking || updater.isDownloading)
                    if updater.showUpdatePrompt {
                        Button("Установить v\(updater.latestVersion)") {
                            if !WorkflowScheduler.shared.beginUpdate() {
                                updater.infoMessage = "Сначала остановите выполняющийся сценарий."
                                updater.showInfo = true
                            } else {
                                Task { @MainActor in
                                    defer { WorkflowScheduler.shared.endUpdate() }
                                    await updater.installUpdate()
                                }
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(updater.isChecking || updater.isDownloading)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 7)
                .background(Color(nsColor: .windowBackgroundColor))

                WebMacAgentView()
            }
            .frame(minWidth: 820, minHeight: 540)
            .task { await updater.checkOnLaunch() }
            .alert("Обновление MacAgent", isPresented: $updater.showInfo) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(updater.infoMessage)
            }
        }
        .defaultSize(width: 1250, height: 800)
        MenuBarExtra("MacAgent",systemImage:"gearshape.2") {AgentMenu()}
    }
}

struct AgentMenu: View {
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Button("Открыть MacAgent") {
            if let window=NSApplication.shared.windows.first(where:{$0.isVisible && $0.canBecomeKey}) {
                window.makeKeyAndOrderFront(nil)
            } else {openWindow(id:"main")}
            NSApplication.shared.activate(ignoringOtherApps:true)
        }
        Button("Пауза планировщика") {
            do {try WorkflowScheduler.shared.setEnabled(false)}
            catch {
                let alert=NSAlert();alert.messageText=error.localizedDescription;alert.runModal()
            }
        }
        Button("Остановить все сценарии") {Task { @MainActor in WorkflowScheduler.shared.stopAll() }}
        Button("Отключить туннель") {TunnelManager.shared.stop()}
        Divider()
        Button("Выйти") {NSApplication.shared.terminate(nil)}
    }
}

struct WebMacAgentView: NSViewRepresentable {
    func makeCoordinator() -> LocalNavigation { LocalNavigation() }
    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.addScriptMessageHandler(context.coordinator.bridge, contentWorld: .page, name: "macAgent")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.uiDelegate = context.coordinator
        view.navigationDelegate = context.coordinator
        do {
            let runtime = try Runtime.prepare()
            context.coordinator.root = runtime
            context.coordinator.bridge.root = runtime
            view.loadFileURL(runtime.appendingPathComponent("app.html"), allowingReadAccessTo: runtime)
        } catch {
            let message = error.localizedDescription.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            view.loadHTMLString("<h2>Ошибка загрузки интерфейса</h2><pre>\(message)</pre>", baseURL: nil)
        }
        return view
    }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
    static func dismantleNSView(_ nsView: WKWebView, coordinator: LocalNavigation) {
        nsView.configuration.userContentController.removeScriptMessageHandler(forName: "macAgent", contentWorld: .page)
    }
}

final class LocalNavigation: NSObject, WKNavigationDelegate, WKUIDelegate {
    let bridge = BrowserBridge()
    var root: URL?
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        guard frame.isMainFrame else { completionHandler(false); return }
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "Продолжить")
        alert.addButton(withTitle: "Отмена")
        completionHandler(alert.runModal() == .alertFirstButtonReturn)
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        if url.absoluteString == "about:blank" { decisionHandler(.allow); return }
        guard url.isFileURL, let root,
              url.resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path + "/") else {
            decisionHandler(.cancel); return
        }
        decisionHandler(.allow)
    }
}
