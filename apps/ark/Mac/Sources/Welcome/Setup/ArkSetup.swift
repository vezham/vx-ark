import AppKit
import SwiftUI
import VxVideoPlayer

enum SetupStage: Hashable {
    case launch, home, overview
    case step(WelcomeStop)
    var stop: WelcomeStop? {
        if case .step(let s) = self { return s }
        return nil
    }
}
extension WelcomeStop {
    var name: String {
        [
            "Spaces", "Open a new tab", "Launch a plugin", "Move to Ark", "See it in action", "Library",
            "Try an agent", "Default browser",
        ][index]
    }
    var tint: Color { [.indigo, .cyan, .purple, .blue, .pink, .teal, .orange, .yellow][index] }
    var intro: String {
        [
            "Give work, home and travel their own tabs and favourites.",
            "Press ⌘T to search or jump to a tab that’s already open.",
            "Find a tool with ⌘K and press Return to open it.",
            "Choose what to bring over from another browser.",
            "Watch Spaces, notes and agents at work in Ark.",
            "Enable the Agent Pack or choose individual plugins.",
            "See how an agent plans a dinner and leaves notes on the page.",
            "Choose where links from Mail and other apps open.",
        ][index]
    }
}
struct SetupTabSample: Identifiable {
    var title, symbol, space: String
    var id: String { title }
    init(_ title: String, _ symbol: String, _ space: String) {
        self.title = title
        self.symbol = symbol
        self.space = space
    }
}
let setupGroups = ["Personal", "Work", "Travel"]
let setupGroupSymbols = ["house.fill", "briefcase.fill", "airplane"]
let setupGroupColors: [Color] = [.teal, .indigo, .blue]
let setupSampleTabs = [
    SetupTabSample("La Ratatouille in Paris", "fork.knife", "Personal"),
    SetupTabSample("Reading list", "book", "Personal"), SetupTabSample("Weekend recipes", "carrot", "Personal"),
    SetupTabSample("Project timeline", "calendar", "Work"), SetupTabSample("Studio notes", "note.text", "Work"),
    SetupTabSample("Design review", "square.on.square", "Work"),
    SetupTabSample("Paris by train", "tram", "Travel"),
    SetupTabSample("Evening walks", "figure.walk", "Travel"),
    SetupTabSample("Weekend itinerary", "map", "Travel"),
]
enum SetupCinemaPhase: Equatable {
    case idle, preparing, open, closing
    var visible: Bool { self != .idle }
    var expanded: Bool { self == .open }
}
@MainActor @Observable final class ArkSetup {
    init(opening: Bool = false) {
        stage = opening ? .launch : .home
    }

    private(set) var stage: SetupStage
    private(set) var migration: SetupMigration?
    private(set) var guided = false
    private var returnTo = SetupStage.home
    var busy: Bool { migration?.busy == true }
    func complete(_ stop: WelcomeStop) { WelcomeProgress.shared.complete(stop) }

