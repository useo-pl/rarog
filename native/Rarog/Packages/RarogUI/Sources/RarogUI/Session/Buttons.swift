#if os(iOS)
import GameController
import RarogContract
import RarogCore
import SwiftUI

// Przyciski kart i wierszy: zgoda wyłącznie gestem i style obrysu/wypełnienia.
// Wspólne dla obszarów; zmiana istniejącego stylu = zmiana u wszystkich.

/// Geometry of a text button: 36 pt visible (32 pt small), a 44 pt target — the missing points above and below the
/// shape are a transparent band that takes the touch (`ControlMetrics.TextButton`).
enum FootButtonMetrics {
  static let visible: CGFloat = ControlMetrics.TextButton.height
  static let touchSlack: CGFloat = ControlMetrics.slack(for: visible)
  static let horizontalPadding: CGFloat = ControlMetrics.TextButton.horizontalPadding
  /// The small button's side padding.
  static let smallHorizontalPadding: CGFloat = 12
  /// Odstęp tekstu od obrysu, gdy długa etykieta łamie się na linie.
  static let verticalPadding: CGFloat = 6
  /// The inside of a two-line button (the "always" option on the consent card: head and scope).
  static let tileHorizontalPadding: CGFloat = 12
  static let tileVerticalPadding: CGFloat = 8
}

/// The size of a text button: regular 36 pt or small 32 pt visible, both with a 44 pt target.
enum TextButtonSize: Sendable {
  case regular
  case sm

  var visible: CGFloat {
    self == .sm ? ControlMetrics.TextButton.smallHeight : ControlMetrics.TextButton.height
  }

  var horizontalPadding: CGFloat {
    self == .sm ? FootButtonMetrics.smallHorizontalPadding : FootButtonMetrics.horizontalPadding
  }
}

extension Shape where Self == RoundedRectangle {
  /// A text button (`Radius.button`).
  static var button: RoundedRectangle { RoundedRectangle(cornerRadius: Radius.button, style: .continuous) }
}

/// The shape of a text button: the `button` rectangle, or a capsule for the keys of the live dialog card, which keep
/// the shape of keys. Fill, outline and the pointer reaction (`ButtonHover`) take the same shape.
struct FootButtonShape: InsettableShape {
  enum Kind: Sendable {
    case capsule
    case button
  }

  let kind: Kind
  private var insetAmount: CGFloat = 0

  init(_ kind: Kind) {
    self.kind = kind
  }

  func path(in rect: CGRect) -> Path {
    switch kind {
    case .capsule: Capsule().inset(by: insetAmount).path(in: rect)
    case .button: RoundedRectangle.button.inset(by: insetAmount).path(in: rect)
    }
  }

  func inset(by amount: CGFloat) -> FootButtonShape {
    var copy = self
    copy.insetAmount += amount
    return copy
  }
}

