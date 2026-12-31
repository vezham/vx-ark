import VxUI
import SwiftUI
import UIKit
import BrowserCore

@MainActor
enum Motion {
    private static var current: VxMotion { .system() }
    static var reduced: Bool { current.reduced }
    static var spring: Animation { current.spring }
    static var snappy: Animation { current.snappy }
    static var bouncy: Animation { current.bouncy }
    static var collapse: Animation { current.collapse }
    static func spring(initialVelocity: Double) -> Animation { current.spring(initialVelocity: initialVelocity) }
    static func tabPush(forward: Bool?) -> AnyTransition { current.push(forward: forward) }
}

// MARK: - Space switch cascade

/// A tab row or card arriving because the space changed: it slides over from the side the new space
/// sits on, each one a beat after the last. Rows that appear for any other reason, like scrolling
/// into view, just appear.
private struct SpaceCascade: ViewModifier {
    let index: Int
    let distance: CGFloat
    let forward: Bool
    @State private var arrived: Bool

    init(index: Int, distance: CGFloat, spaceSwitch: BrowserState.SpaceSwitch?) {
        self.index = index
        self.distance = distance
        forward = spaceSwitch?.forward ?? true
        let justSwitched = spaceSwitch.map { Date().timeIntervalSince($0.at) < 0.3 } ?? false
        _arrived = State(initialValue: !justSwitched)
    }

    func body(content: Content) -> some View {
        content
            .offset(x: arrived || Motion.reduced ? 0 : (forward ? distance : -distance))
            .opacity(arrived ? 1 : 0)
            .onAppear {
                guard !arrived else { return }
                withAnimation(Motion.spring.delay(Double(min(index, 8)) * 0.04)) { arrived = true }
            }
    }
}

/// The outgoing list leaves toward the side away from the new space.
extension AnyTransition {
    @MainActor static func spaceListChange(forward: Bool) -> AnyTransition {
        guard !Motion.reduced else { return .opacity }
        return .asymmetric(insertion: .identity,
                           removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity))
    }
}

extension View {
    func spaceCascade(index: Int, distance: CGFloat, spaceSwitch: BrowserState.SpaceSwitch?) -> some View {
        modifier(SpaceCascade(index: index, distance: distance, spaceSwitch: spaceSwitch))
    }
}
