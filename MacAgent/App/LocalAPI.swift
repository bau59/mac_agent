import Foundation
import Darwin
import Dispatch

/// Same-user Unix socket, per-session token and explicitly frozen workflow grants.
/// No listener on TCP, no shell/JS endpoint, no automatic restart.
final class LocalAPI {
    static let shared=LocalAPI()
    private var listener:DispatchSourceRead?
    private var generation=UUID()
    private var token=""
    private var grants:[String:QueuedWorkflow]=[:]
    private var reports=false
    private var editable=Set<String>()
    private var priorGrants:[String:[QueuedWorkflow]]=[:]
    private var draftsEnabled=false
    private var drafts:[[String:String]]=[]
    private var requests:[String:[String:Any]]=[:]
    private let io=DispatchQueue(label:"macagent.local-api")
    private let capacity=DispatchSemaphore(value:4)
    private var socketPath:URL?
    private var tokenPath:URL?
    func status()->[String:Any] {
        ["enabled":listener != nil,"workflows":grants.keys.sorted(),"reports":reports,"draftsEnabled":draftsEnabled,"draftCount":drafts.count,"editableWorkflows":editable.sorted()]
    }
    // The authoring contract is packaged once; UI and MCP use exactly the same resource.
    static func authoringPrompt() throws -> String {
        guard let url=Bundle.main.url(forResource:"workflow-authoring",withExtension:"txt") else {
            throw AgentError.message("Не найден контракт генератора сценариев.")
        }
        return try String(contentsOf:url,encoding:.utf8)
    }
    func allowDrafts(_ enabled:Bool) throws {
        guard !enabled || listener != nil else {throw AgentError.message("Сначала подключите API или туннель.")}
        draftsEnabled=enabled
    }
    func localDrafts()->[[String:String]] {
        drafts.map { $0.filter { $0.key != "source" } }
    }
    func localDraft(_ id:String) throws -> String {
        guard let row=drafts.first(where:{$0["id"]==id}),let source=row["source"] else {throw AgentError.message("Черновик не найден.")}
        return source
    }
    func removeDraft(_ id:String) throws {
        guard let index=drafts.firstIndex(where:{$0["id"]==id}) else {throw AgentError.message("Черновик не найден.")}
        drafts.remove(at:index)
    }
    private func submitDraft(_ source:String) throws -> [String:Any] {
        guard draftsEnabled else {throw AgentError.message("Приём черновиков MCP не разрешён локально.")}
        guard !WorkflowScheduler.shared.updateInProgress else {throw AgentError.message("Устанавливается обновление.")}
        let plan=try WorkflowPlan(source)
        if let prior=drafts.first(where:{$0["source"]==source}),let id=prior["id"] {
            return ["draft_id":id,"name":plan.name,"state":"draft","executed":false,"saved":false]
        }
        guard drafts.count<10 else {throw AgentError.message("Лимит: 10 черновиков. Удалите ненужные локально.")}
        let id=UUID().uuidString
        drafts.append(["id":id,"name":plan.name,"source":source])
        return ["draft_id":id,"name":plan.name,"state":"draft","executed":false,"saved":false]
    }
    var permissionSession:UUID {generation}
    func allowEdits(_ names:[String],session:UUID) throws {
        guard generation==session else {throw AgentError.message("Подключение изменилось. Повторите подтверждение.")}
        guard Set(names).count==names.count,Set(names).isSubset(of:Set(grants.keys)),
              names.isEmpty || listener != nil else {throw AgentError.message("Редактировать можно только явно разрешённые сценарии.")}
        editable=Set(names)
    }
    private func workflowStore() throws -> WorkflowStore {
        WorkflowStore(directory:try LocalWire.directory().deletingLastPathComponent().appendingPathComponent("workflows",isDirectory:true))
    }
    private func editGrant(_ name:String) throws -> QueuedWorkflow {
        guard editable.contains(name),let grant=grants[name] else {throw AgentError.message("Нет отдельного разрешения на редактирование этого сценария.")}
        return grant
    }
    private func allowsRecord(_ record:[String:Any])->Bool {
        guard let name=record["name"] as? String,let grant=grants[name] else{return false}
        return ([grant]+(priorGrants[name] ?? [])).contains{
            WorkflowSnapshotIdentity.matches(raw:$0.source,profiles:$0.profiles,record:record)
        }
    }
    private func readWorkflow(_ name:String) throws -> [String:Any] {
        let grant=try editGrant(name)
        guard let source=try workflowStore().list()[name] else {throw AgentError.message("Сценарий не найден.")}
        return ["name":name,"source":source,"revision":WorkflowStore.revision(source),"approved_revision":WorkflowStore.revision(grant.source)]
    }
    @MainActor private func updateWorkflow(_ args:[String:Any]) throws -> [String:Any] {
        let name=try WorkflowPlan.text(args,"name"),expected=try WorkflowPlan.text(args,"expected_revision")
        let raw=try WorkflowPlan.text(args,"source"),grant=try editGrant(name)
        guard expected.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil else {throw AgentError.message("Неверная ревизия SHA-256.")}
        let scheduler=WorkflowScheduler.shared
        guard !scheduler.updateInProgress,!scheduler.isActive(name:name) else {
            throw AgentError.message("Сценарий выполняется или устанавливается обновление.")
        }
        let plan=try WorkflowPlan(raw)
        guard plan.name==name else {throw AgentError.message("Нельзя менять имя сценария через update.")}
        // Keep the profiles that were explicitly approved, not fresh local overrides.
        let profiles=Dictionary(uniqueKeysWithValues:grant.profiles.map{($0.id,$0)})
        try WorkflowEngine.validateServices(plan.steps,profiles:profiles)
        let revision=WorkflowStore.revision(raw)
        let replacesGrant=revision != WorkflowStore.revision(grant.source)
        if replacesGrant {
            guard (priorGrants[name]?.count ?? 0)<20 else {throw AgentError.message("Лимит 20 ревизий сценария за сеанс API. Переподключите API вручную.")}
        }
        let copy=try workflowStore().update(name:name,expectedRevision:expected,raw:raw)
        // Update only this name's session grant, after successful CAS and backup.
        // Old snapshots retain report access for the current session.
        if replacesGrant {
            priorGrants[name,default:[]].append(grant)
            grants[name]=QueuedWorkflow(id:UUID(),name:name,source:raw,profiles:grant.profiles,scheduleID:nil,queuedAt:Date())
        }
        var result:[String:Any]=["name":name,"revision":revision,"previous_revision":expected,"changed":copy != nil,"saved":true,"executed":false,"approved_revision":revision]
        result["backup_id"]=copy.map{$0.id.uuidString as Any} ?? NSNull()
        return result
    }
    func approvedJobs()->[QueuedWorkflow] {grants.values.sorted{$0.name<$1.name}}
    func enable(names:[String],reports:Bool,approved:[QueuedWorkflow]?=nil) throws {
        guard listener==nil else {throw AgentError.message("Сначала отключите API.")}
        guard names.count<=20,Set(names).count==names.count else {throw AgentError.message("Лимит: 20 разрешённых сценариев.")}
        let root=try LocalWire.directory(),fm=FileManager.default
        var frozen:[String:QueuedWorkflow]=[:]
        if let approved {
            guard approved.count==names.count,Set(approved.map(\.name))==Set(names) else {throw AgentError.message("Повреждённые разрешения туннеля.")}
            for job in approved {
                guard try WorkflowPlan(job.source).name==job.name,job.scheduleID==nil,job.event==nil else {throw AgentError.message("Неверный снимок разрешения.")}
                for profile in job.profiles {try profile.validate()}
                frozen[job.name]=job
            }
        } else {
            let workflows=try WorkflowStore(directory:root.deletingLastPathComponent().appendingPathComponent("workflows")).list()
            for name in names {
                guard let raw=workflows[name] else {throw AgentError.message("Сценарий не найден: "+name)}
                frozen[name]=try WorkflowScheduler.shared.externalGrant(source:raw)
            }
        }
        try fm.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        try fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:root.path)
        let path=root.appendingPathComponent("agent.sock"),secret=root.appendingPathComponent("token")
        var addr=try LocalWire.address(path.path)
        // Do not unlink a live listener owned by another instance.
        if fm.fileExists(atPath:path.path) {
            if let fd=try? LocalWire.connect(path.path) {Darwin.close(fd);throw AgentError.message("Другой экземпляр API уже работает.")}
            try fm.removeItem(at:path)
        }
        let fd=try LocalWire.socketFD()
        var bound=false
        do {
            let result=withUnsafePointer(to:&addr){ptr in
                ptr.withMemoryRebound(to:sockaddr.self,capacity:1){Darwin.bind(fd,$0,socklen_t(MemoryLayout<sockaddr_un>.size))}
            }
            guard result==0 else {throw AgentError.message("Не удалось привязать Unix-сокет.")}
            bound=true
            guard chmod(path.path,0o600)==0,Darwin.listen(fd,8)==0 else {throw AgentError.message("Не удалось открыть локальный API.")}
            let flags=fcntl(fd,F_GETFL)
            guard flags>=0,fcntl(fd,F_SETFL,flags|O_NONBLOCK)>=0 else {throw AgentError.message("Не удалось настроить сокет.")}
            let newToken=UUID().uuidString+UUID().uuidString
            try Data(newToken.utf8).write(to:secret,options:.atomic)
            try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:secret.path)
            self.token=newToken;self.grants=frozen;self.reports=reports;self.requests=[:];editable=[];priorGrants=[:]
            socketPath=path;tokenPath=secret
            let current=UUID();generation=current
            let source=DispatchSource.makeReadSource(fileDescriptor:fd,queue:io)
            source.setEventHandler { [weak self] in self?.accept(fd,generation:current) }
            source.setCancelHandler {Darwin.close(fd)}
            listener=source;source.resume()
        } catch {
            Darwin.close(fd)
            if bound {try? fm.removeItem(at:path);try? fm.removeItem(at:secret)}
            throw error
        }
    }
    func disable() {
        generation=UUID();token="";grants=[:];requests=[:];reports=false;draftsEnabled=false;editable=[];priorGrants=[:]
        listener?.cancel();listener=nil
        if let socketPath {try? FileManager.default.removeItem(at:socketPath)}
        if let tokenPath {try? FileManager.default.removeItem(at:tokenPath)}
        socketPath=nil;tokenPath=nil
    }
    private func accept(_ fd:Int32,generation:UUID) {
        while true {
            let client=Darwin.accept(fd,nil,nil)
            if client<0 {if errno==EINTR {continue};return}
            var uid:uid_t=0,gid:gid_t=0
            guard getpeereid(client,&uid,&gid)==0,uid==geteuid(),capacity.wait(timeout:.now()) == .success else {Darwin.close(client);continue}
            LocalWire.configure(client)
            // Accepted sockets may inherit nonblocking mode; reads use bounded blocking IO.
            let flags=fcntl(client,F_GETFL)
            guard flags>=0,fcntl(client,F_SETFL,flags & ~O_NONBLOCK)>=0 else {Darwin.close(client);capacity.signal();continue}
            DispatchQueue.global(qos:.utility).async { [weak self] in
                guard let self else {Darwin.close(client);return}
                do {
                    let request=try LocalWire.decode(LocalWire.readLine(client,limit:LocalWire.maxRequest))
                    Task { @MainActor in
                        let response=self.handle(request,generation:generation)
                        self.respond(client,response:response)
                    }
                } catch {self.respond(client,response:["ok":false,"error":"Неверный запрос."])}
            }
        }
    }
    private func respond(_ fd:Int32,response:[String:Any]) {
        DispatchQueue.global(qos:.utility).async {
            defer {Darwin.close(fd);self.capacity.signal()}
            do {
                var data=try LocalWire.encode(response)
                if data.count>LocalWire.maxResponse {data=try LocalWire.encode(["ok":false,"error":"Ответ слишком большой."])}
                try LocalWire.writeLine(fd,data)
            } catch {}
        }
    }
    @MainActor private func handle(_ request:[String:Any],generation:UUID)->[String:Any] {
        do {
            guard self.generation==generation,listener != nil,let supplied=request["token"] as? String,supplied==token else {
                throw AgentError.message("Нет разрешения на локальный API.")
            }
            let method=try WorkflowPlan.text(request,"method")
            let args=request["arguments"] as? [String:Any] ?? [:]
            let result:Any
            switch method {
            case "adapter.tasks":
                result=try AdapterStudio.local().remoteTasks()
            case "adapter.submit":
                guard let id=UUID(uuidString:try WorkflowPlan.text(args,"task_id")) else {throw AgentError.message("Неверный ID задачи.")}
                guard !WorkflowScheduler.shared.updateInProgress else {throw AgentError.message("Устанавливается обновление.")}
                let studio=try AdapterStudio.local()
                let draft=try studio.submit(taskID:id,raw:WorkflowPlan.text(args,"profile"),remote:true)
                result=["draft_id":draft.uuidString,"state":"draft","executed":false]
            case "workflow.schema":
                result=["version":1,"authoring_prompt":try Self.authoringPrompt(),"max_request_bytes":LocalWire.maxRequest,"drafts_enabled":draftsEnabled,"editable_workflows":editable.sorted()]
            case "workflow.validate":
                let plan=try WorkflowPlan(WorkflowPlan.text(args,"source"))
                result=["valid":true,"name":plan.name,"scope":"structure_only","executed":false]
            case "workflow.submit":
                result=try submitDraft(WorkflowPlan.text(args,"source"))
            case "workflow.get":
                result=try readWorkflow(WorkflowPlan.text(args,"name"))
            case "workflow.update":
                result=try updateWorkflow(args)
            case "workflow.backups":
                let name=try WorkflowPlan.text(args,"name");_ = try editGrant(name)
                result=try workflowStore().backupList(name:name).map{$0.metadata}
            case "workflow.backup.get":
                let name=try WorkflowPlan.text(args,"name");_ = try editGrant(name)
                guard let id=UUID(uuidString:try WorkflowPlan.text(args,"id")) else{throw AgentError.message("Неверный ID резервной копии.")}
                let copy=try workflowStore().backup(id)
                guard copy.name==name else {throw AgentError.message("Резервная копия не относится к разрешённому сценарию.")}
                result=copy.metadata.merging(["source":copy.source]){_,b in b}
            case "workflows.list": result=grants.keys.sorted()
            case "workflow.status":
                let visible=WorkflowScheduler.shared.authorizedEngines(grants,previous:priorGrants)
                let wanted=args["id"] as? String
                let selected=wanted.flatMap{id in visible.first(where:{$0.status()["id"] as? String==id})} ?? (wanted==nil ? visible.first:nil)
                let keys=["id","name","state","executed","phase","step","taskOutcome"]
                var current=selected?.status().filter{keys.contains($0.key)} ?? ["state":WorkflowScheduler.shared.isRunning ? "busy" : "idle"]
                current["runs"]=visible.map{$0.status().filter{keys.contains($0.key)}}
                result=current
            case "workflow.start":
                let name=try WorkflowPlan.text(args,"name"), rawKey=try WorkflowPlan.text(args,"request_id")
                guard let uuid=UUID(uuidString:rawKey),let job=grants[name] else {throw AgentError.message("Сценарий не разрешён или неверный request_id.")}
                let key=uuid.uuidString
                let revision=WorkflowStore.revision(job.source)
                let expected=args["expected_revision"] as? String
                if args.keys.contains("expected_revision"),expected==nil {throw AgentError.message("Неверная ожидаемая ревизия запуска.")}
                if let prior=requests[key] {
                    guard prior["name"] as? String==name,expected==nil || prior["revision"] as? String==expected else {throw AgentError.message("request_id уже использован для другого сценария или ревизии.")}
                    return ["ok":true,"result":prior]
                }
                guard expected==nil || expected==revision else {throw AgentError.message("revision_conflict: разрешённая версия запуска изменилась.")}
                guard requests.count<1000 else {throw AgentError.message("Лимит запросов API. Перевключите API вручную.")}
                // Reserve before execution. If start fails, reuse of this key is rejected as well.
                requests[key]=["name":name,"state":"uncertain","revision":revision]
                let current=try WorkflowScheduler.shared.startExternal(job)
                let reply:[String:Any]=["name":name,"id":current["id"] ?? "","state":current["state"] ?? "running","revision":revision]
                requests[key]=reply;result=reply
            case "history.list","history.get":
                guard reports else {throw AgentError.message("Чтение журнала не разрешено.")}
                let root=try LocalWire.directory().deletingLastPathComponent()
                let store=RunHistoryStore(directory:root.appendingPathComponent("runs"))
                try WorkflowEngine.shared.prepareHistory(store)
                if method=="history.list" {
                    result=try store.list(allow:{self.allowsRecord($0)})
                } else {
                    let record=try store.get(WorkflowPlan.text(args,"id"))
                    guard allowsRecord(record) else {throw AgentError.message("Нет доступа к этой версии запуска.")}
                    result=record.filter{["id","name","state","executed","phase","step","error","responses","variables","startedAt","updatedAt","diagnostic","taskOutcome"].contains($0.key)}
                }
            default:throw AgentError.message("Неизвестный метод.")
            }
            return ["ok":true,"result":result]
        } catch {return ["ok":false,"error":error.localizedDescription]}
    }
}
