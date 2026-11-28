import Foundation
@testable import RarogUI
import Testing

// Plural forms of the coordinator's counts in both catalog languages. The test process stays pinned to `pl`, so the
// English column goes through `L(_:language:)`; Polish checks 1, 2, 5, 12 and 22, where `few` and `many` part.
@Suite("coordinator copy: plural forms in English and Polish")
struct CoordinationCopyTests {
  static let nb = "\u{00A0}"

  /// Each dot group and the thread count: key, English one and other, Polish one, few and many.
  static let counts: [(key: String, en: (String, String), pl: (String, String, String))] = [
    ("coordination.dots.failed", ("failed", "failed"), ("nieudany", "nieudane", "nieudanych")),
    ("coordination.dots.waiting", ("waiting", "waiting"), ("czeka", "czekają", "czeka")),
    ("coordination.dots.done", ("done", "done"), ("gotowy", "gotowe", "gotowych")),
    ("coordination.dots.working", ("working", "working"), ("pracuje", "pracują", "pracuje")),
    ("coordination.dots.idle", ("idle", "idle"), ("bezczynny", "bezczynne", "bezczynnych")),
    ("coordination.threadCount", ("thread", "threads"), ("wątek", "wątki", "wątków")),
  ]

  @Test("dot groups and the thread count: number, no-break space, the word in its form")
  func countForms() {
    for row in Self.counts {
      let (enOne, enOther) = row.en
      let (plOne, plFew, plMany) = row.pl
      #expect(L(row.key, language: .en, 1) == "1\(Self.nb)\(enOne)", "\(row.key)")
      #expect(L(row.key, language: .en, 2) == "2\(Self.nb)\(enOther)", "\(row.key)")
      #expect(L(row.key, language: .pl, 1) == "1\(Self.nb)\(plOne)", "\(row.key)")
      #expect(L(row.key, language: .pl, 2) == "2\(Self.nb)\(plFew)", "\(row.key)")
      #expect(L(row.key, language: .pl, 5) == "5\(Self.nb)\(plMany)", "\(row.key)")
      #expect(L(row.key, language: .pl, 12) == "12\(Self.nb)\(plMany)", "\(row.key)")
      #expect(L(row.key, language: .pl, 22) == "22\(Self.nb)\(plFew)", "\(row.key)")
    }
  }

  @Test("chevron label for VoiceOver: Show N threads")
  func chevronShow() {
    #expect(L("coordination.chevron.show", language: .en, 1) == "Show 1 thread")
    #expect(L("coordination.chevron.show", language: .en, 2) == "Show 2 threads")
    #expect(L("coordination.chevron.show", language: .pl, 1) == "Pokaż 1 wątek")
    #expect(L("coordination.chevron.show", language: .pl, 2) == "Pokaż 2 wątki")
    #expect(L("coordination.chevron.show", language: .pl, 5) == "Pokaż 5 wątków")
    #expect(L("coordination.chevron.show", language: .pl, 22) == "Pokaż 22 wątki")
  }

  @Test("ready card detail: two independent plurals, commits then files")
  func readyCardDetail() {
    let key = "coordination.readyCard.detail"
    #expect(L(key, language: .en, 1, 1) == "1 commit, 1 file. Checks passed.")
    #expect(L(key, language: .en, 3, 6) == "3 commits, 6 files. Checks passed.")
    #expect(L(key, language: .pl, 1, 1) == "1 commit, 1 plik. Sprawdzenia przeszły.")
    #expect(L(key, language: .pl, 2, 5) == "2 commity, 5 plików. Sprawdzenia przeszły.")
    #expect(L(key, language: .pl, 5, 22) == "5 commitów, 22 pliki. Sprawdzenia przeszły.")
    #expect(L(key, language: .pl, 22, 12) == "22 commity, 12 plików. Sprawdzenia przeszły.")
  }

  @Test("registry functions pass their counts through in the test language")
  func registry() {
    #expect(UICopy.coordinationThreadCount(5) == "5\(Self.nb)wątków")
    #expect(UICopy.coordinationReadyCardDetail(commits: 3, files: 6) == "3 commity, 6 plików. Sprawdzenia przeszły.")
  }
}
