import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

// Kontrast tokenów. Właściciel: dostępność.

@Suite("kontrast tokenów")
struct PaletteContrastTests {
  private typealias RGB = TranscriptDim.RGB

  private func contrast(_ ink: PaletteTokens.Pair, on background: PaletteTokens.Pair) -> (dark: Double, light: Double) {
    (
      TranscriptDim.contrast(RGB(hex: ink.dark), RGB(hex: background.dark)),
      TranscriptDim.contrast(RGB(hex: ink.light), RGB(hex: background.light))
    )
  }

  @Test("tekst i wyciszony atrament ≥ 7:1 na tle w obu motywach (przygaszony transkrypt)")
  func mutedSevenToOne() {
    for ink in [PaletteTokens.text, PaletteTokens.muted] {
      let ratio = contrast(ink, on: PaletteTokens.background)
      #expect(ratio.dark >= 7 && ratio.light >= 7, "\(ink): \(ratio)")
    }
    // Jasny wyciszony PWA (#52525B) miał 6,93:1 — token apki jest o krok ciemniejszy.
    #expect(TranscriptDim.contrast(RGB(hex: 0x52525B), RGB(hex: PaletteTokens.background.light)) < 7)
  }

  @Test("tekst drugiego planu (`text2`): ≥ 7:1 na tle i `surface`, jaśniej niż `muted`, ciszej niż `text`")
  func secondaryText() {
    for background in [PaletteTokens.background, PaletteTokens.surface] {
      let second = contrast(PaletteTokens.text2, on: background)
      let full = contrast(PaletteTokens.text, on: background)
      let quiet = contrast(PaletteTokens.muted, on: background)
      #expect(second.dark >= 7 && second.light >= 7, "\(background): \(second)")
      // Nazwa pliku pod wskaźnikiem wraca do `text`, nazwa skończonego zadania ma być czytelniejsza niż w `muted`:
      // obie różnice muszą być widać, więc każda to co najmniej 1,25 raza kontrastu.
      #expect(full.dark >= second.dark * 1.25 && full.light >= second.light * 1.25, "\(background): \(full) i \(second)")
      #expect(second.dark >= quiet.dark * 1.25 && second.light >= quiet.light * 1.25, "\(background): \(second) i \(quiet)")
    }
  }

  @Test("agent reply inks: `replyProse` darker than `prose`, `strong` brighter, all ≥ 7:1; light theme one ink")
  func proseAndStrong() {
    let reply = contrast(PaletteTokens.replyProse, on: PaletteTokens.background)
    let prose = contrast(PaletteTokens.prose, on: PaletteTokens.background)
    let strong = contrast(PaletteTokens.strong, on: PaletteTokens.background)
    #expect(reply.dark >= 7 && reply.light >= 7, "\(reply)")
    #expect(prose.dark >= 7 && prose.light >= 7, "\(prose)")
    // The reply's plain text is a step under `prose` (the question, the summary, code), and bold a clear step over it.
    #expect(prose.dark >= reply.dark * 1.15, "\(prose) and \(reply)")
    #expect(strong.dark >= reply.dark * 1.8, "\(strong) and \(reply)")
    // Light theme unchanged: dark bold on the light ground stands out by its weight alone.
    for ink in [PaletteTokens.replyProse, PaletteTokens.prose, PaletteTokens.strong] {
      #expect(ink.light == PaletteTokens.text.light)
    }
  }

  /// The decision card dims the transcript by the opacity ``TranscriptDim/alpha(ink:background:)`` takes from the
  /// darkest text ink, `replyProse`. Code under the card loses its colours and goes back to `prose`; it must hold
  /// 7:1 on its own fill, dimmed together with it.
  @Test("dimmed under a decision: reply text and code back in `prose` hold 7:1 on their grounds")
  func dimmedReply() {
    let themes: [(name: String, pick: (PaletteTokens.Pair) -> UInt32, fill: UInt32)] = [
      ("dark", \.dark, 0xFFFFFF), ("light", \.light, 0x000000),
    ]
    for theme in themes {
      let background = RGB(hex: theme.pick(PaletteTokens.background))
      let reply = RGB(hex: theme.pick(PaletteTokens.replyProse))
      let alpha = TranscriptDim.alpha(ink: reply, background: background)
      #expect(TranscriptDim.dimmedContrast(reply, background, alpha: alpha) >= 7, "\(theme.name): reply text")
      let fillAlpha = theme.name == "dark" ? PaletteTokens.inlineCodeFillAlpha.dark : PaletteTokens.inlineCodeFillAlpha.light
      let grounds = [
        ("code block", theme.pick(PaletteTokens.codeBlockFill)),
        ("inline code", PaletteTokens.over(theme.fill, alpha: fillAlpha, on: theme.pick(PaletteTokens.background))),
      ]
      for (name, ground) in grounds {
        let ink = mix(RGB(hex: theme.pick(PaletteTokens.prose)), over: background, alpha: alpha)
        let fill = mix(RGB(hex: ground), over: background, alpha: alpha)
        let ratio = TranscriptDim.contrast(ink, fill)
        #expect(ratio >= 7, "\(theme.name), \(name): \(ratio)")
      }
    }
    // The fixed 0.8 would take the darker reply text under 7:1 in the dark theme: the opacity follows the ink.
    let dark = (RGB(hex: PaletteTokens.replyProse.dark), RGB(hex: PaletteTokens.background.dark))
    #expect(TranscriptDim.dimmedContrast(dark.0, dark.1, alpha: TranscriptDim.soft) < 7)
  }

  private func mix(_ ink: RGB, over background: RGB, alpha: Double) -> RGB {
    RGB(
      red: alpha * ink.red + (1 - alpha) * background.red, green: alpha * ink.green + (1 - alpha) * background.green,
      blue: alpha * ink.blue + (1 - alpha) * background.blue)
  }

  @Test("tekst pomocniczy i kolory stanów pisane tekstem spełniają AA (4,5:1) na tle i powierzchni")
  func textAA() {
    let inks = [
      PaletteTokens.muted2, PaletteTokens.wait, PaletteTokens.run, PaletteTokens.err, PaletteTokens.new,
    ]
    for ink in inks {
      for background in [PaletteTokens.background, PaletteTokens.surface, PaletteTokens.surface2] {
        let ratio = contrast(ink, on: background)
        #expect(ratio.dark >= 4.5 && ratio.light >= 4.5, "\(ink) na \(background): \(ratio)")
      }
    }
  }

  /// The right panel is quieter than the rest of the app, and every word in it stays readable: names, labels, the line
  /// under a name, the kind letters, the words of a running and a failed task, and the text in the search capsule.
  @Test("right panel: every text ink ≥ 4.5:1 on the panel's box and in its search capsule, graphics ≥ 3:1")
  func inspectorInks() {
    let texts = [
      PaletteTokens.text, PaletteTokens.text2, PaletteTokens.muted, PaletteTokens.muted2, PaletteTokens.err,
      InspectorTokens.meta, InspectorTokens.added, InspectorTokens.modified, InspectorTokens.deleted,
    ]
    for ink in texts {
      let ratio = contrast(ink, on: InspectorTokens.fill)
      #expect(ratio.dark >= 4.5 && ratio.light >= 4.5, "\(ink): \(ratio)")
    }
    let graphics = [
      InspectorTokens.linkGlyph, PaletteTokens.run, PaletteTokens.runSmoked, PaletteTokens.waitQuiet,
      PullRequestReviewTokens.approved, PullRequestReviewTokens.changesRequested,
    ]
    for ink in graphics {
      let ratio = contrast(ink, on: InspectorTokens.fill)
      #expect(ratio.dark >= 3 && ratio.light >= 3, "\(ink): \(ratio)")
    }
    for ink in [PaletteTokens.text, PaletteTokens.muted] {
      let ratio = contrast(ink, on: InspectorTokens.control)
      #expect(ratio.dark >= 4.5 && ratio.light >= 4.5, "\(ink) in the capsule: \(ratio)")
    }
  }

