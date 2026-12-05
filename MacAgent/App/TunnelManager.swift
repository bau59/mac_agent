import Foundation
import AppKit
import Security
import Darwin

/// Credentials never cross the WebKit bridge or the MCP API.
struct TunnelConsent:Codable {
    let tunnelID:String
    let grants:[QueuedWorkflow]
    let reports:Bool
}
final class TunnelManager {
    static let shared=TunnelManager()
    private let service="com.localsoft.MacAgent.tunnel"
    private var child:Process?
    private var directory:URL?
    private var generation=UUID()
    private var state="off"
    private var detail=""
    private var checking=false
    private var tunnelID=""
    private var session:URLSession?
    private var reconnect=false
    private var retryCount=0
    private var retryAt:Date?
    private var readyAt:Date?
    private var launchedAt=Date()
    private var reconnecting=false
    private let consentKey="MacAgent.tunnel.autostart"
    private func consentURL() throws -> URL {try LocalWire.directory().appendingPathComponent("tunnel-consent.json")}
    private func keyQuery(_ account:String)->[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:account]
    }
    private func readKey(_ account:String) throws -> String {
        var query=keyQuery(account);query[kSecReturnData as String]=true
        query[kSecMatchLimit as String]=kSecMatchLimitOne
        var item:CFTypeRef?
        let status=SecItemCopyMatching(query as CFDictionary,&item)
        if status==errSecItemNotFound{return ""}
        guard status==errSecSuccess,let data=item as? Data,let value=String(data:data,encoding:.utf8) else {
            throw AgentError.message("Не удалось прочитать Keychain (\(status)).")
        }
        return value
    }
    private func writeKey(_ value:String,account:String) throws {
        let query=keyQuery(account),data=Data(value.utf8)
        var status=SecItemUpdate(query as CFDictionary,[kSecValueData as String:data] as CFDictionary)
        if status==errSecItemNotFound {
            var item=query;item[kSecValueData as String]=data
            status=SecItemAdd(item as CFDictionary,nil)
        }
        guard status==errSecSuccess else {throw AgentError.message("Не удалось сохранить Keychain (\(status)).")}
    }
    func forget() throws {
        guard child==nil else {throw AgentError.message("Сначала отключите туннель.")}
        for account in ["id","runtime-key"] {
            let status=SecItemDelete(keyQuery(account) as CFDictionary)
            guard status==errSecSuccess || status==errSecItemNotFound else {throw AgentError.message("Не удалось очистить Keychain (\(status)).")}
        }
        revokeConsent()
        tunnelID=""
    }
    func status()->[String:Any] {
        ["state":state,"detail":detail,"running":child?.isRunning ?? false,"id":tunnelID,"autoConnect":UserDefaults.standard.bool(forKey:consentKey),"reconnect":reconnect,"retryCount":retryCount]
    }
    func setup(names:[String],reports:Bool,automatic:Bool=false) throws {
        guard child==nil,retryAt==nil else {throw AgentError.message("Туннель уже запущен, переподключается или останавливается.")}
        guard !WorkflowScheduler.shared.updateInProgress,!WorkflowEngine.shared.isRunning else {throw AgentError.message("Дождитесь завершения текущей операции.")}
        let alert=NSAlert()
        alert.messageText="Подключить OpenAI Secure MCP Tunnel"
        alert.informativeText="Укажите Tunnel ID и runtime API key с Tunnels Read + Use. Не используйте административный ключ. Указанные сценарии станут доступны через туннель после авторизации в ChatGPT." + (automatic ? "\nРазрешено автоматически подключать эти фиксированные сценарии при следующем запуске MacAgent и после обрыва связи.":"")
        let id=NSTextField(string:try readKey("id"))
        id.placeholderString="tunnel_..."
        let key=NSSecureTextField(string:"")
        key.placeholderString="Runtime API key (пусто — сохранённый)"
        let box=NSStackView(views:[id,key]);box.orientation = .vertical
        box.alignment = .leading;box.spacing=8
        id.widthAnchor.constraint(equalToConstant:380).isActive=true
        key.widthAnchor.constraint(equalToConstant:380).isActive=true
        box.frame=NSRect(x:0,y:0,width:380,height:64)
        alert.accessoryView=box
        alert.addButton(withTitle:"Подключить")
        alert.addButton(withTitle:"Отмена")
        guard alert.runModal() == .alertFirstButtonReturn else {return}
        let value=id.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        let credential=try key.stringValue.isEmpty ? readKey("runtime-key") : key.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        guard value.range(of:#"^tunnel_(?:[a-z0-9]{4}_)?[a-z0-9]{32}$"#,options:.regularExpression) != nil,
              credential.hasPrefix("sk-"),!credential.contains(where:{$0.isWhitespace}),credential.count<=4096 else {
            throw AgentError.message("Неверный Tunnel ID или runtime API key.")
        }
        // Revoke prior local grants before creating explicitly selected new grants.
        guard !WorkflowEngine.shared.isRunning,!WorkflowScheduler.shared.updateInProgress else {throw AgentError.message("Началась другая операция.")}
        try writeKey(credential,account:"runtime-key");try writeKey(value,account:"id")
        revokeConsent()
        LocalAPI.shared.disable()
        try LocalAPI.shared.enable(names:names,reports:reports)
        do {
            try start(id:value,key:credential)
            reconnect=automatic;retryCount=0
            if automatic {
                let consent=TunnelConsent(tunnelID:value,grants:LocalAPI.shared.approvedJobs(),reports:reports)
                let data=try JSONEncoder().encode(consent)
                guard data.count<=16_000_000 else {throw AgentError.message("Снимок разрешений слишком большой.")}
                let url=try consentURL()
                try data.write(to:url,options:.atomic)
                try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
                UserDefaults.standard.set(true,forKey:consentKey)
            }
        } catch {stop();throw error}
    }
    // Do not restore an outdated, previously frozen grant at the next app launch.
    // Keep in-memory retry and the live tunnel running for this API session.
    func clearPersistentConsentForEdits() {
        UserDefaults.standard.set(false,forKey:consentKey)
        if let url=try? consentURL() {try? FileManager.default.removeItem(at:url)}
    }
    private func revokeConsent() {
        UserDefaults.standard.set(false,forKey:consentKey)
        if let url=try? consentURL() {try? FileManager.default.removeItem(at:url)}
        reconnect=false;retryAt=nil;retryCount=0;reconnecting=false
    }
    func restore() {
        guard UserDefaults.standard.bool(forKey:consentKey),child==nil else {return}
        do {
            let url=try consentURL(),attrs=try FileManager.default.attributesOfItem(atPath:url.path)
            guard let size=attrs[.size] as? NSNumber,size.intValue<=16_000_000 else {throw AgentError.message("Повреждённое разрешение туннеля.")}
            let consent=try JSONDecoder().decode(TunnelConsent.self,from:Data(contentsOf:url))
            let id=try readKey("id"),key=try readKey("runtime-key")
            guard id==consent.tunnelID,!key.isEmpty else {throw AgentError.message("Реквизиты туннеля изменены.")}
            try LocalAPI.shared.enable(names:consent.grants.map(\.name),reports:consent.reports,approved:consent.grants)
            reconnect=true;retryCount=0;tunnelID=id
            do {try start(id:id,key:key)}
            catch {scheduleRetry()}
        } catch {
            LocalAPI.shared.disable();revokeConsent();state="failed";detail="Автоподключение не выполнено: "+error.localizedDescription
        }
    }
    private func scheduleRetry() {
        guard reconnect,retryCount<5 else {
            LocalAPI.shared.disable();revokeConsent();state="failed";detail="Лимит переподключений. Подключите туннель вручную.";return
        }
        retryCount+=1;retryAt=Date().addingTimeInterval(min(60,pow(2,Double(retryCount))))
        state="retrying";detail="Переподключение: \(retryCount)/5"
    }
    private func start(id:String,key:String) throws {
        guard let bin=Bundle.main.executableURL?.deletingLastPathComponent() else {throw AgentError.message("Не найден bundle приложения.")}
        let binary=bin.appendingPathComponent("tunnel-client"),helper=bin.appendingPathComponent("macagent-mcp")
        guard FileManager.default.isExecutableFile(atPath:binary.path),FileManager.default.isExecutableFile(atPath:helper.path) else {
            throw AgentError.message("В сборке отсутствует tunnel-client или MCP helper.")
        }
        let root=try LocalWire.directory().appendingPathComponent("tunnel-"+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        do {
            // Fixed configuration; do not inherit other profiles or tunnel destinations.
            let config=root.appendingPathComponent("config.yaml")
            try Data("config_version: 1\n".utf8).write(to:config,options:.atomic)
            let proc=Process()
            proc.executableURL=binary
            let escaped=helper.path.replacingOccurrences(of:"'",with:"'\\''")
            proc.arguments=["run","--config",config.path,"--control-plane.tunnel-id",id,
                "--mcp.command","'"+escaped+"'","--mcp.stdio-send-initialized-notification",
                "--health.listen-addr","127.0.0.1:0","--health.url-file",root.appendingPathComponent("health-url").path]
            proc.environment=["HOME":NSHomeDirectory(),"PATH":"/usr/bin:/bin:/usr/sbin:/sbin",
                              "TMPDIR":NSTemporaryDirectory(),"CONTROL_PLANE_API_KEY":key]
            proc.currentDirectoryURL=root
            proc.standardInput=FileHandle.nullDevice;proc.standardOutput=FileHandle.nullDevice
            proc.standardError=FileHandle.nullDevice
            let current=UUID()
            proc.terminationHandler={ [weak self] p in
                DispatchQueue.main.async {
                    guard let self,self.generation==current else {return}
                    let expected=self.state=="stopping"
                    self.child=nil;self.clean()
                    if !expected && self.reconnect {
                        self.scheduleRetry()
                    } else {
                        self.state=expected ? "off":"failed"
                        self.detail=expected ? "":"tunnel-client завершился: \(p.terminationStatus). Проверьте ключ и разрешения."
                        LocalAPI.shared.disable()
                    }
                }
            }
            generation=current
            try proc.run()
            child=proc;directory=root;tunnelID=id;state="connecting";detail="Ожидание /readyz";launchedAt=Date();readyAt=nil;reconnecting=false
            let cfg=URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest=3;cfg.timeoutIntervalForResource=5
            cfg.connectionProxyDictionary=[:]
            session=URLSession(configuration:cfg)
        } catch {try? FileManager.default.removeItem(at:root);throw error}
    }
    private func clean(){
        session?.invalidateAndCancel();session=nil;checking=false
        if let directory {try? FileManager.default.removeItem(at:directory)}
        directory=nil
    }
    func stop(){
        revokeConsent()
        LocalAPI.shared.disable()
        guard let child else {clean();state="off";detail="";return}
        state="stopping";detail=""
        if child.isRunning {child.terminate()}
        let current=generation
        DispatchQueue.main.asyncAfter(deadline:.now()+5){[weak self] in
            guard let self,self.generation==current,let p=self.child,p.isRunning else{return}
            Darwin.kill(p.processIdentifier,SIGKILL)
        }
    }
    func shutdown(){
        reconnect=false;retryAt=nil;generation=UUID()
        LocalAPI.shared.disable()
        if let child,child.isRunning {child.terminate()}
        clean()
    }
    func tick(){
        guard !WorkflowScheduler.shared.updateInProgress else{return}
        if child==nil,let retryAt,Date()>=retryAt {
            self.retryAt=nil
            do {
                let id=try readKey("id"),key=try readKey("runtime-key")
                guard id==tunnelID,!key.isEmpty else {throw AgentError.message("Реквизиты изменены.")}
                try start(id:id,key:key)
            } catch {scheduleRetry()}
            return
        }
        guard let child,child.isRunning,state != "stopping",!reconnecting,!checking,let directory,let session else{return}
        if reconnect,Date().timeIntervalSince(readyAt ?? launchedAt)>90 {
            reconnecting=true;state="retrying";detail="Нет готовности более 90 секунд. Перезапуск клиента."
            child.terminate()
            let current=generation
            DispatchQueue.main.asyncAfter(deadline:.now()+5){[weak self] in
                guard let self,self.generation==current,let p=self.child,p.isRunning else{return}
                Darwin.kill(p.processIdentifier,SIGKILL)
            }
            return
        }
        guard let raw=try? String(contentsOf:directory.appendingPathComponent("health-url"),encoding:.utf8),
              let base=URL(string:raw.trimmingCharacters(in:.whitespacesAndNewlines)),
              base.scheme=="http",base.host=="127.0.0.1",base.port != nil,base.user==nil,base.password==nil else{return}
        checking=true
        let current=generation
        session.dataTask(with:base.appendingPathComponent("readyz")){[weak self] _,response,error in
            let ready=error==nil && (response as? HTTPURLResponse)?.statusCode==200
            DispatchQueue.main.async {
                guard let self,self.generation==current,self.state != "stopping",self.child != nil else{return}
                self.checking=false;self.state=ready ? "ready":"connecting"
                if ready {
                    self.readyAt=Date()
                    if Date().timeIntervalSince(self.launchedAt)>120 {self.retryCount=0}
                }
                self.detail=ready ? "Локальный /readyz: OK. Подключение ChatGPT проверяется отдельно.":"Туннель ещё не готов или соединение прервано."
            }
        }.resume()
    }
}
