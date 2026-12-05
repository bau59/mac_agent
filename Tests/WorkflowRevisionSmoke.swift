import Foundation

@main
struct WorkflowRevisionSmoke {
    static func main() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {try? FileManager.default.removeItem(at:root)}
        let store=WorkflowStore(directory:root)
        let a = #"{"version":1,"name":"Repair","steps":[{"type":"log","message":"old"}]}"#
        let b = #"{"version":1,"name":"Repair","steps":[{"type":"log","message":"new"}]}"#
        let other = #"{"version":1,"name":"Other","steps":[{"type":"log","message":"keep"}]}"#
        let rev=WorkflowStore.revision(a)
        precondition(rev.count==64)
        precondition(rev != WorkflowStore.revision(a+" "))
        try store.save(a);try store.save(other)
        guard let backup=try store.update(name:"Repair",expectedRevision:rev,raw:b) else{fatalError("Missing backup")}
        let saved=try store.list(),restored=try store.backup(backup.id)
        precondition(saved["Repair"]==b && saved["Other"]==other)
        precondition(restored.source==a && restored.revision==rev && restored.name=="Repair")
        let copies=try store.backupList(name:"Repair")
        precondition(copies.count==1 && copies[0].id==backup.id)
        do {
            _=try store.update(name:"Repair",expectedRevision:rev,raw:a)
            fatalError("Stale revision accepted")
        } catch {precondition(error.localizedDescription.contains("revision_conflict"))}
        do {
            _=try store.update(name:"Repair",expectedRevision:WorkflowStore.revision(b),raw:other)
            fatalError("Rename accepted")
        } catch {}
        do {
            _=try store.update(name:"Repair",expectedRevision:WorkflowStore.revision(b),raw:"{}")
            fatalError("Invalid JSON accepted")
        } catch {}
        do {
            try store.saveChecked(a,expectedSource:a)
            fatalError("Stale local save accepted")
        } catch {}
        let unchanged=try store.update(name:"Repair",expectedRevision:WorkflowStore.revision(b),raw:b)
        precondition(unchanged==nil)
        let beforeRestore=try store.backupList(name:"Repair")
        precondition(beforeRestore.count==1)
        // Simulate unavailable backup storage: the original must remain intact.
        let backupDir=root.appendingPathComponent("backups")
        let moved=root.appendingPathComponent("backup-test")
        try FileManager.default.moveItem(at:backupDir,to:moved)
        try Data("blocked".utf8).write(to:backupDir)
        do {
            _=try store.update(name:"Repair",expectedRevision:WorkflowStore.revision(b),raw:a)
            fatalError("Update without backup accepted")
        } catch {}
        let afterFailure=try store.list()
        precondition(afterFailure["Repair"]==b)
        try FileManager.default.removeItem(at:backupDir)
        try FileManager.default.moveItem(at:moved,to:backupDir)
        _=try store.update(name:"Repair",expectedRevision:WorkflowStore.revision(b),raw:restored.source)
        let final=try WorkflowStore(directory:root).list(),all=try store.backupList(name:"Repair")
        precondition(final["Repair"]==a && final["Other"]==other && all.count==2)
        print("PASS workflow revision: exact CAS, backup, conflict, no-op, blocked backup, local race and restore")
    }
}
