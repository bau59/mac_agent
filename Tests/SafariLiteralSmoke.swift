import Foundation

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
        print("PASS: AppleScript parameter escaping")
    }
}
