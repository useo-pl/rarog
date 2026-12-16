import Foundation
import RarogContract

// Texts of the live dialog card (`Model/LiveDialogCardModel.swift`, `Session/Cards/LiveDialogCard.swift`).
// Owner: cards.
extension UICopy {
  static var liveDialogEyebrow: String { L("liveDialog.eyebrow") }
  static var liveDialogLead: String { L("liveDialog.lead") }
  /// The first sentence when the option under the cursor is a check box of a form.
  static var liveDialogLeadToggle: String { L("liveDialog.leadToggle") }
  static var liveDialogLiveLine: String { L("liveDialog.liveLine") }
  static func liveDialogEnterSends(_ label: String) -> String { L("liveDialog.enterSends", label) }
  static func liveDialogEnterToggles(_ label: String) -> String { L("liveDialog.enterToggles", label) }
  static var liveDialogLasting: String { L("liveDialog.lasting") }
  static var liveDialogEnterUnavailable: String { L("liveDialog.enterUnavailable") }

  /// "20 lines above not shown"; without the number when the dialog does not name it.
  static func liveDialogHidden(_ hidden: HiddenAbove) -> String {
    switch hidden {
    case let .lines(count): L("liveDialog.hidden", count)
    case .unknown: L("liveDialog.hiddenUnknown")
    }
  }

  static var liveDialogShow: String { L("liveDialog.show") }
  static var liveDialogShowSpoken: String { L("liveDialog.showSpoken") }
  static var liveDialogOperationTitle: String { L("liveDialog.operationTitle") }
  static var liveDialogOperationNote: String { L("liveDialog.operationNote") }
  static var liveDialogKeyEsc: String { L("liveDialog.keyEsc") }
  static var liveDialogKeyEnter: String { L("liveDialog.keyEnter") }

  /// The key's name in a sentence: Esc and Enter as on the keyboard, the arrows as glyphs.
  static func liveDialogKeyName(_ key: DialogKeyName) -> String {
    switch key {
    case .escape: liveDialogKeyEsc
    case .enter: liveDialogKeyEnter
    case .up: "↑"
    case .down: "↓"
    case .left: "←"
    case .right: "→"
    }
  }

  /// The key's VoiceOver name: Escape and the arrows spoken as words.
  static func liveDialogKeySpoken(_ key: DialogKeyName) -> String {
    switch key {
    case .escape: terminalKeyEsc
    case .enter: liveDialogKeyEnter
    case .up: terminalArrowUp
    case .down: terminalArrowDown
    case .left: terminalArrowLeft
    case .right: terminalArrowRight
    }
  }

  static func liveDialogWaiting(_ key: String) -> String { L("liveDialog.waiting", key) }
  static var liveDialogUncertain: String { L("liveDialog.uncertain") }
  static var liveDialogGone: String { L("liveDialog.gone") }
  static var liveDialogScreenChanged: String { L("liveDialog.screenChanged") }
  static var liveDialogNotAllowed: String { L("liveDialog.notAllowed") }
  static var liveDialogInFlight: String { L("liveDialog.inFlight") }
  static var liveDialogOffline: String { L("liveDialog.offline") }
  static var liveDialogExpired: String { L("liveDialog.expired") }
  static var liveDialogRefused: String { L("liveDialog.refused") }
}