    private(set) var cinema = SetupCinemaPhase.idle
    var watchRect = CGRect.zero
    var screeningAppearance = ColorScheme.light
    func presentFilm() {
        guard stage == .home, !cinema.visible else { return }
        cinema = .preparing
    }
    func expandFilm() {
        guard cinema == .preparing else { return }
        cinema = .open
    }
    func closeFilm() {
        guard cinema == .open || cinema == .preparing else { return }
        WelcomeFilm.shared.pause()
        cinema = .closing
    }
    func removeFilm() {
        guard cinema == .closing else { return }
        cinema = .idle
    }
    func filmFinished() {
        complete(.tour)
    }
    func showsDone(_ stop: WelcomeStop) -> Bool {
        WelcomeProgress.shared.done.contains(stop) && (stop != .tour || WelcomeFilm.shared.state == .finished)
    }
    var space = 0
    var focusRequest = 0
    var query = ""
    var selectedTab: SetupTabSample?
    var command = ""
    var tool: Int?
    var note = ""
    var tabs: [SetupTabSample] {
        setupSampleTabs.filter {
            query.isEmpty || ($0.title + " " + $0.space).localizedCaseInsensitiveContains(query)
        }
    }
    let commands = ["Radar", "Comment on Page", "Agents"]
    var matches: [Int] {
        commands.indices.filter {
            command.isEmpty || commands[$0].localizedCaseInsensitiveContains(command)
        }
    }
    func beginSetup(fresh: Bool = false) {
        guided = true
        go(.step(fresh ? .makeDefault : .importing))
    }
    func exitMigration() {
        go(.step(guided ? .makeDefault : .tour))
    }
    func backFromImport() {
        guard let migration, !busy else { return }
        if migration.phase == .summary {
            exitMigration()
        } else if migration.phase == .browser {
            go(returnTo)
        } else {
            migration.back()
        }
    }
    func go(_ next: SetupStage) {
        guard next != stage, !cinema.visible, !busy else { return }
        if stage.stop == .tour { WelcomeFilm.shared.pause() }
        if next.stop == .importing {
            returnTo = stage
            migration = SetupMigration()
        } else {
            migration = nil
        }
        if next.stop != .importing && next.stop != .makeDefault { guided = false }
        if next.stop == .newTab {
            selectedTab = nil
            query = ""
        }
        if next.stop == .commands {
            command = ""
            tool = nil
        }
        stage = next
    }
    func move(_ delta: Int) {
        guard let s = stage.stop else { return }
        if s == .importing {
            if delta < 0 { backFromImport() }
            return
        }
        if s == .makeDefault && guided && delta < 0 {
            go(.home)
            return
        }
        let k = s.index + delta
        if k < 0 {
            go(.overview)
        } else if WelcomeStop.allCases.indices.contains(k) {
            go(.step(WelcomeStop.allCases[k]))
        }
    }
    func pickTab(_ t: SetupTabSample) {
        selectedTab = t
        complete(.newTab)
        space = setupGroups.firstIndex(of: t.space) ?? 0
    }
    func launchTool(_ i: Int) {
        tool = i
        complete(.commands)
    }
    func selectSpace(_ i: Int) {
        space = i
        complete(.spaces)
    }
    func handle(_ e: NSEvent, in browser: Browser) -> Bool {
        let mods = e.modifierFlags.intersection([.command, .control, .option, .shift])
        let key = e.charactersIgnoringModifiers?.lowercased() ?? ""
        if cinema.visible || stage.stop == .tour, mods.isEmpty {
            let player = WelcomeFilm.shared
            switch e.keyCode {
            case 53 where cinema.visible:
                closeFilm()
                return true
            case 53 where e.isARepeat || player.state == .paused:
                // A click that activates the window can pause the film just before Escape arrives.
                // Consume it here so the same interaction cannot also navigate to Welcome.
                return true
            case 53 where player.isPlaying:
                player.pause()
                return true
            case 123, 124:
                player.skip(seconds: e.keyCode == 123 ? -5 : 5)
                return true
            case 49: // Space
                if !e.isARepeat && (cinema == .open || stage.stop == .tour) {
                    player.toggle(for: screeningAppearance) { [weak self] in self?.filmFinished() }
                }
                return true
            default:
                if key == "m" {
                    if !e.isARepeat { player.isMuted.toggle() }
                    return true
                }
            }
        }
        guard !cinema.visible, !busy else { return false }
        if e.keyCode == 53 && mods.isEmpty {
            if stage.stop == .commands && tool != nil {
                tool = nil
            } else if stage.stop == .importing {
                backFromImport()
            } else if stage == .home {
                browser.finishSetup()
            } else {
                go(.home)
            }
            return true
        }
        // Practice shortcuts apply only while exploring the corresponding lessons.
        if mods == .command && (stage == .overview || stage.stop == .newTab || stage.stop == .commands) {
            if key == "t" {
                go(.step(.newTab))
                selectedTab = nil
                query = ""
                focusRequest += 1
                return true
            }
            if key == "k" {
                go(.step(.commands))
                tool = nil
                command = ""
                focusRequest += 1
                return true
            }
        }
        if mods == .control && stage.stop == .spaces, let i = Int(key), (1...3).contains(i) {
            selectSpace(i - 1)
            return true
        }
        return false
    }
}