  /// Wariant B z planszy: napis niesie informację, więc AA; kreska ma się odcinać od tła wyraźnie mocniej
  /// niż włos `border` (≈ 1,2:1), ale pozostaje kreską (pomiar przy 55 %: 3,5:1 ciemny, 2,5:1 jasny).
  /// The review mark of a PR row is a graphic: 3:1 on the panel's box, and green and red differ from the grey of the other
  /// two marks by value, not only by hue.
  @Test("PR review mark: green and red inks ≥ 3:1 on the panel's box in both themes, apart from its grey")
  func pullRequestReviewMark() {
    for ink in [PullRequestReviewTokens.approved, PullRequestReviewTokens.changesRequested] {
      let ratio = contrast(ink, on: InspectorTokens.fill)
      #expect(ratio.dark >= 3 && ratio.light >= 3, "\(ink): \(ratio)")
      #expect(ink.dark != InspectorTokens.meta.dark && ink.light != InspectorTokens.meta.light)
    }
  }

  @Test("linia „NOWE”: napis w `new` ≥ 4,5:1 na tle transkryptu, kreska w swoim kryciu ≥ 2:1")
  func newMarkerLine() {
    let text = contrast(PaletteTokens.new, on: PaletteTokens.background)
    #expect(text.dark >= 4.5 && text.light >= 4.5, "napis: \(text)")
    let rule = (
      dark: TranscriptDim.dimmedContrast(
        RGB(hex: PaletteTokens.new.dark), RGB(hex: PaletteTokens.background.dark), alpha: PaletteTokens.newMarkerRuleAlpha),
      light: TranscriptDim.dimmedContrast(
        RGB(hex: PaletteTokens.new.light), RGB(hex: PaletteTokens.background.light), alpha: PaletteTokens.newMarkerRuleAlpha)
    )
    #expect(rule.dark >= 2 && rule.light >= 2, "kreska: \(rule)")
  }

  @Test("strzałki ahead/behind i pola do wpisania trzymają AA tam, gdzie stoją")
  func syncArrowsAndInputsAA() {
    for ink in [PaletteTokens.ahead, PaletteTokens.behind] {
      for background in [PaletteTokens.background, PaletteTokens.surface, PaletteTokens.surface2] {
        let ratio = contrast(ink, on: background)
        #expect(ratio.dark >= 4.5 && ratio.light >= 4.5, "\(ink) na \(background): \(ratio)")
      }
    }
    for field in [PaletteTokens.input, PaletteTokens.composerRest] {
      for ink in [PaletteTokens.text, PaletteTokens.muted] {
        let ratio = contrast(ink, on: field)
        #expect(ratio.dark >= 7 && ratio.light >= 7, "\(ink) na \(field): \(ratio)")
      }
    }
  }

