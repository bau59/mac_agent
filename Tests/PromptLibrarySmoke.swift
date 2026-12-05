import Foundation

@main struct PromptLibrarySmoke {
    @MainActor static func main() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        let store=PromptLibrary(directory:root)
        let one=try store.create(#"{"id":"review","name":"Review","template":"Check {{report}} / {{report}}"}"#)
        let two=try store.create(#"{"id":"review","name":"Review","template":"New {{other}}"}"#)
        precondition(one.version==1 && two.version==2)
        precondition(one.parameters==["report"])
        let rows=try store.list()
        precondition(rows.count==2 && rows[0].definition.template=="Check {{report}} / {{report}}")
        let step:[String:Any]=["type":"prompt.render","promptID":"review","promptVersion":1,"template":one.definition.template,"inputs":["report":"result"],"saveAs":"prompt"]
        try PromptLibrary.validateBlock(step)
        var invalid=step;invalid["inputs"]=["wrong":"result"]
        do {try PromptLibrary.validateBlock(invalid);fatalError("Invalid input accepted")} catch {}
        let object:[String:Any]=["version":1,"name":"Frozen prompt","steps":[["type":"variable.set","name":"result","value":"literal {{other}}"],step]]
        let raw=String(decoding:try JSONSerialization.data(withJSONObject:object),as:UTF8.self)
        let plan=try WorkflowPlan(raw)
        let engine=WorkflowEngine(),browser=NoBrowser()
        try engine.start(plan,browser:browser)
        while engine.isRunning {try await Task.sleep(nanoseconds:10_000_000)}
        let result=engine.status()
        precondition(result["state"] as? String=="completed",String(describing:result["error"]))
        precondition((result["variables"] as? [String:Any])?["prompt"] as? String=="Check literal {{other}} / literal {{other}}")
        print("PASS: immutable prompt versions, exact input bindings and non-recursive frozen template")
    }
}
final class NoBrowser:WorkflowBrowser {
    func launch() throws {fatalError("Unexpected browser action")}
    func snapshot() throws -> BrowserSnapshot {fatalError("Unexpected browser action")}
    func workflowOpen(url:String) throws -> Int {fatalError("Unexpected browser action")}
    func javascript(windowID:Int,index:Int,expectedURL:String,source:String) throws -> Any {fatalError("Unexpected browser action")}
    func tabAction(_ action:String,windowID:Int,index:Int,expectedURL:String) throws {fatalError("Unexpected browser action")}
}
