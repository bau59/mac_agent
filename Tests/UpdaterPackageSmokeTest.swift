import AppKit
import CryptoKit
import Foundation

/// Integration test: validates exactly the same ZIP extraction/verification
/// entry point used by the in-app updater, not only the build/MacAgent.app.
@main
struct UpdaterPackageSmoke {
    static func main() throws {
        guard CommandLine.arguments.count == 3 else {
            fatalError("Usage: updater-package-smoke <intel-zip> <version>")
        }
        let zip = URL(fileURLWithPath: CommandLine.arguments[1])
        let version = CommandLine.arguments[2]
        let bytes = try Data(contentsOf: zip)
        let sha256 = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        let asset = GitHubReleaseAsset(
            name: "MacAgent-\(version)-intel.zip",
            browserDownloadURL: URL(string: "https://github.com/bau59/mac_agent/releases/download/v\(version)/MacAgent-\(version)-intel.zip")!,
            digest: "sha256:\(sha256)"
        )
        let fileManager = FileManager.default
        let temp = fileManager.temporaryDirectory
            .appendingPathComponent("MacAgent-zip-smoke-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: temp) }

        let downloaded = temp.appendingPathComponent("downloaded.zip")
        try bytes.write(to: downloaded, options: .atomic)
        let result = try UpdateManager.prepare(
            archive: downloaded, asset: asset, expectedVersion: version,
            expectedBundleID: "com.localsoft.MacAgent"
        )
        defer { try? fileManager.removeItem(at: result.workspace) }
        let sonoma=OperatingSystemVersion(majorVersion:14,minorVersion:0,patchVersion:0)
        precondition(UpdateManager.supportsMinimumOS("14.0",current:sonoma))
        precondition(!UpdateManager.supportsMinimumOS("14.0.1",current:sonoma))
        precondition(!UpdateManager.supportsMinimumOS("15.0",current:sonoma))
        precondition(!UpdateManager.supportsMinimumOS("14.invalid",current:sonoma))
        let bundle = Bundle(url: result.app)
        precondition(bundle?.object(forInfoDictionaryKey:"LSMinimumSystemVersion") as? String=="14.0")
        assert(bundle?.bundleIdentifier == "com.localsoft.MacAgent")
        assert(bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version)
        assert(fileManager.fileExists(atPath: result.app.appendingPathComponent("Contents/MacOS/MacAgent").path))
        print("PASS: Real Intel ZIP verified and extracted by in-app UpdateManager.prepare()")

        // A wrong checksum must fail before any attempt to install anything.
        let wrong = GitHubReleaseAsset(
            name: asset.name, browserDownloadURL: asset.browserDownloadURL,
            digest: "sha256:" + String(repeating: "0", count: 64)
        )
        let bad = temp.appendingPathComponent("bad-digest.zip")
        try bytes.write(to: bad, options: .atomic)
        do {
            _ = try UpdateManager.prepare(
                archive: bad, asset: wrong, expectedVersion: version,
                expectedBundleID: "com.localsoft.MacAgent"
            )
            fatalError("Updater accepted a tampered checksum")
        } catch {
            guard error.localizedDescription.contains("SHA-256") else {
                throw error
            }
            print("PASS: Wrong archive digest rejected")
        }
    }
}
