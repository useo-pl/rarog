@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// Geometria pola wiadomości na prawdziwym `ComposerView` w oknie (bez hosta apki i sieci).
@MainActor
final class ComposerLayoutTests: XCTestCase {
  /// Podpowiedź zaczyna się tam, gdzie zaczyna się wpisany tekst, więc kursor pustego pola stoi PRZED
  /// pierwszą literą, nie na niej. Tekst
  /// i kursor zaczynają się od wstawki kontenera plus marginesu fragmentu linii — także w największym piśmie.
  func testPlaceholderStartsWhereTypedTextStarts() throws {
    for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
      let (composer, window) = Self.host(category)
      defer { window.isHidden = true }
      let field = composer.textView
      let placeholder = try XCTUnwrap(Self.labels(in: composer).first { $0.text == UICopy.composerPlaceholder })
      let hint = placeholder.convert(placeholder.bounds, to: field)
      let caret = field.caretRect(for: field.beginningOfDocument)

      composer.text = "N"
      composer.layoutIfNeeded()
      let all = try XCTUnwrap(field.textRange(from: field.beginningOfDocument, to: field.endOfDocument))
      let typed = field.firstRect(for: all)

      XCTAssertEqual(hint.minX, typed.minX, accuracy: 1, "\(category.rawValue): podpowiedź tam, gdzie wpisany tekst")
      XCTAssertEqual(caret.minX, typed.minX, accuracy: 2, "\(category.rawValue): kursor pustego pola na początku tekstu")
      XCTAssertLessThanOrEqual(caret.midX, hint.minX + 1, "\(category.rawValue): kursor nie stoi na pierwszej literze")
    }
  }

  /// Pismo pola o 1 pt większe niż `subheadline` (16 pt w rozmiarze domyślnym), tekst i podpowiedź 14 pt od lewej
  /// krawędzi karty pola, prawa krawędź tekstu bez zmian.
  func testFieldTextIsCalloutAndStartsFourteenPointsFromCardEdge() throws {
    let (composer, window) = Self.host(.large)
    defer { window.isHidden = true }
    let field = composer.textView
    let card = try XCTUnwrap(field.superview, "karta pola")
    let placeholder = try XCTUnwrap(Self.labels(in: composer).first { $0.text == UICopy.composerPlaceholder })
    let callout = UIFont.preferredFont(forTextStyle: .callout, compatibleWith: window.traitCollection)
    XCTAssertEqual(placeholder.font.pointSize, callout.pointSize, accuracy: 0.01, "podpowiedź pismem pola")
    XCTAssertEqual(callout.pointSize, 16, accuracy: 0.01, "callout w rozmiarze domyślnym")
    XCTAssertEqual(placeholder.convert(placeholder.bounds, to: card).minX, 14, accuracy: 0.5, "podpowiedź 14 pt od karty")

    composer.text = "N"
    composer.layoutIfNeeded()
    XCTAssertEqual(field.font?.pointSize ?? 0, callout.pointSize, accuracy: 0.01, "wpisany tekst pismem pola")
    let all = try XCTUnwrap(field.textRange(from: field.beginningOfDocument, to: field.endOfDocument))
    let typed = field.convert(field.firstRect(for: all), to: card)
    XCTAssertEqual(typed.minX, 14, accuracy: 1, "wpisany tekst 14 pt od lewej krawędzi karty")
    XCTAssertEqual(card.bounds.maxX - field.convert(field.bounds, to: card).maxX, 10, accuracy: 0.5, "prawa krawędź pola bez zmian")
  }

  /// Podpowiedź idzie za szerokością pola w obie strony. Po chwilowym zwężeniu wraca do jednej linii, zamiast zostać
  /// złamana na starej szerokości i wystawać pod pole (druga linia na rzędzie kontrolek). W wąskim polu łamie się
  /// i mieści w polu.
  func testPlaceholderFollowsFieldWidth() throws {
    let (composer, window) = Self.host(.large)
    defer { window.isHidden = true }
    let field = composer.textView
    let placeholder = try XCTUnwrap(Self.labels(in: composer).first { $0.text == UICopy.composerPlaceholder })
    let line = placeholder.font.lineHeight

    for width: CGFloat in [700, 160, 700] {
      composer.frame.size.width = width
      composer.layoutIfNeeded()
      composer.layoutIfNeeded()
      let hint = placeholder.convert(placeholder.bounds, to: field)
      if width > 300 {
        XCTAssertLessThan(hint.height, line * 1.5, "\(width) pt: podpowiedź w jednej linii")
      } else {
        XCTAssertGreaterThan(hint.height, line * 1.5, "\(width) pt: podpowiedź łamie się w wąskim polu")
      }
      XCTAssertLessThanOrEqual(hint.maxX, field.bounds.maxX, "\(width) pt: podpowiedź nie wystaje w prawo")
      XCTAssertLessThanOrEqual(hint.maxY, field.bounds.maxY + 0.5, "\(width) pt: pole mieści całą podpowiedź")
    }
  }

  private static func host(_ category: UIContentSizeCategory) -> (ComposerView, UIWindow) {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 700))
    window.traitOverrides.preferredContentSizeCategory = category
    let composer = ComposerView(frame: window.bounds)
    window.addSubview(composer)
    window.isHidden = false
    composer.setNeedsLayout()
    composer.layoutIfNeeded()
    composer.layoutIfNeeded()
    return (composer, window)
  }

  /// Mikrofon w rzędzie kontrolek, 6 pt przed „Wyślij” (jak przyciski po lewej), a tekst idzie do krawędzi karty. „×” anulowania nie ma.
  func testMicStandsInRowBeforeSend() throws {
    let (composer, window) = Self.host(.large)
    defer { window.isHidden = true }
    let buttons = VoiceButtons()
    composer.installVoice(mic: buttons.mic, status: UIView())
    buttons.render(available: true, recording: false, enabled: true)
    composer.layoutIfNeeded()
    let field = composer.textView
    let card = try XCTUnwrap(field.superview, "karta pola")
    let send = try XCTUnwrap(Self.views(of: SendButton.self, in: composer).first)
    let mic = buttons.mic.convert(buttons.mic.bounds, to: card)
    let sendFrame = send.convert(send.bounds, to: card)
    XCTAssertEqual(mic.midY, sendFrame.midY, accuracy: 0.5, "mikrofon w rzędzie „Wyślij”")
    XCTAssertEqual(sendFrame.minX - mic.maxX, 6, accuracy: 0.5, "mikrofon 6 pt przed „Wyślij”, jak przyciski po lewej")
    XCTAssertGreaterThan(mic.minY, field.convert(field.bounds, to: card).maxY - 0.5, "mikrofon pod tekstem")
    XCTAssertEqual(card.bounds.maxX - field.convert(field.bounds, to: card).maxX, 10, accuracy: 0.5, "tekst do krawędzi karty")
    XCTAssertTrue(Self.views(of: UIButton.self, in: composer).allSatisfy { $0.accessibilityIdentifier != "composer.mic.cancel" }, "bez „×”")
    XCTAssertEqual(mic.size, sendFrame.size, "the mic plate is as big as Send")
    XCTAssertTrue(buttons.mic.point(inside: CGPoint(x: -1.5, y: -1.5), with: nil), "the touch target reaches 44 pt")
  }

  /// The voice agent button, the mic and Send stand side by side on the right: the same size, one centre line, the
  /// same gap. The agent button appearing or going moves neither the mic nor Send.
  func testVoiceAgentMicAndSendStandTogether() throws {
    let (composer, window) = Self.host(.large)
    defer { window.isHidden = true }
    let buttons = VoiceButtons()
    composer.installVoice(mic: buttons.mic, status: UIView())
    buttons.render(available: true, recording: false, enabled: true)
    let agent = composer.voiceAgentButton
    let send = composer.actionBar.sendButton
    let card = try XCTUnwrap(composer.textView.superview, "karta pola")
    func frame(_ view: UIView) -> CGRect { view.convert(view.bounds, to: card) }
    composer.layoutIfNeeded()
    let micAlone = frame(buttons.mic)
    let sendAlone = frame(send)

    agent.isHidden = false
    composer.layoutIfNeeded()
    let (a, m, s) = (frame(agent), frame(buttons.mic), frame(send))
    XCTAssertEqual(a.size, m.size, "the agent button as big as the mic")
    XCTAssertEqual(m.size, s.size, "the mic as big as Send")
    XCTAssertEqual(a.midY, m.midY, accuracy: 0.5, "one centre line")
    XCTAssertEqual(m.midY, s.midY, accuracy: 0.5, "one centre line")
    XCTAssertEqual(m.minX - a.maxX, s.minX - m.maxX, accuracy: 0.5, "the same gap agent–mic and mic–Send")
    XCTAssertGreaterThan(a.minX, card.bounds.midX, "the agent button in the right group")
    XCTAssertEqual(m.minX, micAlone.minX, accuracy: 0.5, "the mic stays when the agent button comes")
    XCTAssertEqual(s.minX, sendAlone.minX, accuracy: 0.5, "Send stays when the agent button comes")
    XCTAssertTrue(agent.point(inside: CGPoint(x: -1.5, y: -1.5), with: nil), "the touch target reaches 44 pt")

    agent.isHidden = true
    composer.layoutIfNeeded()
    XCTAssertEqual(frame(agent).width, 0, accuracy: 0.5, "hidden, it takes no room")
    XCTAssertEqual(frame(buttons.mic).minX, micAlone.minX, accuracy: 0.5, "the mic stays when the agent button goes")
  }

  /// The narrowest row: a 393 pt phone at the largest text size with the hide-keyboard button, the voice agent
  /// button, the mic and Send, and the model pill with a long label shortened for the phone. The pills give way and
  /// nothing in the row leaves the card.
  func testCrowdedPhoneRowStaysInsideTheCard() throws {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
    window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
    window.traitOverrides.userInterfaceIdiom = .phone
    window.traitOverrides.horizontalSizeClass = .compact
    let composer = ComposerView(frame: window.bounds)
    window.addSubview(composer)
    window.isHidden = false
    defer { window.isHidden = true }
    let label = ModelPillModel.compact("Opus 5 (1M) · xhigh · ultracode")
    XCTAssertEqual(label, "Opus · xhigh · ultracode", "the phone's pill drops the version and the window")
    let pills = UIHostingController(rootView: HStack(spacing: 6) {
      PillLabel(text: label, variant: .ctl(.field)).dynamicTypeSize(...PillLabel.barCeiling)
      PillLabel(text: "auto", tone: .wait, variant: .ctl(.field)).dynamicTypeSize(...PillLabel.barCeiling)
        .layoutPriority(1)
    })
    pills.view.backgroundColor = .clear
    composer.installControls(pills.view)
    let buttons = VoiceButtons()
    composer.installVoice(mic: buttons.mic, status: UIView())
    buttons.render(available: true, recording: false, enabled: true)
    composer.actionBar.hideKeyboardButton.isHidden = false
    composer.voiceAgentButton.isHidden = false
    for _ in 0..<3 {
      composer.setNeedsLayout()
      composer.layoutIfNeeded()
    }
    let card = try XCTUnwrap(composer.textView.superview, "field card")
    XCTAssertEqual(card.convert(card.bounds, to: window).minX, 8, accuracy: 0.5, "the phone's card 8 pt from the edge")
    let shown = composer.actionBar.arrangedSubviews.filter { !$0.isHidden && $0.bounds.width > 0 }
    XCTAssertGreaterThanOrEqual(shown.count, 6, "paperclip, pills, keyboard, voice agent, mic and Send: \(shown)")
    for view in shown {
      let frame = view.convert(view.bounds, to: card)
      XCTAssertGreaterThanOrEqual(frame.minX, -0.5, "\(view): inside the card on the left")
      XCTAssertLessThanOrEqual(frame.maxX, card.bounds.maxX + 0.5, "\(view): inside the card on the right")
      XCTAssertLessThanOrEqual(frame.maxY, card.bounds.maxY + 0.5, "\(view): inside the card at the bottom")
    }
    let send = composer.actionBar.sendButton.convert(composer.actionBar.sendButton.bounds, to: card)
    XCTAssertEqual(send.width, SendButton.side, accuracy: 0.5, "Send keeps its size")
  }

  /// Serwer bez dyktowania: schowany mikrofon nie zajmuje miejsca w rzędzie, a po sondzie wraca w pełnym rozmiarze.
  /// Szerokość 999 jak „Schowaj klawiaturę”: sztywna szerokość biła się z zerem schowanego elementu stosu.
  func testHiddenMicTakesNoRoomInRow() throws {
    let (composer, window) = Self.host(.large)
    defer { window.isHidden = true }
    let buttons = VoiceButtons()
    composer.installVoice(mic: buttons.mic, status: UIView())
    composer.layoutIfNeeded()
    XCTAssertEqual(buttons.mic.frame.width, 0, accuracy: 0.5, "schowany przy instalacji")
    // Własna szerokość mikrofonu, nie `UISV-hiding` stosu (szerokość 0, też na mikrofonie).
    let widths = buttons.mic.constraints.filter { $0.firstAttribute == .width && $0.secondItem == nil }
    let micWidth = try XCTUnwrap(widths.first { $0.constant == VoiceButtons.side }, "\(widths)")
    XCTAssertLessThan(micWidth.priority, .required, "szerokość ustępuje zeru schowanego elementu stosu: \(widths)")

    for (available, width) in [(true, VoiceButtons.side), (false, 0.0), (true, VoiceButtons.side)] {
      buttons.render(available: available, recording: false, enabled: true)
      composer.layoutIfNeeded()
      XCTAssertEqual(buttons.mic.frame.width, width, accuracy: 0.5, "dostępne: \(available)")
    }
  }

  /// A wide iPad field whose model label arrives after the first layout (the session's model, the server's model
  /// labels): the pills' host, sized from its content like the session screen's (`installComposerPills`), grows with
  /// the label, so the model pill keeps its text and is not squeezed to a sliver beside the mode pill.
  func testModelPillKeepsItsTextWhenTheLabelArrivesLate() throws {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1_024, height: 768))
    window.traitOverrides.userInterfaceIdiom = .pad
    window.traitOverrides.horizontalSizeClass = .regular
    let composer = ComposerView(frame: window.bounds)
    window.addSubview(composer)
    window.isHidden = false
    defer { window.isHidden = true }
    let label = LatePillLabel()
    let host = UIHostingController(rootView: LatePills(label: label))
    host.sizingOptions = [.intrinsicContentSize]
    host.safeAreaRegions = []
    host.view.backgroundColor = .clear
    composer.installControls(host.view)
    let settle = {
      for _ in 0..<3 {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        composer.setNeedsLayout()
        composer.layoutIfNeeded()
      }
    }
    settle()
    var widths: [String: CGFloat] = [:]
    for text in ["", "Opus", "Opus 5 (1M) · xhigh · ultracode", "Fable 5.1 · high"] {
      label.text = text
      settle()
      let needed = host.sizeThatFits(in: CGSize(width: CGFloat.greatestFiniteMagnitude, height: 44)).width
      XCTAssertGreaterThanOrEqual(
        host.view.bounds.width, needed - 0.5, "the pills' host is as wide as its content for \"\(text)\"")
      widths[text] = host.view.bounds.width
    }
    // The label change reached the pills: the long label's host is wider than the empty one's.
    XCTAssertGreaterThan(widths["Opus 5 (1M) · xhigh · ultracode"] ?? 0, (widths[""] ?? 0) + 100, "\(widths)")
  }

  private static func views<T: UIView>(of type: T.Type, in view: UIView) -> [T] {
    view.subviews.flatMap { ($0 as? T).map { [$0] } ?? [] + views(of: type, in: $0) }
  }

  private static func labels(in view: UIView) -> [UILabel] {
    view.subviews.flatMap { ($0 as? UILabel).map { [$0] } ?? [] + labels(in: $0) }
  }
}

/// The model label of the late-label test: it changes after the pills are laid out.
@MainActor
@Observable
private final class LatePillLabel {
  var text = ""
}

/// The composer's pills as `ComposerPills` lays them out: the model pill, then the mode pill that does not give way.
private struct LatePills: View {
  let label: LatePillLabel

  var body: some View {
    HStack(spacing: 6) {
      PillLabel(text: label.text, variant: .ctl(.field)).dynamicTypeSize(...PillLabel.barCeiling)
      PillLabel(text: "auto", tone: .wait, variant: .ctl(.field)).dynamicTypeSize(...PillLabel.barCeiling)
        .layoutPriority(1)
    }
  }
}
