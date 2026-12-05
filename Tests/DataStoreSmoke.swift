import Foundation
@main struct DataStoreSmoke {
    @MainActor static func main() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        let store=DataStore(directory:root)
        try store.put("demo","cursor",value:1)
        let next=DataStore(directory:root)
        let first=try next.get("demo","cursor")
        precondition(first["value"] as? Int==1)
        try next.put("demo","cursor",value:NSNull())
        let exists=try next.exists("demo","cursor")
        precondition(exists)
        let value=try next.get("demo","cursor")
        precondition(value["value"] is NSNull)
        try next.put("demo","report",value:["completed":true],archived:true)
        do {try next.put("demo","report",value:0);fatalError("Archive overwritten")} catch {}
        do {try next.remove("demo","report");fatalError("Archive deleted")} catch {}
        let browser=NoDataBrowser(),engine=WorkflowEngine()
        let raw=#"{"version":1,"name":"Persist","steps":[{"type":"variable.set","name":"report","value":{"ok":true}},{"type":"data.put","namespace":"demo","key":"last","variable":"report"},{"type":"data.archive","namespace":"demo","variable":"report","saveAs":"archiveKey"}]}"#
        try engine.start(WorkflowPlan(raw),browser:browser,dataStore:store)
        while engine.isRunning {try await Task.sleep(nanoseconds:10_000_000)}
        let status=engine.status()
        precondition(status["state"] as? String=="completed",String(describing:status["error"]))
        let key=(status["variables"] as? [String:Any])?["archiveKey"] as? String ?? ""
        let archived=try store.get("demo",key)
        precondition(archived["archived"] as? Bool==true)
        let read=#"{"version":1,"name":"Read","steps":[{"type":"data.exists","namespace":"demo","key":"last","saveAs":"exists"},{"type":"data.get","namespace":"demo","key":"last","saveAs":"result"},{"type":"data.delete","namespace":"demo","key":"last"}]}"#
        try engine.start(WorkflowPlan(read),browser:browser,dataStore:next)
        while engine.isRunning {try await Task.sleep(nanoseconds:10_000_000)}
        let result=engine.status()
        precondition(result["state"] as? String=="completed")
        precondition((result["variables"] as? [String:Any])?["exists"] as? Bool==true)
        let remaining=try next.exists("demo","last")
        precondition(!remaining)
        print("PASS: persisted JSON values, null, immutable archive, cross-run data blocks")
    }
}
final class NoDataBrowser:WorkflowBrowser {
    func launch() throws {fatalError("Unexpected browser action")}
    func snapshot() throws -> BrowserSnapshot {fatalError("Unexpected browser action")}
    func workflowOpen(url:String) throws -> Int {fatalError("Unexpected browser action")}
    func javascript(windowID:Int,index:Int,expectedURL:String,source:String) throws -> Any {fatalError("Unexpected browser action")}
    func tabAction(_ action:String,windowID:Int,index:Int,expectedURL:String) throws {fatalError("Unexpected browser action")}
}
