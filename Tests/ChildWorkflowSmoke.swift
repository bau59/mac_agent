import Foundation

@main struct ChildWorkflowSmoke {
    @MainActor static func main() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        let history=RunHistoryStore(directory:root)
        let engine=WorkflowEngine(),browser=ChildNoBrowser()
        let raw=#"{"version":1,"name":"Parent","steps":[{"type":"variable.set","name":"report","value":"hello"},{"type":"workflow.call","workflowName":"Check","inputs":{"inputReport":"report"},"outputs":{"verdict":"checked"},"saveAs":"review","steps":[{"type":"variable.template","name":"checked","template":"checked {{text}}","inputs":{"text":"inputReport"}},{"type":"variable.set","name":"report","value":"child only"},{"type":"workflow.call","workflowName":"Inner","inputs":{"v":"checked"},"outputs":{"v":"v"},"saveAs":"nested","steps":[{"type":"log","message":"inner"}]}]}]}"#
        try engine.start(WorkflowPlan(raw),browser:browser,history:history)
        while engine.isRunning {try await Task.sleep(nanoseconds:10_000_000)}
        let s=engine.status()
        precondition(s["state"] as? String=="completed",String(describing:s["error"]))
        let vars=s["variables"] as? [String:Any] ?? [:]
        precondition(vars["report"] as? String=="hello")
        precondition(vars["checked"]==nil && vars["nested"]==nil)
        precondition((vars["review"] as? [String:Any])?["verdict"] as? String=="checked hello")
        let record=try history.get(s["id"] as? String ?? "")
        precondition((record["callFrames"] as? [[String:Any]])?.isEmpty==true)
        let bad=#"{"version":1,"name":"A","steps":[{"type":"workflow.call","workflowName":"B","saveAs":"r","steps":[{"type":"workflow.call","workflowName":"A","saveAs":"r","steps":[{"type":"log","message":"x"}]}]}]}"#
        do {_=try WorkflowPlan(bad);fatalError("Cycle accepted")} catch {}
        let fail=#"{"version":1,"name":"Parent","steps":[{"type":"workflow.call","workflowName":"Check","saveAs":"result","outputs":{"x":"missing"},"steps":[{"type":"log","message":"x"}]}]}"#
        try engine.start(WorkflowPlan(fail),browser:browser,history:history)
        while engine.isRunning {try await Task.sleep(nanoseconds:10_000_000)}
        let failure=engine.status()
        precondition(failure["state"] as? String=="failed")
        precondition(failure["callStack"] as? [String]==["Check"])
        print("PASS: child input/output isolation, nested calls, cycles rejected, failed frame retained")
    }
}
final class ChildNoBrowser:WorkflowBrowser {
    func launch() throws {fatalError("Unexpected browser action")}
    func snapshot() throws -> BrowserSnapshot {fatalError("Unexpected browser action")}
    func workflowOpen(url:String) throws -> Int {fatalError("Unexpected browser action")}
    func javascript(windowID:Int,index:Int,expectedURL:String,source:String) throws -> Any {fatalError("Unexpected browser action")}
    func tabAction(_ action:String,windowID:Int,index:Int,expectedURL:String) throws {fatalError("Unexpected browser action")}
}
