import RarogContract
@testable import RarogCore
import RarogTransport
@testable import RarogUI
import SwiftUI
import UIKit
import XCTest

/// Nagłówek sesji renderowany w oknie (ciemny motyw) i mierzony z pikseli — bez hosta apki i sieci.
/// Magazyn nie startuje, więc nic nie wychodzi do serwera.
@MainActor
final class HeaderChromeTests: XCTestCase {
  /// Szerokości kolumny: iPhone Air (420 pt) i kolumna szczegółu iPada Pro 11" obok listy 320 pt.
  private static let widths: [CGFloat] = [420, 514]

  /// Pierścień kontekstu zaczyna się, a kapsuła pigułki „↑ CLI" kończy 16 pt od krawędzi kolumny —
  /// tam, gdzie tekst transkryptu. Liczy się atrament, nie ramka: kreska pierścienia wystaje poza ramkę.
  func testStatusLineInkSitsOnHeaderInset() throws {
    for width in Self.widths {
      let (store, session) = try Self.store(session: #"""
        "branch":"main","ahead":271,"usage":{"contextTokens":24000,"contextLimit":200000},
        "cliUpdate":{"running":"2.1.290","installed":"2.1.292"}
        """#)
      let navigation = RarogNavigation(prefs: MemoryPreferences())
      let pixels = try XCTUnwrap(Self.render(
        SessionStatusBar(store: store, session: session).environment(navigation), width: width))
      attach(pixels, "linia-statusu-\(Int(width))")
      // Bez ostatnich 2 pt: tam stoi kreska pod linią, przez całą szerokość.
      let ink = try XCTUnwrap(pixels.ink(rows: 0..<(pixels.height - 6), threshold: 12), "linia statusu")
      XCTAssertEqual(ink.minX, HeaderMetrics.contentInset, accuracy: 0.5, "\(width) pt: pierścień od lewej")
      XCTAssertEqual(width - ink.maxX, HeaderMetrics.contentInset, accuracy: 0.5, "\(width) pt: pigułka od prawej")
    }
  }

  /// Wciśnięta zakładka nie dostaje prostokąta tła, bo błyskałby przy każdym tapnięciu. Odpowiedzią na palec jest
  /// delikatnie przygaszona etykieta, bez skali. Płytka bieżącej
  /// stoi też w spoczynku, więc pod palcem nic nie może się od niej odciąć mocniej.
  func testPressedTabHasNoBackgroundAndDimsLabel() throws {
    for tab in [
      ProjectTabModel(
        id: "t1", kind: .session, target: .session("t1"), label: "native", tone: .quiet, current: true, spoken: "native"),
      ProjectTabModel(
        id: "t2", kind: .session, target: .session("t2"), label: "Błędne informacje", tone: .quiet, current: false,
        spoken: "siostra"),
    ] {
      let rest = try XCTUnwrap(Self.render(TabPressLook(label: ProjectTabLabel(tab: tab, showsMark: false), pressed: false)))
      let pressed = try XCTUnwrap(Self.render(TabPressLook(label: ProjectTabLabel(tab: tab, showsMark: false), pressed: true)))
      attach(pressed, "zakladka-wcisnieta-\(tab.id)")
      // Cel dotyku poza treścią: pasy po bokach (treść zaczyna się 8 pt od brzegu) i nad płytką (zaczyna się 10 pt
      // pod górą celu). U siostry to tło kolumny; u bieżącej po bokach płytka, która pod palcem najwyżej przygasa.
      let probes = [CGPoint(x: 3, y: rest.heightPoints / 2), CGPoint(x: rest.widthPoints - 3, y: rest.heightPoints / 2),
                    CGPoint(x: rest.widthPoints / 2, y: 4)]
      for probe in probes {
        let before = RenderedPixels.distance(rest.color(at: probe), rest.background)
        XCTAssertLessThanOrEqual(
          RenderedPixels.distance(pressed.color(at: probe), pressed.background), before + 2,
          "\(tab.id): pod palcem bez dodatkowego tła w \(probe)")
        if !tab.current {
          XCTAssertLessThanOrEqual(before, 2, "\(tab.id): siostra bez tła w \(probe)")
        }
      }
      let restInk = rest.brightest
      let pressedInk = pressed.brightest
      XCTAssertLessThan(pressedInk, restInk - 20, "\(tab.id): etykieta przygasa pod palcem (\(pressedInk) z \(restInk))")
      XCTAssertGreaterThan(pressedInk, restInk / 2, "\(tab.id): przygaszenie jest delikatne (\(pressedInk) z \(restInk))")
    }
  }

  /// The pointer over a sibling tab: the label in the full text on the hover plate (`hoverFill`, white at 4 % without
  /// a rim), so hover never reads as the current tab. Stan wskaźnika przychodzi środowiskiem (`RarogHoverReader`
  /// w stylu).
  func testHoveredSiblingTabLightsLabelOnHoverPlate() throws {
    let tab = ProjectTabModel(
      id: "t2", kind: .session, target: .session("t2"), label: "siostra", tone: .working, current: false,
      spoken: "siostra")
    let rest = try XCTUnwrap(Self.render(ProjectTabLabel(tab: tab, showsMark: false)))
    let hovered = try XCTUnwrap(Self.render(
      ProjectTabLabel(tab: tab, showsMark: false).environment(\.rarogHovered, true)))
    attach(hovered, "zakladka-pod-wskaznikiem")
    var text: CGFloat = 0
    Palette.text.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)).getRed(nil, green: nil, blue: &text, alpha: nil)
    // Szare piksele: kwadracik „pracuje” ma pełną zieleń kropki listy, jaśniejszą od cichej etykiety.
    XCTAssertGreaterThan(
      hovered.brightestGray, rest.brightestGray + 40, "etykieta jaśnieje (\(rest.brightestGray) → \(hovered.brightestGray))")
    XCTAssertGreaterThanOrEqual(hovered.brightestGray, Int(text * 255) - 12, "pełny tekst")
    // Over the plate only the ground; on the label's axis by the edge (outside the content) the hover plate.
    let above = CGPoint(x: hovered.widthPoints / 2, y: 4)
    XCTAssertLessThanOrEqual(RenderedPixels.distance(hovered.color(at: above), hovered.background), 2, "nad płytką tło")
    let edge = CGPoint(x: 2, y: hovered.heightPoints / 2 + HeaderMetrics.tabLabelDrop)
    let plate = PaletteTokens.over(
      PaletteTokens.controlInk.dark, alpha: PaletteTokens.hoverFillAlpha.dark, on: PaletteTokens.background.dark)
    XCTAssertLessThanOrEqual(RenderedPixels.distance(hovered.color(at: edge), plate), 2, "the hover plate")
    // No rim: right at the plate's top edge the plate's own color, not a lighter line.
    let top = CGPoint(x: hovered.widthPoints / 2, y: TabTokens.plateTopInset + 0.4)
    XCTAssertLessThanOrEqual(RenderedPixels.distance(hovered.color(at: top), plate), 3, "hover without a rim")
    XCTAssertLessThanOrEqual(RenderedPixels.distance(rest.color(at: edge), rest.background), 2, "bez wskaźnika bez płytki")
  }

  /// Znak stanu przed etykietą zakładki stoi tylko przy „Rozróżniaj bez koloru" — na co dzień stan niesie
  /// kolor kafelka albo kwadracika. Bez znaku
  /// pierwszy atrament (kwadracik) stoi 8 pt od brzegu celu dotyku, czyli z paskiem (8 pt) na 16 pt od krawędzi
  /// kolumny.
  func testTabStateMarkOnlyWhenDifferentiatingWithoutColor() throws {
    for tone in [StatusTone.working, .waiting, .failed, .unread, .backgroundWait] {
      let tab = ProjectTabModel(
        id: "t", kind: .session, target: .session("t"), label: "Claude Code", tone: tone, current: true,
        spoken: "Claude Code")
      let plain = try XCTUnwrap(Self.render(ProjectTabLabel(tab: tab, showsMark: false)))
      let marked = try XCTUnwrap(Self.render(ProjectTabLabel(tab: tab, showsMark: true)))
      attach(marked, "zakladka-ze-znakiem-\(tone)")
      let all = 0..<plain.height
      let ink = Palette.tone(tone).resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
      XCTAssertGreaterThan(
        marked.count(rows: all, near: ink), plain.count(rows: all, near: ink) + 10,
        "\(tone): znak w kolorze stanu przy „Rozróżniaj bez koloru”")
      XCTAssertGreaterThan(marked.widthPoints, plain.widthPoints + 6, "\(tone): znak poszerza zakładkę")
      // Siostra (bez płytki): pierwszy atrament to kwadracik, 8 pt od brzegu celu.
      let sibling = ProjectTabModel(
        id: "t", kind: .session, target: .session("t"), label: "Claude Code", tone: tone, current: false,
        spoken: "Claude Code")
      let siblingPixels = try XCTUnwrap(Self.render(ProjectTabLabel(tab: sibling, showsMark: false)))
      let first = try XCTUnwrap(siblingPixels.ink(rows: 0..<siblingPixels.height, threshold: 12), "\(tone): kwadracik")
      XCTAssertEqual(first.minX, HeaderMetrics.tabLabelInset, accuracy: 1, "\(tone): kwadracik od brzegu celu")
    }
  }

  /// Zaproszenie do terminala: sam glif, bez napisu, który w największym piśmie
  /// spychałby „+" poza ekran. Wygaszone (`termEnabled: false`) ma atrament sióstr (`muted2`, ≥ 4,5:1) zamiast
  /// `idleInk` (audyt kontrastu: 2,77:1). Żadne zaproszenie nie ma znaku stanu: ani kafelka, ani
  /// kwadracika, a kreski pod glifem nie ma nigdzie.
  func testTerminalInviteIsGlyphWithAAInk() throws {
    var muted: CGFloat = 0
    Palette.muted2.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))
      .getRed(nil, green: nil, blue: &muted, alpha: nil)
    for enabled in [true, false] {
      let tab = ProjectTabModel(
        id: "terminal-invite", kind: .invite(enabled: enabled), target: nil, label: UICopy.terminalTabFallback,
        tone: .quiet, current: false, spoken: enabled ? UICopy.terminalInviteSpoken : UICopy.terminalOff)
      let pixels = try XCTUnwrap(Self.render(ProjectTabLabel(tab: tab, showsMark: false)))
      attach(pixels, "zaproszenie-\(enabled ? "czynne" : "wygaszone")")
      XCTAssertEqual(pixels.widthPoints, 44, accuracy: 1, "\(enabled): sam glif w celu 44 pt, bez napisu")
      XCTAssertGreaterThanOrEqual(pixels.brightest, Int(muted * 255) - 12, "\(enabled): atrament muted2, nie idleInk")
      // Cały atrament to glif (~14 pt): kwadracik z odstępem przed nim dałby co najmniej 30 pt, kreska — pas pod nim.
      let ink = try XCTUnwrap(pixels.ink(rows: 0..<pixels.height, threshold: 12), "\(enabled): glif")
      XCTAssertLessThan(ink.width, 20, "\(enabled): bez kwadracika przed glifem")
      XCTAssertLessThan(ink.maxY, pixels.heightPoints - 8, "\(enabled): bez kreski pod glifem")
    }
  }

  /// The current tab stands on the plate: a capsule over the tab's full width (with its "×"), from 8 pt under its top
  /// to 4 pt over its bottom, with a flat rim lighter than the plate along its whole edge; a sibling has no
  /// background, and no tab has a state underline.
  func testCurrentTabStandsOnPlateWithoutUnderline() async throws {
    let plate = Self.hex(Palette.tabPlate)
    for tone in [StatusTone.quiet, .working, .waiting] {
      let current = ProjectTabModel(
        id: "t1", kind: .session, target: .session("t1"), label: "Claude Code", tone: tone, current: true,
        spoken: "Claude Code")
      let close = TabCloseModel(tab: .session("t1"), glyph: .idle, label: "Zamknij panel w herdr")
      let pixels = try await Self.renderHosted(ProjectTabButton(tab: current, select: {}, close: close))
      attach(pixels, "zakladka-biezaca-\(tone)")
      XCTAssertEqual(pixels.heightPoints, 44, accuracy: 0.5, "cel dotyku 44 pt")
      // The plate's extent on the tab's middle column, rim included: the label stands only in the middle band.
      let x = Int(pixels.widthPoints / 2 * pixels.scale)
      let column = (0..<pixels.height).filter { RenderedPixels.distance(pixels.pixel(x, $0), pixels.background) > 2 }
      let top = CGFloat(try XCTUnwrap(column.first)) / pixels.scale
      let bottom = CGFloat(try XCTUnwrap(column.last) + 1) / pixels.scale
      XCTAssertEqual(top, TabTokens.plateTopInset, accuracy: 0.7, "\(tone): the plate 8 pt under the target's top")
      XCTAssertEqual(
        pixels.heightPoints - bottom, TabTokens.plateBottomInset, accuracy: 0.7, "\(tone): 4 pt over the bottom")
      // Inside the rim the plate's color; on the edge the flat rim, lighter than the plate and than the ground.
      let inside = CGPoint(x: pixels.widthPoints / 2, y: TabTokens.plateTopInset + 2.5)
      XCTAssertLessThanOrEqual(RenderedPixels.distance(pixels.color(at: inside), plate), 2, "\(tone): the plate inside")
      let mid = pixels.heightPoints / 2 + HeaderMetrics.tabLabelDrop
      for edge in [CGPoint(x: pixels.widthPoints / 2, y: TabTokens.plateTopInset + 0.4), CGPoint(x: 0.4, y: mid),
                   CGPoint(x: pixels.widthPoints - 0.4, y: mid)] {
        let rim = pixels.color(at: edge)
        XCTAssertGreaterThan(RenderedPixels.distance(rim, plate), 8, "\(tone): the rim at \(edge)")
        XCTAssertGreaterThan((rim >> 8) & 0xFF, (plate >> 8) & 0xFF, "\(tone): a light rim")
      }
      // The full width: inside the rim the plate reaches both sides on the label's axis; the corners are round.
      for x in [CGFloat(1.7), pixels.widthPoints - 1.7] {
        XCTAssertLessThanOrEqual(RenderedPixels.distance(pixels.color(at: CGPoint(x: x, y: mid)), plate), 2,
                                 "\(tone): płytka przy brzegu \(x)")
      }
      XCTAssertLessThanOrEqual(
        RenderedPixels.distance(pixels.color(at: CGPoint(x: 0.4, y: TabTokens.plateTopInset + 0.4)), pixels.background),
        2, "\(tone): a capsule, the corner is round")

      let sibling = ProjectTabModel(
        id: "t2", kind: .session, target: .session("t2"), label: "Claude Code", tone: tone, current: false,
        spoken: "Claude Code")
      let siblingPixels = try await Self.renderHosted(ProjectTabButton(tab: sibling, select: {}))
      XCTAssertLessThanOrEqual(
        RenderedPixels.distance(siblingPixels.color(at: CGPoint(x: 2, y: mid)), siblingPixels.background), 2,
        "\(tone): siostra bez płytki")
      // Pas pod treścią (dolne 8 pt celu, gdzie stała kreska): u siostry samo tło.
      let below = Int(((siblingPixels.heightPoints - 8) * siblingPixels.scale).rounded())..<siblingPixels.height
      XCTAssertEqual(siblingPixels.offBackground(row: below.lowerBound + 3, threshold: 6), 0, "\(tone): bez kreski")
      XCTAssertEqual(siblingPixels.offBackground(row: below.upperBound - 4, threshold: 6), 0, "\(tone): bez kreski")
    }
  }

  /// The square before a session tab's label has the color of the list's dot (`TabTokens.square`), the quiet one
  /// neutral.
  func testSquareCarriesStateColor() throws {
    for tone in [StatusTone.quiet, .working, .unread, .waiting, .failed, .backgroundWait] {
      let look = TabTokens.square(tone)
      let expected = PaletteTokens.over(look.color.dark, alpha: look.alpha.dark, on: PaletteTokens.background.dark)
      let tab = ProjectTabModel(
        id: "t", kind: .session, target: .session("t"), label: "Claude Code", tone: tone, current: false, spoken: "x")
      // Etykieta dłuższa niż cel 44 pt: przy krótszej treść stoi wyśrodkowana w celu, nie `tabLabelInset` od brzegu.
      let square = try XCTUnwrap(Self.render(ProjectTabLabel(tab: tab, showsMark: false)))
      attach(square, "kwadracik-\(tone)")
      let center = CGPoint(
        x: HeaderMetrics.tabLabelInset + TabTokens.squareSide / 2, y: square.heightPoints / 2 + HeaderMetrics.tabLabelDrop)
      XCTAssertLessThanOrEqual(RenderedPixels.distance(square.color(at: center), expected), 3,
                               "\(tone): kwadracik #\(String(expected, radix: 16)) ma " +
                               "#\(String(square.color(at: center), radix: 16))")
      let ink = try XCTUnwrap(square.ink(rows: 0..<square.height, threshold: 6), "\(tone): kwadracik")
      XCTAssertEqual(ink.minX, HeaderMetrics.tabLabelInset, accuracy: 0.7, "\(tone): kwadracik od brzegu celu")
    }
  }

  /// Zmiana stanu nie przesuwa paska: szerokość zakładki z kwadracikiem jest ta sama w każdym tonie (kwadracik stoi
  /// też w ciszy).
  func testTabWidthDoesNotDependOnTone() throws {
    var widths: [CGFloat] = []
    for tone in [StatusTone.quiet, .working, .unread, .waiting, .failed, .backgroundWait] {
      let tab = ProjectTabModel(
        id: "t", kind: .session, target: .session("t"), label: "Claude Code", tone: tone, current: false,
        spoken: "Claude Code")
      widths.append(try XCTUnwrap(Self.render(ProjectTabLabel(tab: tab, showsMark: false))).widthPoints)
    }
    XCTAssertEqual(widths.max()! - widths.min()!, 0, accuracy: 0.01, "\(widths)")
  }

  /// Where to look at the "×" of a current tab: inside its circle beside the glyph, and on the plate between the
  /// circle and the plate's rim; both on the label's axis.
  private static func closeProbes(_ pixels: RenderedPixels) -> (circle: CGPoint, beside: CGPoint) {
    let centre = CGPoint(
      x: pixels.widthPoints - TabTokens.closeTarget / 2, y: pixels.heightPoints / 2 + HeaderMetrics.tabLabelDrop)
    return (
      CGPoint(x: centre.x - TabTokens.closeCircle / 2 + 2.5, y: centre.y), CGPoint(x: pixels.widthPoints - 5, y: centre.y)
    )
  }

  /// The current session tab is the same tab as a sibling plus the "×" (`TabTokens.closeSpace`), and no passing state
  /// of the close (armed, on its way, dimmed) changes the width, so the bar never shifts under it. No divider stands
  /// between the label and the "×": the plate runs on; the armed "×" fills its circle with the `err` wash, and the
  /// plate around the circle stays the plate.
  func testCurrentTabAddsCloseSpaceInEveryState() async throws {
    let plate = Self.hex(Palette.tabPlate)
    let wash = PaletteTokens.over(
      PaletteTokens.err.dark, alpha: TabTokens.closeArmedWashAlpha.dark, on: TabTokens.plate.dark)
    do {
      let sibling = ProjectTabModel(
        id: "t", kind: .session, target: .session("t"), label: "Claude Code", tone: .working, current: false,
        spoken: "Claude Code")
      let current = ProjectTabModel(
        id: "t", kind: .session, target: .session("t"), label: "Claude Code", tone: .working, current: true,
        spoken: "Claude Code")
      let siblingWidth = try await Self.renderHosted(ProjectTabButton(tab: sibling, select: {})).widthPoints
      for glyph in [TabCloseGlyph.idle, .armed, .closing, .dimmed] {
        let close = TabCloseModel(tab: .session("t"), glyph: glyph, label: "Zamknij panel w herdr")
        let pixels = try await Self.renderHosted(ProjectTabButton(tab: current, select: {}, close: close))
        attach(pixels, "zakladka-biezaca-\(glyph)")
        let name = "\(glyph)"
        XCTAssertEqual(pixels.widthPoints, siblingWidth + TabTokens.closeSpace, accuracy: 0.5, "\(name): width")
        XCTAssertEqual(pixels.heightPoints, 44, accuracy: 0.5, "\(name): the tab's height")
        // Where a divider stood: from the label's content end (`tabLabelInset` before the sibling's edge) to the
        // circle, only the plate.
        let probes = Self.closeProbes(pixels)
        let contentEnd = siblingWidth - HeaderMetrics.tabLabelInset
        for x in [contentEnd + 0.5, contentEnd + 3, contentEnd + 5.5] {
          let point = CGPoint(x: x, y: probes.circle.y)
          XCTAssertLessThanOrEqual(
            RenderedPixels.distance(pixels.color(at: point), plate), 2, "\(name): no divider at \(x)")
        }
        // The circle beside its glyph: the wash while armed, the plate at rest and dimmed (a spinner fills it on the
        // way); around the circle always the plate.
        if glyph != .closing {
          let expected = glyph == .armed ? wash : plate
          XCTAssertLessThanOrEqual(
            RenderedPixels.distance(pixels.color(at: probes.circle), expected), 3,
            "\(name): #\(String(pixels.color(at: probes.circle), radix: 16)), expected #\(String(expected, radix: 16))")
        }
        XCTAssertLessThanOrEqual(
          RenderedPixels.distance(pixels.color(at: probes.beside), plate), 2, "\(name): the plate around the circle")
      }
    }
  }

  /// The current terminal tab carries the same "×": wider than its sibling by the "×", and the same
  /// width in every state of the terminal's close (the screen not attached yet, armed, on its way). The terminal
  /// glyph before the label is drawn in the current tab's weight, so the sibling's width is compared with a margin.
  func testCurrentTerminalTabAddsCloseSpaceInEveryState() async throws {
    let wash = PaletteTokens.over(
      PaletteTokens.err.dark, alpha: TabTokens.closeArmedWashAlpha.dark, on: TabTokens.plate.dark)
    let target = ProjectTabRef.terminal("00000000000000a1")
    let sibling = ProjectTabModel(
      id: "term.a1", kind: .terminal, target: target, label: "zsh", tone: .quiet, current: false, spoken: "zsh")
    let current = ProjectTabModel(
      id: "term.a1", kind: .terminal, target: target, label: "zsh", tone: .quiet, current: true, spoken: "zsh")
    let siblingWidth = try await Self.renderHosted(ProjectTabButton(tab: sibling, select: {})).widthPoints
    var widths: [CGFloat] = []
    for glyph in [TabCloseGlyph.dimmed, .idle, .armed, .closing] {
      let close = TabCloseModel(tab: target, glyph: glyph, label: "Zamknij terminal")
      XCTAssertTrue(close.stands(in: current), "\(glyph)")
      let pixels = try await Self.renderHosted(ProjectTabButton(tab: current, select: {}, close: close))
      attach(pixels, "zakladka-terminala-\(glyph)")
      widths.append(pixels.widthPoints)
      XCTAssertEqual(pixels.widthPoints - siblingWidth, TabTokens.closeSpace, accuracy: 1.5, "\(glyph): width")
      XCTAssertEqual(pixels.heightPoints, 44, accuracy: 0.5, "\(glyph): the tab's height")
      let probes = Self.closeProbes(pixels)
      if glyph != .closing {
        let expected = glyph == .armed ? wash : Self.hex(Palette.tabPlate)
        XCTAssertLessThanOrEqual(
          RenderedPixels.distance(pixels.color(at: probes.circle), expected), 3, "\(glyph): the “×” circle")
      }
      XCTAssertLessThanOrEqual(
        RenderedPixels.distance(pixels.color(at: probes.beside), Self.hex(Palette.tabPlate)), 2,
        "\(glyph): the plate around the circle")
    }
    XCTAssertEqual(widths.max()! - widths.min()!, 0, accuracy: 0.01, "no state changes the width: \(widths)")
  }

  /// The error notice stands under the tab bar, where the arming card stands. Laid over the bar's row, a notice of
  /// two or three lines (a refused close) covered the current tab's "×", and its own tap-to-dismiss took the taps
  /// meant for the "×".
  func testNoticeStandsUnderTheBarClearOfTheClose() throws {
    InboxScreenTests.enableAccessibility()
    let (store, session) = try Self.store(session: "")
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.detail = .session(session.id)
    navigation.post(
      "The server refused to close the pane: the session is still starting, so its pane is not ready yet. "
        + "Try again in a moment, or close the pane in the terminal.")
    let phone = UIDevice.current.userInterfaceIdiom == .phone
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: phone ? 402 : 514, height: 600))
    window.overrideUserInterfaceStyle = .dark
    // The bar at the window's top, as under the navigation bar: a phone's top safe area would push it down.
    let host = UIHostingController(rootView: Color(uiColor: Palette.background)
      .modifier(HeaderTabsSlot(store: store, selection: session.id, terminal: TerminalChrome()))
      .environment(navigation)
      .environment(\.horizontalSizeClass, phone ? .compact : .regular))
    host.safeAreaRegions = []
    window.rootViewController = host
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    ProjectTreeListTests.spin()
    let notice = try InboxScreenTests.frame("tabs.notice", in: window)
    let close = try Self.closeRow("header.close", in: window, phone: phone)
    try InboxScreenTests.snapshot(window, "naglowek-zdanie-pod-paskiem")
    XCTAssertGreaterThanOrEqual(notice.minY, close.maxY - 0.5, "the notice under the bar: \(notice), “×” \(close)")
  }

  /// On a terminal route the terminal screen's arming brings the card under the bar, as the session's does: the
  /// shell's sentence, below the bar's row, so the card never covers the "×" in the current terminal tab. At rest and
  /// after the screen goes, no card.
  func testTerminalArmingCardStandsUnderTheBar() async throws {
    InboxScreenTests.enableAccessibility()
    let (store, _) = try Self.store(session: "")
    let entry = try JSONDecoder().decode(TerminalListEntry.self, from: Data(#"""
      {"id":"00000000000000a1","cwd":"/Users/demo/rarog","live":true,"slot":1,"proc":"zsh","role":"shell"}
      """#.utf8))
    store.dispatch(.terminals(.loaded([entry], at: Date())))
    let navigation = RarogNavigation(prefs: MemoryPreferences())
    navigation.detail = .terminal(entry.id)
    XCTAssertNotNil(navigation.currentProjectCwd(store.state), "the terminal's project is known: the bar stands")
    let screen = try TerminalScreenTests.harness(in: self).screen
    let chrome = TerminalChrome()
    screen.chrome = chrome
    // The detail column of an iPad Pro 11" beside the list, or an iPhone 17's width.
    let phone = UIDevice.current.userInterfaceIdiom == .phone
    let device = phone ? "iphone" : "ipad"
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: phone ? 402 : 514, height: 300))
    window.overrideUserInterfaceStyle = .dark
    // The bar at the window's top, as under the navigation bar: a phone's top safe area would push it down.
    let host = UIHostingController(rootView: Color(uiColor: Palette.background)
      .modifier(HeaderTabsSlot(store: store, selection: nil, terminal: chrome))
      .environment(navigation)
      .environment(\.horizontalSizeClass, phone ? .compact : .regular))
    host.safeAreaRegions = []
    window.rootViewController = host
    window.makeKeyAndVisible()
    defer { window.isHidden = true }
    ProjectTreeListTests.spin()
    XCTAssertNil(InboxScreenTests.element("tabs.closeArmed", in: window), "no card at rest")
    try InboxScreenTests.snapshot(window, "terminal-tab-close-idle-\(device)")

    chrome.tapClose()
    ProjectTreeListTests.spin()
    let card = try XCTUnwrap(InboxScreenTests.element("tabs.closeArmed", in: window), "the arming card")
    XCTAssertEqual(card.accessibilityLabel, UICopy.terminalCloseConfirmSpoken(.mac))
    let close = try Self.closeRow("terminal.close", in: window, phone: phone)
    XCTAssertGreaterThanOrEqual(card.accessibilityFrame.minY, close.maxY - 0.5, "the card under the bar: “×” \(close)")
    try InboxScreenTests.snapshot(window, "terminal-tab-close-armed-\(device)")

    screen.shutdown()
    ProjectTreeListTests.spin()
    XCTAssertNil(InboxScreenTests.element("tabs.closeArmed", in: window), "the screen went: the card goes")
  }

  // MARK: - Pomocnicze

  /// The frame of the current tab's "×" (`identifier`): as tall as the tab, so it spans the bar's row, and the card
  /// under the bar must leave it clear. On the phone the bar's row scrolls, and the test process gets no accessibility
  /// elements from inside a SwiftUI scroll view: there the "×" stands where the current tab's plate, which spans the
  /// tab and its "×", is drawn on the label's axis, across the scrolling row's height.
  private static func closeRow(_ identifier: String, in window: UIWindow, phone: Bool) throws -> CGRect {
    let close: CGRect
    if phone {
      let scroll = try PhoneTabBar.scrollView(in: window)
      let row = scroll.convert(scroll.bounds, to: window)
      let plate = try PhoneTabBar.plate(in: window)
      XCTAssertGreaterThanOrEqual(plate.minX, row.minX - 0.5, "the current tab in the bar's row: \(plate), \(row)")
      XCTAssertLessThanOrEqual(plate.maxX, row.maxX + 0.5, "the current tab in the bar's row: \(plate), \(row)")
      close = CGRect(x: plate.minX, y: row.minY, width: plate.width, height: row.height)
    } else {
      close = try InboxScreenTests.frame(identifier, in: window)
    }
    XCTAssertGreaterThanOrEqual(close.height, 43.5, "the “×” spans the bar's row: \(close)")
    return close
  }

  /// Kolor palety w ciemnym motywie jako 0xRRGGBB.
  static func hex(_ color: UIColor) -> UInt32 {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
    color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)).getRed(&r, green: &g, blue: &b, alpha: nil)
    return UInt32((r * 255).rounded()) << 16 | UInt32((g * 255).rounded()) << 8 | UInt32((b * 255).rounded())
  }

  private func attach(_ pixels: RenderedPixels, _ name: String) {
    let attachment = XCTAttachment(image: UIImage(cgImage: pixels.image))
    attachment.name = name
    attachment.lifetime = .keepAlways
    add(attachment)
  }

  /// Magazyn z jedną sesją `s1` (pola podsumowania dopisane do minimalnego JSON-a).
  static func store(session fields: String) throws -> (RarogStore, SessionSummary) {
    let store = RarogStore.live(
      config: .test(port: 9),
      outboxDirectory: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
    store.dispatch(.loggedIn)
    store.dispatch(.streamOpened(.global, resumedWithCursor: false))
    try frame(store, #"{"type":"hello","protocolVersion":3,"serverStartId":"test"}"#)
    let session = #"""
      {"id":"s1","cwd":"/Users/demo/rarog","title":"rarog","state":"idle",
       "stateSince":"2026-10-06T10:00:00.000Z","createdAt":"2026-10-06T10:00:00.000Z",
       "lastActivityAt":"2026-10-06T10:00:00.000Z"\#(fields.isEmpty ? "" : ",")\#(fields)}
      """#
    try frame(store, #"{"type":"sessions-snapshot","sessions":[\#(session)]}"#)
    return (store, try XCTUnwrap(store.state.sessions["s1"]))
  }

  private static func frame(_ store: RarogStore, _ json: String) throws {
    let event = try EventDecoder.decode(Data(json.utf8)).get().event
    store.dispatch(.frame(event, source: .global, cursor: nil))
  }

  /// Widok o zadanej szerokości (`nil` = własny rozmiar) i wysokości z treści, w ciemnym motywie, na tle kolumny.
  static func render(_ view: some View, width: CGFloat? = nil) -> RenderedPixels? {
    let renderer = ImageRenderer(content: view
      .frame(width: width)
      .fixedSize(horizontal: width == nil, vertical: true)
      .background(Color(uiColor: Palette.background))
      .environment(\.colorScheme, .dark))
    renderer.scale = 3
    return renderer.cgImage.flatMap { RenderedPixels($0, scale: 3) }
  }

  /// The same, drawn from a window: a button with the pointer tip carries a UIKit anchor, which `ImageRenderer`
  /// paints as a yellow placeholder over the button's background.
  static func renderHosted(_ view: some View) async throws -> RenderedPixels {
    let host = UIHostingController(rootView: AnyView(view
      .fixedSize()
      .background(Color(uiColor: Palette.background))
      .environment(\.colorScheme, .dark)))
    host.safeAreaRegions = []
    host.overrideUserInterfaceStyle = .dark
    host.view.backgroundColor = Palette.background
    let size = host.sizeThatFits(in: CGSize(width: 2000, height: 2000))
    let window = QuestionDockLayoutTests.window(height: size.height)
    window.frame = CGRect(origin: .zero, size: size)
    window.rootViewController = host
    window.isHidden = false
    defer { window.isHidden = true }
    host.view.frame = window.bounds
    try await QuestionDockLayoutTests.settle(host)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 3
    let renderer = UIGraphicsImageRenderer(bounds: host.view.bounds, format: format)
    var image = renderer.image { context in host.view.layer.render(in: context.cgContext) }
    if let drawn = PendingMediaRowTests.Bitmap(image), drawn.alpha(atX: 1, y: 1) == 0 {
      image = renderer.image { _ in _ = host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true) }
    }
    return try XCTUnwrap(image.cgImage.flatMap { RenderedPixels($0, scale: 3) }, "bitmap")
  }
}

/// Bitmapa sRGB z renderu: gdzie stoi atrament (piksele odróżnialne od tła w lewym górnym rogu).
struct RenderedPixels {
  let width: Int
  let height: Int
  let scale: CGFloat
  let image: CGImage
  private let bytes: [UInt8]

  init?(_ image: CGImage, scale: CGFloat) {
    guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
    let width = image.width
    let height = image.height
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
      guard let context = CGContext(
        data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
      else { return false }
      context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
      return true
    }
    guard drawn else { return nil }
    self.width = width
    self.height = height
    self.scale = scale
    self.image = image
    self.bytes = bytes
  }

  /// Rozmiar w punktach.
  var heightPoints: CGFloat { CGFloat(height) / scale }
  var widthPoints: CGFloat { CGFloat(width) / scale }

  func color(at point: CGPoint) -> UInt32 {
    pixel(min(width - 1, Int(point.x * scale)), min(height - 1, Int(point.y * scale)))
  }

  /// Najjaśniejszy kanał w całym obrazie (atrament tekstu na ciemnym tle).
  var brightest: Int {
    var top = 0
    for y in 0..<height {
      for x in 0..<width {
        let rgb = pixel(x, y)
        top = max(top, Int(rgb >> 16 & 0xFF), Int(rgb >> 8 & 0xFF), Int(rgb & 0xFF))
      }
    }
    return top
  }

  /// Najjaśniejszy kanał wśród pikseli szarych (kanały różnią się najwyżej o 12): atrament etykiety bez barwnego
  /// znaku stanu obok.
  var brightestGray: Int {
    var top = 0
    for y in 0..<height {
      for x in 0..<width {
        let rgb = pixel(x, y)
        let channels = [Int(rgb >> 16 & 0xFF), Int(rgb >> 8 & 0xFF), Int(rgb & 0xFF)]
        if let high = channels.max(), let low = channels.min(), high - low <= 12 { top = max(top, high) }
      }
    }
    return top
  }

  /// Tło: kolor lewego górnego piksela.
  var background: UInt32 { pixel(0, 0) }

  func pixel(_ x: Int, _ y: Int) -> UInt32 {
    let i = (y * width + x) * 4
    return UInt32(bytes[i]) << 16 | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2])
  }

  /// Ramka atramentu (w punktach) w podanych rzędach pikseli; próg to największa różnica kanału od tła.
  func ink(rows: Range<Int>, threshold: Int) -> CGRect? {
    let background = background
    var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
    for y in rows {
      for x in 0..<width where Self.distance(pixel(x, y), background) > threshold {
        minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
      }
    }
    guard maxX >= 0 else { return nil }
    return CGRect(x: CGFloat(minX) / scale, y: CGFloat(minY) / scale,
                  width: CGFloat(maxX - minX + 1) / scale, height: CGFloat(maxY - minY + 1) / scale)
  }

  /// Liczba pikseli w rzędach, których kolor leży blisko podanego (±40 na kanał; krawędzie wygładzone odpadają).
  func count(rows: Range<Int>, near color: UIColor) -> Int {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    color.getRed(&r, green: &g, blue: &b, alpha: &a)
    let target = UInt32(r * 255) << 16 | UInt32(g * 255) << 8 | UInt32(b * 255)
    var n = 0
    for y in rows {
      for x in 0..<width where Self.distance(pixel(x, y), target) <= 40 { n += 1 }
    }
    return n
  }

  /// Ułamek pikseli rzędu `y`, które odstają od tła o więcej niż próg.
  func offBackground(row y: Int, threshold: Int) -> Double {
    let background = background
    let off = (0..<width).filter { Self.distance(pixel($0, y), background) > threshold }.count
    return Double(off) / Double(width)
  }

  static func distance(_ a: UInt32, _ b: UInt32) -> Int {
    [16, 8, 0].map { shift in abs(Int((a >> UInt32(shift)) & 0xFF) - Int((b >> UInt32(shift)) & 0xFF)) }.max() ?? 0
  }
}
