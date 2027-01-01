import VxOnboarding
import VxUI
import SwiftUI
import VxVideoPlayer

// The panel owns the layout. Draw the player once, above the full-window backdrop.
private struct SetupFilmBounds: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        if let next = nextValue() { value = next }
    }
}

struct ArkSetupScreen: View {
    let m: ArkSetup
    @Environment(Browser.self) var browser
    @Environment(\.accessibilityReduceMotion) var reduce
    var body: some View {
        ZStack {
            GeometryReader { proxy in
                let width: CGFloat = m.stage.stop == .importing ? 1060 : 870
                let scale = min(1, proxy.size.width / width, proxy.size.height / 705)
                windowContents
                    .frame(
                        width: max(width, proxy.size.width / max(0.01, scale)),
                        height: max(705, proxy.size.height / max(0.01, scale))
                    )
                    .scaleEffect(scale, anchor: .topLeading)
            }
            .allowsHitTesting(!m.cinema.visible)
            .accessibilityHidden(m.cinema.visible)
            if m.cinema.visible {
                SetupWelcomeScreening(m: m)
                    .zIndex(10)
                    .transition(.identity)
            }
        }
        .coordinateSpace(name: "welcomeWindow")
        .onPreferenceChange(SetupWatchBounds.self) { value in
            if value != .zero && !m.cinema.visible { m.watchRect = value }
        }
        .overlay(alignment: .topLeading) {
            if !browser.isFullScreen {
                WindowButtons().frame(width: WindowButtons.width, height: 28).padding(.leading, 14).padding(.top, 12)
            }
        }
        .ignoresSafeArea()
    }
    var windowContents: some View {
        let playing = m.stage.stop == .tour && WelcomeFilm.shared.isPlaying
        return ZStack {
            SetupAtmosphere()
            if m.stage == .launch {
                SetupLaunchView(m: m).transition(.opacity)
            } else {
                VStack(spacing: 0) {
                    bar
                    Group {
                        switch m.stage {
                        case .home: SetupHome(m: m)
                        case .overview: SetupDirectory(m: m)
                        case .step(.importing):
                            if let flow = m.migration {
                                SetupMigrationPage(flow: flow, library: browser.library,
                                                   onBack: m.backFromImport, onFinish: m.exitMigration)
                            }
                        case .step(let stop): SetupPanel(m: m, stop: stop)
                        default: EmptyView()
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).id(m.stage).transition(.opacity)
                }
            }
        }
        .disabled(playing)
        .allowsHitTesting(!playing)
        .accessibilityHidden(playing)
        .overlayPreferenceValue(SetupFilmBounds.self) { anchor in
            if let anchor, m.stage.stop == .tour {
                GeometryReader { proxy in
                    let bounds = proxy[anchor]
                    SetupFilmBackdrop(visible: playing) { WelcomeFilm.shared.pause() }
                        .allowsWindowActivationEvents()
                        .allowsHitTesting(playing)
                        .animation(reduce ? nil : .easeInOut(duration: 0.3), value: playing)
                    SetupFilm(m: m)
                        .frame(width: bounds.width, height: bounds.height)
                        .position(x: bounds.midX, y: bounds.midY)
                }
            }
        }
        .tint(.jade)
        .animation(reduce ? nil : .smooth(duration: 0.32), value: m.stage)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    var bar: some View {
        HStack(spacing: 13) {
            if m.stage != .home {
                Button {
                    m.go(.home)
                } label: {
                    Label("Welcome", systemImage: "house").fontWeight(.medium)
                }
                .buttonStyle(.plain).setupButtonPointer().accessibilityLabel("Welcome")
            }
            if case .step = m.stage {
                Divider().frame(height: 14)
                Button {
                    m.go(.overview)
                } label: {
                    Label("All options", systemImage: "square.grid.2x2").fontWeight(.medium)
                }
                .buttonStyle(.plain).setupButtonPointer().accessibilityLabel("All options")
            }
            Spacer()
            if m.stage != .home {
                Button {
                    m.go(.launch)
                } label: {
                    Image(systemName: "arrow.counterclockwise").frame(width: 25, height: 24)
                }
                .buttonStyle(.plain).frame(width: 32, height: 32).soft(16).help("Replay the opening")
                .setupButtonPointer()
                .accessibilityLabel("Replay the opening")
                if m.stage != .overview && m.stage.stop != .makeDefault {
                    Button("Start browsing") { browser.finishSetup() }.buttonStyle(.glass).controlSize(.large)
                        .setupButtonPointer()
                }
            }
        }.padding(.leading, 138).padding(.trailing, 24).frame(height: 61)
            .background(Color.clear.contentShape(.rect).gesture(WindowDragGesture()))
            .disabled(m.busy)
    }
}
struct SetupLaunchView: View {
    let m: ArkSetup
    @Environment(\.accessibilityReduceMotion) var reduce
    @State private var shown = false
    @State private var blink = false
    var body: some View {
        ZStack {
            VStack(spacing: 32) {
                SetupArkMark(side: 154, caret: blink ? 0 : 1)
                    .scaleEffect(shown ? 1 : 0.85)
                    .overlay {
                        RoundedRectangle(cornerRadius: 40).stroke(.white.opacity(shown ? 0 : 0.6)).scaleEffect(
                            shown ? 1.65 : 0.9)
                    }
                SetupDisplay("Welcome to Ark", 52)
            }
            .opacity(shown ? 1 : 0)
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    Button("Skip") { m.go(.home) }.buttonStyle(.glass).controlSize(.large)
                        .setupButtonPointer()
                }
            }.padding(26)
        }.contentShape(.rect).onTapGesture { m.go(.home) }
            .task {
                if reduce {
                    m.go(.home)
                    return
                }
                withAnimation(.smooth(duration: 0.85)) { shown = true }
                do {
                    try await Task.sleep(for: .milliseconds(930))
                    for _ in 0..<2 {
                        withAnimation(.easeInOut(duration: 0.12)) { blink = true }
                        try await Task.sleep(for: .milliseconds(165))
                        withAnimation(.easeOut(duration: 0.14)) { blink = false }
                        try await Task.sleep(for: .milliseconds(420))
                    }
                    try await Task.sleep(for: .milliseconds(500))
                    if m.stage == .launch { m.go(.home) }
                } catch {}
            }
    }
}
struct SetupHome: View {
    let m: ArkSetup
    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            SetupArkMark(side: 122).padding(.bottom, 25)
            SetupDisplay("Welcome to Ark", 54)
            Text("Bring your browsing data with you, or start fresh.").font(.system(size: 19))
                .foregroundStyle(.secondary).padding(.top, 6)
            HStack(spacing: 14) {
                SetupAction("Start fresh", primary: false) { m.beginSetup(fresh: true) }
                SetupAction("Move to Ark", "arrow.right") { m.beginSetup() }
            }.padding(.top, 35)
            SetupWatchButton(m: m).padding(.top, 22)
            Spacer()
            Button("Explore setup options ›") { m.go(.overview) }.buttonStyle(.plain).font(
                .system(size: 14, weight: .medium)
            ).setupButtonPointer().padding(.bottom, 38)
        }
    }
}
struct SetupDirectory: View {
    let m: ArkSetup
    @Environment(Browser.self) var browser
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SetupDisplay("All setup options")
            Text("Choose where to begin. You can come back to any step.").font(.system(size: 16))
                .foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible())], spacing: 15) {
                ForEach(WelcomeStop.allCases) { s in
                    Button {
                        m.go(.step(s))
                    } label: {
                        HStack(spacing: 13) {
                            SetupTintTile(s.symbol, s.tint, 42)
                            VStack(alignment: .leading, spacing: 6) {
                                Text(s.name).font(.system(size: 16, weight: .semibold))
                                Text(s.challenge).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                            Spacer(minLength: 4)
                            if m.showsDone(s) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(.teal)
                            } else if let time = s.time {
                                Text(time).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                            }
                        }.padding(.horizontal, 17).frame(height: 88).paper(19, active: true)
                    }.buttonStyle(.plain).setupButtonPointer()
                }
            }.padding(.vertical, 20)
            HStack {
                Spacer()
                SetupAction("Start browsing", "arrow.right") { browser.finishSetup() }
            }
        }.frame(maxWidth: 825).padding(.horizontal, 32).padding(.bottom, 44)
            .onChange(of: scheme, initial: true) { WelcomeFilm.shared.prepare(for: $1) }
    }
}
struct SetupPanel: View {
    let m: ArkSetup
    @Environment(Browser.self) var browser
    let stop: WelcomeStop
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 15) {
                SetupTintTile(stop.symbol, stop.tint, 57)
                VStack(alignment: .leading, spacing: 2) {
                    SetupDisplay(stop.name, 33)
                    Text(stop.intro).font(.system(size: 15)).foregroundStyle(.secondary).fixedSize(
                        horizontal: false, vertical: true)
                }
                Spacer()
                if m.showsDone(stop) {
                    Label("Done", systemImage: "checkmark.circle.fill").foregroundStyle(.teal).fontWeight(
                        .medium)
                } else if stop == .tour, let time = stop.time {
                    SetupTag(time)
                }
            }
            .padding(.top, 13).padding(.bottom, 6)
            Group {
                switch stop {
                case .spaces: SetupSpaces(m: m)
                case .newTab: SetupLauncher(m: m, commands: false)
                case .commands: SetupLauncher(m: m, commands: true)
                case .importing: EmptyView()
                case .tour:
                    Color.clear.anchorPreference(key: SetupFilmBounds.self, value: .bounds) { $0 }
                case .library:
                    AgentPackPanel(done: m.showsDone(.library)) { m.complete(.library) }.padding(.leading, 20).frame(
                        height: 325
                    ).paper()
                case .agents:
                    HStack(spacing: 0) {
                        SetupSceneImage(name: "ratatouille", width: 226, height: 315).padding(.horizontal, 20)
                        AgentConnectPanel(done: m.showsDone(.agents)) { m.complete(.agents) }
                    }.frame(height: 355).background(Color.hex(0x182931), in: .rect(cornerRadius: 24)).environment(
                        \.colorScheme, .dark)
                case .makeDefault: SetupDefault(m: m)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                SetupAction("Back", primary: false) { m.move(-1) }
                Spacer()
                Text(m.guided ? "Last step" : "\(stop.index+1) of 8").font(
                    .system(size: 13.5, weight: .medium)
                ).foregroundStyle(
                    .secondary
                ).monospacedDigit()
                Spacer()
                SetupAction(stop == .makeDefault ? "Start browsing" : "Next", "arrow.right") {
                    if stop == .makeDefault { browser.finishSetup() } else { m.move(1) }
                }
            }.padding(.vertical, 21)
        }.frame(maxWidth: 805, maxHeight: 665).padding(.horizontal, 40).padding(.bottom, 10)
    }
}

private struct SetupDefault: View {
    let m: ArkSetup
    @State private var isDefault = WelcomePage.isDefaultBrowser
    var body: some View {
        VStack(spacing: 20) {
            SetupArkMark(side: 105)
            SetupDisplay(isDefault ? "Ark is your default browser" : "Open links in Ark", 28)
            if isDefault {
                Label("All set", systemImage: "checkmark.circle.fill").foregroundStyle(.teal)
            } else {
                Text("macOS will ask you to confirm. You can also change this later in Settings.").noteStyle()
                SetupAction("Make Ark my default browser") { WelcomePage.makeDefaultBrowser() }
            }
        }.frame(maxWidth: .infinity).padding(.vertical, 36).paper()
            .onAppear { checkDefault() }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                checkDefault()
            }
    }
    private func checkDefault() {
        isDefault = WelcomePage.isDefaultBrowser
        if isDefault { m.complete(.makeDefault) }
    }
}
