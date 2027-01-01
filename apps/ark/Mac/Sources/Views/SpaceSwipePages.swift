import BrowserCore
import VxWorkspace

extension Browser: WorkspaceSpaceNavigation {
    typealias Item = Space
    var canSwipeSpaces: Bool { !isPrivateWindow && !isStandaloneWindow && shownSpaces.count > 1 }
    var reduceSpaceMotion: Bool { Motion.reduced }
}
