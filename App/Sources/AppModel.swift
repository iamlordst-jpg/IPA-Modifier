import SwiftUI
import IPACore

struct Project: Identifiable, Hashable {
    let id: String
    let folder: URL

    var contents: URL { folder.appendingPathComponent("contents", isDirectory: true) }
    var backups: URL { folder.appendingPathComponent("backups", isDirectory: true) }
    var exports: URL { folder.appendingPathComponent("exports", isDirectory: true) }
    var entitlements: URL { folder.appendingPathComponent("entitlements.plist") }
    var workspace: Workspace? { try? Workspace(root: contents) }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var projects: [Project] = []
    @Published var identities: [StoredIdentity] = []
    @Published var busy: String?
    @Published var message: String?
    /// Bumped after background work so views re-read files.
    @Published var revision = 0

    private let projectsFolder = URL.documentsDirectory.appendingPathComponent("Projects", isDirectory: true)

    init() {
        try? FileManager.default.createDirectory(at: projectsFolder, withIntermediateDirectories: true)
        reload()
        identities = IdentityStore.load()
    }

    func reload() {
        let folders = (try? FileManager.default.contentsOfDirectory(at: projectsFolder, includingPropertiesForKeys: nil)) ?? []
        projects = folders.map { Project(id: $0.lastPathComponent, folder: $0) }
            .filter { $0.workspace != nil }
    }

    /// Runs file work off the main thread and reports any error.
    func run(_ status: String, _ work: @escaping @Sendable () throws -> Void, then: (@MainActor () -> Void)? = nil) {
        guard busy == nil else { return }
        busy = status
        Task {
            do {
                try await Task.detached(priority: .userInitiated, operation: work).value
                then?()
            } catch {
                message = error.localizedDescription
            }
            busy = nil
            revision += 1
        }
    }

    /// For quick edits that are fine on the main thread.
    func attempt(_ work: () throws -> Void) {
        do { try work() } catch { message = error.localizedDescription }
        revision += 1
    }

    func importIPA(_ url: URL) {
        let id = UUID().uuidString
        let project = Project(id: id, folder: projectsFolder.appendingPathComponent(id))
        let scoped = url.startAccessingSecurityScopedResource()
        run("Unpacking…", {
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                _ = try Workspace.unpack(ipa: url, into: project.contents)
            } catch {
                try? FileManager.default.removeItem(at: project.folder)
                throw error
            }
        }, then: { self.reload() })
    }

    func delete(_ project: Project) {
        attempt { try FileManager.default.removeItem(at: project.folder) }
        reload()
    }
}

/// Copies a picked file or folder somewhere the app can keep reading it.
func importCopy(of url: URL) throws -> URL {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let copy = folder.appendingPathComponent(url.lastPathComponent)
    try FileManager.default.copyItem(at: url, to: copy)
    return copy
}
