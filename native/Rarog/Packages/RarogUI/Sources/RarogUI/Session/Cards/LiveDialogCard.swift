#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI

// The live dialog card (`Model/LiveDialogCardModel.swift`): the dialog region of the pane as monospaced text that
// scrolls under the finger and takes no typing, the line about lines hidden above with "Show", the Enter sentence and the keys
// Esc ↑ ↓ Enter, with ← → before Enter when the server sends side keys. It stands in place of the dialog in the
// terminal card and of a permission card without an approve action. Owner: cards.

struct LiveDialogCardView: View {
  let card: LiveDialogCardModel
  /// One key on the card's current view; the screen checks it against the card again before sending.
  let press: (DialogKeyName) -> Void
  /// Opens the window with the full operation from the transcript (``LiveDialogCardModel/operation``).
  let showOperation: () -> Void
  /// The sandbox warning of the channel card this card stands in for: Enter approves the request, so the warning stays
  /// in view above the first sentence.
  var warning: String?
  @Environment(\.horizontalSizeClass) private var sizeClass
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    // In the dock the region scrolls between the header and the footer, so the Enter sentence never leaves the keys.
    CardDockColumn {
      header
    } content: {
      if let warning {
        Text(warning)
          .appFont(.footnote.weight(.semibold))
          .foregroundStyle(Color(uiColor: Palette.err))
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 12)
          .padding(.bottom, 10)
          .accessibilityIdentifier("card.sandboxWarning")
      }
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
    LiveKeyRow(card: card, press: press)
  }
}

extension LiveKeyRow {
  /// The row of `card`: its keys before Enter, each on while the card takes it, and Enter with what it sends.
  init(card: LiveDialogCardModel, press: @escaping (DialogKeyName) -> Void) {
    self.init(
      keys: card.keysBeforeEnter.map { key in
        LiveKeyRow.Key(
          id: key.rawValue, title: UICopy.liveDialogKeyName(key), spoken: UICopy.liveDialogKeySpoken(key),
          wide: key == .escape, enabled: card.enabled(key)
        ) { press(key) }
      },
      enterEnabled: card.enabled(.enter),
      enterSpoken: card.enterSpoken.map { "\(UICopy.liveDialogKeyEnter): \($0)" },
      press: press
    )
  }
}

/// The key row of the live card: the keys in order, then Enter at the trailing edge, with nothing to scroll. The first
/// form that fits the card's width wins: the regular row (52 pt arrows); a compact row for more keys or larger text
/// (44 pt arrows, tighter gaps and label padding: Esc, four arrows and Enter take about 310 pt of the 319 pt a 375 pt
/// iPhone leaves); and, past that, the keys on one line with Enter on its own line below. Every key keeps a 44 pt
/// target in every form.
struct LiveKeyRow: View {
  /// One key before Enter.
  struct Key: Identifiable {
    /// The key's wire name, the end of its accessibility identifier.
    let id: String
    let title: String
    let spoken: String
    /// A word key (Esc): its label padded like a text button; an arrow is a glyph on a fixed width.
    let wide: Bool
    let enabled: Bool
    let action: () -> Void
  }

  let keys: [Key]
  let enterEnabled: Bool
  /// What Enter sends, for VoiceOver; `nil` = the key's name.
  let enterSpoken: String?
  /// Sends Enter; the keys before it carry their own action.
  let press: (DialogKeyName) -> Void

  /// The sizes of one form of the row.
  private struct Form {
    let spacing: CGFloat
    /// The width of an arrow key.
    let arrow: CGFloat
    /// The side padding of a word key's label (Esc, Enter).
    let padding: CGFloat

    static let regular = Form(spacing: 8, arrow: 52, padding: FootButtonMetrics.horizontalPadding)
    static let compact = Form(spacing: 6, arrow: ControlMetrics.target, padding: 10)
  }

  var body: some View {
    ViewThatFits(in: .horizontal) {
      line(.regular)
      line(.compact)
      VStack(alignment: .trailing, spacing: Form.compact.spacing) {
        HStack(spacing: Form.compact.spacing) {
          ForEach(keys) { keyButton($0, .compact) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        enterButton(.compact)
      }
    }
    .padding(.horizontal, 12)
    .padding(.top, 6)
    .padding(.bottom, 8)
  }

  private func line(_ form: Form) -> some View {
    // The free room sits after the keys inside their group: a spacer between them and Enter would cost a second gap.
    HStack(spacing: form.spacing) {
      HStack(spacing: form.spacing) {
        ForEach(keys) { keyButton($0, form) }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      enterButton(form)
    }
  }

  /// Enter only by gesture: a system button would also fire on Space with keyboard focus.
  private func enterButton(_ form: Form) -> some View {
    GestureOnlyButton(
      title: UICopy.liveDialogKeyEnter,
      fill: enterEnabled ? Color(uiColor: Palette.wait) : .clear,
      text: Color(uiColor: enterEnabled ? Palette.onState : Palette.muted2),
      stroke: enterEnabled ? .clear : Color(uiColor: Palette.border),
      spoken: enterSpoken,
      visibleHeight: ControlMetrics.target,
      horizontalPadding: form.padding
    ) {
      press(.enter)
    }
    .disabled(!enterEnabled)
    .accessibilityIdentifier("liveDialog.key.enter")
  }

  private func keyButton(_ key: Key, _ form: Form) -> some View {
    Button(key.title, action: key.action)
      .buttonStyle(LiveKeyButtonStyle(width: key.wide ? nil : form.arrow, padding: key.wide ? form.padding : 0))
      .disabled(!key.enabled)
      .accessibilityLabel(key.spoken)
      .accessibilityIdentifier("liveDialog.key.\(key.id)")
  }
}

/// A key capsule of the live card, 44 pt: the quiet look of the decision cards' `sec` button kept in the key shape —
/// the field card's control fill (pressed: the selected fill) with a `border` rim and `text` ink; the pointer draws the
/// rim in text ink. Disabled = no fill, `border` rim and `muted2` label (`muted2` never stands on the control fill).
/// The whole rectangle takes the touch: a 44 pt capsule alone would leave the corners of the target out.
private struct LiveKeyButtonStyle: ButtonStyle {
  /// The width of a glyph key (an arrow); `nil` = a word key sized by its label and `padding`.
  let width: CGFloat?
  let padding: CGFloat
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    let shape = FootButtonShape(.capsule)
    let pressed = configuration.isPressed
    let ground = ControlGround.field
    configuration.label
      .appFont(.subheadline.weight(.semibold))
      .foregroundStyle(Color(uiColor: isEnabled ? Palette.text : Palette.muted2))
      .padding(.horizontal, padding)
      .frame(minWidth: width ?? ControlMetrics.target, minHeight: ControlMetrics.target)
      .modifier(ButtonHover(kind: pressed ? nil : .neutral, enabled: isEnabled, shape: .capsule))
      .background(shape.fill(isEnabled ? Color(uiColor: pressed ? ground.selected : ground.rest) : .clear))
      .overlay(shape.strokeBorder(Color(uiColor: Palette.border)))
      .contentShape(Rectangle())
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
