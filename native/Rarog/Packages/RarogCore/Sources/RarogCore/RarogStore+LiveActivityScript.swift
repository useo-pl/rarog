#if DEBUG
import Foundation
import RarogContract

// The server's fields of the Live Activity in UI test mode, Debug build only. Owner: Live Activity.
//
// The app starts the tile with its own counters; the workflow runs, the "+N", the plan limits and the Mac load come
// from the server's `liveactivity` push right after the token registration (`RarogStore+LiveActivity.swift`). The
// demo server has no APNs channel and `simctl push` delivers only app notifications, never an activity update, so a
// UI test recording against the demo hands the app the content state of that push at launch, and the start content
// carries its server fields. Counters, `top`, `updatedEpoch` and the stale date stay
// the app's: the writer tells the start content apart by `updatedEpoch`, and counter writes overlay the content the
// system holds, so the scripted fields stay on the tile after every write. None of this exists in a Release build.

extension RarogStore {
  /// UI test mode: `json` is an `aps.content-state` of the server's push (`LiveActivityContentState`, decoded and
  /// checked by the contract); its workflows, "+N", limits and Mac load go onto every tile this process starts.
  /// A state the contract refuses throws and leaves the tile as the app starts it.
  public func scriptLiveActivityServerFields(_ json: Data) throws {
    liveRuntime.scriptedServerFields = try JSONDecoder().decode(LiveActivityContentState.self, from: json)
  }

  /// The start content with the scripted server fields, or unchanged without a script.
  func withScriptedServerFields(_ content: LiveActivityContentState) -> LiveActivityContentState {
    guard let server = liveRuntime.scriptedServerFields else { return content }
    var merged = content
    merged.workflows = server.workflows
    merged.moreWorkflows = server.moreWorkflows
    merged.limits = server.limits
    merged.mac = server.mac
    return merged
  }
}
#endif
