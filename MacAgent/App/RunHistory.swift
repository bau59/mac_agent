import Foundation

/// One atomic snapshot per execution. Never replay a side effect from a snapshot.
struct RunHistoryStore {
    let directory: URL
    private let limit = 100
    private let maxBytes = 16_000_000
    private func file(_ id: String) throws -> URL {
        guard let uuid = UUID(uuidString:id) else { throw AgentError.message("Неверный ID запуска.") }
        return directory.appendingPathComponent(uuid.uuidString + ".json")
    }
    private func files() throws -> [URL] {
        let fm = FileManager.default
        guard fm.fileExists(atPath:directory.path) else { return [] }
        return try fm.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil)
            .filter { $0.pathExtension == "json" && UUID(uuidString:$0.deletingPathExtension().lastPathComponent) != nil }
    }
    func save(_ value:[String:Any]) throws {
        guard let id=value["id"] as? String else { throw AgentError.message("Нет ID запуска.") }
        let url=try file(id), fm=FileManager.default
        try fm.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let isNew = !fm.fileExists(atPath:url.path)
        let data=try JSONSerialization.data(withJSONObject:value,options:[.sortedKeys])
        guard data.count<=maxBytes else { throw AgentError.message("Запись запуска превышает 16 МБ.") }
        if isNew {
            let rows=try list()
            let excess=rows.count-limit+1
            if excess>0 {
                let removable=rows.reversed().filter {
                    guard let state=$0["state"] as? String else {return false}
                    return !["running","cancelling"].contains(state)
                }
                // Never evict active executions. All normal starts are serialized by the main actor.
                guard removable.count>=excess else {throw AgentError.message("Журнал занят активными запусками.")}
                for row in removable.prefix(excess) {
                    if let oldID=row["id"] as? String {try delete(oldID)}
                }
            }
        }
        try data.write(to:url,options:.atomic)
        try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
    }
    func get(_ id:String) throws -> [String:Any] {
        let url=try file(id)
        let attrs=try FileManager.default.attributesOfItem(atPath:url.path)
        guard let size=attrs[.size] as? NSNumber,size.intValue<=maxBytes else { throw AgentError.message("Запись слишком большая.") }
        guard let result=try JSONSerialization.jsonObject(with:Data(contentsOf:url)) as? [String:Any],
              result["id"] as? String == url.deletingPathExtension().lastPathComponent else {
            throw AgentError.message("Повреждённая запись запуска.")
        }
        return result
    }
    func list(allow:(([String:Any])->Bool)? = nil) throws -> [[String:Any]] {
        try files().compactMap { url -> [String:Any]? in
            let id=url.deletingPathExtension().lastPathComponent
            do {
                let record=try get(id)
                if let allow,!allow(record) {return nil}
                let keys=["id","name","state","startedAt","updatedAt","executed","phase","step","error","diagnostic","elapsedSeconds","taskOutcome"]
                return record.filter { keys.contains($0.key) }
            } catch {
                if allow != nil {return nil}
                return ["id":id,"name":"Повреждённая запись","state":"unreadable","error":error.localizedDescription]
            }
        }.sorted { ($0["startedAt"] as? Double ?? 0) > ($1["startedAt"] as? Double ?? 0) }
    }
    func recoverInterrupted() throws {
        for summary in try list() {
            guard let state=summary["state"] as? String, ["running","cancelling"].contains(state),
                  let id=summary["id"] as? String else { continue }
            var record=try get(id)
            record["state"]="interrupted"
            record["error"]="Процесс завершился до фиксации результата. Сверьте последнее действие в Safari. Автоматического повтора нет."
            record["updatedAt"]=Date().timeIntervalSince1970
            try save(record)
        }
    }
    func delete(_ id:String) throws {
        let url=try file(id)
        if let record=try? get(id), let state=record["state"] as? String,
           ["running","cancelling"].contains(state) { throw AgentError.message("Нельзя удалить активный запуск.") }
        try FileManager.default.removeItem(at:url)
    }
}

enum MonitorMetrics {
    static func summarize(_ rows:[[String:Any]]) -> [String:Any] {
        var counts:[String:Int]=[:],taskCounts:[String:Int]=[:],seconds:Double=0
        for row in rows {
            let state=row["state"] as? String ?? "unknown"
            counts[state,default:0]+=1
            if state=="completed" {taskCounts[WorkflowSemantics.outcome(row),default:0]+=1}
            if let elapsed=row["elapsedSeconds"] as? Double,elapsed.isFinite,elapsed>=0 {seconds+=elapsed}
        }
        let total=rows.count,completed=taskCounts["completed"] ?? 0
        let verified=completed+(taskCounts["failed"] ?? 0)
        let rate:Any = verified>0 ? (Double(completed)/Double(verified)*100 as Any) : NSNull()
        return ["total":total,"counts":counts,"taskCounts":taskCounts,"successRate":rate,"elapsedSeconds":seconds]
    }
}
