import RarogContract
import RarogCore
@testable import RarogUI
import Testing

/// The forms the model pill steps down through as the composer row narrows: the full text, the model without its
/// effort, the model's family, and last the mode pill on its own when the session has a mode, else the shortest
/// model form. The row picks the first form that fits.
@Suite struct ModelPillLadderTests {
  private static func ladder(_ extra: String) -> [String?] {
    let session = Sample.session(extra: extra)
    let modeShown = ModePillModel.make(session, busy: false) != nil
    return ModelPillModel.make(session, choices: []).ladder(modeShown: modeShown)
  }

  @Test("model, effort and mode: full, without the effort, the family, then the mode alone")
  func fullLadder() {
    #expect(Self.ladder(#""model":"claude-opus-5-5","effort":"high","herdrMode":"auto""#)
      == ["Opus 5.5 · high", "Opus 5.5", "Opus", nil])
  }

  @Test("ultracode and the context window go with the effort; the family keeps one word")
  func ultracodeAndWindow() {
    #expect(Self.ladder(#""model":"claude-opus-5[1m]","effort":"xhigh","ultracode":true,"herdrMode":"plan""#)
      == ["Opus 5 (1M) · xhigh · ultracode", "Opus 5 (1M)", "Opus", nil])
  }

  @Test("no mode reading: the last rung is the model's shortest form, never an empty row")
  func noMode() {
    #expect(Self.ladder(#""model":"claude-opus-5-5","effort":"high""#) == ["Opus 5.5 · high", "Opus 5.5", "Opus"])
  }

  @Test("no model reading: the unknown pill, then the mode alone")
  func noModel() {
    #expect(Self.ladder(#""herdrMode":"auto""#) == [UICopy.modelUnknown, nil])
  }

  @Test("neither: the unknown model pill stays")
  func neither() {
    #expect(Self.ladder("") == [UICopy.modelUnknown])
  }

  @Test("a model without effort skips the repeated form")
  func noEffort() {
    #expect(Self.ladder(#""model":"claude-fable-5-1","herdrMode":"manual""#) == ["Fable 5.1", "Fable", nil])
  }
}
