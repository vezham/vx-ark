import AppKit
import Extensibility
import SwiftUI
import UniformTypeIdentifiers

/// Settings and Library host the same migration page as Welcome in a dismissible sheet.
struct MoveToArkSheet: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var flow = SetupMigration()

    var body: some View {
        let visible = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1280, height: 840)
        let scale = min(1, (visible.width - 60) / 1080, (visible.height - 120) / 658)
        ZStack(alignment: .topTrailing) {
            SetupAtmosphere()
            SetupMigrationPage(flow: flow, library: library, onBack: { dismiss() }, onFinish: { dismiss() })
                .padding(.top, 50)
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark").fontWeight(.medium).frame(width: 21, height: 21)
            }.buttonStyle(.glass).buttonBorderShape(.circle).accessibilityLabel("Close")
                .setupButtonPointer().disabled(flow.busy).padding(14)
        }
        .frame(width: 1080, height: 658)
        .scaleEffect(scale)
        .frame(width: 1080 * scale, height: 658 * scale)
        .tint(.jade)
        .interactiveDismissDisabled(flow.busy)
        .onExitCommand {
            guard !flow.busy else { return }
            if flow.phase == .browser || flow.phase == .summary { dismiss() } else { flow.back() }
        }
    }
}

/// Fade only the edges with more rows beyond them. Masking lets the setup
/// background show through in both appearances without covering the controls.
private struct MigrationScrollShadow: ViewModifier {
    @State private var fade = EdgeInsets()

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: EdgeInsets.self) { geometry in
                let viewport = geometry.containerSize.height
                let extent = max(0, geometry.contentSize.height - viewport)
                let offset = min(extent, max(0, geometry.contentOffset.y))
                let depth = min(40, viewport / 2)
                return EdgeInsets(
                    top: min(depth, offset), leading: 0,
                    bottom: min(depth, extent - offset), trailing: 0)
            } action: { _, edges in
                fade = edges
            }
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: fade.top)
                    Color.black
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: fade.bottom)
                }
            }
    }
}

struct SetupMigrationPage: View {
    @Bindable var flow: SetupMigration
    let library: Library
    let onBack: () -> Void
    let onFinish: () -> Void
    @State private var choosingPasswordFile = false
    @State private var details = false
    @State private var report = false
    @State private var reviewSignIns = false
    @Environment(\.accessibilityReduceMotion) var reduce
    @Environment(\.colorScheme) var scheme
    var accent: Color { scheme == .dark ? .hex(0x5fe0be) : .hex(0x007560) }
    var title: String {
        switch flow.phase {
        case .browser: "Move to Ark"
        case .profiles: "Choose profiles"
        case .options: "Move from " + (flow.source?.name ?? "")
        case .moving: "Importing from " + (flow.source?.name ?? "")
        case .extensions: "Your extensions"
        case .permissions: "Review permissions"
        case .summary: "You’re all set"
        }
    }
    var caption: String {
        switch flow.phase {
        case .browser: "Pick a browser. You’ll choose what to bring over next."
        case .profiles: "Bring all your profiles, or select the ones you use."
        case .options: "Decide what to bring into Ark."
        case .moving: "Your original browser stays unchanged."
        case .extensions:
            "Choose compatible extensions to add. You can review their permissions before continuing."
        case .permissions: "Check what each extension can access before adding it."
        case .summary: "Here’s what Ark imported."
        }
    }

