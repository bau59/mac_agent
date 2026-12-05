import Foundation

struct WorkspaceDefinition:Codable {
    let id:String
    let name:String
    let workflows:[String]
    let prompts:[String]
    let services:[String]
    let namespaces:[String]
    func validate() throws {
        _=try WorkflowPlan.name(["id":id],"id")
        guard !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,name.count<=120 else {throw AgentError.message("Укажите название проекта.")}
        for list in [workflows,prompts,services,namespaces] {
            guard list.count<=100,Set(list).count==list.count,list.allSatisfy({!$0.isEmpty && $0.count<=120}) else {throw AgentError.message("Неверный список ресурсов проекта.")}
        }
        for item in prompts+services+namespaces {_=try WorkflowPlan.name(["id":item],"id")}
    }
}
struct WorkspacePackage:Codable {
    let version:Int
    let workspace:WorkspaceDefinition
    let workflows:[String:String]
    let prompts:[PromptVersion]
    let services:[AIService]
    func validate() throws {
        guard version==1 else {throw AgentError.message("Неизвестный формат проекта.")}
        try workspace.validate()
        guard Set(workflows.keys).isSubset(of:Set(workspace.workflows)),
              prompts.count<=300,services.count<=100 else {throw AgentError.message("Некорректный состав проекта.")}
        for (name,raw) in workflows {
            guard try WorkflowPlan(raw).name==name else {throw AgentError.message("Имя сценария не совпадает.")}
        }
        for entry in prompts {
            try entry.definition.validate()
            guard workspace.prompts.contains(entry.definition.id),entry.version>0,
                  entry.parameters == (try PromptDefinition.parameters(entry.definition.template)) else {throw AgentError.message("Неверная версия промпта.")}
        }
        for service in services {
            try service.validate()
            guard workspace.services.contains(service.id) else {throw AgentError.message("Неверный профиль проекта.")}
        }
    }
}
struct WorkspaceStore {
    let directory:URL
    static func local() throws -> WorkspaceStore {
        let root=try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        return WorkspaceStore(directory:root.appendingPathComponent("MacAgent/projects",isDirectory:true))
    }
    private var file:URL {directory.appendingPathComponent("projects.json")}
    func list() throws -> [WorkspaceDefinition] {
        guard FileManager.default.fileExists(atPath:file.path) else {return []}
        let data=try Data(contentsOf:file)
        guard data.count<=1_000_000 else {throw AgentError.message("Слишком большой реестр проектов.")}
        let result=try JSONDecoder().decode([WorkspaceDefinition].self,from:data)
        for value in result {try value.validate()}
        return result
    }
    func save(_ raw:String) throws {
        let project=try JSONDecoder().decode(WorkspaceDefinition.self,from:Data(raw.utf8))
        try project.validate()
        var rows=try list();rows.removeAll{$0.id==project.id};rows.append(project)
        try write(rows)
    }
    func remove(_ id:String) throws {try write(list().filter{$0.id != id})}
    private func write(_ rows:[WorkspaceDefinition]) throws {
        let data=try JSONEncoder().encode(rows)
        guard rows.count<=40,data.count<=1_000_000 else {throw AgentError.message("Лимит проектов: 40 / 1 МБ.")}
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        try data.write(to:file,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
    }
    func export(_ id:String) throws -> WorkspacePackage {
        guard let workspace=try list().first(where:{$0.id==id}) else {throw AgentError.message("Проект не найден.")}
        let root=directory.deletingLastPathComponent()
        let workflows=try WorkflowStore(directory:root.appendingPathComponent("workflows")).list().filter{workspace.workflows.contains($0.key)}
        let prompts=try PromptLibrary(directory:root.appendingPathComponent("prompts")).list().filter{workspace.prompts.contains($0.definition.id)}
        let services=try AIServiceStore(directory:root.appendingPathComponent("services")).list().filter{workspace.services.contains($0.id)}
        let package=WorkspacePackage(version:1,workspace:workspace,workflows:workflows,prompts:prompts,services:services)
        try package.validate();return package
    }
    // Imported packages are inert. Importing does not modify existing executable stores.
    func importPackage(_ raw:String) throws -> String {
        guard raw.utf8.count<=8_000_000 else {throw AgentError.message("Пакет превышает 8 МБ.")}
        let data=Data(raw.utf8),package=try JSONDecoder().decode(WorkspacePackage.self,from:data)
        try package.validate()
        let imports=directory.appendingPathComponent("imports",isDirectory:true)
        let fm=FileManager.default
        try fm.createDirectory(at:imports,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let files=try fm.contentsOfDirectory(at:imports,includingPropertiesForKeys:nil).filter{$0.pathExtension=="json"}
        guard files.count<20 else {throw AgentError.message("Лимит импортированных пакетов: 20.")}
        let id=UUID().uuidString,url=imports.appendingPathComponent(id+".json")
        try data.write(to:url,options:.atomic)
        try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
        return id
    }
    func imports() throws -> [[String:Any]] {
        let dir=directory.appendingPathComponent("imports")
        guard FileManager.default.fileExists(atPath:dir.path) else {return []}
        return try FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil).filter{$0.pathExtension=="json"}.map {url in
            let id=url.deletingPathExtension().lastPathComponent
            let package=try imported(id)
            return ["id":id,"name":package.workspace.name,"workflows":package.workflows.count,"services":package.services.count]
        }
    }
    func imported(_ id:String) throws -> WorkspacePackage {
        guard let uuid=UUID(uuidString:id) else {throw AgentError.message("Неверный ID пакета.")}
        let url=directory.appendingPathComponent("imports").appendingPathComponent(uuid.uuidString+".json")
        let attrs=try FileManager.default.attributesOfItem(atPath:url.path)
        guard let size=attrs[.size] as? NSNumber,size.intValue<=8_000_000 else {throw AgentError.message("Пакет слишком большой.")}
        let package=try JSONDecoder().decode(WorkspacePackage.self,from:Data(contentsOf:url))
        try package.validate();return package
    }
    func deleteImport(_ id:String) throws {
        guard let uuid=UUID(uuidString:id) else {throw AgentError.message("Неверный ID пакета.")}
        try FileManager.default.removeItem(at:directory.appendingPathComponent("imports").appendingPathComponent(uuid.uuidString+".json"))
    }
}
