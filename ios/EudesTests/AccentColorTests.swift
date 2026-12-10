import XCTest
import SwiftUI
@testable import Eudes

final class AccentColorTests: XCTestCase {

    // MARK: - Préréglages

    func testPresetsCount() {
        XCTAssertEqual(AccentColorPreset.all.count, 10)
    }

    func testPresetIdsAreUnique() {
        let ids = AccentColorPreset.all.map { $0.id }
        XCTAssertEqual(Set(ids).count, ids.count)
    }

    func testPresetColorMatchesHex() {
        let blue = AccentColorPreset.all.first { $0.id == "blue" }
        XCTAssertEqual(blue?.hex, 0x007AFF)
    }

    // MARK: - RawValue (persistance)

    func testSystemRawValue() {
        XCTAssertEqual(AccentColor.system.rawValue, "system")
        XCTAssertEqual(AccentColor(rawValue: "system"), .system)
        XCTAssertEqual(AccentColor(rawValue: ""), .system)
    }

    func testPresetRawValue() {
        let c = AccentColor.preset("blue")
        XCTAssertEqual(c.rawValue, "preset:blue")
        XCTAssertEqual(AccentColor(rawValue: "preset:blue"), .preset("blue"))
    }

    func testCustomRawValue() {
        let c = AccentColor.custom(0xFF3B30)
        XCTAssertEqual(c.rawValue, "custom:FF3B30")
        XCTAssertEqual(AccentColor(rawValue: "custom:FF3B30"), .custom(0xFF3B30))
    }

    func testInvalidRawValue() {
        XCTAssertNil(AccentColor(rawValue: "invalid"))
        XCTAssertNil(AccentColor(rawValue: "custom:XYZ"))
    }

    // MARK: - Résolution

    func testSystemResolvesByTheme() {
        XCTAssertEqual(AccentColor.system.resolved(theme: .light), Color(hex: 0x171717))
        XCTAssertEqual(AccentColor.system.resolved(theme: .dark), .white)
    }

    func testPresetResolvesToItsColor() {
        XCTAssertEqual(AccentColor.preset("red").resolved(theme: .light), Color(hex: 0xFF3B30))
        XCTAssertEqual(AccentColor.preset("red").resolved(theme: .dark), Color(hex: 0xFF3B30))
    }

    func testUnknownPresetFallsBack() {
        XCTAssertEqual(AccentColor.preset("unknown").resolved(theme: .light), .black)
        XCTAssertEqual(AccentColor.preset("unknown").resolved(theme: .dark), .white)
    }

    func testCustomResolvesToHex() {
        XCTAssertEqual(AccentColor.custom(0x34C759).resolved(theme: .light), Color(hex: 0x34C759))
    }

    // MARK: - onAccent (luminance WCAG)

    func testOnAccentDarkColorGetsWhiteText() {
        // Bleu -> meilleur contraste avec du blanc
        XCTAssertEqual(AccentColor.onAccent(for: Color(hex: 0x007AFF)), .white)
    }

    func testOnAccentLightColorGetsBlackText() {
        // Jaune -> meilleur contraste avec du noir
        XCTAssertEqual(AccentColor.onAccent(for: Color(hex: 0xFF9500)), .black)
    }

    func testOnAccentWhiteGetsBlackText() {
        XCTAssertEqual(AccentColor.onAccent(for: .white), .black)
    }

    func testOnAccentBlackGetsWhiteText() {
        XCTAssertEqual(AccentColor.onAccent(for: .black), .white)
    }

    // MARK: - Contraste WCAG

    func testContrastRatioBlackOnWhite() {
        let ratio = AccentColor.contrastRatio(accent: .black, background: .white)
        XCTAssertEqual(ratio, 21.0, accuracy: 0.1)
    }

    func testContrastRatioSameColor() {
        let ratio = AccentColor.contrastRatio(accent: .red, background: .red)
        XCTAssertEqual(ratio, 1.0, accuracy: 0.01)
    }

    // MARK: - Color(hex:)

    func testColorHexRoundTrip() {
        let c = Color(hex: 0xFF3B30)
        XCTAssertEqual(c.hexValue, 0xFF3B30)
    }
}
