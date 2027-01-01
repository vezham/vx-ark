import VxOnboarding
import AppKit
import Extensibility
import SwiftUI

struct MigrationDetails: View {
    @Bindable var flow: SetupMigration
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack {
            HStack {
                Text("More options").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction).setupButtonPointer()
            }.padding()
            Form {
                if flow.browsing.contains(.history) {
                    Picker("History range", selection: $flow.range) {
                        ForEach(ImportOptions.HistoryRange.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                }
                if flow.canAdjustBookmarks {
                    Picker("Bookmarks", selection: $flow.bookmarkMode) {
                        Text("Pins and favourites").tag(ImportOptions.Bookmarks.pinsAndFavourites)
                        Text("Pins only").tag(ImportOptions.Bookmarks.pinsOnly)
                    }
                }
                if flow.source?.isArc == true && flow.browsing.contains(.spaces) {
                    Toggle("Themes and Space icons", isOn: $flow.appearance)
                    Toggle("Keep split views together", isOn: $flow.splits)
                        .disabled(!flow.fields.contains(.tabs) && !flow.fields.contains(.pinned))
                }
                if !flow.estimates.spaces.isEmpty
                    && (flow.browsing.contains(.spaces) || flow.browsing.contains(.archive))
                {
                    Section("Spaces") {
                        ForEach(Array(flow.estimates.spaces.enumerated()), id: \.offset) { _, space in
                            Toggle(
                                space.name,
                                isOn: Binding(
                                    get: { !flow.excludedSpaces.contains(space.id) },
                                    set: { include in
                                        if include {
                                            flow.excludedSpaces.remove(space.id)
                                        } else {
                                            flow.excludedSpaces.insert(space.id)
                                        }
                                    })
                            ).toggleStyle(.checkbox)
                        }
                    }
                }
                if flow.source?.isArc == true && flow.browsing.contains(.archive) {
                    Text(
                        "Archived tabs without a known Space are included only when you select all profiles and Spaces. Ark uses Arc visit times to match them to a profile."
                    ).noteStyle()
                }
            }.formStyle(.grouped)
        }.frame(width: 510, height: 435)
    }
}

struct MigrationExtensionList: View {
    let flow: SetupMigration
    private var store: MigrationExtensions { flow.extensions }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if flow.phase == .permissions {
                if !store.failed.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(store.failed) { entry in
                            Label("\(entry.name) — \(store.failures[entry.id] ?? "")", systemImage: "exclamationmark.triangle")
                                .font(.callout).fixedSize(horizontal: false, vertical: true)
                        }
                        Text("Go back to retry or continue with the extensions below.").noteStyle()
                    }.padding(14).frame(maxWidth: .infinity, alignment: .leading).paper(18)
                }
                ForEach(store.previews) { preview in
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(spacing: 12) {
                            ExtensionIcon(image: preview.icon, size: 38)
                            Text(preview.item.name).font(.system(size: 16, weight: .semibold))
                            Spacer()
                            Text(preview.item.version).foregroundStyle(.secondary)
                        }
                        if case .chromeWebStore(let id) = preview.item.source, store.alternatives.contains(id) {
                            Text("This alternative is from a different publisher. It won’t replace your extension.").noteStyle()
                        }
                        if preview.permissions.isEmpty { Text("No additional permissions requested.").noteStyle() }
                        ForEach(preview.permissions, id: \.self) { permission in
                            Label(permission.text, systemImage: permission.symbol).fixedSize(
                                horizontal: false, vertical: true)
                            if !permission.sites.isEmpty {
                                Text(permission.sites.joined(separator: ", ")).noteStyle().textSelection(.enabled)
                            }
                        }
                    }.padding(16).paper(18)
                }
                Text("Only the extensions shown with permissions will be added.").noteStyle()
            } else {
                ForEach(store.matches) { entry in
                    HStack(spacing: 13) {
                        ExtensionIcon(image: entry.icon, size: 38)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.name).font(.system(size: 16, weight: .semibold))
                            if store.alternatives.contains(entry.id) {
                                Text("Alternative from a different publisher").font(.caption).foregroundStyle(.secondary)
                            }
                            if let reason = store.failures[entry.id] {
                                Label(reason, systemImage: "exclamationmark.triangle")
                                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                            } else {
                                Text(entry.blurb).font(.system(size: 13.5)).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                        Spacer()
                        if store.installed.contains(entry.id) {
                            Text("Already added").font(.caption).foregroundStyle(.secondary)
                        } else {
                            Toggle(
                                entry.name,
                                isOn: Binding(
                                    get: { store.chosen.contains(entry.id) },
                                    set: { value in
                                        if value != store.chosen.contains(entry.id) { store.toggle(entry.id) }
                                    })
                            ).toggleStyle(.checkbox).controlSize(.large).labelsHidden()
                        }
                    }.padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 69).paper(18)
                }
                Text(
                    "Review downloads the selected extensions from the Chrome Web Store. Sign-ins and settings stay in your browser."
                ).noteStyle()
            }
        }.disabled(store.preparing)
    }
}
