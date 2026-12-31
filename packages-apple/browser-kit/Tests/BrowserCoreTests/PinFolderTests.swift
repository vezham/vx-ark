import Foundation
import Observation
import Testing
@testable import BrowserCore

struct PinFolderTests {
    @Test @MainActor func layoutIdentitySurvivesNestingAndSplitChanges() {
        let tab = BrowserTab(url: nil, isPinned: true)
        let row = PinFolderSidebarRow.tab(tab, depth: 1, paneCount: 2)
        #expect(row.layoutID == .tab(tab.id))
        #expect(row.layoutID == PinFolderSidebarRow.tab(tab, depth: 2, paneCount: 1).layoutID)
        #expect(row.layoutID != .folder(tab.id))
        #expect(row.layoutID != .gap)
    }

    @Test @MainActor func cachedRootPinsNotifyOnInPlaceMovesAndReplacement() async throws {
        let a = BrowserTab(url: nil, isPinned: true)
        let b = BrowserTab(url: nil, isPinned: true)
        let space = Space(name: "Work", pinned: [a, b])
        let folder = try #require(space.addPinFolder(named: "Reading"))
        #expect(space.rootPins.map(\.id) == [a.id, b.id])
        await confirmation("Folder membership changed") { changed in
            _ = withObservationTracking { space.rootPins } onChange: { changed() }
            space.setPinFolder(folder.id, for: a)
        }
        #expect(space.rootPins.map(\.id) == [b.id])
        #expect(space.pinnedTabs(inFolder: folder.id).map(\.id) == [a.id])
        let replacement = BrowserTab(a.record)
        await confirmation("Pin replaced") { changed in
            _ = withObservationTracking { space.pinnedTabs(inFolder: folder.id) } onChange: { changed() }
            space.pinned[0] = replacement
        }
        #expect(space.pinnedTabs(inFolder: folder.id).first === replacement)
        space.setPinFolder(nil, for: replacement)
        #expect(space.rootPins.map(\.id) == [a.id, b.id])
    }

    @Test @MainActor func cachedPinRowsFollowReorderFolderDeletionAndRestore() throws {
        let a = BrowserTab(url: nil, isPinned: true)
        let b = BrowserTab(url: nil, isPinned: true)
        let space = Space(name: "Work", pinned: [a, b])
        let parent = try #require(space.addPinFolder(named: "Reading"))
        let child = try #require(space.addPinFolder(named: "Later", inside: parent.id))
        space.setPinFolder(child.id, for: a)
        space.setPinFolder(child.id, for: b)
        func visiblePins() -> [UUID] {
            space.sidebarFolderRows(includeArticles: false) { _ in [] }.compactMap {
                if case .tab(let tab, _, _) = $0 { return tab.id }
                return nil
            }
        }
        #expect(visiblePins() == [a.id, b.id])
        #expect(space.movePinnedTab(b.id, into: child.id, relativeTo: a.id))
        #expect(visiblePins() == [b.id, a.id])
        space.removePinFolder(child.id)
        #expect(visiblePins() == [b.id, a.id])
        #expect(space.rootPins.isEmpty)
        space.restorePinFolders([])
        #expect(space.rootPins.map(\.id) == [b.id, a.id])
        #expect(visiblePins().isEmpty)
    }

    @Test @MainActor func nestedFoldersRoundTripAndRemovalPreservesPins() throws {
        let first = BrowserTab(url: nil, title: "First", isPinned: true)
        let second = BrowserTab(url: nil, title: "Second", isPinned: true)
        let space = Space(name: "Work", pinned: [first, second])
        let parent = try #require(space.addPinFolder(named: " Research "))
        let child = try #require(space.addPinFolder(named: "References", inside: parent.id))
        space.setPinFolder(child.id, for: first)
        space.togglePinFolder(parent.id)
        #expect(space.rootPins.map(\.id) == [second.id])

        let data = try JSONEncoder().encode(space.record)
        let restored = Space(try JSONDecoder().decode(SpaceRecord.self, from: data))
        #expect(restored.pinFolders == space.pinFolders)
        #expect(restored.pinned.map(\.id) == [first.id, second.id])
        #expect(restored.pinned.first?.pinFolderID == child.id)
        restored.removePinFolder(parent.id)
        #expect(restored.pinFolders.first?.parentID == nil)
        restored.removePinFolder(child.id)
        #expect(restored.rootPins.map(\.id) == [first.id, second.id])
    }

