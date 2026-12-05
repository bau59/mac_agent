import Foundation

final class AIFake: WorkflowBrowser {
    var windows:[BrowserWindow]=[]
    var sent=0
    var prepared=0
    var polls=0
    var promptSource=""
    func launch() throws {}
    func snapshot() throws -> BrowserSnapshot { BrowserSnapshot(running:true,windows:windows) }
    func workflowOpen(url:String) throws -> Int {
        let id=windows.count+1
        windows.append(BrowserWindow(id:id,activeIndex:1,tabs:[BrowserTab(index:1,title:"Chat",url:url)]))
        return id
    }
    func tabAction(_ action:String,windowID:Int,index:Int,expectedURL:String) throws {}
    func javascript(windowID:Int,index:Int,expectedURL:String,source:String) throws -> Any {
        if source.contains("prepareMarker") {prepared+=1;return ["prepared":true]}
        if source.contains("sendMarker") {
            sent+=1; promptSource=source
            let pos=windows.firstIndex{$0.id==windowID}!
            windows[pos]=BrowserWindow(id:windowID,activeIndex:1,tabs:[BrowserTab(index:1,title:"Chat",url:"https://example.com/chat/123")])
            return ["sent":true]
        }
        polls+=1
        return ["ready":true,"busy":false,"count":sent==0 ? 2 : 3,"text":sent==0 ? "Old report" : "{\"completed\":true}"]
    }
}
final class AIResetFake:WorkflowBrowser {
    var url="https://example.com/"
    var stale=false
    var stalePolls=0
    var cancelFirst=false
    var cancelAlways=false
    var prompts:[String]=[]
    var sends=0
    var prepared=0
    var resets=0
    var opened=0
    var closed=0
    func launch() throws {}
    func snapshot() throws -> BrowserSnapshot {
        BrowserSnapshot(running:true,windows:[BrowserWindow(id:9,activeIndex:1,tabs:[BrowserTab(index:1,title:"Chat",url:url)])])
    }
    func workflowOpen(url:String) throws -> Int {self.url=url;opened+=1;return 9}
    func navigate(windowID:Int,index:Int,expectedURL:String,url:String) throws {
        precondition(windowID==9 && self.url==expectedURL)
        self.url=url;stale=true;resets+=1
    }
    func tabAction(_ action:String,windowID:Int,index:Int,expectedURL:String) throws {
        precondition(action=="close" && windowID==9 && url==expectedURL)
        closed+=1
    }
    func javascript(windowID:Int,index:Int,expectedURL:String,source:String) throws -> Any {
        precondition(windowID==9 && expectedURL==url)
        let encoded=String(decoding:try JSONSerialization.data(withJSONObject:url,options:[.fragmentsAllowed,.sortedKeys]),as:UTF8.self)
        precondition(source.contains("location.href !==") && source.contains(encoded),"Missing actual document URL guard")
        if source.contains("prepareMarker") {
            precondition(!stale);prepared+=1;return ["prepared":true]
        }
        if source.contains("sendMarker") {
            precondition(!stale)
            prompts.append(source);sends+=1;url="https://example.com/chat/"+String(sends);return ["sent":true]
        }
        if stale {stale=false;stalePolls+=1;return ["ready":false,"busy":true,"count":0,"text":""]}
        if url=="https://example.com/" {return ["ready":true,"busy":false,"count":0,"text":""]}
        if cancelAlways || (cancelFirst && sends==1) {return ["ready":false,"busy":false,"count":0,"text":"","cancelled":true]}
        return ["ready":true,"busy":false,"count":1,"text":sends==1 ? "COLLECTION_COMPLETED":"ALL_COLLECTIONS_COMPLETED"]
    }
}
@main struct AIServiceSmoke {
    @MainActor static func main() async throws {
        let service=AIService(id:"test",name:"Test",startURL:"https://example.com/",inspect:"return inspectMarker;",send:"return sendMarker;",prepare:"return prepareMarker;")
        try service.validate()
        precondition(service.allows("https://example.com/chat/123"))
        precondition(!service.allows("https://example.com.evil.org/"))
        precondition(!service.allows("https://example.com:8443/"))
        var tracker=AIResponseTracker(baseline:2)
        let old=try AIObservation(["ready":true,"busy":false,"count":2,"text":"old"])
        for _ in 0..<4 { precondition(tracker.observe(old)==nil) }
        let busy=try AIObservation(["ready":true,"busy":true,"count":3,"text":"partial"])
        precondition(tracker.observe(busy)==nil)
        let done=try AIObservation(["ready":true,"busy":false,"count":3,"text":"answer"])
        precondition(tracker.observe(done)==nil)
        precondition(tracker.observe(done)==nil)
        precondition(tracker.observe(done)=="answer")
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let store=AIServiceStore(directory:root)
        try store.save(String(decoding:JSONEncoder().encode(service),as:UTF8.self))
        let saved=try store.list();precondition(saved.first?.id=="test")
        let plan=try WorkflowPlan(#"{"version":1,"name":"AI","maxSeconds":60,"steps":[{"type":"variable.set","name":"report","value":"hello {{other}}"},{"type":"ai.newChat","tab":"a","service":"test"},{"type":"ai.ask","tab":"a","prompt":"Check {{report}}","inputs":{"report":"report"},"saveAs":"answer","timeout":15},{"type":"json.parse","variable":"answer","saveAs":"parsed"},{"type":"variable.get","variable":"parsed","path":"completed","saveAs":"done"},{"type":"condition","variable":"done","equals":true,"then":[{"type":"log","message":"verified"}]},{"type":"loop.while","variable":"done","equals":true,"maxIterations":2,"steps":[{"type":"variable.set","name":"done","value":false}]}]}"#)
        let engine=WorkflowEngine(), browser=AIFake()
        do { try engine.start(plan,browser:browser); fatalError("Missing profile accepted") } catch {}
        precondition(browser.sent==0)
        try engine.start(plan,browser:browser,services:saved)
        while engine.isRunning { try await Task.sleep(nanoseconds:10_000_000) }
        let status=engine.status()
        precondition(status["state"] as? String=="completed",String(describing:status["error"]))
        precondition(browser.prepared==1 && browser.sent==1 && browser.promptSource.contains("hello {{other}}"))
        precondition((status["log"] as? [String])?.contains("verified")==true)
        precondition((status["variables"] as? [String:Any])?["done"] as? Bool==false)
        let resetPlan=try WorkflowPlan(#"{"version":1,"name":"Same tab","maxSeconds":60,"steps":[{"type":"ai.newChat","service":"test","tab":"a"},{"type":"ai.ask","tab":"a","prompt":"First","saveAs":"one","requireEmpty":true,"expectedURL":"https://example.com/","timeout":15},{"type":"ai.resetChat","tab":"a","url":"https://example.com/"},{"type":"ai.ask","tab":"a","prompt":"Second","saveAs":"two","requireEmpty":true,"expectedURL":"https://example.com/","timeout":15},{"type":"ai.close","tab":"a"}]}"#)
        let resetBrowser=AIResetFake()
        try engine.start(resetPlan,browser:resetBrowser,services:saved)
        while engine.isRunning {try await Task.sleep(nanoseconds:10_000_000)}
        let resetStatus=engine.status()
        precondition(resetStatus["state"] as? String=="completed",String(describing:resetStatus["error"]))
        precondition(resetBrowser.opened==1 && resetBrowser.resets==1 && resetBrowser.closed==1)
        precondition(resetBrowser.prepared==2 && resetBrowser.sends==2 && resetBrowser.stalePolls==1)
        let recoveryPlan=try WorkflowPlan(#"{"version":1,"name":"Cancel recovery","maxSeconds":60,"steps":[{"type":"ai.newChat","service":"test","tab":"a"},{"type":"ai.ask","tab":"a","prompt":"First","saveAs":"one","timeout":15,"cancelRecovery":{"url":"https://example.com/","prompt":"Resume current task after checking database","maxAttempts":1}},{"type":"ai.close","tab":"a"}]}"#)
        let recoveryBrowser=AIResetFake();recoveryBrowser.cancelFirst=true
        try engine.start(recoveryPlan,browser:recoveryBrowser,services:saved)
        while engine.isRunning {try await Task.sleep(nanoseconds:10_000_000)}
        precondition(engine.status()["state"] as? String=="completed",String(describing:engine.status()["error"]))
        precondition(recoveryBrowser.opened==1 && recoveryBrowser.resets==1 && recoveryBrowser.sends==2 && recoveryBrowser.closed==1)
        precondition(recoveryBrowser.prompts[1].contains("Resume current task after checking database"))
        precondition((engine.status()["variables"] as? [String:Any])?["one"] as? String=="ALL_COLLECTIONS_COMPLETED")
        let bounded=AIResetFake();bounded.cancelAlways=true
        try engine.start(recoveryPlan,browser:bounded,services:saved)
        while engine.isRunning {try await Task.sleep(nanoseconds:10_000_000)}
        precondition(engine.status()["state"] as? String=="failed")
        precondition(bounded.sends==2 && bounded.resets==1 && bounded.closed==0)
        let noRecovery=AIResetFake();noRecovery.cancelFirst=true
        try engine.start(resetPlan,browser:noRecovery,services:saved)
        while engine.isRunning {try await Task.sleep(nanoseconds:10_000_000)}
        precondition(engine.status()["state"] as? String=="failed")
        precondition(noRecovery.sends==1 && noRecovery.resets==0)
        for mode in ["normal","deepthink","search","deepthink_search"] {_=try AIChatOptions(url:"https://chat.deepseek.com/",mode:mode)}
        do {_=try AIChatOptions(url:"https://chat.deepseek.com/",mode:"work");fatalError("DeepSeek Work accepted")}catch{}
        do {_=try AIChatOptions(url:"https://chat.deepseek.com/a/chat/s/abc",mode:"normal");fatalError("Existing DeepSeek chat accepted")}catch{}
        _=try AIChatOptions(url:"https://gemini.google.com/app?pli=1",mode:"auto")
        _=try AIChatOptions(url:"https://gemini.google.com/app?pli=1",mode:"temporary")
        do {_=try AIChatOptions(url:"https://gemini.google.com/app?pli=1",mode:"work");fatalError("Gemini Work accepted")}catch{}
        do {_=try AIChatOptions(url:"https://gemini.google.com/app/123?pli=1",mode:"auto");fatalError("Existing Gemini chat accepted")}catch{}
        _=try AIChatOptions(url:"https://chatgpt.com/",mode:"work")
        _=try AIChatOptions(url:"https://chatgpt.com/?temporary-chat=true",mode:"chat")
        _=try AIChatOptions(url:"https://chatgpt.com/g/g-p-0123456789abcdef0123456789abcdef/project",mode:"work")
        do {_=try AIChatOptions(url:"https://chatgpt.com/?temporary-chat=true",mode:"work");fatalError("Temporary Work accepted")}catch{}
        do {_=try AIChatOptions(url:"https://chatgpt.com/c/abc",mode:"chat");fatalError("Existing chat accepted")}catch{}
        let attachments=AIFileStore(directory:root.appendingPathComponent("attachments"))
        let sample=root.appendingPathComponent("sample.txt")
        try Data("test attachment".utf8).write(to:sample)
        let refs=try attachments.importFiles([sample]);precondition(refs.count==1 && refs[0].name=="sample.txt")
        let bytes=try attachments.read(refs[0]);precondition(bytes==Data("test attachment".utf8))
        try Data("other content!!".utf8).write(to:attachments.directory.appendingPathComponent(refs[0].id+".data"))
        do {_=try attachments.read(refs[0]);fatalError("Modified attachment accepted")}catch{}
        print("PASS: ChatGPT scope/mode validation, immutable file references and digest check")
        print("PASS: explicit cancellation recovery, same window, bounded attempts, opt-in only")
        print("PASS: actual document URL guards and same-tab reset with stale navigation observation")
        print("PASS: AI adapter store, same-origin navigation, new response tracking, single send, JSON parsing and bounded loop")
    }
}
