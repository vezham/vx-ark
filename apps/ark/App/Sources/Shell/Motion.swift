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

extension View {
    func spaceCascade(index: Int, distance: CGFloat, spaceSwitch: BrowserState.SpaceSwitch?) -> some View {
        vxCascade(index: index, distance: distance, forward: spaceSwitch?.forward, switchedAt: spaceSwitch?.at)
    }
}
