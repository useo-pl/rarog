#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI

// The header of a project card: the chevron, the name with the agent count, under it the branch (or, on a folded
// card, the line of state dots), and the header buttons (the pop-up terminal, the Recent Sessions clock and the note)
// as circles at the trailing end. Owner: list and projects.

/// The project card's header, 54 pt high folded and unfolded (`ProjectCardHeaderMetrics`): the chevron (a button of
/// its own, a 44 pt target), the name with the agent count after it ("homelab 3", no bracket), and a second line with
/// the branch and its divergence (and the path for an ambiguous name). A folded card shows the line of state dots of
/// all its agents there instead (`ProjectCardAggregate`); the branch and the dots cross-fade with the fold. The
/// header's own tokens (`PaletteTokens+Tree`). The project open beside the list and the Cmd+L target have no mark:
/// only the reader's label says them.
///
/// The buttons are 30 pt circles in the control fill of the list's ground (`ground`), vertically centred, at equal
/// gaps; each is a button of its own OUTSIDE the header's element (which ignores its children): the content holds an
/// invisible placeholder of the circle's size, and an overlay draws the button over it (`TreeHeaderButtonAnchors`).
/// The reader gets each as its own element after the header. The circle of the pop-up terminal takes the selected
/// fill with the selection rim while the project's pop-up window stands open (`terminalOpen`).
struct ProjectTreeHeaderRow: View {
  let header: ProjectTreeHeaderModel
  /// Glif notatki projektu; `nil` — serwer bez notatek albo widok bez rejestru notatek (testy widoków).
  var note: NoteTabModel?
  var openNote: () -> Void = {}
  /// Opens Recent Sessions of the project; `nil` — no clock (view without a presenter).
  var openRecent: (() -> Void)?
  /// Opens the project's shell in the pop-up window; `nil` — no glyph (terminal off on the server).
  var openTerminal: (() -> Void)?
  /// The project's pop-up terminal window stands open (`RarogNavigation.popup`): its circle is on.
  var terminalOpen = false
  /// The list's ground under the header, which picks the circles' control fill: the box beside a session, the column
  /// while the list stands alone.
  var ground: ControlGround = .box
  /// Pins or unpins the project (the reader's action; the menu item stands in the list's context menu); `nil` — no
  /// action (view without a list).
  var pin: (() -> Void)?
  let toggle: () -> Void
  @Environment(\.dynamicTypeSize) private var typeSize

  /// Szerokość celu strzałki (≥ 44 pt).
  static let chevronTarget: CGFloat = 44

