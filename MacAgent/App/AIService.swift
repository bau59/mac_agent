import Foundation
import CoreFoundation
import CryptoKit
import UniformTypeIdentifiers

struct AIService: Codable {
    let id: String
    let name: String
    let startURL: String
    let inspect: String
    let send: String
    var prepare: String? = nil
    var configure: String? = nil
    var attachment: String? = nil
    static func bundledChatGPT() throws -> AIService? {
        guard let url=Bundle.main.url(forResource:"chatgpt-adapter",withExtension:"js") else {return nil}
        let source=try String(contentsOf:url,encoding:.utf8)
        func script(_ operation:String)->String {source+"\nreturn macAgentChatGPT(input,'"+operation+"');"}
        let value=AIService(id:"chatgpt",name:"ChatGPT",startURL:"https://chatgpt.com/",inspect:script("inspect"),send:script("send"),prepare:script("prepare"),configure:script("configure"),attachment:script("attachment"))
        try value.validate();return value
    }
    static func bundledGemini() throws -> AIService? {
        guard let url=Bundle.main.url(forResource:"gemini-adapter",withExtension:"js") else {return nil}
        let source=try String(contentsOf:url,encoding:.utf8)
        func script(_ operation:String)->String {source+"\nreturn macAgentGemini(input,'"+operation+"');"}
        let value=AIService(id:"gemini",name:"Gemini",startURL:"https://gemini.google.com/app?pli=1",inspect:script("inspect"),send:script("send"),prepare:script("prepare"),configure:script("configure"),attachment:script("attachment"))
        try value.validate();return value
    }
    static func bundledDeepSeek() throws -> AIService? {
        guard let url=Bundle.main.url(forResource:"deepseek-adapter",withExtension:"js") else {return nil}
        let source=try String(contentsOf:url,encoding:.utf8)
        func script(_ operation:String)->String {source+"\nreturn macAgentDeepSeek(input,'"+operation+"');"}
        let value=AIService(id:"deepseek",name:"DeepSeek",startURL:"https://chat.deepseek.com/",inspect:script("inspect"),send:script("send"),prepare:script("prepare"),configure:script("configure"),attachment:script("attachment"))
        try value.validate();return value
    }
    func validate() throws {
        _ = try WorkflowPlan.name(["id":id],"id")
        for script in [prepare,configure,attachment].compactMap({$0}) {
            guard !script.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,script.utf8.count<=64_000 else {throw AgentError.message("Неверный вспомогательный скрипт AI.")}
        }
        if configure != nil || attachment != nil {
            guard (id=="chatgpt" && URL(string:startURL)?.host=="chatgpt.com") || (id=="gemini" && URL(string:startURL)?.host=="gemini.google.com") || (id=="deepseek" && URL(string:startURL)?.host=="chat.deepseek.com"),
                  prepare != nil,configure != nil,attachment != nil else {throw AgentError.message("Расширенные настройки требуют встроенного AI-адаптера.")}
        }
        guard !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, name.count <= 120,
              BrowserURL.allowed(startURL), URL(string:startURL)?.scheme?.lowercased() == "https",
              !inspect.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              !send.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              inspect.utf8.count <= 64_000, send.utf8.count <= 64_000 else {
            throw AgentError.message("Неверный профиль сервиса: \(id). Нужен HTTPS URL и два JS-скрипта.")
        }
    }
    func allows(_ value:String) -> Bool {
        guard BrowserURL.allowed(value), let expected = URL(string:startURL), let current = URL(string:value) else { return false }
        return current.scheme?.lowercased() == "https" && expected.host?.lowercased() == current.host?.lowercased() &&
            (current.port ?? 443) == (expected.port ?? 443)
    }
}
struct AIServiceStore {
    let directory: URL
    private var file:URL { directory.appendingPathComponent("services.json") }
    func list() throws -> [AIService] {
        var values=try stored()
        if !values.contains(where:{$0.id=="chatgpt"}),let builtin=try AIService.bundledChatGPT(){values.append(builtin)}
        if !values.contains(where:{$0.id=="gemini"}),let builtin=try AIService.bundledGemini(){values.append(builtin)}
        if !values.contains(where:{$0.id=="deepseek"}),let builtin=try AIService.bundledDeepSeek(){values.append(builtin)}
        return values
    }
    private func stored() throws -> [AIService] {
        guard FileManager.default.fileExists(atPath:file.path) else { return [] }
        let values = try JSONDecoder().decode([AIService].self,from:Data(contentsOf:file))
        for value in values { try value.validate() }
        guard Set(values.map(\.id)).count == values.count else { throw AgentError.message("Повтор ID сервиса.") }
        return values
    }
    func save(_ raw:String) throws {
        guard raw.utf8.count <= 160_000 else { throw AgentError.message("Профиль слишком большой.") }
        let value = try JSONDecoder().decode(AIService.self,from:Data(raw.utf8))
        try value.validate()
        var values = try stored(); values.removeAll{$0.id == value.id}; values.append(value)
        try write(values)
    }
    func delete(_ id:String) throws {
        var values = try stored(); values.removeAll{$0.id == id}; try write(values)
    }
    private func write(_ values:[AIService]) throws {
        let fm = FileManager.default
        try fm.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let data = try JSONEncoder().encode(values)
        guard data.count <= 4_000_000 else { throw AgentError.message("Лимит профилей: 4 МБ.") }
        try data.write(to:file,options:.atomic)
        try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
    }
}
struct AIObservation {
    let ready:Bool
    let busy:Bool
    let count:Int
    let text:String
    let cancelled:Bool
    init(_ raw:Any) throws {
        guard let obj = raw as? [String:Any] else { throw AgentError.message("inspect должен вернуть объект.") }
        if let error = obj["error"] as? String, !error.isEmpty { throw AgentError.message("Сервис: " + String(error.prefix(1000))) }
        guard let ready = obj["ready"] as? NSNumber, CFGetTypeID(ready) == CFBooleanGetTypeID(),
              let busy = obj["busy"] as? NSNumber, CFGetTypeID(busy) == CFBooleanGetTypeID(),
              let count = obj["count"] as? Int, count >= 0, count <= 100_000,
              let text = obj["text"] as? String, text.utf8.count <= 1_000_000 else {
            throw AgentError.message("inspect: нужны ready/busy (boolean), count (integer), text (string).")
        }
        let cancelled:Bool
        if let value=obj["cancelled"] {
            guard let flag=value as? NSNumber,CFGetTypeID(flag)==CFBooleanGetTypeID() else {
                throw AgentError.message("inspect: cancelled должен быть boolean.")
            }
            cancelled=flag.boolValue
        } else {cancelled=false}
        guard !cancelled || (!ready.boolValue && !busy.boolValue && text.isEmpty) else {
            throw AgentError.message("inspect: противоречивое состояние отменённого ответа.")
        }
        self.ready=ready.boolValue; self.busy=busy.boolValue; self.count=count; self.text=text;self.cancelled=cancelled
    }
}
/// Completion needs a newly appended assistant turn AND several identical idle samples.
/// A busy flag disappearing alone never counts as success.
struct AIResponseTracker {
    let baseline:Int
    private var last:String? = nil
    private var lastCount:Int? = nil
    private var stable=0
    init(baseline:Int) { self.baseline=baseline }
    mutating func observe(_ value:AIObservation) -> String? {
        guard value.ready, !value.busy, value.count > baseline,
              !value.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
            stable=0; last=nil; lastCount=nil; return nil
        }
        if last == value.text && lastCount == value.count { stable += 1 }
        else { stable=1; last=value.text; lastCount=value.count }
        return stable >= 3 ? value.text : nil
    }
}
struct AIChatOptions {
    let url:String
    let mode:String
    init(url:String,mode:String) throws {
        if URLComponents(string:url)?.host=="chat.deepseek.com" {
            guard url=="https://chat.deepseek.com/",["normal","deepthink","search","deepthink_search"].contains(mode) else {throw AgentError.message("DeepSeek: нужен новый чат и допустимый режим.")}
            self.url=url;self.mode=mode;return
        }
        if let u=URLComponents(string:url),u.host=="gemini.google.com" {
            guard u.scheme=="https",u.port==nil,u.user==nil,u.password==nil,u.fragment==nil,u.path=="/app",
                  url=="https://gemini.google.com/app?pli=1",["auto","temporary"].contains(mode) else {throw AgentError.message("Gemini: нужен новый чат /app?pli=1 и режим auto или temporary.")}
            self.url=url;self.mode=mode;return
        }
        guard let u=URLComponents(string:url),u.scheme=="https",u.host=="chatgpt.com",u.port==nil,u.user==nil,u.password==nil,u.fragment==nil,
              ["chat","work"].contains(mode) else {throw AgentError.message("Неверные настройки ChatGPT.")}
        let project=u.path.range(of:#"^/g/g-p-[a-fA-F0-9]{32}(?:-[^/]+)?/project$"#,options:.regularExpression) != nil
        let query=u.queryItems ?? []
        let temp=query.count==1 && query[0].name=="temporary-chat" && query[0].value=="true"
        guard (u.path=="/" || project),query.isEmpty || temp, !temp || (!project && mode=="chat") else {
            throw AgentError.message("Выберите главный экран ChatGPT или страницу проекта. Временный чат доступен только в обычном режиме вне проекта.")
        }
        self.url=url;self.mode=mode
    }
    var object:[String:Any] {["url":url,"mode":mode]}
}
struct AIWindow {
    let id:Int
    let service:AIService
    var chat:AIChatOptions? = nil
}
struct AIFileRef: Codable {
    let id:String
    let name:String
    let size:Int
    let sha256:String
    let mime:String
    func validate() throws {
        guard let uuid=UUID(uuidString:id),uuid.uuidString.lowercased()==id,
              !name.isEmpty,name.utf8.count<=240,name != ".",name != "..",!name.contains("/"),!name.contains("\\"),!name.unicodeScalars.contains(where:{$0.value<32}),
              (1...20_000_000).contains(size),sha256.range(of:#"^[a-f0-9]{64}$"#,options:.regularExpression) != nil,
              mime.utf8.count<=150,!mime.isEmpty else {throw AgentError.message("Недопустимая ссылка на вложение.")}
    }
    static func parse(_ raw:Any?) throws -> [AIFileRef] {
        guard let raw else{return []}
        let files=try JSONDecoder().decode([AIFileRef].self,from:JSONSerialization.data(withJSONObject:raw))
        guard files.count<=10,Set(files.map(\.id)).count==files.count,Set(files.map(\.name)).count==files.count else {throw AgentError.message("До 10 вложений с уникальными именами.")}
        for f in files{try f.validate()}
        guard files.reduce(0,{$0+$1.size})<=50_000_000 else {throw AgentError.message("До 50 МБ вложений на сообщение.")}
        return files
    }
    var object:[String:Any] {["id":id,"name":name,"size":size,"sha256":sha256,"mime":mime]}
}
struct AIFileStore {
    let directory:URL
    static func local() throws -> AIFileStore {
        AIFileStore(directory:try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true).appendingPathComponent("MacAgent/attachments",isDirectory:true))
    }
    private static func digest(_ data:Data)->String {SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined()}
    func importFiles(_ urls:[URL]) throws -> [AIFileRef] {
        guard !urls.isEmpty,urls.count<=10 else {throw AgentError.message("Выберите до 10 файлов.")}
        let fm=FileManager.default
        try fm.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        var refs:[AIFileRef]=[],written:[URL]=[],total=0
        do {
            for url in urls {
                let v=try url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
                guard url.isFileURL,v.isRegularFile==true,let size=v.fileSize,(1...20_000_000).contains(size),total+size<=50_000_000 else {throw AgentError.message("Файл должен быть обычным непустым файлом до 20 МБ; всего до 50 МБ.")}
                let data=try Data(contentsOf:url);guard data.count==size else {throw AgentError.message("Файл изменился при чтении.")}
                let f=AIFileRef(id:UUID().uuidString.lowercased(),name:url.lastPathComponent,size:size,sha256:Self.digest(data),mime:UTType(filenameExtension:url.pathExtension)?.preferredMIMEType ?? "application/octet-stream")
                try f.validate();guard !refs.contains(where:{$0.name==f.name}) else {throw AgentError.message("Имена вложений должны быть уникальны.")}
                let target=directory.appendingPathComponent(f.id+".data")
                guard !fm.fileExists(atPath:target.path) else {throw AgentError.message("Повтор ID вложения.")}
                try data.write(to:target,options:.atomic);written.append(target)
                try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:target.path)
                refs.append(f);total+=size
            }
            return refs
        } catch {for url in written{try? fm.removeItem(at:url)};throw error}
    }
    func read(_ f:AIFileRef) throws -> Data {
        try f.validate()
        let url=directory.appendingPathComponent(f.id+".data")
        let v=try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        guard v.isRegularFile==true,v.isSymbolicLink != true,v.fileSize==f.size else {throw AgentError.message("Локальная копия вложения отсутствует или изменена: "+f.name)}
        let data=try Data(contentsOf:url)
        guard data.count==f.size,Self.digest(data)==f.sha256 else {throw AgentError.message("Контрольная сумма вложения не совпадает: "+f.name)}
        return data
    }
}
