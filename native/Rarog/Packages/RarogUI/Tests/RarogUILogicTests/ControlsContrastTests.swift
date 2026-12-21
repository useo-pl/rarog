import Foundation
@testable import RarogUI
import Testing

// Contrast of the control, box and window tokens (`PaletteTokens+Controls.swift`). Owner: accessibility.

@Suite("controls, boxes and windows: token contrast")
struct ControlsContrastTests {
  private typealias RGB = TranscriptDim.RGB

  private func contrast(_ ink: PaletteTokens.Pair, on ground: PaletteTokens.Pair) -> (dark: Double, light: Double) {
    (
      TranscriptDim.contrast(RGB(hex: ink.dark), RGB(hex: ground.dark)),
      TranscriptDim.contrast(RGB(hex: ink.light), RGB(hex: ground.light))
    )
  }

  /// The grounds a round button, a segment or a pill stands on, with its fills at rest and selected: the list and
  /// panel box, the message field card at rest, the window content and the session column (the session header's
  /// circles and the status line's pills) and the phone's list (its filter segments and Inbox circle).
  private static let controlGrounds:
    [(name: String, ground: PaletteTokens.Pair, rest: PaletteTokens.Pair, selected: PaletteTokens.Pair)] = [
      ("box", PaletteTokens.box), ("window", PaletteTokens.windowFill),
    ].map { ($0.0, $0.1, PaletteTokens.ctl(on: $0.1), PaletteTokens.ctlOn(on: $0.1)) } + [
      // The fills the field's circles and pills draw, against the color the field card and the decision cards draw.
      ("field card", PaletteTokens.glassCard, PaletteTokens.ctlField, PaletteTokens.ctlOnField),
      ("column", PaletteTokens.background, PaletteTokens.ctlColumn, PaletteTokens.ctlOnColumn),
      ("phone list", PaletteTokens.listPhone, PaletteTokens.ctlPhoneList, PaletteTokens.ctlOnPhoneList),
      // The full `surface` of a popover and of the phone sheet it turns into (the "Model and Effort" chips).
      ("popover", PaletteTokens.surface, PaletteTokens.ctl(on: PaletteTokens.surface),
       PaletteTokens.ctlOn(on: PaletteTokens.surface)),
    ]

  /// The grounds a choice chip (`RecentChip`) stands on: the New Session window and the "Model and Effort" popover.
  private static let chipGrounds: [(name: String, ground: PaletteTokens.Pair)] = [
    ("window", PaletteTokens.windowFill), ("popover", PaletteTokens.surface),
  ]

  // Increase Contrast: `background`, `text`, `text2` and the control fills have one value per theme (no `high` pair,
  // `Palette.dynamic(_:)`), so the rows below hold unchanged under it.

  @Test("a control at rest (`ctl`) stands off its ground by >= 1.2:1 in both themes")
  func controlAtRestShows() {
    for (name, ground, rest, _) in Self.controlGrounds {
      let step = contrast(rest, on: ground)
      #expect(step.dark >= 1.2 && step.light >= 1.2, "\(name): \(step)")
    }
  }

  /// The outline of a control without a fill (menu pill, "More…" chip) on the window content, where they stand. It is
  /// the only mark of the control, so it keeps the rest step, is stronger than the hairline, and Increase Contrast
  /// only raises it.
  @Test("a control outline (`ctlLine`) stands off the window by >= 1.2:1, above `border`, raised by Increase Contrast")
  func controlOutlineShows() {
    let ground = PaletteTokens.windowFill
    let step = contrast(PaletteTokens.neutral(PaletteTokens.ctlLineAlpha, on: ground), on: ground)
    #expect(step.dark >= 1.2 && step.light >= 1.2, "\(step)")
    let line = PaletteTokens.ctlLineAlpha
    #expect(line.dark > PaletteTokens.borderAlpha.dark && line.light > PaletteTokens.borderAlpha.light)
    let high = PaletteTokens.borderAlphaHigh
    #expect(high.dark > line.dark && high.light > line.light)
  }

  /// Secondary text on a control at rest: the scope under the "always" option and a quiet pill. `muted2` falls under
  /// 4.5:1 there in the light theme.
  @Test("`muted` >= 4.5:1 on a control at rest (`ctl`) on every ground, both themes")
  func mutedOnControlAtRest() {
    for (name, _, rest, _) in Self.controlGrounds {
      let ratio = contrast(PaletteTokens.muted, on: rest)
      #expect(ratio.dark >= 4.5 && ratio.light >= 4.5, "\(name): \(ratio)")
    }
  }

