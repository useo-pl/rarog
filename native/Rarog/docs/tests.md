# Tests

Part of the app description: [native/Rarog/README.md](../README.md).

```
bash scripts/ios-check.sh                 # package swift test + XCUITest on the simulator + device build
                                          # + languages of the built app (scripts/ios-app-languages.sh)
RAROG_IOS_QUICK=1 bash scripts/ios-check.sh                       # quick: no XCUITest, no device build
RAROG_IOS_QUICK=1 RAROG_IOS_UI_TESTS=ProjectsUITests,PushUITests/testA bash scripts/ios-check.sh
pnpm run check                            # repo gate; the swift-contract step = RarogContract on golden frames
bash scripts/ios-test.sh RarogUIKitTests/HeaderChromeTests  # selected tests, next to a gate (below)
```

`ios-check.sh` and `pnpm run check` run outside the Claude Code sandbox, because the Swift caches live in the
system temporary directory. The scripts set `DEVELOPER_DIR` themselves when `xcode-select` points at
CommandLineTools, which lacks the Swift Testing macros.

**Which tests when.** The full gate takes over an hour; most of it is XCUITest, because every test launches the app
and pairs it with the demo. During work you pick tests explicitly: the classes the change touches, plus the tests of
the packages that depend on the changed one (from the packages' `Package.swift`, transitive dependencies included).
Changed package → package tests to run with it:

- `RarogContract` → all packages;
- `RarogTransport` → `RarogCore`, `RarogUI`, `RarogTerminal`, `RarogIroh`;
- `RarogCore` → `RarogUI`, `RarogTerminal`;
- `RarogUI` → `RarogTerminal`;
- `RarogActivity` → `RarogCore` (its tests only).

The app (`Rarog.xcodeproj`) depends on all of them. The quick gate (`RAROG_IOS_QUICK=1`) is
NOT a selective mode: it runs every package and all of UIKit, picks only the XCUITest classes (`RAROG_IOS_UI_TESTS`),
and its result says "quick gate green — NOT full". The full gate runs once, before merging, and only when the change
touches the contract (`shared/src/protocol.ts`, `RarogContract`) or code shared by many screens.

**Selected tests next to other sessions.** Selected tests do not wait for the full gate's lock (below); they run next
to it, on their own resources. `scripts/ios-test.sh` runs exactly the tests you name and never picks any itself
(without arguments it refuses):

```
bash scripts/ios-test.sh RarogUIKitTests/HeaderChromeTests         # UIKit class, own simulator (template clone)
bash scripts/ios-test.sh RarogUITests/FlowUITests/testPairListTranscriptSendEcho  # XCUITest, fresh demo server
bash scripts/ios-test.sh RarogTerminalTests/SwiftTermSurfaceTests  # UIKit tests of a package (package scheme)
bash scripts/ios-test.sh --package RarogUI --filter CardsTests     # swift test of a package on macOS
bash scripts/ios-test.sh --build                                   # only the app build for the simulator
```

Several `<target>/<Class>[/<test>]` items go into one run; a target alone (a whole test bundle) is refused. The script
runs outside the Claude Code sandbox, like the gate. What it does, and what a hand-written command needs too:

- a package: `RAROG_COPY_LANGUAGE=pl DEVELOPER_DIR=<full Xcode> xcrun swift test --package-path
  native/Rarog/Packages/<Package> --filter <Class>` (`--force-resolved-versions` when the package has a
  `Package.resolved`). The full Xcode directory for `DEVELOPER_DIR` comes from the shell function
  `rarog_xcode_developer_dir`: `source scripts/xcode-toolchain.sh`, then `DEVELOPER_DIR="$(rarog_xcode_developer_dir)"`
  (exit code 1 and no output when there is no full Xcode). Without `RAROG_COPY_LANGUAGE` the test process crashes at
  its first copy lookup (`preconditionFailure` in `CopyLanguage.current`, with a message that names
  `RAROG_COPY_LANGUAGE=pl`; see `docs/localization.md`, "Tests"). The test process locale is `pl_PL` whatever the
  Mac's region, and a test of another region or time zone passes `locale:` and `timeZone:` explicitly.
  `RarogContract` builds its server sentence catalog into `RarogContract_RarogContract.bundle`, which every package
  that depends on it builds too; `ServerCatalogTests` formats from those resources. The script passes no
  `RAROG_DEMO_PORT`, so the package flow tests skip themselves (they run in the full gate, or by hand: "Demo server
  for the gate" below);
- the simulator: one `xcodebuild test` per scheme with `-only-testing:<target>/<Class>`, `-destination id=<udid>` of
  a simulator of the run's own (type `RAROG_IOS_SIMULATOR`, by default the gate's `iPad Pro 11-inch (M5)`), which it
  shuts down and deletes at the end, also after a red or interrupted run; other simulators stay untouched. That
  simulator is a clone (`xcrun simctl clone`) of a template, one per device type and newest iOS runtime, named
  `rarog-ios-test-template-<runtime>-<device type>` and shared by all worktrees. A clone of a template that has
  booted once skips the first boot of a new simulator, the slowest start. The first run that finds no
  template creates it under the lock `$TMPDIR/rarog-ios-test/template.lock` (a second run waits for it): it creates
  `rarog-ios-test-<pid>-template`, boots it until `xcrun simctl bootstatus` ends, shuts it down, and only then gives
  it the template name, so a template under that name has always booted once. With no template (no iOS runtime, a
  failed first boot) or a failed clone, the run creates a new simulator (`xcrun simctl create`) and says so in one
  line. Before the tests the run boots its simulator (`xcrun simctl bootstatus -b`, at most `RAROG_IOS_BOOT_LIMIT`
  seconds, 300 by default) and prints
  `== time: simulator boot: <N> s`; a boot that does not finish is not an error, since `xcodebuild` boots the
  simulator itself. The template stays; delete it with `xcrun simctl delete <udid>`. Every `xcodebuild test`
  gets the `RAROG_XCODE_PACKAGE_ARGS` flags, `-testLanguage pl -testRegion PL`, `-collect-test-diagnostics never` and
  `-test-timeouts-enabled YES -default-test-execution-time-allowance 300`, the same per-test limit as the gate ("Hung
  run" below). For UIKit tests the `Rarog` scheme sets `RAROG_COPY_LANGUAGE=pl`; a package scheme (`xcodebuild test
  -scheme RarogTerminal`, run from the package directory) does not, so the script exports
  `TEST_RUNNER_RAROG_COPY_LANGUAGE=pl`;
- the queue: at most 2 runs with a simulator at once on this Mac, from all worktrees together (`SIM_SLOTS` in the
  script). Each run is a whole iOS that starts anew, and four at once hold a 14-core Mac at 100% CPU with its
  memory full. The next run waits for a free slot (`$TMPDIR/rarog-ios-test/slots/<n>`, a lock like the port
  reservation below), prints at once and then every minute `ios-test: waiting for a simulator slot …` with the pids
  that hold the slots, and fails after `RAROG_IOS_SLOT_WAIT` seconds (7200 by default). After a wait it prints
  `ios-test: simulator slot taken after … s`. The wait does not count into `RAROG_IOS_TEST_LIMIT`, but it does count
  into a `timeout` of your own around the script, so run the script in the background. `--package` and `--build`
  start no simulator and do not wait; the full gate takes no slot;
- DerivedData: one fixed `-derivedDataPath` per worktree, `$TMPDIR/rarog-ios-test/<worktree directory>-<hash of its
  path>/` with `app/` for the app and `<Package>/` for a package scheme, so the next run in the same worktree builds
  incrementally. It is never in `/tmp` and not in the repo. Its `worktree-path` file holds the worktree's full
  path. `--build` builds into the same `app/`
  (`-destination "generic/platform=iOS Simulator"`), without a simulator;
- XCUITest (`RarogUITests`): a fresh demo server on a free port from 18940–18989, never 8930 (the live Rarog) and
  not 18931, which the full gate takes. The run first reserves the port for itself: it creates the directory
  `$TMPDIR/rarog-ios-test/ports/<port>` with `mkdir`, which only one run wins, writes its pid there and removes it on
  every exit. A port reserved by a live run is skipped; a reservation whose pid is dead is taken over. The server
  starts through `scripts/ios-demo.sh` (`env -i` with an explicit variable list, see "Demo server for the gate") with
  a data directory under that DerivedData directory. The run waits until its own server process is alive, `/health`
  answers and the port's listener belongs to that process tree; an own server that exits first (say, the port was
  taken meanwhile) loses its port, and the run tries the next one, at most three times. The port reaches the tests
  as `TEST_RUNNER_RAROG_DEMO_PORT` exported in the environment of `xcodebuild` (passed as an argument, it becomes a
  build setting, and the flow tests skip themselves). The host push relay (`scripts/ios-push.sh`) runs for the run's
  simulator. At the end the run stops only its own demo and relay, then frees the port reservation;
- output and limits: the full log goes to `<step>.log` in that DerivedData directory and stays only after a failure,
  whose message prints its path. The screen shows failed and skipped tests, errors and one result line with the
  number of tests that ran. A filter that ran no test is a failure ("no tests ran", exit code 1), not green. Each
  `xcodebuild` or `swift` command stops after `RAROG_IOS_TEST_LIMIT` seconds (3600 by default) with exit code 124.
  Stopping an own process, at the limit and at exit, sends SIGTERM to its process tree and SIGKILL after 5 seconds
  to whatever of that tree is still alive, so a process that ignores SIGTERM cannot keep the simulator and the demo;
- a failure: repeat only that test. Check an XCUITest failure first on the gate's simulator type (`iPad Pro 11-inch
  (M5)`, `RAROG_IOS_SIMULATOR`), and establish a regression by comparing with `main`, not from a single failure.
  First shortcut of a process: each app process starts without a hardware keyboard, and XCUITest connects one only
  around each key. On a simulator that has already received a key from XCUITest (the full gate, a whole class), the
  first Cmd+B, Cmd+I or Cmd+U of a new app process never reaches the app (`UIApplication.sendEvent(_:)` gets no
  press), so its menu command does not run; other first keys (Cmd+L, Cmd+J, the right arrow, Option+Cmd+I) and any
  key after a delivered one arrive. The `UIMainMenuSystem` setting `textFormattingPreference = .removed` does not
  change this, and where the key is lost is not established. So a test sends an idle right arrow, with no text
  field focused, before its first shortcut in every app process; `InspectorUITests` does it in
  `launch(shortcuts: true)` and `relaunch`. A lone Shift is not enough: it is sometimes lost too. Only tests with
  shortcuts do it, because a delivered key changes layout: with it the diff window of
  `testLongFileCollapseAndShrinkKeepWindowContent` pins the file header 44 pt higher.

**Queue.** Several gates at once (from different worktrees) overload the Mac: XCUITest slows down several times,
fails on timeouts, and the failures need repeating. `ios-check.sh` therefore waits for its turn on a lock shared by
all worktrees (`/tmp/rarog-ios-check.lock`, `RAROG_IOS_LOCK`); it reports every minute whom it waits for, and fails
after `RAROG_IOS_LOCK_WAIT` (2 h by default). It takes over the lock of a gate whose process is dead. Tests of the
queue and the quick gate: `server/test/scripts-ios-check-demo.test.ts`.

**Hung run.** After a failure `xcodebuild` collects simulator diagnostics by default, for up to 10 minutes, so
`xcodebuild test` runs with `-collect-test-diagnostics never` and the full log goes to a file; the gate shows the
result lines and prints the log path on failure. A log that does not grow for `RAROG_IOS_SILENCE` seconds (600 by
default) ends the gate's own `xcodebuild` (SIGTERM, then SIGKILL after `RAROG_IOS_KILL_GRACE` seconds, 10 by
default) and the gate with exit code 124, at once. Any other failure on the simulator or in the build does not stop
the gate: the remaining steps run (RarogTerminal tests, device build), the result lists the red steps, and the exit
code is the first failure's.

The silence guard does not catch a test that hangs on 60 s steps ("App animations complete notification not
received"), because `xcodebuild` writes a line at every step and such a test can stand for tens of minutes. So every
`xcodebuild test` of the `Rarog` scheme also has a per-test limit, `-test-timeouts-enabled YES
-default-test-execution-time-allowance 300` (about 3× the longest healthy XCUITest). A test over the limit fails with
"Test exceeded execution time allowance of …"; XCTest takes a spindump, restarts the test process and moves on, and
`xcodebuild` ends with code 65. The limit rounds up to a full minute, and `-collect-test-diagnostics never` does not
turn off the spindump. Exception: `TreeListAnchorTests` (UIKit) sets `executionTimeAllowance = 600` in `setUp`,
because its healthy anchor test takes about 150 s and its measuring loops slow down under load. The 60 s steps also
happen on an idle Mac and in full-screen mode; their cause is unknown.

**Waiting for an element.** XCUITest waits through `waitForAppearance(timeout:)` from `DemoServer.swift`, never
`waitForExistence(timeout:)`: the latter checks the element for the first time only after at least 1 s, even when it
is already there. A test reads the frame of an element that may still be moving (a panel animation, the keyboard,
the suggestion list) after `DemoServer.waitUntilStill(_:)`. The guard `server/test/native-ui-test-waits.test.ts`
fails on any use of `waitForExistence` in `RarogUITests` outside the helper.

**App window in the simulator.** iPadOS 26 lets you drag the app out of full screen by the window's top bar.
SpringBoard remembers that window size and opens the app as a floating window from then on, also after a relaunch,
a simulator restart and an uninstall. XCUITest then computes frames in a smaller, shifted window and fails far from
the cause. Two rules:

- never `swipeLeft()` on `tabs.bar`: the bar's frame reaches up to the top of the window, so that gesture starts on
  the navigation bar and moves the window;
- before XCUITest the gate shuts the simulator down and deletes Rarog's remembered window size from its app state
  database (`sim_window_reset` in `ios-check.sh`; key `SBApplicationLastWindowSizePerDisplayOrdinalKey` in
  `Library/FrontBoard/applicationState.db`). This is a private system database: when it is missing or has another
  schema, the gate carries on and says so in the result.

**App identity: one source in the scripts, and a guard.** The app's bundle id (`ai.rarog.app`) for the iOS scripts
lives in one file, `scripts/ios-identity.sh` (`IOS_BUNDLE_ID`). It holds assignments only (no Xcode, no `ios_die`, no
output), so it can be sourced under `set -euo pipefail`. `ios-lib.sh` (build and install; the file is also on the
`ios_scripts_clean` key script list) and `ios-check.sh` (the `simctl push` relay, the window size reset) read it, and
the script tests take the value from it instead of a literal. `server/test/product-identity-guard.test.ts` in
`pnpm run check` keeps the identity sources in step: the bundle id of the `Rarog` target, the widget and notification
extension ids under it, the push relay topic (`APP_TOPIC` in `relay/src/identity.ts`, `RELAY_APP_TOPIC` in
`shared/src/relay.ts`), the display names against `app.appName`, the URL scheme across
`PushRouting`, `LiveActivityPresentation`, `PairingLinkWire` and the server's `PAIRING_LINK_SCHEME`, and the Keychain
groups. Changing one source without the others fails the test with the values and their `file:line`. The negative
half of the guard (the old product name in user-facing text) is described in `docs/localization.md`, "Guards". UI
tests open app URLs only through the `rarog://` scheme.

**Demo server for the gate.** `ios-check.sh` starts a fresh demo server on `127.0.0.1:18931` for the run
(`RAROG_IOS_DEMO_PORT`; a port taken by any service is an error, 8930 never). Package integration tests get the port
through `RAROG_DEMO_PORT` and change the seeds, the demo sessions the server creates at start (`RarogCore` sends a
message to the first sendable session of the list). XCUITest expects untouched seeds, so before `xcodebuild test`
the gate stops its demo, waits up to 5 s for the port, and starts a second fresh demo with a new data directory;
XCUITest gets the same port through `TEST_RUNNER_RAROG_DEMO_PORT`. That demo serves every XCUITest class of the run,
and a seed changed by one class stays changed for the next ones. So the `FlowUITests` test that no key approves a
card uses a card of its own session from the demo control (`/api/demo/control`, scenario `permission`), not the seed card
of `demo-willow`: the test denies its card at the end, and `HeaderChromeUITests`, which runs after it, measures the
amber tab of `demo-willow`, which waits for a permission. The server starts
through `scripts/ios-demo.sh` with `env -i` and an explicit variable list (no inherited `RAROG_MIN_CLIENT_BUILD` or
`RAROG_IROH`), and cleanup stops only its own process tree (`server/test/scripts-ios-demo.test.ts`, phase order in
`server/test/scripts-ios-check-demo.test.ts`). Without `RAROG_DEMO_PORT`, the package flow tests skip themselves.
Manually (port 18931 only when no full gate is running; next to a gate, take another free port):

```
P=18931; D=$(mktemp -d "$TMPDIR/rarog-demo.XXXXXX")
RAROG_DEMO=1 RAROG_PORT=$P RAROG_ORIGINS=http://127.0.0.1:$P RAROG_DATA_DIR=$D pnpm run demo:server &
RAROG_COPY_LANGUAGE=pl RAROG_DEMO_PORT=$P swift test --package-path native/Rarog/Packages/RarogTransport
RAROG_COPY_LANGUAGE=pl RAROG_DEMO_PORT=$P swift test --package-path native/Rarog/Packages/RarogCore  # pairing → echo
```

Never port 8930 (the live Rarog). At the end the gate builds for the device (`generic/platform=iOS`) without
installing anything: unsigned by default (automatic signing needs an Apple account signed in to Xcode, otherwise
xcodebuild ends with "No Accounts"), signed with `RAROG_IOS_SIGN=1`; `RAROG_IOS_SKIP_DEVICE=1` skips it.

**What the tests cover.** The test name says the area; the class's own doc comment says the scenario. The groups:

- packages, `swift test`: logic of each package (reducers, outbox, transport, copy catalogs, markdown, models),
  among them the rule that keeps a running recording in the background (`BackgroundRecordingTests` in RarogCore),
  the background rule of a voice conversation (`VoiceAgentWatchTests`) and
  the locked-phone monitor's hold, heartbeat and lines on a manual clock (`LockedPhoneMonitorTests`, with the store's
  question to the server in `StoreLockedPhoneTests`), what the app's microphone reports for the voice Live Activity:
  a conversation's phase from its status and a waiting prompt, and the session it names by project and name, never
  by a prompt's text (`DictationCenterTests`, `VoiceAgentInboxTests`,
  `VoiceAgentSessionsConversationTests`), and the activity's state, which encodes only its kind, phase, scope, start
  time, a conversation's end and the session's project and name cut to their ceiling
  (`VoiceActivityAttributesTests`), and its words, subject line, VoiceOver label, colour of each phase, glyph and
  the timer that counts down to a conversation's end (`VoiceActivityPresentationTests`);
