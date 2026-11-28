import Foundation
import Testing
@testable import NFC

@Suite("Tag UIDs match the stations")
struct TagUIDTests {
    /// A 7-byte NTAG213 UID as Core NFC reports it (`NFCMiFareTag.identifier`).
    @Test func ntag213Identifier() {
        let identifier = Data([0x04, 0xA1, 0xB2, 0xC3, 0xD4, 0xE5, 0xF6])
        #expect(TagUID.format(identifier) == "04A1B2C3D4E5F6")
    }

    @Test func lowercaseBytesBecomeUppercase() {
        #expect(TagUID.format(Data([0x0a, 0xbc, 0xde, 0xf0])) == "0ABCDEF0")
    }

    @Test(arguments: [
        ("04:a1:b2:c3:d4:e5:f6", "04A1B2C3D4E5F6"),  // server test_uid_normalized
        ("04-A1-B2-C3-D4-E5-F6", "04A1B2C3D4E5F6"),
        ("99 aa bb cc", "99AABBCC"),
        ("0102030405060708090A", "0102030405060708090A"),
    ])
    func normalize(raw: String, expected: String) {
        #expect(TagUID.normalize(raw) == expected)
    }

    @Test(arguments: ["", "zz", "123", "0102030405", "04A1B2C3D4E5F6AA", "GG112233"])
    func rejectsInvalid(raw: String) {
        #expect(TagUID.normalize(raw) == nil)
    }

    @Test func display() {
        #expect(TagUID.display("04A1B2C3") == "04 A1 B2 C3")
    }
}
