#if os(iOS)
import RarogCore
import SwiftUI

// The "×" of the current session or terminal tab. Owner: projects and tabs.

/// The "×" after the label of the current tab (a session or a terminal), on the tab's plate and outside the tab's
/// selection button, so a tap on the label still opens the window of the project's tabs. The glyph stands in a circle
/// (`TabTokens.closeCircle`) in its own target, `TabTokens.closeTarget` wide and as tall as the tab. Two presses: the
/// first arms for 5 s ("×" in `err` on an `err` wash in its circle, and the card under the bar says what the next
/// press does), the second closes, with a spinner in the glyph's place on the way. A dimmed "×" has no action. Every
/// state keeps the width. Keyboard focus leaving the button disarms a session's close; a terminal keeps its arming on
/// the screen (its 5 s, the screen change, the scene going inactive). The plate under the current tab
/// (`ProjectTabButton`) spans the label and the "×".
struct TabCloseButton: View {
  let model: TabCloseModel
  let press: () -> Void
  /// Keyboard focus (Tab, Full Keyboard Access) left the button.
  let blur: () -> Void
  @FocusState private var focused: Bool

  var body: some View {
    Button(action: press) {
      TabCloseGlyphView(model: model)
    }
    // The same answer to a finger as the tab beside it: dims and comes back in one step; the pointer lights the glyph.
    .buttonStyle(TabPressStyle())
    .disabled(!model.acts)
    .accessibilityLabel(model.spoken)
    .accessibilityIdentifier(model.accessibilityId)
    .shortcutTip(model.label, .closeTab)
    .focused($focused)
    .onChange(of: focused) { wasFocused, isFocused in
      if wasFocused, !isFocused { blur() }
    }
  }
}

/// The glyph in its target: "×" in the muted ink (the full text under the pointer) in a circle without a fill, armed
/// in `err` on the wash that fills the circle, dimmed in the idle ink, or a spinner.
struct TabCloseGlyphView: View {
  let model: TabCloseModel
  /// The pointer over the button (`TabPressStyle` through `RarogHoverReader`).
  @Environment(\.rarogHovered) private var hovered

  var body: some View {
    ZStack {
      if model.glyph == .armed {
        Circle()
          .fill(Color(uiColor: Palette.tabCloseWash))
          .frame(width: TabTokens.closeCircle, height: TabTokens.closeCircle)
      }
      if model.glyph == .closing {
        ProgressView().controlSize(.small)
      } else {
        Image(systemName: "xmark")
          .appFont(.caption.weight(.semibold))
          .foregroundStyle(Color(uiColor: ink))
      }
    }
    // In the axis of the tab's label, `tabLabelDrop` below the middle of the target.
    .offset(y: HeaderMetrics.tabLabelDrop)
    .frame(width: TabTokens.closeTarget)
    .frame(minHeight: HeaderMetrics.iconTarget, maxHeight: .infinity)
    .contentShape(Rectangle())
  }

  private var ink: UIColor {
    switch model.glyph {
    case .armed: Palette.err
    case .dimmed: Palette.idleInk
    case .idle, .closing: hovered ? Palette.text : Palette.muted
    }
  }
}
#endif
