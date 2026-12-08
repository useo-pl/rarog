import RarogContract
@testable import RarogCore
import RarogTransport
@testable import RarogUI
import UIKit
import XCTest

/// Transkrypt od razu na dole przy przełączeniu sesji i po powrocie z tła, bez
/// dociągania i przewijania na dół. Prawdziwy `SessionViewController` w oknie
/// z samowymiarującymi komórkami. Właściciel: transkrypt.
@MainActor
final class TranscriptSettleTests: XCTestCase {
  /// Nowy ekran sesji z transkryptem w pamięci: po JEDNYM przebiegu układu okna (bez obracania pętli, czyli
  /// w pierwszej wyświetlonej klatce) lista stoi na dnie, a dalsze klatki już jej nie przesuwają.
  func testFreshScreenStandsAtBottomAfterOneLayoutPass() throws {
    let store = try SessionToastTests.makeStore(messages: 60)
    let (controller, window) = Self.host(store)
    defer { window.isHidden = true }
    window.layoutIfNeeded()
    let list = controller.collectionView!
    XCTAssertGreaterThan(list.contentSize.height, list.bounds.height * 2, "treść dłuższa niż ekran: \(list.contentSize)")
    XCTAssertLessThanOrEqual(abs(controller.distanceFromBottom()), 0.5, "na dnie po pierwszym układzie")
    let counters = controller.readingChrome.counters
    XCTAssertEqual(counters.renders, 1, "jeden render do pierwszej treści (transkrypt w pamięci)")
    XCTAssertGreaterThanOrEqual(counters.settles, 1, "dojście do dna przez `settleAtBottom`")
    XCTAssertLessThanOrEqual(counters.maxSettleTurns, SessionViewController.settleTurns, "wspólny limit pracy")
    XCTAssertLessThan(counters.bottomScrolls, 20, "bez rekursji przewijania: \(counters)")
    let offset = list.contentOffset.y
    Self.spin(0.3)
    window.layoutIfNeeded()
    XCTAssertEqual(list.contentOffset.y, offset, accuracy: 0.5, "po pierwszej klatce lista już nie jedzie")
    XCTAssertLessThanOrEqual(abs(controller.distanceFromBottom()), 0.5)
    let attachment = XCTAttachment(string: "liczniki po wejściu: \(controller.readingChrome.counters)")
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  /// Transkrypt wypadł z pamięci (więcej niż kilka sesji w obiegu): ekran wstaje ze szkieletem, a treść
  /// przychodzi strumieniem. Render, który przyniósł treść, stawia listę na dnie w tej samej turze pętli.
  func testTranscriptArrivingLaterLandsAtBottomInItsRender() throws {
    let store = try SessionToastTests.makeStore(messages: 1)
    store.dispatch(.viewSession("s2"))
    store.dispatch(.streamOpened(.session(id: "s2"), resumedWithCursor: false))
    let controller = SessionViewController(store: store, sessionId: "s2", drafts: ComposerDrafts())
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 834, height: 1194))
    window.rootViewController = controller
    window.isHidden = false
    defer { window.isHidden = true }
    window.layoutIfNeeded()
    let before = controller.readingChrome.counters.renders
    let body = (1...60).map { seq in
      let text = "Odpowiedź \(seq).\\n\\nDrugi akapit odpowiedzi, dość długi, żeby zawinął się i dał komórce kilka linii."
      return #"{"seq":\#(seq),"role":"assistant","at":"2026-10-06T10:00:00.000Z","blocks":[{"type":"text","text":"\#(text)"}]}"#
    }.joined(separator: ",")
    try SessionToastTests.frame(store, #"""
      {"type":"transcript-snapshot","sessionId":"s2","messages":[\#(body)],"pendingPermissions":[],"pendingQuestions":[]}
      """#, source: .session("s2"))
    for _ in 0..<100 where controller.readingChrome.counters.renders == before { Self.spin(0.01) }
    XCTAssertGreaterThan(controller.readingChrome.counters.renders, before, "render z treścią")
    XCTAssertEqual(store.state.transcriptPhase(for: "s2"), .content)
    let list = controller.collectionView!
    XCTAssertGreaterThan(list.contentSize.height, list.bounds.height * 2)
    XCTAssertLessThanOrEqual(abs(controller.distanceFromBottom()), 0.5, "dno w turze renderu z treścią")
  }

  /// Zejście w tło: iOS robi zrzuty przełącznika w obu motywach (cechy tam i z powrotem). Komórki się nie
  /// przebudowują, a po powrocie do tego samego motywu nic się nie dzieje — zaznaczenie tekstu zostaje.
  func testBackgroundThemeRoundTripKeepsCellsAndSelection() throws {
    defer { Self.resetPhase() }
    let store = try SessionToastTests.makeStore(messages: 3)
    let (controller, window) = Self.host(store)
    defer { window.isHidden = true }
    window.layoutIfNeeded()
    Self.spin(0.1)
    let text = try XCTUnwrap(Self.textViews(in: controller.collectionView).first, "tekst odpowiedzi w komórce")
    let shown = text.attributedText
    text.selectedRange = NSRange(location: 0, length: 5)
    let reconfigures = controller.readingChrome.counters.reconfigures

    TranscriptAppPhase.isBackground = { true }
    window.overrideUserInterfaceStyle = .light
    window.layoutIfNeeded()
    window.overrideUserInterfaceStyle = .dark
    window.layoutIfNeeded()
    TranscriptAppPhase.isBackground = { false }
    NotificationCenter.default.post(name: TranscriptAppPhase.foreground, object: nil)
    Self.spin(0.1)
    window.layoutIfNeeded()

    XCTAssertEqual(controller.readingChrome.counters.reconfigures, reconfigures, "ten sam motyw po powrocie: bez przebudowy")
    XCTAssertTrue(text.attributedText === shown || text.attributedText == shown, "ten sam tekst w komórce")
    XCTAssertEqual(text.selectedRange, NSRange(location: 0, length: 5), "zaznaczenie zostaje")
  }

  /// Realna zmiana motywu w tle (człowiek przełączył wygląd systemu) przebudowuje komórki RAZ, po powrocie;
  /// zmiana na wierzchu — od razu.
  func testRealThemeChangeRebuildsOnceOnReturn() throws {
    defer { Self.resetPhase() }
    let store = try SessionToastTests.makeStore(messages: 3)
    let (controller, window) = Self.host(store)
    defer { window.isHidden = true }
    window.layoutIfNeeded()
    let start = controller.readingChrome.counters.reconfigures

    TranscriptAppPhase.isBackground = { true }
    window.overrideUserInterfaceStyle = .light
    window.layoutIfNeeded()
    XCTAssertEqual(controller.readingChrome.counters.reconfigures, start, "w tle tylko znacznik")
    TranscriptAppPhase.isBackground = { false }
    NotificationCenter.default.post(name: TranscriptAppPhase.foreground, object: nil)
    XCTAssertEqual(controller.readingChrome.counters.reconfigures, start + 1, "po powrocie jedna przebudowa")
    NotificationCenter.default.post(name: TranscriptAppPhase.foreground, object: nil)
    XCTAssertEqual(controller.readingChrome.counters.reconfigures, start + 1, "drugi powrót bez zmian")

    window.overrideUserInterfaceStyle = .dark
    window.layoutIfNeeded()
    XCTAssertEqual(controller.readingChrome.counters.reconfigures, start + 2, "zmiana na wierzchu od razu")
  }

  /// Komórka tekstu: kolory ozdób markdownu (kreska cytatu) w tle się nie ruszają, a po powrocie idą od nowa
  /// tylko przy innym motywie niż ten, w którym je ustawiono.
  func testMessageCellDefersDecorationColorsInBackground() throws {
    defer { Self.resetPhase() }
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 400))
    window.overrideUserInterfaceStyle = .dark
    let root = UIViewController()
    window.rootViewController = root
    window.isHidden = false
    defer { window.isHidden = true }
    let style = MarkdownRenderer.Style(textColor: Palette.text, base: MarkdownRenderer.transcriptStyle, traits: root.traitCollection)
    let config = MessageContentConfiguration(
      voice: "agent", text: MarkdownCache().text("Akapit.\n\n> Cytat.\n", style: style), plate: false, dimmed: false,
      accessibilityIdentifier: "message.m1.0", accessibilityPrefix: nil)
    let view = config.makeContentView()
    view.frame = CGRect(x: 0, y: 0, width: 390, height: 300)
    root.view.addSubview(view)
    window.layoutIfNeeded()
    let dark = Self.rgba(Palette.border.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)).cgColor)
    let light = Self.rgba(Palette.border.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).cgColor)
    XCTAssertEqual(try Self.quoteBars(in: view), [dark])

    TranscriptAppPhase.isBackground = { true }
    window.overrideUserInterfaceStyle = .light
    window.layoutIfNeeded()
    XCTAssertEqual(try Self.quoteBars(in: view), [dark], "w tle kolory czekają")
    window.overrideUserInterfaceStyle = .dark
    window.layoutIfNeeded()
    TranscriptAppPhase.isBackground = { false }
    NotificationCenter.default.post(name: TranscriptAppPhase.foreground, object: nil)
    XCTAssertEqual(try Self.quoteBars(in: view), [dark], "ten sam motyw po powrocie")

    TranscriptAppPhase.isBackground = { true }
    window.overrideUserInterfaceStyle = .light
    window.layoutIfNeeded()
    TranscriptAppPhase.isBackground = { false }
    NotificationCenter.default.post(name: TranscriptAppPhase.foreground, object: nil)
    view.layoutIfNeeded()
    XCTAssertEqual(try Self.quoteBars(in: view), [light], "inny motyw po powrocie: nowe kolory")
  }

  /// Animowany skok „Przewiń na dół" z hostem dymka na ekranie: skok przestawia więzy
  /// dymka i planuje układ, a układ przy przypiętym transkrypcie schodził na dno BEZ animacji — w pół drogi.
  /// Układ w trakcie animacji nie stawia listy na dnie od razu; po końcu animacji lista stoi na dnie.
  func testAnimatedJumpIsNotCutByLayout() throws {
    let fixture = try SessionToastTests.make(messages: 40)
    defer { fixture.window.isHidden = true }
    let controller = fixture.controller
    let list = controller.collectionView!
    list.setContentOffset(.zero, animated: false)
    controller.pinned = false
    controller.updateJumpBar()
    SessionToastTests.layout(fixture)
    XCTAssertTrue(controller.readingChrome.jumpBar.isShown, "pasek „na dół” po odjechaniu od dna")
    let far = controller.distanceFromBottom()
    XCTAssertGreaterThan(far, 200, "lista daleko od dna")

    controller.jumpToBottom()
    XCTAssertTrue(controller.readingChrome.jumpAnimating, "animowany skok w toku")
    controller.view.setNeedsLayout()
    controller.view.layoutIfNeeded()
    XCTAssertGreaterThan(controller.distanceFromBottom(), far / 2, "układ w trakcie animacji nie skacze na dno")

    // Okno testu nie stoi na ekranie, więc lista może nie zgłosić końca animacji — wtedy kończy ją zapas 1 s.
    for _ in 0..<150 where controller.readingChrome.jumpAnimating { SessionToastTests.spin(0.02) }
    XCTAssertFalse(controller.readingChrome.jumpAnimating, "koniec animacji (albo zapas) kasuje flagę")
    SessionToastTests.layout(fixture)
    XCTAssertLessThanOrEqual(abs(controller.distanceFromBottom()), 0.5, "po animacji lista na dnie")
    XCTAssertTrue(controller.pinned)
  }

  // MARK: - Output arriving at the bottom

  /// An unpinned reader stays still while the agent writes below: a turn that opens with activity and a reply, a tool
  /// call, more calls folding into a series, a streamed reply growing and the same reply committed leave the top row
  /// of the screen where it was, at any distance from the bottom. A pinned transcript follows each of them down.
  func testOutputArrivingBelowKeepsUnpinnedReaderStill() throws {
    TranscriptMemory.positions.remember("s1", nil)
    defer { TranscriptMemory.positions.remember("s1", nil) }
    let reply = "A new reply.\\n\\nA second paragraph, long enough to wrap over a few lines on a narrow screen."
    let first = "A streamed reply, first sentence, long enough to wrap over two lines on a narrow screen. "
    let second = (1...6).map { "\\n\\nParagraph \($0) of the streamed reply, long enough to wrap over a few lines." }.joined()
    let tool = #"[{"type":"tool-call","toolName":"Shell","summary":"pnpm test","detail":"pnpm test","inputKind":"shell"}]"#
    // Each arrival: its frames, the rows it must have brought and the rows it must have taken away.
    let arrivals: [(String, [String], [String], [String])] = [
      ("turn start", [
        #"{"type":"activity","sessionId":"s1","kind":"tool","toolName":"Shell","summary":"pnpm test"}"#,
        Self.message(41, #"[{"type":"text","text":"\#(reply)"}]"#),
      ], ["m41.0"], []),
      ("tool call", [Self.message(42, tool)], ["m42.0"], []),
      ("series folds", [Self.message(43, tool), Self.message(44, tool)], ["r42", "m44.0"], ["m42.0", "m43.0"]),
      ("streamed reply", [#"{"type":"delta","sessionId":"s1","text":"\#(first)"}"#], ["open"], []),
      ("streamed reply grows", [#"{"type":"delta","sessionId":"s1","text":"\#(second)"}"#], ["open"], []),
      ("streamed reply committed", [Self.message(45, #"[{"type":"text","text":"\#(first)\#(second)"}]"#)], ["m45.0"], ["open"]),
    ]
    for size in [DecisionDockTests.phone, DecisionDockTests.pad] {
      let places: [(CGFloat, Bool)] = [(0, false), (60, false), (150, false), (300, false), (600, false), (150, true)]
      for (distance, lifted) in places {
        TranscriptMemory.positions.remember("s1", nil)
        let label = "\(Int(size.width))pt \(distance == 0 ? "pinned" : "\(Int(distance))pt up")\(lifted ? " keyboard" : "")"
        let fixture = try DecisionInTranscriptTests.make(size: size, messages: 40)
        defer { fixture.window.isHidden = true }
        let controller = fixture.controller
        let list = controller.collectionView!
        let lift = lifted ? TranscriptUnderFootTests.liftFoot(controller) : nil
        defer { lift?.isActive = false }
        Self.settle(fixture)
        if distance > 0 {
          list.setContentOffset(CGPoint(x: 0, y: list.contentOffset.y - distance), animated: false)
          controller.endGestureOnList()
          Self.settle(fixture)
        }
        XCTAssertEqual(controller.pinned, distance == 0, "\(label): pin after the gesture")
        guard let (top, topY) = DecisionDockTests.topRow(controller) else {
          XCTFail("\(label): no top row")
          continue
        }
        let offset = list.contentOffset.y
        for (index, (name, frames, brought, taken)) in arrivals.enumerated() {
          let counters = controller.readingChrome.counters
          if index == 0 { try DecisionDockTests.session(fixture, state: "running") }
          for json in frames { try SessionToastTests.frame(fixture.store, json, source: .session("s1")) }
          for _ in 0..<200 where controller.readingChrome.counters.renders == counters.renders { Self.spin(0.01) }
          Self.settle(fixture)
          let ids = Set(controller.dataSource.snapshot().itemIdentifiers)
          XCTAssertTrue(ids.isSuperset(of: brought), "\(label) \(name): rows \(brought) shown")
          XCTAssertTrue(ids.isDisjoint(with: taken), "\(label) \(name): rows \(taken) gone")
          let after = controller.readingChrome.counters
          let movers = "pinned \(controller.pinned), bottom scrolls +\(after.bottomScrolls - counters.bottomScrolls), "
            + "settles +\(after.settles - counters.settles)"
          if distance == 0 {
            XCTAssertLessThanOrEqual(abs(controller.distanceFromBottom()), 0.5, "\(label) \(name): at the bottom")
            continue
          }
          guard let y = DecisionDockTests.screenY(controller, top) else {
            XCTFail("\(label) \(name): top row left the screen (offset moved by \(list.contentOffset.y - offset) pt; \(movers))")
            continue
          }
          XCTAssertEqual(y, topY, accuracy: 0.5, "\(label) \(name): top row moved by \(y - topY) pt (\(movers))")
          XCTAssertEqual(
            list.contentOffset.y, offset, accuracy: 0.5,
            "\(label) \(name): offset moved by \(list.contentOffset.y - offset) pt (\(movers))")
          XCTAssertFalse(controller.pinned, "\(label) \(name): still unpinned")
        }
      }
    }
  }

  /// The reader scrolled back inside a long reply that is still streaming: more text and the reply's commit (the
  /// streamed row becomes the message's row) leave the screen where it was.
  func testStreamedReplyGrowingUnderUnpinnedReaderKeepsScreen() throws {
    TranscriptMemory.positions.remember("s1", nil)
    defer { TranscriptMemory.positions.remember("s1", nil) }
    let paragraph = "Paragraph of the streamed reply, long enough to wrap over a few lines on a narrow screen."
    let head = (1...60).map { "\\n\\n\($0). \(paragraph)" }.joined()
    let tail = (61...66).map { "\\n\\n\($0). \(paragraph)" }.joined()
    for size in [DecisionDockTests.phone, DecisionDockTests.pad] {
      TranscriptMemory.positions.remember("s1", nil)
      let label = "\(Int(size.width))pt"
      let fixture = try DecisionInTranscriptTests.make(size: size, messages: 10, state: "running")
      defer { fixture.window.isHidden = true }
      let controller = fixture.controller
      let list = controller.collectionView!
      try SessionToastTests.frame(fixture.store, #"{"type":"delta","sessionId":"s1","text":"Start.\#(head)"}"#, source: .session("s1"))
      Self.settle(fixture)
      XCTAssertLessThanOrEqual(abs(controller.distanceFromBottom()), 0.5, "\(label): pinned under the stream")
      // The reader goes back to 200 pt under the top of the streamed reply.
      let path = try XCTUnwrap(controller.dataSource.indexPath(for: "open"), "\(label): streamed row")
      let reply = try XCTUnwrap(list.layoutAttributesForItem(at: path)?.frame, "\(label): streamed row frame")
      list.setContentOffset(CGPoint(x: 0, y: reply.minY + 200 - list.adjustedContentInset.top), animated: false)
      controller.endGestureOnList()
      Self.settle(fixture)
      XCTAssertFalse(controller.pinned, "\(label): unpinned inside the reply")
      let top = list.contentOffset.y + list.adjustedContentInset.top
      XCTAssertLessThan(
        list.layoutAttributesForItem(at: path)?.frame.minY ?? .infinity, top, "\(label): the reply starts above the screen")
      let offset = list.contentOffset.y
      let steps: [(String, String, String)] = [
        ("stream grows", #"{"type":"delta","sessionId":"s1","text":"\#(tail)"}"#, "open"),
        ("reply committed", Self.message(11, #"[{"type":"text","text":"Start.\#(head)\#(tail)"}]"#), "m11.0"),
      ]
      for (name, json, row) in steps {
        let renders = controller.readingChrome.counters.renders
        try SessionToastTests.frame(fixture.store, json, source: .session("s1"))
        for _ in 0..<200 where controller.readingChrome.counters.renders == renders { Self.spin(0.01) }
        Self.settle(fixture)
        XCTAssertNotNil(controller.dataSource.indexPath(for: row), "\(label) \(name): row \(row) shown")
        XCTAssertEqual(
          list.contentOffset.y, offset, accuracy: 0.5,
          "\(label) \(name): offset moved by \(list.contentOffset.y - offset) pt (pinned \(controller.pinned))")
        XCTAssertFalse(controller.pinned, "\(label) \(name): still unpinned")
      }
    }
  }

  // MARK: - Pomocnicze

  private static func message(_ seq: Int, _ blocks: String) -> String {
    #"{"type":"message","sessionId":"s1","message":{"seq":\#(seq),"role":"assistant","at":"2026-10-06T10:00:00.000Z","blocks":\#(blocks)}}"#
  }

  /// The planned render and the screen's layout after a frame.
  private static func settle(_ fixture: DecisionDockTests.Fixture) {
    spin(0.1)
    for _ in 0..<3 {
      fixture.controller.view.setNeedsLayout()
      fixture.controller.view.layoutIfNeeded()
    }
  }

  private static func resetPhase() {
    TranscriptAppPhase.isBackground = { UIApplication.shared.applicationState == .background }
  }

  private static func host(_ store: RarogStore) -> (SessionViewController, UIWindow) {
    let controller = SessionViewController(store: store, sessionId: "s1", drafts: ComposerDrafts())
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 834, height: 1194))
    window.overrideUserInterfaceStyle = .dark
    window.rootViewController = controller
    window.isHidden = false
    return (controller, window)
  }

  private static func spin(_ seconds: TimeInterval) {
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
  }

  private static func textViews(in view: UIView) -> [UITextView] {
    view.subviews.flatMap { ($0 as? UITextView).map { [$0] } ?? textViews(in: $0) }
  }

  private static func quoteBars(in view: UIView) throws -> [String] {
    let manager = try XCTUnwrap(textViews(in: view).first?.textLayoutManager)
    var bars: [String] = []
    manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) { fragment in
      if let fragment = fragment as? MarkdownLayoutFragment, (fragment.decoration?.quoteDepth ?? 0) > 0 {
        let color = rgba(fragment.colors.quoteBar)
        if !bars.contains(color) { bars.append(color) }
      }
      return true
    }
    return bars
  }

  private static func rgba(_ color: CGColor) -> String {
    let srgb = color.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil) ?? color
    return (srgb.components ?? []).prefix(4).map { String(format: "%02X", Int(($0 * 255).rounded())) }.joined()
  }
}
