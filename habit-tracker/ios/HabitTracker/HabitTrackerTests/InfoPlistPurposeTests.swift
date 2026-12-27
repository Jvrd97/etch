// [review:need-review] PHASE-03/331
// summary: the built app carries a purpose string for every protected API it links, so a missing one fails here and not at the App Store Connect upload
import XCTest

final class InfoPlistPurposeTests: XCTestCase {
    /// App Store Connect rejects an upload without any of these. The app never writes to
    /// Health, yet the update string is required too: the entitlement permits writing.
    private static let requiredKeys = [
        "NSHealthShareUsageDescription",
        "NSHealthUpdateUsageDescription",
        "NSMicrophoneUsageDescription",
        "NSSpeechRecognitionUsageDescription",
        "NSFaceIDUsageDescription",
    ]

    func testEveryProtectedAPIHasItsPurposeString() {
        for key in Self.requiredKeys {
            let text = Bundle.main.object(forInfoDictionaryKey: key) as? String ?? ""
            XCTAssertFalse(text.trimmingCharacters(in: .whitespaces).isEmpty, "нет текста \(key)")
        }
    }
}
