import Foundation

struct BrowserTab: Codable, Equatable {
    let index: Int
    let title: String
    let url: String
}
struct BrowserWindow: Codable, Equatable {
    let id: Int
    let activeIndex: Int
    let tabs: [BrowserTab]
}
struct BrowserSnapshot: Codable {
    let running: Bool
    let windows: [BrowserWindow]
}
struct SavedWindow: Codable, Equatable {
    let urls: [String]
    let activeIndex: Int
}
struct SavedSession: Codable, Identifiable {
    let id: UUID
    let name: String
    let createdAt: Date
    let windows: [SavedWindow]
    var tabCount: Int { windows.reduce(0) { $0 + $1.urls.count } }
}
enum AgentError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let value): return value }
    }
}
enum BrowserURL {
    static func allowed(_ value: String) -> Bool {
        guard value.count <= 16000, let url = URL(string: value),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil else { return false }
        return true
    }
}
struct SessionStore {
    let directory: URL
    private var file: URL { directory.appendingPathComponent("sessions.json") }
    func list() throws -> [SavedSession] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try JSONDecoder().decode([SavedSession].self, from: Data(contentsOf: file))
    }
    func save(name: String, snapshot: BrowserSnapshot) throws -> SavedSession {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, cleaned.count <= 120 else { throw AgentError.message("Укажите имя до 120 символов.") }
        let windows = snapshot.windows.compactMap { window -> SavedWindow? in
            let tabs = window.tabs.filter { BrowserURL.allowed($0.url) }
            guard !tabs.isEmpty else { return nil }
            let active = tabs.firstIndex(where: { $0.index == window.activeIndex }).map { $0 + 1 } ?? 1
            return SavedWindow(urls: tabs.map(\.url), activeIndex: active)
        }
        let session = SavedSession(id: UUID(), name: cleaned, createdAt: Date(), windows: windows)
        guard session.tabCount > 0 else { throw AgentError.message("Нет HTTP(S)-вкладок для сохранения.") }
        guard windows.count <= 20, session.tabCount <= 200 else { throw AgentError.message("Лимит: 20 окон и 200 вкладок в сессии.") }
        var values = try list()
        values.insert(session, at: 0)
        try write(values)
        return session
    }
    func get(_ id: UUID) throws -> SavedSession {
        guard let session = try list().first(where: { $0.id == id }) else { throw AgentError.message("Сессия не найдена.") }
        return session
    }
    func delete(_ id: UUID) throws {
        var values = try list()
        guard let index = values.firstIndex(where: { $0.id == id }) else { throw AgentError.message("Сессия не найдена.") }
        values.remove(at: index)
        try write(values)
    }
    private func write(_ values: [SavedSession]) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(values).write(to: file, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
