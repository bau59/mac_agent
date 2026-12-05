import Foundation

@main struct SemanticsSmoke {
    @MainActor static func main() async throws {
        let engine=WorkflowEngine(),browser=SemanticBrowser()
        let raw=#"{"version":1,"name":"Rejected","steps":[{"type":"variable.set","name":"review","value":"{\"completed\":\"true\",\"reason\":\"wrong type\"}"},{"type":"control.try","codes":["response.format"],"errorAs":"err","steps":[{"type":"json.validate","variable":"review","schema":{"completed":"boolean","reason":"string"},"saveAs":"verdict"}],"onError":[{"type":"variable.set","name":"review","value":"{\"completed\":false,\"reason\":\"incomplete\"}"},{"type":"json.validate","variable":"review","schema":{"completed":"boolean","reason":"string"},"saveAs":"verdict"}]},{"type":"variable.get","variable":"verdict","path":"completed","saveAs":"ok"},{"type":"task.result","variable":"ok"}]}"#
        try engine.start(WorkflowPlan(raw),browser:browser)
        while engine.isRunning {try await Task.sleep(nanoseconds:10_000_000)}
        let rejected=engine.status()
        precondition(rejected["state"] as? String=="completed")
        precondition(rejected["taskOutcome"] as? String=="failed")
        precondition(WorkflowSemantics.outcome(rejected)=="failed")
        let unverified=#"{"version":1,"name":"Legacy","steps":[{"type":"log","message":"done"}]}"#
        try engine.start(WorkflowPlan(unverified),browser:browser)
        while engine.isRunning {try await Task.sleep(nanoseconds:10_000_000)}
        precondition(WorkflowSemantics.outcome(engine.status())=="unverified")
        let succeeded=#"{"version":1,"name":"Success","steps":[{"type":"variable.set","name":"ok","value":true},{"type":"task.result","variable":"ok"}]}"#
        try engine.start(WorkflowPlan(succeeded),browser:browser)
        while engine.isRunning {try await Task.sleep(nanoseconds:10_000_000)}
        precondition(WorkflowSemantics.outcome(engine.status())=="completed")
        for text in [#"{"completed":"true","reason":"x"}"#,#"{"completed":1,"reason":"x"}"#,#"{"completed":true}"#,#"{"completed":true,"reason":"x","extra":0}"#,"text"] {
            do {_=try WorkflowSemantics.parse(text,fields:["completed":"boolean","reason":"string"]);fatalError("Invalid response accepted")} catch {}
        }
        let unsafe=#"{"version":1,"name":"Unsafe","steps":[{"type":"tab.open","tab":"page","url":"https://example.com/"},{"type":"control.try","codes":["response.format"],"errorAs":"err","steps":[{"type":"js.execute","tab":"page","source":"return 1;"}],"onError":[{"type":"variable.set","name":"caught","value":true}]}]}"#
        try engine.start(WorkflowPlan(unsafe),browser:browser)
        while engine.isRunning {try await Task.sleep(nanoseconds:10_000_000)}
        let failure=engine.status()
        precondition(failure["state"] as? String=="failed")
        precondition((failure["variables"] as? [String:Any])?["caught"]==nil)
        precondition(browser.jsCalls==1)
        let m=MonitorMetrics.summarize([rejected,["state":"completed","taskOutcome":"succeeded"],["state":"completed"],failure])
        precondition(m["successRate"] as? Double==50)
        let doc=try String(contentsOfFile:"docs/AI_WORKFLOWS.md",encoding:.utf8)
        guard let marker=doc.range(of:"## Исполнитель и контролёр"),
              let start=doc.range(of:"\u{0060}\u{0060}\u{0060}json\n",range:marker.upperBound..<doc.endIndex),
              let end=doc.range(of:"\n\u{0060}\u{0060}\u{0060}",range:start.upperBound..<doc.endIndex) else {fatalError("Missing example")}
        let example=try WorkflowPlan(String(doc[start.upperBound..<end.lowerBound]))
        // Preserve the actual branching structure. Replace browser/AI calls only.
        func mock(_ steps:[[String:Any]],verdict:String)->[[String:Any]] {
            steps.flatMap {step -> [[String:Any]] in
                let type=step["type"] as? String ?? ""
                if ["ai.newChat","ai.close"].contains(type) {return []}
                if type=="ai.ask" {
                    let isWorker=step["tab"] as? String=="worker"
                    return [["type":"log","message":isWorker ? "mock.worker":"mock.reviewer"],
                            ["type":"variable.set","name":step["saveAs"] ?? "response","value":isWorker ? "report":verdict]]
                }
                var item=step
                for key in ["steps","then","else","onError"] {
                    if let children=step[key] as? [[String:Any]] {item[key]=mock(children,verdict:verdict)}
                }
                return [item]
            }
        }
        for (verdict,expected) in [(#"{"completed":false,"reason":"no"}"#,"failed"),(#"{"completed":true,"reason":"yes"}"#,"succeeded")] {
            let plan:[String:Any]=["version":1,"name":example.name,"steps":mock(example.steps,verdict:verdict)]
            let raw=String(decoding:try JSONSerialization.data(withJSONObject:plan),as:UTF8.self)
            try engine.start(WorkflowPlan(raw),browser:browser)
            while engine.isRunning {try await Task.sleep(nanoseconds:10_000_000)}
            let result=engine.status()
            precondition(result["state"] as? String=="completed",String(describing:result["error"]))
            precondition(result["taskOutcome"] as? String==expected)
            precondition((result["log"] as? [String])?.filter{$0=="mock.worker"}.count==3)
            precondition((result["log"] as? [String])?.filter{$0=="mock.reviewer"}.count==3)
        }
        let profile=AIService(id:"agent",name:"Agent",startURL:"https://example.com/",inspect:"return 1;",send:"return 2;")
        let frozen=try JSONSerialization.jsonObject(with:JSONEncoder().encode([profile]))
        let record:[String:Any]=["plan":succeeded,"frozenProfiles":frozen]
        precondition(WorkflowSnapshotIdentity.matches(raw:succeeded,profiles:[profile],record:record))
        precondition(!WorkflowSnapshotIdentity.matches(raw:unverified,profiles:[profile],record:record))
        precondition(!WorkflowSnapshotIdentity.matches(raw:succeeded,profiles:[],record:record))
        precondition(!WorkflowSnapshotIdentity.matches(raw:succeeded,profiles:[profile],record:["plan":succeeded]))
        precondition(WorkflowSemantics.marker("not COLLECTION_COMPLETED",done:"COLLECTION_COMPLETED",all:"ALL_COLLECTIONS_COMPLETED")=="pending")
        precondition(WorkflowSemantics.marker("report\nCOLLECTION_COMPLETED\n",done:"COLLECTION_COMPLETED",all:"ALL_COLLECTIONS_COMPLETED")=="done")
        precondition(WorkflowSemantics.marker("report\nALL_COLLECTIONS_COMPLETED",done:"COLLECTION_COMPLETED",all:"ALL_COLLECTIONS_COMPLETED")=="all")
        if CommandLine.arguments.count>1 {
            let raw=try String(contentsOfFile:CommandLine.arguments[1],encoding:.utf8)
            let generated=try WorkflowPlan(raw)
            precondition(generated.steps.last?["type"] as? String=="task.result")
            precondition(generated.name=="Translate")
        }
        let matched=#"{"version":1,"name":"Stage","steps":[{"type":"variable.set","name":"report","value":"Result\nTASK_DONE"},{"type":"text.match","variable":"report","marker":"TASK_DONE","saveAs":"ok"},{"type":"task.result","variable":"ok"}]}"#
        try engine.start(WorkflowPlan(matched),browser:browser)
        while engine.isRunning {try await Task.sleep(nanoseconds:10_000_000)}
        precondition(WorkflowSemantics.outcome(engine.status())=="completed")
        let settings=try WebCollection.settings(["hosts":["example.com"],"fields":["title":"text","url":"url"],"query":"Extract","limit":2,"timeout":60])
        let allowed=try WebCollection.urls(["https://example.com/","https://example.com/"],settings:settings);precondition(allowed.count==1)
        for url in ["https://example.com.evil.com/","http://example.com/","https://example.com:8080/","https://user@example.com/","https://127.0.0.1/"] {
            do {_=try WebCollection.urls([url],settings:settings);fatalError("Unsafe URL accepted")}catch{}
        }
        let nodes:[[String:Any]]=[["id":"n1","text":"Actual title","href":"https://example.com/item"]]
        let extracted=try WebCollection.extract(#"{"records":[{"title":"n1","url":"n1"}]}"#,nodes:nodes,fields:settings.fields,url:"https://example.com/")
        precondition((extracted.first?["values"] as? [String:Any])?["title"] as? String=="Actual title")
        for raw in [#"{"records":[{"title":"invented","url":"n1"}]}"#,#"{"records":[{"title":"n1"}]}"#,#"{"records":[{"title":null,"url":null}]}"#] {
            do {_=try WebCollection.extract(raw,nodes:nodes,fields:settings.fields,url:"https://example.com/");fatalError("Invalid selection accepted")}catch{}
        }
        print("PASS: stage marker, public URL allowlist, frozen DOM selection and invalid ID rejection")
        print("PASS: explicit task outcome, strict schema, bounded error branch, ambiguous JS not retried")
    }
}
final class SemanticBrowser:WorkflowBrowser {
    var jsCalls=0
    func launch() throws {}
    func snapshot() throws -> BrowserSnapshot {BrowserSnapshot(running:true,windows:[])}
    func workflowOpen(url:String) throws -> Int {1}
    func javascript(windowID:Int,index:Int,expectedURL:String,source:String) throws -> Any {
        jsCalls+=1
        throw WorkflowFault("response.format","Uncertain JS action")
    }
    func tabAction(_ action:String,windowID:Int,index:Int,expectedURL:String) throws {}
}
