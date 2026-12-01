#if os(iOS)
import RarogCore
import SwiftUI

/// Strona „Agent głosowy” w Ustawieniach. Właściciel: agent głosowy. Przełącznik (włączenie
/// przez stronę zgody `VoiceAgentConsentPage`, wyłączenie kasuje zgodę). When it is on: the Voice row names Soniox
/// (the server sets that voice; there is no voice list), and a Reading Speed picker stands under it.
/// The keyboard shortcut section of the voice agent stands under them while the agent is on
/// (`VoiceAgentSettingsModel.showsShortcut`).
/// Klucz OpenAI i model ustawia serwer Raroga, nie ta strona. Strona zgody to strona w stosie Ustawień, nie arkusz
/// (jeden arkusz naraz). Where the server offers the mode across sessions, a second switch turns
/// that mode on through its own consent page and off by removing its consent
/// (`VoiceAgentSettingsModel.showsSessions`). A server that does not offer the agent gets the setup steps instead of
/// all of that (`VoiceAgentSettingsModel.showsSetup`): no switch, no consent, and the stored consent stays as it is.
/// Each part is a group of the window (`SettingsPageScroll`) with its note under it.
struct VoiceAgentSettingsPage: View {
  @Bindable var model: VoiceAgentSettingsModel
  /// From `SettingsSheet`: read from the store inside this body, so the page follows the server live (a version
  /// probe while the page is open swaps the steps for the switch and back).
  let availability: @MainActor () -> VoiceAgentSettingsAvailability
  let sonioxOnServer: @MainActor () -> SonioxServerState
  /// The server offers the mode across sessions (`AppState.companionSessionsOffered`), read live like `availability`.
  let sessionsOffered: @MainActor () -> Bool
  /// The server offers the loop across sessions (`AppState.companionLoopOffered`), read when the mode's switch turns
  /// on: its consent page then shows the text that names the loop.
  let loopOffered: @MainActor () -> Bool

  var body: some View {
    if VoiceAgentSettingsModel.showsSetup(availability()) {
      setupForm(model.setup(sonioxOnServer: sonioxOnServer()))
    } else {
      offeredForm
    }
  }

  private func setupForm(_ setup: VoiceAgentSetupContent) -> some View {
    SettingsPageScroll {
      ControlGroup {
        Text(setup.lead)
          .appFont(.callout)
          .foregroundStyle(Color(uiColor: Palette.text))
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("voiceAgent.setup.lead")
          .settingsRowPadding()
        ServerSetupStepsView(setup: setup.steps, identifier: "voiceAgent.setup")
          .settingsRowPadding()
      }
    }
  }

  private var offeredForm: some View {
    let settings = model.settings
    return SettingsPageScroll {
      ControlGroup {
        switchRow(
          UICopy.voiceAgentTitle(), isOn: Binding(get: { model.isOn }, set: { model.toggle($0) }),
          identifier: "voiceAgent.toggle")
      }
      SettingsPageNote(text: UICopy.voiceAgentLead())
      if model.showsSessions(offered: sessionsOffered()) {
        ControlGroup {
          switchRow(
            UICopy.voiceAgentSessionsTitle(),
            isOn: Binding(
              get: { model.sessionsIsOn }, set: { model.toggleSessions($0, loopOffered: loopOffered()) }),
            identifier: "voiceAgent.sessions.toggle")
        }
        SettingsPageNote(text: UICopy.voiceAgentSessionsLead())
      }
      if settings.enabled {
        let soniox = model.sonioxVoice()
        ControlGroup {
          SettingsValueRow(title: UICopy.voiceAgentVoice()) { Text(soniox.value) }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("voiceAgent.voice")
          let speed = Binding(get: { model.speechSpeed }, set: { model.chooseSpeechSpeed($0) })
          SettingsValueRow(title: UICopy.voiceAgentSpeechSpeed()) {
            Picker(UICopy.voiceAgentSpeechSpeed(), selection: speed) {
              ForEach(model.speechSpeeds(), id: \.value) { choice in
                Text(choice.label).tag(choice.value)
              }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .tint(Color(uiColor: Palette.muted))
            .accessibilityIdentifier("voiceAgent.speechSpeed")
          }
        }
        SettingsPageNote(text: soniox.hint)
      }
      if model.showsShortcut {
        ShortcutPageSection(shortcut: .voiceAgent)
      }
    }
    .navigationDestination(isPresented: $model.consentShown) {
      VoiceAgentConsentPage(
        content: model.consent(), identifier: "voiceAgent.consent", accept: { model.acceptConsent() },
        cancel: { model.cancelConsent() }
      )
      // The consent page takes the keyboard from this page's anchor, which leaves the window.
      .background { SheetKeyboardAnchor() }
    }
    .navigationDestination(isPresented: $model.sessionsConsentShown) {
      VoiceAgentConsentPage(
        content: model.sessionsConsent(), identifier: "voiceAgent.sessions.consent",
        accept: { model.acceptSessionsConsent() }, cancel: { model.cancelSessionsConsent() }
      )
      .background { SheetKeyboardAnchor() }
    }
  }

  /// A switch row of a group: the system switch in the app's switch colour, at least a plain row high.
  private func switchRow(_ title: String, isOn: Binding<Bool>, identifier: String) -> some View {
    Toggle(isOn: isOn) {
      Text(title)
        .appFont(.body)
        .foregroundStyle(Color(uiColor: Palette.text))
    }
    .toggleStyle(.appSwitch)
    .settingsRowPadding()
    .accessibilityIdentifier(identifier)
  }
}
#endif