/// Przycisk zgody — reaguje WYŁĄCZNIE na gest (``ApprovalGate``): dotyk i klik wskaźnikiem przez
/// `onTapGesture`, VoiceOver przez domyślną akcję dostępności (dwukrotne stuknięcie). Tę samą akcję
/// wyzwala Spacja w Full Keyboard Access i VO+Spacja z klawiatury sprzętowej — system nie mówi skąd,
/// więc przy podłączonej klawiaturze (i zawsze bez VoiceOvera) akcja jest obsłużona i POMINIĘTA
/// (obsłużona, żeby system nie dosłał w jej miejsce syntetycznego dotyku), a czytnik słyszy dlaczego.
/// Nie przyjmuje fokusu klawiatury. Wskaźnik nad przyciskiem zmienia WYŁĄCZNIE wygląd (`ButtonHover`), aktywacja
/// zostaje przy geście.
struct GestureOnlyButton: View {
  let title: String
  let fill: Color
  let text: Color
  /// Outline (the escalating option on the consent card): a quiet button of the same rank as the decision.
  var stroke: Color = .clear
  /// A capsule (the keys of the live dialog card) or the `button` rectangle (decision cards).
  var shape: FootButtonShape.Kind = .capsule
  /// Drugi, drobny wiersz pod tytułem (zakres reguły kafla „zawsze”): tekst `caption`
  /// w `muted2`, ścieżki (``AlwaysLabelParts/scopeRuns(_:)``) pismem stałej szerokości w `muted`; `nil` = sam tytuł.
  var detail: String?
  /// Nazwa dostępna, gdy ma powiedzieć więcej niż napis; `nil` = napis.
  var spoken: String?
  /// Visible height of the shape; the touch target stays at least 44 pt (the key row of the live dialog card draws
  /// 44 pt capsules).
  var visibleHeight: CGFloat = FootButtonMetrics.visible
  /// Side padding of the label; `nil` = the text button's (the live dialog card's compact key row narrows it).
  var horizontalPadding: CGFloat?
  let action: () -> Void
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    let outline = FootButtonShape(shape)
    VStack(alignment: .leading, spacing: 1) {
      Text(title)
        .appFont(.subheadline.weight(.semibold))
        .foregroundStyle(text)
      if let detail {
        Text(Self.scope(detail, typeSize))
      }
    }
    // Długa etykieta (dosłowna opcja eskalująca) łamie się, nigdy nie jest ucinana.
    .multilineTextAlignment(.leading)
    .fixedSize(horizontal: false, vertical: true)
    .padding(
      .horizontal,
      horizontalPadding ?? (detail != nil ? FootButtonMetrics.tileHorizontalPadding : FootButtonMetrics.horizontalPadding))
    .padding(.vertical, detail != nil ? FootButtonMetrics.tileVerticalPadding : FootButtonMetrics.verticalPadding)
    .frame(minHeight: visibleHeight)
    .modifier(ButtonHover(kind: stroke == .clear ? .filled : .outline(stroke), enabled: true, shape: shape))
    .background(outline.fill(fill))
    .overlay(outline.strokeBorder(stroke, lineWidth: 1))
    .padding(.vertical, max(0, (44 - visibleHeight) / 2))
    .contentShape(Rectangle())
    .onTapGesture { activate(.touchOrPointer) }
    .focusable(false)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(spoken ?? title)
    .accessibilityAddTraits(.isButton)
    .accessibilityAction { activate(.accessibilityActivation) }
  }

  /// The rule's scope in runs: plain `caption` and a monospaced `caption` path, both in `muted`, because `muted2`
  /// drops below 4.5:1 on the control fill.
  private static func scope(_ detail: String, _ typeSize: DynamicTypeSize) -> AttributedString {
    var out = AttributedString()
    for run in AlwaysLabelParts.scopeRuns(detail) {
      var piece = AttributedString(run.text)
      piece.setAppFont(run.isPath ? .caption.monospaced() : .caption, typeSize)
      piece.swiftUI.foregroundColor = Color(uiColor: Palette.muted)
      out += piece
    }
    return out
  }

  private func activate(_ input: ApprovalInput) {
    let voiceOver = UIAccessibility.isVoiceOverRunning
    let keyboard = GCKeyboard.coalesced != nil
    if ApprovalGate.accepts(input, voiceOverRunning: voiceOver, hardwareKeyboard: keyboard) {
      action()
    } else if let refusal = ApprovalGate.refusalSpoken(input, voiceOverRunning: voiceOver, hardwareKeyboard: keyboard) {
      Announcer.shared.say(refusal)
    }
  }
}

/// Przycisk z obrysem: interfejs achromatyczny, reakcją na dotyk jest tło, nigdy skala. Pod wskaźnikiem
/// tło w kolorze obrysu 8 % (pod palcem 14 %), jak `.btn--deny:hover` w PWA.
struct OutlineButtonStyle: ButtonStyle {
  let color: Color
  var lineWidth: CGFloat = 1
  var size: TextButtonSize = .regular

