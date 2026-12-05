import Foundation

struct PromptDefinition: Codable {
    let id:String
    let name:String
    let template:String

    static func parameters(_ template:String) throws -> [String] {
        guard !template.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              template.utf8.count<=64_000 else {throw AgentError.message("Шаблон должен содержать от 1 до 64000 байт.")}
        let regex=try NSRegularExpression(pattern:#"\{\{([A-Za-z_][A-Za-z0-9_]{0,63})\}\}"#)
        let ns=template as NSString
        let matches=regex.matches(in:template,range:NSRange(location:0,length:ns.length))
        let keys=Set(matches.map{ns.substring(with:$0.range(at:1))})
        guard keys.count<=32 else {throw AgentError.message("Максимум 32 параметра.")}
        return keys.sorted()
    }
    func validate() throws {
        _=try WorkflowPlan.name(["id":id],"id")
        guard !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,name.count<=120 else {
            throw AgentError.message("Укажите название до 120 символов.")
        }
        _=try Self.parameters(template)
    }
}
struct PromptVersion: Codable {
    let version:Int
    let definition:PromptDefinition
    let createdAt:Date
    let parameters:[String]
}
struct PromptLibrary {
    let directory:URL
    static func local() throws -> PromptLibrary {
        let root=try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        return PromptLibrary(directory:root.appendingPathComponent("MacAgent/prompts",isDirectory:true))
    }
    private var file:URL {directory.appendingPathComponent("library.json")}
    func list() throws -> [PromptVersion] {
        guard FileManager.default.fileExists(atPath:file.path) else {return []}
        let attrs=try FileManager.default.attributesOfItem(atPath:file.path)
        guard let size=attrs[.size] as? NSNumber,size.intValue<=12_000_000 else {throw AgentError.message("Библиотека слишком большая.")}
        let decoder=JSONDecoder();decoder.dateDecodingStrategy = .secondsSince1970
        let rows=try decoder.decode([PromptVersion].self,from:Data(contentsOf:file))
        var seen=Set<String>()
        for row in rows {
            try row.definition.validate()
            guard row.version>0,row.version<=1_000_000,
                  row.parameters == (try PromptDefinition.parameters(row.definition.template)),
                  seen.insert(row.definition.id+":"+String(row.version)).inserted else {
                throw AgentError.message("Повреждённая версия промпта.")
            }
        }
        return rows
    }
    @discardableResult func create(_ raw:String) throws -> PromptVersion {
        guard raw.utf8.count<=150_000 else {throw AgentError.message("JSON промпта слишком большой.")}
        let definition=try JSONDecoder().decode(PromptDefinition.self,from:Data(raw.utf8))
        try definition.validate()
        var rows=try list()
        guard rows.count<300 else {throw AgentError.message("Лимит: 300 версий промптов.")}
        let prior=rows.filter{$0.definition.id==definition.id}
        guard prior.count<50 else {throw AgentError.message("Лимит: 50 версий на промпт. Создайте новый ID.")}
        let version=(prior.map(\.version).max() ?? 0)+1
        guard version<=1_000_000 else {throw AgentError.message("Лимит номера версии.")}
        let entry=PromptVersion(version:version,definition:definition,createdAt:Date(),parameters:try PromptDefinition.parameters(definition.template))
        rows.append(entry)
        let fm=FileManager.default
        try fm.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let encoder=JSONEncoder();encoder.dateEncodingStrategy = .secondsSince1970
        let data=try encoder.encode(rows)
        guard data.count<=12_000_000 else {throw AgentError.message("Лимит библиотеки: 12 МБ.")}
        try data.write(to:file,options:.atomic)
        try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
        return entry
    }
    // Execution only consumes the embedded snapshot, never the mutable library.
    static func validateBlock(_ step:[String:Any]) throws {
        _=try WorkflowPlan.name(step,"promptID")
        _=try WorkflowPlan.integer(step,"promptVersion",1...1_000_000)
        _=try WorkflowPlan.name(step,"saveAs")
        let template=try WorkflowPlan.text(step,"template")
        let keys=try PromptDefinition.parameters(template)
        let bindings=try WorkflowPlan.inputs(step)
        guard Set(keys)==Set(bindings.keys) else {
            throw AgentError.message("Входы промпта должны точно совпадать с параметрами шаблона: "+keys.joined(separator:", "))
        }
    }
}