    var body: some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 0) {
                header
                Spacer(minLength: 10)
                ViewThatFits(in: .vertical) {
                    content.fixedSize(horizontal: false, vertical: true)
                    ScrollView { content.padding(.vertical, 3) }
                        .scrollBounceBehavior(.basedOnSize)
                        .modifier(MigrationScrollShadow())
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .id(flow.phase).transition(.opacity.combined(with: .offset(y: reduce ? 0 : 8)))
                if let issue = flow.error {
                    Text(issue).font(.callout).foregroundStyle(.red).lineLimit(3).help(issue).padding(.top, 8)
                }
                Spacer(minLength: 12)
                if flow.phase == .summary, !flow.reviewProfiles.isEmpty {
                    Toggle(isOn: $reviewSignIns) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Help me sign in to my sites").font(.headline)
                            Text("Review sites one at a time. Sign-ins from your other browser stay there.").noteStyle()
                        }
                    }.toggleStyle(.checkbox).padding(.bottom, 8)
                }
                controls
            }.frame(maxWidth: 548, maxHeight: 564)
            SetupOrbit(flow: flow).frame(maxWidth: .infinity)
        }.padding(.horizontal, 40).frame(maxWidth: 1080, maxHeight: .infinity)
            .padding(.bottom, 32)
            .animation(reduce ? nil : .smooth(duration: 0.32), value: flow.phase)
            .animation(reduce ? nil : .smooth(duration: 0.26), value: flow.mode)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                if flow.needsAccess { flow.refresh() }
            }
            .onDisappear {
                flow.interruptPasswords()
                flow.abandonPreview()
            }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.willSleepNotification)) { _ in
                flow.interruptPasswords()
            }
            .onReceive(
                DistributedNotificationCenter.default().publisher(for: Notification.Name("com.apple.screenIsLocked"))
            ) { _ in
                flow.interruptPasswords()
            }
            .fileImporter(isPresented: $choosingPasswordFile, allowedContentTypes: [.commaSeparatedText]) { result in
                flow.choosePasswordFile(result)
            }
            .sheet(isPresented: $details, onDismiss: { flow.refresh() }) { MigrationDetails(flow: flow) }
            .sheet(isPresented: $report) {
                VStack {
                    if let summary = flow.arcReport {
                        Form { ArcMigrationSummaryView(summary: summary) }.formStyle(.grouped)
                    }
                    Button("Done") { report = false }.keyboardShortcut(.defaultAction).setupButtonPointer().padding()
                }.frame(width: 550, height: 500)
            }
    }

    @ViewBuilder private var content: some View {
        switch flow.phase {
        case .browser: browserPicker
        case .profiles: profiles
        case .options: if flow.needsAccess { safariAccess } else { options }
        case .moving, .summary: results
        case .extensions, .permissions: MigrationExtensionList(flow: flow)
        }
    }

    private var safariAccess: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("Safari needs permission", systemImage: "lock.shield").font(.title3.bold())
            Text(
                "To read Safari bookmarks and history, enable Ark in System Settings › Privacy & Security › Full Disk Access, then return here."
            ).noteStyle()
            HStack {
                Button("Open System Settings") { BrowserImport.openFullDiskAccessSettings() }
                    .setupButtonPointer()
                Button("Check again") { flow.refresh() }.setupButtonPointer()
            }.buttonStyle(.glass)
        }.padding(22).paper()
    }

    var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            if flow.phase != .browser, let source = flow.source {
                HStack(spacing: 7) {
                    SetupBrowserIcon(source: source, side: 24)
                    Text(source.name)
                    if flow.phase != .profiles && !flow.profileTitle.isEmpty {
                        Text("·")
                        Text(flow.profileTitle).lineLimit(1).truncationMode(.middle).help(flow.profileTitle)
                    }
                    // Keep Space exclusions reachable even when the category list scrolls.
                    if source.isArc && flow.phase == .options && showsDetailsButton {
                        Spacer()
                        detailsButton
                    }
                }.font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary).padding(.bottom, 3)
            }
            SetupDisplay(title, flow.phase == .browser ? 48 : 38)
            if flow.source?.isArc == true && (flow.phase == .options || flow.phase == .summary) {
                ArcSignInNotice().font(.system(size: 15))
            } else {
                Text(caption).font(.system(size: 16)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    var browserPicker: some View {
        let browsers = flow.sources
        return VStack(alignment: .leading, spacing: 12) {
            if browsers.isEmpty {
                Text("No supported browser found. You can skip this step.").noteStyle()
            } else if browsers.count <= 4 {
                ForEach(browsers) { s in browserRow(s) }
            } else {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                    ForEach(browsers) { s in browserRow(s) }
                }
            }
        }
    }
    func browserRow(_ browser: ImportSource) -> some View {
        choice(
            browser.name, selected: flow.source == browser, action: { flow.pick(browser) },
            content: {
                SetupBrowserIcon(source: browser, side: 53)
                Text(browser.name).font(.system(size: 19, weight: .medium)).lineLimit(1).minimumScaleFactor(0.76)
            })
    }
    func choice<Contents: View>(
        _ label: String, selected: Bool, action: @escaping () -> Void,
        @ViewBuilder content: () -> Contents
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 13) {
                content()
                Spacer(minLength: 6)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 23, weight: .medium))
                    .foregroundStyle(selected ? accent : Color.secondary.opacity(0.45))
            }.padding(.leading, 17).padding(.trailing, 22)
                .frame(height: flow.phase == .browser ? 79 : 72)
                .contentShape(.rect(cornerRadius: 21)).paper(21, active: true)
                .overlay(
                    RoundedRectangle(cornerRadius: 21).strokeBorder(
                        accent.opacity(selected ? 0.8 : 0), lineWidth: 1.8
                    ).allowsHitTesting(false))
        }.buttonStyle(.plain).setupButtonPointer().accessibilityLabel(label).accessibilityAddTraits(
            selected ? .isSelected : [])
    }

    var profiles: some View {
        let all = flow.selectedProfiles.count == flow.profiles.count
        return VStack(alignment: .leading, spacing: 11) {
            choice("All profiles", selected: all, action: { flow.selectProfiles(Set(flow.profiles.map(\.folder))) }) {
                SetupTintTile("person.2.fill", .teal, 39)
                Text("All profiles").font(.system(size: 17, weight: .semibold))
            }
            VStack(spacing: 0) {
                ForEach(flow.profiles) { p in
                    Toggle(
                        isOn: Binding(
                            get: { flow.selectedProfiles.contains(p.folder) },
                            set: { add in
                                var chosen = flow.selectedProfiles
                                if add { chosen.insert(p.folder) } else { chosen.remove(p.folder) }
                                flow.selectProfiles(chosen)
                            })
                    ) {
                        HStack(spacing: 13) {
                            let work = p.name.localizedCaseInsensitiveContains("work")
                            let personal = p.name.localizedCaseInsensitiveContains("personal") || p.folder == "Default"
                            SetupTintTile(
                                work ? "briefcase.fill" : personal ? "house.fill" : "person.fill",
                                work ? .indigo : .blue, 37)
                            Text(p.name).font(.system(size: 16, weight: .medium)).lineLimit(1).help(p.name)
                            Spacer()
                            if let n = flow.profileBookmarks[p.folder] {
                                Text(n == 1 ? "1 bookmark" : "\(n.formatted()) bookmarks")
                                    .foregroundStyle(.secondary).font(.system(size: 14))
                            }
                        }.padding(.leading, 7).frame(height: 70)
                    }.toggleStyle(.checkbox).controlSize(.large).accessibilityLabel(p.name)
                        .accessibilityHint(flow.profileBookmarks[p.folder].map { "\($0) bookmarks" } ?? "")
                    if p != flow.profiles.last { Divider() }
                }
            }.padding(.horizontal, 20).paper(21)
        }
    }
    private var showsDetailsButton: Bool { flow.mode == .custom && flow.hasDetails }
    private var detailsButton: some View {
        Button("More options…") { details = true }.buttonStyle(.link).setupButtonPointer()
    }

    var options: some View {
        VStack(alignment: .leading, spacing: 11) {
            let allTitle = flow.source?.isArc == true ? "Import all browsing data" : "Import everything"
            choice(allTitle, selected: flow.mode == .all, action: { flow.selectMode(.all) }) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(allTitle).font(.system(size: 16, weight: .semibold))
                    Text(flow.source?.setupDescription ?? "").font(.system(size: 13.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            choice(
                "Choose what to import", selected: flow.mode == .custom,
                action: { flow.selectMode(.custom) }
            ) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Choose what to import").font(.system(size: 16, weight: .semibold))
                    Text(
                        flow.mode == .all
                            ? "Pick individual categories."
                            : "\(flow.browsing.count) of \(flow.categories.count) categories selected"
                    )
                    .font(.system(size: 13.5)).foregroundStyle(.secondary)
                }
            }
            if flow.mode == .custom {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 24), GridItem(.flexible())], spacing: 4) {
                    ForEach(flow.categories, id: \.self) { item in
                        Toggle(
                            isOn: Binding(
                                get: { flow.fields.contains(item) },
                                set: { if $0 != flow.fields.contains(item) { flow.toggle(item) } })
                        ) {
                            HStack {
                                Text(item.rawValue)
                                Spacer()
                                Text(flow.estimate(item)).foregroundStyle(.secondary).monospacedDigit()
                            }.frame(height: 26)
                        }.font(.system(size: 14)).toggleStyle(.checkbox).accessibilityLabel(item.rawValue)
                            .accessibilityHint(flow.estimate(item))
                    }
                }.padding(.horizontal, 18).padding(.vertical, 10).soft(14)
            }
            passwordOption
            if importNote != nil || (flow.source?.isArc != true && showsDetailsButton) {
                HStack {
                    if let importNote { Text(importNote).noteStyle().lineLimit(2).help(importNote) }
                    Spacer()
                    if flow.source?.isArc != true && showsDetailsButton { detailsButton }
                }
            }
        }
    }

    private var importNote: String? {
        if flow.needsSpace { return "Select a Space in More options to continue." }
        if flow.source?.id == "firefox", flow.passwords.file != nil {
            return "Approve with macOS to save passwords in Keychain. Delete the unencrypted CSV after import."
        }
        if flow.passwords.selected {
            if flow.source?.isArc == true { return "macOS will ask before Ark saves passwords to Keychain." }
            return "Approve with macOS to save passwords in Keychain. You’ll sign in again."
        }
        if flow.source?.id == "firefox", flow.passwords.canChooseFile {
            return GeckoPasswords.exportHint
        }
        if flow.source?.id == "dia" && flow.browsing.contains(.spaces) {
            return "Dia Space counts require Keychain access at import."
        }
        if let notice = flow.estimates.notices.first { return notice }
        return flow.source?.isArc == true ? nil : "You’ll sign in again."
    }

    private var passwordOption: some View {
        @Bindable var passwords = flow.passwords
        return HStack(spacing: 9) {
            if passwords.checking {
                ProgressView().controlSize(.small)
                Text("Checking password import options…").foregroundStyle(.secondary)
            } else if let file = passwords.file {
                Image(systemName: "key.fill").foregroundStyle(accent)
                Text("Password CSV").fontWeight(.medium)
                Text(file.lastPathComponent).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                Spacer()
                Button {
                    flow.removePasswordFile()
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.title3)
                }.buttonStyle(.plain).setupButtonPointer().accessibilityLabel("Remove password CSV")
            } else if passwords.eligible > 0 {
                Toggle(isOn: $passwords.include) {
                    HStack(spacing: 9) {
                        Image(systemName: "key.fill").foregroundStyle(accent)
                        Text("Include saved passwords").fontWeight(.medium)
                        Spacer()
                        Text(passwordScope).foregroundStyle(.secondary).font(.system(size: 13))
                    }.padding(.leading, 5)
                }.toggleStyle(.checkbox).controlSize(.large)
                    .accessibilityLabel("Include saved passwords").accessibilityHint(passwordScope)
            } else {
                Image(systemName: "key.fill").foregroundStyle(accent)
                Text("Saved passwords").fontWeight(.medium)
                Spacer()
                if flow.source?.id != "firefox" {
                    Text("Direct import unavailable").foregroundStyle(.secondary).font(.system(size: 13))
                }
            }
            if passwords.canChooseFile && passwords.file == nil {
                Button(flow.source?.id == "firefox" ? "Choose Firefox CSV…" : "Choose CSV…") { choosingPasswordFile = true }
                    .buttonStyle(.link).setupButtonPointer().font(.system(size: 14, weight: .medium))
            }
        }.font(.system(size: 15)).frame(maxWidth: .infinity, minHeight: 45, alignment: .leading)
            .padding(.horizontal, 17).paper(15)
    }

    private var passwordScope: String {
        let count = flow.passwords.eligible
        let total = flow.selectedProfiles.count
        return count < total ? "\(count) of \(total) profiles" : "Optional"
    }

    var results: some View {
        let finished = flow.phase == .summary
        return VStack(alignment: .leading, spacing: 12) {
            if !finished {
                if flow.progress == 0 {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(
                            flow.passwords.status
                                ?? (flow.committing ? "Saving your data…" : "Reading the selected data…"))
                    }
                } else {
                    ProgressView(value: Double(flow.progress), total: Double(max(1, flow.items.count)))
                        .progressViewStyle(.linear).accessibilityLabel("Import progress")
                }
            }
            VStack(spacing: 0) {
                ForEach(Array(flow.items.enumerated()), id: \.element) { i, item in
                    HStack(spacing: 10) {
                        Image(systemName: item.glyph).foregroundStyle(item.color).frame(width: 21)
                        Text(item.rawValue)
                        Spacer()
                        if i < flow.progress {
                            Text(flow.results.totals[item, default: 0].formatted()).monospacedDigit().foregroundStyle(
                                .secondary)
                            if item == .passwords && flow.passwords.incomplete {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                    .accessibilityLabel("Some passwords were skipped")
                            } else {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(accent)
                            }
                        } else {
                            Image(systemName: "circle").foregroundStyle(.tertiary)
                        }
                    }.frame(height: 34)
                }
                if finished && !flow.extensions.matches.isEmpty {
                    Divider().padding(.vertical, 4)
                    HStack {
                        Image(systemName: "puzzlepiece.extension.fill").frame(width: 21).foregroundStyle(.teal)
                        Text("Extensions")
                        Spacer()
                        Text(flow.extensions.added.isEmpty ? "Skipped" : flow.extensions.added.joined(separator: ", "))
                            .foregroundStyle(.secondary).font(.system(size: 13)).lineLimit(2)
                    }.frame(minHeight: 32)
                    if !flow.extensions.failed.isEmpty {
                        Text("Skipped extensions: " + flow.extensions.failed.map(\.name).joined(separator: ", ")).noteStyle()
                    }
                }
            }.font(.system(size: 15, weight: .medium)).padding(.horizontal, 18).padding(.vertical, 12).paper(20)
                .animation(reduce ? nil : .smooth(duration: 0.18), value: flow.progress)
            if finished {
                if let summary = flow.passwords.summary { Text(summary).noteStyle() }
                if let notice = flow.results.notices.first { Text(notice).noteStyle() }
                HStack {
                    Text("Your original browser data stays where it is.").noteStyle()
                    Spacer()
                    if flow.arcReport != nil {
                        Button("View details") { report = true }.buttonStyle(.link).setupButtonPointer()
                    }
                }
            }
        }
    }

    var primaryText: String {
        switch flow.phase {
        case .options: "Import"
        case .extensions:
            if flow.extensions.preparing { "Preparing…" }
            else if !flow.extensions.failed.isEmpty && flow.extensions.reviewed.isEmpty { "Try Again" }
            else { "Review permissions" }
        case .permissions:
            flow.extensions.previews.count == 1 ? "Add extension" : "Add \(flow.extensions.previews.count) extensions"
        case .summary: reviewSignIns ? "Review Sign-Ins" : "Continue"
        default: flow.loading ? "Reading…" : "Continue"
        }
    }
    private func back() {
        if flow.phase == .browser { onBack() } else { flow.back() }
    }
    private func next() {
        guard flow.canProceed else { return }
        switch flow.phase {
        case .options: flow.start(in: library, reduced: reduce)
        case .extensions: flow.review(in: library)
        case .permissions: flow.approve(in: library)
        case .summary:
            guard reviewSignIns, !flow.reviewProfiles.isEmpty else { onFinish(); return }
            let profiles = flow.reviewProfiles
            onFinish()
            library.openSignInReview(profiles: profiles)
        default: flow.advance()
        }
    }
    var controls: some View {
        HStack(spacing: 16) {
            if flow.phase == .moving {
                if !flow.committing { SetupAction("Cancel", primary: false) { flow.cancel() } }
                Spacer()
                Text("\(flow.progress) of \(flow.items.count) complete").monospacedDigit().foregroundStyle(.secondary)
            } else {
                if flow.phase != .summary && flow.phase != .extensions {
                    Button(action: back) {
                        Label("Back", systemImage: "chevron.left").font(.system(size: 15, weight: .medium))
                    }.buttonStyle(.plain).setupButtonPointer().accessibilityLabel("Back")
                }
                if flow.phase == .summary {
                    Button("Import another browser") {
                        reviewSignIns = false
                        flow.reset()
                    }.buttonStyle(.plain).setupButtonPointer()
                }
                Spacer()
                if flow.phase == .extensions || flow.phase == .permissions {
                    Button("Skip extensions") { flow.skipExtensions() }.buttonStyle(.plain).setupButtonPointer()
                } else if flow.phase != .summary {
                    Button("Skip for now", action: onFinish).buttonStyle(.plain).setupButtonPointer()
                }
                SetupAction(primaryText, "arrow.right", next).disabled(!flow.canProceed).opacity(
                    flow.canProceed ? 1 : 0.42)
            }
        }.font(.system(size: 14, weight: .medium)).frame(height: 46)
    }
}

private struct SetupBrowserIcon: View {
    let source: ImportSource
    var side: CGFloat
    private static let identifiers = [
        "arc": "company.thebrowser.Browser", "dia": "company.thebrowser.dia", "safari": "com.apple.Safari",
        "chrome": "com.google.Chrome", "firefox": "org.mozilla.firefox", "brave": "com.brave.Browser",
        "edge": "com.microsoft.edgemac", "vivaldi": "com.vivaldi.Vivaldi",
    ]
    var body: some View {
        Group {
            if let id = Self.identifiers[source.id],
                let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)
            {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().interpolation(.high)
            } else {
                SetupTintTile("globe", source.color, side * 0.8)
            }
        }.frame(width: side, height: side).accessibilityHidden(true)
    }
}