  @Test("`text` and `text2` on a selected control (`ctlOn`) >= 7:1 on every ground, both themes")
  func selectedControlInk() {
    for (name, _, _, plate) in Self.controlGrounds {
      for ink in [PaletteTokens.text, PaletteTokens.text2] {
        let ratio = contrast(ink, on: plate)
        #expect(ratio.dark >= 7 && ratio.light >= 7, "\(name), \(ink): \(ratio)")
      }
    }
  }

  /// The status pill beside the field's floating row draws the activity row, the recording's row and the
  /// conversation's row on the field's control fill instead of the card's glass. Its texts: the activity label
  /// (`prose`, at 65 % under the working shimmer's dim band, `ShimmerLabel`), and `muted` for the detail, the clock, the
  /// recording's and the conversation's sentences and the time left. `muted2` (the detail's and the clock's ink in a
  /// card) and the conversation's `run` and `wait` tones fall under 4.5:1 there in the light theme, so the pill does
  /// not draw text in them.
  @Test(
    "status pill: every text ink of its lines >= 4.5:1 on the field's control fill (`ctlField`), both themes",
    arguments: [
      ("prose", PaletteTokens.prose), ("muted", PaletteTokens.muted),
      ("prose under the shimmer", PaletteTokens.Pair(
        dark: PaletteTokens.over(PaletteTokens.prose.dark, alpha: 0.65, on: PaletteTokens.ctlField.dark),
        light: PaletteTokens.over(PaletteTokens.prose.light, alpha: 0.65, on: PaletteTokens.ctlField.light))),
    ])
  func statusPillInks(name: String, ink: PaletteTokens.Pair) {
    let ratio = contrast(ink, on: PaletteTokens.ctlField)
    #expect(ratio.dark >= 4.5 && ratio.light >= 4.5, "\(name): \(ratio)")
  }

  /// In the pill the dot alone carries the conversation's and the recording's state, so each of its tones stands off
  /// the fill as a non-text mark does.
  @Test(
    "status pill: the dot's tones >= 3:1 on the field's control fill (`ctlField`), both themes",
    arguments: [
      ("run", PaletteTokens.run), ("wait", PaletteTokens.wait), ("new", PaletteTokens.new),
      ("err", PaletteTokens.err), ("quiet", PaletteTokens.muted2),
    ])
  func statusPillDot(name: String, tone: PaletteTokens.Pair) {
    let ratio = contrast(tone, on: PaletteTokens.ctlField)
    #expect(ratio.dark >= 3 && ratio.light >= 3, "\(name): \(ratio)")
  }

  @Test("a segment plate on its track: `text` >= 7:1 and the plate a visible step off the track, both themes")
  func segmentPlateOnTrack() {
    for (name, ground, rest, _) in Self.controlGrounds {
      let plate = PaletteTokens.segmentPlate(rest: rest, ground: ground)
      let ink = contrast(PaletteTokens.text, on: plate)
      #expect(ink.dark >= 7 && ink.light >= 7, "\(name): \(ink)")
      let step = contrast(plate, on: rest)
      #expect(step.dark >= 1.3 && step.light >= 1.1, "\(name): plate on track \(step)")
    }
  }

  /// A chip stands alone on its ground, with no track around it, so the chosen one needs a stronger step off the
  /// resting chips than a segment plate off its track. The resting chip carries `text2`, the chosen one `text`.
  @Test("a choice chip: `text2` >= 4.5:1 at rest, `text` >= 7:1 when chosen, the chosen plate >= 1.6:1 off the rest")
  func choiceChip() {
    for (name, ground) in Self.chipGrounds {
      let rest = PaletteTokens.ctl(on: ground)
      let plate = PaletteTokens.chipPlate(rest: rest)
      let restInk = contrast(PaletteTokens.text2, on: rest)
      #expect(restInk.dark >= 4.5 && restInk.light >= 4.5, "\(name): text2 at rest \(restInk)")
      let chosenInk = contrast(PaletteTokens.text, on: plate)
      #expect(chosenInk.dark >= 7 && chosenInk.light >= 7, "\(name): text when chosen \(chosenInk)")
      let step = contrast(plate, on: rest)
      let segment = contrast(PaletteTokens.segmentPlate(rest: rest, ground: ground), on: rest)
      #expect(step.dark >= 1.6 && step.light >= 1.6, "\(name): chosen plate off the rest \(step)")
      #expect(step.dark > segment.dark && step.light > segment.light, "\(name): \(step) vs segment \(segment)")
    }
  }

