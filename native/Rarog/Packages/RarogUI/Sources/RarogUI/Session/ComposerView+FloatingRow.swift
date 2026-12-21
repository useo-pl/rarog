#if os(iOS)
import UIKit

// The message field's floating row (`ComposerFloatingRow`): its actions and when it shows. Owner: message field.
//
// The row shows while keyboard on demand holds (`ComposerView+Keyboard`) and the field takes text, with or without
// focus and with the keyboard down or up; the control row then has no keyboard button of its own. The row is part of
// the field's height, over the card's trailing corner, so it rides the keyboard with the foot, and what stands over
// the foot (the jump-to-bottom circle, a toast, the transcript's last line) stands over the row. Paste, Delete and
// Enter on a field without focus give it focus first (no keyboard comes, the rule holds) and act at its caret. Search
// is the session screen's (`SessionViewController+SessionSearch`): it never gives the field focus and leaves the
// draft alone.
extension ComposerView {
  /// `build`: the row's actions.
  func installFloatingRow() {
    let row = floatingRow
    row.isHidden = true
    // The pasteboard is read only once the field takes the paste, so a refused paste never asks the person.
    row.onPaste = { [weak self] in
      guard let self, self.floatingRowShown, !self.isHidden else { return }
      self.focusForRow()
      self.textView.pasteItems(self.floatingRow.pasteboardItems())
    }
    row.onDelete = { [weak self] in
      guard let self else { return }
      self.focusForRow()
      self.textView.deleteFromCode()
    }
    // A plain line break through the field's own edit path: the delegate sees it like a typed one, and sending stays
    // with Send and the hardware Return's key command.
    row.onEnter = { [weak self] in
      guard let self, self.floatingRowShown, !self.isHidden else { return }
      self.focusForRow()
      self.textView.insertFromCode("\n")
    }
    row.onKeyboard = { [weak self] in self?.toggleKeyboard() }
    installStatusPill()
  }

  /// The row shows now: keyboard on demand holds and the field takes text.
  var floatingRowShown: Bool { keyboardOnDemand && isEditable }

  /// Shows or hides the row with the card's top under it or at the field's top, and moves the status lines between
  /// the row's pill and the card's band (`ComposerView+StatusPill`). Called when the rule's reading or the field's
  /// editability changes.
  func placeFloatingRow() {
    let shown = floatingRowShown
    guard floatingRow.isHidden == shown else { return }
    floatingRow.isHidden = !shown
    if shown {
      cardAtTop.isActive = false
      cardUnderRow.isActive = true
    } else {
      cardUnderRow.isActive = false
      cardAtTop.isActive = true
    }
    placeStatusLines()
    floatingRow.onShownChange?()
  }

  private func focusForRow() {
    guard !textView.isFirstResponder, isEditable else { return }
    textView.becomeFirstResponder()
  }
}
#endif
