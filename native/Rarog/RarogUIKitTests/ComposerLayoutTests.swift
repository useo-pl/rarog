import RarogContract
@testable import RarogCore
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
  /// button, the mic and Send, and the model pill with a long label. The pills step down their ladder and nothing in
  /// the row leaves the card.
  func testCrowdedPhoneRowStaysInsideTheCard() throws {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
    window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
    window.traitOverrides.userInterfaceIdiom = .phone
    window.traitOverrides.horizontalSizeClass = .compact
    let composer = ComposerView(frame: window.bounds)
    window.addSubview(composer)
    window.isHidden = false
    defer { window.isHidden = true }
    let label = RowPillLabel()
    label.text = "Opus 5 (1M) · xhigh · ultracode"
    composer.installControls(ComposerPillsSlot(rootView: RowPills(label: label)))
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

  // MARK: - The pills' width

  /// The row narrows for a moment (a fold, a rotation, a panel opening) and widens again with the same text: the
  /// pills come back to their full width instead of keeping the width they were squeezed to. In a 150 pt row they
  /// keep at least the last form of their ladder, the mode pill alone, so no capsule is cut or drawn empty. One size
  /// class throughout, so the text never changes.
  func testPillsReturnToTheirFullWidthAfterTheRowNarrowed() throws {
    let lastRung = UIHostingController(rootView: PillLabel(text: "auto", tone: .wait, variant: .ctl(.field))
      .dynamicTypeSize(...PillLabel.barCeiling)).sizeThatFits(in: CGSize(width: 400, height: 200)).width
    for idiom in [UIUserInterfaceIdiom.phone, .pad] {
      let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1_000, height: 768))
      window.traitOverrides.userInterfaceIdiom = idiom
      window.traitOverrides.horizontalSizeClass = .regular
      let composer = ComposerView(frame: window.bounds)
      window.addSubview(composer)
      window.isHidden = false
      defer { window.isHidden = true }
      let label = RowPillLabel()
      label.text = "Opus 5.5 · high"
      let slot = ComposerPillsSlot(rootView: RowPills(label: label))
      composer.installControls(slot)
      let (host, item): (UIView, UIView) = (slot.host.view, slot)
      let layout = { (width: CGFloat) in
        composer.frame.size.width = width
        for _ in 0..<3 {
          RunLoop.main.run(until: Date().addingTimeInterval(0.05))
          composer.setNeedsLayout()
          composer.layoutIfNeeded()
        }
      }
      layout(951)
      let around = composer.bounds.width - composer.actionBar.bounds.width
      for width in [951, 150 + around, 951] {
        layout(width)
        if width > 900 {
          let needed = Self.fitting(host)
          XCTAssertGreaterThanOrEqual(host.bounds.width, needed - 0.5, "\(idiom.rawValue), \(width) pt: the full width")
        } else {
          XCTAssertEqual(composer.actionBar.bounds.width, 150, accuracy: 0.5, "\(idiom.rawValue): a 150 pt row")
          XCTAssertGreaterThanOrEqual(item.bounds.width, lastRung - 0.5, "\(idiom.rawValue), 150 pt row: the last rung")
          XCTAssertGreaterThanOrEqual(host.bounds.width, lastRung - 0.5, "\(idiom.rawValue), 150 pt row: the content")
        }
      }
    }
  }

  /// A new label at a constant width (another model, effort and ultracode) reaches the row: the pills grow with it.
  func testPillsFollowANewLabelAtTheSameWidth() throws {
    let fixture = try Self.pillsFixture()
    defer { fixture.close() }
    Self.resize(fixture, 1_024)
    let host = try Self.pillsHost(fixture)
    let before = host.view.bounds.width
    try Self.session(fixture.store, #""model":"claude-opus-5[1m]","effort":"xhigh","ultracode":true,"herdrMode":"auto""#)
    Self.resize(fixture, 1_024)
    let needed = Self.fitting(host.view)
    XCTAssertGreaterThanOrEqual(host.view.bounds.width, needed - 0.5, "the pills as wide as the new label")
    XCTAssertGreaterThan(host.view.bounds.width, before + 40, "the longer label made the pills wider")
  }

  /// The folded Duo's width (466 pt): both pills readable. Draws the composer for the eye
  /// (`RAROG_SCREENSHOT_DIR`, the test's attachment).
  func testFoldedWidthShowsBothPills() throws {
    let fixture = try Self.pillsFixture()
    defer { fixture.close() }
    fixture.window.traitOverrides.userInterfaceIdiom = .phone
    fixture.window.traitOverrides.horizontalSizeClass = .compact
    Self.resize(fixture, 466)
    let host = try Self.pillsHost(fixture)
    XCTAssertGreaterThanOrEqual(host.view.bounds.width, Self.fitting(host.view) - 0.5, "466 pt: the full pair fits")
    let composer = fixture.composer
    let image = UIGraphicsImageRenderer(bounds: composer.convert(composer.bounds, to: fixture.window)).image {
      fixture.window.layer.render(in: $0.cgContext)
    }
    let attachment = XCTAttachment(image: image)
    attachment.name = "composer-pills-466"
    attachment.lifetime = .keepAlways
    add(attachment)
    if let dir = ProcessInfo.processInfo.environment["RAROG_SCREENSHOT_DIR"], !dir.isEmpty {
      let url = URL(fileURLWithPath: dir).appending(path: "composer-pills-466.png")
      try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      try XCTUnwrap(image.pngData(), "PNG").write(to: url)
    }
  }

  /// The session screen with its pills (`installComposerPills`) for a session on Opus 5.5, effort high, mode auto.
  private static func pillsFixture() throws -> CommandSuggestionsKeysTests.Fixture {
    let fixture = try CommandSuggestionsKeysTests.Fixture(state: "waiting-input", pills: true)
    fixture.controller.view.endEditing(true)
    try session(fixture.store, #""model":"claude-opus-5-5","effort":"high","herdrMode":"auto""#)
    resize(fixture, fixture.window.bounds.width)
    return fixture
  }

  /// The list frame for session `s1` with the given extra fields.
  private static func session(_ store: RarogStore, _ extra: String) throws {
    let json = #"""
      {"type":"sessions-snapshot","sessions":[{"id":"s1","cwd":"/Users/demo/project","title":"project",
       "state":"waiting-input","stateSince":"2026-10-17T10:00:00.000Z","createdAt":"2026-10-17T10:00:00.000Z",
       "lastActivityAt":"2026-10-17T10:00:00.000Z",\#(extra)}]}
      """#
    let event = try EventDecoder.decode(Data(json.utf8)).get().event
    store.dispatch(.frame(event, source: .global, cursor: nil))
  }

  /// The window at the given width, laid out until SwiftUI and the row agree.
  private static func resize(_ fixture: CommandSuggestionsKeysTests.Fixture, _ width: CGFloat) {
    fixture.window.frame.size.width = width
    for _ in 0..<4 {
      RunLoop.main.run(until: Date().addingTimeInterval(0.05))
      fixture.controller.view.setNeedsLayout()
      fixture.controller.view.layoutIfNeeded()
    }
  }

  /// The hosting controller of the pills: the child of the session screen whose view stands in the composer row.
  private static func pillsHost(_ fixture: CommandSuggestionsKeysTests.Fixture) throws -> UIViewController {
    try XCTUnwrap(
      fixture.controller.children.first { $0.view.isDescendant(of: fixture.composer.actionBar) }, "the pills' host")
  }

  /// The width the pills' SwiftUI content asks for with no limit.
  private static func fitting(_ hostView: UIView) -> CGFloat {
    hostView.sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: 200)).width
  }

  private static func views<T: UIView>(of type: T.Type, in view: UIView) -> [T] {
    view.subviews.flatMap { ($0 as? T).map { [$0] } ?? [] + views(of: type, in: $0) }
  }

  private static func labels(in view: UIView) -> [UILabel] {
    view.subviews.flatMap { ($0 as? UILabel).map { [$0] } ?? [] + labels(in: $0) }
  }
}

/// The model label of the pills below.
@MainActor
@Observable
private final class RowPillLabel {
  var text = ""
}

/// The composer's pills as `ComposerPills` lays them out: the model pill on its ladder, then the mode pill that does
/// not give way.
private struct RowPills: View {
  let label: RowPillLabel

  var body: some View {
    let model = ModelPillModel(text: label.text, spoken: label.text, unknown: false)
    HStack(spacing: 0) {
      PillLadder(forms: model.ladder(modeShown: true)) { text in
        PillLabel(text: text, variant: .ctl(.field)).padding(.trailing, ComposerPills.gap)
      }
      .dynamicTypeSize(...PillLabel.barCeiling)
      PillLabel(text: "auto", tone: .wait, variant: .ctl(.field)).dynamicTypeSize(...PillLabel.barCeiling)
        .fixedSize(horizontal: true, vertical: false).layoutPriority(1)
    }
  }
}
