import RarogCore
@testable import RarogUI
import UIKit
import XCTest

/// The row under the message field: the circles (paperclip, keyboard, voice agent, mic) are filled with the field's
/// control colour, with no outline; the pointer lights the icon to `text` and keeps the fill, so hover never reads as a
/// selection. A filled Send is white (`text`) and Stop red; the pointer changes their fill. The system pointer effect is
/// off. The simulator gives no pointer: the state is set directly (`RarogHoverTracker.set`). Both themes. Owner: send.
@MainActor
final class ComposerRowHoverTests: XCTestCase {
  private static let themes: [UIUserInterfaceStyle] = [.dark, .light]

  private func resolved(_ color: UIColor?, _ style: UIUserInterfaceStyle) -> UIColor? {
    color?.resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
  }

  func testRingIsFilledCircleThatLightsInkUnderPointer() throws {
    let composer = ComposerView(frame: CGRect(x: 0, y: 0, width: 390, height: 200))
    let attach = try XCTUnwrap(
      Self.views(of: RingButton.self, in: composer).first { $0.accessibilityIdentifier == "composer.attach" })
    XCTAssertFalse(attach.isPointerInteractionEnabled, "no system pointer effect")
    let hover = try XCTUnwrap(attach.hover)
    for style in Self.themes {
      XCTAssertEqual(
        resolved(attach.configuration?.background.backgroundColor, style), resolved(Palette.ctlField, style),
        "\(style.rawValue) rest: the field's control fill")
      XCTAssertEqual(resolved(attach.configuration?.baseForegroundColor, style), resolved(Palette.muted, style), "rest: icon")
      XCTAssertEqual(attach.configuration?.background.strokeWidth, 0, "rest: no outline")
    }
    hover.set(true)
    for style in Self.themes {
      XCTAssertEqual(resolved(attach.configuration?.baseForegroundColor, style), resolved(Palette.text, style), "pointer: icon")
      XCTAssertEqual(
        resolved(attach.configuration?.background.backgroundColor, style), resolved(Palette.ctlField, style),
        "\(style.rawValue) pointer: the fill stays")
      XCTAssertEqual(attach.configuration?.background.strokeWidth, 0, "pointer: no outline")
    }
    hover.set(false)
    XCTAssertEqual(resolved(attach.configuration?.baseForegroundColor, .dark), resolved(Palette.muted, .dark), "back at rest")

    // A disabled field: the paperclip keeps its fill with the quietest icon and does not react.
    composer.isEditable = false
    hover.set(true)
    XCTAssertEqual(resolved(attach.configuration?.baseForegroundColor, .dark), resolved(Palette.muted2, .dark), "disabled icon")
    XCTAssertEqual(
      resolved(attach.configuration?.background.backgroundColor, .dark), resolved(Palette.ctlField, .dark), "disabled fill")
  }

  /// The mic stands on the same control fill with a brighter icon (`text2`), lit to `text` under the pointer.
  /// Recording lights it in the state color (outline, icon, `micPlateLive`), which the pointer lightens but does not drop.
  func testMicStandsOnControlFillAndKeepsRecordingColor() throws {
    let buttons = VoiceButtons()
    let mic = buttons.mic
    XCTAssertFalse(mic.isPointerInteractionEnabled, "no system pointer effect")
    buttons.render(available: true, recording: false, enabled: true)
    for style in Self.themes {
      XCTAssertEqual(resolved(mic.configuration?.baseForegroundColor, style), resolved(Palette.text2, style), "rest: icon")
      XCTAssertEqual(
        resolved(mic.configuration?.background.backgroundColor, style), resolved(Palette.ctlField, style),
        "\(style.rawValue) rest: control fill")
      XCTAssertEqual(mic.configuration?.background.strokeWidth, 0, "rest: no outline")
    }
    let hover = try XCTUnwrap(mic.hover)
    hover.set(true)
    XCTAssertEqual(resolved(mic.configuration?.baseForegroundColor, .dark), resolved(Palette.text, .dark), "pointer: icon")
    XCTAssertEqual(
      resolved(mic.configuration?.background.backgroundColor, .dark), resolved(Palette.ctlField, .dark), "pointer: fill stays")

    buttons.render(available: true, recording: true, enabled: true)
    XCTAssertEqual(resolved(mic.configuration?.baseForegroundColor, .dark), resolved(Palette.err, .dark), "recording: icon")
    XCTAssertEqual(resolved(mic.configuration?.background.strokeColor, .dark), resolved(Palette.err, .dark), "recording: line")
    XCTAssertEqual(
      resolved(mic.configuration?.background.backgroundColor, .dark),
      resolved(Palette.filledHover(PaletteTokens.micPlateLive), .dark), "recording under the pointer: lighter live plate")
    hover.set(false)
    XCTAssertEqual(
      resolved(mic.configuration?.background.backgroundColor, .dark), resolved(Palette.micPlateLive, .dark),
      "recording: live plate")
  }

