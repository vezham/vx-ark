import AppKit
import BrowserCore
import CryptoKit
import SwiftUI
import WebKit

/// Run once, before Library or WebKit can write back a stale window. Never
/// repair on import or while browser sync is configured.
@MainActor
enum ArcRepairStartup {
    static let requestKey = "ark.arcMigration.repairRequest"
    static let directory = AppFolders.support.appending(path: "Browser")
    private static let journal = AppFolders.support.appending(path: "Arc Repair Pending.plist")
    private static let state = directory.appending(path: "state.json")
    private(set) static var repaired = false
    private static var message: String?

    static func review(stores: Set<UUID>) throws -> ArcDuplicateRepair.Plan {
        guard !Preferences.clearDataOnQuit, !UserDefaults.standard.bool(forKey: BrowserCore.Space.freshLaunchPreference)
        else { throw ArcDuplicateRepair.Conflict.clearing }
        let sync = directory.appending(path: "sync-folder.json")
        if FileManager.default.fileExists(atPath: sync.path) {
            let config = try JSONSerialization.jsonObject(with: Data(contentsOf: sync)) as? [String: Any]
            guard let config, config["folderBookmark"] == nil, config["cloudAccount"] == nil,
                  config["pendingEraseGeneration"] == nil else { throw ArcDuplicateRepair.Conflict.sync }
        }
        guard let plan = try ArcDuplicateRepair.plan(in: directory, preferences: UserDefaults.standard.dictionaryRepresentation(),
                                                      stores: stores) else { throw ArcDuplicateRepair.Conflict.changed }
        return plan
    }

    static func runIfRequested() {
        let defaults = UserDefaults.standard
        let fm = FileManager.default
        do {
            if fm.fileExists(atPath: journal.path) {
                try finish()
                defaults.removeObject(forKey: requestKey)
                return
            }
            guard let request = defaults.stringArray(forKey: requestKey), !request.isEmpty else { return }
            defer { defaults.removeObject(forKey: requestKey) }
            guard let id = Bundle.main.bundleIdentifier else { throw ArcDuplicateRepair.Conflict.changed }
            let stores = URL.libraryDirectory.appending(path: "WebKit/\(id)/WebsiteDataStore")
            let entries = fm.fileExists(atPath: stores.path) ? try fm.contentsOfDirectory(atPath: stores.path) : []
            let plan = try review(stores: Set(entries.compactMap(UUID.init(uuidString:))))
            guard plan.identities == request else { throw ArcDuplicateRepair.Conflict.changed }

            let backup = AppFolders.support.appending(path: "Arc Repair Backups/\(UUID())")
            try fm.createDirectory(at: backup, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try fm.copyItem(at: state, to: backup.appending(path: "state.json"))
            let original = defaults.dictionaryRepresentation().filter { plan.preferences[$0.key] != nil }
            try plist(original).write(to: backup.appending(path: "preferences.plist"), options: .atomic)

            // If interrupted between files, replay only the preferences for
            // this exact repaired snapshot. An old state needs no rollback.
            try plist(["digest": Data(SHA256.hash(data: plan.state)), "preferences": plan.preferences])
                .write(to: journal, options: .atomic)
            try plan.state.write(to: state, options: .atomic)
            try finish()
        } catch {
            message = error.localizedDescription
        }
    }

    private static func plist(_ value: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
    }

    private static func finish() throws {
        let pending = try PropertyListSerialization.propertyList(from: Data(contentsOf: journal), format: nil) as? [String: Any]
        guard let values = pending?["preferences"] as? [String: Any],
              let digest = pending?["digest"] as? Data else { throw ArcDuplicateRepair.Conflict.changed }
        guard Data(SHA256.hash(data: try Data(contentsOf: state))) == digest else {
            try FileManager.default.removeItem(at: journal)
            throw ArcDuplicateRepair.Conflict.changed
        }
        for key in [ArcDuplicateRepair.profilesKey, ArcDuplicateRepair.receiptKey,
                    ArcDuplicateRepair.baselineKey, ArcDuplicateRepair.sessionKey] {
            if let value = values[key] { UserDefaults.standard.set(value, forKey: key) }
        }
        repaired = true
        if UserDefaults.standard.synchronize() { try FileManager.default.removeItem(at: journal) }
        message = "Ark kept the original profiles and saved a local backup. Reconnecting to an unchanged sync folder can bring back duplicates."
    }

    static func showResult() {
        #if DEBUG
        if ProcessInfo.processInfo.environment["ARK_MIGRATION_CHECK"] == "arc-recovery" { return }
        #endif
        guard let message else { return }
        let alert = NSAlert()
        alert.messageText = repaired ? "Arc import repaired" : "Couldn’t repair the Arc import"
        alert.informativeText = message
        alert.runModal()
    }
}

struct ArcRepairSection: View {
    @Environment(Library.self) private var library
    @State private var request = UserDefaults.standard.stringArray(forKey: ArcRepairStartup.requestKey)
    @State private var plan: ArcDuplicateRepair.Plan?
    @State private var problem: String?
    @State private var reviewing = false

    private var possibleDuplicate: Bool {
        let profiles = library.settings.websiteProfiles
        guard profiles.count > 1 else { return false }
        let ids = UserDefaults.standard.dictionary(forKey: ArcDuplicateRepair.profilesKey) as? [String: String] ?? [:]
        let imported = Set(ids.filter { $0.key.hasPrefix("arc:") }.values)
        return profiles.contains { profile in
            imported.contains(profile.id.uuidString) &&
                profiles.contains { $0.id != profile.id && $0.name == profile.name }
        }
    }

    var body: some View {
        if possibleDuplicate || request != nil {
            Section("Duplicate Arc import") {
                if request != nil {
                    Text("Quit and reopen Ark to repair this Mac. Leave browser sync off.")
                    Button("Cancel Repair") {
                        UserDefaults.standard.removeObject(forKey: ArcRepairStartup.requestKey)
                        request = nil
                    }
                } else if library.syncCoordinator.isConfigured {
                    Text("To review duplicate profiles, disconnect this Mac in Settings → Sync. Other devices will keep their copies.")
                } else {
                    Text("Check whether a repeated import created matching profiles and Spaces. Ark keeps the originals and their sign-ins.")
                        .foregroundStyle(.secondary)
                    Button("Review Duplicates…") {
                        reviewing = true
                        problem = nil
                        Task {
                            defer { reviewing = false }
                            do {
                                let stores = await WKWebsiteDataStore.allDataStoreIdentifiers
                                guard library.saveNow(sync: false) else { throw ArcDuplicateRepair.Conflict.changed }
                                plan = try ArcRepairStartup.review(stores: Set(stores))
                            } catch { problem = error.localizedDescription }
                        }
                    }
                    .disabled(reviewing)
                    if let problem { Text(problem).foregroundStyle(.secondary) }
                }
            }
            .alert("Repair duplicate Arc import?", isPresented: Binding(
                get: { plan != nil }, set: { if !$0 { plan = nil } }
            ), presenting: plan) { preview in
                Button("Repair on Next Launch", role: .destructive) {
                    UserDefaults.standard.set(preview.identities, forKey: ArcRepairStartup.requestKey)
                    request = preview.identities
                }
                Button("Cancel", role: .cancel) {}
            } message: { preview in
                Text("Ark will back up this Mac’s library and remove \(preview.profiles.count) duplicate profiles, \(preview.spaces.count) duplicate Spaces and \(preview.archiveCount) repeated archive entries. Original profiles and website data stay in place. Keep sync off to avoid bringing back duplicates.")
            }
        }
    }
}
