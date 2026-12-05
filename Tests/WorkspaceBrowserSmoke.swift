import Foundation

private final class FakeWorkspaceSafari: WorkspaceSafari {
    struct Page {
        var url:String
        var token:String? = nil
    }
    var windows:[Int:[Page]]=[10:[Page(url:"https://personal.example/")]]
    var created:[Int]=[]
    var next=100
    var actions:[String]=[]
    var inspectPending=0
    var inspectAttempts=0
    var sends=0
    func workspaceForRun()->WorkflowBrowser {RunWorkspaceBrowser(backend:self)}
    func launch() throws {}
    func snapshot() throws -> BrowserSnapshot {
        BrowserSnapshot(running:true,windows:windows.keys.sorted().map{id in
            BrowserWindow(id:id,activeIndex:1,tabs:windows[id]!.enumerated().map{
                BrowserTab(index:$0.offset+1,title:"page",url:$0.element.url)
            })
        })
    }
    func workflowOpen(url:String) throws -> Int {fatalError("Old one-window path")}
    func javascript(windowID:Int,index:Int,expectedURL:String,source:String) throws -> Any {fatalError("Unguarded JS")}
    func tabAction(_ action:String,windowID:Int,index:Int,expectedURL:String) throws {fatalError("Unguarded action")}
    func workspaceCreate() throws -> Int {
        let id=next;next+=1;created.append(id)
        windows[id]=[Page(url:"about:blank")]
        return id
    }
    func workspaceAppend(windowID:Int,expectedCount:Int,url:String) throws -> Int {
        guard var pages=windows[windowID],pages.count==expectedCount else{throw AgentError.message("count")}
        pages.append(Page(url:url));windows[windowID]=pages;return pages.count
    }
    func workspaceIdentity(windowID:Int,index:Int,expectedCount:Int,url:String,token:String,claim:Bool) throws -> Bool {
        guard var pages=windows[windowID],pages.count==expectedCount,pages.indices.contains(index-1),pages[index-1].url==url else{return false}
        if claim && pages[index-1].token==nil{pages[index-1].token=token;windows[windowID]=pages}
        return pages[index-1].token==token
    }
    func workspaceJavaScript(windowID:Int,index:Int,expectedCount:Int,url:String,token:String,source:String) throws -> Any {
        guard try workspaceIdentity(windowID:windowID,index:index,expectedCount:expectedCount,url:url,token:token,claim:false) else{throw AgentError.message("identity")}
        if source.contains("TEST_INSPECT") {
            inspectAttempts+=1
            if inspectPending>0{inspectPending-=1;throw WorkspaceDocumentPending()}
            return ["ready":true,"busy":false,"count":sends,"text":sends>0 ? "done":""]
        }
        if source.contains("TEST_SEND"){sends+=1;return ["sent":true]}
        actions.append("js:"+String(windowID)+":"+String(index));return 42
    }
    func workspaceAction(_ action:String,windowID:Int,index:Int,expectedCount:Int,url:String,token:String,payload:String) throws {
        guard try workspaceIdentity(windowID:windowID,index:index,expectedCount:expectedCount,url:url,token:token,claim:false) else{throw AgentError.message("identity")}
        actions.append(action+":"+String(windowID)+":"+String(index))
        if action=="close"{windows[windowID]!.remove(at:index-1)}
        if action=="navigate"{windows[windowID]![index-1].url=payload}
    }
    func workspaceCloseAnchor(windowID:Int) throws {
        guard let pages=windows[windowID],pages.count==1,pages[0].url=="about:blank" else{throw AgentError.message("anchor")}
        windows.removeValue(forKey:windowID)
    }
}

