import Foundation

struct AdapterDraft: Codable {
    let id:UUID
    let profile:AIService
    let createdAt:Date
    let origin:String
}
struct AdapterTask: Codable {
    let id:UUID
    let serviceID:String
    let startURL:String
    let instructions:String
    let createdAt:Date
    var remote:Bool
    var drafts:[AdapterDraft]=[]
    var snapshot:String?=nil
    var repairRunID:String?=nil
}
struct AdapterStudioState: Codable {
    var tasks:[AdapterTask]=[]
    var backups:[AdapterDraft]=[]
}
struct AdapterStudio {
    let directory:URL
    static func local() throws -> AdapterStudio {
        let root=try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        return AdapterStudio(directory:root.appendingPathComponent("MacAgent/adapters",isDirectory:true))
    }
    private var file:URL {directory.appendingPathComponent("studio.json")}
    private var services:AIServiceStore {AIServiceStore(directory:directory.deletingLastPathComponent().appendingPathComponent("services"))}
    func load() throws -> AdapterStudioState {
        guard FileManager.default.fileExists(atPath:file.path) else {return AdapterStudioState()}
        let attrs=try FileManager.default.attributesOfItem(atPath:file.path)
        guard let size=attrs[.size] as? NSNumber,size.intValue<=12_000_000 else {throw AgentError.message("Хранилище Adapter Studio слишком большое.")}
        return try JSONDecoder().decode(AdapterStudioState.self,from:Data(contentsOf:file))
    }
    private func save(_ value:AdapterStudioState) throws {
        let fm=FileManager.default
        try fm.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let data=try JSONEncoder().encode(value)
        guard data.count<=12_000_000 else {throw AgentError.message("Лимит Adapter Studio: 12 МБ.")}
        try data.write(to:file,options:.atomic)
        try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
    }
    func create(serviceID:String,url:String,instructions:String) throws {
        _=try WorkflowPlan.name(["id":serviceID],"id")
        guard BrowserURL.allowed(url),URL(string:url)?.scheme?.lowercased()=="https",
              !instructions.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              instructions.utf8.count<=16_000 else {throw AgentError.message("Нужен HTTPS URL и описание задачи до 16 КБ.")}
        var state=try load()
        guard state.tasks.count<40 else {throw AgentError.message("Лимит: 40 задач.")}
        state.tasks.append(AdapterTask(id:UUID(),serviceID:serviceID,startURL:url,instructions:instructions,createdAt:Date(),remote:false))
        try save(state)
    }
    func importDraft(_ profile:AIService) throws -> UUID {
        try profile.validate()
        var state=try load()
        guard state.tasks.count<40 else {throw AgentError.message("Лимит задач Adapter Studio.")}
        let id=UUID()
        var task=AdapterTask(id:id,serviceID:profile.id,startURL:profile.startURL,instructions:"Импортированный профиль. Проверьте код и выполните локальный тест перед активацией.",createdAt:Date(),remote:false)
        task.drafts=[AdapterDraft(id:UUID(),profile:profile,createdAt:Date(),origin:"import")]
        state.tasks.append(task);try save(state);return id
    }
    func createRepair(record:[String:Any]) throws -> UUID {
        guard let diagnostic=record["diagnostic"] as? [String:Any],diagnostic["repairSuggested"] as? Bool==true,
              let serviceID=diagnostic["serviceID"] as? String,
              let runID=record["id"] as? String,UUID(uuidString:runID) != nil,
              let code=diagnostic["code"] as? String,["adapter.inspect","adapter.notReady"].contains(code),
              let profiles=record["frozenProfiles"] as? [[String:Any]] else {
            throw AgentError.message("Нет диагностированного сбоя адаптера.")
        }
        let decoded=try JSONDecoder().decode([AIService].self,from:JSONSerialization.data(withJSONObject:profiles))
        guard let service=decoded.first(where:{$0.id==serviceID}) else {throw AgentError.message("Нет сохранённого профиля.")}
        try service.validate()
        var state=try load()
        if let existing=state.tasks.first(where:{$0.repairRunID==runID}) {return existing.id}
        guard state.tasks.count<40 else {throw AgentError.message("Лимит задач.")}
        let id=UUID()
        var task=AdapterTask(id:id,serviceID:serviceID,startURL:service.startURL,
            instructions:"Диагностика адаптера: "+code+". Проверь контракт inspect/send и актуальную структуру страницы. Не повторяй отправку из прерванного запуска. Подготовь черновик, не активируй код.",createdAt:Date(),remote:false)
        task.repairRunID=runID
        state.tasks.append(task);try save(state);return id
    }
    func task(_ id:UUID) throws -> AdapterTask {
        guard let task=try load().tasks.first(where:{$0.id==id}) else {throw AgentError.message("Задача не найдена.")}
        return task
    }
    func saveSnapshot(_ id:UUID,structure:String) throws {
        guard structure.utf8.count<=32_000 else {throw AgentError.message("Снимок слишком большой.")}
        var state=try load()
        guard let index=state.tasks.firstIndex(where:{$0.id==id}) else {throw AgentError.message("Задача не найдена.")}
        state.tasks[index].snapshot=structure
        // New material always needs a new explicit sharing approval.
        state.tasks[index].remote=false
        try save(state)
    }
    func share(_ id:UUID,enabled:Bool) throws {
        var state=try load()
        guard let i=state.tasks.firstIndex(where:{$0.id==id}) else {throw AgentError.message("Задача не найдена.")}
        state.tasks[i].remote=enabled
        try save(state)
    }
    func remove(_ id:UUID) throws {
        var state=try load();state.tasks.removeAll{$0.id==id};try save(state)
    }
    func remoteTasks() throws -> [[String:Any]] {
        try load().tasks.filter(\.remote).map { t in
            ["id":t.id.uuidString,"serviceID":t.serviceID,"startURL":t.startURL,"instructions":t.instructions,"draftCount":t.drafts.count,"structure":t.snapshot ?? ""]
        }
    }
    @discardableResult func submit(taskID:UUID,raw:String,remote:Bool) throws -> UUID {
        guard raw.utf8.count<=160_000 else {throw AgentError.message("Черновик слишком большой.")}
        var state=try load()
        guard let i=state.tasks.firstIndex(where:{$0.id==taskID}),!remote || state.tasks[i].remote else {
            throw AgentError.message("Задача не разрешена.")
        }
        let task=state.tasks[i],profile=try JSONDecoder().decode(AIService.self,from:Data(raw.utf8))
        try profile.validate()
        // The entire URL is fixed by the local task, including the path.
        guard profile.id==task.serviceID,profile.startURL==task.startURL else {
            throw AgentError.message("ID и стартовый URL должны совпадать с задачей.")
        }
        guard task.drafts.count<10 else {throw AgentError.message("Лимит: 10 черновиков на задачу.")}
        let id=UUID()
        state.tasks[i].drafts.append(AdapterDraft(id:id,profile:profile,createdAt:Date(),origin:remote ? "mcp":"local"))
        try save(state);return id
    }
    func draft(_ id:UUID) throws -> AdapterDraft {
        let state=try load()
        guard let d=state.tasks.flatMap(\.drafts).first(where:{$0.id==id}) else {throw AgentError.message("Черновик не найден.")}
        return d
    }
    func backup(_ id:UUID) throws -> AdapterDraft {
        guard let d=try load().backups.first(where:{$0.id==id}) else {throw AgentError.message("Резервная версия не найдена.")}
        return d
    }
    func current(serviceID:String) throws -> AIService? {try services.list().first{$0.id==serviceID}}
    func activate(_ candidate:AdapterDraft) throws {
        try candidate.profile.validate()
        var state=try load()
        // Preserve the previous profile durably before altering active storage.
        if let prior=try current(serviceID:candidate.profile.id) {
            guard state.backups.count<100 else {throw AgentError.message("Лимит резервных версий: 100.")}
            state.backups.append(AdapterDraft(id:UUID(),profile:prior,createdAt:Date(),origin:"backup"))
            try save(state)
        }
        let raw=String(decoding:try JSONEncoder().encode(candidate.profile),as:UTF8.self)
        try services.save(raw)
    }
}