  /// The chosen Auto segment of New Session takes an amber plate and an amber label instead of the neutral plate and
  /// `text`. The light `wait` reaches only about 3:1 on the light amber plate, so the label needs the deeper amber.
  @Test("the Auto segment: its amber label >= 4.5:1 on its amber plate, the plate a visible step off the track")
  func autoSegmentPlate() {
    let rest = PaletteTokens.ctl(on: PaletteTokens.windowFill)
    let plate = PaletteTokens.autoSegmentPlateWindow
    let ink = contrast(PaletteTokens.autoSegmentInk, on: plate)
    #expect(ink.dark >= 4.5 && ink.light >= 4.5, "label on plate: \(ink)")
    let step = contrast(plate, on: rest)
    #expect(step.dark >= 1.3 && step.light >= 1.1, "plate on track \(step)")
  }

  @Test(
    "`muted2` >= 4.5:1 on the box, its footers, the phone list, the selected row in the box, the window group and the window",
    arguments: [
      PaletteTokens.box, PaletteTokens.boxFooter, PaletteTokens.boxFooterPhone, PaletteTokens.listPhone,
      PaletteTokens.rowSelected(on: PaletteTokens.box), PaletteTokens.groupFill, PaletteTokens.windowFill,
    ])
  func secondaryInkOnGrounds(ground: PaletteTokens.Pair) {
    let ratio = contrast(PaletteTokens.muted2, on: ground)
    #expect(ratio.dark >= 4.5 && ratio.light >= 4.5, "\(ground): \(ratio)")
  }

  /// The selected row plate also marks the current tab, which stands on the column `background`. There `muted2`
  /// falls under 4.5:1 in the light theme, so secondary text on a selected plate outside the box uses `muted`.
  @Test("`muted` >= 4.5:1 on the selected row plate over the box and over the column")
  func mutedOnSelectedRow() {
    for ground in [PaletteTokens.box, PaletteTokens.background] {
      let ratio = contrast(PaletteTokens.muted, on: PaletteTokens.rowSelected(on: ground))
      #expect(ratio.dark >= 4.5 && ratio.light >= 4.5, "\(ground): \(ratio)")
    }
  }

  /// The round tile of a Settings row: a control at rest on the window group, its glyph in `text2`. No selected
  /// control stands on the group (`ctlOn` there would fall under 7:1), so only the rest fill is checked.
  @Test("a control at rest stands off the window group by >= 1.2:1, its `text2` glyph >= 4.5:1, both themes")
  func controlOnWindowGroup() {
    let rest = PaletteTokens.ctl(on: PaletteTokens.groupFill)
    let step = contrast(rest, on: PaletteTokens.groupFill)
    #expect(step.dark >= 1.2 && step.light >= 1.2, "\(step)")
    let glyph = contrast(PaletteTokens.text2, on: rest)
    #expect(glyph.dark >= 4.5 && glyph.light >= 4.5, "\(glyph)")
  }

  /// The close glyph of every window and form has `muted` ink on the window content behind the bar.
  @Test("`muted` >= 4.5:1 on the window: the close glyph of a window")
  func closeGlyphOnWindow() {
    let ratio = contrast(PaletteTokens.muted, on: PaletteTokens.windowFill)
    #expect(ratio.dark >= 4.5 && ratio.light >= 4.5, "\(ratio)")
  }

  /// The idle row ink is a deliberate exception below AA. It keeps that band on the box as well as on the iPad's side
  /// column.
  @Test("idle ink stays within 2.5-4.5:1 on the box and on the side column")
  func idleInkBand() {
    for ground in [PaletteTokens.box, PaletteTokens.sidebar] {
      let ratio = contrast(PaletteTokens.idleInk, on: ground)
      #expect(ratio.dark > 2.5 && ratio.dark < 4.5 && ratio.light > 2.5 && ratio.light < 4.5, "\(ground): \(ratio)")
    }
  }
}
