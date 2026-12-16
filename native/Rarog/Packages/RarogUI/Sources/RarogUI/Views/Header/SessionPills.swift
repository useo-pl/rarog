#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI
import UIKit

// Pigułki w linii statusu: „w tle" i nowszy Claude Code. Model i tryb
// stoją w rzędzie kontrolek pola wiadomości (`Session/ComposerPills`, za
// `docs/design.md` „Composer"). Wynik akcji (odmowa, powód, „uruchamiam") mówi zdanie pod
// paskiem zakładek (`RarogNavigation.post`) — karta, nigdy modal. Prawdę o restarcie przynosi
// strumień listy, nie odpowiedź na tap. Właściciel: nagłówek.

struct SessionPills: View {
  let store: RarogStore
  let session: SessionSummary
  /// Prawy panel pokazuje „w tle" — pigułki nie ma.
  var backgroundInPanel = false
  /// Phone: the background pill opens the session's panel drawer (`RarogNavigation.backgroundPillTap`).
  var backgroundTap: BackgroundPillTap = .popover

  /// The newer CLI first, then the background tasks, on the control fill of the column.
  var body: some View {
    HStack(spacing: 8) {
      // Codex: Rarog widzi sam stan — restartu nie ma czym ruszyć. Reguła: `StatusPills.cli`.
      switch StatusPills.cli(session, restarting: store.state.restartInProgress(session.id)) {
      case let .offer(update): CliUpdatePill(store: store, sessionId: session.id, update: update)
      case .restarting:
        ProgressView().controlSize(.mini)
          .accessibilityLabel(UICopy.cliRestartBusy)
          .accessibilityIdentifier("header.cli.restarting")
      case nil: EmptyView()
      }
      if StatusPills.background(session, inPanel: backgroundInPanel), let badge = BackgroundBadge(session) {
        BackgroundTasksPill(store: store, sessionId: session.id, badge: badge, tap: backgroundTap)
      }
    }
  }
}

/// Wygląd pigułki (linia statusu i rząd kontrolek pola): kapsuła, tekst mono, ton = tło
/// w odcieniu i tekst w tym samym hue (jak banery). Palec dostaje 44 pt, oko — kompaktową kapsułę.
/// Pod wskaźnikiem jak `.pill--button:hover` w PWA: kreska i cichy tekst w kolorze
/// tekstu; chip bez kreski dostaje delikatne wypełnienie (`HoverTokens.wash`). Pigułka stoi zawsze w przycisku.
struct PillLabel: View {
  enum Tone: Equatable {
    case neutral, muted, wait, err, plan, run
  }

  let text: String
  var tone: Tone = .neutral
  var leadingDot: UIColor?
  /// A state mark after the dot (SF Symbol and its ink): the background pill's warning of a long wait.
  var mark: (symbol: String, ink: UIColor)?
  /// Fill of an untoned pill: `surface2` in the status line, clear in the message field, like the paperclip and
  /// microphone circles (`RingButton`) — on the glass card the pill shows by its line, not by a fill of its own.
  var restFill: UIColor = Palette.surface2
  /// The `border` line around a `.standard` capsule. The message field's pills need it (without it they vanish on
  /// the field card); a pill without it shows only by its `restFill`.
  var bordered = true
  /// The look: `.standard` (the fill, line and ink above) or `.ctl`, a control fill like the round buttons beside it.
  var variant: Variant = .standard
  /// The `.ctl` pill whose menu or panel is open stands on the selected control fill.
  var open = false

  enum Variant: Equatable {
    case standard
    /// The control fill over the ground the pill stands on, with no line in any state; `bordered` and `restFill`
    /// do not apply.
    case ctl(ControlGround)
  }

  /// Sufit pisma pigułek w rzędzie kontrolek pola: rząd to pasek, jak systemowe — pismo rośnie do
  /// xxxLarge, dalej pigułkę czyta podgląd dużej treści (przytrzymanie) i czytnik pełnym zdaniem.
  /// Bez sufitu nazwa modelu ucina się w piśmie dostępności do „Fable 5.1 · …".
  /// Sufit stoi na etykiecie, nie na rzędzie: popover pigułki go nie dziedziczy.
  static let barCeiling = DynamicTypeSize.xxxLarge

  var body: some View {
    RarogHoverReader { hovered in face(hovered: hovered) }
  }

  /// The pill in one pointer state.
  @ViewBuilder func face(hovered: Bool) -> some View {
    switch variant {
    case .standard: standard(hovered: hovered)
    case let .ctl(ground): ctl(ground: ground, hovered: hovered)
    }
  }