  /// The `danger` variant: the error color's outline at 1.5 pt with the same ink ("Deny" on a decision card).
  static var danger: OutlineButtonStyle { OutlineButtonStyle(color: Color(uiColor: Palette.err), lineWidth: 1.5) }

  func makeBody(configuration: Configuration) -> some View {
    StyledButton(
      configuration: configuration, fill: color.opacity(configuration.isPressed ? 0.14 : 0), text: color, stroke: color,
      lineWidth: lineWidth, size: size, hover: configuration.isPressed ? nil : .outline(color))
  }
}

/// Akcja główna prezentacji („Uruchom" w formularzu, „Zatwierdź" w dymku modelu) — najwyżej jedna na prezentację.
/// Wypełnienie atramentem tekstu, achromatycznie: bursztyn należy do „Wyślij", a w formularzu znaczy tryb
/// auto. Dwie geometrie: na całą szerokość 44 pt albo w linii 36 pt (cel dotyku 44 pt). Wciśnięcie: krycie 0,8;
/// wskaźnik: `inkFill`. Wygaszona NIE ma wypełnienia — obrys `border` i etykieta `muted2`: wypełnienie `surface2`
/// z obrysem wyglądałoby jak czynny przycisk neutralny.
struct PrimaryButtonStyle: ButtonStyle {
  enum Size {
    case fullWidth
    case inline
  }

  var size: Size = .fullWidth
  @Environment(\.isEnabled) private var isEnabled

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .appFont(.subheadline.weight(.semibold))
      .foregroundStyle(Color(uiColor: isEnabled ? Palette.background : Palette.muted2))
      .multilineTextAlignment(.center)
      .padding(.horizontal, 16)
      .frame(maxWidth: size == .fullWidth ? .infinity : nil, minHeight: size == .fullWidth ? 44 : 36)
      .modifier(
        ButtonHover(kind: configuration.isPressed || !isEnabled ? nil : .inkFill, enabled: isEnabled, shape: .button))
      .background(
        RoundedRectangle.button.fill(
          Color(uiColor: Palette.text).opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0)))
      .overlay(RoundedRectangle.button.strokeBorder(Color(uiColor: Palette.border)).opacity(isEnabled ? 0 : 1))
      .frame(minHeight: 44)
      .contentShape(Rectangle())
  }
}

/// Neutralny przycisk stopki („Nowa sesja” na karcie stanu): wypełnienie `surface2` z kreską `border`,
/// jak `.btn--foot` w PWA — ciszej od decyzji obok (obrys w kolorze tekstu był równie głośny jak „Odrzuć").
/// Pod wskaźnikiem kreska w kolorze tekstu, jak `.btn:hover` w PWA.
/// Variants: `sec` stands on the control fill of its ground (`ControlGround`) with a faint `border` rim, `text` ink;
/// `ghost` has no fill and no rim, `muted` ink — the quietest action beside a main one (Cancel).
struct NeutralButtonStyle: ButtonStyle {
  enum Variant: Sendable {
    case standard
    case sec(ControlGround)
    case ghost
  }

  var variant: Variant = .standard
  var size: TextButtonSize = .regular

  func makeBody(configuration: Configuration) -> some View {
    let pressed = configuration.isPressed
    switch variant {
    case .standard:
      StyledButton(
        configuration: configuration,
        fill: pressed ? Color(uiColor: Palette.text).opacity(0.14) : Color(uiColor: Palette.surface2),
        text: Color(uiColor: Palette.text), stroke: Color(uiColor: Palette.border), size: size,
        hover: pressed ? nil : .neutral)
    case let .sec(ground):
      StyledButton(
        configuration: configuration, fill: Color(uiColor: pressed ? ground.selected : ground.rest),
        text: Color(uiColor: Palette.text), stroke: Color(uiColor: Palette.border), size: size,
        hover: pressed ? nil : .neutral)
    case .ghost:
      let ink = Color(uiColor: Palette.muted)
      StyledButton(
        configuration: configuration, fill: ink.opacity(pressed ? 0.14 : 0), text: ink, stroke: .clear, size: size,
        hover: pressed ? nil : .outline(ink))
    }
  }
}

