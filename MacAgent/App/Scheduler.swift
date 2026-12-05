import Foundation

struct ScheduleRule: Codable {
    let kind:String
    let seconds:Int?
    let hour:Int?
    let minute:Int?
    func validate() throws {
        switch kind {
        case "interval":
            guard let seconds,(60...2_592_000).contains(seconds), hour==nil,minute==nil else {
                throw AgentError.message("Интервал: 60–2592000 секунд.")
            }
        case "daily":
            guard seconds==nil, let hour,let minute,(0...23).contains(hour),(0...59).contains(minute) else {
                throw AgentError.message("Неверное время ежедневного запуска.")
            }
        default: throw AgentError.message("Неизвестный тип расписания.")
        }
    }
    func next(after date:Date, calendar:Calendar = .autoupdatingCurrent) throws -> Date {
        try validate()
        if kind=="interval", let seconds { return date.addingTimeInterval(Double(seconds)) }
        guard let hour,let minute,
              let next=calendar.nextDate(after:date,matching:DateComponents(hour:hour,minute:minute,second:0),
                matchingPolicy:.nextTime,repeatedTimePolicy:.first,direction:.forward) else {
            throw AgentError.message("Не удалось вычислить следующий запуск.")
        }
        return next
    }
}
struct ScheduledWorkflow: Codable {
    let id:UUID
    let name:String
    let source:String
    let profiles:[AIService]
    let rule:ScheduleRule
    var nextAt:Date
    var enabled:Bool
}
struct WorkflowEventRule: Codable {
    let id:UUID
    let from:String
    let outcome:String
    let target:String
    let source:String
    let profiles:[AIService]
    var enabled:Bool
}
struct WorkflowEventContext: Codable {
    let ruleID:UUID
    let parentRunID:String
    let parentName:String
    let outcome:String
    let error:String
    let depth:Int
    var variables:[String:Any] {
        ["parentRunID":parentRunID,"parentName":parentName,"outcome":outcome,"error":error,"depth":depth]
    }
}
struct QueuedWorkflow: Codable {
    let id:UUID
    let name:String
    let source:String
    let profiles:[AIService]
    let scheduleID:UUID?
    let queuedAt:Date
    var event:WorkflowEventContext? = nil
}
struct SchedulerClaim: Codable {
    let job:QueuedWorkflow
    var runID:String?
}
struct SchedulerResult: Codable {
    let jobID:UUID
    let name:String
    let runID:String?
    let state:String
    let error:String
    let at:Date
}
struct SchedulerState: Codable {
    var enabled=false
    var schedules:[ScheduledWorkflow]=[]
    var queue:[QueuedWorkflow]=[]
    var active:SchedulerClaim?
    var last:SchedulerResult?
    var note=""
    // Optional for decoding existing 0.7.0 storage without a migration.
    var events:[WorkflowEventRule]? = nil
}
struct SchedulerStore {
    let directory:URL
    private var file:URL {directory.appendingPathComponent("scheduler.json")}
    func load() throws -> SchedulerState {
        guard FileManager.default.fileExists(atPath:file.path) else {return SchedulerState()}
        let attrs=try FileManager.default.attributesOfItem(atPath:file.path)
        guard let size=attrs[.size] as? NSNumber,size.intValue<=16_000_000 else {throw AgentError.message("Хранилище планировщика слишком большое.")}
        let decoder=JSONDecoder();decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(SchedulerState.self,from:Data(contentsOf:file))
    }
    func save(_ state:SchedulerState) throws {
        let fm=FileManager.default
        try fm.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let encoder=JSONEncoder();encoder.dateEncodingStrategy = .secondsSince1970
        let data=try encoder.encode(state)
        guard data.count<=16_000_000 else {throw AgentError.message("Хранилище планировщика превышает 16 МБ.")}
        try data.write(to:file,options:.atomic)
        try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
    }
}
enum SchedulerPolicy {
    static let queueLimit=50
    static let scheduleLimit=30
    static let grace:TimeInterval=60
    static let eventLimit=40
    static let maxDepth=8
    static func automatic(_ job:QueuedWorkflow) -> Bool { job.scheduleID != nil || job.event != nil }
    static func validateEvents(_ rules:[WorkflowEventRule]) throws {
        guard rules.count<=eventLimit else {throw AgentError.message("Лимит: 40 событийных правил.")}
        var edges:[String:Set<String>]=[:]
        for rule in rules {
            guard !rule.from.isEmpty,rule.from.count<=120,!rule.target.isEmpty,rule.target.count<=120,
                  ["completed","failed","cancelled"].contains(rule.outcome),rule.from != rule.target else {
                throw AgentError.message("Неверная зависимость сценариев.")
            }
            edges[rule.from,default:[]].insert(rule.target)
        }
        var active=Set<String>(), done=Set<String>()
        func visit(_ name:String) throws {
            if active.contains(name) {throw AgentError.message("Циклическая зависимость сценариев.")}
            if done.contains(name) {return}
            active.insert(name)
            for child in edges[name] ?? [] {try visit(child)}
            active.remove(name);done.insert(name)
        }
        for name in edges.keys {try visit(name)}
    }
    static func emit(_ state:inout SchedulerState,claim:SchedulerClaim,outcome:String,error:String,now:Date) -> Int {
        guard state.enabled,let parent=claim.runID,
              ["completed","failed","cancelled"].contains(outcome) else {return 0}
        let depth=(claim.job.event?.depth ?? 0)+1
        guard depth<=maxDepth else {state.note="Достигнут лимит глубины событий.";return 0}
        var added=0
        for rule in state.events ?? [] where rule.enabled && rule.from==claim.job.name && rule.outcome==outcome {
            guard state.queue.count<queueLimit else {state.note="Очередь заполнена: "+rule.target;break}
            let event=WorkflowEventContext(ruleID:rule.id,parentRunID:parent,parentName:claim.job.name,outcome:outcome,error:String(error.prefix(2000)),depth:depth)
            state.queue.append(QueuedWorkflow(id:UUID(),name:rule.target,source:rule.source,profiles:rule.profiles,scheduleID:nil,queuedAt:now,event:event))
            added+=1
        }
        return added
    }
    static func recover(_ state:inout SchedulerState,now:Date) throws {
        state.queue.removeAll{automatic($0)}
        for i in state.schedules.indices {
            if state.schedules[i].nextAt<=now {
                state.schedules[i].nextAt=try state.schedules[i].rule.next(after:now)
            }
        }
        if let claim=state.active {
            state.last=SchedulerResult(jobID:claim.job.id,name:claim.job.name,runID:claim.runID,
              state:"interrupted",error:"Процесс завершился после резервирования запуска. Повтор не выполняется.",at:now)
            state.active=nil;state.enabled=false
            state.note="Прерванный запуск. Проверьте журнал и Safari, затем включите планировщик."
        }
    }
    static func advance(_ state:inout SchedulerState,now:Date) throws {
        for i in state.schedules.indices {
            let item=state.schedules[i]
            guard item.enabled,item.nextAt<=now else {continue}
            // Advance from now, never replay a backlog of past occurrences.
            state.schedules[i].nextAt=try item.rule.next(after:now)
            if now.timeIntervalSince(item.nextAt)>grace {
                state.note="Пропущен запуск: "+item.name;continue
            }
            if state.active?.job.scheduleID==item.id || state.queue.contains(where:{$0.scheduleID==item.id}) {
                state.note="Пропуск пересечения: "+item.name;continue
            }
            guard state.queue.count<queueLimit else {state.note="Очередь заполнена: "+item.name;continue}
            state.queue.append(QueuedWorkflow(id:UUID(),name:item.name,source:item.source,profiles:item.profiles,
              scheduleID:item.id,queuedAt:now))
        }
    }
}

