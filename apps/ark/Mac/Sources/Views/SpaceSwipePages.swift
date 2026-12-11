import BrowserCore
import SwiftUI

/// The address bar, footer and webpage stay in place while the two sidebar pages move together.
@MainActor
struct SpaceSwipePages<Content: View>: View {
    @Environment(Browser.self) private var browser
    let swipe: SidebarSpaceSwipe
    @ViewBuilder let content: Content

    var body: some View {
        let active = swipe.source == browser.selectedSpaceID && !Motion.reduced
        ZStack(alignment: .topLeading) {
            content
                .geometryGroup()
                .offset(x: active ? swipe.offset : 0)
            if active, let neighbor = swipe.neighbor {
                SpaceSwipePreview(space: neighbor)
                    .id(neighbor.id)
                    .geometryGroup()
                    .offset(x: CGFloat(swipe.direction) * swipe.width + swipe.offset)
                    .transition(.identity)
            }
        }
        .clipped()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { swipe.width = $0 }
    }
}

@MainActor @Observable
final class SidebarSpaceSwipe {
    var width: CGFloat = 0
    private(set) var source: UUID?
    private(set) var neighbor: Space?
    private(set) var direction = 0
    private(set) var offset: CGFloat = 0
    private var settlement: UUID?
    private var commitOnSettle = false

    func track(_ translation: CGFloat, in browser: Browser) {
        // A second flick may begin before the previous page has come to rest.
        if settlement != nil { finish(in: browser) }
        guard width > 0, !browser.isStandaloneWindow, !browser.isPrivateWindow else { return }
        if source == nil {
            guard browser.shownSpaces.count > 1 else { return }
            source = browser.selectedSpaceID
        }
        guard source == browser.selectedSpaceID else { return }
        update(translation, in: browser)
    }

    private func update(_ translation: CGFloat, in browser: Browser) {
        let step = translation < 0 ? 1 : -1
        if step != direction {
            direction = step
            neighbor = browser.adjacentSpace(step)
        }
        if neighbor != nil {
            offset = min(width, max(-width, translation))
        } else {
            // At either end, pull against increasing resistance.
            let limit = width * 0.12
            offset = translation * limit / (abs(translation) + limit)
        }
    }

    func release(_ translation: CGFloat, velocity: CGFloat, cancelled: Bool, in browser: Browser) {
        guard let source else { return }
        guard settlement == nil, browser.selectedSpaceID == source, width > 0 else { reset(); return }
        update(translation, in: browser)
        let forwardVelocity = -CGFloat(direction) * velocity
        let projected = abs(translation) + min(width / 2, max(-width / 2, forwardVelocity * 0.18))
        commitOnSettle = !cancelled && neighbor != nil && abs(translation) >= 10 && projected >= width / 3
        let end = commitOnSettle ? -CGFloat(direction) * width : 0
        guard !Motion.reduced, abs(offset - end) > 0.5 else { finish(in: browser); return }
        let token = UUID()
        settlement = token
        withAnimation(.smooth(duration: 0.2), completionCriteria: .removed) {
            offset = end
        } completion: { [weak self, weak browser] in
            guard let self, let browser, settlement == token else { return }
            finish(in: browser)
        }
    }

    private func finish(in browser: Browser) {
        let destination = commitOnSettle && source == browser.selectedSpaceID
            && neighbor === browser.adjacentSpace(direction) ? neighbor : nil
        reset()
        if let destination { browser.selectSpace(destination) }
    }

    func reset() {
        settlement = nil
        commitOnSettle = false
        source = nil
        neighbor = nil
        offset = 0
        direction = 0
    }
}
