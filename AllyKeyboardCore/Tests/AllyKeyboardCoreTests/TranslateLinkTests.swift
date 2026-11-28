import XCTest
@testable import AllyKeyboardCore

final class TranslateLinkTests: XCTestCase {
    func testTargetIsTheSystemLanguage() {
        XCTAssertEqual(TranslateLink.target(for: "ru-RU"), "ru")
        XCTAssertEqual(TranslateLink.target(for: "en-US"), "en")
        XCTAssertEqual(TranslateLink.target(for: "de"), "de")
        XCTAssertEqual(TranslateLink.target(for: "pl_PL"), "pl")
    }

    func testChineseKeepsItsScript() {
        XCTAssertEqual(TranslateLink.target(for: "zh-Hans-CN"), "zh-CN")
        XCTAssertEqual(TranslateLink.target(for: "zh-Hant-TW"), "zh-TW")
        XCTAssertEqual(TranslateLink.target(for: "zh-HK"), "zh-TW")
        XCTAssertEqual(TranslateLink.target(for: "zh"), "zh-CN")
    }

    func testLanguagesGoogleNamesItsOwnWay() {
        XCTAssertEqual(TranslateLink.target(for: "nb-NO"), "no")
        XCTAssertEqual(TranslateLink.target(for: "fil-PH"), "tl")
        XCTAssertEqual(TranslateLink.target(for: ""), "en")
    }

    func testLinkCarriesTheTargetAndTheWholeText() throws {
        let text = "Tom & Jerry: 1+1=2 #fun?"
        let url = try XCTUnwrap(TranslateLink.url(for: text, preferredLanguage: "de-DE"))
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(items.first { $0.name == "tl" }?.value, "de")
        XCTAssertEqual(items.first { $0.name == "sl" }?.value, "auto")
        XCTAssertEqual(items.first { $0.name == "text" }?.value, text)
        XCTAssertFalse(url.absoluteString.contains("1+1"), "a raw + would reach Google as a space")
    }

    func testBlankTextOpensNothing() {
        XCTAssertNil(TranslateLink.url(for: "  \n", preferredLanguage: "ru"))
    }
}