  var body: some View {
    HStack(alignment: .center, spacing: 0) {
      if header.collapsible {
        // Strzałka bez własnego hovera: cały nagłówek zwija i rozwija, a pod wskaźnikiem świeci plama
        // całego nagłówka. Systemowy
        // efekt wskaźnika zdjęty jak w całej apce: w komórce listy SwiftUI liczył położenie od złego widoku.
        Button(action: toggle) {
          TreeChevron(collapsed: header.collapsed)
        }
        .buttonStyle(.borderless)
        .hoverEffectDisabled()
        .accessibilityLabel(header.toggleLabel)
        .accessibilityIdentifier("tree.toggle.\(header.row.name)")
      } else {
        Color.clear.frame(width: Self.chevronTarget, height: Self.chevronTarget).accessibilityHidden(true)
      }
      ProjectTreeHeaderLabel(
        header: header, note: note != nil, recent: openRecent != nil, terminal: openTerminal != nil)
        .padding(.vertical, ProjectCardHeaderMetrics.verticalPadding)
        .frame(maxWidth: .infinity, minHeight: ProjectCardHeaderMetrics.minHeight, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(header.row.spoken)
        .accessibilityValue(header.spokenValue)
        .accessibilityAddTraits([.isHeader, .isButton])
        .accessibilityIdentifier("project.\(header.row.name)")
        .modifier(TreeHeaderActions(header: header, toggle: toggle, pin: pin))
        .overlayPreferenceValue(TreeHeaderButtonAnchors.self) { anchors in
          GeometryReader { proxy in
            // Targets from the same geometry that placed the placeholders (`TreeHeaderButtonsLayout`): they touch,
            // the last one reaches into the cell's trailing inset, the first one into the space before the name.
            let present = TreeHeaderButton.allCases.filter { anchors[$0] != nil }
            let glyphs = present.compactMap { anchors[$0].map { proxy[$0] } }
            if let last = glyphs.last {
              let geometry = TreeHeaderButtonGeometry(glyphWidths: glyphs.map(\.width))
              ForEach(present.indices, id: \.self) { index in
                let target = geometry.targets[index]
                button(present[index], width: target.width, reach: target.maxX - geometry.glyphTrailing[index])
                  .position(x: last.maxX + target.midX, y: glyphs[index].midY)
              }
            }
          }
        }
    }
  }

  @ViewBuilder
  private func button(_ kind: TreeHeaderButton, width: CGFloat, reach: CGFloat) -> some View {
    switch kind {
    case .terminal:
      if let openTerminal {
        TreeTerminalButton(
          name: header.row.name, width: width, reach: reach, ground: ground, selected: terminalOpen, open: openTerminal)
      }
    case .recent:
      if let openRecent {
        TreeRecentButton(name: header.row.name, width: width, reach: reach, ground: ground, open: openRecent)
      }
    case .note:
      if let note {
        TreeNoteButton(model: note, name: header.row.name, width: width, reach: reach, ground: ground, open: openNote)
      }
    }
  }
}

/// The header buttons' placeholders at the trailing end of the header, at the circle positions of
/// `TreeHeaderButtonGeometry`: equal gaps, the last circle at the trailing edge, and room before the first circle for
/// its target, so a tight header truncates the name instead of letting a target reach over the name or the count.
private struct TreeHeaderButtonsLayout: Layout {
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
    return CGSize(width: Self.geometry(sizes).width, height: sizes.map(\.height).max() ?? 0)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
    let geometry = Self.geometry(sizes)
    for (index, subview) in subviews.enumerated() {
      let x = bounds.maxX + geometry.glyphTrailing[index] - sizes[index].width
      subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(sizes[index]))
    }
  }

  private static func geometry(_ sizes: [CGSize]) -> TreeHeaderButtonGeometry {
    TreeHeaderButtonGeometry(glyphWidths: sizes.map(\.width))
  }
}

/// Buttons drawn over the header's placeholders: the pop-up terminal, the Recent Sessions clock and the note.
private enum TreeHeaderButton: Hashable, CaseIterable {
  case terminal, recent, note
}

/// Frames of the invisible placeholders of the header buttons' circles in the header content (`ProjectTreeHeaderLabel`).
private struct TreeHeaderButtonAnchors: PreferenceKey {
  static var defaultValue: [TreeHeaderButton: Anchor<CGRect>] { [:] }
  static func reduce(
    value: inout [TreeHeaderButton: Anchor<CGRect>], nextValue: () -> [TreeHeaderButton: Anchor<CGRect>]
  ) {
    value.merge(nextValue()) { first, _ in first }
  }
}

/// The project note as a circle in the header: always tappable — with content the bubble by the header, without
/// content (or with an unsaved draft) the form. The glyph keeps the note's own inks (`NoteGlyph`): grey without a note,
/// lit to `text` under the pointer, amber with one, and the unsaved mark.
private struct TreeNoteButton: View {
  let model: NoteTabModel
  let name: String
  /// Target 44 pt high and `width` wide, ending `reach` past the circle (`TreeHeaderButtonGeometry`).
  let width: CGFloat
  let reach: CGFloat
  let ground: ControlGround
  let open: () -> Void

  var body: some View {
    Button(action: open) {
      TreeNoteCircleGlyph(model: model)
    }
    .buttonStyle(TreeHeaderCircleStyle(width: width, reach: reach, ground: ground))
    .pointerTip(UICopy.noteProject)
    .accessibilityLabel(UICopy.noteProject)
    .accessibilityValue(model.spokenValue)
    .accessibilityHint(model.readable ? UICopy.noteTabReadHint : UICopy.noteTabWriteHint)
    .accessibilityIdentifier("tree.note-glyph.\(name)")
  }
}

