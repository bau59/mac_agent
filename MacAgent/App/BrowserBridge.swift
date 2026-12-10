import AppKit
import Foundation
import WebKit

/// Only the top-level local application document may call this explicit API.
/// There is no remote endpoint, shell bridge, cookie API or credential store.
final class BrowserBridge: NSObject, WKScriptMessageHandlerWithReply {
    var root: URL?
    private let browser = SafariController()
    private var busy = false
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard message.frameInfo.isMainFrame, let root,
              let page = message.frameInfo.request.url, page.isFileURL,
              page.resolvingSymlinksInPath().path == root.appendingPathComponent("app.html").resolvingSymlinksInPath().path,
              let request = message.body as? [String:Any], let action = request["action"] as? String else {
            replyHandler(nil, "Запрос отклонён."); return
        }
        let scheduler=WorkflowScheduler.shared
        if scheduler.updateInProgress && !["workflow.status","history.list","history.get","scheduler.status"].contains(action) {
            replyHandler(nil,"Устанавливается обновление.");return
        }
        if WorkflowScheduler.shared.hasClaim && !["workflow.status","workflow.stop","workflow.start","workflow.list","workflow.save","workflow.delete","workflow.validate","workflow.authoring.copy","attachment.pick","api.drafts.list","api.drafts.get","api.drafts.delete","service.list","prompt.list","history.list","history.get","scheduler.status","scheduler.enabled","scheduler.toggle","scheduler.remove","scheduler.delete","scheduler.add","scheduler.enqueue","scheduler.startQueued","event.add","event.toggle","event.delete","api.status","api.edits.set","api.disable","tunnel.status","tunnel.stop","monitor.status","monitor.summary","autonomy.status"].contains(action) {
            replyHandler(nil, "Сценарий выполняется. Дождитесь завершения или остановите его."); return
        }
        if ["workflow.start","workflow.stop","history.resume","scheduler.startQueued"].contains(action) {
            Task { @MainActor in
                do {
                    let scheduler=WorkflowScheduler.shared
                    if action=="scheduler.startQueued" {
                        guard let id=request["id"] as? String else {throw AgentError.message("Нет ID задания.")}
                        replyHandler(try scheduler.startQueued(id:id),nil)
                    } else if action == "workflow.stop" {
                        guard let id=request["id"] as? String else {throw AgentError.message("Выберите конкретный запуск.")}
                        try scheduler.stop(id:id)
                        replyHandler(scheduler.runStatus(id:id),nil)
                    } else if action=="history.resume" {
                        guard let id=request["id"] as? String else {throw AgentError.message("Нет ID запуска.")}
                        replyHandler(try scheduler.resume(id:id),nil)
                    } else {
                        guard let raw = request["source"] as? String else { throw AgentError.message("Нет JSON сценария.") }
                        replyHandler(try scheduler.startNow(source:raw),nil)
                    }
                } catch { replyHandler(nil,error.localizedDescription) }
            }
            return
        }
        guard !busy else { replyHandler(nil, "Другая операция выполняется."); return }
        busy = true
        defer { busy = false }
        do { replyHandler(try dispatch(action, request), nil) }
        catch { replyHandler(nil, error.localizedDescription) }
    }
    private func store() throws -> SessionStore {
        let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                              appropriateFor: nil, create: true)
            .appendingPathComponent("MacAgent/sessions", isDirectory: true)
        return SessionStore(directory: dir)
    }
    private func serviceStore() throws -> AIServiceStore {
        let dir = try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
            .appendingPathComponent("MacAgent/services",isDirectory:true)
        return AIServiceStore(directory:dir)
    }
    private func historyStore() throws -> RunHistoryStore {
        let dir = try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
            .appendingPathComponent("MacAgent/runs",isDirectory:true)
        return RunHistoryStore(directory:dir)
    }
    private func workflowStore() throws -> WorkflowStore {
        let dir = try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
            .appendingPathComponent("MacAgent/workflows",isDirectory:true)
        return WorkflowStore(directory:dir)
    }
    private func object<T: Encodable>(_ value: T) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
    }
    private func dispatch(_ action: String, _ input: [String:Any]) throws -> Any {
        func string(_ key: String) throws -> String {
            guard let value = input[key] as? String else { throw AgentError.message("Не указан параметр: \(key)") }
            return value
        }
        func number(_ key: String) throws -> Int {
            guard let value = input[key] as? Int, value >= 0, value <= Int(Int32.max) else { throw AgentError.message("Неверный параметр: \(key)") }
            return value
        }
        func uuid() throws -> UUID {
            guard let id = UUID(uuidString: try string("id")) else { throw AgentError.message("Неверный ID сессии.") }
            return id
        }
        switch action {
        case "autonomy.status":return AutonomyManager.shared.status()
        case "autonomy.login":
            guard let enabled=input["enabled"] as? Bool else {throw AgentError.message("Неверный параметр.")}
            try AutonomyManager.shared.login(enabled);return AutonomyManager.shared.status()
        case "autonomy.preferences":
            guard let awake=input["awake"] as? Bool,let tunnelAwake=input["tunnelAwake"] as? Bool,let repair=input["repair"] as? Bool else {throw AgentError.message("Неверные параметры.")}
            AutonomyManager.shared.preferences(awake:awake,tunnelAwake:tunnelAwake,repair:repair);return AutonomyManager.shared.status()
        case "autonomy.notifications":
            guard let enabled=input["enabled"] as? Bool else {throw AgentError.message("Неверный параметр.")}
            AutonomyManager.shared.notifications(enabled);return true
        case "monitor.status":
            let run=WorkflowScheduler.shared.runStatus().filter{["id","name","state","executed","phase","step","diagnostic","taskOutcome"].contains($0.key)}
            return ["run":run,"scheduler":try WorkflowScheduler.shared.status(),"tunnel":TunnelManager.shared.status(),"api":LocalAPI.shared.status(),"autonomy":AutonomyManager.shared.status()]
        case "monitor.summary":
            let store=try historyStore()
            try WorkflowEngine.shared.prepareHistory(store)
            return MonitorMetrics.summarize(try store.list())
        case "project.list": return try object(WorkspaceStore.local().list())
        case "project.save": try WorkspaceStore.local().save(string("source"));return true
        case "project.delete": try WorkspaceStore.local().remove(string("projectID"));return true
        case "project.export": return try object(WorkspaceStore.local().export(string("projectID")))
        case "project.import": return try WorkspaceStore.local().importPackage(string("source"))
        case "project.imports": return try WorkspaceStore.local().imports()
        case "project.imported": return try object(WorkspaceStore.local().imported(string("id")))
        case "project.apply":
            let store=try WorkspaceStore.local(),package=try store.imported(string("id"))
            let kind=try string("kind"),resource=try string("resource")
            let alert=NSAlert()
            alert.messageText="Применить ресурс из импортированного пакета?"
            alert.informativeText="Ресурс: \(resource). Существующие сценарии и группы не перезаписываются. Промпт создаёт локальную версию, профиль сервиса сохраняется только как черновик. Никакой код не запускается."
            alert.addButton(withTitle:"Применить");alert.addButton(withTitle:"Отмена")
            guard alert.runModal() == .alertFirstButtonReturn else {return false}
            guard !WorkflowScheduler.shared.isRunning,!WorkflowScheduler.shared.hasClaim,!WorkflowScheduler.shared.updateInProgress else {throw AgentError.message("Дождитесь завершения операции.")}
            switch kind {
            case "project":
                guard resource==package.workspace.id,!(try store.list()).contains(where:{$0.id==resource}) else {throw AgentError.message("Группа уже существует или не найдена.")}
                try store.save(String(decoding:JSONEncoder().encode(package.workspace),as:UTF8.self))
            case "workflow":
                guard let raw=package.workflows[resource],try workflowStore().list()[resource]==nil else {throw AgentError.message("Сценарий уже существует или не найден.")}
                try workflowStore().save(raw)
            case "prompt":
                let version=try number("version")
                guard let entry=package.prompts.first(where:{$0.definition.id==resource && $0.version==version}) else {throw AgentError.message("Версия не найдена.")}
                _=try PromptLibrary.local().create(String(decoding:JSONEncoder().encode(entry.definition),as:UTF8.self))
            case "service":
                guard let profile=package.services.first(where:{$0.id==resource}) else {throw AgentError.message("Профиль не найден.")}
                _=try AdapterStudio.local().importDraft(profile)
            default:throw AgentError.message("Неизвестный тип ресурса.")
            }
            return true
        case "project.import.delete": try WorkspaceStore.local().deleteImport(string("id"));return true
        case "studio.repair":
            let record=try historyStore().get(string("id"))
            return try AdapterStudio.local().createRepair(record:record).uuidString
        case "studio.capture":
            let studio=try AdapterStudio.local(),id=try uuid(),task=try studio.task(id)
            let url=try string("url")
            guard let source=URL(string:task.startURL),let target=URL(string:url),
                  target.scheme?.lowercased()=="https",source.host?.lowercased()==target.host?.lowercased(),
                  (source.port ?? 443)==(target.port ?? 443) else {throw AgentError.message("Вкладка не соответствует домену задачи.")}
            // Fixed script only. No text, IDs, classes, URLs, form values or HTML serialization.
            let script="""
            const roles=new Set(['button','textbox','dialog','main','article','list','listitem','status','alert','log','form','region','search','navigation']);
            const types=new Set(['text','search','email','password','submit','button','checkbox','radio','file','hidden','number']);
            const nodes=Array.from(document.querySelectorAll('button,input,textarea,[contenteditable],[role],main,article,form')).slice(0,200);
            return nodes.map(n=>({tag:n.tagName.toLowerCase(),role:roles.has(n.getAttribute('role'))?n.getAttribute('role'):'',type:types.has(n.getAttribute('type'))?n.getAttribute('type'):'',editable:n.isContentEditable,disabled:n.hasAttribute('disabled'),hidden:n.hidden}));
            """
            let value=try browser.javascript(windowID:number("windowID"),index:number("index"),expectedURL:url,source:script)
            guard let rows=value as? [[String:Any]],rows.count<=200 else {throw AgentError.message("Неверный снимок DOM.")}
            // Reconstruct from allowlisted primitive values rather than trusting page output.
            let tags:Set<String>=["button","input","textarea","div","span","main","article","form","section","p","li","ul","ol","a","label","aside","header","footer"]
            let roles:Set<String>=["button","textbox","dialog","main","article","list","listitem","status","alert","log","form","region","search","navigation"]
            let types:Set<String>=["text","search","email","password","submit","button","checkbox","radio","file","hidden","number"]
            let clean=rows.map{row -> [String:Any] in
                let tag=row["tag"] as? String ?? "",role=row["role"] as? String ?? "",type=row["type"] as? String ?? ""
                return ["tag":tags.contains(tag) ? tag:"other","role":roles.contains(role) ? role:"","type":types.contains(type) ? type:"",
                        "editable":row["editable"] as? Bool ?? false,"disabled":row["disabled"] as? Bool ?? false,"hidden":row["hidden"] as? Bool ?? false]
            }
            let data=try JSONSerialization.data(withJSONObject:clean,options:[.sortedKeys])
            try studio.saveSnapshot(id,structure:String(decoding:data,as:UTF8.self))
            return true
        case "data.list": return try DataStore.local().list()
        case "data.get": return try DataStore.local().get(string("namespace"),string("key"))
        case "data.put":
            let raw=try string("source")
            guard raw.utf8.count<=1_000_000 else {throw AgentError.message("JSON превышает 1 МБ.")}
            let value=try JSONSerialization.jsonObject(with:Data(raw.utf8),options:.fragmentsAllowed)
            try DataStore.local().put(string("namespace"),string("key"),value:value);return true
        case "data.delete":
            try DataStore.local().remove(string("namespace"),string("key"),allowArchive:true);return true
        case "prompt.list":
            let encoder=JSONEncoder();encoder.dateEncodingStrategy = .secondsSince1970
            return try JSONSerialization.jsonObject(with:encoder.encode(PromptLibrary.local().list()))
        case "prompt.create":
            let version=try PromptLibrary.local().create(string("source"))
            return ["id":version.definition.id,"version":version.version]
        case "studio.list": return try object(AdapterStudio.local().load())
        case "studio.create":
            try AdapterStudio.local().create(serviceID:string("serviceID"),url:string("url"),instructions:string("instructions"));return true
        case "studio.share":
            guard let enabled=input["enabled"] as? Bool else {throw AgentError.message("Не указан enabled.")}
            if enabled {
                let alert=NSAlert()
                alert.messageText="Разрешить MCP доступ к задаче?"
                alert.informativeText="Внешний агент увидит URL, описание задачи и сохранённую структуру DOM, если она есть. Сможет присылать черновики. Код не исполняется."
                alert.addButton(withTitle:"Разрешить");alert.addButton(withTitle:"Отмена")
                guard alert.runModal() == .alertFirstButtonReturn else {return false}
            }
            try AdapterStudio.local().share(uuid(),enabled:enabled);return true
        case "studio.delete":
            try AdapterStudio.local().remove(uuid());return true
        case "studio.submit":
            return try AdapterStudio.local().submit(taskID:uuid(),raw:string("source"),remote:false).uuidString
        case "studio.current":
            let studio=try AdapterStudio.local()
            if let profile=try studio.current(serviceID:string("serviceID")) {return try object(profile)}
            return NSNull()
        case "studio.test.inspect","studio.test.send":
            let studio=try AdapterStudio.local(),id=try uuid()
            let candidate=try (input["backup"] as? Bool==true) ? studio.backup(id) : studio.draft(id)
            let profile=candidate.profile,url=try string("url")
            guard profile.allows(url) else {throw AgentError.message("Вкладка не соответствует HTTPS origin профиля.")}
            let send=action=="studio.test.send"
            if send,profile.prepare != nil {throw AgentError.message("Этот профиль использует двухэтапную отправку. Проверьте его отдельным тестовым сценарием ai.ask; прямой тест send отключён.")}
            let prompt=send ? try string("prompt") : ""
            if send {
                guard !prompt.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,prompt.utf8.count<=16_000 else {throw AgentError.message("Введите тестовый промпт до 16 КБ.")}
            }
            let alert=NSAlert()
            alert.messageText=send ? "Отправить один тестовый промпт?" : "Выполнить тест inspect?"
            alert.informativeText="Будет выполнен JavaScript черновика на выбранной вкладке \(profile.startURL). Даже inspect технически может изменять страницу. Проверьте код и используйте отдельный тестовый чат. Отправка не повторяется автоматически."
            alert.addButton(withTitle:"Выполнить тест");alert.addButton(withTitle:"Отмена")
            guard alert.runModal() == .alertFirstButtonReturn else {return ["cancelled":true]}
            guard !WorkflowScheduler.shared.isRunning,!WorkflowScheduler.shared.hasClaim,!WorkflowScheduler.shared.updateInProgress else {throw AgentError.message("Дождитесь завершения операции.")}
            let windowID=try number("windowID"),index=try number("index")
            let observation=try AIObservation(browser.javascript(windowID:windowID,index:index,expectedURL:url,source:profile.inspect))
            if !send {
                return ["ready":observation.ready,"busy":observation.busy,"count":observation.count,"textPreview":String(observation.text.prefix(4000))]
            }
            guard observation.ready,!observation.busy else {throw AgentError.message("Тестовая страница не готова. Отправки не было.")}
            let data=try JSONSerialization.data(withJSONObject:["prompt":prompt])
            let json=String(decoding:data,as:UTF8.self)
            let literal=String(decoding:try JSONSerialization.data(withJSONObject:json,options:.fragmentsAllowed),as:UTF8.self)
            let script="const input = JSON.parse("+literal+");\n"+profile.send
            do {
                let value=try browser.javascript(windowID:windowID,index:index,expectedURL:url,source:script)
                guard let result=value as? [String:Any],result["sent"] as? Bool==true else {throw AgentError.message("Нет подтверждения отправки.")}
                return ["sent":true,"baseline":observation.count,"note":"Проверьте новый ответ вручную. Не повторяйте отправку."]
            } catch {throw AgentError.message("Результат тестовой отправки неопределён. Проверьте чат; автоматического повтора нет.")}
        case "studio.activate","studio.rollback":
            let studio=try AdapterStudio.local(),id=try uuid()
            let candidate=try action=="studio.activate" ? studio.draft(id) : studio.backup(id)
            let alert=NSAlert()
            alert.messageText="Активировать версию \(candidate.profile.id)?"
            alert.informativeText="Код будет доступен будущим сценариям и сможет действовать от вашего имени на \(candidate.profile.startURL). Проверка структуры не доказывает безопасность или работоспособность. Активируйте только проверенный код. Уже сохранённые расписания и MCP-разрешения не обновятся."
            alert.addButton(withTitle:"Активировать");alert.addButton(withTitle:"Отмена")
            guard alert.runModal() == .alertFirstButtonReturn else {return false}
            guard !WorkflowScheduler.shared.isRunning,!WorkflowScheduler.shared.hasClaim,!WorkflowScheduler.shared.updateInProgress else {throw AgentError.message("Дождитесь завершения операции.")}
            try studio.activate(candidate);return true
        case "tunnel.status": return TunnelManager.shared.status()
        case "tunnel.setup":
            guard let names=input["names"] as? [String],let reports=input["reports"] as? Bool else {throw AgentError.message("Неверные разрешения.")}
            try TunnelManager.shared.setup(names:names,reports:reports,automatic:input["automatic"] as? Bool ?? false);return TunnelManager.shared.status()
        case "tunnel.stop": TunnelManager.shared.stop();return TunnelManager.shared.status()
        case "tunnel.forget": try TunnelManager.shared.forget();return true
        case "api.status": return LocalAPI.shared.status()
        case "api.edits.set":
            guard let names=input["names"] as? [String] else{throw AgentError.message("Неверный список сценариев.")}
            let api=LocalAPI.shared,session=api.permissionSession
            if !names.isEmpty {
                guard Set(names).count==names.count,Set(names).isSubset(of:Set(api.approvedJobs().map(\.name))) else{
                    throw AgentError.message("Сначала разрешите запуск выбранных сценариев.")
                }
                let alert=NSAlert()
                alert.messageText="Разрешить MCP напрямую изменять сценарии?"
                alert.informativeText="Выбранные сценарии: "+names.joined(separator:", ")+"\nКлиент сможет читать JSON, менять шаги (включая код и действия в Safari), восстанавливать резервные копии и запускать исправленные версии от вашего имени. Разрешение только на текущий сеанс API. Сохранённое автоподключение при следующем запуске приложения будет выключено."
                alert.addButton(withTitle:"Разрешить");alert.addButton(withTitle:"Отмена")
                guard alert.runModal() == .alertFirstButtonReturn else{return api.status()}
                guard !WorkflowScheduler.shared.updateInProgress,session==api.permissionSession else{throw AgentError.message("Подключение изменилось.")}
                try api.allowEdits(names,session:session)
                TunnelManager.shared.clearPersistentConsentForEdits()
            } else {try api.allowEdits([],session:session)}
            return api.status()
        case "api.drafts.enable":
            guard let enabled=input["enabled"] as? Bool else {throw AgentError.message("Неверное разрешение.")}
            if enabled {
                let alert=NSAlert()
                alert.messageText="Разрешить приём черновиков MCP?"
                alert.informativeText="Внешний клиент сможет передать до 10 черновиков. Они не сохраняются как сценарии, не запускаются и не получают разрешение API. Разрешение действует до отключения API."
                alert.addButton(withTitle:"Разрешить");alert.addButton(withTitle:"Отмена")
                guard alert.runModal() == .alertFirstButtonReturn else {return LocalAPI.shared.status()}
            }
            try LocalAPI.shared.allowDrafts(enabled);return LocalAPI.shared.status()
        case "api.drafts.list": return LocalAPI.shared.localDrafts()
        case "api.drafts.get": return try LocalAPI.shared.localDraft(string("id"))
        case "api.drafts.delete": try LocalAPI.shared.removeDraft(string("id"));return true
        case "workflow.authoring.copy":
            let prompt=try LocalAPI.authoringPrompt()
            NSPasteboard.general.clearContents()
            guard NSPasteboard.general.setString(prompt,forType:.string) else {throw AgentError.message("Не удалось скопировать промпт.")}
            return true
        case "api.enable":
            guard let names=input["names"] as? [String],let reports=input["reports"] as? Bool else {throw AgentError.message("Неверные разрешения API.")}
            try LocalAPI.shared.enable(names:names,reports:reports);return LocalAPI.shared.status()
        case "api.disable": TunnelManager.shared.stop();return LocalAPI.shared.status()
        case "event.add": try WorkflowScheduler.shared.addEvent(from:string("from"),outcome:string("outcome"),source:string("source"));return true
        case "event.toggle":
            guard let enabled=input["enabled"] as? Bool else {throw AgentError.message("Не указан enabled.")}
            try WorkflowScheduler.shared.toggleEvent(id:uuid(),enabled:enabled);return true
        case "event.delete": try WorkflowScheduler.shared.deleteEvent(id:uuid());return true
        case "scheduler.status": return try WorkflowScheduler.shared.status()
        case "scheduler.parallelLimit": try WorkflowScheduler.shared.setParallelLimit(number("limit"));return true
        case "scheduler.enabled":
            guard let enabled=input["enabled"] as? Bool else {throw AgentError.message("Не указан enabled.")}
            try WorkflowScheduler.shared.setEnabled(enabled);return true
        case "scheduler.add":
            let kind=try string("kind")
            let rule:ScheduleRule
            if kind=="interval" {rule=ScheduleRule(kind:kind,seconds:try number("seconds"),hour:nil,minute:nil)}
            else if kind=="daily" {rule=ScheduleRule(kind:kind,seconds:nil,hour:try number("hour"),minute:try number("minute"))}
            else {throw AgentError.message("Неизвестный тип расписания.")}
            try WorkflowScheduler.shared.add(source:string("source"),rule:rule,continueOnError:input["continueOnError"] as? Bool ?? false);return true
        case "scheduler.toggle":
            guard let enabled=input["enabled"] as? Bool else {throw AgentError.message("Не указан enabled.")}
            try WorkflowScheduler.shared.toggle(id:uuid(),enabled:enabled);return true
        case "scheduler.delete": try WorkflowScheduler.shared.delete(id:uuid());return true
        case "scheduler.enqueue": try WorkflowScheduler.shared.enqueue(source:string("source"),continueOnError:input["continueOnError"] as? Bool ?? false);return true
        case "scheduler.remove": try WorkflowScheduler.shared.remove(id:uuid());return true
        case "history.list":
            let store=try historyStore()
            try WorkflowEngine.shared.prepareHistory(store)
            return try store.list()
        case "history.get":
            let store=try historyStore()
            try WorkflowEngine.shared.prepareHistory(store)
            var record=try store.get(string("id"))
            // Return only the eligibility result, never duplicate adapter source in the UI.
            do {_ = try WorkflowRecovery(record);record["canResume"]=true}
            catch {record["canResume"]=false;record["resumeReason"]=error.localizedDescription}
            record.removeValue(forKey:"frozenProfiles")
            return record
        case "history.delete":
            let store=try historyStore()
            try WorkflowEngine.shared.prepareHistory(store)
            try store.delete(string("id")); return true
        case "attachment.pick":
            guard !WorkflowScheduler.shared.updateInProgress else {throw AgentError.message("Устанавливается обновление.")}
            let panel=NSOpenPanel()
            panel.title="Вложения ChatGPT"
            panel.message="Выбранные файлы копируются в MacAgent и будут отправляться в ChatGPT при запуске сценария. До 20 МБ на файл, 50 МБ на сообщение."
            panel.canChooseFiles=true;panel.canChooseDirectories=false;panel.allowsMultipleSelection=true
            guard panel.runModal() == .OK else{return [] as [[String:Any]]}
            guard !WorkflowScheduler.shared.updateInProgress else {throw AgentError.message("Устанавливается обновление.")}
            return try AIFileStore.local().importFiles(panel.urls).map(\.object)
        case "service.list": return try object(serviceStore().list())
        case "service.save": try serviceStore().save(string("source")); return true
        case "service.delete": try serviceStore().delete(string("id")); return true
        case "workflow.list": return try workflowStore().list()
        case "workflow.save":
            let raw=try string("source"),plan=try WorkflowPlan(raw)
            guard !WorkflowScheduler.shared.isActive(name:plan.name) else {throw AgentError.message("Нельзя перезаписать выполняющийся сценарий. Сохраните под другим именем.")}
            let store=try workflowStore()
            if input.keys.contains("expectedSource") {
                guard input["expectedSource"] is NSNull || input["expectedSource"] is String else {throw AgentError.message("Неверная ожидаемая версия.")}
                try store.saveChecked(raw,expectedSource:input["expectedSource"] as? String)
            } else {try store.save(raw)}
            return true
        case "workflow.delete":
            let name=try string("name")
            guard !WorkflowScheduler.shared.isActive(name:name) else {throw AgentError.message("Нельзя удалить выполняющийся сценарий.")}
            try workflowStore().delete(name);return true
        case "workflow.validate": _ = try WorkflowPlan(string("source")); return true
        case "workflow.status": return WorkflowScheduler.shared.runStatus(id:input["id"] as? String)
        case "browser.list": return try object(browser.snapshot())
        case "browser.launch": try browser.launch(); return try object(browser.snapshot())
        case "tab.open":
            try browser.open(url: string("url"), windowID: number("windowID"))
            return try object(browser.snapshot())
        case "tab.select", "tab.close":
            try browser.tabAction(action == "tab.select" ? "select" : "close", windowID: number("windowID"), index: number("index"), expectedURL: string("url"))
            return try object(browser.snapshot())
        case "js.execute":
            return ["value": try browser.javascript(windowID: number("windowID"), index: number("index"), expectedURL: string("url"), source: string("source"))]
        case "session.list": return try object(store().list())
        case "session.save":
            return try object(store().save(name: string("name"), snapshot: browser.snapshot()))
        case "session.restore":
            return ["opened": try browser.restore(store().get(uuid()))]
        case "session.delete":
            try store().delete(uuid()); return true
        default: throw AgentError.message("Неизвестная команда.")
        }
    }
}
