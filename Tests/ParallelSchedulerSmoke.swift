import Foundation

// Scheduler policy smoke test: no AppKit or live Safari actions.
final class SafariController: WorkflowBrowser {
    func launch() throws {}
    func snapshot() throws -> BrowserSnapshot { BrowserSnapshot(running:true,windows:[]) }
    func workflowOpen(url:String) throws -> Int {1}
    func javascript(windowID:Int,index:Int,expectedURL:String,source:String) throws -> Any {NSNull()}
    func tabAction(_ action:String,windowID:Int,index:Int,expectedURL:String) throws {}
}

@main
struct ParallelSchedulerSmoke {
    static func main() throws {
        let now=Date()
        func job(_ name:String,_ block:String,schedule:UUID?=nil,continueOnError:Bool?=nil)->QueuedWorkflow {
            QueuedWorkflow(id:UUID(),name:name,source:"{\"version\":1,\"name\":\""+name+"\",\"steps\":["+block+"]}",profiles:[],scheduleID:schedule,queuedAt:now,continueOnError:continueOnError)
        }
        let one=job("One",#"{"type":"log","message":"one"}"#)
        let two=job("Two",#"{"type":"wait.delay","seconds":1}"#)
        let exclusive=job("Exclusive",#"{"type":"loop","count":1,"steps":[{"type":"tab.bind","tab":"existing","url":"https://example.com/"}]}"#)
        let archive=job("Archive",#"{"type":"data.archive","namespace":"task_results","variable":"value","saveAs":"key"}"#)
        let continueJob=job("Continue",#"{ "type":"log","message":"continue" }"#,continueOnError:true)
        precondition(!one.continuesOnError && continueJob.continuesOnError)
        precondition(SchedulerPolicy.shouldPauseAfterFailure(one,outcome:"failed"))
        precondition(!SchedulerPolicy.shouldPauseAfterFailure(continueJob,outcome:"failed"))
        precondition(SchedulerPolicy.shouldPauseAfterFailure(continueJob,outcome:"cancelled"))
        var state=SchedulerState()
        precondition(state.capacity==4)
        precondition(SchedulerPolicy.conflict(one,in:state)==nil)
        state.claims.append(SchedulerClaim(job:one,runID:UUID().uuidString))
        precondition(SchedulerPolicy.conflict(one,in:state) != nil)
        precondition(SchedulerPolicy.conflict(two,in:state)==nil)
        precondition(SchedulerPolicy.conflict(exclusive,in:state) != nil)
        precondition(SchedulerPolicy.conflict(archive,in:state)==nil)
        state.parallelLimit=2
        state.claims.append(SchedulerClaim(job:two,runID:UUID().uuidString))
        precondition(SchedulerPolicy.conflict(archive,in:state) != nil)
        let decoded=try JSONDecoder().decode(SchedulerState.self,from:JSONEncoder().encode(state))
        precondition(decoded.claims.count==2 && decoded.capacity==2)
        // The pre-parallel scheduler shape must still decode.
        var old=try JSONSerialization.jsonObject(with:JSONEncoder().encode(state)) as! [String:Any]
        old.removeValue(forKey:"parallel");old.removeValue(forKey:"parallelLimit")
        let legacy=try JSONDecoder().decode(SchedulerState.self,from:JSONSerialization.data(withJSONObject:old))
        precondition(legacy.claims.count==1 && legacy.capacity==4)
        state.enabled=true
        state.queue=[archive]
        try SchedulerPolicy.recover(&state,now:now)
        precondition(state.claims.isEmpty && !state.enabled && state.queue.count==1 && state.last?.state=="interrupted")
        state.claims=[SchedulerClaim(job:exclusive,runID:UUID().uuidString)]
        precondition(SchedulerPolicy.conflict(two,in:state) != nil)
        // A scheduled job already active in a secondary slot must not be queued again.
        let sid=UUID(), scheduled=job("Scheduled",#"{"type":"log","message":"scheduled"}"#,schedule:sid)
        state.claims=[SchedulerClaim(job:one,runID:nil),SchedulerClaim(job:scheduled,runID:nil)]
        state.schedules=[ScheduledWorkflow(id:sid,name:scheduled.name,source:scheduled.source,profiles:[],rule:ScheduleRule(kind:"interval",seconds:60,hour:nil,minute:nil),nextAt:now,enabled:true,continueOnError:true)]
        state.queue=[]
        try SchedulerPolicy.advance(&state,now:now)
        precondition(state.queue.isEmpty)
        state.claims=[]
        state.queue=[]
        state.schedules[0].nextAt=now
        try SchedulerPolicy.advance(&state,now:now)
        precondition(state.queue.count==1 && state.queue[0].continuesOnError)
        var legacyData=try JSONSerialization.jsonObject(with:JSONEncoder().encode(state)) as! [String:Any]
        var legacySchedules=legacyData["schedules"] as! [[String:Any]]
        legacySchedules[0].removeValue(forKey:"continueOnError")
        legacyData["schedules"]=legacySchedules
        var legacyQueue=legacyData["queue"] as! [[String:Any]]
        legacyQueue[0].removeValue(forKey:"continueOnError")
        legacyData["queue"]=legacyQueue
        let legacyPolicy=try JSONDecoder().decode(SchedulerState.self,from:JSONSerialization.data(withJSONObject:legacyData))
        precondition(!legacyPolicy.schedules[0].continuesOnError && !legacyPolicy.queue[0].continuesOnError)
        print("PASS: parallel capacity, exclusive resources, per-job failure policy, legacy defaults, duplicate prevention, interruption recovery")
    }
}