  @Test("nieświeże liczby i etykiety limitów zachowują AA na pełnym tle stopki")
  func staleUsageTextAA() throws {
    let usage = Sample.decode(PlanUsage.self, #"""
      {"stale":true,"fetchedAt":"2026-10-04T10:00:00.000Z",
       "fiveHour":{"percent":27},"weekly":{"percent":63},"weeklyModel":{"percent":91,"model":"Fable"}}
      """#)
    var state = AppState(clientBuild: 1)
    state.apply(.planUsageResult(.loaded(usage), at: Sample.now), now: Sample.now)
    let model = PlanUsageModel.make(state.planUsage, now: Sample.now)
    #expect(model.phase == .stale && model.segments.count == 3)
    // Tekst stopki stoi zawsze w pełnym kryciu: przygasić wolno tylko widma i tory
    // szkieletu przy „niedostępne", a przy nieświeżych liczbach nawet ich nie. Nieświeżość mówią notka w panelu
    // i zdanie czytnika (linia nie ma znaku zegara).
    let alpha = 1.0
    #expect(model.ghostOpacity == 1)
    #expect(model.staleNote != nil)
    // Stopka listy stoi na tle kolumny (`background`, jak `--bg` w PWA); panel limitów nad nią
    // — na `surface`. Obie płaszczyzny muszą trzymać AA. `text2` — procent limitu w spokoju.
    for background in [PaletteTokens.surface, PaletteTokens.background] {
      for ink in [PaletteTokens.muted2, PaletteTokens.muted, PaletteTokens.text2, PaletteTokens.wait, PaletteTokens.err] {
        let dark = TranscriptDim.dimmedContrast(RGB(hex: ink.dark), RGB(hex: background.dark), alpha: alpha)
        let light = TranscriptDim.dimmedContrast(RGB(hex: ink.light), RGB(hex: background.light), alpha: alpha)
        #expect(dark >= 4.5 && light >= 4.5, "nieświeży tekst stopki na \(background): \(dark), \(light)")
      }
    }
  }

  @Test("nazwa tailnetu zachowuje AA na tle kolumny listy (pasek listy stoi na `background`)")
  func listHeaderOnListColumnAA() {
    // Kolumna listy bez systemowego tła stylu `.sidebar` (jak w PWA): odczyt pikseli zrzutów
    // (iOS 27) pod nazwą tailnetu to dokładnie #F2F2F7 i #0A0A0A, czyli `background`. Systemowe tło
    // #E2E6F0 nie występuje; na nim `muted2` ma 4,228:1, stąd mocniejszy `listHeaderInk`.
    let measured = PaletteTokens.Pair(dark: 0x0A0A0A, light: 0xF2F2F7)
    #expect(measured == PaletteTokens.background, "pomiar kolumny = token tła")
    for background in [PaletteTokens.background, PaletteTokens.surface, PaletteTokens.surface2] {
      let ratio = contrast(PaletteTokens.listHeaderInk, on: background)
      #expect(ratio.dark >= 4.5 && ratio.light >= 4.5, "nazwa tailnetu na \(background): \(ratio)")
    }
  }

  @Test("kropki i kreski stanów (grafika) ≥ 3:1; świadomy wyjątek: atrament bezczynnych ~2,8:1")
  func graphicsAndIdle() {
    for tone in [StatusTone.working, .waiting, .failed, .unread, .quiet] {
      for background in [PaletteTokens.background, PaletteTokens.surface] {
        let ratio = contrast(PaletteTokens.tone(tone), on: background)
        #expect(ratio.dark >= 3 && ratio.light >= 3, "\(tone): \(ratio)")
      }
    }
    let idle = contrast(PaletteTokens.idleInk, on: PaletteTokens.background)
    #expect(idle.dark < 4.5 && idle.dark > 2.5 && idle.light < 4.5 && idle.light > 2.5, "świadomy wyjątek atramentu bezczynnego wiersza: \(idle)")
  }

  /// A switch that is on: the white system knob stands on the `switchOn` track, the track on the form card. The card
  /// is the system grouped cell: about `surface2` in the dark theme, `surface` in the light one.
  @Test("switch on: white knob on `switchOn` >= 3:1, `switchOn` on the form card >= 3:1, both themes")
  func switchOnTrack() {
    let knob = contrast(PaletteTokens.Pair(dark: 0xFFFFFF, light: 0xFFFFFF), on: PaletteTokens.switchOn)
    #expect(knob.dark >= 3 && knob.light >= 3, "knob on track: \(knob)")
    for card in [PaletteTokens.surface, PaletteTokens.surface2] {
      let track = contrast(PaletteTokens.switchOn, on: card)
      #expect(track.dark >= 3 && track.light >= 3, "track on \(card): \(track)")
    }
  }

  /// Sekcja „w tle”: `done` niesie glify skończonego (✓ ■ ?) i zgaszoną kropkę pracy bez kontaktu ze
  /// źródłem — w panelu na `background`, w popoverze na `surface`. Jako GLIF trzyma 3:1, jako tekst 4,5:1 już nie
  /// (na ciemnym `surface` ~3,7:1), więc napisy obok glifów idą w `muted`.
  @Test("glif `done` (skończone, zgaszona kropka) ≥ 3:1 na tle panelu i popovera; jako tekst za słaby")
  func doneGlyph() {
    for background in [PaletteTokens.background, PaletteTokens.surface] {
      let ratio = contrast(PaletteTokens.done, on: background)
      #expect(ratio.dark >= 3 && ratio.light >= 3, "done na \(background): \(ratio)")
    }
    #expect(contrast(PaletteTokens.done, on: PaletteTokens.surface).dark < 4.5, "napis w `done` nie trzymałby AA")
  }

  /// Przydymiona zieleń: `run` nad `background`, kryjąca — w ciemnym 62 %,
  /// w jasnym 75 %. Element stanu (kropka, dymek, kwadracik, klepsydra
  /// subagenta w postoju) trzyma 3:1 na tle listy i na popoverze; od pracy i od ciszy różni się wartością.
  @Test("ton „czeka na zadanie w tle”: ≥ 3:1 nad `background` i `surface`, inny niż `run` i `done`, cyfra kafelka ≥ 4,5:1")
  func runSmokedContrast() {
    let smoked = PaletteTokens.runSmoked
    #expect(PaletteTokens.tone(.backgroundWait) == smoked)
    for ground in [PaletteTokens.background, PaletteTokens.surface] {
      let ratio = contrast(smoked, on: ground)
      print("runSmoked na #\(String(ground.dark, radix: 16)) / #\(String(ground.light, radix: 16)): \(ratio)")
      #expect(ratio.dark >= 3 && ratio.light >= 3, "na \(ground): \(ratio)")
    }
    for other in [PaletteTokens.run, PaletteTokens.done] {
      #expect(smoked.dark != other.dark && smoked.light != other.light, "\(other)")
    }
    // Cyfra kafelka zakładki na przydymionej zieleni dalej czyta się jak tekst.
    let digit = contrast(PaletteTokens.onRunSmoked, on: smoked)
    #expect(digit.dark >= 4.5 && digit.light >= 4.5, "cyfra na kafelku: \(digit)")
  }

  /// The owner-turn bar on a dimmed idle row: a state graphic, so 3:1 on both grounds the session list stands on
  /// (`background` on the iPhone, `sidebar` beside a session on the iPad), and quieter than the full `wait` of a live row.
  @Test("`waitQuiet` (owner-turn bar on a quiet row): ≥ 3:1 on `background` and `sidebar`, quieter than `wait`")
  func waitQuietContrast() {
    for ground in [PaletteTokens.background, PaletteTokens.sidebar] {
      let quiet = contrast(PaletteTokens.waitQuiet, on: ground)
      let full = contrast(PaletteTokens.wait, on: ground)
      #expect(quiet.dark >= 3 && quiet.light >= 3, "waitQuiet on \(ground): \(quiet)")
      #expect(quiet.dark < full.dark && quiet.light < full.light, "waitQuiet \(quiet) vs wait \(full) on \(ground)")
    }
  }

  /// Glif notatki projektu z treścią: bursztyn z rodziny kodu w linii, nie `wait` (ten woła
  /// człowieka). Grafika, więc 3:1 — w drzewie na tle kolumny, w pasku zakładek na tle paska i na płytce bieżącej.
  /// The scheduled-task clock wears the same ink on the session row (column `sidebar` or `background`, selected row
  /// on `stackedPlate`) and in the inspector (`sidebar`).
  @Test("`noteInk`: ≥ 3:1 on the column, inspector, selection and tab grounds in both themes, not `wait`")
  func noteInkContrast() {
    let grounds = [PaletteTokens.background, PaletteTokens.sidebar, PaletteTokens.surface2, PaletteTokens.stackedPlate]
    for ground in grounds + [TabTokens.plate] {
      let ratio = contrast(PaletteTokens.noteInk, on: ground)
      #expect(ratio.dark >= 3 && ratio.light >= 3, "noteInk na \(ground): \(ratio)")
    }
    #expect(PaletteTokens.noteInk.dark != PaletteTokens.wait.dark && PaletteTokens.noteInk.light != PaletteTokens.wait.light)
    // Glif bez notatki jest szary (`muted2`): bursztyn musi się od niego odróżniać nie tylko barwą.
    #expect(PaletteTokens.noteInk.dark != PaletteTokens.muted2.dark && PaletteTokens.noteInk.light != PaletteTokens.muted2.light)
  }

  /// The filter segments and the Inbox circle are flat controls over the list's ground (the box beside a session, the
  /// column stacked): a segment at rest on the track (`ctl`), under the pointer on the hover fill over the track, the
  /// chosen one on the plate (`ctlOn`). At rest the glyph and the count are `muted`, the Needs You and Unread counts
  /// keep their colors; on the plate and under the pointer the ink is `text`. Every ink keeps 4.5:1 on its ground.
  @Test("filter segments and Inbox: every ink ≥ 4.5:1 on the track, under the pointer and on the plate; badge digit")
  func filterSegmentInks() {
    let counts = [PaletteTokens.filterCountWait, PaletteTokens.filterCountUnread]
    for control in PaletteTokens.filterControls {
      let hover = PaletteTokens.neutral(PaletteTokens.hoverFillAlpha, on: control.rest)
      for (ground, inks) in [
        (control.rest, [PaletteTokens.muted] + counts), (hover, [PaletteTokens.text] + counts),
        (control.selected, [PaletteTokens.text] + counts),
      ] {
        for ink in inks {
          let ratio = contrast(ink, on: ground)
          #expect(ratio.dark >= 4.5 && ratio.light >= 4.5, "\(ink) on \(ground): \(ratio)")
        }
      }
    }
    let badge = contrast(PaletteTokens.inboxBadgeInk, on: PaletteTokens.inboxBadge)
    #expect(badge.dark >= 4.5 && badge.light >= 4.5, "badge digit: \(badge)")
  }

  /// The audit judges a small digit by its rendered pixels, and the shade it took for a "7" in `wait` at the smallest
  /// app text size was anti-aliased: the ink at about 91 % over its ground. 85 % leaves room for thinner digits.
  @Test("filter segments: the Needs You count ≥ 4.5:1 on the track and the plate even at 85 % ink coverage")
  func filterCountWaitCoverage() {
    let coverage = 0.85
    let ink = PaletteTokens.filterCountWait
    for control in PaletteTokens.filterControls {
      for ground in [control.rest, control.selected] {
        let covered = PaletteTokens.Pair(
          dark: PaletteTokens.over(ink.dark, alpha: coverage, on: ground.dark),
          light: PaletteTokens.over(ink.light, alpha: coverage, on: ground.light))
        let ratio = contrast(covered, on: ground)
        #expect(ratio.dark >= 4.5 && ratio.light >= 4.5, "count at \(coverage) on \(ground): \(ratio)")
      }
    }
  }

  /// The session search window (centred and under the tab bar) stands on the popover glass: a row on the glass
  /// itself, under the pointer on the hover fill (`hoverFill`) and selected on the "where you are" plate
  /// (`rowSelected`), each over the glass's worst backdrop (`PopoverGlassTests`). Every text ink the row draws keeps
  /// 4.5:1 on its ground: the title (`text`, a quiet session's `muted`), the secondary text and the Cmd key, and the
  /// state word and the waiting line of every state.
  @Test("session search rows: title, secondary text and Cmd key, every state word ≥ 4.5:1 on glass, hover, plate")
  func sessionSearchRowsOnGlass() {
    let tones: [StatusTone] = [.working, .waiting, .failed, .unread, .quiet, .backgroundWait]
    for (name, ground, selected, hovered) in sessionSearchGrounds {
      let secondary = SessionSearchRows.mutedSecondary(selected: selected, hovered: hovered)
        ? PaletteTokens.muted : PaletteTokens.muted2
      let inks = [PaletteTokens.text, PaletteTokens.muted, secondary] + tones.map(PaletteTokens.projectWindowState)
      for ink in inks {
        let ratio = contrast(ink, on: ground)
        #expect(ratio.dark >= 4.5 && ratio.light >= 4.5, "\(ink) on the \(name): \(ratio)")
      }
    }
  }

  /// The grounds of a session search row: the popover glass over its worst backdrop, the hover fill and the
  /// selection plate over it.
  private var sessionSearchGrounds: [(name: String, ground: PaletteTokens.Pair, selected: Bool, hovered: Bool)] {
    let glass = PaletteTokens.popoverGlassWorst
    return [
      ("glass", glass, false, false),
      ("hover fill", PaletteTokens.neutral(PaletteTokens.hoverFillAlpha, on: glass), false, true),
      ("selection plate", PaletteTokens.rowSelected(on: glass), true, false),
    ]
  }

  /// Boki iPada: lista obok sesji i prawy panel stoją na `sidebar`, o stopień od transkryptu.
  /// Wszystko, co pisze lista i panel, trzyma tam te same progi co na `background`; jasny #E8E8ED z makiety ich nie
  /// trzymał (`muted2` 4,33, `behind` 4,39, `runSmoked` 2,90), stąd #EDEDF2.
  @Test("boki iPada (`sidebar`): stopień od tła, atramenty listy i panelu trzymają progi z tła, wyjątek bezczynnych")
  func sidebarInks() {
    let side = PaletteTokens.sidebar
    let step = contrast(side, on: PaletteTokens.background)
    #expect(step.dark >= 1.04 && step.light >= 1.04 && step.dark < 1.15 && step.light < 1.15, "stopień: \(step)")
    for ink in [PaletteTokens.text, PaletteTokens.text2] {
      let ratio = contrast(ink, on: side)
      #expect(ratio.dark >= 7 && ratio.light >= 7, "\(ink): \(ratio)")
    }
    let inks = [
      PaletteTokens.muted, PaletteTokens.listHeaderInk, PaletteTokens.muted2, PaletteTokens.wait, PaletteTokens.run,
      PaletteTokens.err, PaletteTokens.new, PaletteTokens.ahead, PaletteTokens.behind, PaletteTokens.linkInk,
    ]
    for ink in inks {
      let ratio = contrast(ink, on: side)
      #expect(ratio.dark >= 4.5 && ratio.light >= 4.5, "\(ink): \(ratio)")
    }
    let graphics = [StatusTone.working, .waiting, .failed, .unread, .quiet].map(PaletteTokens.tone)
      + [PaletteTokens.runSmoked, PaletteTokens.done, PaletteTokens.noteInk]
    for ink in graphics {
      let ratio = contrast(ink, on: side)
      #expect(ratio.dark >= 3 && ratio.light >= 3, "\(ink): \(ratio)")
    }
    let idle = contrast(PaletteTokens.idleInk, on: side)
    #expect(idle.dark < 4.5 && idle.dark > 2.5 && idle.light < 4.5 && idle.light > 2.5, "świadomy wyjątek atramentu bezczynnego wiersza: \(idle)")
    // Plama zaznaczonego wiersza listy dalej odcina się od boku.
    let plate = contrast(PaletteTokens.surface2, on: side)
    #expect(plate.dark >= 1.05 && plate.light >= 1.05, "plama: \(plate)")
  }

  /// The stacked list (iPhone) stands on `background`, and its plate marks the row the human came back from and the
  /// row under the finger. `surface2` on the light background is too close to tell apart, so the plate has its own
  /// pair; the row's inks keep their thresholds on it (the plate lifts idle muting; under the finger it does not).
  @Test("stacked list plate: stands off the column in both themes, the row's inks keep their thresholds on it")
  func stackedListPlate() {
    let ground = contrast(PaletteTokens.stackedPlate, on: PaletteTokens.background)
    #expect(ground.dark >= 1.1 && ground.light >= 1.1, "plate on the column: \(ground)")
    let inks = [
      PaletteTokens.text, PaletteTokens.muted, PaletteTokens.muted2, PaletteTokens.wait, PaletteTokens.run,
      PaletteTokens.err, PaletteTokens.new,
    ]
    for ink in inks {
      let ratio = contrast(ink, on: PaletteTokens.stackedPlate)
      #expect(ratio.dark >= 4.5 && ratio.light >= 4.5, "\(ink): \(ratio)")
    }
    for tone in [StatusTone.working, .waiting, .failed, .unread, .quiet] {
      let ratio = contrast(PaletteTokens.tone(tone), on: PaletteTokens.stackedPlate)
      #expect(ratio.dark >= 3 && ratio.light >= 3, "\(tone): \(ratio)")
    }
    // Idle ink is a deliberate exception below AA, and the finger's plate does not lift it. The dark plate is the
    // iPad's `surface2`; the light one must not sink the idle ink below where it stands on that plate.
    let idle = contrast(PaletteTokens.idleInk, on: PaletteTokens.stackedPlate)
    let idleBeside = contrast(PaletteTokens.idleInk, on: PaletteTokens.surface2)
    #expect(idle.light >= idleBeside.light, "idle ink in light: \(idle.light) vs \(idleBeside.light)")
  }

  @Test("płytka bieżącej zakładki: odcina się od tła paska, etykieta ≥ 7:1, znak stanu ≥ 3:1")
  func tabPlate() {
    let plate = TabTokens.plate
    // The bar and the list stand on the same ground. In the dark theme the plate stands off it (~1.13:1); in the light
    // one it is a step lighter (~1.04:1) and its flat rim draws the edge, with the bold `text` label.
    let ground = contrast(plate, on: PaletteTokens.background)
    #expect(ground.dark >= 1.1, "płytka na tle: \(ground)")
    let label = contrast(PaletteTokens.text, on: plate)
    #expect(label.dark >= 7 && label.light >= 7, "etykieta bieżącej (`text`): \(label)")
    // Znak stanu przed etykietą (grafika) stoi przy „Rozróżniaj bez koloru” w pełnym kryciu także na płytce.
    for tone in [StatusTone.working, .waiting, .failed, .unread, .backgroundWait] {
      let ratio = contrast(PaletteTokens.tone(tone), on: plate)
      #expect(ratio.dark >= 3 && ratio.light >= 3, "znak \(tone) na płytce: \(ratio)")
    }
    // Etykieta siostry: `muted2` na tle paska.
    let sibling = contrast(PaletteTokens.muted2, on: PaletteTokens.background)
    #expect(sibling.dark >= 4.5 && sibling.light >= 4.5, "\(sibling)")
  }

  /// The "×" of the current tab stands on its plate: at rest in `muted` (also the current terminal's glyph), armed in
  /// `err` on the `err` wash laid over the plate in its circle (`TabTokens.closeArmedWashAlpha`). The glyph reads
  /// like a label, so both keep 4.5:1.
  @Test("current tab “×”: at rest and armed (`err` on the `err` wash over the plate) ≥ 4.5:1 in both themes")
  func tabCloseGlyph() {
    let rest = contrast(PaletteTokens.muted, on: TabTokens.plate)
    #expect(rest.dark >= 4.5 && rest.light >= 4.5, "“×” at rest: \(rest)")
    let wash = TabTokens.composite(PaletteTokens.err, TabTokens.closeArmedWashAlpha, on: TabTokens.plate)
    let armed = contrast(PaletteTokens.err, on: wash)
    print("armed “×”: wash #\(String(wash.dark, radix: 16)) / #\(String(wash.light, radix: 16)), \(armed)")
    #expect(armed.dark >= 4.5 && armed.light >= 4.5, "armed “×”: \(armed)")
    // The wash has to show: it says the next press closes, beside the glyph's color.
    let stands = contrast(wash, on: TabTokens.plate)
    #expect(stands.dark >= 1.1 && stands.light >= 1.1, "the wash on the plate: \(stands)")
  }

  /// The controls at the end of the tab bar stand on the control fill over the column (`ctlColumn`): the "+" glyph in
  /// `muted`, and on the phone the terminals chip with its count in `text2` and its glyph in `muted`.
  @Test("tab bar controls on `ctlColumn`: the “+” glyph and the chip's glyph in `muted`, its count in `text2`, ≥ 4.5:1")
  func tabBarControls() {
    for ink in [PaletteTokens.muted, PaletteTokens.text2] {
      let ratio = contrast(ink, on: PaletteTokens.ctlColumn)
      #expect(ratio.dark >= 4.5 && ratio.light >= 4.5, "\(ink) on ctlColumn: \(ratio)")
    }
  }

  /// The list toggle's badge capsule stands on the same control fill (`ctlColumn`): its digits in `text2` (the row
  /// above), its dots in the state colours of the list's dots.
  @Test("list toggle badge on `ctlColumn`: the unread, waiting and working dots ≥ 3:1")
  func listToggleBadgeDots() {
    for tone in [StatusTone.unread, .waiting, .working] {
      let ratio = contrast(PaletteTokens.tone(tone), on: PaletteTokens.ctlColumn)
      #expect(ratio.dark >= 3 && ratio.light >= 3, "\(tone) dot on ctlColumn: \(ratio)")
    }
  }

  /// Znak siostry stoi w kryciu `TabTokens.markAlpha` nad tłem paska. Przydymiona zieleń w 70 % dawała w jasnym
  /// ~2,15:1, poniżej 3:1 dla elementu stanu, więc jej znak u siostry jest kryjący.
  @Test("znak „czeka na zadanie w tle” u siostry (current: false): ≥ 3:1 nad tłem paska w rzeczywistym kryciu")
  func backgroundWaitSiblingMark() {
    let alpha = TabTokens.markAlpha(.backgroundWait, current: false)
    let mark = TabTokens.composite(PaletteTokens.tone(.backgroundWait), alpha, on: PaletteTokens.background)
    let ratio = contrast(mark, on: PaletteTokens.background)
    #expect(ratio.dark >= 3 && ratio.light >= 3, "znak siostry w kryciu \(alpha): \(ratio)")
    #expect(TabTokens.markAlpha(.backgroundWait, current: true) == .opaque)
  }

  /// The hourglass before a session row's stage line (smoked green, the warning colour from a long wait) is a state
  /// graphic on every ground the row stands on: the iPhone column and its plate, the iPad column and its selection.
  @Test("stage line hourglass: both of its colours ≥ 3:1 on the list column and the row plates")
  func stageHourglassOnRowGrounds() {
    let grounds = [PaletteTokens.background, PaletteTokens.stackedPlate, PaletteTokens.sidebar, PaletteTokens.surface2]
    for tone in [StatusTone.backgroundWait, BackgroundWaitWarning.tone] {
      for ground in grounds {
        let ratio = contrast(PaletteTokens.tone(tone), on: ground)
        #expect(ratio.dark >= 3 && ratio.light >= 3, "\(tone) on \(ground): \(ratio)")
      }
    }
  }

  /// The agent row in the list box (iPad, Mac) and on the phone's list: the second line is text in the state colour of
  /// a session that needs a look (`SessionRowModel.LineInk`), `muted` otherwise, and the third line's green dot is a
  /// state graphic. Both keep their thresholds on the box, on the phone's list and on the selection plate over either.
  /// The idle row's ink stays the deliberate exception below AA on the box, where the old dark value fell under 2.5:1.
  @Test("agent row in the box: line 2 state inks and `muted` >= 4.5:1, line 3 dot >= 3:1, idle ink 2.5-4.5:1")
  func agentRowInBox() {
    let grounds: [(name: String, ground: PaletteTokens.Pair)] = [
      ("box", PaletteTokens.box), ("selected in the box", PaletteTokens.rowSelected(on: PaletteTokens.box)),
      ("phone list", PaletteTokens.listPhone),
      ("selected on the phone", PaletteTokens.rowSelected(on: PaletteTokens.listPhone)),
    ]
    let inks = [StatusTone.waiting, .failed, .unread].map(PaletteTokens.rowLineState) + [PaletteTokens.muted]
    for (name, ground) in grounds {
      for ink in inks {
        let ratio = contrast(ink, on: ground)
        #expect(ratio.dark >= 4.5 && ratio.light >= 4.5, "\(ink) on the \(name): \(ratio)")
      }
      let dot = contrast(PaletteTokens.run, on: ground)
      #expect(dot.dark >= 3 && dot.light >= 3, "line 3 dot on the \(name): \(dot)")
    }
    for ground in [PaletteTokens.box, PaletteTokens.listPhone] {
      let idle = contrast(PaletteTokens.idleInk, on: ground)
      #expect(idle.dark > 2.5 && idle.dark < 4.5 && idle.light > 2.5 && idle.light < 4.5, "idle ink on \(ground): \(idle)")
    }
  }

  /// Kwadracik nie niesie tekstu, więc progu kontrastu tekstu nie ma; stan mówi zdanie zakładki. Kolorowy (kolor kropki
  /// listy sesji) ma jednak odcinać się od tła paska mocniej niż cichy.
  @Test("kwadracik: cichy słabiej niż kolorowy wobec tła paska, w obu motywach")
  func tabSquareQuietBelowColored() {
    func onBar(_ look: TabTokens.SquareLook) -> (dark: Double, light: Double) {
      contrast(TabTokens.composite(look.color, look.alpha, on: PaletteTokens.background), on: PaletteTokens.background)
    }
    let quiet = onBar(TabTokens.square(.quiet))
    for tone in [StatusTone.working, .unread, .waiting, .failed, .backgroundWait] {
      let colored = onBar(TabTokens.square(tone))
      #expect(quiet.dark < colored.dark && quiet.light < colored.light, "\(tone): cisza \(quiet), kolor \(colored)")
    }
  }

  @Test("kod w linii: ciepły atrament ≥ 4,5:1 na swoim tle w treści agenta i w dymku człowieka, w obu motywach")
  func inlineCodeInkAA() {
    let ink = PaletteTokens.inlineCodeInk
    let alpha = PaletteTokens.inlineCodeFillAlpha
    for base in [PaletteTokens.background, PaletteTokens.userPlate] {
      let darkFill = PaletteTokens.over(0xFFFFFF, alpha: alpha.dark, on: base.dark)
      let lightFill = PaletteTokens.over(0x000000, alpha: alpha.light, on: base.light)
      let dark = TranscriptDim.contrast(RGB(hex: ink.dark), RGB(hex: darkFill))
      let light = TranscriptDim.contrast(RGB(hex: ink.light), RGB(hex: lightFill))
      #expect(dark >= 4.5 && light >= 4.5, "na \(base): \(dark) / \(light)")
    }
    #expect(ink.dark != PaletteTokens.wait.dark && ink.light != PaletteTokens.wait.light, "nie bursztyn stanu „czeka”")
  }

  @Test("link: stonowany niebieski ≥ 4,5:1 na tle transkryptu, dymku człowieka, bloku kodu i stopki listy, w obu motywach")
  func linkInkAA() {
    // The list footer's update row stands on the footer glass: its worst case.
    let footer = PaletteTokens.ListEdge.footerGlassWorst(phone: false)
    for background in [PaletteTokens.background, PaletteTokens.userPlate, PaletteTokens.codeBlockFill, footer] {
      let ratio = contrast(PaletteTokens.linkInk, on: background)
      #expect(ratio.dark >= 4.5 && ratio.light >= 4.5, "na \(background): \(ratio)")
    }
    #expect(PaletteTokens.linkInk.dark != PaletteTokens.new.dark, "nie niebieski stanu „skończyła”")
  }

  /// The label is small text on its own ground; the outline is a graphic between the field card and what is around it.
  @Test("Google Vertex mark: the label's words ≥ 4.5:1 on their grounds, both outlines ≥ 3:1 on the card and around it")
  func vertexMark() {
    for (ink, fill) in [
      (PaletteTokens.linkInk, PaletteTokens.vertexFill), (PaletteTokens.wait, PaletteTokens.vertexOffFill),
    ] {
      let ratio = contrast(ink, on: fill)
      #expect(ratio.dark >= 4.5 && ratio.light >= 4.5, "\(ink) on \(fill): \(ratio)")
    }
    for edge in [PaletteTokens.vertexEdge, PaletteTokens.wait] {
      for ground in [PaletteTokens.glassCard, PaletteTokens.background] {
        let ratio = contrast(edge, on: ground)
        #expect(ratio.dark >= 3 && ratio.light >= 3, "\(edge) on \(ground): \(ratio)")
      }
    }
  }

  @Test("dymek człowieka: tekst ≥ 7:1, muted ≥ 4,5:1, odcina się od tła i od bloku kodu")
  func userPlateReadsAndStandsOut() {
    let plate = PaletteTokens.userPlate
    #expect(contrast(PaletteTokens.text, on: plate).dark >= 7 && contrast(PaletteTokens.text, on: plate).light >= 7)
    #expect(contrast(PaletteTokens.muted, on: plate).dark >= 4.5 && contrast(PaletteTokens.muted, on: plate).light >= 4.5)
    let ground = contrast(plate, on: PaletteTokens.background)
    #expect(ground.dark >= 1.1 && ground.light >= 1.1, "dymek na tle: \(ground)")
    // Od bloku kodu w odpowiedzi przydymiony dymek odcina się jasnością ledwo (przy
    // 50 % krycia byłoby 1,01:1 w obu motywach). Próg pilnuje, żeby kolejna zmiana nie zeszła do zlania.
    let code = contrast(plate, on: PaletteTokens.codeBlockFill)
    #expect(code.dark >= 1.09 && code.light >= 1.03, "dymek na bloku kodu: \(code)")
  }

  @Test("pasek promptu pod palcem: tło dymku o ton inne, tekst ≥ 7:1, ikona (grafika) ≥ 3:1")
  func userPlatePressed() {
    let pressed = PaletteTokens.userPlatePressed
    #expect(contrast(PaletteTokens.text, on: pressed).dark >= 7 && contrast(PaletteTokens.text, on: pressed).light >= 7)
    // Ikona cytatu to grafika (WCAG 1.4.11: 3:1); pod palcem w ciemnym ma ~4,9:1
    // — mocniejszy krok tła wygrywa z 4,5:1 ikony, bo słabszy (biel 5 %) ledwo widać.
    // W spoczynku ikona trzyma 4,5:1 (`userPlateReadsAndStandsOut`).
    #expect(contrast(PaletteTokens.muted, on: pressed).dark >= 3 && contrast(PaletteTokens.muted, on: pressed).light >= 3)
    // Dotyk widać bez szkła: wciśnięte tło odcina się od dymku (ciemny jaśniej, jasny ciemniej).
    let step = contrast(pressed, on: PaletteTokens.userPlate)
    #expect(step.dark >= 1.1 && step.light >= 1.1, "dotyk: \(step)")
  }

  @Test("\"Prompts in This Session\": on the popover glass and the current row's plate, text ≥ 7:1, time ≥ 4.5:1")
  func promptListSheet() {
    for background in [PaletteTokens.popoverGlassWorst, PaletteTokens.userPlate] {
      let text = contrast(PaletteTokens.text, on: background)
      #expect(text.dark >= 7 && text.light >= 7, "tekst: \(text)")
      // Godzina `muted`: `muted2` na tle dymku ma w jasnym ~4,1:1 (na szkle godziny giną).
      let clock = contrast(PaletteTokens.muted, on: background)
      #expect(clock.dark >= 4.5 && clock.light >= 4.5, "godzina: \(clock)")
    }
    #expect(contrast(PaletteTokens.muted2, on: PaletteTokens.userPlate).light < 4.5, "powód, dla którego nie muted2")
  }

  @Test("blok kodu w dymku: odcina się od dymku, w jasnym wyraźniej niż `codeBlockFill`, tekst ≥ 7:1")
  func codeInPlate() {
    let fill = PaletteTokens.codeInPlateFill
    let plate = contrast(fill, on: PaletteTokens.userPlate)
    #expect(plate.dark >= 1.1 && plate.light >= 1.1, "blok na dymku: \(plate)")
    // W jasnym nowe tło odcina się od dymku wyraźniej niż `codeBlockFill` — i jest od niego jaśniejsze (nie dziura).
    let old = contrast(PaletteTokens.codeBlockFill, on: PaletteTokens.userPlate).light
    #expect(plate.light > old + 0.05, "jasny: \(plate.light) wobec dawnych \(old)")
    #expect(contrast(PaletteTokens.text, on: fill).dark >= 7 && contrast(PaletteTokens.text, on: fill).light >= 7)
  }

  @Test("kolory składni ≥ 4,5:1 na tle bloku kodu (także w dymku) i karty narzędzia w obu motywach")
  func syntaxAA() {
    for kind in SyntaxClass.allCases {
      for background in [PaletteTokens.codeBlockFill, PaletteTokens.codeInPlateFill, PaletteTokens.toolCard] {
        let ratio = contrast(PaletteTokens.syntax(kind), on: background)
        #expect(ratio.dark >= 4.5 && ratio.light >= 4.5, "\(kind) na \(background): \(ratio)")
      }
    }
    // Jasne napis, liczba, literał, komentarz i linia `+` są ciemniejsze niż `--hl-*` z PWA, bo na jasnym tle bloku
    // apki (#E6E6EB) wartości PWA (liczone na bieli) nie trzymają progu.
    for pwa: UInt32 in [0x1C773D, 0x986801, 0x0A6F9E, 0x6B6B73] {
      #expect(TranscriptDim.contrast(RGB(hex: pwa), RGB(hex: PaletteTokens.codeBlockFill.light)) < 4.5, "\(pwa)")
    }
  }

  @Test("syntax colors >= 4.5:1 on the decision card's command block in both themes")
  func syntaxOnPermissionCommandAA() {
    for kind in SyntaxClass.allCases {
      let ratio = contrast(PaletteTokens.syntax(kind), on: PaletteTokens.commandBlockFill)
      #expect(ratio.dark >= 4.5 && ratio.light >= 4.5, "\(kind) on the command block: \(ratio)")
    }
  }

  /// The block lifts off the card in the dark theme instead of sinking into it, and shows on the white card in the
  /// light one.
  @Test("the command block is lighter than the card in the dark theme and stands off it in the light one")
  func commandBlockOnCard() {
    #expect(PaletteTokens.commandBlockFill.dark > PaletteTokens.glassCard.dark)
    #expect(PaletteTokens.commandBlockFill.light != PaletteTokens.glassCard.light)
    for ink in [PaletteTokens.text, PaletteTokens.muted] {
      let ratio = contrast(ink, on: PaletteTokens.commandBlockFill)
      #expect(ratio.dark >= 4.5 && ratio.light >= 4.5, "\(ink) on the command block: \(ratio)")
    }
  }

  /// Kontrast atramentu na tle bloku, gdy cały wiersz (blok i tekst) ma krycie `alpha` nad tłem kolumny.
  private func dimmedOnBlock(_ ink: UInt32, block: UInt32, column: UInt32, alpha: Double) -> Double {
    func over(_ hex: UInt32) -> RGB {
      let (top, bottom) = (RGB(hex: hex), RGB(hex: column))
      return RGB(
        red: alpha * top.red + (1 - alpha) * bottom.red, green: alpha * top.green + (1 - alpha) * bottom.green,
        blue: alpha * top.blue + (1 - alpha) * bottom.blue)
    }
    return TranscriptDim.contrast(over(ink), over(block))
  }

  @Test("pod stojącą decyzją kolory składni nie trzymają 7:1 — przygaszony kod wraca do atramentu tekstu")
  func syntaxUnderDim() {
    // Krycie przygaszenia liczone dla atramentu tekstu na tle kolumny, jak `dimAlpha` wiersza wiadomości.
    let (text, column, fill) = (PaletteTokens.text, PaletteTokens.background, PaletteTokens.codeBlockFill)
    let dark = TranscriptDim.alpha(ink: RGB(hex: text.dark), background: RGB(hex: column.dark))
    let light = TranscriptDim.alpha(ink: RGB(hex: text.light), background: RGB(hex: column.light))
    let weakest = SyntaxClass.allCases.map { kind in
      min(
        dimmedOnBlock(PaletteTokens.syntax(kind).dark, block: fill.dark, column: column.dark, alpha: dark),
        dimmedOnBlock(PaletteTokens.syntax(kind).light, block: fill.light, column: column.light, alpha: light))
    }.min() ?? 0
    #expect(weakest < TranscriptDim.minContrast, "gdyby kolory trzymały 7:1, nie trzeba by ich zdejmować")
    // Atrament, do którego wracają, trzyma próg na tle bloku po przygaszeniu.
    #expect(dimmedOnBlock(text.dark, block: fill.dark, column: column.dark, alpha: dark) >= TranscriptDim.minContrast)
    #expect(dimmedOnBlock(text.light, block: fill.light, column: column.light, alpha: light) >= TranscriptDim.minContrast)
  }

  @Test("command suggestions' selection: text ≥ 7:1, `muted` and state words ≥ 4.5:1")
  func searchSelection() {
    let selection = PaletteTokens.searchSelection
    let text = contrast(PaletteTokens.text, on: selection)
    #expect(text.dark >= 7 && text.light >= 7, "\(text)")
    // Słowo stanu stoi w kolorze stanu, tekst drugorzędny zaznaczonego wiersza w `muted`.
    let inks = [PaletteTokens.muted, PaletteTokens.wait, PaletteTokens.run, PaletteTokens.err, PaletteTokens.new]
    for ink in inks {
      let ratio = contrast(ink, on: selection)
      #expect(ratio.dark >= 4.5 && ratio.light >= 4.5, "\(ink): \(ratio)")
    }
    // Dlatego nie `muted2` (tekst drugorzędny poza zaznaczeniem) ani `done` (słowo wiersza, który ucichł).
    #expect(contrast(PaletteTokens.muted2, on: selection).dark < 4.5)
    #expect(contrast(PaletteTokens.done, on: selection).dark < 4.5)
    // The selection shows on the window's ground without an accent colour.
    let step = contrast(selection, on: PaletteTokens.surface)
    #expect(step.dark >= 1.1 && step.light >= 1.1, "\(step)")
  }

  /// The scope chip of the session search field stands on the popover glass in the fill of a chosen control: its
  /// `text` label keeps 4.5:1 on it, and the chip shows on the glass over the worst backdrop.
  @Test("session search scope chip: the label ≥ 4.5:1 on the chip, the chip shows on the popover glass")
  func searchScopeChip() {
    let chip = PaletteTokens.ctlOn(on: PaletteTokens.surface)
    let label = contrast(PaletteTokens.text, on: chip)
    #expect(label.dark >= 4.5 && label.light >= 4.5, "\(label)")
    let step = contrast(chip, on: PaletteTokens.popoverGlassWorst)
    #expect(step.dark >= 1.1 && step.light >= 1.1, "\(step)")
  }

  @Test("session search: a matched part keeps the text ink ≥ 7:1 and its mark shows on the glass, hover and plate")
  func searchMatch() {
    let mark = PaletteTokens.searchMatch
    let text = contrast(PaletteTokens.text, on: mark)
    #expect(text.dark >= 7 && text.light >= 7, "\(text)")
    for (name, ground, _, _) in sessionSearchGrounds {
      let step = contrast(mark, on: ground)
      #expect(step.dark >= 1.1 && step.light >= 1.1, "\(name): \(step)")
    }
  }

  @Test("dictation mic plate: the icon ≥ 4.5:1 on it, the lit icon ≥ 3:1, and both plates show on the card")
  func micPlate() {
    let icon = contrast(PaletteTokens.text, on: PaletteTokens.micPlate)
    #expect(icon.dark >= 4.5 && icon.light >= 4.5, "\(icon)")
    let lit = contrast(PaletteTokens.err, on: PaletteTokens.micPlateLive)
    #expect(lit.dark >= 3 && lit.light >= 3, "\(lit)")
    for plate in [PaletteTokens.micPlate, PaletteTokens.micPlateLive] {
      let step = contrast(plate, on: PaletteTokens.glassCard)
      #expect(step.dark >= 1.2 && step.light >= 1.2, "\(plate): \(step)")
    }
  }

  /// The shortcut sheet: every ink on the ground it stands on — the panel on `surface`, the "You're here"
  /// section and the key caps outside it on `surface2`, the caps inside it on `surface`, the pill on `new`.
  @Test(
    "shortcut sheet: text ≥ 4.5:1 on its ground in both themes",
    arguments: [
      (PaletteTokens.text, PaletteTokens.surface), (PaletteTokens.muted, PaletteTokens.surface),
      (PaletteTokens.muted2, PaletteTokens.surface), (PaletteTokens.text, PaletteTokens.surface2),
      (PaletteTokens.muted2, PaletteTokens.surface2), (PaletteTokens.onState, PaletteTokens.new),
    ])
  func shortcutSheet(ink: PaletteTokens.Pair, ground: PaletteTokens.Pair) {
    let ratio = contrast(ink, on: ground)
    #expect(ratio.dark >= 4.5 && ratio.light >= 4.5, "\(ink) on \(ground): \(ratio)")
  }

  @Test("akcja główna i wiersze wznowienia: napis na atramencie ≥ 7:1; wygaszona i obrysy czytelne na tle formularza")
  func presentationButtons() {
    let label = contrast(PaletteTokens.background, on: PaletteTokens.text)
    #expect(label.dark >= 7 && label.light >= 7, "„Uruchom”, „Zatwierdź”: \(label)")
    // A disabled main action is an outline with a `muted2` label: on the popover glass (the model popover) and on the
    // form sheet's ground (`systemGroupedBackground`: light #F2F2F7, dark in a sheet #1C1C1E).
    let form = PaletteTokens.Pair(dark: 0x1C1C1E, light: 0xF2F2F7)
    for surface in [PaletteTokens.popoverGlassWorst, form] {
      let ratio = contrast(PaletteTokens.muted2, on: surface)
      #expect(ratio.dark >= 4.5 && ratio.light >= 4.5, "wygaszona etykieta: \(ratio)")
    }
    // Wiersz formularza systemowego (jasny biały, ciemny #2C2C2E): „Wznów” i „Rozwidl” atramentem tekstu,
    // „Otwórz sesję” ciszej, ale dalej czytelnie.
    let row = PaletteTokens.Pair(dark: 0x2C2C2E, light: 0xFFFFFF)
    let ink = contrast(PaletteTokens.text, on: row)
    #expect(ink.dark >= 7 && ink.light >= 7, "obrys i glif w atramencie tekstu: \(ink)")
    let quiet = contrast(PaletteTokens.muted, on: row)
    #expect(quiet.dark >= 4.5 && quiet.light >= 4.5, "„Otwórz sesję” w `muted`: \(quiet)")
  }

  @Test("„Zatwierdź”: tekst na zieleni ≥ 4,5:1 w obu motywach")
  func onState() {
    let ratio = contrast(PaletteTokens.onState, on: PaletteTokens.run)
    #expect(ratio.dark >= 4.5 && ratio.light >= 4.5, "\(ratio)")
  }

  /// The time left inside the lit circle of the voice conversation across sessions: small digits in the bars'
  /// colour (`background`) on the circle filled with the error tone (`VoiceAgentSessionsCircleFace.countdown`).
  @Test("time left in the lit circle: `background` digits on the `err` fill ≥ 4.5:1 in both themes")
  func timeLeftDigitsOnErr() {
    let ratio = contrast(PaletteTokens.background, on: PaletteTokens.err)
    #expect(ratio.dark >= 4.5 && ratio.light >= 4.5, "\(ratio)")
  }

  @Test("live dialog card: region text and cursor line on the command block, Enter on amber, the note on its red plate ≥ 4.5:1")
  func liveDialogCardAA() {
    for ink in [PaletteTokens.text2, PaletteTokens.wait] {
      let ratio = contrast(ink, on: PaletteTokens.commandBlockFill)
      #expect(ratio.dark >= 4.5 && ratio.light >= 4.5, "\(ink) on the command block: \(ratio)")
    }
    let enter = contrast(PaletteTokens.onState, on: PaletteTokens.wait)
    #expect(enter.dark >= 4.5 && enter.light >= 4.5, "Enter on amber: \(enter)")
    let plate = PaletteTokens.Pair(
      dark: PaletteTokens.over(PaletteTokens.err.dark, alpha: 0.12, on: PaletteTokens.surface.dark),
      light: PaletteTokens.over(PaletteTokens.err.light, alpha: 0.12, on: PaletteTokens.surface.light))
    let note = contrast(PaletteTokens.text, on: plate)
    #expect(note.dark >= 4.5 && note.light >= 4.5, "note on its plate: \(note)")
  }

  // MARK: „Zwiększ kontrast”

  /// Kreska `border` złożona na tle: biel w ciemnym, czerń w jasnym, w kryciu tokenu.
  private func line(_ alpha: (dark: Double, light: Double), on ground: PaletteTokens.Pair) -> PaletteTokens.Pair {
    PaletteTokens.Pair(
      dark: PaletteTokens.over(0xFFFFFF, alpha: alpha.dark, on: ground.dark),
      light: PaletteTokens.over(0x000000, alpha: alpha.light, on: ground.light))
  }

  @Test("„Zwiększ kontrast”: kreska, `muted2` i `done` mają do tła ŚCIŚLE wyższy kontrast niż zwykle, w obu motywach")
  func increasedContrastIsStronger() {
    for ground in [PaletteTokens.background, PaletteTokens.surface, PaletteTokens.surface2] {
      for (normal, high) in [
        (PaletteTokens.muted2, PaletteTokens.muted2High), (PaletteTokens.done, PaletteTokens.doneHigh),
      ] {
        let usual = contrast(normal, on: ground)
        let strong = contrast(high, on: ground)
        #expect(strong.dark > usual.dark && strong.light > usual.light, "\(high) na \(ground): \(strong) wobec \(usual)")
      }
      let usual = contrast(line(PaletteTokens.borderAlpha, on: ground), on: ground)
      let strong = contrast(line(PaletteTokens.borderAlphaHigh, on: ground), on: ground)
      #expect(strong.dark > usual.dark && strong.light > usual.light, "kreska na \(ground): \(strong) wobec \(usual)")
    }
    // Hierarchia zostaje: drugi stopień wyciszenia dalej ciszej niż `muted`, a kreska w spoczynku słabiej niż
    // kreska pod wskaźnikiem (`HoverTokens.outlineStroke`).
    let quiet = contrast(PaletteTokens.muted, on: PaletteTokens.background)
    let second = contrast(PaletteTokens.muted2High, on: PaletteTokens.background)
    #expect(second.dark < quiet.dark && second.light < quiet.light, "\(second) wobec `muted` \(quiet)")
    #expect(PaletteTokens.borderAlphaHigh.dark < HoverTokens.outlineStroke)
    #expect(PaletteTokens.borderAlphaHigh.light < HoverTokens.outlineStroke)
  }

  @Test("voice strip of an Inbox card: the state's ink ≥ 3:1 on its own tint over `surface` (15 pt semibold)")
  func inboxVoiceStripInk() {
    for tone in [PaletteTokens.wait, PaletteTokens.run, PaletteTokens.new, PaletteTokens.err] {
      let alpha = InboxVoiceStripState.tintAlpha
      let tint = PaletteTokens.Pair(
        dark: PaletteTokens.over(tone.dark, alpha: alpha, on: PaletteTokens.surface.dark),
        light: PaletteTokens.over(tone.light, alpha: alpha, on: PaletteTokens.surface.light))
      let ratio = contrast(tone, on: tint)
      #expect(ratio.dark >= 3 && ratio.light >= 3, "\(tone): \(ratio)")
    }
  }
}
