import Foundation

/// Local JSON values. Access is serialized by the application's main run loop.
struct DataStore {
    let directory:URL
    private var file:URL {directory.appendingPathComponent("data.json")}
    static func local() throws -> DataStore {
        let root=try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        return DataStore(directory:root.appendingPathComponent("MacAgent/data",isDirectory:true))
    }
    static func address(_ namespace:String,_ key:String) throws {
        _=try WorkflowPlan.name(["namespace":namespace],"namespace")
        _=try WorkflowPlan.name(["key":key],"key")
    }
    private func load() throws -> [String:[String:[String:Any]]] {
        guard FileManager.default.fileExists(atPath:file.path) else {return [:]}
        let attrs=try FileManager.default.attributesOfItem(atPath:file.path)
        guard let size=attrs[.size] as? NSNumber,size.intValue<=32_000_000,
              let rows=try JSONSerialization.jsonObject(with:Data(contentsOf:file)) as? [String:[String:[String:Any]]] else {
            throw AgentError.message("Повреждённое или слишком большое хранилище данных.")
        }
        for (namespace,entries) in rows {
            for (key,row) in entries {
                try Self.address(namespace,key)
                guard row["value"] != nil,row["updatedAt"] is Double,row["archived"] is Bool else {
                    throw AgentError.message("Повреждённая запись данных.")
                }
            }
        }
        return rows
    }
    private func save(_ rows:[String:[String:[String:Any]]]) throws {
        let data=try JSONSerialization.data(withJSONObject:rows,options:[.sortedKeys])
        guard data.count<=32_000_000,rows.values.reduce(0,{$0+$1.count})<=1000 else {
            throw AgentError.message("Лимит хранилища: 32 МБ или 1000 записей. Удалите ненужные данные.")
        }
        let fm=FileManager.default
        try fm.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        try data.write(to:file,options:.atomic)
        try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
    }
    func list() throws -> [[String:Any]] {
        let rows=try load()
        return rows.keys.sorted().flatMap { namespace in
            (rows[namespace] ?? [:]).keys.sorted().map { key in
                let row=rows[namespace]?[key] ?? [:]
                return ["namespace":namespace,"key":key,"updatedAt":row["updatedAt"] ?? 0,
                        "archived":row["archived"] ?? false,"runID":row["runID"] ?? "",
                        "workflow":row["workflow"] ?? ""]
            }
        }
    }
    func get(_ namespace:String,_ key:String) throws -> [String:Any] {
        try Self.address(namespace,key)
        guard let row=try load()[namespace]?[key] else {throw AgentError.message("Нет записи: \(namespace).\(key)")}
        return row
    }
    func exists(_ namespace:String,_ key:String) throws -> Bool {
        try Self.address(namespace,key)
        return try load()[namespace]?[key] != nil
    }
    func put(_ namespace:String,_ key:String,value:Any,runID:String="",workflow:String="",archived:Bool=false) throws {
        try Self.address(namespace,key)
        let encoded=try JSONSerialization.data(withJSONObject:value,options:.fragmentsAllowed)
        guard encoded.count<=1_000_000 else {throw AgentError.message("Значение превышает 1 МБ.")}
        var rows=try load(),entries=rows[namespace] ?? [:]
        if let prior=entries[key],archived || prior["archived"] as? Bool == true {
            throw AgentError.message("Архивная запись неизменяема: \(namespace).\(key)")
        }
        entries[key]=["value":value,"updatedAt":Date().timeIntervalSince1970,"runID":runID,
                      "workflow":workflow,"archived":archived]
        rows[namespace]=entries
        try save(rows)
    }
    func remove(_ namespace:String,_ key:String,allowArchive:Bool=false) throws {
        try Self.address(namespace,key)
        var rows=try load()
        guard var entries=rows[namespace],let prior=entries[key] else {return}
        guard allowArchive || prior["archived"] as? Bool != true else {throw AgentError.message("Архив удаляется только вручную.")}
        entries.removeValue(forKey:key)
        if entries.isEmpty {rows.removeValue(forKey:namespace)} else {rows[namespace]=entries}
        try save(rows)
    }
}
