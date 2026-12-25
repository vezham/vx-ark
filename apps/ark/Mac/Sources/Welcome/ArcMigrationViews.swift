import SwiftUI
import BrowserCore

/// A saved password and a website session are separate. The import overview
/// and its receipt must say the same thing, even for a passwords-only import.
struct ArcSignInNotice: View {
    var body: some View {
        Label {
            Text("Ark keeps your existing sign-ins. Arc sign-ins don’t transfer, even if you import saved passwords.")
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "lock.shield")
        }
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }
}

struct ArcMigrationOptionsView: View {
    let preview: ArcMigration
    @Binding var options: ArcSelection

    var body: some View {
        Section {
            Picker("Migration", selection: $options.mode) {
                ForEach(ArcSelection.Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            if options.mode == .full {
                let spaces = preview.spaces
                let pins = spaces.reduce(0) { $0 + $1.pins.count }
                let folders = spaces.reduce(0) { $0 + $1.folders.count }
                let open = spaces.reduce(0) { $0 + $1.tabs.count }
                let splits = spaces.reduce(0) { $0 + $1.pinSplits.count + $1.tabSplits.count }
                let favourites = preview.sidebar?.favorites.count ?? 0
                LabeledContent("Profiles and Spaces", value: "\(preview.profiles.count) profiles · \(spaces.count) Spaces")
                LabeledContent("Saved sites", value: "\(favourites) favourites · \(pins) pins · \(folders) folders")
                LabeledContent("Tabs", value: "\(open) open · \(splits) split views")
                Text("Includes themes, icons, bookmarks, history, archived tabs and shared Spaces. Existing local files stay on this Mac.")
                    .foregroundStyle(.secondary)
            }
        } footer: {
            Text("Re-import to add new items and update changed ones. Items removed in Arc stay in Ark. Tabs load when you open them.")
        }
        if options.mode == .custom {
            Section {
                Toggle("Spaces", isOn: $options.spaces)
                if options.spaces {
                    Toggle("Themes and Space icons", isOn: $options.appearance)
                    Toggle("Pins and nested folders", isOn: $options.pins)
                    Toggle("Open tabs", isOn: $options.tabs)
                    Toggle("Keep split views together", isOn: $options.splits)
                        .disabled(!options.pins && !options.tabs)
                }
                Toggle("Favourites", isOn: $options.favourites)
                Toggle("Bookmarks as pins", isOn: $options.bookmarks)
                Toggle("History", isOn: $options.history)
                if options.history {
                    Picker("History range", selection: $options.range) {
                        ForEach(ImportOptions.HistoryRange.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                }
                Toggle("Archived tabs and shared Spaces", isOn: $options.archive)
                if options.archive {
                    Text(options.includesUnscopedArchive
                         ? "Ark checks Arc visit times to identify profiles for tabs without a Space. Unmatched tabs stay local under Unassigned."
                         : "Select all profiles and Spaces to include Little Arc and tabs without a Space.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } header: { Text("Data to import") }
            Section {
                ForEach(preview.profiles) { profile in
                    profileRow(profile)
                }
            } header: {
                HStack {
                    Text("Profiles and Spaces")
                    Spacer()
                    Button("All") { options.excludedProfiles = []; options.excludedSpaces = [] }
                    Button("None") { options.excludedProfiles = Set(preview.profiles.map { ArcMigration.key($0.folder) }) }
                }.buttonStyle(.borderless)
            } footer: {
                Text("Space choices apply to tabs, pins and the archive. Favourites, bookmarks and history belong to the selected profiles.")
            }
        }
        if !preview.warnings.isEmpty {
            Section { ForEach(preview.warnings, id: \.self) { Text($0) } }
        }
        Section("Website sign-ins") {
            ArcSignInNotice()
            Text("This import leaves passwords, extensions and Boosts in Arc.").foregroundStyle(.secondary)
        }
    }

    private func profileRow(_ profile: ImportSource.Profile) -> some View {
        let key = ArcMigration.key(profile.folder)
        let spaces = preview.spaces.filter { $0.profileKey ?? "" == key }
        let selected = Toggle(profile.name, isOn: included(key, in: $options.excludedProfiles)).toggleStyle(.checkbox)
        return Group {
            if (options.spaces || options.archive) && !spaces.isEmpty {
                DisclosureGroup {
                    ForEach(spaces, id: \.id) { space in
                        Toggle(isOn: included(space.id, in: $options.excludedSpaces)) {
                            HStack {
                                Text(space.name)
                                Spacer()
                                Text("\(space.pins.count) pins · \(space.tabs.count) open").foregroundStyle(.secondary)
                            }
                        }.toggleStyle(.checkbox).disabled(!options.includes(key))
                    }
                } label: {
                    HStack {
                        selected
                        Spacer()
                        Text(spaces.count == 1 ? "1 Space" : "\(spaces.count) Spaces").foregroundStyle(.secondary)
                    }
                }
            } else { selected }
        }
    }

    private func included(_ id: String, in exclusions: Binding<Set<String>>) -> Binding<Bool> {
        Binding(get: { !exclusions.wrappedValue.contains(id) }, set: { included in
            if included { exclusions.wrappedValue.remove(id) } else { exclusions.wrappedValue.insert(id) }
        })
    }
}

struct ArcMigrationSummaryView: View {
    let summary: ArcSummary
    private func reasons(_ counts: [String: Int]) -> some View {
        ForEach(counts.keys.sorted(), id: \.self) { reason in
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(reason).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Text(counts[reason, default: 0].formatted())
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
    }

    var body: some View {
        Section {
            Grid(alignment: .trailing, horizontalSpacing: 15, verticalSpacing: 9) {
                GridRow {
                    Text("Data").gridColumnAlignment(.leading)
                    Text("Imported")
                    Text("Updated")
                    Text("Already present")
                    Text("Skipped")
                }.font(.caption.weight(.medium)).foregroundStyle(.secondary)
                Divider()
                ForEach(ArcSummary.Kind.allCases, id: \.self) { kind in
                    let row = summary[kind]
                    if row.total > 0 {
                        GridRow {
                            Text(kind.rawValue)
                            Text(row.added.formatted())
                            Text(row.updated.formatted())
                            Text(row.existing.formatted())
                            Text(row.skipped.formatted())
                        }
                    }
                }
            }
            .monospacedDigit()
            .frame(maxWidth: .infinity)
        } footer: {
            if summary[.history].total > 0 || summary.hiddenHistory > 0 {
                Text("History counts distinct pages per profile. Repeated entries merged: \(summary.mergedHistory.formatted()). Hidden by Arc: \(summary.hiddenHistory.formatted()).")
            }
        }
        if summary.skipped > 0 {
            Section("Skipped · \(summary.skipped.formatted())") {
                ForEach(ArcSummary.Kind.allCases, id: \.self) { kind in
                    let row = summary[kind]
                    if row.skipped > 0 {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(kind.rawValue).fontWeight(.medium)
                            reasons(row.skipReasons)
                        }
                    }
                }
            }
        }
        if !summary.arcOnly.isEmpty {
            Section("Arc-only items") { reasons(summary.arcOnly) }
        }
        if !summary.layouts.isEmpty {
            Section("Split layout changes") { reasons(summary.layouts) }
        }
        if !summary.notes.isEmpty {
            Section("Details") {
                ForEach(summary.notes.indices, id: \.self) { Text(summary.notes[$0]) }
            }
        }
        Section("Website sign-ins") {
            ArcSignInNotice()
            Text("Sign in again on sites you used only in Arc.").foregroundStyle(.secondary)
        }
    }
}
