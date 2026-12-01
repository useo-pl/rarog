import Foundation

// The global stream kept in the background. Owner: voice agent. The owner of the voice conversation across sessions
// sets the input (``RarogStore/keepGlobalStreamInBackground(_:)``) while its conversation is ready and the loop is
// on, so the global stream stays open on a locked phone; without it the background stops both streams
// (`setScenePhase`).
//
// - The input is a level, not an event: the scene phase and the owner report from two places in an order nobody
//   fixes. Set in the background after the streams stopped, it opens the global stream again (only while logged in);
//   cleared in the background, it stops the streams as the background does. Set in front, it only waits for the
//   background.
// - The stream of the viewed session and the Inbox reads stop in the background either way, and the return to the
//   foreground opens fresh streams, as without the input.
// - A drop in the background is the stream's own: it reads offline and its retries bring it back.
extension RarogStore {
  /// The global stream stays open in the background.
  public var keepsGlobalStreamInBackground: Bool { globalStreamKeptInBackground }

  /// Keep the global stream open in the background (`true`) or let the background stop it (`false`). Repeating the
  /// current value changes nothing.
  public func keepGlobalStreamInBackground(_ keep: Bool) {
    guard keep != globalStreamKeptInBackground else { return }
    globalStreamKeptInBackground = keep
    guard areaPhase == .background else { return }
    guard keep else {
      stopLoops()
      return
    }
    guard state.auth == .loggedIn, globalLoop == nil else { return }
    startLoop(.global, cursor: nil)
  }

  /// The background's stop (`setScenePhase`): both streams, or with the input set only the viewed session's stream
  /// (its own rule stops it in the background) and the Inbox reads.
  func stopLoopsForBackground() {
    guard globalStreamKeptInBackground else {
      stopLoops()
      return
    }
    syncSessionLoop()
    stopInboxLoads()
  }
}
