import RarogContract
import RarogCore
@testable import RarogUI
import Testing

/// The model name shortened to its family: the version and the context window go (the last model form of the
/// composer row's ladder, `ModelPillLadderTests`).
@Suite struct ModelPillCompactTests {
  @Test("the family and the effort stay, the version and the window go", arguments: [
    ("Opus 5.5 · high", "Opus · high"),
    ("Opus 5 (1M) · xhigh · ultracode", "Opus · xhigh · ultracode"),
    ("Fable 5.1", "Fable"),
    ("Sonnet 4.6 (1M)", "Sonnet"),
  ])
  func shortensTheModelName(full: String, compact: String) {
    #expect(ModelPillModel.compact(full) == compact)
  }

  @Test("a label without a version, an unknown shape and the unknown model stay as they are", arguments: [
    "Opus · high", "gpt-5.1-codex", "model?", "",
  ])
  func keepsLabelsWithNothingToCut(text: String) {
    #expect(ModelPillModel.compact(text) == text)
  }
}
