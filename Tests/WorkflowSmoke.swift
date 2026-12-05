import Foundation

final class FakeBrowser: WorkflowBrowser {
    var windows: [BrowserWindow] = []
    var calls: [String] = []
    func launch() throws {}
    func snapshot() throws -> BrowserSnapshot { BrowserSnapshot(running:true,windows:windows) }
    func workflowOpen(url:String) throws -> Int {
        let id = windows.count+1
        windows.append(BrowserWindow(id:id,activeIndex:1,tabs:[BrowserTab(index:1,title:"Example",url:url)]))
        return id
    }
    func javascript(windowID:Int,index:Int,expectedURL:String,source:String) throws -> Any {
        calls.append(source)
        if source.contains("document.readyState") { return true }
        if windowID == 1 { return ["title":"Example"] }
        guard source.contains("Example") else { throw AgentError.message("Missing input") }
        return 42
    }
    func tabAction(_ action:String,windowID:Int,index:Int,expectedURL:String) throws {}
}
@main
struct WorkflowSmoke {
    @MainActor static func main() async throws {
        if CommandLine.arguments.count > 1 {
            let raw = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
            _ = try WorkflowPlan(raw)
            print("PASS: visual editor output accepted by native WorkflowPlan")
        }
        let raw = """
        {"version":1,"name":"Test","steps":[
        {"type":"tab.open","tab":"a","url":"https://example.com/"},
        {"type":"wait.ready","tab":"a"},
        {"type":"js.execute","tab":"a","source":"return 1;","saveAs":"data"},
        {"type":"tab.open","tab":"b","url":"https://example.org/"},
        {"type":"js.execute","tab":"b","source":"return input.data;","inputs":{"data":"data"},"saveAs":"answer"},
        {"type":"condition","variable":"answer","equals":42,"then":[{"type":"loop","count":2,"steps":[{"type":"log","message":"yes"}]}],"else":[{"type":"log","message":"no"}]}]}
        """
        let plan = try WorkflowPlan(raw)
        let engine = WorkflowEngine(), browser = FakeBrowser()
        try engine.start(plan,browser:browser)
        while engine.isRunning { try await Task.sleep(nanoseconds:10_000_000) }
        let status = engine.status()
        precondition(status["state"] as? String == "completed")
        precondition((status["variables"] as? [String:Any])?["answer"] as? Int == 42)
        precondition((status["log"] as? [String])?.filter{$0 == "yes"}.count == 2)
        precondition(browser.windows.count == 2)
        let long = try WorkflowPlan(#"{"version":1,"name":"Stop","steps":[{"type":"wait.delay","seconds":60}]}"#)
        try engine.start(long,browser:browser)
        engine.stop()
        while engine.isRunning { try await Task.sleep(nanoseconds:10_000_000) }
        precondition(engine.status()["state"] as? String == "cancelled")
        do {
            _ = try WorkflowPlan(#"{"version":1,"name":"Invalid","steps":[{"type":"loop","count":101,"steps":[{"type":"log","message":"x"}]}]}"#)
            fatalError("Invalid loop accepted")
        } catch {}
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let store = WorkflowStore(directory:root)
        try store.save(raw)
        let saved = try store.list()
        precondition(saved["Test"] == raw)
        try store.delete("Test")
        let remaining = try store.list()
        precondition(remaining.isEmpty)
        let history=RunHistoryStore(directory:root.appendingPathComponent("runs"))
        let coordinator=WorkflowEngine()
        try coordinator.prepareHistory(history)
        let one=WorkflowEngine(),two=WorkflowEngine()
        let first=try WorkflowPlan(#"{"version":1,"name":"First","steps":[{"type":"variable.set","name":"value","value":"one"},{"type":"wait.delay","seconds":60}]}"#)
        let second=try WorkflowPlan(#"{"version":1,"name":"Second","steps":[{"type":"variable.set","name":"value","value":"two"},{"type":"wait.delay","seconds":1}]}"#)
        try one.start(first,browser:browser,history:history,historyPrepared:true)
        try two.start(second,browser:browser,history:history,historyPrepared:true)
        precondition(one.isRunning && two.isRunning)
        let oneID=one.status()["id"] as! String,twoID=two.status()["id"] as! String
        precondition(oneID != twoID)
        let during=try history.get(oneID)
        precondition(during["state"] as? String=="running")
        one.stop()
        while one.isRunning || two.isRunning {try await Task.sleep(nanoseconds:10_000_000)}
        precondition(one.status()["state"] as? String=="cancelled")
        precondition(two.status()["state"] as? String=="completed")
        precondition((two.status()["variables"] as? [String:Any])?["value"] as? String=="two")
        let savedSecond=try history.get(twoID)
        precondition(savedSecond["state"] as? String=="completed")
        print("PASS: isolated parallel engines, independent cancellation and history")
        print("PASS: workflow validation, explicit cross-tab input, variables, condition, loop, cancellation, storage")
    }
}
