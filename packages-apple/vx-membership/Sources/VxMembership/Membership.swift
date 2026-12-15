import CloudKit
import Foundation

/// Store the printed day in UTC so travelling doesn't change the date on the card.
struct Membership: Codable, Equatable {
    var issuedDay: Date
    var name: String?
    var nameChanged: Date?
    var design: Int
    var designChanged: Date?

    init(issued: Date, design: Int = 0, timeZone: TimeZone = .current) {
        issuedDay = Self.calendar(.gmt).date(from: Self.calendar(timeZone)
            .dateComponents([.year, .month, .day], from: issued))!
        self.design = design
    }

    private static func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    var issued: Date {
        Self.calendar(.current).date(from: Self.calendar(.gmt)
            .dateComponents([.year, .month, .day], from: issuedDay)) ?? issuedDay
    }

    // A design change must not undo a rename on another device. A fresh install
    // contributes its issue date, but its defaults never overwrite an existing choice.
    func merged(with remote: Self) -> Self {
        var result = remote
        result.issuedDay = min(issuedDay, remote.issuedDay)
        if let nameChanged, nameChanged > (remote.nameChanged ?? .distantPast) {
            result.name = name
            result.nameChanged = nameChanged
        }
        if let designChanged, designChanged > (remote.designChanged ?? .distantPast) {
            result.design = design
            result.designChanged = designChanged
        }
        return result
    }

    static let recordType = "VxMembershipCard"

    static func read(_ record: CKRecord) throws -> Self {
        guard record.recordType == recordType, let bytes = record.encryptedValues["card"] as? Data else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return try JSONDecoder().decode(Self.self, from: bytes)
    }

    func write(to record: CKRecord) throws {
        record.encryptedValues["card"] = try JSONEncoder().encode(self) as NSData
    }
}