  private func content(ink: UIColor) -> some View {
    HStack(spacing: 5) {
      if let leadingDot {
        Circle().fill(Color(uiColor: leadingDot)).frame(width: 6, height: 6)
      }
      if let mark {
        Image(systemName: mark.symbol)
          .appFont(.caption.weight(.semibold))
          .imageScale(.small)
          .foregroundStyle(Color(uiColor: mark.ink))
      }
      Text(text)
        .appFont(.caption.monospaced())
        .lineLimit(1)
    }
    .foregroundStyle(Color(uiColor: ink))
    // Drawn 32 pt (`ControlMetrics.Pill.height`, the mockups' `.pill`), taller with a larger text size; the finger
    // gets 44 pt from the frame below.
    .padding(.horizontal, 11)
    .padding(.vertical, 4)
    .frame(minHeight: ControlMetrics.Pill.height)
  }

  private func standard(hovered: Bool) -> some View {
    content(ink: ink(hovered: hovered))
      // Wypełnienie pod wskaźnikiem nad tłem pigułki (bliżej treści), pod napisem.
      .background { if hovered, !bordered { Capsule().fill(Color(uiColor: Palette.text).opacity(HoverTokens.wash)) } }
      .background(Capsule().fill(fill))
      // Kreska pod wskaźnikiem mocniejsza, ale ciemniejsza od napisu (`hoverStroke`, jak kółka rzędu pola).
      .overlay { if bordered { Capsule().strokeBorder(Color(uiColor: hovered ? Palette.hoverStroke : Palette.border)) } }
      .frame(minHeight: 44)
      .contentShape(Rectangle())
  }

  /// No line at rest or under the pointer: the pill shows by its fill; open, it carries the selection rim, like the circles beside it.
  private func ctl(ground: ControlGround, hovered: Bool) -> some View {
    let look = Self.ctlLook(tone: tone, ground: ground, open: open, hovered: hovered)
    return content(ink: look.ink)
      .background { if hovered { Capsule().fill(Color(uiColor: Palette.text).opacity(HoverTokens.wash)) } }
      .background(Capsule().fill(Color(uiColor: look.fill).opacity(look.fillOpacity)))
      .overlay { if open { Capsule().selectionRimStroke() } }
      .frame(minHeight: 44)
      .contentShape(Rectangle())
  }

  /// The colors of a `.ctl` pill: a state tone keeps its tinted fill and its ink; an untoned pill stands on `ctl`
  /// (open: `ctlOn`) with `text2` ink, lit to `text` under the pointer and when open.
  struct CtlLook: Equatable {
    let fill: UIColor
    let fillOpacity: Double
    let ink: UIColor
  }

  static func ctlLook(tone: Tone, ground: ControlGround, open: Bool, hovered: Bool) -> CtlLook {
    if let wash = toneWash(tone) { return CtlLook(fill: wash, fillOpacity: toneWashOpacity, ink: wash) }
    let ink = open || hovered || tone == .run ? Palette.text : (tone == .muted ? Palette.muted : Palette.text2)
    return CtlLook(fill: open ? ground.selected : ground.rest, fillOpacity: 1, ink: ink)
  }

  /// A state tone's color, the hue of both its fill and its ink; `nil` for the untoned pills.
  private static func toneWash(_ tone: Tone) -> UIColor? {
    switch tone {
    case .wait: Palette.wait
    case .err: Palette.err
    case .plan: Palette.new
    case .neutral, .muted, .run: nil
    }
  }

  private static let toneWashOpacity = 0.14

  /// Cichy tekst (bez tonu) pod wskaźnikiem bierze pełny tekst; tony stanu zostają w swoim kolorze.
  private func ink(hovered: Bool) -> UIColor {
    switch tone {
    case .neutral, .muted: hovered ? Palette.text : (tone == .neutral ? Palette.muted : Palette.muted2)
    default: ink
    }
  }

  private var ink: UIColor {
    switch tone {
    case .neutral: Palette.muted
    case .muted: Palette.muted2
    case .wait: Palette.wait
    case .err: Palette.err
    case .plan: Palette.new
    case .run: Palette.text
    }
  }

  private var fill: Color {
    if let wash = Self.toneWash(tone) { return Color(uiColor: wash).opacity(Self.toneWashOpacity) }
    return Color(uiColor: restFill)
  }
}

// MARK: - Nowszy Claude Code

/// `↑ 2.1.283`: pierwszy tap uzbraja „Uruchomić ponownie?" na 5 s (ogłoszone czytnikowi), drugi
/// wznawia TĘ SAMĄ rozmowę na nowym CLI. Tylko wybrana sesja — akcji „wszystkie" nie ma.
/// From the second tap the pill gives way to a lone spinner (`SessionPills`) until the restart ends; it comes back only
/// when the restart failed.
struct CliUpdatePill: View {
  let store: RarogStore
  let sessionId: String
  let update: CliUpdate
  @Environment(RarogNavigation.self) private var navigation
  @State private var armedUntil: Date?

  static let armWindow: TimeInterval = 5