- `RarogUIKitTests`: a separate XCTest target without the production app host, for real view controllers and layout
  (`ComposerPrimaryButtonTests`, `InspectorWidthTests`, `TreeListAnchorTests`, `PanelSwipeOwnersTests`, which builds
  plain views in a scroll view and checks that the window's swipe counts a sideways start on them as the scroll
  view's only while it can scroll sideways now: content wider than it, insets counted, scrolling on, no vertical
  first step; `LiveActivityViewTests`, which renders
  the Live Activity views in both themes and writes PNGs with `TEST_RUNNER_RAROG_LA_SNAPSHOT_DIR=<dir>`;
  `VoiceActivityViewTests`, which keeps the voice Live Activity's Lock Screen tile under 90 pt at the default type
  size (also with names at their ceiling and a waiting prompt), stops it growing past its type limit, checks the
  phase's colour and writes the tile of each state with `TEST_RUNNER_RAROG_VOICE_LA_SNAPSHOT_DIR=<dir>`;
  `ListFilterBarTests`, which writes the list alone under the Needs You segment and, in the light theme, a result
  the voice agent picked up between a fresh and a read one with `TEST_RUNNER_RAROG_LIST_SNAPSHOT_DIR=<dir>`, a phone
  picture with `RAROG_IOS_SIMULATOR="iPhone 17 Pro"`; `ProjectTabBarTests`, which draws the tab bar on every display
  frame while the current tab moves between the kept session and its terminal and writes the frames as PNG with their
  runs along the label's axis with `TEST_RUNNER_RAROG_TABS_FRAMES_DIR=<dir>` (these pictures come from
  `CALayer.render(in:)`, which draws the rim of a continuous capsule, such as the current tab's plate, with short
  vertical ticks at its ends that the screen does not show); `VoiceAgentSessionsListButtonTests`, which holds
  the list bar's voice conversation button under the open drawer's tap gate (held by a drag it opens nothing, let go
  it opens the mode's consent; the demo never offers the mode, so no XCUITest reaches the button);
  `VoiceAgentSessionsBarTests`, which
  checks the lit circle in the list bar and in the session header by its pixels (the state's tone, a bar in the
  background colour, on iPhone, in the iPad list column, in the session header with the list column hidden and on the
  Inbox), that the circle on the Inbox ends the owner's conversation, that from the Inbox to a session opened from a
  card and back one circle and one prompt card stand, that the end sentence stands in one line above the session screen
  and the Inbox and a tap removes it, that the screen does not move while the conversation only runs, and that a long
  title keeps the header's icon group with the circle out of the bar's overflow (an iPhone test, skipped elsewhere: run
  it with `RAROG_IOS_SIMULATOR="iPhone 17 Pro"`), and writes the voice conversation across sessions (the lit circle in
  both themes, the iPad list column in each state, with a three-line and a 1000-character waiting prompt, the mode's
  consent page, the session screen's header and the Inbox on iPhone running, with a waiting prompt and after the end,
  and on iPad with the list column hidden and with both columns; the iPhone pictures with `RAROG_IOS_SIMULATOR="iPhone
  17 Pro"`) with `TEST_RUNNER_RAROG_VOICE_SESSIONS_SNAPSHOT_DIR=<dir>`), and for app files it compiles itself
  (`membershipExceptions`: `TunnelCoordinator`, `TunnelTrace`, `RelayGates`, `VoiceActivityController` and others) with
  the fake tunnel from `RarogTransportTesting` (`TunnelCoordinatorTests`, `RelayGatesTests`, `SettingsSheetServerTests`)
  or a fake of ActivityKit and a real microphone center with recording places of the test's own
  (`VoiceActivityControllerTests`: the voice Live Activity's start, update and end, an update on a new phase or subject
  that keeps the timer, another kind that starts it anew, whether the background rule counts the tile as shown (granted,
  refused, removed), leftovers at launch, a refused request, the End button's handler and its lines, the asleep
  conversation's tile: ended with Resume until the sleep's end, taken off with the sleep and before a new recording's
  tile; the fake keeps an ended tile until its dismissal date). A debug build launched with
  `RAROG_UI_TEST_VOICE_ASLEEP=1` posts the asleep tile on its first active scene, for a screenshot of the real tile on a
  simulator.
