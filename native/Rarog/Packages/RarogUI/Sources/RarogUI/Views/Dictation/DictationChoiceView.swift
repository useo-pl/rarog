#if os(iOS)
import RarogCore
import SwiftUI

/// The Dictation screen: the options with their description (which carries the consent), a choose button for each,
/// and the link to the dictation part of the privacy policy. Ta sama na arkuszu z mikrofonu pola wiadomości (`DictationSheet`), na stronie w notatce i w Ustawieniach
/// (`SettingsSheet`); tytuł daje prezentacja. Treść czyta stan serwera przy każdym rysowaniu
/// (`DictationChoiceModel.screen`), więc sonda wersji przy otwartym ekranie zmienia opcję Soniox na żywo.
/// The Settings page alone ends with the dictation keyboard shortcut section (`DictationPresentation.showsShortcut`).
/// Soniox unavailable: the neutral state line, then the setup steps and the Soniox console link
/// (`ServerSetupStepsView`). Each option is a group of the window, its choose row last with a check when chosen.
struct DictationChoiceView: View {
  let model: DictationChoiceModel
  let presentation: DictationPresentation
  /// Po zapisie wyboru: arkusz się zamyka, strona w notatce wraca do notatki. W Ustawieniach `nil`: strona zostaje
  /// i pokazuje nowy wybór. Nagrywania wybór nie zaczyna nigdzie.
  var onChosen: ((DictationChoice) -> Void)?

  var body: some View {
    let screen = model.screen()
    SettingsPageScroll {
      if presentation.showsLead {
        Text(screen.lead)
          .appFont(.callout)
          .foregroundStyle(Color(uiColor: Palette.muted))
          .fixedSize(horizontal: false, vertical: true)
          .padding(.horizontal, 14)
          .padding(.top, 6)
          .accessibilityIdentifier("dictation.lead")
      }
      ForEach(screen.options) { option in
        optionGroup(option)
      }
      ControlGroup {
        Link(destination: screen.privacyURL) {
          HStack(spacing: 12) {
            Text(screen.privacyLabel)
              .appFont(.body)
              .foregroundStyle(Color(uiColor: Palette.text))
            Spacer(minLength: 8)
            Image(systemName: "arrow.up.right")
              .appFont(.footnote.weight(.semibold))
              .foregroundStyle(Color(uiColor: Palette.muted2))
              .accessibilityHidden(true)
          }
        }
        .buttonStyle(SettingsRowButtonStyle())
        .accessibilityIdentifier("dictation.privacy")
      }
      if presentation.showsShortcut {
        ShortcutPageSection(shortcut: .dictation)
      }
    }
    .accessibilityIdentifier(presentation.identifier)
  }

  private func optionGroup(_ option: DictationOptionContent) -> some View {
    let id = option.choice.rawValue
    return ControlGroup {
      VStack(alignment: .leading, spacing: 4) {
        Text(option.title)
          .appFont(.body.weight(.semibold))
          .foregroundStyle(Color(uiColor: Palette.text))
          .accessibilityAddTraits(.isHeader)
        Text(option.summary)
          .appFont(.footnote)
          .foregroundStyle(Color(uiColor: Palette.muted))
      }
      .fixedSize(horizontal: false, vertical: true)
      .settingsRowPadding()
      .accessibilityElement(children: .combine)
      .accessibilityIdentifier("dictation.option.\(id)")
      if let state = option.state {
        HStack(spacing: 8) {
          if option.choice == .soniox, model.sonioxOption == .checking { ProgressView() }
          Text(state)
            .appFont(.body)
            .foregroundStyle(Color(uiColor: Palette.wait))
        }
        .fixedSize(horizontal: false, vertical: true)
        .settingsRowPadding()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("dictation.\(id).state")
      }
      if let setup = option.setup {
        ServerSetupStepsView(setup: setup, identifier: "dictation.\(id).setup")
          .settingsRowPadding()
      }
      SettingsCheckRow(
        checked: option.selected, identifier: "dictation.choose.\(id)",
        action: { if model.choose(option.choice) { onChosen?(option.choice) } }
      ) {
        Text(option.button)
          .appFont(.body.weight(.medium))
          .foregroundStyle(Color(uiColor: option.enabled ? Palette.text : Palette.muted))
      }
      .disabled(!option.enabled)
    }
  }
}
#endif