    @Test @MainActor func collapsedFolderShowsOnlyItsReturnedDescendant() throws {
        let first = BrowserTab(url: nil, isPinned: true)
        let second = BrowserTab(url: nil, isPinned: true)
        let space = Space(name: "Work", pinned: [first, second])
        let outer = try #require(space.addPinFolder(named: "Work"))
        let inner = try #require(space.addPinFolder(named: "Notes", inside: outer.id))
        space.setPinFolder(inner.id, for: first)
        space.setPinFolder(outer.id, for: second)
        space.togglePinFolder(outer.id)
        func tabs(_ returned: [UUID: Set<UUID>]) -> [UUID] {
            space.sidebarFolderRows(includeArticles: true, revealedTabs: returned) { _ in [] }.compactMap {
                if case .tab(let tab, _, _) = $0 { return tab.id }
                return nil
            }
        }
        #expect(tabs([:]).isEmpty)
        #expect(tabs([outer.id: [first.id]]) == [first.id])
        #expect(tabs([outer.id: [second.id]]) == [second.id])
        space.setPinFolder(nil, for: first)
        #expect(tabs([outer.id: [first.id]]).isEmpty)
        space.togglePinFolder(outer.id)
        #expect(tabs([outer.id: [first.id]]) == [second.id])
    }

    @Test @MainActor func collapsedFolderKeepsReturnedPinAndGroupsBothSplitPanes() throws {
        let birch = BrowserTab(url: nil, title: "Birch", isPinned: true)
        let amber = BrowserTab(url: nil, title: "Amber", isPinned: true)
        let indigo = BrowserTab(url: nil, title: "Indigo", isPinned: true)
        let other = BrowserTab(url: nil, title: "Other", isPinned: true)
        let space = Space(name: "Work", pinned: [birch, amber, indigo, other])
        let parent = try #require(space.addPinFolder(named: "Notes"))
        let child = try #require(space.addPinFolder(named: "Branch", inside: parent.id))
        for tab in space.pinned { space.setPinFolder(child.id, for: tab) }
        space.togglePinFolder(child.id)
        space.togglePinFolder(parent.id)

        func checkRows(under folder: PinFolder, depth: Int, returned: Set<UUID>) {
            let rows = space.sidebarFolderRows(includeArticles: false, revealedTabs: [folder.id: returned]) { pins in
                pins.contains { $0.id == amber.id } ? [[amber, indigo]] : []
            }
            let visible = rows.compactMap { row -> String? in
                guard case let .tab(tab, depth, count) = row else { return nil }
                return "\(tab.displayTitle) \(depth) \(count)"
            }
            #expect(visible == ["Birch \(depth) 1", "Amber \(depth) 2"])
        }
        checkRows(under: parent, depth: 1, returned: [birch.id, indigo.id])
        space.togglePinFolder(parent.id)
        checkRows(under: child, depth: 2, returned: [birch.id, amber.id, indigo.id])
    }

    @Test @MainActor func repairsCyclicParentsAndMissingMembership() throws {
        let tab = BrowserTab(url: nil, isPinned: true)
        let space = Space(name: "Work", pinned: [tab])
        let first = UUID()
        let second = UUID()
        var record = space.record
        record.pinFolders = [PinFolder(id: first, name: "First", parentID: second),
                             PinFolder(id: second, name: "Second", parentID: first)]
        record.pinned[0].pinFolderID = UUID()
        let restored = Space(record)
        #expect(restored.pinFolders.allSatisfy { $0.parentID == nil })
        #expect(restored.rootPins.first?.id == tab.id)
    }

