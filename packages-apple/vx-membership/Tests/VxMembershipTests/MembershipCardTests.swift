import Foundation
import ImageIO
import Testing
@testable import VxMembership

@MainActor
@Test func issueDateSurvivesRelaunchAndStaysLocalToTheCard() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let first = Date(timeIntervalSince1970: 1_600_000_000)
    defaults.set(first, forKey: "one.issued")
    #expect(VxMembershipCard.issueDate(key: "one.issued", directory: nil, defaults: defaults) == first)
    let second = VxMembershipCard.issueDate(key: "two.issued", directory: nil, defaults: defaults)
    #expect(second > first)
    #expect(VxMembershipCard.issueDate(key: "two.issued", directory: nil, defaults: defaults) == second)
}

@MainActor
@Test func exportsBothFacesWithAnniversaryStamps() throws {
    let key = UUID().uuidString
    defer { UserDefaults.standard.removeObject(forKey: "\(key).issued") }
    let card = VxMembershipCard(appName: "Notes", memberName: "Test Member", stampCode: "NTS", storageKey: key)
    for years in [0, 5, 17] {
        let front = try #require(card.pngData(years: years, back: false, appearance: .light))
        let back = try #require(card.pngData(years: years, back: true, appearance: .light))
        #expect(front != back)
        for data in [front, back] {
            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            #expect(CGImageSourceGetType(source) as String? == "public.png")
            let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
            #expect(image.width == 654)
            #expect(image.height == 981)
        }
    }
}
