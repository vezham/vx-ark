import BrowserCore
import SwiftUI

struct TodayGroupMenu: View {
    let tab: BrowserTab
    let tabs: [BrowserTab]
    let select: (BrowserTab) -> Void
    let save: () -> Void

    var body: some View {
        if !tab.isPinned, tab.favoriteID == nil {
            Menu("Tab Group", systemImage: "rectangle.3.group") {
                if let current = tab.todayGroup {
                    Section(current.name) {
                        ForEach(tabs.filter { $0.todayGroup?.id == current.id }) { member in
                            Button(member.displayTitle) { select(member) }
                        }
                        Button("Remove from Group") { assign(nil) }
                    }
                }
                Button("New Group from This Tab") { assign(TodayTabGroup(name: tab.displayTitle)) }
                ForEach(otherGroups) { group in
                    Button("Move to \(group.name)") { assign(group) }
                }
            }
        }
    }

    private var otherGroups: [TodayTabGroup] {
        var seen = Set<UUID>()
        return tabs.compactMap { item in
            guard let group = item.todayGroup, group.id != tab.todayGroup?.id, seen.insert(group.id).inserted else { return nil }
            return group
        }
    }

    private func assign(_ group: TodayTabGroup?) {
        tab.todayGroup = group
        save()
    }
}