@main
struct WorkspaceBrowserSmoke {
    @MainActor static func main() async throws {
        let backend=FakeWorkspaceSafari(),one=RunWorkspaceBrowser(backend:backend),two=RunWorkspaceBrowser(backend:backend)
        let url="https://example.com/"
        func open(_ browser:RunWorkspaceBrowser) throws -> Int {
            let id=try browser.workflowOpen(url:url)
            let ready=try browser.workflowPrepare(windowID:id)
            precondition(ready);return id
        }
        let a=try open(one),b=try open(one),c=try open(two)
        precondition(a != b && backend.created.count==2)
        let w1=backend.created[0],w2=backend.created[1]
        precondition(backend.windows[w1]?.count==3 && backend.windows[w2]?.count==2)
        _=try one.javascript(windowID:b,index:1,expectedURL:url,source:"return 42;")
        precondition(backend.actions.last=="js:"+String(w1)+":3")
        // Same URL, different tab identity: position alone is not sufficient.
        backend.windows[w1]!.swapAt(1,2)
        do {
            _=try one.javascript(windowID:b,index:1,expectedURL:url,source:"return 42;")
            fatalError("Swapped tab accepted")
        } catch {}
        backend.windows[w1]!.swapAt(1,2)
        try one.tabAction("close",windowID:a,index:1,expectedURL:url)
        _=try one.javascript(windowID:b,index:1,expectedURL:url,source:"return 42;")
        precondition(backend.actions.last=="js:"+String(w1)+":2")
        try one.navigate(windowID:b,index:1,expectedURL:url,url:"https://example.com/chat")
        try one.workflowReleaseAI(windowID:b,index:1,expectedURL:"https://example.com/chat")
        precondition(backend.windows[w1]?.count==2)
        let view=try one.snapshot()
        precondition(!view.windows.contains{$0.id==b})
        backend.windows[w1]!.append(.init(url:"https://user.example/"))
        do {try one.workflowFinish();fatalError("Foreign tab closed")} catch {}
        precondition(backend.windows[w1]?.count==3)
        backend.windows[w1]!.removeLast()
        try one.workflowFinish()
        precondition(backend.windows[w1]==nil && backend.windows[w2]?.count==2 && backend.windows[10]?.count==1)
        _=try two.javascript(windowID:c,index:1,expectedURL:url,source:"return 42;")
        try two.workflowFinish()
        // Engine integration: a successful run closes its own workspace;
        // a failed run leaves the opened tab and unrelated window untouched.
        let engine=WorkflowEngine()
        let success=try WorkflowPlan(#"{"version":1,"name":"OK","steps":[{"type":"tab.open","tab":"a","url":"https://example.com/"},{"type":"tab.open","tab":"b","url":"https://example.com/"},{"type":"js.execute","tab":"a","source":"return 42;","saveAs":"result"}]}"#)
        try engine.start(success,browser:backend)
        while engine.isRunning {try await Task.sleep(nanoseconds:10_000_000)}
        precondition(engine.status()["state"] as? String=="completed")
        precondition(backend.windows.count==1)
        let fail=try WorkflowPlan(#"{"version":1,"name":"Fail","steps":[{"type":"tab.open","tab":"a","url":"https://example.com/"},{"type":"js.execute","tab":"missing","source":"return 42;"}]}"#)
        try engine.start(fail,browser:backend)
        while engine.isRunning {try await Task.sleep(nanoseconds:10_000_000)}
        precondition(engine.status()["state"] as? String=="failed")
        precondition(backend.windows.count==2 && backend.windows[10]?.count==1)
        let ai=AIService(id:"test",name:"Test",startURL:url,inspect:"// TEST_INSPECT\nreturn null;",send:"// TEST_SEND\nreturn null;")
        let plan=try WorkflowPlan(#"{"version":1,"name":"Read retry","steps":[{"type":"ai.newChat","tab":"worker","service":"test"},{"type":"ai.ask","tab":"worker","prompt":"hello","saveAs":"result","timeout":15},{"type":"ai.close","tab":"worker"}]}"#)
        let transient=FakeWorkspaceSafari();transient.inspectPending=1
        let readEngine=WorkflowEngine()
        try readEngine.start(plan,browser:transient,profiles:[ai])
        while readEngine.isRunning {try await Task.sleep(nanoseconds:10_000_000)}
        precondition(readEngine.status()["state"] as? String=="completed")
        precondition(transient.inspectAttempts>=4 && transient.sends==1)
        print("PASS workspace: per-run windows, same-URL identity, shifting positions, retained chats, foreign tab protection, lifecycle and read-only retry")
    }
}
