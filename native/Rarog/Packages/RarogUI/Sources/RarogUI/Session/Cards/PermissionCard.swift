import RarogContract
import RarogCore
#if os(iOS)
import SwiftUI

// Karta zgody w transkrypcie. Właściciel: karty.

/// Karta zgody i planu: nagłówek ze słownika, pełna komenda (albo plan)
/// pismem stałej szerokości z przewijaniem zamiast ucinania (komenda powłoki w kolorach składni), jedna
/// stopka od lewej: Allow, Deny and the escalating option with its literal label (when the server gives one), in
/// one row when they fit; the escalating option wraps whole to the next row. The card stands in the message field's
/// frame (`cardSurface()`). Zgoda i eskalacja tylko
/// gestem — żaden klawisz ich nie daje; Esc z fokusem na karcie = „Odrzuć" (kontroler transkryptu).
/// Karta kanału zgód dokłada pola wejścia i ostrzeżenie o sandboksie pod komendą i zdanie stanu od serwera.
/// Karta bez zgody ma samo „Odrzuć” i zdanie; przycisku, który pokazuje coś w herdr, nie ma.
/// Karta kanału, której hook już nie słucha, nie ma żadnego przycisku i stoi bez stopki.
/// A card without an approve action that carries the session's live dialog card draws that card instead.
struct PermissionCardView: View {
  let card: PermissionCardModel
  let decide: (PermissionDecision) -> Void
  /// Opens the window with the whole input (``PermissionCardModel/fullInput``); the card block shows a preview.
  var showFullInput: () -> Void = {}
  @Environment(\.horizontalSizeClass) private var sizeClass
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.decisionDockCeiling) private var dockCeiling
  /// A key on the live dialog card that stands in place of this card without an approve action
  /// (``PermissionCardModel/live``).
  var press: (DialogKeyName) -> Void = { _ in }
  /// Opens the full operation of the live dialog card.
  var showOperation: () -> Void = {}
  @State private var commandHeight: CGFloat = 0

  /// The card's padding: `edge` above the header and below the buttons, `side` on both sides (a step narrower on the
  /// phone), and `gap` between the header, the block and the buttons, with no rule above the buttons.
  private static let edge: CGFloat = 14
  private static let gap: CGFloat = 10
  private var side: CGFloat { sizeClass == .regular ? 16 : 14 }

  var body: some View {
    if let live = card.live {
      LiveDialogCardView(
        card: live, press: press, showOperation: showOperation, warning: card.hookChannel ? card.sandboxWarning : nil)
    } else {
      permissionCard
    }
  }

  private var permissionCard: some View {
    // W doku (sufit) komenda, pola kanału i wycinek ekranu przewijają się między nagłówkiem a stopką
    // (`CardDockColumn`); bez sufitu karta stoi jak dotąd.
    CardDockColumn {
      header
    } content: {
      // Ostrzeżenie o wyłączonym sandboksie w doku otwiera przewijaną treść, nie stoi pod długimi polami: widać je
      // od razu. Nad stopką by nie weszło: przy piśmie dostępności samo z nagłówkiem i przyciskami przerasta sufit.
      if dockCeiling != nil, card.hookChannel, let warning = card.sandboxWarning {
        sandboxWarning(warning)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, side)
          .padding(.bottom, Self.gap)
      }
      command
      if hasConsentDetails { consentDetails }
      if card.approvalUnavailable != nil { denyOnly }
    } footer: {
      if let locked = card.lockedReason {
        Text(locked)
          .appFont(.footnote)
          .foregroundStyle(Color(uiColor: Palette.muted))
          .padding(.horizontal, side)
          .padding(.top, Self.gap)
          .fixedSize(horizontal: false, vertical: true)
      }
      if let hint = card.fullInputHint {
        // A long request: why the consent buttons below are greyed.
        Text(hint)
          .appFont(.footnote)
          .foregroundStyle(Color(uiColor: Palette.muted))
          .padding(.horizontal, side)
          .padding(.top, Self.gap)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("card.fullInputHint")
      }
      footer
      CardResultLine(text: card.error, isError: true, identifier: "card.error", side: side)
      CardResultLine(text: card.error == nil ? card.note : nil, isError: false, identifier: "card.note", side: side)
    }
    .cardSurface()
    .padding(.vertical, 8)
    // Fokus klawiatury i Esc obsługuje komórka transkryptu (`SessionViewController+KeysCards`): SwiftUI
    // `.focusable()` w komórce `UICollectionView` fokusu z klawiatury nie dostaje.
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("card.permission.\(card.permId)")
  }

  private var header: some View {
    // Jeden wiersz, w którym kurczy się tylko metadana (nigdy rodzaj ani zegar); przy piśmie
    // dostępności — stos bez ucinania.
    let layout = typeSize.isAccessibilitySize
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
      : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
    return layout {
      Text(card.eyebrow)
        .eyebrow(card.risky ? Palette.err : Palette.wait)
        .layoutPriority(2)
      meta
        .appFont(.footnote.monospaced())
        // W doku (sufit) metadana zostaje w jednej linii także przy piśmie dostępności: dwie linie ścieżki zjadały
        // miejsce treści pod sufitem; pełna ścieżka zostaje w etykiecie czytnika.
        .lineLimit(typeSize.isAccessibilitySize && dockCeiling == nil ? nil : 1)
        // Ryzykowna: nazwa narzędzia z przodu zostaje, kurczy się środek ścieżki (przy ucinaniu
        // od początku narzędzie znikało pierwsze w piśmie dostępności); sam katalog — koniec ścieżki zostaje.
        .truncationMode(card.risky ? .middle : .head)
        // Metadana bierze wolne miejsce przed `Spacer`.
        .layoutPriority(1)
      if !typeSize.isAccessibilitySize { Spacer(minLength: 4) }
      if let since = card.createdAt {
        TimelineView(.periodic(from: .now, by: 1)) { context in
          Text(RelativeTime.short(since: since, now: context.date))
            .appFont(.footnote.monospaced())
            .monospacedDigit()
            .foregroundStyle(Color(uiColor: Palette.muted2))
        }
        .layoutPriority(2)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, side)
    .padding(.top, Self.edge)
    .padding(.bottom, Self.gap)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(card.spokenHeader)
    .accessibilityAddTraits(.isHeader)
  }

  /// Metadana nagłówka: przy ryzykownej nazwa narzędzia pogrubiona w kolorze tekstu (słowo
  /// „ryzykowna" w etykiecie nie mówi, czego dotyczy zgoda), za nią katalog wyciszony.
  private var meta: Text {
    let path = Text(verbatim: card.cwd).foregroundStyle(Color(uiColor: Palette.muted))
    guard card.risky else { return path }
    let tool = Text(verbatim: card.toolName).fontWeight(.semibold).foregroundStyle(Color(uiColor: Palette.text))
    return Text("\(tool) \(path)")
  }

  /// Sufit bloku w liniach (10, szeroko 16) rośnie razem z pismem. Plan to treść do
  /// PRZECZYTANIA przed zgodą: dostaje wyższy sufit, nadal z przewijaniem i wskaźnikiem.
  private var maxLines: Int { CardBlockCeiling.lines(readable: card.plan, regular: sizeClass == .regular) }

  private var command: some View {
    // The line height at the view's text size, not the system's: the ceiling grows with the text it holds.
    let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
    let size = Fonts.text(.footnote, traits: traits, category: TextSizeCategory(typeSize)).pointSize
    let font = UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
    let ceiling = font.lineHeight * CGFloat(maxLines) + CommandBlockSurface.verticalInsets
    let visual = max(1, Int(((commandHeight - CommandBlockSurface.verticalInsets) / font.lineHeight).rounded()))
    return VStack(alignment: .leading, spacing: 4) {
      ScrollView(.vertical) {
        // The shell command in syntax colors, only here, in the command block (`commandBlockFill`); the text stays
        // character for character, so selection and the clipboard see the same as without color. No tokens: text ink.
        Text(SyntaxPaint.painted(card.command, syntax: card.commandSyntax))
          .appFont(.footnote.monospaced())
          .foregroundStyle(Color(uiColor: Palette.text))
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(CommandBlockSurface.inset)
          .fixedSize(horizontal: false, vertical: true)
          .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { commandHeight = $0 }
      }
      .scrollIndicators(.visible)
      .frame(height: commandHeight == 0 ? nil : min(commandHeight, ceiling))
      .commandBlock()
      .accessibilityLabel(UICopy.permissionCommandSpoken(card.command, plan: card.plan))
      .accessibilityIdentifier("card.command")
      if let full = card.fullInput {
        // A long input (decision 4): the block holds a preview, the window the whole text.
        Button(UICopy.consentShowFullInput(lines: full.lines), action: showFullInput)
          .appFont(.footnote)
          .buttonStyle(.borderless)
          .tint(Color(uiColor: Palette.text))
          .accessibilityIdentifier("card.showFullInput")
      } else if commandHeight > ceiling {
        Text(UICopy.commandClipped(shown: maxLines, total: visual))
          .appFont(.caption.monospaced())
          .foregroundStyle(Color(uiColor: Palette.muted))
      }
    }
    .padding(.horizontal, side)
  }

  /// A channel card shows its details only when one of them is visible: an empty stack would still add its top gap
  /// to the footer's own, doubling the space between the command block and the buttons. The sandbox warning counts
  /// here only outside the dock, where the details carry it.
  private var hasConsentDetails: Bool {
    guard card.hookChannel else { return false }
    return !card.consentFields.isEmpty || (dockCeiling == nil && card.sandboxWarning != nil)
      || card.planNote != nil || card.consentStatus != nil
  }

  /// Karta kanału: pola wejścia poza komendą, ostrzeżenie o wyłączonym sandboksie, zdanie stanu od serwera
  /// i — przy planie, który da się zatwierdzić — zdanie o powrocie do trybu sprzed planu.
  private var consentDetails: some View {
    VStack(alignment: .leading, spacing: 6) {
      ForEach(Array(card.consentFields.enumerated()), id: \.offset) { _, field in
        Text(UICopy.consentField(name: field.name, value: field.value))
          .appFont(.footnote.monospaced())
          .foregroundStyle(Color(uiColor: Palette.muted))
          .textSelection(.enabled)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("card.consentField")
      }
      if dockCeiling == nil, let warning = card.sandboxWarning { sandboxWarning(warning) }
      if let note = card.planNote {
        Text(note)
          .appFont(.footnote)
          .foregroundStyle(Color(uiColor: Palette.muted))
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("card.planNote")
      }
      if let status = card.consentStatus {
        Text(status)
          .appFont(.footnote)
          .foregroundStyle(Color(uiColor: Palette.muted))
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityIdentifier("card.consentStatus")
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.horizontal, side)
    .padding(.top, Self.gap)
  }

  private func sandboxWarning(_ warning: String) -> some View {
    Text(warning)
      .appFont(.footnote.weight(.semibold))
      .foregroundStyle(Color(uiColor: Palette.err))
      .fixedSize(horizontal: false, vertical: true)
      .accessibilityIdentifier("card.sandboxWarning")
  }

  private var denyOnly: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(card.approvalUnavailable ?? UICopy.denyOnly)
        .appFont(.body)
        .foregroundStyle(Color(uiColor: Palette.muted))
        .fixedSize(horizontal: false, vertical: true)
      if let screen = card.screen, !screen.isEmpty {
        ScreenBlockView(screen: screen)
      }
    }
    .padding(.horizontal, side)
    .padding(.top, Self.gap)
  }

  @ViewBuilder private var footer: some View {
    if card.lockedReason == nil, card.hasFooter {
      CardFooter(status: card.footerStatus, spacing: card.risky ? 24 : 8, style: .open(side: side)) {
        buttons
      }
    } else {
      Spacer().frame(height: Self.edge)
    }
  }

  @ViewBuilder private var buttons: some View {
    // Fail-closed: przy `canAllow == false` przycisk NIE ISTNIEJE.
    if let primary = card.primaryDecision {
      // Zgoda NIE jest `Button`: systemowy przycisk aktywuje też Spacja/Enter z fokusem klawiatury
      // (Full Keyboard Access), a zgoda nie wychodzi żadnym klawiszem.
      // Plan z ekranu niesie pod tytułem dosłowną opcję auto; plan kanału zgód ma sam tytuł „Zatwierdź plan”.
      // A long request before its window: greyed, without fill, like a disabled primary
      // action (`PrimaryButtonStyle`); the controller refuses the consent as well.
      let autoPlan = card.plan && !card.hookChannel
      let locked = card.consentAwaitsFullInput
      GestureOnlyButton(
        title: autoPlan ? "\(card.allowTitle)\n\(card.alwaysLabel ?? "")" : card.allowTitle,
        fill: locked ? .clear : Color(uiColor: Palette.run),
        text: Color(uiColor: locked ? Palette.muted2 : Palette.onState),
        stroke: locked ? Color(uiColor: Palette.border) : .clear,
        shape: .button,
        spoken: autoPlan ? "\(card.allowTitle): \(card.alwaysLabel ?? "")" : nil
      ) {
        decide(.allow)
      }
      .disabled(locked)
      .sensoryFeedback(.success, trigger: card.phase == .sending(primary))
      .accessibilityIdentifier("card.allow")
    }
    // „Odrzuć" — obrys, nigdy wypełnienie: odmowa nie jest głośniejsza od zgody (docs/design.md). Karta kanału
    // ma je tylko, póki hook czeka na decyzję.
    if card.canDeny {
      Button(UICopy.deny) {
        decide(.deny)
      }
      .buttonStyle(OutlineButtonStyle.danger)
      .sensoryFeedback(.impact, trigger: card.phase == .sending(.deny))
      .accessibilityIdentifier("card.deny")
    }
    // "Yes, and don't ask again…": its OWN button with the literal label — the person reads exactly what they
    // approve; the label wraps, never truncates. Gesture only as well. The quiet `sec` button after Deny, in the
    // pair's row when it fits, otherwise whole on the next row from the left (the footer wraps). It never stands
    // right beside Allow: without Deny it starts its own row. Two lines: the known head in bold, under it the rule's
    // scope in small type with shortened paths (`~`, `$TMPDIR`) in monospace; an unknown head or no scope — the
    // whole label on one line. VoiceOver reads the label literally.
    if card.primaryDecision != nil, !card.plan, let always = card.alwaysLabel {
      // Karta kanału: nagłówek apki, pod nim dosłowne zmiany z celem zapisu (etykieta z `UICopy.consentAlways`).
      let parts = card.hookChannel
        ? AlwaysLabelParts.Parts(head: UICopy.consentAlwaysHead, scope: always) : AlwaysLabelParts.split(always)
      let locked = card.consentAwaitsFullInput
      let button = GestureOnlyButton(
        title: parts?.head ?? always, fill: locked ? .clear : Color(uiColor: ControlGround.field.rest),
        text: Color(uiColor: locked ? Palette.muted2 : Palette.text),
        stroke: Color(uiColor: Palette.border), shape: .button, detail: parts?.scope,
        spoken: UICopy.alwaysSpoken(always)
      ) {
        decide(.allowAlways)
      }
      .disabled(locked)
      .sensoryFeedback(.success, trigger: card.phase == .sending(.allowAlways))
      .accessibilityIdentifier("card.allowAlways")
      if card.canDeny {
        button
      } else {
        button.cardFooterNewLine()
      }
    }
  }
}
#endif

