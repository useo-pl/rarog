#if os(iOS)
import RarogContract
import SwiftUI

// One row of the Settings list, drawn from `SettingsHubRow` inside its group (`ControlGroup`): a round icon tile, the
// title, a muted subtitle and the amber relay attention line, or a muted value at the trailing edge, then a chevron
// (a page) or the exit glyph (language, which opens the system's Settings). The server row has the larger tile and a
// headline title; without a server it is muted and does not respond. The row's least height comes from its size
// (`SettingsHubRow.Size`), so larger text grows it. Owner: settings.

struct SettingsHubRowView: View {
  let row: SettingsHubRow
  let machine: ServerMachine
  let action: () -> Void

  /// The tile's leading inset, its gap to the text and the small tile: the group's line between rows starts past
  /// them, under the title.
  static let leading: CGFloat = 12
  static let gap: CGFloat = 12
  static var separatorInset: CGFloat { leading + SettingsTile.small + gap }

  var body: some View {
    Button(action: action) {
      HStack(spacing: Self.gap) {
        SettingsTile(systemImage: symbol, large: row.size == .server)
        VStack(alignment: .leading, spacing: 2) {
          Text(verbatim: row.title)
            .appFont(row.size == .server ? .headline : .callout)
            .foregroundStyle(Color(uiColor: row.enabled ? Palette.text : Palette.muted))
            .fixedSize(horizontal: false, vertical: true)
          if let subtitle = row.subtitle {
            Text(verbatim: subtitle)
              .appFont(.footnote)
              .foregroundStyle(Color(uiColor: Palette.muted))
              .fixedSize(horizontal: false, vertical: true)
          }
          if let attention = row.attention {
            HStack(spacing: 5) {
              Circle()
                .fill(Color(uiColor: Palette.wait))
                .frame(width: 8, height: 8)
              Text(verbatim: attention)
                .appFont(.footnote)
                .foregroundStyle(Color(uiColor: Palette.wait))
            }
            .accessibilityIdentifier("settings.relay.attention")
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if let value = row.value {
          Text(verbatim: value)
            .appFont(.subheadline)
            .foregroundStyle(Color(uiColor: Palette.muted))
            .lineLimit(1)
            .truncationMode(.middle)
        }
        if row.enabled {
          Image(systemName: row.page == nil ? "arrow.up.right" : "chevron.forward")
            .appFont(.footnote.weight(.semibold))
            .foregroundStyle(Color(uiColor: Palette.muted2))
            .accessibilityHidden(true)
        }
      }
      .padding(.vertical, 8)
      .padding(.leading, Self.leading)
      .padding(.trailing, 14)
      .frame(minHeight: row.size.minHeight)
      .contentShape(Rectangle())
    }
    .buttonStyle(SettingsHubRowButtonStyle(enabled: row.enabled))
    .disabled(!row.enabled)
    .accessibilityLabel(row.title)
    .accessibilityValue(row.spokenValue ?? "")
    .accessibilityHint(row.hint ?? "")
    .accessibilityIdentifier(row.identifier)
  }

  private var symbol: String {
    switch row.item {
    case .server: machine == .vps ? "server.rack" : "desktopcomputer"
    case .pairing: "qrcode"
    case .dictation: "mic"
    case .voiceAgent: "waveform"
    case .textSize: "textformat.size"
    case .language: "globe"
    case .about: "info.circle"
    }
  }
}

/// A row of the list: a faint wash under the finger while pressed and under the pointer, on the row's plate
/// (`SettingsRowPlate`), nothing else; the row draws its own ink.
private struct SettingsHubRowButtonStyle: ButtonStyle {
  let enabled: Bool

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .background(
        configuration.isPressed ? Color(uiColor: Palette.text).opacity(HoverTokens.wash) : .clear, in: SettingsRowPlate())
      .rarogHover(.fill, in: SettingsRowPlate(), enabled: enabled && !configuration.isPressed)
  }
}

/// The round icon tile of a list row: a control at rest on the group, the glyph in secondary text ink, no hue.
private struct SettingsTile: View {
  static let small = ControlMetrics.Icon.small
  /// The server row's tile, between the small and the large circle.
  static let large: CGFloat = 40

  let systemImage: String
  let large: Bool

  var body: some View {
    let side = large ? Self.large : Self.small
    Image(systemName: systemImage)
      .font(.system(size: large ? 17 : 15, weight: .regular))
      .foregroundStyle(Color(uiColor: Palette.text2))
      .frame(width: side, height: side)
      .background(Circle().fill(Color(uiColor: Palette.ctlGroup)))
      .accessibilityHidden(true)
  }
}
#endif