    @Test @MainActor func movesFoldersAmongSiblingsAndIntoFoldersWithoutCyclesOrExcessDepth() throws {
        let space = Space(name: "Work")
        let first = try #require(space.addPinFolder(named: "First"))
        let second = try #require(space.addPinFolder(named: "Second"))
        let third = try #require(space.addPinFolder(named: "Third"))
        let child = try #require(space.addPinFolder(named: "Child", inside: first.id))
        let grandchild = try #require(space.addPinFolder(named: "Grandchild", inside: child.id))

        #expect(space.movePinFolder(third.id, into: nil, before: first.id))
        #expect(space.pinFolders.filter { $0.parentID == nil }.map(\.name) == ["Third", "First", "Second"])
        #expect(space.movePinFolder(second.id, into: first.id))
        #expect(space.pinFolders.first { $0.id == second.id }?.parentID == first.id)
        #expect(space.movePinFolder(second.id, into: first.id, before: child.id))
        #expect(space.pinFolders.filter { $0.parentID == first.id }.map(\.name) == ["Second", "Child"])
        #expect(!space.movePinFolder(first.id, into: child.id))
        #expect(space.movePinFolder(third.id, into: grandchild.id))
        #expect(!space.movePinFolder(second.id, into: third.id))
        #expect(space.addPinFolder(named: "Too deep", inside: third.id) == nil)
        let restored = Space(space.record)
        #expect(restored.pinFolders.first { $0.id == third.id }?.parentID == grandchild.id)
        #expect(!space.movePinFolder(child.id, into: second.id, before: third.id))
    }

    @Test @MainActor func draggedFoldersReorderAboveAndBelowOrNestInTheMiddle() throws {
        let space = Space(name: "Work")
        let first = try #require(space.addPinFolder(named: "First"))
        let second = try #require(space.addPinFolder(named: "Second"))
        let third = try #require(space.addPinFolder(named: "Third"))

        #expect(space.movePinFolder(third.id, relativeTo: first.id, verticalFraction: 0.1))
        #expect(space.pinFolders.filter { $0.parentID == nil }.map(\.name) == ["Third", "First", "Second"])
        #expect(space.movePinFolder(second.id, relativeTo: first.id, verticalFraction: 0.5))
        #expect(space.pinFolders.first { $0.id == second.id }?.parentID == first.id)
        #expect(space.movePinFolder(second.id, relativeTo: first.id, verticalFraction: 0.9))
        #expect(space.pinFolders.filter { $0.parentID == nil }.map(\.name) == ["Third", "First", "Second"])
    }

    @Test @MainActor func nestedDragOutPreservesSubtreeOrderAndCollapsedStateThroughRestore() throws {
        let pin = BrowserTab(url: nil, title: "Nested pin", isPinned: true)
        let space = Space(name: "QA", pinned: [pin])
        let parent = try #require(space.addPinFolder(named: "Parent"))
        let group = try #require(space.addPinFolder(named: "Group"))
        let leaf = try #require(space.addPinFolder(named: "Leaf", inside: group.id))
        let last = try #require(space.addPinFolder(named: "Last"))
        _ = try #require(space.addPinFolder(named: "Last child", inside: last.id))
        space.setPinFolder(leaf.id, for: pin)
        if !parent.isCollapsed { space.togglePinFolder(parent.id) }

        #expect(space.movePinFolder(group.id, relativeTo: parent.id, verticalFraction: 0.5))
        #expect(space.pinFolders.first { $0.id == parent.id }?.isCollapsed == true)
        let nested = space.pinFolders
        #expect(!space.movePinFolder(parent.id, relativeTo: leaf.id, verticalFraction: 0.5))
        // The two-level subtree would place Last child at level five.
        #expect(!space.movePinFolder(last.id, relativeTo: leaf.id, verticalFraction: 0.5))
        #expect(space.pinFolders == nested)
        // Drop into the outer gutter beside the ancestor, keeping the leaf with its group.
        #expect(space.movePinFolder(group.id, relativeTo: parent.id, verticalFraction: 1))
        #expect(space.pinFolders.filter { $0.parentID == nil }.map(\.id) == [parent.id, group.id, last.id])
        #expect(space.pinFolders.first { $0.id == leaf.id }?.parentID == group.id)
        #expect(space.movePinFolder(group.id, relativeTo: parent.id, verticalFraction: 0.1))
        #expect(PinFolderDragItem.moveToRoot(PinFolderDragItem.folder(leaf.id), in: space))
        let restored = Space(try JSONDecoder().decode(SpaceRecord.self, from: JSONEncoder().encode(space.record)))
        #expect(restored.pinFolders.filter { $0.parentID == nil }.map(\.id) == [group.id, parent.id, last.id, leaf.id])
        #expect(restored.pinned.first?.pinFolderID == leaf.id)
    }