extension PermissionCardModel {
  /// Stopka stoi, gdy ma przycisk albo wiersz stanu. Karta kanału, której hook już nie słucha (bez zgody i bez
  /// „Odrzuć”), stoi bez niej: pusta stopka z kreską wyglądałaby jak przycisk, który nie wczytał się.
  var hasFooter: Bool { primaryDecision != nil || canDeny || footerStatus != nil }

  /// Zdanie VoiceOver po przyjętej (200) zgodzie albo odmowie z tego urządzenia. Karta kanału mówi to samo co jej
  /// stopka (decyzja poszła), bo 200 nie znaczy, że hook odpowiedź odebrał; karta ekranowa — „Zatwierdzono.” albo
  /// „Odrzucono.”.
  func acceptedSpoken(_ choice: PermissionDecision) -> String {
    if hookChannel { return choice == .deny ? UICopy.consentDenySent : UICopy.consentAllowSent }
    return choice == .deny ? UICopy.deniedSpoken : UICopy.allowedSpoken
  }

  /// Zdanie informacyjne pod kartą po wyniku decyzji; `nil` = brak (błąd mówi `UICopy.decisionResult`). Karta kanału
  /// po 409 `conflict` zostaje (rdzeń, `finishDecision`), więc pod nią stoi „decyzja zapadła na innym urządzeniu”;
  /// karta ekranowa znika, a zdanie niesie jej ślad w transkrypcie.
  func decisionNote(_ outcome: DecisionOutcome) -> String? {
    hookChannel && outcome == .alreadyDecided ? UICopy.decidedElsewhere : nil
  }

  /// Wiersz stanu w miejscu stopki: co poszło, a po przyjęciu — na karcie ekranowej, że karta czeka na ekran,
  /// na karcie kanału, że decyzja z tego urządzenia poszła (stan kanału niesie `consentStatus`).
  /// `release` z apki nie wychodzi (kontroler go odrzuca), więc nie ma wiersza.
  var footerStatus: String? {
    switch phase {
    case .idle: return nil
    case let .sending(decision):
      switch decision {
      case .deny: return UICopy.denying
      case .allow: return UICopy.allowing
      case .allowAlways: return UICopy.allowingAlways(alwaysLabel ?? "")
      case .release: return nil
      }
    case let .sent(decision) where hookChannel && decision != .release:
      // Karta kanału: każda zgoda, także „zawsze”, to „zgoda wysłana” (200 nie znaczy, że hook ją odebrał).
      return decision == .deny ? UICopy.consentDenySent : UICopy.consentAllowSent
    case let .sent(decision):
      switch decision {
      case .deny: return UICopy.deniedWaiting
      case .allow: return UICopy.allowedWaiting
      case .allowAlways: return UICopy.allowedAlwaysWaiting(alwaysLabel ?? "")
      case .release: return nil
      }
    }
  }
}
