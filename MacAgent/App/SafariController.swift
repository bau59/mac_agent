import AppKit
import Foundation

/// Runs fixed Apple Events on the main thread (NSAppleScript requirement).
/// Window ID + tab position + expected URL guard against most stale references.
final class SafariController: WorkspaceSafari {
    func workspaceForRun() -> WorkflowBrowser {RunWorkspaceBrowser(backend:self)}
    var running: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").isEmpty }
    func launch() throws { _ = try run("launch") }
    func snapshot() throws -> BrowserSnapshot {
        guard running else { return BrowserSnapshot(running: false, windows: []) }
        let result = try run("list")
        var windows: [BrowserWindow] = []
        for i in 0..<result.numberOfItems {
            guard let w = result.atIndex(i + 1), w.numberOfItems == 3,
                  let id = w.atIndex(1), let active = w.atIndex(2), let rows = w.atIndex(3) else {
                throw AgentError.message("Safari вернул неизвестную структуру окон.")
            }
            var tabs: [BrowserTab] = []
            for j in 0..<rows.numberOfItems {
                guard let t = rows.atIndex(j + 1), t.numberOfItems == 3, let idx = t.atIndex(1) else {
                    throw AgentError.message("Safari вернул неизвестную структуру вкладок.")
                }
                tabs.append(BrowserTab(index: Int(idx.int32Value), title: t.atIndex(2)?.stringValue ?? "",
                                       url: t.atIndex(3)?.stringValue ?? ""))
            }
            windows.append(BrowserWindow(id: Int(id.int32Value), activeIndex: Int(active.int32Value), tabs: tabs))
        }
        return BrowserSnapshot(running: true, windows: windows)
    }
    func open(url: String, windowID: Int) throws {
        guard BrowserURL.allowed(url) else { throw AgentError.message("Требуется HTTP(S)-адрес без логина и пароля.") }
        _ = try run("open", windowID: windowID, payload: url)
    }
    func tabAction(_ action: String, windowID: Int, index: Int, expectedURL: String) throws {
        guard running else { throw AgentError.message("Safari не запущен.") }
        guard ["select", "close"].contains(action), windowID > 0, index > 0 else { throw AgentError.message("Неверная вкладка.") }
        _ = try run(action, windowID: windowID, index: index, expectedURL: expectedURL)
    }
    func javascript(windowID: Int, index: Int, expectedURL: String, source: String) throws -> Any {
        try evaluate(windowID:windowID,index:index,expectedURL:expectedURL,source:source)
    }
    private func evaluate(windowID:Int,index:Int,expectedURL:String,source:String,expectedCount:Int=0,selectTab:Bool=false) throws -> Any {
        guard running, windowID > 0, index > 0, BrowserURL.allowed(expectedURL) else { throw AgentError.message("Выберите открытую HTTP(S)-вкладку.") }
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, source.utf8.count <= 128_000 else { throw AgentError.message("Введите JavaScript до 128 КБ.") }
        // The user supplies a function body, not AppleScript. The returned envelope
        // is always JSON; asynchronous promises are deliberately not awaited.
        let js = """
        (() => { try {
          const value = (() => {
        \(source)
          })();
          if (value && typeof value.then === 'function') throw new Error('Promise не поддерживается: используйте синхронный код.');
          return JSON.stringify({ok:true,value:value===undefined?null:value});
        } catch(e) { return JSON.stringify({ok:false,error:String(e)}); } })()
        """
        let reply = try run(selectTab ? "workspaceJavaScript":"javascript", windowID: windowID, index: index, expectedURL: expectedURL, payload: js,expectedCount:expectedCount)
        guard let raw = reply.stringValue, raw.utf8.count <= 2_000_000,
              let data = raw.data(using: .utf8),
              let envelope = try JSONSerialization.jsonObject(with: data) as? [String:Any],
              let ok = envelope["ok"] as? Bool else {
            throw AgentError.message("Ответ JS отсутствует, превышает 2 МБ или не является JSON.")
        }
        guard ok else {
            let error=envelope["error"] as? String ?? "Ошибка JavaScript."
            if error=="Error: MACAGENT_WORKSPACE_DOCUMENT_PENDING" {throw WorkspaceDocumentPending()}
            if error=="Error: MACAGENT_WORKSPACE_MARKER_MISSING" {
                throw AgentError.message("Рабочая вкладка Safari потеряла оба маркера идентичности. Окно #"+String(windowID)+", вкладка "+String(index)+". Отправки не было.")
            }
            if error=="Error: MACAGENT_WORKSPACE_MARKER_FOREIGN" {
                throw AgentError.message("В рабочей вкладке Safari найден маркер другого агента. Окно #"+String(windowID)+", вкладка "+String(index)+". Отправки не было.")
            }
            if error=="Error: MACAGENT_WORKSPACE_STORAGE_UNAVAILABLE" {
                throw AgentError.message("Safari не разрешает проверить sessionStorage рабочей вкладки. Отправки не было.")
            }
            throw AgentError.message(error)
        }
        return envelope["value"] ?? NSNull()
    }
    func navigate(windowID:Int,index:Int,expectedURL:String,url:String) throws {
        guard running,windowID>0,index>0,BrowserURL.allowed(expectedURL),BrowserURL.allowed(url) else {throw AgentError.message("Неверный переход Safari.")}
        _=try run("navigate",windowID:windowID,index:index,expectedURL:expectedURL,payload:url)
    }
    func workflowOpen(url: String) throws -> Int {
        guard BrowserURL.allowed(url) else { throw AgentError.message("Требуется HTTP(S)-адрес.") }
        return Int(try run("newWindow", payload:url).int32Value)
    }
    func workspaceCreate() throws -> Int {
        Int(try run("workspaceCreate").int32Value)
    }
    func workspaceAppend(windowID:Int,expectedCount:Int,url:String) throws -> Int {
        guard BrowserURL.allowed(url),windowID>0,expectedCount>0 else{throw AgentError.message("Неверная новая вкладка.")}
        return Int(try run("workspaceAppend",windowID:windowID,payload:url,expectedCount:expectedCount).int32Value)
    }
    // This guard is also exercised in JavaScriptCore in SafariLiteralSmoke.
    // Separate a transient document load from a proven identity mismatch.
    static func workspaceGuard(url:String,token:String,claim:Bool) throws -> String {
        guard UUID(uuidString:token) != nil,BrowserURL.allowed(url) else{throw AgentError.message("Неверная идентичность вкладки.")}
        let address=String(decoding:try JSONEncoder().encode(url),as:UTF8.self)
        return """
        (() => {
          if(location.href!==new URL(\(address)).href || document.readyState==='loading') return 'DOCUMENT_PENDING';
          if(\(claim ? "true":"false") && document.readyState!=='complete') return 'DOCUMENT_PENDING';
          const key='macagent:workspace:v1', expected='\(token)', prefix='macagent-workspace:';
          const name=window.name||'', witness=prefix+expected;
          let current;
          try {current=sessionStorage.getItem(key);} catch(e){return 'STORAGE_UNAVAILABLE';}
          if(current!==null && current!==expected) return 'MARKER_FOREIGN';
          if(name.startsWith(prefix) && name!==witness) return 'MARKER_FOREIGN';
          // Only a freshly created slot may establish its first identity.
          // An already claimed slot can restore storage only with an independent
          // matching tab name. Never reclaim based on URL or position alone.
          if(current===null && !\(claim ? "true":"false") && name!==witness) return 'MARKER_MISSING';
          try {
            if(current===null) sessionStorage.setItem(key,expected);
            if(sessionStorage.getItem(key)!==expected) return 'STORAGE_UNAVAILABLE';
          } catch(e){return 'STORAGE_UNAVAILABLE';}
          // Do not overwrite an application-provided window.name.
          if(name==='') window.name=witness;
          return 'ok';
        })()
        """
    }
    func workspaceIdentity(windowID:Int,index:Int,expectedCount:Int,url:String,token:String,claim:Bool) throws -> Bool {
        let source="return "+(try Self.workspaceGuard(url:url,token:token,claim:claim))+";"
        let result=try evaluate(windowID:windowID,index:index,expectedURL:url,source:source,expectedCount:expectedCount,selectTab:claim)
        return result as? String == "ok"
    }
    func workspaceJavaScript(windowID:Int,index:Int,expectedCount:Int,url:String,token:String,source:String) throws -> Any {
        // Check and adapter execute in the same JS context. The payload is
        // unreachable on any failure, including a provisional navigation.
        let check=try Self.workspaceGuard(url:url,token:token,claim:false)
        let guarded="const __macAgentWorkspaceCheck="+check+";\nif(__macAgentWorkspaceCheck!=='ok') throw Error('MACAGENT_WORKSPACE_'+__macAgentWorkspaceCheck);\n"+source
        return try evaluate(windowID:windowID,index:index,expectedURL:url,source:guarded,expectedCount:expectedCount,selectTab:true)
    }
    func workspaceAction(_ action:String,windowID:Int,index:Int,expectedCount:Int,url:String,token:String,payload:String) throws {
        guard ["close","navigate","select"].contains(action),action != "navigate" || BrowserURL.allowed(payload) else{throw AgentError.message("Неверное действие рабочей вкладки.")}
        let check=try Self.workspaceGuard(url:url,token:token,claim:false)
        _=try run(action,windowID:windowID,index:index,expectedURL:url,payload:payload,expectedCount:expectedCount,identityScript:check)
    }
    func workspaceCloseAnchor(windowID:Int) throws {
        _=try run("workspaceCloseAnchor",windowID:windowID,expectedCount:1)
    }
    func restore(_ session: SavedSession) throws -> Int {
        guard !session.windows.isEmpty, session.windows.count <= 20, session.tabCount <= 200,
              session.windows.allSatisfy({ !$0.urls.isEmpty && $0.urls.allSatisfy(BrowserURL.allowed) &&
                  (1...$0.urls.count).contains($0.activeIndex) }) else { throw AgentError.message("Сессия содержит неверные адреса или превышает лимит.") }
        var opened = 0
        do {
            for window in session.windows {
                let id = Int(try run("newWindow", payload: window.urls[0]).int32Value)
                opened += 1
                guard id > 0 else { throw AgentError.message("Safari не вернул ID созданного окна.") }
                for url in window.urls.dropFirst() {
                    try open(url: url, windowID: id)
                    opened += 1
                }
                _ = try run("restoreSelect", windowID: id, index: window.activeIndex)
            }
            return opened
        } catch {
            throw AgentError.message("Восстановление прервано. Открыто вкладок: \(opened). Уже открытые вкладки не закрывались. \(error.localizedDescription)")
        }
    }
    private func run(_ operation: String, windowID: Int = 0, index: Int = 0, expectedURL: String = "", payload: String = "",expectedCount:Int=0,identityScript:String="") throws -> NSAppleEventDescriptor {
        guard let url = Bundle.main.url(forResource: "safari", withExtension: "applescript") else { throw AgentError.message("Не найден ресурс Safari.") }
        let handlers = try String(contentsOf: url, encoding: .utf8)
        let source = "on run\nreturn my dispatchCommand(\(try Self.literal(operation)), \(windowID), \(index), \(try Self.literal(expectedURL)), \(try Self.literal(payload)), \(expectedCount), \(try Self.literal(identityScript)))\nend run\n" + handlers
        guard let script = NSAppleScript(source: source) else { throw AgentError.message("Не удалось создать AppleScript.") }
        var details: NSDictionary?
        let result = script.executeAndReturnError(&details)
        if let details {
            let code = details[NSAppleScript.errorNumber] as? Int ?? 0
            let message = details[NSAppleScript.errorMessage] as? String ?? "Apple Events error"
            if message.contains("MACAGENT_WORKSPACE_DOCUMENT_PENDING") {throw WorkspaceDocumentPending()}
            if code == -1743 { throw AgentError.message("Разрешите MacAgent управлять Safari в Системных настройках → Конфиденциальность и безопасность → Автоматизация.") }
            if code == -1712 { throw AgentError.message("Safari не ответил вовремя. Действие могло выполниться; обновите список вкладок.") }
            throw AgentError.message("Safari (\(code)): \(message)")
        }
        return result
    }
    static func literal(_ text: String) throws -> String {
        guard !text.unicodeScalars.contains(where: { $0.value < 32 && ![9,10,13].contains($0.value) }) else {
            throw AgentError.message("Недопустимый управляющий символ.")
        }
        return "\"" + text.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\t", with: "\\t") + "\""
    }
}
