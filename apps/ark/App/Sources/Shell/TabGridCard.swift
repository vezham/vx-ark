import SwiftUI
import BrowserCore

/// Where each card's picture is, in window coordinates (the flying picture's). A plain reference,
/// because it changes on every frame of a scroll and only a take-off reads it.
@MainActor final class CardFrames {
    var byTab: [UUID: CGRect] = [:]
}

/// One card: the page picture with a close button, and the title underneath.
struct TabGridCard: View {
    @Environment(BrowserState.self) private var browser
    @AppStorage(BrowserState.dimSleepingTabsPreference) private var dimSleepingTabs = false
    let tab: BrowserTab
    let selected: Bool
    let aspect: CGFloat
    /// The hero is standing in for this card's picture.
    let hidden: Bool
    let frames: CardFrames
    var onOpen: () -> Void
    var onCloseTapped: () -> Void
    var onSwipedAway: () -> Void
    @State private var dragX: CGFloat = 0
    @State private var horizontalDrag: Bool?
    @State private var isPastCloseLine = false

    static let cornerRadius: CGFloat = 14

    /// How far left a slow swipe has to go before letting go closes the tab.
    private let closeLine: CGFloat = 90

    var body: some View {
        VStack(spacing: 6) {
            // The clear shape alone sets the card's size, so the picture can't push it wider.
            Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                frames.byTab[tab.id] = $0
            }
            .overlay {
                if !hidden { TabThumbnail(tab: tab, image: browser.thumbnails[tab.id], cornerRadius: Self.cornerRadius) }
            }
            .overlay {
                RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                    .strokeBorder(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator),
                                  lineWidth: selected ? 2.5 : 0.5)
                    .opacity(hidden ? 0 : 1)
            }
            .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
            HStack(spacing: 6) {
                if let url = tab.url { FaviconView(url: url, size: 14) }
                VStack(alignment: .leading, spacing: 0) {
                    Text(tab.displayTitle).font(.caption).lineLimit(1)
                    if let group = tab.todayGroup {
                        TodayGroupLabel(group: group)
                    }
                }
            }
            .opacity(dimSleepingTabs && !selected && !tab.hasLiveMobilePage && tab.url != nil ? 0.5 : 1)
            .padding(.horizontal, 4)
        }
        .offset(x: dragX)
        .opacity(1 - min(0.6, abs(dragX) / 300))
        .contentShape(.rect)
        .simultaneousGesture(
            DragGesture(minimumDistance: 12, coordinateSpace: .global)
                .onChanged { drag in
                    if horizontalDrag == nil {
                        horizontalDrag = abs(drag.translation.width) > 2 * abs(drag.translation.height)
                    }
                    if horizontalDrag == true { dragged(drag.translation.width) }
                }
                .onEnded { drag in
                    let horizontal = horizontalDrag == true
                    horizontalDrag = nil
                    if horizontal { released(dx: drag.translation.width, velocity: drag.velocity.width) }
                }
                .exclusively(before: TapGesture().onEnded { onOpen() })
        )
        .overlay(alignment: .topTrailing) {
            Button("Close", systemImage: "xmark", action: onCloseTapped)
                .labelStyle(.iconOnly)
                .font(.caption.weight(.bold))
                .frame(width: 26, height: 26)
                .background(.ultraThinMaterial, in: .circle)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
                .buttonStyle(.plain)
                .opacity(hidden ? 0 : 1)
                .offset(x: dragX)
        }
        .transition(.asymmetric(insertion: .opacity, removal: .move(edge: .leading).combined(with: .opacity)))
        .sensoryFeedback(.selection, trigger: isPastCloseLine)
        .contextMenu { TabMenu(tab: tab) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(tab.todayGroup.map { "\(tab.displayTitle), group \($0.name)" } ?? tab.displayTitle)
        .accessibilityIdentifier("tabCard")
        .accessibilityValue(selected ? "Current tab" : "")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onOpen() }
        .accessibilityAction(named: "Close Tab") { onSwipedAway() }
    }

    /// Follows the finger to the left, and resists to the right, where nothing happens.
    private func dragged(_ dx: CGFloat) {
        dragX = dx < 0 ? dx : dx * 0.15
        isPastCloseLine = dx < -closeLine
    }

    /// A slow swipe closes past the line. A flick closes sooner, but only if it travelled.
    private func released(dx: CGFloat, velocity: CGFloat) {
        isPastCloseLine = false
        if dx < -closeLine || (dx < -36 && velocity < -700) {
            onSwipedAway()
        } else {
            withAnimation(Motion.bouncy) { dragX = 0 }
        }
    }
}

/// A tab's page picture, or its icon on a plain card when there isn't one yet.
struct TabThumbnail: View {
    let tab: BrowserTab
    let image: UIImage?
    var cornerRadius: CGFloat

    var body: some View {
        Group {
            if let image {
                // In an overlay, because a scaled-to-fill image reports its overflowing size.
                Color.clear.overlay(alignment: .top) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        // The picture is of the whole page, status bar area included. Full size
                        // (the gallery's flying picture at either end), the thumbnail touches the
                        // top of the screen and SwiftUI would push the image below the status
                        // bar, so it landed lower than the live page and snapped up.
                        .ignoresSafeArea(.container, edges: .vertical)
                }
            } else {
                ZStack {
                    Color(.secondarySystemGroupedBackground)
                    if let url = tab.url { FaviconView(url: url, size: 40) }
                    else { Image(systemName: "plus.square.on.square").font(.largeTitle).foregroundStyle(.tertiary) }
                }
            }
        }
        .clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
    }
}
