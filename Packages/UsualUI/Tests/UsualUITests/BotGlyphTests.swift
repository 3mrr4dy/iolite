import Foundation
import Testing

@testable import UsualUI

/// The web draws the same Bots (`glyphShape.ts`): these are its answers.
struct BotGlyphTests {
    @Test(
        arguments: [
            ("atlas", .circle, 0x7580FF), ("scribe", .hexagon, 0xFF6161), ("forge", .pick, 0xA06BFF),
            ("ops", .square, 0x2EBD85), ("ledger", .circle, 0xFFA724), ("scout", .drop, 0x24AEF5),
            ("tutor", .pentagon, 0x2EBD85), ("renewals", .arch, 0xA06BFF),
        ] as [(String, GlyphForm, UInt32)])
    func aBotLooksAsItDoesOnTheWeb(id: String, form: GlyphForm, color: UInt32) {
        let style = BotGlyphStyle(id: id, tint: nil, isMain: false)
        #expect(style.form == form)
        #expect(style.body == RGB(color))
    }

    @Test func theMainBotIsTheRoundOrangeOne() {
        let style = BotGlyphStyle(id: "default", tint: "#00FF00", isMain: true)
        #expect(style.form == .circle && style.body == RGB(0xFF6B2C) && style.face == GlyphForm.mainFace)
    }

    @Test func aDarkColourGetsPaleEyes() {
        #expect(BotGlyphStyle(id: "ops", tint: "#101040", isMain: false).eyes == RGB(0xFFF8F0))
        #expect(BotGlyphStyle(id: "ops", tint: "#FFE070", isMain: false).eyes == RGB(0x1B1411))
    }

    @Test func aChosenShapeReplacesTheIDsAndTheMainBots() throws {
        let renewals = try #require(BotGlyphStyle(chosen: "drop", id: "renewals", tint: "#FFE070", isMain: false))
        #expect(renewals.form == .drop && renewals.face == GlyphForm.drop.face && renewals.body == RGB(0xFFE070))
        let main = try #require(BotGlyphStyle(chosen: "pick", id: "default", tint: nil, isMain: true))
        #expect(main.form == .pick && main.body == RGB(Brand.lilac))
        #expect(BotGlyphStyle(chosen: "pick", id: "default", tint: "#101040", isMain: true)?.eyes == RGB(0xFFF8F0))
    }

    @Test(arguments: [nil, "star"])
    func noShapeOrAnUnknownOneIsNoChoice(shape: String?) {
        #expect(BotGlyphStyle(chosen: shape, id: "ops", tint: nil, isMain: false) == nil)
    }

    @Test(arguments: GlyphForm.allCases)
    func everyShapeFillsItsBox(form: GlyphForm) {
        let bounds = form.outline.cgPath.boundingBoxOfPath
        #expect(abs(max(bounds.width, bounds.height) - 2 * GlyphForm.reach) < 0.5, "\(form): \(bounds)")
        #expect(abs(bounds.midX - 24) < 0.5 && abs(bounds.midY - 24) < 0.5, "\(form): \(bounds)")
    }
}
