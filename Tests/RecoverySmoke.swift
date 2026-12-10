import Foundation

@main struct RecoverySmoke {
    @MainActor static func main() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        let store=RunHistoryStore(directory:root),engine=WorkflowEngine(),browser=RecoveryNoBrowser()
        let raw=#"{"version":1,"name":"Parent","steps":[{"type":"data.put","namespace":"test","key":"must_not_repeat","variable":"missing"},{"type":"workflow.call","workflowName":"Child","saveAs":"result","outputs":{"out":"out"},"steps":[{"type":"condition","variable":"decision","equals":true,"then":[{"type":"loop","count":2,"steps":[{"type":"variable.set","name":"out","value":"done"}]}],"else":[{"type":"data.put","namespace":"test","key":"wrong_branch","variable":"missing"}]}]},{"type":"log","message":"tail"}]}"#
        let id=UUID().uuidString
        let now=Date().timeIntervalSince1970
        let record:[String:Any]=["id":id,"name":"Parent","state":"interrupted","recoveryVersion":1,"phase":"step.completed","step":"2.call.1.then.1.loop2.1","stepType":"variable.set","executed":6,"elapsedSeconds":2.0,"plan":raw,"callFrames":[["workflow":"Child","path":"2","parentVariables":["root":"preserved"]]],"variables":["out":"done","decision":false],"tabs":[:],"aiWindows":[:],"frozenProfiles":[],"startedAt":now-1000,"log":[],"responses":[]]
        try store.save(record)
        _=try WorkflowRecovery(record)
        var bad=record;bad["phase"]="send.intent"
        do {_=try WorkflowRecovery(bad);fatalError("Uncertain send accepted")} catch {}
        bad=record;bad["aiWindows"]=["agent":["windowID":1]]
        do {_=try WorkflowRecovery(bad);fatalError("Stale browser accepted")} catch {}
        try engine.resume(record,browser:browser,history:store)
        while engine.isRunning {try await Task.sleep(nanoseconds:10_000_000)}
        let status=engine.status()
        precondition(status["state"] as? String=="completed",String(describing:status["error"]))
        precondition(status["id"] as? String==id)
        precondition(status["executed"] as? Int==7)
        let vars=status["variables"] as? [String:Any] ?? [:]
        precondition(vars["root"] as? String=="preserved")
        precondition((vars["result"] as? [String:Any])?["out"] as? String=="done")
        let finished=try store.get(id)
        precondition(finished["resumeCount"] as? Int==1)
        precondition(finished["phase"] as? String=="finished")
        let rotation=RunHistoryStore(directory:root.appendingPathComponent("rotation"))
        let active=UUID().uuidString, cancelling=UUID().uuidString
        try rotation.save(["id":active,"state":"running","startedAt":0.0])
        try rotation.save(["id":cancelling,"state":"cancelling","startedAt":1.0])
        var ids:[String]=[]
        for i in 2..<100 {
            let item=UUID().uuidString;ids.append(item)
            try rotation.save(["id":item,"state":"completed","startedAt":Double(i)])
        }
        try rotation.save(["id":ids[0],"state":"completed","startedAt":2.0])
        let before=try rotation.list()
        precondition(before.count==100)
        let newest=UUID().uuidString
        try rotation.save(["id":newest,"state":"running","startedAt":100.0])
        let after=try rotation.list()
        precondition(after.count==100)
        precondition(!after.contains(where:{$0["id"] as? String==ids[0]}))
        precondition(after.contains(where:{$0["id"] as? String==active}))
        precondition(after.contains(where:{$0["id"] as? String==cancelling}))
        precondition(after.contains(where:{$0["id"] as? String==newest}))
        let another=UUID().uuidString
        try rotation.save(["id":another,"state":"running","startedAt":101.0])
        let rotated=try rotation.list()
        precondition(rotated.count==100)
        precondition(!rotated.contains(where:{$0["id"] as? String==ids[1]}))
        let saturated=RunHistoryStore(directory:root.appendingPathComponent("saturated"))
        var activeIDs:[String]=[]
        for i in 0..<100 {
            let item=UUID().uuidString;activeIDs.append(item)
            try saturated.save(["id":item,"state":"running","startedAt":Double(i)])
        }
        let overflow=UUID().uuidString
        try saturated.save(["id":overflow,"state":"running","startedAt":100.0])
        let overflowRows=try saturated.list()
        precondition(overflowRows.count==101)
        precondition(overflowRows.contains(where:{$0["id"] as? String==activeIDs[0]}))
        precondition(overflowRows.contains(where:{$0["id"] as? String==overflow}))
        var completed=try saturated.get(activeIDs[0])
        completed["state"]="completed"
        try saturated.save(completed)
        let afterCompletion=UUID().uuidString
        try saturated.save(["id":afterCompletion,"state":"running","startedAt":101.0])
        let compacted=try saturated.list()
        precondition(compacted.count==101)
        precondition(!compacted.contains(where:{$0["id"] as? String==activeIDs[0]}))
        precondition(compacted.contains(where:{$0["id"] as? String==activeIDs[1]}))
        print("PASS: history rotation preserves active runs and never blocks when all records are active")
        print("PASS: restore nested completed cursor, preserve branch and loop position, reject uncertain or stale browser checkpoint")
    }
}
final class RecoveryNoBrowser:WorkflowBrowser {
    func launch() throws {fatalError("Unexpected browser action")}
    func snapshot() throws -> BrowserSnapshot {fatalError("Unexpected browser action")}
    func workflowOpen(url:String) throws -> Int {fatalError("Unexpected browser action")}
    func javascript(windowID:Int,index:Int,expectedURL:String,source:String) throws -> Any {fatalError("Unexpected browser action")}
    func tabAction(_ action:String,windowID:Int,index:Int,expectedURL:String) throws {fatalError("Unexpected browser action")}
}