    @Test @MainActor func draggedPinsReorderWithinAndAcrossFolders() throws {
        let first = BrowserTab(url: nil, title: "First", isPinned: true)
        let second = BrowserTab(url: nil, title: "Second", isPinned: true)
        let third = BrowserTab(url: nil, title: "Third", isPinned: true)
        let space = Space(name: "Work", pinned: [first, second, third])
        let folder = try #require(space.addPinFolder(named: "Reading"))
        space.setPinFolder(folder.id, for: first)
        space.setPinFolder(folder.id, for: second)

        #expect(space.movePinnedTab(first.id, into: folder.id, relativeTo: second.id, after: true))
        #expect(space.pinned.filter { $0.pinFolderID == folder.id }.map(\.id) == [second.id, first.id])

        #expect(space.movePinnedTab(third.id, into: folder.id, relativeTo: first.id))
        #expect(space.pinned.filter { $0.pinFolderID == folder.id }.map(\.id) == [second.id, third.id, first.id])
        #expect(space.movePinnedTab(third.id, into: nil))
        #expect(space.rootPins.map(\.id) == [third.id])
        #expect(space.pinned.filter { $0.pinFolderID == folder.id }.map(\.id) == [second.id, first.id])
    }

    @Test @MainActor func movesSeveralPinsInSidebarOrderAndRestoresTheirOrganization() throws {
        let first = BrowserTab(url: nil, title: "First", isPinned: true)
        let second = BrowserTab(url: nil, title: "Second", isPinned: true)
        let third = BrowserTab(url: nil, title: "Third", isPinned: true)
        let fourth = BrowserTab(url: nil, title: "Fourth", isPinned: true)
        let space = Space(name: "Work", pinned: [first, second, third, fourth])
        let reading = try #require(space.addPinFolder(named: "Reading"))
        let later = try #require(space.addPinFolder(named: "Later"))
        space.setPinFolder(reading.id, for: first)
        space.setPinFolder(later.id, for: second)
        let beforeTabs = space.pinned
        let beforeFolders = space.pinFolders
        var beforeFoldersByTab: [UUID: UUID?] = [:]
        for tab in beforeTabs { beforeFoldersByTab.updateValue(tab.pinFolderID, forKey: tab.id) }

        #expect(space.movePinnedTabs([first.id, third.id], into: later.id)?.map(\.id) == [first.id, third.id])
        #expect(space.pinned.map(\.id) == [second.id, first.id, third.id, fourth.id])
        #expect(space.pinned.filter { $0.pinFolderID == later.id }.map(\.id) == [second.id, first.id, third.id])

        #expect(space.restorePinnedOrganization(beforeTabs, folders: beforeFolders, folderIDs: beforeFoldersByTab))
        #expect(space.pinned.map(\.id) == [first.id, second.id, third.id, fourth.id])
        #expect(space.pinned.map(\.pinFolderID) == [reading.id, later.id, nil, nil])
        #expect(space.pinFolders == beforeFolders)
    }

    @Test @MainActor func portableLinksRecreateFoldersWithFreshIDs() throws {
        let url = try #require(URL(string: "https://example.com/reference"))
        let tab = BrowserTab(url: url, isPinned: true)
        let original = Space(name: "Work", pinned: [tab])
        let parent = try #require(original.addPinFolder(named: "Work"))
        let folder = try #require(original.addPinFolder(named: "Reference", inside: parent.id))
        original.setPinFolder(folder.id, for: tab)
        let archive = try #require(SpaceLinkArchive(space: original))
        let restored = try SpaceLinkArchive(data: archive.encoded()).makeSpace(colorIndex: 0)
        let newFolder = try #require(restored.pinFolders.first { $0.name == folder.name })
        #expect(newFolder.id != folder.id)
        #expect(restored.pinFolderName(newFolder) == "Work / Reference")
        #expect(restored.pinned.first?.pinFolderID == newFolder.id)
    }

    @Test @MainActor func legacySpacesDecodeAndPrivateSpacesRejectFolders() throws {
        let original = Space(name: "Personal", pinned: [BrowserTab(url: nil, isPinned: true)])
        let data = try JSONEncoder().encode(original.record)
        let restored = Space(try JSONDecoder().decode(SpaceRecord.self, from: data))
        #expect(restored.pinFolders.isEmpty)
        #expect(restored.rootPins.map(\.id) == original.pinned.map(\.id))
        #expect(Space(name: "Private", isPrivate: true).addPinFolder(named: "Private") == nil)
    }
}
