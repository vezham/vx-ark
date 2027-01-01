import VxOnboarding
import SwiftUI
import VxVideoPlayer

struct SetupSpaces: View {
    @Bindable var m: ArkSetup
    @Environment(\.accessibilityReduceMotion) var reduce
    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 12) {
                ForEach(setupGroups.indices, id: \.self) { i in
                    Button {
                        m.selectSpace(i)
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: setupGroupSymbols[i]).foregroundStyle(setupGroupColors[i])
                            Text(setupGroups[i]).fontWeight(.medium)
                            Spacer()
                            Text("⌃\(i+1)").foregroundStyle(.secondary)
                        }.font(.system(size: 15)).padding(15)
                            .background(
                                setupGroupColors[i].opacity(i == m.space ? 0.16 : 0.025), in: .rect(cornerRadius: 14)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14).strokeBorder(
                                    setupGroupColors[i].opacity(i == m.space ? 0.65 : 0.12), lineWidth: 1.3))
                    }.buttonStyle(.plain).setupButtonPointer().accessibilityAddTraits(m.space == i ? .isSelected : [])
                }
            }
            HStack(spacing: 21) {
                VStack(spacing: 16) {
                    SetupTintTile(setupGroupSymbols[m.space], setupGroupColors[m.space], 80)
                    Text(setupGroups[m.space]).font(.system(size: 21, weight: .semibold))
                }.frame(width: 190, height: 212)
                    .background(setupGroupColors[m.space].opacity(0.13).gradient, in: .rect(cornerRadius: 21))
                VStack(spacing: 9) {
                    ForEach(setupSampleTabs.filter { $0.space == setupGroups[m.space] }) { tab in
                        SetupRowButton({
                            m.go(.step(.newTab))
                            m.pickTab(tab)
                        }) {
                            HStack(spacing: 12) {
                                Image(systemName: tab.symbol).frame(width: 28).foregroundStyle(
                                    setupGroupColors[m.space])
                                Text(tab.title).font(.system(size: 16, weight: .medium))
                                Spacer()
                                Image(
                                    systemName: tab.id == setupSampleTabs[m.space * 3].id
                                        ? "pin.fill" : "arrow.up.right"
                                ).foregroundStyle(.secondary)
                            }.padding(.horizontal, 15).frame(height: 59).soft()
                        }
                    }
                }
            }.id(m.space).transition(.opacity).padding(21).paper()
            Text("Switch with the buttons above, or swipe across this panel.").noteStyle()
        }.gesture(
            DragGesture(minimumDistance: 45).onEnded { value in
                if abs(value.translation.width) > abs(value.translation.height) {
                    m.selectSpace((m.space + (value.translation.width < 0 ? 1 : 2)) % 3)
                }
            }
        )
        .animation(reduce ? nil : .smooth(duration: 0.23), value: m.space)
    }
}
struct SetupLauncher: View {
    @Bindable var m: ArkSetup
    let commands: Bool
    @FocusState var focused: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            if commands, let i = m.tool {
                SetupToolDetail(m: m, i: i)
            } else if !commands, let tab = m.selectedTab {
                HStack {
                    SetupTintTile(tab.symbol, setupGroupColors[m.space], 48)
                    Text(tab.title).font(.title2.weight(.semibold))
                    Spacer()
                    SetupTag(tab.space)
                }
                if tab.title.contains("Paris") {
                    GeometryReader { geo in
                        SetupSceneImage(
                            name: tab.space == "Travel" ? "paris" : "ratatouille", width: geo.size.width,
                            height: geo.size.height)
                    }.frame(height: 198)
                } else {
                    Label("Switched to this sample tab.", systemImage: "checkmark.circle").font(.title3)
                        .frame(maxWidth: .infinity, minHeight: 115).soft()
                }
                HStack {
                    SetupAction("Back to search", primary: false) {
                        m.selectedTab = nil
                        m.query = ""
                    }
                    Spacer()
                    if tab.title.contains("Ratatouille") {
                        SetupAction("Try an agent", "arrow.right") { m.go(.step(.agents)) }
                    }
                }
            } else {
                HStack(spacing: 12) {
                    Image(systemName: commands ? "command" : "magnifyingglass").foregroundStyle(.secondary)
                    TextField(
                        commands ? "Find a command" : "Search sample tabs",
                        text: commands ? $m.command : $m.query
                    )
                    .textFieldStyle(.plain).focused($focused)
                    .task(id: m.focusRequest) {
                        // The old panel still owns the first responder when the transition starts.
                        await Task.yield()
                        guard !Task.isCancelled else { return }
                        focused = true
                    }
                    .onSubmit {
                        if commands, let i = m.matches.first {
                            m.launchTool(i)
                        } else if !commands, let row = m.tabs.first {
                            m.pickTab(row)
                        }
                    }
                    SetupTag(commands ? "⌘K" : "⌘T")
                }.font(.system(size: 21)).padding(16).soft()
                if commands {
                    if m.matches.isEmpty { Text("No matching plugin").noteStyle().padding() }
                    ForEach(m.matches, id: \.self) { i in
                        SetupRowButton({ m.launchTool(i) }) {
                            HStack(spacing: 13) {
                                SetupTintTile(
                                    ["dot.radiowaves.left.and.right", "text.bubble.fill", "cursorarrow.rays"][i],
                                    [.blue, .orange, .teal][i], 39)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(m.commands[i]).font(.system(size: 16, weight: .semibold))
                                    Text(
                                        [
                                            "Find local development servers", "Leave a note on this page",
                                            "See connected agents",
                                        ][i]
                                    ).noteStyle()
                                }
                                Spacer()
                                Image(systemName: m.matches.first == i ? "return" : "chevron.right")
                                    .foregroundStyle(.secondary)
                            }.padding(.horizontal, 12).frame(height: 57)
                        }
                    }
                } else {
                    Text("Open tabs").font(.headline).foregroundStyle(.secondary)
                    if m.tabs.isEmpty {
                        Text("No matching tabs. Try “Paris” or “notes”.").noteStyle().padding()
                    }
                    ForEach(Array(m.tabs.prefix(4))) { row in
                        SetupRowButton({ m.pickTab(row) }) {
                            HStack(spacing: 14) {
                                Image(systemName: row.symbol).foregroundStyle(.teal).frame(width: 24)
                                Text(row.title).font(.system(size: 16, weight: .medium))
                                Spacer()
                                Text(row.space).foregroundStyle(.secondary)
                                Image(systemName: m.tabs.first?.id == row.id ? "return" : "arrow.up.right")
                                    .foregroundStyle(.secondary)
                            }.padding(.horizontal, 14).frame(height: 42)
                                .background(
                                    .teal.opacity(row.id == m.tabs.first?.id ? 0.09 : 0), in: .rect(cornerRadius: 12))
                        }
                    }
                    HStack {
                        Text("Try").foregroundStyle(.secondary)
                        ForEach(["Paris", "notes", "Travel"], id: \.self) { q in
                            Button(q) {
                                m.query = q
                                focused = true
                            }.buttonStyle(.glass).setupButtonPointer()
                        }
                    }
                }
            }
        }.padding(24).paper()
    }
}
struct SetupToolDetail: View {
    @Bindable var m: ArkSetup
    let i: Int
    var body: some View {
        HStack {
            Text(m.commands[i]).font(.title2.weight(.semibold))
            Spacer()
            Button("All commands") { m.tool = nil }.buttonStyle(.glass).setupButtonPointer()
        }
        Divider()
        if i == 0 {
            ForEach(0..<2, id: \.self) { idx in
                HStack(spacing: 12) {
                    Circle().fill(idx == 0 ? Color.green : Color.secondary).frame(width: 10, height: 10)
                    Text(idx == 0 ? "Paris guide" : "Studio notes").font(.system(size: 16, weight: .medium))
                    Spacer()
                    Text(idx == 0 ? "localhost:4100" : "localhost:4200").monospaced().foregroundStyle(
                        .secondary)
                }.padding().soft()
            }
            Text("Sample servers. No ports are scanned.").noteStyle()
        } else if i == 1 {
            TextField("Leave a note on this sample page", text: $m.note, axis: .vertical).lineLimit(3...5)
                .textFieldStyle(.plain).padding().soft()
            Text("This practice note stays in setup.").noteStyle()
        } else {
            Label("Try an agent on La Ratatouille.", systemImage: "person.crop.circle").padding()
            SetupAction("Try the dinner demo", "arrow.right") { m.go(.step(.agents)) }
        }
    }
}
