#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI

// The live dialog card (`Model/LiveDialogCardModel.swift`): the dialog region of the pane as monospaced text that
// scrolls under the finger and takes no typing, the line about lines hidden above with "Show", the Enter sentence and the keys
// Esc ↑ ↓ Enter. It stands in place of the dialog in the terminal card and of a permission card without an approve
// action. Owner: cards.

struct LiveDialogCardView: View {
  let card: LiveDialogCardModel
  /// One key on the card's current view; the screen checks it against the card again before sending.
  let press: (DialogLiveKey) -> Void
  /// Opens the window with the full operation from the transcript (``LiveDialogCardModel/operation``).
  let showOperation: () -> Void
  @Environment(\.horizontalSizeClass) private var sizeClass
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    // In the dock the region scrolls between the header and the footer, so the Enter sentence never leaves the keys.
    CardDockColumn {
      header
    } content: {
      lead
      LiveRegionBlock(
        text: card.live.text, cursorLine: card.cursorLine,
        maxLines: CardBlockCeiling.lines(readable: true, regular: sizeClass == .regular)
      )
      .padding(.horizontal, 12)
      if let hidden = card.hiddenLine { hiddenLine(hidden) }
      liveLine
    } footer: {
      enterLine
      keys
    }
    .cardSurface()
    .padding(.vertical, 8)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("card.liveDialog")
  }

  private var header: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Text(UICopy.liveDialogEyebrow)
        .eyebrow(Palette.wait)
        .fixedSize(horizontal: false, vertical: true)
        .layoutPriority(2)
      Spacer(minLength: 4)
      if let since = card.since {
        TimelineView(.periodic(from: .now, by: 1)) { context in
          Text(RelativeTime.short(since: since, now: context.date))
            .appFont(.footnote.monospaced())
            .monospacedDigit()
            .foregroundStyle(Color(uiColor: Palette.muted2))
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 12)
    .padding(.top, 10)
    .padding(.bottom, 6)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(UICopy.liveDialogEyebrow)
    .accessibilityAddTraits(.isHeader)
  }

  /// The first sentence, or in its place the sentence after a key that did not go through.
  @ViewBuilder private var lead: some View {
    if let note = card.note {
      Text(note)
        .appFont(.footnote)
        .foregroundStyle(Color(uiColor: Palette.text))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: Palette.err).opacity(0.12), in: .inner)
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
        .accessibilityIdentifier("liveDialog.note")
    } else {
      Text(card.lead)
        .appFont(.footnote)
        .foregroundStyle(Color(uiColor: Palette.text2))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }
  }

  private func hiddenLine(_ hidden: String) -> some View {
    HStack(spacing: 4) {
      Text(card.operation == nil ? hidden : "\(hidden) ·")
        .foregroundStyle(Color(uiColor: Palette.muted))
      if card.operation != nil {
        Button(UICopy.liveDialogShow, action: showOperation)
          .buttonStyle(.borderless)
          .tint(Color(uiColor: Palette.linkInk))
          .frame(minHeight: 44)
          .padding(.vertical, -14)
          .accessibilityLabel(UICopy.liveDialogShowSpoken)
          .accessibilityIdentifier("liveDialog.show")
      }
    }
    .appFont(.caption.monospaced())
    .padding(.horizontal, 12)
    .padding(.top, 8)
  }

  private var liveLine: some View {
    HStack(spacing: 6) {
      Circle()
        .fill(Color(uiColor: Palette.run))
        .frame(width: 6, height: 6)
        .accessibilityHidden(true)
      Text(UICopy.liveDialogLiveLine)
        .appFont(.caption.monospaced())
        .foregroundStyle(Color(uiColor: Palette.muted2))
    }
    .padding(.horizontal, 12)
    .padding(.top, 7)
  }

  /// What Enter does, or why it does not go; while a key waits, what went out; after a lost answer, that the result is
  /// unknown.
  @ViewBuilder private var enterLine: some View {
    Group {
      if let waiting = card.waitingLine {
        Text(waiting)
          .foregroundStyle(Color(uiColor: Palette.muted))
          .accessibilityIdentifier("liveDialog.status")
      } else {
        if let uncertain = card.uncertainLine {
          Text(uncertain)
            .foregroundStyle(Color(uiColor: Palette.wait))
            .accessibilityIdentifier("liveDialog.uncertain")
        }
        if let line = card.enterLine {
          enterSentence(line)
            .accessibilityLabel(card.enterSpoken ?? line)
            .accessibilityIdentifier("liveDialog.enterLine")
        }
        if let refusal = card.refusal {
          Text(refusal)
            .foregroundStyle(Color(uiColor: Palette.muted))
            .accessibilityIdentifier("liveDialog.refusal")
        }
      }
    }
    .appFont(.footnote)
    .fixedSize(horizontal: false, vertical: true)
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, 12)
    .padding(.top, 10)
  }

  /// "Enter sends: " muted, the option bold, the lasting effect in the waiting tone.
  private func enterSentence(_ line: String) -> Text {
    let label = card.live.cursorLabel ?? ""
    let head = line.hasSuffix(label) ? String(line.dropLast(label.count)) : line
    var text = Text(head).foregroundStyle(Color(uiColor: Palette.text2))
    if head != line {
      text = Text("\(text)\(Text(label).fontWeight(.semibold).foregroundStyle(Color(uiColor: Palette.text)))")
    }
    guard card.lasting else { return text }
    return Text("\(text) \(Text(UICopy.liveDialogLasting).foregroundStyle(Color(uiColor: Palette.wait)))")
  }

  private var keys: some View {
    HStack(spacing: 8) {
      keyButton(.escape)
      keyButton(.up)
      keyButton(.down)
      Spacer(minLength: 0)
      // Enter only by gesture: a system button would also fire on Space with keyboard focus.
      let enabled = card.enabled(.enter)
      GestureOnlyButton(
        title: UICopy.liveDialogKeyEnter,
        fill: enabled ? Color(uiColor: Palette.wait) : .clear,
        text: Color(uiColor: enabled ? Palette.onState : Palette.muted2),
        stroke: enabled ? .clear : Color(uiColor: Palette.border),
        spoken: card.enterSpoken.map { "\(UICopy.liveDialogKeyEnter): \($0)" },
        visibleHeight: ControlMetrics.target
      ) {
        press(.enter)
      }
      .disabled(!enabled)
      .accessibilityIdentifier("liveDialog.key.enter")
    }
    .padding(.horizontal, 12)
    .padding(.top, 6)
    .padding(.bottom, 8)
  }

  private func keyButton(_ key: DialogLiveKey) -> some View {
    Button(UICopy.liveDialogKeyName(key)) { press(key) }
      .buttonStyle(LiveKeyButtonStyle(wide: key == .escape))
      .disabled(!card.enabled(key))
      .accessibilityLabel(UICopy.liveDialogKeySpoken(key))
      .accessibilityIdentifier("liveDialog.key.\(key.rawValue)")
  }
}

