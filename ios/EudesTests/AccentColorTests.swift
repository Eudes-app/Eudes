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
        XCTAssertEqual(AccentColor.system.resolved(theme: .light).hexValue, 0x171717)
        XCTAssertEqual(AccentColor.system.resolved(theme: .dark).hexValue, 0xFFFFFF)
    }

    func testPresetResolvesToItsColor() {
        XCTAssertEqual(AccentColor.preset("red").resolved(theme: .light).hexValue, 0xFF3B30)
        XCTAssertEqual(AccentColor.preset("red").resolved(theme: .dark).hexValue, 0xFF3B30)
    }

    func testUnknownPresetFallsBack() {
        XCTAssertEqual(AccentColor.preset("unknown").resolved(theme: .light).hexValue, 0x000000)
        XCTAssertEqual(AccentColor.preset("unknown").resolved(theme: .dark).hexValue, 0xFFFFFF)
    }

    func testCustomResolvesToHex() {
        XCTAssertEqual(AccentColor.custom(0x34C759).resolved(theme: .light).hexValue, 0x34C759)
    }

    // MARK: - onAccent (luminance WCAG)

    func testOnAccentDarkColorGetsWhiteText() {
        // Bleu -> meilleur contraste avec du blanc
        XCTAssertEqual(AccentColor.onAccent(for: Color(hex: 0x007AFF)).hexValue, 0xFFFFFF)
    }

    func testOnAccentLightColorGetsBlackText() {
        // Jaune -> meilleur contraste avec du noir
        XCTAssertEqual(AccentColor.onAccent(for: Color(hex: 0xFF9500)).hexValue, 0x000000)
    }

    func testOnAccentWhiteGetsBlackText() {
        XCTAssertEqual(AccentColor.onAccent(for: .white).hexValue, 0x000000)
    }

    func testOnAccentBlackGetsWhiteText() {
        XCTAssertEqual(AccentColor.onAccent(for: .black).hexValue, 0xFFFFFF)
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