- `RarogUITests` (XCUITest against the demo): `FlowUITests` (pair, list, transcript, send, decision cards),
  `CardsUITests`, `HeaderUITests` (status line, git, the diff window, the model pill), `PopoverGlassUITests` (a
  debug build launched with `RAROG_UI_TEST_GLASS_PROBE=swiftui` or `uikit` puts stripes at transcript line pitch, two
  greys 80 levels apart, in a window of its own under a real SwiftUI or UIKit popover and the session search's
  floating card, `PopoverGlassProbe`; the test reads the screenshot and asks each glass to keep between 2 and 10
  levels of the stripes' swing (the tint without the blur keeps about 22), the SwiftUI popover and the card also
  after the app comes back from the background; with `RAROG_SCREENSHOT_DIR` it writes the screenshots and the
  measured levels there; the glass's blur leaves no animation running, so the app goes idle
  while a popover or the phone's sheet stands and XCUITest steps over it do not wait out the idle timeout),
  `ProjectsUITests`, `ListStripItemsUITests` (the list bar's search, New Session and Settings in the strip of the
  folded `iPhone Duo`, in the bar's row elsewhere, each opening its window),
  `ProjectTreeUITests`, `QuestionUITests`, `MarkdownUITests`, `AttachmentUITests`, `VoiceUITests`,
  `CommandSuggestionsUITests`, `AccessibilityUITests`, `InspectorUITests`, `AboutUITests` (Settings → About: the
  version row and the Licenses page), `WindowsUITests` (the app gets a fake
  terminal through `RAROG_UI_TEST_FAKE_TERMINAL=1`; its `testMeasure` runs only with `RAROG_E0_MEASURE=1` and writes
  `pomiary-ipad.txt` or `pomiary-iphone.txt` to `RAROG_SCREENSHOT_DIR`), `PushUITests`, `PairingUITests`,
  `LiveActivityUITests`, `EnglishSmokeUITests` (the app in English: pairing, the list, Settings, a permission card),
  `AcceptanceUITests` (drives the demo through `/api/demo/control`; `server/src/demo/control.ts` serves that route
  only in demo mode and only to a loopback connection with an allowed `http:` origin and the header
  `X-Rarog-Demo-Token: demo`), `RegularPhoneUITests` (a phone at a regular width: a debug build launched with
  `RAROG_UI_TEST_SIZE_CLASS=regular` gives every window regular size classes, so an iPhone simulator in landscape
  lays out the app as an unfolded foldable phone does, which the simulator cannot unfold; the list toggle, the panel,
  the background-tasks pill, the git line, the model pill and the note icon there, on
  `RAROG_IOS_SIMULATOR="iPhone 17 Pro Max"`; that test sets a 15-minute time allowance),
  `ListDrawerUITests` (the list as a drawer on a phone in portrait with the same forced regular size classes: the
  toggle and its badge, closing by a tap, a swipe or a picked session, the closed drawer's list out of the
  accessibility tree, and no system sidebar button beside the app's toggle), `ListDrawerEdgeSwipeUITests` (the same
  drawer pulled from the left edge: a long swipe opens it, a short one springs back, a leftward swipe on the dimmed
  session closes it, and a rightward drag that starts away from the edge opens it too while the transcript keeps its
  scroll and selection), `PanelSwipeUITests` (the swipe that starts
  anywhere on a phone's screen, slow drags at a finger's pace: rightward on a Claude session, the Inbox, a terminal
  and the message field's draft opens the list's drawer, leftward on a Claude session the panel's drawer and on a
  terminal nothing, with no screen nothing; the open drawers close with their own swipes and keep standing under the
  other direction; a short leftward drag from a jump pill, the title menu, the magnifier, New Session or Settings
  moves the list's drawer and taps none, and where the filter row scrolls a leftward drag scrolls it and leaves the
  drawer;
  beside the list's column, on a large phone in landscape at its own size classes (`iPhone 17 Pro
  Max`; forced regular ones leave that window too narrow for the column), the hidden column shows, the shown one
  stays, the panel opens and a start in the column does nothing; a 30° drag opens the list and leaves the transcript
  at its bottom, and a 60° one scrolls the transcript; the drawer cases run at the runner's size classes, regular
  ones with `TEST_RUNNER_RAROG_UI_TEST_SIZE_CLASS=regular`, and the column cases skip where the device keeps the
  drawer in landscape), `PanelSwipeOwnerUITests` (where that swipe gives way on a phone: the
  terminal's key bar scrolls under it both ways where its keys run past the bar (`iPhone 17`) and, where they fit
  (`iPhone 17 Pro Max`), stays put under a rightward swipe that opens no list; the arrow pad keeps its drag, selected
  text in the message field
  keeps its selection and a held word still moves, an Inbox row shows Remove on a leftward swipe and gives a
  rightward one to the list; the terminal with the fake screen (`RAROG_UI_TEST_FAKE_TERMINAL=1`) opens the list on
  a slow and a fast rightward swipe), `PanelSwipePadUITests` (the same swipe on an iPad at a regular width, where
  the list and the panel are columns: the swap that hides the list and opens the panel in landscape on
  `RAROG_IOS_SIMULATOR="iPad Pro 11-inch (M5)"` and in portrait on `"iPad Pro 13-inch (M5)"`, both columns side by side
  in landscape on the 13", no room in portrait on the 11" (the list stays, also after a relaunch), and a fast swipe
  from the leading edge shows the list once),
  `ListDrawerTurnUITests` (on `RAROG_IOS_SIMULATOR="iPhone 17 Pro Max"`: after
  turns an edge drag and a fast flick leave the session on screen with its draft and focus, and a turn to landscape
  shows the list beside the session) and `InspectorDrawerUITests` (the right panel as a drawer over the session in
  both orientations: opening
  from the button and a leftward swipe, closing by a tap or a swipe, the list's drawer and another session taking it
  down, a diff opened from it, the message field's keyboard taken while it is open and the field's focus given back
  without the keyboard when it closes, its rows in reach with the keyboard up for its files search; the drawers' keys,
  their dims in the
  window's safe-area insets and the window's swipe: `MainSplitViewTests`; that swipe on an iPad at a regular width
  (`MainSplitViewTests+PadSwipe`): the swap stands the panel without waiting for a column measurement, a swap that does
  not happen writes nothing, a start on the panel's width handle or on the panel opens and closes nothing, no room
  keeps the list, and the split view's edge gesture is off on the iPad and on beside a phone's list column, held by the
  detail's probe alone, while the drawer's empty column hides itself again; the list toggle's badge capsule and the
  title's room beside it at the largest text: `HeaderListToggleTests`);
- keyboard on demand on a phone (`KeyboardOnDemandUITests`, with `RAROG_UI_TEST_NO_HW_KEYBOARD=1`, because the
  simulator reports a hardware keyboard and the rule needs none): a tap gives a caret without the keyboard, the
  floating row's Keyboard shows and hides it with the focus kept, Send, the background, another session, a `/`
  draft and the list's drawer keep the field's rules; the input view itself, the hardware keyboard connected while
  the field has focus and the iPad: `ComposerKeyboardOnDemandTests`; the strip of the folded `iPhone Duo` without a
  keyboard item, and the message field and its floating row ending before the strip with a tall draft:
  `HeaderSessionSlotUITests.testStripHasNoKeyboardItem` and `testComposerEndsBeforeStrip` (screenshots
  `folded-strip-keyboard-down.png`, `folded-strip-keyboard-up.png`, `folded-tall-draft.png` and
  `folded-tall-draft-keyboard.png` with `TEST_RUNNER_RAROG_SCREENSHOT_DIR`);
- the floating row over the message field (`ComposerFloatingRowUITests`, also with `RAROG_UI_TEST_NO_HW_KEYBOARD=1`):
  Keyboard, Delete tapped and held, Paste tapped 20 pt beside its centre (its 44 pt target) pasting at the caret
  text the app copied itself (the iOS 27.2 simulator refuses the app what the test runner writes to the pasteboard
  and shows no "Allow Paste" prompt, so that read and the prompt are checked on the device), only Keyboard beside
  the suggestions, screenshots
  `floating-row-<model>-*.png` with `TEST_RUNNER_RAROG_SCREENSHOT_DIR`; what Delete removes, undo, the hold's stop,
  the paste routing of text, an address and an image, a denied paste (an item that fails to load), an empty
  pasteboard, Enter's line break at the caret and over a selection with no send, also on a field without focus with
  the keyboard kept down, and the four 32 pt circles in 44 pt targets in order, the control row's gap apart
  (screenshot `floating-row-four-466.png` with `TEST_RUNNER_RAROG_SCREENSHOT_DIR`): `ComposerFloatingRowTests`;
- screenshots for visual review: `ScreenshotUITests`, `ListScreenshotUITests`, `FramesScreenshotUITests`,
  `PadFramesScreenshotUITests`, `FooterScreenshotUITests`, `AcceptanceScreenshotUITests`, `GlassScreenshotUITests`,
  `EnglishScreenshotUITests` (key screens in English; `RAROG_SCREENSHOT_PSEUDO=double` or
  `nonlocalized` adds a Foundation pseudo-language, `docs/localization.md`, "Tests"), `CoordinatorScreensUITests`
  (the coordinator scene of project atlas in English), `ProjectCloseUITests` (the Close Project alert and the card of
  an open project without agents, iPad through `scripts/zrzut-ipad.sh`, phone with `RAROG_IOS_SIMULATOR="iPhone 17
  Pro"`; the demo has no project close route, so the alert is cancelled), `SmokedGlassScreenshotUITests` (below), and the
  screenshot-only tests `WorkflowPanelUITests.testScreens*`, `InspectorUITests.testScreens*` and
  `RegularPhoneUITests.testScreens*` (the phone's screens in portrait, also on the folded `iPhone Duo`, whose status
  bar stands in a strip beside the screen; landscape; the iPad in portrait); each is skipped without
  `RAROG_SCREENSHOT_DIR`.
  `ScreenshotUITests` and `ListScreenshotUITests` leave `<name>.request` in that directory and wait for
  `<name>.done`, which a script outside the repo writes after `xcrun simctl io <udid> screenshot`. Theme and text
  size are set before the run (`xcrun simctl ui <udid> appearance dark`, `… content_size …`). The iPad landscape
  case (below) uses `scripts/ios-shots.sh` instead;
- the contract: `GoldenFramesTests` reads `shared/fixtures/sse/manifest.json` and the frames straight from the repo
  (`RarogContractFixtures`, path from `#filePath`), and an `ok` frame must survive a round trip: a field the Swift
  types do not know drops out when encoding and the test names its path, so a new field in a server frame needs the
  same field in the Swift type in `RarogContract`. `RestFixturesTests` reads `shared/fixtures/rest/`
  (`everySchemaHasSwiftType`: every schema name in its manifest needs a Swift type). `RequestFixturesTests` goes the
  other way: it encodes the app's request bodies into
  `shared/fixtures/requests/` (refresh with `RAROG_FIXTURES_WRITE=1 RAROG_COPY_LANGUAGE=pl swift test`), and
  `shared/test/request-fixtures.test.ts` reads them with the server's schemas. `ApnsFramesTests` reads the full APNs
  frames the server produces (`shared/fixtures/apns/`, `shared/fixtures/apns-v3/`): the Live Activity frame through
  the production `LiveActivityPayload`, the banner frame through the production `PushCrypto` with the frames' test
  key; `encodesBackToFrame` compares `aps.content-state` from the file with the re-encoded state, so a server field
  unknown to Swift fails the test.

`RarogTerminal` is tested in two places: `swift test --force-resolved-versions` on macOS (needs the Metal
Toolchain) for the SwiftTerm core on synthetic bytes, grid edge reading and the Kitty file graphics filter; and its
UIKit part (`SwiftTermSurfaceTests` and neighbours: surface, paste, key repeat, selection, parking) through
`xcodebuild test` with the package scheme, on the same simulator right after the app tests. A local package's test
target added to the `Rarog` scheme is skipped by xcodebuild ("isn't a member of the specified test plan or scheme").

**What the simulator cannot test.** These parts are checked by package tests and by hand on the device:

- Esc and Full Keyboard Access: the simulator does not deliver Esc to the app, and its focus system does not react
  to keys from XCUITest; Return does not reach a screen without a text field (digits do); an XCUITest sends Esc
  through the app's probe (`probe(app, "escape")`);
- a real sheet in `RarogUIKitTests`: the rig's window has no scene, so `present(_:animated:)` sets
  `presentedViewController` but never shows the controller; a test of a sheet over the app goes to XCUITest;
- the pointer: `hover()` gives no pointer state in the iOS 27 simulator, so pointer tests end with an explicit skip;
- the on-screen keyboard: the simulator usually reports a hardware keyboard, and with the on-screen keyboard raised
  it uses the first hardware key to switch keyboards;
- the notification service extension (Xcode 27, iOS 27.0): `xcrun simctl push` with `mutable-content: 1` goes
  through the simulator bridge straight into the notification pipeline and never starts `RarogNotificationService`,
  so `PushServiceTests` and the device check the extension, and push XCUITests send a plain `rarog` v1 block. The
  real push comes from the HOST: during XCUITest `ios-check.sh` runs the relay `scripts/ios-push.sh`, the test puts the
  payload as `<name>.request` in `TEST_RUNNER_RAROG_PUSH_SIGNAL_DIR` and waits for `<name>.sent`
  (`server/test/scripts-ios-push.test.ts`);
- notification permission: without it `simctl push` ends with "Source is not authorized". On a freshly erased
  simulator `notificationSettings()` hangs for about 2 minutes after boot (iOS 27), so boot a new simulator and wait
  before the gate. On a simulator with a `pl-PL` system the permission button carries a Polish label the test does
  not know; switch it to English first (`simctl spawn <udid> defaults write "Apple Global Domain" AppleLanguages
  -array en` and restart the simulator);
- the QR scanner (VisionKit has no camera there) and the Live Activity on the iPad lock screen, which XCUITest
  cannot reach;
- iPad landscape screenshots from XCUITest come out rotated and cut to 1032 pt (iOS 27 simulator). With
  `RAROG_SCREENSHOT_SYNC=1` (from the gate: `TEST_RUNNER_RAROG_SCREENSHOT_DIR=<dir>
  TEST_RUNNER_RAROG_SCREENSHOT_SYNC=1`) tests such as `WindowsUITests`, `InspectorUITests` and
  `GlassScreenshotUITests` leave `<file>.request` in the screenshot directory and wait. You start the Mac side
  yourself, in the background next to the gate: `bash scripts/ios-shots.sh <dir> [udid|booted] [limit in seconds]`
  (also `pnpm run ios:shots`) takes `xcrun simctl io <udid> screenshot` for each request, saves it as `<file>`,
  removes the request, and ends at a `stop` file in the directory or after the limit (2400 s by default).

**Screenshots to compare with the design mockups.** `SmokedGlassScreenshotUITests` takes one screen per method:
18 for the 13-inch iPad in landscape (`test…`) and 7 for the phone in portrait (`testPhone…`), dark, with light
variants of a few screens. Each writes `<screen>-<theme>.png` to `RAROG_SCREENSHOT_DIR` (`start-dark.png`,
`phone-session-light.png`); without that variable, or on the other device, the method is skipped. The app runs in
English (`language: .en`), while the demo content stays in Polish, because `ios-test.sh` starts it that way. Every
iPad scene stands on the same base, the list, the open session `demo-rarog` and the inspector; the Background scene
is the exception, because its pill shows only while the inspector is closed. The phone writes its screenshot itself.
On the iPad, `RAROG_SCREENSHOT_SYNC=1` makes the test leave `<file>.request` and fail when `ios-shots.sh` does not
answer within about 20 s; it saves no screenshot of its own then. `scripts/zrzut-ipad.sh` runs both sides for the
iPad:

```bash
bash scripts/zrzut-ipad.sh <worktree> <output dir> RarogUITests/SmokedGlassScreenshotUITests[/<test>] [...]
```

It runs `ios-test.sh` in the background on its own clone of `iPad Pro 13-inch (M5)` with
`TEST_RUNNER_RAROG_SCREENSHOT_DIR` and `TEST_RUNNER_RAROG_SCREENSHOT_SYNC=1`, reads the clone's identifier from the
`== own simulator:` line (never `booted`) and starts `ios-shots.sh` on that clone. At the end it lists every PNG with
its size. The output directory must lie outside the worktree, because guards read untracked files. Both paths are
absolute; only `RarogUITests/…` selectors are accepted. `ZRZUT_IPAD_WAIT` (900 s by default) limits the wait for the
simulator line, which covers the build. Exit code: the code of `ios-test.sh` when the run is red, 1 when no PNG came
out or a PNG is not 2752x2064, 2 for wrong arguments.

**Terminal acceptance on the device.** No test replaces it: the demo has no terminal, the simulator reports a
hardware keyboard and does not pass Esc to the app, and it cannot reproduce sleep, network changes or a Magic
Keyboard. After a change in `RarogUI/Terminal/`, `RarogTerminal` or `TerminalSession`, go through each point once on
the iPad: lock for a minute and return (the screen repaints by itself, the prompt answers); Wi-Fi ↔ LTE (the
connecting notice goes away by itself); the on-screen keyboard raised and hidden (the key bar sits above it);
rotation (the prompt has no step); the Cmd+F and Cmd+G windows opened and closed (keys go back to the terminal); a
20 kB paste into `cat > /dev/null` without running a line, and three lines in the Claude Code field (they stay in
the field); fast finger scrolling in nvim and in lazygit.