/// The note glyph in its circle. A view of its own: the pointer state comes from the style through the environment
/// (`RarogHoverReader`), which only the button's label sees.
private struct TreeNoteCircleGlyph: View {
  let model: NoteTabModel
  @Environment(\.rarogHovered) private var hovered

  var body: some View {
    NoteGlyph(model: model, lit: hovered)
  }
}

/// A project header button: the glyph in a 30 pt circle (`ControlMetrics.Icon.projectHeader`) of the control fill of
/// the list's ground, the selected fill with the selection rim while its window is open, and the glyph ink of a round
/// icon button (`RoundIconLook`; a label with its own ink, the note, keeps it). The target is 44 pt high and `width`
/// wide and ends `reach` past the circle (`TreeHeaderButtonGeometry`), so neighbouring targets touch. The system
/// pointer effect is off, as in the whole app.
struct TreeHeaderCircleStyle: ButtonStyle {
  let width: CGFloat
  let reach: CGFloat
  let ground: ControlGround
  var selected = false
  @Environment(\.isEnabled) private var enabled

  func makeBody(configuration: Configuration) -> some View {
    RarogHoverReader(enabled: enabled) { hovered in
      let look = RoundIconLook.resolve(
        ground: ground, selected: selected, hovered: hovered, pressed: configuration.isPressed, enabled: enabled)
      configuration.label
        .headerGlyph()
        .foregroundStyle(Color(uiColor: look.ink))
        .frame(width: ControlMetrics.Icon.projectHeader, height: ControlMetrics.Icon.projectHeader)
        .background(Circle().fill(Color(uiColor: look.fill)))
        .overlay { if look.selected { Circle().selectionRimStroke() } }
        .padding(.trailing, reach)
        .frame(width: width, height: SessionListMetrics.treeButtonHeight, alignment: .trailing)
        .contentShape(Rectangle())
    }
    .accessibilityAddTraits(selected ? .isSelected : [])
    .accessibilityShowsLargeContentViewer()
  }
}

/// Strzałka zwijania w celu 44 pt: glif `treeChevron`, bez tła. Własnego hovera nie ma:
/// cały nagłówek zwija i rozwija, a pod wskaźnikiem świeci jego plama.
struct TreeChevron: View {
  let collapsed: Bool

  var body: some View {
    TreeChevronGlyph(collapsed: collapsed)
      .frame(width: ProjectTreeHeaderRow.chevronTarget, height: ProjectTreeHeaderRow.chevronTarget)
      .contentShape(Rectangle())
  }
}

/// The fold glyph itself, without a target: the project chevron centres it in its target, the coordinator's chevron
/// puts it at the end of its row (`CoordinatorChevronButton`).
struct TreeChevronGlyph: View {
  let collapsed: Bool

  var body: some View {
    Image(systemName: "chevron.right")
      .appFont(.caption.weight(.semibold))
      .foregroundStyle(Color(uiColor: Palette.dynamic(PaletteTokens.treeChevron)))
      .rotationEffect(.degrees(collapsed ? 0 : 90))
  }
}

/// Screen reader actions on the header: Collapse or Expand (without looking for the chevron next to it), and Pin or
/// Unpin, the same item as the context menu.
private struct TreeHeaderActions: ViewModifier {
  let header: ProjectTreeHeaderModel
  let toggle: () -> Void
  let pin: (() -> Void)?

  func body(content: Content) -> some View {
    content
      .modifier(NamedAction(
        action: header.collapsible ? toggle : nil, name: header.collapsed ? UICopy.treeExpand : UICopy.treeCollapse))
      .modifier(NamedAction(action: pin, name: header.pinned ? UICopy.treeUnpin : UICopy.treePin))
  }

  /// A named reader action only when there is something to do.
  private struct NamedAction: ViewModifier {
    let action: (() -> Void)?
    let name: String

    func body(content: Content) -> some View {
      if let action {
        content.accessibilityAction(named: name, action)
      } else {
        content
      }
    }
  }
}

/// The header's content: the name with the agent count after it, and under it the branch with `↑3 ↓1` and the path;
/// a folded card shows the line of state dots in the branch's place. Mono, like the PROJECTS card's row.
private struct ProjectTreeHeaderLabel: View {
  let header: ProjectTreeHeaderModel
  /// Placeholders of the header circles, in order: the pop-up terminal, the Recent Sessions clock, the note.
  let note: Bool
  let recent: Bool
  let terminal: Bool
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var row: ProjectRowModel { header.row }

