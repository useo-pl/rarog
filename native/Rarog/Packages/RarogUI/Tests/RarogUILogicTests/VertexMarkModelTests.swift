import Foundation
import RarogContract
import RarogCore
@testable import RarogUI
import Testing

/// Google Vertex in the app's models: the tag of a list row, the message field with its spoken label, and the model
/// choice that does not change.
@Suite("Google Vertex in the list, the field and the model sheet")
struct VertexMarkModelTests {
  private static let vertex = #""vertex":true,"vertexProcess":true"#
  private static let unknownProcess = #""vertex":true"#
  private static let notRunning = #""vertex":true,"vertexProcess":false"#

  private static func row(_ extra: String) -> SessionRowModel {
    SessionRowModel(Sample.session(state: "waiting-input", extra: extra), ordinal: nil)
  }

  @Test("list row: the tag and its spoken word for every Vertex conversation, none without the field")
  func listRow() {
    for extra in [Self.vertex, Self.unknownProcess, Self.notRunning] {
      let row = Self.row(extra)
      #expect(row.vertexTag == "Vertex", "\(extra)")
      #expect(row.spoken(now: Sample.now, marksOwnerTurn: true).contains(", Vertex, "), "\(extra)")
    }
    for extra in ["", #""vertex":false,"vertexProcess":false"#] {
      let row = Self.row(extra)
      #expect(row.vertexTag == nil, "\(extra)")
      #expect(!row.spoken(now: Sample.now, marksOwnerTurn: true).contains("Vertex"), "\(extra)")
    }
  }

  @Test("message field: closed without a line under it only off Vertex; an unknown process takes text")
  func field() {
    let closed = ComposerModel.make(state: Sample.state(session: Sample.session(extra: Self.notRunning)), sessionId: "s1")
    #expect(closed == ComposerModel(editable: false, reason: nil))
    for extra in [Self.vertex, Self.unknownProcess] {
      let open = ComposerModel.make(state: Sample.state(session: Sample.session(extra: extra)), sessionId: "s1")
      #expect(open == ComposerModel(editable: true, reason: nil), "\(extra)")
    }
  }

  @Test("message field: VoiceOver hears the mark after the field's label")
  func fieldLabel() {
    #expect(ComposerModel.fieldLabel(placeholder: "Napisz", vertex: nil) == "Napisz")
    #expect(ComposerModel.fieldLabel(placeholder: "Napisz", vertex: .vertex) == "Napisz, Vertex")
    #expect(ComposerModel.fieldLabel(placeholder: "Napisz", vertex: .notRunning) == "Napisz, bez Vertex")
  }

  @Test("the start of an agent keeps its activity line off Vertex")
  func startingLine() {
    let state = Sample.state(session: Sample.session(state: "starting", extra: Self.notRunning))
    let ordinary = Sample.state(session: Sample.session(state: "starting"))
    let line = ActivityRowLine.make(state: state, sessionId: "s1", now: Sample.now)
    #expect(line != nil && line == ActivityRowLine.make(state: ordinary, sessionId: "s1", now: Sample.now))
  }

  @Test("model sheet: a locked model drops a model chosen before, effort still goes out")
  func lockedModel() {
    let choices = [
      ModelChoice(value: "opus", label: "Opus", effortLevels: [.high, .max]),
      ModelChoice(value: "fable", label: "Fable", effortLevels: [.high, .max]),
    ]
    let current = ModelSelection(model: "opus", effort: .high)
    var draft = ModelDraft()
    draft.pick(model: "fable", options: choices)
    draft.pick(effort: .max)
    #expect(ModelSheetModel.patch(current: current, draft: draft.keepingModel(true), options: choices)
      == ModelSelection(model: nil, effort: .max))
    #expect(draft.keepingModel(true).selection(current: current, options: choices).model == "opus")
    #expect(ModelSheetModel.patch(current: current, draft: draft.keepingModel(false), options: choices)
      == ModelSelection(model: "fable", effort: .max))
  }
}
