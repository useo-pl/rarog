import RarogContract
import RarogCore
@testable import RarogUI
import Testing

/// The model pill in a narrow row (the phone): the model's family keeps its place and the version and the context
/// window go, so the effort and ultracode stay readable. The spoken label stays full.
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

  @Test("the session's pill: the compact text drops the version, the spoken label keeps it")
  func pillKeepsTheFullSpokenLabel() {
    let pill = ModelPillModel.make(Sample.session(extra: #""model":"claude-opus-5-5","effort":"high""#), choices: [])
    #expect(pill.text == "Opus 5.5 · high")
    #expect(pill.compactText == "Opus · high")
    #expect(pill.spoken == UICopy.modelEffortSpoken("Opus 5.5", effort: "high"))
  }

  @Test("the unknown model stays whole")
  func unknownModelStaysWhole() {
    let pill = ModelPillModel.make(nil, choices: [])
    #expect(pill.compactText == pill.text)
  }
}