  var body: some View {
    HStack(alignment: .center, spacing: 4) {
      VStack(alignment: .leading, spacing: ProjectCardHeaderMetrics.lineGap) {
        nameLine
        secondLine
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      if terminal || recent || note {
        // Placeholders only: the header's overlay draws the buttons on them. The layout gives equal gaps and
        // reserves the first target's room before the first circle.
        TreeHeaderButtonsLayout {
          if terminal { placeholder(.terminal) }
          if recent { placeholder(.recent) }
          if note { placeholder(.note) }
        }
      }
    }
  }

  private func placeholder(_ kind: TreeHeaderButton) -> some View {
    Color.clear
      .frame(width: ControlMetrics.Icon.projectHeader, height: ControlMetrics.Icon.projectHeader)
      .anchorPreference(key: TreeHeaderButtonAnchors.self, value: .bounds) { [kind: $0] }
  }

  private var nameLine: some View {
    HStack(alignment: .firstTextBaseline, spacing: ProjectCardHeaderMetrics.countGap) {
      // Accessibility sizes: the name wraps instead of truncating.
      Text(row.name)
        .appFont(.subheadline.monospaced().weight(.semibold))
        .foregroundStyle(Color(uiColor: Palette.dynamic(PaletteTokens.treeHeaderName)))
        .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
        .truncationMode(.tail)
      if let badge = row.agentsBadge {
        // The agent count right after the name, "willow 10": `caption` mono, without the weight, dimmed, on the
        // name's baseline. The name truncates before it; the count never goes. Decoration for the screen reader: the
        // header says the count.
        Text(badge)
          .appFont(.caption.monospaced())
          .monospacedDigit()
          .foregroundStyle(Color(uiColor: Palette.dynamic(PaletteTokens.treeHeaderCount)))
          .fixedSize()
          .layoutPriority(1)
          .accessibilityIdentifier("tree.header.count")
          .accessibilityHidden(true)
      }
      if header.pinned {
        // The pin after the name and the count, in the count's quiet colour. Fixed size: the name truncates before
        // it, and it never pushes the header buttons out. Decoration for the screen reader: the header's value
        // says "pinned".
        Image(systemName: "pin.fill")
          .appFont(.caption2)
          .foregroundStyle(Color(uiColor: Palette.dynamic(PaletteTokens.treeHeaderCount)))
          .fixedSize()
          .layoutPriority(1)
          .accessibilityHidden(true)
      }
    }
  }

  /// The branch line and the line of dots stand in one place and cross-fade with the fold; both always take their
  /// room, so folding never changes the header's height or moves the name.
  private var secondLine: some View {
    let folded = header.collapsed && !header.dots.isEmpty
    return ZStack(alignment: .leading) {
      branchLine.opacity(folded ? 0 : 1)
      if !header.dots.isEmpty {
        ProjectCardDotsLine(dots: header.dots).opacity(folded ? 1 : 0)
      }
    }
    .animation(Motion.animation(for: .contentFade, reduceMotion: reduceMotion), value: folded)
  }

  private var branchLine: some View {
    HStack(alignment: .firstTextBaseline, spacing: 6) {
      if let branch = row.branch {
        Text(branch).lineLimit(typeSize.isAccessibilitySize ? nil : 1).truncationMode(.middle).layoutPriority(0)
      }
      if row.ahead != nil || row.behind != nil {
        // Divergence from the remote in `--ahead`/`--behind`: these are not state colours.
        HStack(spacing: 4) {
          if let ahead = row.ahead { Text("↑\(ahead)").foregroundStyle(Color(uiColor: Palette.ahead)) }
          if let behind = row.behind { Text("↓\(behind)").foregroundStyle(Color(uiColor: Palette.behind)) }
        }
        .monospacedDigit()
        .fixedSize()
        .layoutPriority(1)
      }
      if let path = row.path {
        Text(row.branch == nil ? path : "· \(path)").lineLimit(1).truncationMode(.head)
      }
    }
    .appFont(.caption.monospaced())
    .foregroundStyle(Color(uiColor: Palette.dynamic(PaletteTokens.treeHeaderMeta)))
  }
}

/// The folded card's line of state dots: one dot per group with its count ("● 1  ● 4  ○ 1"), the most urgent group
/// first, merged threads as an empty ring. A group that needs the owner has its count in its state's text colour and
/// bold; the others take `muted`. With Differentiate Without Color each count says its group in words ("● 1 waiting").
/// The line never asks for more width than the header offers (`ProjectCardDotsLayout`): the groups that do not fit
/// drop from its end, folded and unfolded alike, so the circles and the header width stay. Decoration for the screen
/// reader: the header's value names every group (`ProjectTreeHeaderModel.spokenValue`).
private struct ProjectCardDotsLine: View {
  let dots: [ProjectCardDot]
  @Environment(\.accessibilityDifferentiateWithoutColor) private var words

