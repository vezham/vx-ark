import AppKit
import LocalAuthentication

/// Search-style, site-scoped authentication grace for explicit password fills.
@MainActor
final class PasswordFillProof {
    static let shared = PasswordFillProof()
    private var approvedAt: [String: TimeInterval] = [:]
    private var asking = false
    private var generation = 0
    private var observers: [NSObjectProtocol] = []

    private init() {
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.clear() }
            })
        }
        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.clear() } })
    }

    func clear() { approvedAt.removeAll(); generation += 1 }

    func authorize(host: String) async -> Bool {
        let key = PasswordSite.registrable(host) ?? host
        let now = ProcessInfo.processInfo.systemUptime
        if let at = approvedAt[key], now >= at, now - at < 60 { return true }
        guard !asking else { return false }
        asking = true
        let currentGeneration = generation
        defer { asking = false }
        let context = LAContext()
        do {
            guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Fill a saved password for \(host)"),
                  currentGeneration == generation else { return false }
            approvedAt[key] = ProcessInfo.processInfo.systemUptime
            return true
        } catch { return false }
    }
}