/// A key capsule of the live card, 44 pt: the quiet look of the decision cards' `sec` button kept in the key shape —
/// the field card's control fill (pressed: the selected fill) with a `border` rim and `text` ink; the pointer draws the
/// rim in text ink. Disabled = no fill, `border` rim and `muted2` label (`muted2` never stands on the control fill).
private struct LiveKeyButtonStyle: ButtonStyle {
  let wide: Bool
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    let shape = FootButtonShape(.capsule)
    let pressed = configuration.isPressed
    let ground = ControlGround.field
    configuration.label
      .appFont(.subheadline.weight(.semibold))
      .foregroundStyle(Color(uiColor: isEnabled ? Palette.text : Palette.muted2))
      .padding(.horizontal, wide ? FootButtonMetrics.horizontalPadding : 0)
      .frame(minWidth: wide ? nil : 52, minHeight: ControlMetrics.target)
      .modifier(ButtonHover(kind: pressed ? nil : .neutral, enabled: isEnabled, shape: .capsule))
      .background(shape.fill(isEnabled ? Color(uiColor: pressed ? ground.selected : ground.rest) : .clear))
      .overlay(shape.strokeBorder(Color(uiColor: Palette.border)))
      .contentShape(Capsule())
  }
}

/// The dialog region: monospaced, without wrapping (a wrapped line would lie about the pane), scrolling in both axes
/// under the finger and anchored at the bottom, where the options and the key footer stand; the cursor line in the
/// waiting tone. Not selectable: a drag scrolls.
private struct LiveRegionBlock: View {
  let text: String
  let cursorLine: Int?
  let maxLines: Int
  @Environment(\.dynamicTypeSize) private var typeSize
  @State private var height: CGFloat = 0

  var body: some View {
    // The line height at the view's text size, not the system's: the ceiling grows with the text it holds.
    let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
    let size = Fonts.text(.caption1, traits: traits, category: TextSizeCategory(typeSize)).pointSize
    let font = UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
    let ceiling = font.lineHeight * CGFloat(maxLines) + CommandBlockSurface.verticalInsets
    ScrollView([.vertical, .horizontal]) {
      Text(painted)
        .appFont(.caption.monospaced())
        .foregroundStyle(Color(uiColor: Palette.text2))
        .fixedSize()
        .padding(CommandBlockSurface.inset)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
    }
    .defaultScrollAnchor(.bottomLeading, for: .initialOffset)
    .defaultScrollAnchor(.bottomLeading, for: .sizeChanges)
    .scrollIndicators(.visible)
    .frame(maxWidth: .infinity, alignment: .leading)
    .frame(height: height == 0 ? nil : min(height, ceiling))
    .commandBlock()
    .accessibilityLabel("\(UICopy.screenHeader): \(text)")
    .accessibilityIdentifier("liveDialog.region")
  }

  private var painted: AttributedString {
    var out = AttributedString()
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
    for (index, line) in lines.enumerated() {
      var piece = AttributedString(String(line) + (index < lines.count - 1 ? "\n" : ""))
      if index == cursorLine {
        piece.swiftUI.foregroundColor = Color(uiColor: Palette.wait)
        piece.inlinePresentationIntent = .stronglyEmphasized
      }
      out += piece
    }
    return out
  }
}
#endif