/// All public calls come from the AppKit main run loop / local WebKit bridge.
/// Only one process of MacAgent is supported.
final class WorkflowScheduler {
    static let shared=WorkflowScheduler()
    private var state:SchedulerState?
    private var fault=""
    private var installing=false
    private let browser=SafariController()
    var updateInProgress:Bool {installing}
    var hasClaim:Bool {state?.active != nil}
    private func root() throws -> URL {
        try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
            .appendingPathComponent("MacAgent",isDirectory:true)
    }
    private func store() throws -> SchedulerStore {
        SchedulerStore(directory:try root().appendingPathComponent("scheduler",isDirectory:true))
    }
    private func loaded() throws -> SchedulerState {
        if let state {return state}
        var next=try store().load()
        try SchedulerPolicy.validateEvents(next.events ?? [])
        try SchedulerPolicy.recover(&next,now:Date())
        try store().save(next)
        state=next
        return next
    }
    private func commit(_ next:SchedulerState) throws {
        do {try store().save(next);state=next}
        catch {fault=error.localizedDescription;throw error}
    }
    private func mutable() throws -> SchedulerState {
        guard fault.isEmpty else {throw AgentError.message("Планировщик заблокирован ошибкой записи: "+fault+"; после исправления перезапустите приложение.")}
        guard !installing else {throw AgentError.message("Устанавливается обновление.")}
        return try loaded()
    }
    private func profiles(_ plan:WorkflowPlan) throws -> [AIService] {
        var ids=Set<String>()
        func visit(_ steps:[[String:Any]]) throws {
            for s in steps {
                if s["type"] as? String=="ai.newChat" {ids.insert(try WorkflowPlan.name(s,"service"))}
                for key in ["then","else","steps","onError"] {
                    if let nested=s[key] as? [[String:Any]] {try visit(nested)}
                }
            }
        }
        try visit(plan.steps)
        guard !ids.isEmpty else {return []}
        let all=try AIServiceStore(directory:root().appendingPathComponent("services")).list()
        let selected=all.filter{ids.contains($0.id)}
        guard selected.count==ids.count else {throw AgentError.message("Настройте все используемые AI-сервисы.")}
        return selected
    }
    func status() throws -> [String:Any] {
        let value=try loaded()
        var result:[String:Any]=[
            "enabled":value.enabled && fault.isEmpty,"fault":fault,"note":value.note,
            "schedules":value.schedules.map{item -> [String:Any] in
                var rule:[String:Any]=["kind":item.rule.kind]
                if let seconds=item.rule.seconds {rule["seconds"]=seconds}
                if let hour=item.rule.hour {rule["hour"]=hour}
                if let minute=item.rule.minute {rule["minute"]=minute}
                return ["id":item.id.uuidString,"name":item.name,"rule":rule,"enabled":item.enabled,"nextAt":item.nextAt.timeIntervalSince1970]
            },
            "events":(value.events ?? []).map{["id":$0.id.uuidString,"from":$0.from,"target":$0.target,"outcome":$0.outcome,"enabled":$0.enabled] as [String:Any]},
            "queue":value.queue.map{["id":$0.id.uuidString,"name":$0.name,"scheduled":$0.scheduleID != nil,"origin":$0.event != nil ? "event" : ($0.scheduleID != nil ? "schedule" : "manual"),"queuedAt":$0.queuedAt.timeIntervalSince1970] as [String:Any]}
        ]
        if let claim=value.active {result["active"]=["id":claim.job.id.uuidString,"name":claim.job.name,"runID":claim.runID ?? ""]}
        if let last=value.last {result["last"]=["name":last.name,"state":last.state,"runID":last.runID ?? "","error":last.error,"at":last.at.timeIntervalSince1970] as [String:Any]}
        return result
    }
    func setEnabled(_ enabled:Bool) throws {
        var next=try mutable()
        if enabled && !next.enabled {
            for i in next.schedules.indices where next.schedules[i].nextAt<=Date() {
                next.schedules[i].nextAt=try next.schedules[i].rule.next(after:Date())
            }
            next.note=""
        }
        if !enabled {next.queue.removeAll{SchedulerPolicy.automatic($0)};next.note="Пауза: текущий запуск не останавливается."}
        next.enabled=enabled;try commit(next)
    }
    func add(source:String,rule:ScheduleRule) throws {
        var next=try mutable()
        guard next.schedules.count<SchedulerPolicy.scheduleLimit else {throw AgentError.message("Лимит: 30 расписаний.")}
        let plan=try WorkflowPlan(source)
        let frozen=try profiles(plan)
        next.schedules.append(ScheduledWorkflow(id:UUID(),name:plan.name,source:source,profiles:frozen,rule:rule,
            nextAt:try rule.next(after:Date()),enabled:false))
        try commit(next)
    }
    func toggle(id:UUID,enabled:Bool) throws {
        var next=try mutable()
        guard let i=next.schedules.firstIndex(where:{$0.id==id}) else {throw AgentError.message("Расписание не найдено.")}
        next.schedules[i].enabled=enabled
        if enabled {next.schedules[i].nextAt=try next.schedules[i].rule.next(after:Date())}
        else {next.queue.removeAll{$0.scheduleID==id}}
        try commit(next)
    }
    func delete(id:UUID) throws {
        var next=try mutable()
        next.schedules.removeAll{$0.id==id};next.queue.removeAll{$0.scheduleID==id}
        try commit(next)
    }
    func enqueue(source:String) throws {
        var next=try mutable()
        guard next.queue.count<SchedulerPolicy.queueLimit else {throw AgentError.message("Очередь заполнена.")}
        let plan=try WorkflowPlan(source), frozen=try profiles(plan)
        next.queue.append(QueuedWorkflow(id:UUID(),name:plan.name,source:source,profiles:frozen,scheduleID:nil,queuedAt:Date()))
        try commit(next)
    }
    func remove(id:UUID) throws {
        var next=try mutable()
        next.queue.removeAll{$0.id==id};try commit(next)
    }
    func addEvent(from:String,outcome:String,source:String) throws {
        var next=try mutable()
        let plan=try WorkflowPlan(source)
        let workflows=try WorkflowStore(directory:root().appendingPathComponent("workflows")).list()
        guard workflows[from] != nil else {throw AgentError.message("Исходный сценарий не сохранён.")}
        guard workflows[plan.name]==source else {throw AgentError.message("Сначала сохраните целевой сценарий.")}
        var rules=next.events ?? []
        guard !rules.contains(where:{$0.from==from && $0.outcome==outcome && $0.target==plan.name}) else {
            throw AgentError.message("Такое правило уже существует.")
        }
        rules.append(WorkflowEventRule(id:UUID(),from:from,outcome:outcome,target:plan.name,source:source,profiles:try profiles(plan),enabled:false))
        try SchedulerPolicy.validateEvents(rules)
        next.events=rules;try commit(next)
    }
    func toggleEvent(id:UUID,enabled:Bool) throws {
        var next=try mutable(), rules=next.events ?? []
        guard let i=rules.firstIndex(where:{$0.id==id}) else {throw AgentError.message("Правило не найдено.")}
        rules[i].enabled=enabled;next.events=rules
        if !enabled {next.queue.removeAll{$0.event?.ruleID==id}}
        try commit(next)
    }
    func deleteEvent(id:UUID) throws {
        var next=try mutable()
        next.events=(next.events ?? []).filter{$0.id != id}
        next.queue.removeAll{$0.event?.ruleID==id}
        try commit(next)
    }
    func externalGrant(source:String) throws -> QueuedWorkflow {
        let plan=try WorkflowPlan(source)
        return QueuedWorkflow(id:UUID(),name:plan.name,source:source,profiles:try profiles(plan),scheduleID:nil,queuedAt:Date())
    }
    @MainActor func startExternal(_ frozen:QueuedWorkflow) throws {
        var next=try mutable()
        guard next.active==nil,!WorkflowEngine.shared.isRunning else {throw AgentError.message("Другой сценарий уже выполняется.")}
        let job=QueuedWorkflow(id:UUID(),name:frozen.name,source:frozen.source,profiles:frozen.profiles,scheduleID:nil,queuedAt:Date())
        try startJob(job,state:&next)
    }
    @MainActor func resume(id:String) throws {
        var next=try mutable()
        guard next.active==nil,!WorkflowEngine.shared.isRunning else {throw AgentError.message("Другой сценарий уже выполняется.")}
        let history=RunHistoryStore(directory:try root().appendingPathComponent("runs"))
        try WorkflowEngine.shared.prepareHistory(history)
        let record=try history.get(id),point=try WorkflowRecovery(record)
        let job=QueuedWorkflow(id:UUID(),name:point.plan.name,source:point.plan.raw,profiles:point.profiles,scheduleID:nil,queuedAt:Date())
        // Resume is explicit and leaves the automatic scheduler paused.
        next.enabled=false;next.queue.removeAll{SchedulerPolicy.automatic($0)}
        next.note="Ручное восстановление. Планировщик на паузе."
        next.active=SchedulerClaim(job:job,runID:id);try commit(next)
        do {try WorkflowEngine.shared.resume(record,browser:browser,history:history)}
        catch {
            next.active=nil;next.note="Восстановление не запущено: "+error.localizedDescription
            try commit(next);throw error
        }
    }
    @MainActor func startNow(source:String) throws {
        var next=try mutable()
        guard next.active==nil,!WorkflowEngine.shared.isRunning else {throw AgentError.message("Другой сценарий уже выполняется.")}
        let plan=try WorkflowPlan(source)
        let job=QueuedWorkflow(id:UUID(),name:plan.name,source:source,profiles:try profiles(plan),scheduleID:nil,queuedAt:Date())
        try startJob(job,state:&next)
    }
    @MainActor private func startJob(_ job:QueuedWorkflow,state next:inout SchedulerState) throws {
        let engine=WorkflowEngine.shared
        next.active=SchedulerClaim(job:job,runID:nil);try commit(next)
        do {
            let plan=try WorkflowPlan(job.source)
            let history=RunHistoryStore(directory:try root().appendingPathComponent("runs"))
            try engine.start(plan,browser:browser,services:job.profiles,history:history,event:job.event?.variables)
        } catch {
            next.last=SchedulerResult(jobID:job.id,name:job.name,runID:nil,state:"failed",error:error.localizedDescription,at:Date())
            next.active=nil;next.enabled=false;next.queue.removeAll{SchedulerPolicy.automatic($0)}
            next.note="Ошибка запуска. Планировщик приостановлен."
            try commit(next);throw error
        }
        next.active?.runID=engine.status()["id"] as? String
        do {try commit(next)}
        catch {engine.stop();throw error}
    }
    func beginUpdate() -> Bool {
        guard !installing,!WorkflowEngine.shared.isRunning,!hasClaim else {return false}
        installing=true;return true
    }
    func endUpdate(){installing=false}
    @MainActor func tick() {
        guard fault.isEmpty,!installing else {return}
        do {
            var next=try loaded()
            let engine=WorkflowEngine.shared
            if let claim=next.active,!engine.isRunning {
                let current=engine.status()
                let matches=claim.runID != nil && current["id"] as? String==claim.runID
                let stateName=matches ? WorkflowSemantics.outcome(current) : "interrupted"
                let error=matches ? (current["error"] as? String ?? "") : "Не удалось связать результат с запуском."
                next.last=SchedulerResult(jobID:claim.job.id,name:claim.job.name,runID:claim.runID,state:stateName,error:error,at:Date())
                next.active=nil
                // A failed/cancelled run may queue an explicitly approved recovery rule,
                // but stops the scheduler. User must review and resume; no silent retry.
                if !["completed","unverified"].contains(stateName) {
                    next.queue.removeAll{SchedulerPolicy.automatic($0)}
                }
                let emitted=SchedulerPolicy.emit(&next,claim:claim,outcome:stateName,error:error,now:Date())
                if !["completed","unverified"].contains(stateName) {
                    next.enabled=false
                    next.note=emitted>0 ? "Пауза после ошибки/остановки. Сценарий обработки поставлен в очередь; проверьте журнал и включите планировщик." : "Пауза после неуспешного запуска. Проверьте журнал."
                }
                if stateName=="unverified" {next.note="Технически завершён, результат задачи не подтверждён. Событие успеха не создаётся."}
                try commit(next)
            }
            guard next.enabled else {return}
            let oldDates=next.schedules.map(\.nextAt), oldCount=next.queue.count
            try SchedulerPolicy.advance(&next,now:Date())
            if oldDates != next.schedules.map(\.nextAt) || oldCount != next.queue.count {try commit(next)}
            guard !engine.isRunning,next.active==nil,!next.queue.isEmpty else {return}
            let job=next.queue.removeFirst()
            // Claim and queue removal are committed together before browser actions.
            do {try startJob(job,state:&next)}
            catch {if fault.isEmpty && next.enabled {fault=error.localizedDescription}}
        } catch {fault=error.localizedDescription}
    }
}
