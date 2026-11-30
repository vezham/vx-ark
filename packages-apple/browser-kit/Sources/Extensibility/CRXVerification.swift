#if os(macOS)
import Foundation
import CryptoKit
import Security

extension CRX {
    /// Verify the CRX3 publisher proof against the requested Web Store ID
    /// before returning the archive. A transport hash alone does not bind an
    /// extension to its publisher's identity.
    public static func verifiedZip(of data: Data, id: String) throws -> Data {
        let bytes = [UInt8](data)
        guard ChromeWebStore.isExtensionID(id), bytes.count > 12,
              bytes.starts(with: Array("Cr24".utf8)), little32(bytes, 4) == 3 else { throw Failure.notACRX }
        let headerLength = Int(little32(bytes, 8))
        guard headerLength <= 16 * 1_024 * 1_024, headerLength <= bytes.count - 12 else { throw Failure.truncated }
        let headerEnd = 12 + headerLength
        guard headerEnd < bytes.count, let fields = protobuf(Array(bytes[12..<headerEnd])),
              let signed = fields.first(where: { $0.0 == 10_000 })?.1,
              let signedFields = protobuf(signed), let identifier = signedFields.first(where: { $0.0 == 1 })?.1,
              identifier.count == 16, letters(identifier) == id else { throw Failure.invalidSignature }
        let archive = Data(bytes[headerEnd...])
        guard archive.starts(with: [0x50, 0x4b, 0x03, 0x04]) else { throw Failure.notACRX }
        var message = Data("CRX3 SignedData".utf8)
        message.append(0)
        var signedLength = UInt32(signed.count).littleEndian
        message.append(Data(bytes: &signedLength, count: 4))
        message.append(contentsOf: signed)
        message.append(archive)
        let valid = fields.filter { $0.0 == 2 || $0.0 == 3 }.contains { kind, body in
            guard let proof = protobuf(body), let publicKey = proof.first(where: { $0.0 == 1 })?.1,
                  let signature = proof.first(where: { $0.0 == 2 })?.1,
                  letters(Array(SHA256.hash(data: Data(publicKey)).prefix(16))) == id else { return false }
            return verify(key: Data(publicKey), signature: Data(signature), message: message, kind: kind)
        }
        guard valid else { throw Failure.invalidSignature }
        return archive
    }

    private static func little32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
    }

    private static func letters(_ bytes: [UInt8]) -> String {
        String(bytes.flatMap { [$0 >> 4, $0 & 15] }.map { Character(UnicodeScalar(UInt8(97) + $0)) })
    }

    private static func protobuf(_ bytes: [UInt8]) -> [(Int, [UInt8])]? {
        var result: [(Int, [UInt8])] = []
        var index = 0
        func varint() -> Int? {
            var value = 0, shift = 0
            while index < bytes.count && shift <= 56 {
                let byte = Int(bytes[index]); index += 1
                value |= (byte & 0x7f) << shift
                if byte & 0x80 == 0 { return value }
                shift += 7
            }
            return nil
        }
        while index < bytes.count {
            guard let key = varint(), key >> 3 > 0 else { return nil }
            switch key & 7 {
            case 2:
                guard let length = varint(), length >= 0, length <= bytes.count - index else { return nil }
                result.append((key >> 3, Array(bytes[index..<(index + length)])))
                index += length
            case 0: guard varint() != nil else { return nil }
            case 1: guard bytes.count - index >= 8 else { return nil }; index += 8
            case 5: guard bytes.count - index >= 4 else { return nil }; index += 4
            default: return nil
            }
        }
        return result
    }

    private static func verify(key: Data, signature: Data, message: Data, kind: Int) -> Bool {
        // CRX stores SubjectPublicKeyInfo, while SecKeyCreateWithData expects
        // the inner PKCS#1 RSA key. Validate the wrapper before unwrapping it.
        let bytes = [UInt8](key)
        var position = 0
        guard let outer = der(bytes, tag: 0x30, offset: &position), position == bytes.count else { return false }
        position = 0
        guard let algorithm = der(outer, tag: 0x30, offset: &position),
              let bits = der(outer, tag: 0x03, offset: &position), position == outer.count,
              bits.first == 0, bits.count > 1 else { return false }
        var algorithmPosition = 0
        guard let oid = der(algorithm, tag: 0x06, offset: &algorithmPosition) else { return false }
        let keyType: CFString
        let algorithmName: SecKeyAlgorithm
        if kind == 2 {
            guard oid == [0x2a, 0x86, 0x48, 0x86, 0xf7, 0x0d, 0x01, 0x01, 0x01] else { return false }
            if algorithmPosition < algorithm.count {
                guard let parameters = der(algorithm, tag: 0x05, offset: &algorithmPosition), parameters.isEmpty else { return false }
            }
            keyType = kSecAttrKeyTypeRSA
            algorithmName = .rsaSignatureMessagePKCS1v15SHA256
        } else {
            guard oid == [0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01],
                  let curve = der(algorithm, tag: 0x06, offset: &algorithmPosition),
                  curve == [0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07] else { return false }
            keyType = kSecAttrKeyTypeECSECPrimeRandom
            algorithmName = .ecdsaSignatureMessageX962SHA256
        }
        guard algorithmPosition == algorithm.count else { return false }
        let attributes: [CFString: Any] = [kSecAttrKeyType: keyType, kSecAttrKeyClass: kSecAttrKeyClassPublic]
        guard let publicKey = SecKeyCreateWithData(Data(bits.dropFirst()) as CFData, attributes as CFDictionary, nil) else { return false }
        return SecKeyVerifySignature(publicKey, algorithmName,
                                     message as CFData, signature as CFData, nil)
    }

    private static func der(_ bytes: [UInt8], tag: UInt8, offset: inout Int) -> [UInt8]? {
        guard offset < bytes.count, bytes[offset] == tag, bytes.count - offset >= 2 else { return nil }
        offset += 1
        let first = Int(bytes[offset]); offset += 1
        var length = first
        if first & 0x80 != 0 {
            let count = first & 0x7f
            guard count > 0, count <= 4, count <= bytes.count - offset else { return nil }
            length = 0
            for _ in 0..<count { length = (length << 8) | Int(bytes[offset]); offset += 1 }
        }
        guard length <= bytes.count - offset else { return nil }
        let value = Array(bytes[offset..<(offset + length)])
        offset += length
        return value
    }
}
#endif