/// Przycisk wypełniony kolorem stanu („Zatwierdź" na zieleni pracy). Pod wskaźnikiem domieszka tekstu 14 %, jak
/// `.btn--accent:hover` w PWA; wypełniony atramentem tekstu (akcja główna) bierze `hover: .inkFill`.
struct FilledButtonStyle: ButtonStyle {
  let fill: Color
  let text: Color
  var hover: ButtonHover.Kind = .filled
  var size: TextButtonSize = .regular

  func makeBody(configuration: Configuration) -> some View {
    StyledButton(
      configuration: configuration, fill: fill.opacity(configuration.isPressed ? 0.8 : 1), text: text, stroke: .clear,
      size: size, hover: configuration.isPressed ? nil : hover)
  }
}

private struct StyledButton: View {
  let configuration: ButtonStyleConfiguration
  let fill: Color
  let text: Color
  let stroke: Color
  var lineWidth: CGFloat = 1
  var size: TextButtonSize = .regular
  /// Reakcja na wskaźnik (`nil` pod palcem: wciśnięcie ma własne tło).
  var hover: ButtonHover.Kind?
  @Environment(\.isEnabled) private var enabled

  var body: some View {
    configuration.label
      .appFont(.subheadline.weight(.semibold))
      .foregroundStyle(text)
      .multilineTextAlignment(.leading)
      .padding(.horizontal, size.horizontalPadding)
      .padding(.vertical, FootButtonMetrics.verticalPadding)
      .frame(minHeight: size.visible)
      .modifier(ButtonHover(kind: hover, enabled: enabled, shape: .button))
      .background(RoundedRectangle.button.fill(fill))
      .overlay(RoundedRectangle.button.strokeBorder(stroke, lineWidth: lineWidth))
      .padding(.vertical, ControlMetrics.slack(for: size.visible))
      .contentShape(Rectangle())
      .opacity(enabled ? 1 : 0.4)
  }
}

/// Wskaźnik nad kapsułą przycisku: obrys
/// w kolorze → jego tło 8 %, wypełniony kolorem → domieszka tekstu 14 %, wypełniony atramentem tekstu → domieszka
/// tła 12 %, neutralny → kreska w kolorze tekstu.
/// Stoi na etykiecie PRZED wypełnieniem kapsuły: warstwa leży między wypełnieniem a napisem, nie na napisie.
/// Kształt warstwy = kształt przycisku (`shape`: kapsuła albo kafel „zawsze”).
/// Tylko wygląd: gest, fokus i bramka zgody (``ApprovalGate``) bez zmian.
struct ButtonHover: ViewModifier {
  enum Kind {
    case outline(Color)
    case filled
    /// Wypełnienie atramentem tekstu (akcja główna): domieszka tła (`HoverTokens.inkFillMix`).
    case inkFill
    case neutral
  }

  let kind: Kind?
  let enabled: Bool
  var shape: FootButtonShape.Kind = .capsule

  func body(content: Content) -> some View {
    let outline = FootButtonShape(shape)
    return RarogHoverReader(enabled: enabled && kind != nil) { hovered in
      content
        .background {
          if hovered, let kind {
            switch kind {
            case let .outline(color): outline.fill(color.opacity(HoverTokens.outlineTint))
            case .filled: outline.fill(Color(uiColor: Palette.text).opacity(HoverTokens.filledMix))
            case .inkFill: outline.fill(Color(uiColor: Palette.background).opacity(HoverTokens.inkFillMix))
            case .neutral: outline.strokeBorder(Color(uiColor: Palette.text), lineWidth: 1)
            }
          }
        }
    }
  }
}
#endif