  /// An empty Send (outline) reacts like an outlined control: icon in `text`, line `hoverStroke`.
  func testEmptySendReactsLikeOutline() throws {
    let send = SendButton(type: .system)
    let hover = try XCTUnwrap(send.hover)
    XCTAssertFalse(send.filled, "a new button: nothing to send")
    for style in Self.themes {
      XCTAssertEqual(resolved(send.configuration?.background.strokeColor, style), resolved(Palette.border, style), "rest: line")
      XCTAssertEqual(resolved(send.configuration?.baseForegroundColor, style), resolved(Palette.muted, style), "rest: icon")
    }
    hover.set(true)
    XCTAssertEqual(resolved(send.configuration?.baseForegroundColor, .dark), resolved(Palette.text, .dark), "pointer: icon")
    XCTAssertEqual(resolved(send.configuration?.background.strokeColor, .dark), resolved(Palette.hoverStroke, .dark), "line")
    XCTAssertEqual(send.configuration?.background.backgroundColor, .clear, "no fill under the pointer either")
    hover.set(false)
    XCTAssertEqual(resolved(send.configuration?.background.strokeColor, .dark), resolved(Palette.border, .dark), "back")
  }

  /// A filled Send is white (`text`) with the icon in the background colour; the pointer mixes the background into
  /// it. Stop stays red and lightens with the text ink.
  func testWhiteSendAndRedStopChangeFillUnderPointer() throws {
    let send = SendButton(type: .system)
    XCTAssertFalse(send.isPointerInteractionEnabled, "no system pointer effect")
    let hover = try XCTUnwrap(send.hover)
    // Only Send with content is filled; an empty one draws the outline (the test above).
    send.filled = true
    for style in Self.themes {
      XCTAssertEqual(resolved(send.configuration?.baseBackgroundColor, style), resolved(Palette.text, style), "white Send")
      XCTAssertEqual(
        resolved(send.configuration?.baseForegroundColor, style), resolved(Palette.background, style),
        "icon in the background colour")
    }
    hover.set(true)
    for style in Self.themes {
      XCTAssertEqual(resolved(send.configuration?.baseBackgroundColor, style), resolved(SendButton.hoverFill, style))
      XCTAssertNotEqual(
        resolved(SendButton.hoverFill, style), resolved(Palette.text, style), "\(style.rawValue): the pointer shows")
    }
    send.setMode(.stop(enabled: true))
    XCTAssertEqual(
      resolved(send.configuration?.baseBackgroundColor, .dark), resolved(Palette.filledHover(PaletteTokens.err), .dark))
    send.isEnabled = false
    XCTAssertEqual(resolved(send.configuration?.baseBackgroundColor, .dark), resolved(Palette.err, .dark), "disabled")
    send.isEnabled = true
    hover.set(false)
    XCTAssertEqual(resolved(send.configuration?.baseBackgroundColor, .dark), resolved(Palette.err, .dark), "back")
  }

  private static func views<T: UIView>(of type: T.Type, in root: UIView) -> [T] {
    root.subviews.flatMap { ($0 as? T).map { [$0] } ?? [] + views(of: type, in: $0) }
  }
}
