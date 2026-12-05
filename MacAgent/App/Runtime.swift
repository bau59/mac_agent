import AppKit
import Foundation
import CryptoKit

enum Runtime {
    static let files = ["app.html", "app.css", "app.js", "workflow-editor.js", "simple-automation.js"]
    static func prepare() throws -> URL {
        let fm = FileManager.default
        let runtime = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                 appropriateFor: nil, create: true)
            .appendingPathComponent("MacAgent/live-v2", isDirectory: true)
        try fm.createDirectory(at: runtime, withIntermediateDirectories: true)
        let manifest = runtime.appendingPathComponent(".bundled-hashes.json")
        let previous = (try? JSONDecoder().decode([String:String].self, from: Data(contentsOf: manifest))) ?? [:]
        var next = [String:String]()
        var modified = [String]()
        for name in files {
            let ns = name as NSString
            guard let source = Bundle.main.url(forResource: ns.deletingPathExtension, withExtension: ns.pathExtension) else {
                throw NSError(domain: "MacAgent", code: 1, userInfo: [NSLocalizedDescriptionKey: "Missing resource: \(name)"])
            }
            let data = try Data(contentsOf: source)
            let hash = digest(data)
            let local = runtime.appendingPathComponent(name)
            next[name] = hash
            if fm.fileExists(atPath: local.path) {
                let localHash = digest(try Data(contentsOf: local))
                if previous[name] == localHash && localHash != hash {
                    try data.write(to: local, options: .atomic)
                } else if localHash != hash { modified.append(name) }
            } else { try data.write(to: local, options: .atomic) }
        }
        try JSONEncoder().encode(next).write(to: manifest, options: .atomic)
        if !modified.isEmpty {
            let key = "MacAgent.runtimeWarning"
            let signature = digest(Data((modified.joined(separator: ",") + next.sorted(by: {$0.key < $1.key}).map(\.value).joined()).utf8))
            if UserDefaults.standard.string(forKey: key) != signature {
                let alert = NSAlert()
                alert.messageText = "Локальные файлы интерфейса изменены"
                alert.informativeText = modified.joined(separator: ", ") + "\nВаши изменения сохранены."
                alert.addButton(withTitle: "OK")
                alert.runModal()
                UserDefaults.standard.set(signature, forKey: key)
            }
        }
        return runtime
    }
    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
