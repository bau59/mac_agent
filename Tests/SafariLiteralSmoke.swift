import Foundation
import JavaScriptCore

@main
struct SafariLiteralSmoke {
    static func main() throws {
        let original = "line1\n\"quote\"\\path\t\r" + "Привет"
        let literal = try SafariController.literal(original)
        precondition(literal == "\"line1\\n\\\"quote\\\"\\\\path\\t\\rПривет\"")
        do {
            _ = try SafariController.literal("bad\u{0000}")
            fatalError("NUL accepted")
        } catch {}
        let ctx=JSContext()!
        // Real generated JavaScript, no mock replacement of the guard.
        ctx.evaluateScript("""
        var URL=function(value){this.href=value;};
        var location={href:'https://example.com/'};
        var document={readyState:'complete'};
        var window={name:''};
        var storage={};
        var sessionStorage={getItem:k=>storage[k]??null,setItem:(k,v)=>{storage[k]=v}};
        """)
        let token=UUID().uuidString,other=UUID().uuidString
        func guardResult(_ claim:Bool,token:String,url:String="https://example.com/") throws -> String {
            let script=try SafariController.workspaceGuard(url:url,token:token,claim:claim)
            return ctx.evaluateScript(script)?.toString() ?? "JS exception"
        }
        func expect(_ expected:String,_ claim:Bool=false,_ value:String?=nil,_ url:String="https://example.com/") throws {
            let actual=try guardResult(claim,token:value ?? token,url:url)
            precondition(actual==expected,"Guard returned "+actual+", expected "+expected)
        }
        try expect("ok",true)
        try expect("ok")
        ctx.evaluateScript("location.href='https://example.com/chat';")
        try expect("DOCUMENT_PENDING")
        try expect("ok",false,nil,"https://example.com/chat")
        ctx.evaluateScript("document.readyState='loading';")
        try expect("DOCUMENT_PENDING",false,nil,"https://example.com/chat")
        ctx.evaluateScript("document.readyState='complete';storage={};")
        try expect("ok",false,nil,"https://example.com/chat")
        // Another agent's marker is not repaired, even with a matching URL.
        try expect("MARKER_FOREIGN",false,other,"https://example.com/chat")
        ctx.evaluateScript("storage={};window.name='';")
        try expect("MARKER_MISSING",false,nil,"https://example.com/chat")
        ctx.evaluateScript("window.name='app-owned-name';")
        try expect("ok",true,nil,"https://example.com/chat")
        precondition(ctx.evaluateScript("window.name")?.toString()=="app-owned-name")
        ctx.evaluateScript("storage={};")
        try expect("MARKER_MISSING",false,nil,"https://example.com/chat")
        print("PASS: AppleScript escaping, navigation pending, marker recovery, foreign/missing identity and application-owned window.name")
    }
}
