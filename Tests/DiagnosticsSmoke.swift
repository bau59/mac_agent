import Foundation
@main struct DiagnosticsSmoke {
    static func main() throws {
        let error=WorkflowFault("adapter.inspect","invalid",serviceID:"gemini")
        let diagnostic=WorkflowDiagnostics.describe(error,phase:"send.acknowledged",step:"2",type:"ai.ask")
        precondition(diagnostic["repairSuggested"] as? Bool==true)
        precondition(diagnostic["uncertain"] as? Bool==true)
        precondition(diagnostic["retryAllowed"] as? Bool==false)
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        let studio=AdapterStudio(directory:root.appendingPathComponent("adapters"))
        let profile=AIService(id:"gemini",name:"Gemini",startURL:"https://example.com/",inspect:"return {};",send:"return {};")
        let profiles=try JSONSerialization.jsonObject(with:JSONEncoder().encode([profile]))
        let record:[String:Any]=["id":UUID().uuidString,"diagnostic":diagnostic,"frozenProfiles":profiles]
        let one=try studio.createRepair(record:record),two=try studio.createRepair(record:record)
        precondition(one==two)
        let before=try studio.remoteTasks();precondition(before.isEmpty)
        try studio.share(one,enabled:true)
        try studio.saveSnapshot(one,structure:"[]")
        let after=try studio.remoteTasks();precondition(after.isEmpty)
        let projects=WorkspaceStore(directory:root.appendingPathComponent("projects"))
        try projects.save(#"{"id":"test","name":"Test","workflows":[],"prompts":[],"services":[],"namespaces":[]}"#)
        let package=try projects.export("test")
        let raw=String(decoding:try JSONEncoder().encode(package),as:UTF8.self)
        let imported=try projects.importPackage(raw)
        let restored=try projects.imported(imported)
        precondition(restored.workspace.id=="test")
        try projects.deleteImport(imported)
        _=try studio.importDraft(profile)
        let drafts=try studio.load()
        precondition(drafts.tasks.contains(where:{$0.drafts.contains(where:{$0.origin=="import"}) && !$0.remote}))
        let metrics=MonitorMetrics.summarize([["state":"completed","elapsedSeconds":30.0],["state":"failed","elapsedSeconds":10.0],["state":"running"]])
        precondition(metrics["total"] as? Int==3)
        precondition(metrics["successRate"] is NSNull)
        precondition((metrics["taskCounts"] as? [String:Int])?["unverified"]==1)
        precondition(metrics["elapsedSeconds"] as? Double==40)
        print("PASS: structured diagnosis, repair deduplication, explicit sharing and inert project import")
    }
}
