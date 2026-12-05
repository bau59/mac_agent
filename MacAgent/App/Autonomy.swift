import Foundation
import AppKit
import ServiceManagement
import UserNotifications

final class AutonomyManager {
    static let shared=AutonomyManager()
    private let defaults=UserDefaults.standard
    private var activity:NSObjectProtocol?
    private var lastTerminals=Set<String>()
    private var notificationDetail=""
    private var repairDetail=""
    private var requesting=false
    private var notificationGeneration=UUID()
    private var notificationAllowed=false
    private var lastFailure=""
    private func flag(_ name:String)->Bool {defaults.bool(forKey:"MacAgent."+name)}
    private func set(_ name:String,_ value:Bool){defaults.set(value,forKey:"MacAgent."+name)}
    private func loginStatus()->String {
        switch SMAppService.mainApp.status {
        case .enabled:return "enabled"
        case .notRegistered:return "off"
        case .requiresApproval:return "approval"
        case .notFound:return "notFound"
        @unknown default:return "unknown"
        }
    }
    func status()->[String:Any] {
        ["login":loginStatus(),"keepAwake":flag("keepAwake"),"keepTunnelAwake":flag("keepTunnelAwake"),
         "awake":activity != nil,"notifications":flag("notifications") && notificationAllowed,
         "notificationDetail":notificationDetail,"autoRepair":flag("autoRepair"),"repairDetail":repairDetail]
    }
    func login(_ enabled:Bool) throws {
        if enabled {
            if SMAppService.mainApp.status != .enabled && SMAppService.mainApp.status != .requiresApproval {try SMAppService.mainApp.register()}
        } else if SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval {
            try SMAppService.mainApp.unregister()
        }
    }
    func preferences(awake:Bool,tunnelAwake:Bool,repair:Bool) {
        set("keepAwake",awake);set("keepTunnelAwake",tunnelAwake);set("autoRepair",repair)
    }
    func refreshPermission() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            DispatchQueue.main.async {
                self.notificationAllowed=[UNAuthorizationStatus.authorized,.provisional].contains(settings.authorizationStatus)
                self.notificationDetail=self.notificationAllowed ? "Разрешено macOS":"Не разрешено macOS"
            }
        }
    }
    func notifications(_ enabled:Bool) {
        if !enabled {notificationGeneration=UUID();requesting=false;set("notifications",false);return}
        guard !requesting else{return}
        requesting=true
        let generation=UUID();notificationGeneration=generation
        UNUserNotificationCenter.current().requestAuthorization(options:[.alert,.sound]) {allowed,error in
            DispatchQueue.main.async {
                guard self.notificationGeneration==generation else{return}
                self.requesting=false;self.notificationAllowed=allowed
                self.set("notifications",allowed)
                self.notificationDetail=error?.localizedDescription ?? (allowed ? "Разрешено macOS":"Не разрешено macOS")
            }
        }
    }
    private func notify(_ title:String,_ message:String) {
        guard flag("notifications"),notificationAllowed else{return}
        let content=UNMutableNotificationContent()
        content.title=title;content.body=message
        // No prompt, report, URL, service credential or raw error on lock screen.
        let request=UNNotificationRequest(identifier:UUID().uuidString,content:content,trigger:nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error {DispatchQueue.main.async {self.notificationDetail=error.localizedDescription}}
        }
    }
    @MainActor func tick() {
        let scheduler=WorkflowScheduler.shared,tunnel=TunnelManager.shared.status()
        let active=scheduler.isRunning
        let awake=(active && flag("keepAwake")) || (flag("keepTunnelAwake") && (tunnel["running"] as? Bool==true || tunnel["state"] as? String=="retrying"))
        if awake && activity==nil {activity=ProcessInfo.processInfo.beginActivity(options:[.idleSystemSleepDisabled,.userInitiated],reason:"MacAgent active automation")}
        if !awake,let activity {ProcessInfo.processInfo.endActivity(activity);self.activity=nil}
        var seen=Set<String>()
        for run in scheduler.terminalStatuses() {
            let state=run["state"] as? String ?? "",id=run["id"] as? String ?? ""
            guard ["completed","failed","cancelled"].contains(state),!id.isEmpty else {continue}
            let key=id+":"+state+":"+String(run["executed"] as? Int ?? 0)
            seen.insert(key)
            if !lastTerminals.contains(key) {
                let outcome=WorkflowSemantics.outcome(run)
                let messages=["completed":"Задача подтверждена сценарием.","unverified":"Блоки выполнены. Результат задачи не подтверждён.","failed":"Задача не выполнена или возникла ошибка. Проверьте журнал."]
                notify("MacAgent",messages[outcome] ?? "Сценарий остановлен. Проверьте журнал.")
                if state=="failed",flag("autoRepair"),(run["diagnostic"] as? [String:Any])?["repairSuggested"] as? Bool==true {
                    do {
                        let root=try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true).appendingPathComponent("MacAgent")
                        let record=try RunHistoryStore(directory:root.appendingPathComponent("runs")).get(id)
                        _=try AdapterStudio.local().createRepair(record:record)
                        repairDetail="Локальная задача ремонта создана. Требуется разрешение MCP."
                    } catch {repairDetail=error.localizedDescription}
                }
            }
        }
        lastTerminals=seen
        let failure=(tunnel["state"] as? String=="failed") ? (tunnel["detail"] as? String ?? "failed"):""
        if !failure.isEmpty && failure != lastFailure {notify("MacAgent","Туннель недоступен. Проверьте настройки.")}
        lastFailure=failure
    }
    func shutdown() {
        if let activity {ProcessInfo.processInfo.endActivity(activity);self.activity=nil}
    }
}
