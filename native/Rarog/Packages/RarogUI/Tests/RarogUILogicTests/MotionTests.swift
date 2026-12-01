@testable import RarogUI
import Testing

// The single motion rule (`Theme/Motion.swift`): one curve for every move, and Reduce Motion turns a move into a
// short cross-fade or into no animation at all, decided in one place.

@Suite("motion: one curve and the Reduce Motion rule")
struct MotionTests {
  @Test("with Reduce Motion every move is the short cross-fade or nothing")
  func reduceMotionFadesOrStops() {
    for move in Motion.Move.allCases {
      let reduced = Motion.timing(for: move, reduceMotion: true)
      if let reduced {
        #expect(reduced == Motion.reducedFade, "\(move): only the cross-fade under Reduce Motion")
      }
    }
  }

  @Test("the cross-fade is linear, short and starts at once")
  func reducedFadeShape() {
    #expect(Motion.reducedFade.curve == .linear)
    #expect(Motion.reducedFade.delay == 0)
    #expect(Motion.reducedFade.duration > 0)
    #expect(Motion.reducedFade.duration < Motion.timing(for: .contentFade, reduceMotion: false)!.duration)
  }

  @Test("without Reduce Motion every move animates")
  func fullMotionAnimates() {
    for move in Motion.Move.allCases {
      let full = Motion.timing(for: move, reduceMotion: false)
      #expect(full != nil, "\(move)")
      #expect((full?.duration ?? 0) > 0, "\(move)")
    }
  }

  @Test("moves of place or size stop under Reduce Motion; moves of presence fade")
  func placeStopsPresenceFades() {
    for move in [Motion.Move.segmentPlate, .tabPlateShort, .tabPlateLong, .cardCollapse, .contentShift, .dotRing,
                 .dotGrow] {
      #expect(Motion.timing(for: move, reduceMotion: true) == nil, "\(move)")
    }
    for move in [Motion.Move.surface, .bubble, .contentFade, .dotFadeOut, .stateColor] {
      #expect(Motion.timing(for: move, reduceMotion: true) == Motion.reducedFade, "\(move)")
    }
  }

  @Test("the new dot colour grows after the old one has started to fade")
  func dotSequence() throws {
    let fadeOut = try #require(Motion.timing(for: .dotFadeOut, reduceMotion: false))
    let grow = try #require(Motion.timing(for: .dotGrow, reduceMotion: false))
    let ring = try #require(Motion.timing(for: .dotRing, reduceMotion: false))
    #expect(grow.delay > 0 && grow.delay < fadeOut.duration)
    #expect(ring.delay > grow.delay)
  }
}
