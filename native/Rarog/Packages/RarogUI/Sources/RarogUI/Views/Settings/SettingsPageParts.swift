#if os(iOS)
import SwiftUI

// The parts of a Settings page (Server, Pairing, Dictation, Voice Agent, Text Size, About, a shortcut): a scroll
// column on the window's ground with groups of rows (`ControlGroup`), a quiet note under a group, a row that
// chooses one option with a check, a centred action row and a row with a value on the right. Rows grow with the
// text; the window row heights (`ControlMetrics.WindowRow`) are their minimum. Owner: settings.

/// The page's column: groups 8 pt apart on `windowFill`, the ground `groupFill` is measured against. The column
/// keeps its children as accessibility elements, so the page identifier set by the sheet stays on the page.
struct SettingsPageScroll<Content: View>: View {
  @ViewBuilder let content: Content

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 8) { content }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 24)
    }
    .background(Color(uiColor: Palette.windowFill))
    .accessibilityElement(children: .contain)
  }
}

/// A note under a group (or above the first one): footnote text in `muted2`, lined up with the rows' text.
struct SettingsPageNote: View {
  let text: String

  var body: some View {
    Text(text)
      .appFont(.footnote)
      .foregroundStyle(Color(uiColor: Palette.muted2))
      .fixedSize(horizontal: false, vertical: true)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 14)
      .padding(.bottom, 6)
  }
}

/// A section header standing on the window's ground without a group under it (segments): the same mono header as
/// `ControlGroup`'s.
struct SettingsPageHeader: View {
  let title: String

  var body: some View {
    Text(title)
      .appFont(.caption.monospaced())
      .textCase(.uppercase)
      .tracking(0.72)
      .foregroundStyle(Color(uiColor: Palette.muted))
      .padding(.horizontal, 14)
      .padding(.top, 10)
      .accessibilityAddTraits(.isHeader)
  }
}

/// A tappable row of a group: the whole row is the target, a quiet fill while pressed and under the pointer.
struct SettingsRowButtonStyle: ButtonStyle {
  var minHeight: CGFloat = ControlMetrics.WindowRow.plain

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .padding(.horizontal, 14)
      .padding(.vertical, 8)
      .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
      .background(configuration.isPressed ? Color(uiColor: Palette.hoverFill) : .clear, in: SettingsRowPlate())
      .contentShape(Rectangle())
      .rarogHover(.fill, in: SettingsRowPlate())
  }
}

/// The plate of a group's row under the finger and the pointer: its edge 5 pt inside the group's edge, so its corner
/// (`Radius.cardRow`) is concentric with the group's, like a row's plate in a project card. A full-width rectangle
/// stuck out of the group's rounded corners on the first and the last row.
struct SettingsRowPlate: Shape {
  /// From the row's frame: the group (`ControlGroup`) already keeps 2 pt above its first row and below its last.
  static let inset = CGSize(width: Radius.card - Radius.cardRow, height: Radius.card - Radius.cardRow - 2)

  func path(in rect: CGRect) -> Path {
    RoundedRectangle(cornerRadius: Radius.cardRow, style: .continuous)
      .path(in: rect.insetBy(dx: Self.inset.width, dy: Self.inset.height))
  }
}

/// A row choosing one option: its label on the left and a check when it is the chosen one. The choice is a trait
/// too, so VoiceOver and the UI tests read it.
struct SettingsCheckRow<Label: View>: View {
  let checked: Bool
  let identifier: String
  let action: () -> Void
  @ViewBuilder let label: Label

  var body: some View {
    Button(action: action) {
      HStack(spacing: 12) {
        label
          .frame(maxWidth: .infinity, alignment: .leading)
        if checked {
          Image(systemName: "checkmark")
            .appFont(.body.weight(.semibold))
            .foregroundStyle(Color(uiColor: Palette.run))
            .accessibilityHidden(true)
        }
      }
    }
    .buttonStyle(SettingsRowButtonStyle())
    .accessibilityAddTraits(checked ? .isSelected : [])
    .accessibilityIdentifier(identifier)
  }
}

/// A row that runs one action, its title centred; `destructive` draws it in the error colour, `quiet` in `muted`
/// (Cancel beside the main action).
struct SettingsActionRow: View {
  let title: String
  var systemImage: String?
  var destructive = false
  var quiet = false
  let action: () -> Void

  private var ink: UIColor { destructive ? Palette.err : quiet ? Palette.muted : Palette.text }

  var body: some View {
    Button(action: action) {
      HStack(spacing: 10) {
        if let systemImage { Image(systemName: systemImage).accessibilityHidden(true) }
        Text(title)
      }
      .appFont(.body.weight(.medium))
      .foregroundStyle(Color(uiColor: ink))
      .frame(maxWidth: .infinity)
    }
    .buttonStyle(SettingsRowButtonStyle(minHeight: 48))
  }
}

/// A row with a name on the left and a quiet trailing part (a value, a glyph), at least a plain row high.
struct SettingsValueRow<Trailing: View>: View {
  let title: String
  @ViewBuilder let trailing: Trailing

  var body: some View {
    HStack(spacing: 12) {
      Text(title)
        .appFont(.body)
        .foregroundStyle(Color(uiColor: Palette.text))
        .frame(maxWidth: .infinity, alignment: .leading)
      trailing
        .appFont(.body)
        .foregroundStyle(Color(uiColor: Palette.muted))
    }
    .settingsRowPadding()
  }
}

extension View {
  /// The inset of a row's content inside a group, at least a plain row high. On a view of several parts (setup
  /// steps and their link) each part becomes its own row with this inset.
  func settingsRowPadding() -> some View {
    padding(.horizontal, 14)
      .padding(.vertical, 8)
      .frame(maxWidth: .infinity, minHeight: ControlMetrics.WindowRow.plain, alignment: .leading)
  }
}
#endif
