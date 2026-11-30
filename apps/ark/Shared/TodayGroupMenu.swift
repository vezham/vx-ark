import BrowserCore
import SwiftUI

struct TodayGroupMenu: View {
    let tab: BrowserTab
    let tabs: [BrowserTab]
    let select: (BrowserTab) -> Void
    let edit: (Bool) -> Void
    let save: () -> Void
    var foldedGroups: Binding<Set<UUID>>? = nil

    var body: some View {
        if !tab.isPinned, tab.favoriteID == nil {
            Menu("Tab Group", systemImage: "rectangle.3.group") {
                if let current = tab.todayGroup {
                    Section(current.name) {
                        ForEach(tabs.filter { $0.todayGroup?.id == current.id }) { member in
                            Button(member.displayTitle) { select(member) }
                        }
                        if let foldedGroups {
                            let folded = foldedGroups.wrappedValue.contains(current.id)
                            Button(folded ? "Expand Group" : "Collapse Group") {
                                if folded { foldedGroups.wrappedValue.remove(current.id) }
                                else { foldedGroups.wrappedValue.insert(current.id) }
                            }
                        }
                        Button("Edit Group…") { edit(false) }
                        Button("Remove from Group") { assign(nil) }
                    }
                }
                Button("New Group from This Tab…") { edit(true) }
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

struct TodayGroupEditor: View {
    let request: TodayGroupEdit
    let save: () -> Void
    @State private var name: String
    @State private var colour: TodayTabGroup.Colour?
    @State private var changed = false
    @Environment(\.dismiss) private var dismiss

    init(request: TodayGroupEdit, save: @escaping () -> Void) {
        self.request = request
        self.save = save
        _name = State(initialValue: request.createsGroup ? request.tab.displayTitle : request.original?.name ?? "")
        _colour = State(initialValue: request.createsGroup ? nil : request.original?.colour)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(request.createsGroup ? "New Tab Group" : "Edit Tab Group").font(.headline)
            TextField("Group name", text: $name)
            Picker("Colour", selection: $colour) {
                Text("Automatic").tag(nil as TodayTabGroup.Colour?)
                ForEach(TodayTabGroup.Colour.allCases, id: \.self) { choice in
                    Text(choice.rawValue.capitalized).tag(Optional(choice))
                }
            }
            if changed { Text("This tab or group has changed. Reopen its menu to edit it.").font(.caption) }
            HStack {
                if !request.createsGroup {
                    Button("Ungroup Tabs") {
                        if request.ungroup() { save(); dismiss() }
                        else { changed = true }
                    }
                    .disabled(changed)
                    .help("Remove the group and keep its tabs open")
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    if request.apply(name: name, colour: colour) { save(); dismiss() }
                    else { changed = true }
                }
                .disabled(changed || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(minWidth: 260)
        .presentationDetents([.medium])
    }
}

struct TodayGroupLabel: View {
    let group: TodayTabGroup
    var highContrast = false

    var body: some View {
        HStack(spacing: 4) {
            if let colour = group.colour { Circle().fill(tint(colour)).frame(width: 6, height: 6) }
            Text(group.name).font(.caption2).foregroundStyle(highContrast ? Color.primary : Color.secondary).lineLimit(1)
        }
    }

    private func tint(_ colour: TodayTabGroup.Colour) -> Color {
        switch colour {
        case .blue: .blue
        case .green: .green
        case .orange: .orange
        case .pink: .pink
        case .purple: .purple
        case .red: .red
        case .teal: .teal
        }
    }
}
