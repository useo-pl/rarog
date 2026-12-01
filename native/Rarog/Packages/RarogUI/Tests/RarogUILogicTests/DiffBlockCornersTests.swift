@testable import RarogUI
import Testing

// The corners of the tinted blocks in an edit card's mini-diff (`Session/Rows/ToolCardView.swift`): a run of added and
// removed lines is one block with rounded outer corners, and its neighbouring lines meet with square edges, without a
// notch between them. Context lines have no tint and so no corners.

@Suite("mini-diff: rounded corners of a block of changed lines")
struct DiffBlockCornersTests {
  private typealias C = DiffBlockCorners

  @Test("a single changed line rounds all four corners")
  func singleLine() {
    #expect(C.of([.add]) == [C(top: true, bottom: true)])
  }

  @Test("removed and added lines in a row form one block: only its first top and last bottom are rounded")
  func runOfChanges() {
    #expect(C.of([.del, .add]) == [C(top: true, bottom: false), C(top: false, bottom: true)])
    #expect(
      C.of([.del, .del, .add]) == [C(top: true, bottom: false), C.square, C(top: false, bottom: true)])
  }

  @Test("context lines split blocks and have no corners")
  func contextSplits() {
    #expect(
      C.of([.ctx, .del, .add, .ctx, .add, .ctx]) == [
        C.square, C(top: true, bottom: false), C(top: false, bottom: true), C.square, C(top: true, bottom: true),
        C.square,
      ])
  }

  @Test("no lines, no corners")
  func empty() {
    #expect(C.of([]).isEmpty)
  }
}