  var body: some View {
    let armed = armedUntil.map { $0 > Date() } ?? false
    Button(action: tap) {
      PillLabel(
        text: armed ? UICopy.cliRestartQuestion : UICopy.cliUpdatePill(update.installed), tone: .run,
        variant: .ctl(.column))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(armed
      ? UICopy.cliRestartQuestion
      : UICopy.cliUpdateSpoken(running: update.running, installed: update.installed))
    .accessibilityIdentifier("header.cli")
    .task(id: armedUntil) {
      guard let until = armedUntil else { return }
      try? await Task.sleep(for: .seconds(max(0, until.timeIntervalSinceNow)))
      if armedUntil == until { armedUntil = nil }
    }
  }

  private func tap() {
    if store.state.restartInProgress(sessionId) {
      navigation.post(UICopy.cliRestartBusy)
      return
    }
    // Uzbrojenie SYNCHRONICZNIE, zanim cokolwiek wyjdzie: dwa szybkie tapy nie zatwierdzą
    // pytania, którego człowiek nie widział.
    guard let until = armedUntil, until > Date() else {
      armedUntil = Date().addingTimeInterval(Self.armWindow)
      Announcer.shared.say(UICopy.cliRestartArmed)
      return
    }
    armedUntil = nil
    let installed = update.installed
    Task {
      let outcome = await store.restartCli(sessionId)
      if outcome == .accepted {
        navigation.post(UICopy.cliRestarting(installed))
      } else if let message = UICopy.controlMessage(outcome, fallback: UICopy.cliRestartFailed) {
        navigation.post(message)
      }
    }
  }
}

// MARK: - Zadania w tle

/// `● 3 w tle` — sama liczba, kropka w barwie pracy (proces w tle nikogo nie blokuje, więc bez
/// bursztynu). Kropka to znak pracy: gdy na liście stoją sami subagenci w postoju, pigułka dalej liczy
/// zadania (`1 w tle`), ale kropki nie ma (`BackgroundBadge`). A subagent that waits long on its own command adds
/// the mark of its stage in the warning colour (`BackgroundBadge.warning`). Licznik czasu tylko w panelu, żeby
/// nagłówek nie tykał. Po ostatnim zadaniu pigułka znika razem z panelem — pusta ramka nie zostaje (koniec
/// przebiegu workflow też zamyka panel). Panel czyta zadania z magazynu sam, więc otwarty popover nadąża za
/// ramkami listy.
struct BackgroundTasksPill: View {
  let store: RarogStore
  let sessionId: String
  let badge: BackgroundBadge
  /// The tasks popover (iPad, Codex) or the session's panel drawer (phone).
  var tap: BackgroundPillTap = .popover
  @Environment(\.horizontalSizeClass) private var sizeClass
  @Environment(RarogNavigation.self) private var navigation
  @State private var open = false
  /// Stopka „Otwórz w panelu z prawej": panel staje dopiero PO zamknięciu popovera — stojący panel zdejmuje
  /// pigułkę, czyli źródło popovera, a zdjęte w trakcie zamykania osierociłoby prezentację.
  @State private var openPanelAfterDismiss = false


  /// Prawy panel może stanąć przy tej sesji (iPad, kolumna od 920 pt) — wtedy popover ma stopkę z przejściem.
  private var panelFits: Bool {
    sizeClass == .regular && navigation.inspectorSession(store.state) != nil && navigation.inspector.canOpen
  }

  var body: some View {
    Button {
      switch tap {
      case .popover: open = true
      case let .panelSheet(anchor): navigation.openInspectorSheet(sessionId: sessionId, anchor: anchor)
      }
    } label: {
      PillLabel(
        text: badge.text, tone: .run, leadingDot: badge.working ? Palette.run : nil,
        mark: badge.warning.map { (BackgroundWaitWarning.mark($0), Palette.tone(BackgroundWaitWarning.tone)) },
        variant: .ctl(.column), open: open)
    }
    .buttonStyle(.plain)
    .accessibilityLabel(badge.spoken)
    .accessibilityIdentifier("header.background")
    .popover(isPresented: $open, arrowEdge: .top) {
      // Zwykła szerokość = popover (sufit wysokości); wąska = arkusz od połowy ekranu — skończeni agenci są
      // zwinięci, więc i przebieg workflow mieści się zwykle w połowie (pełna wysokość gestem).
      BackgroundTasksPanel(
        store: store, sessionId: sessionId, ceiling: sizeClass == .regular ? PopoverLayout.ceiling : nil,
        openInPanel: panelFits ? { openPanelAfterDismiss = true; open = false } : nil)
        .dismissOnEscape { open = false }
        .popoverSheetChrome(title: UICopy.popoverBackgroundTitle)
        .popoverSurface()
        .presentationCompactAdaptation(.sheet)
        .onDisappear {
          guard openPanelAfterDismiss else { return }
          openPanelAfterDismiss = false
          // Panel otwiera się na sekcji W TLE — to ten sam widok, z którego człowiek przyszedł.
          navigation.inspector.anchors[sessionId] = InspectorModel.backgroundAnchor
          navigation.toggleInspector(store.state)
        }
    }
  }
}
#endif
