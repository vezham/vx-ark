import CloudKit
import Foundation
import Testing
@testable import VxShare

@Test func ownerAccountStates() throws {
    try CloudSnapshots.requireAccount(.available)
    let cases: [(CKAccountStatus, ShareError)] = [
        (.noAccount, .account),
        (.restricted, .accountRestricted),
        (.couldNotDetermine, .accountUnavailable),
        (.temporarilyUnavailable, .accountUnavailable)
    ]
    for (status, expected) in cases {
        do {
            try CloudSnapshots.requireAccount(status)
            Issue.record("Unexpectedly allowed owner access for \(status.rawValue)")
        } catch let error as ShareError {
            #expect(error.localizedDescription == expected.localizedDescription)
        }
    }
}

@Test func roundTrip() throws {
    let link = try SnapshotLink(product: "ark")
    let data = Data("synthetic".utf8)
    let first = try link.seal(data)
    let second = try link.seal(data)
    #expect(first != second)
    let copy = try SnapshotLink(link.url.absoluteString, product: "ark")
    #expect(copy.id == link.id)
    #expect(link.url.absoluteString.utf8.count == 92)
    #expect(link.url.lastPathComponent.count == 22)
    #expect(link.url.fragment?.count == 43)
    #expect(link.id.count == 36)
    #expect(link.reference.compact == link.url.lastPathComponent)
    #expect(try SnapshotLink(reference: copy.reference, key: link.key).url == link.url)
    #expect(try copy.open(first) == data)
    #expect(try copy.open(second) == data)
    #expect(throws: ShareError.self) { try copy.open(Data()) }
    var damaged = first
    damaged[12] ^= 1
    #expect(throws: ShareError.self) { try copy.open(damaged) }
    let swapped = try SnapshotLink(product: "ark")
    let moved = try SnapshotLink(link.url.absoluteString.replacingOccurrences(of: link.url.path, with: swapped.url.path), product: "ark")
    #expect(throws: ShareError.self) { try moved.open(first) }
}

@Test func publicPathAndRecordName() throws {
    let identifier = "ASNFZ4mrze8BI0VniavN7w"
    let fragment = "#" + String(repeating: "A", count: 43)
    let origin = "https://go.vezham.app/"
    for product in ["ark", "notes", "app2"] {
        let value = origin + product + "/" + identifier + fragment
        let parsed = try SnapshotLink(value, product: product)
        #expect(parsed.url.absoluteString == value)
        #expect(parsed.id == product + "-0123456789abcdef0123456789abcdef")
    }
    for path in ["ark-" + identifier, "ark//" + identifier, "ark/" + identifier + "/",
                 "ark/" + identifier.dropLast() + "x", "ark/" + identifier + "?extra=1",
                 "ark/" + identifier.dropLast(), "ark/ark-" + identifier, "ark%2F" + identifier] {
        #expect(throws: ShareError.self) { try SnapshotLink(origin + path + fragment, product: "ark") }
    }
}

@Test func linkBoundaries() throws {
    let link = try SnapshotLink(product: "notes")
    let value = link.url.absoluteString
    #expect(throws: ShareError.self) { try SnapshotLink(value, product: "ark") }
    for invalid in [value + "=", value + "#", value.replacingOccurrences(of: "go.vezham.app", with: "example.org"),
                    value.replacingOccurrences(of: "https:", with: "http:"), String(value.dropLast())] {
        #expect(throws: ShareError.self) { try SnapshotLink(invalid, product: "notes") }
    }
    #expect(throws: ShareError.self) { try link.seal(Data(count: SnapshotLink.maximumBytes + 1)) }
}

@Test func exactByteEncodingAndScope() throws {
    let id = try SnapshotID(product: "ark", compact: "zhXOK5TLTEmjZSTmvmjRRA")
    #expect(id.name == "ark-ce15ce2b94cb4c49a36524e6be68d144")
    let first = OwnerKeychain(container: "iCloud.example", user: "one", receipt: "collection")
    let second = OwnerKeychain(container: "iCloud.example", user: "two", receipt: "collection")
    #expect(first.account(for: id) != second.account(for: id))
    #expect(try first.account(for: id) != first.account(for: SnapshotID(product: "ark")))
    let zero = try SnapshotID(product: "ark", compact: String(repeating: "A", count: 22))
    #expect(zero.name == "ark-" + String(repeating: "0", count: 32))
    let high = try SnapshotID(product: "ark", compact: String(repeating: "_", count: 21) + "w")
    #expect(high.name == "ark-" + String(repeating: "f", count: 32))
    for bad in ["zhXOK5TLTEmjZSTmvmjRRB", "zhXOK5TLTEmjZSTmvmjRRA==",
                "ce15ce2b94cb4c49a36524e6be68d144", "https://go.vezham.app/ark/invalid#key"] {
        #expect(throws: ShareError.self) { try SnapshotID(product: "ark", compact: bad) }
    }
}