  var body: some View {
    ProjectCardDotsLayout(spacing: ProjectCardHeaderMetrics.groupGap) {
      ForEach(dots, id: \.group) { dot in
        HStack(spacing: ProjectCardHeaderMetrics.dotCountGap) {
          mark(dot)
          (words ? Text(dot.text) : Text(dot.count, format: .number))
            .appFont(.caption.monospaced().weight(dot.hot ? .bold : .medium))
            .foregroundStyle(Color(uiColor: Palette.dynamic(dot.countInk)))
            .lineLimit(1)
        }
      }
    }
    .clipped()
    .accessibilityHidden(true)
  }

  /// The dot in its state colour (Increase Contrast included, `Palette.tone`); the merged ring in the quietest ink.
  @ViewBuilder private func mark(_ dot: ProjectCardDot) -> some View {
    let ink = Color(uiColor: dot.tone.map(Palette.tone) ?? Palette.dynamic(dot.dotInk))
    if dot.hollow {
      Circle()
        .strokeBorder(ink, lineWidth: ProjectCardHeaderMetrics.ringStroke)
        .frame(width: ProjectCardHeaderMetrics.dot, height: ProjectCardHeaderMetrics.dot)
    } else {
      Circle().fill(ink).frame(width: ProjectCardHeaderMetrics.dot, height: ProjectCardHeaderMetrics.dot)
    }
  }
}

/// The groups of the line of dots side by side, `spacing` apart, each at its ideal width, as many as fit whole in the
/// offered width; the rest stand past the line's end, where the line's clip hides them. The most urgent group comes
/// first, so the ones that drop are the quietest. When not even the first group fits, it takes the whole width and
/// its count truncates.
private struct ProjectCardDotsLayout: Layout {
  let spacing: CGFloat

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
    let height = sizes.map(\.height).max() ?? 0
    guard let offered = proposal.width else { return CGSize(width: Self.width(sizes[...], spacing), height: height) }
    let shown = Self.fitting(sizes, in: offered, spacing)
    let width = shown == 0 && !sizes.isEmpty ? offered : Self.width(sizes[..<shown], spacing)
    return CGSize(width: min(width, offered), height: height)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
    let shown = Self.fitting(sizes, in: bounds.width, spacing)
    var x = bounds.minX
    for (index, subview) in subviews.enumerated() {
      let size = index == 0 && shown == 0 ? CGSize(width: bounds.width, height: sizes[0].height) : sizes[index]
      // A group that does not fit stands past the end, outside the clip.
      let origin = index < max(shown, 1) ? x : bounds.maxX + spacing
      subview.place(at: CGPoint(x: origin, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(size))
      x += size.width + spacing
    }
  }

  /// How many groups from the first fit whole in `width`.
  private static func fitting(_ sizes: [CGSize], in width: CGFloat, _ spacing: CGFloat) -> Int {
    var used: CGFloat = 0
    for (index, size) in sizes.enumerated() {
      used += size.width + (index == 0 ? 0 : spacing)
      if used > width + 0.5 { return index }
    }
    return sizes.count
  }

  private static func width(_ sizes: ArraySlice<CGSize>, _ spacing: CGFloat) -> CGFloat {
    sizes.reduce(0) { $0 + $1.width } + spacing * CGFloat(max(sizes.count - 1, 0))
  }
}
#endif
