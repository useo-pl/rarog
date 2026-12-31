# RarogUI: how it draws

Part of the app description: [native/Rarog/README.md](../README.md).

- **Split:** SwiftUI for navigation (`NavigationSplitView`, on the iPad the list stays next to the detail), the
  session list, pairing, banners and cards; UIKit where SwiftUI gives no control: the transcript and the message
  field. Files with UIKit or SwiftUI sit under `#if os(iOS)`; copy (`Copy/`), row models (`Model/`) and the markdown
  parser compile on macOS and have `swift test` tests (`RarogUILogicTests`).
-  **Side safe area:** on the list alone (no screen open) the list's fill (a style background, which reaches through the
  safe area on its own) and its header and footer surfaces (`ignoresSafeArea` on the horizontal edges) cover the side
  safe area, while the rows' content stays inside it. On a folded foldable (the `iPhone Duo` simulator, iOS 27.2) that
  area is the trailing strip with the status bar (84 pt of a 466 pt window), so the list's ground, header and footer run
  to the screen's edge under the clock, and so do the rows: under a vertical bar on the trailing edge
  (`Views/Header/VerticalBarProbe`, read only on the list alone) the phone's list ignores its trailing safe area, its
  cells and the project cards in them end the list's trailing margin (8 pt) from the screen's edge, and every row's
  trailing inset grows by the ignored inset less that margin (`SessionListView.stripReach`,
  `ProjectTreeRows.trailingReach`; the skeleton and the empty sentence take it as padding), so the rows' content and the
  project headers' three circles end where they end inside the safe area and the strip's items float over the cards. A
  swiped agent row's trailing action stands at the cell's end, under the strip. A phone in landscape (a trailing safe
  area, no bar) keeps the safe area. On the list alone `ColumnBox` is off but keeps its mask for the view's identity,
  and the mask ignores the horizontal safe area too, because a mask the size of the safe area would cut every background
  of the list at the strip's edge, whatever the backgrounds ignore. Beside a session the list ignores its leading safe
  area (the box's screen inset, plus the sensor housing of a phone in landscape) and its leading content margin adds the
  measured inset back, so the rows start inside the box. One `onGeometryChange` measures both ignored insets. Under that
  strip the list's title menu, search, New Session and Settings stand in the strip, top to bottom, instead of the
  navigation bar: separate standard items with `axisBehavior(.verticalPreferred)` (`Views/List/ListStripItems`, switched
  by `NewSessionListButton` from its own `VerticalBarProbe`, only on the list alone). The title menu is a `Menu` with a
  `Label` (`line.3.horizontal.decrease`) with the options and counts of "AGENTS (N)" (`ListModeMenuItems`), the title as
  its VoiceOver label and the title's identifier `list.title`; the buttons keep the circles' actions, labels and
  identifiers, the open window as the selected trait instead of the circle's fill, and no pointer tips; the strip draws
  its items itself and ignores an opacity, so a New Session the server refuses does not dim there and only its hint says
  why. The navigation bar's row then holds the filter segments and Inbox in the title's place (`ListFilterBarLine`, the
  `.principal` item; it measures where the bar put its slot, 20 pt in on the folded Duo, and stands the row 12 pt from
  both sides of the column, as under the bar elsewhere), and the row under the bar is gone, so the cards start one row
  higher; banners and the voice conversation's sentence stand under the bar as before. Beside the strip the system
  minimizes the navigation bar on a scroll down, which would take the filter row with it, so there the list's bar never
  minimizes (`ListBarKeptOnScroll`, `toolbarMinimizationBehavior(.never, for: .navigationBar)`). The header block's
  surface there is an overlay on the list from the screen's top edge down to the list's top content inset (the bar's
  bottom edge, or the banners' under it), not the inset's background: an empty inset draws none. The bar keeps only the
  voice conversation's circle where that mode is offered, after the filter row, whose minimum leaves room for it;
  otherwise it has no trailing item. With the search's keyboard up the strip still holds the four. Elsewhere (a phone
  without a bar, beside a session, an iPad) the bar keeps "AGENTS (N)" and its group of circles, the filter row under
  it. Checked on the folded `iPhone Duo` simulator (iOS 27.2), `ListStripItemsUITests`.
- **Vertical bar (folded foldable):** where the window has a vertical bar (UIKit's `verticalBarEdge` trait, iOS 27.1,
  read once by `Views/Header/VerticalBarProbe` in `SessionHeader` for the title and the icons), the session header's
  icons stand in it instead of the navigation bar: Pop-Up Terminal, the right panel toggle and the terminal's "⋯" become
  separate standard items with `axisBehavior(.verticalPreferred)` (`Views/Header/HeaderStripItems`), drawn by the bar
  like its own items, without the circles and the shortcut tips of the icon group. The lit circle of a voice
  conversation and the terminal's corner "×" (its armed state is text) stay custom views in the navigation bar, and
  only they count in the title's ceiling (`HeaderTrailingIcons.inTitleRow`): an ordinary session gives the title the
  room of the icons in the strip. The ceiling there takes that bar's own margins (`HeaderMetrics.phoneBarMargins`):
  the bar spans the window, so it keeps 20 pt before the toggle, and a row that ends with the lit circle or the corner
  "×" ends at the column's edge, beside the strip; a row that ends with the title takes the ordinary phone's margins
  (the folded `iPhone Duo` simulator, iOS 27.2: a 382 pt column in a 466 pt window, the toggle at x 20, the circle or
  the "×" at x 338–382; beside a badge 58 pt past the toggle a title alone in the row stood with a 232 pt ceiling and
  went to the bar's overflow "⋯", the toggle with it, with 234 pt; the ordinary margins give it 224 pt). The list
  toggle with its badge capsule stays in the top left corner by the title, as on every phone, and the strip has
  neither a system back button nor a second toggle: as a strip item the toggle's capsule ran past the screen's edge.
  The actions, the terminal menu, the armed "×" and the panel's popover anchor (the screen's top trailing corner) are
  the group's. Nothing of the session screen stands under
  the strip: the screen keeps the safe area, so the transcript, the quote bar, the message field's card with its
  floating row and the rest of the foot end at the strip's leading edge, at any height of the draft, with the keyboard
  down or up. A view laid out beside the strip can report no edge in its own traits, so the edge is read from the
  window. Elsewhere the trait is unspecified and the header keeps its one icon group. On a session the strip has no
  keyboard item: the floating row's Keyboard (the "Floating row" item under "Message field") is the field's one keyboard
  control. On a terminal it has one ("Keyboard button" under the terminal's items). With
  the system keyboard up the strip keeps its items; it then ends at the keyboard, and with the Live Activity's island
  shown the system puts what does not fit in the bar's own overflow menu. Checked on the folded `iPhone Duo` simulator
  (iOS 27.2), `HeaderSessionSlotUITests`; the strip with the island on a device only.
- **Layout trace** (`Model/LayoutTrace`, `Views/LayoutTraceProbe`): after every layout change (a fold or unfold, a
  rotation, the list shown or hidden; 0.5 s after the last one) `client.log` gets one line when the numbers differ
  from the last line, on the foreground budget:
  `layout: phone h=regular v=regular window=734x902 split=734 list=320 bar=414 status=0,0,734x54 safe=54,0,34,0`.
  `split` is the width the split view itself measures (`MainSplitView`, inside the side safe area), the width the
  layout rules read; `list` the list column's width beside the session or `hidden`, and where the list is a
  drawer (also over the collapsed split view at a compact width) `drawer320` (the open drawer's width), `hidden`
  (closed) or `full` (no screen open); `bar` the width of the
  session column's navigation bar
  (`?` without one); `status` the status bar frame; `safe` the window's safe area as top, leading, bottom, trailing.
  Whole points, no content.
- **List placement** (`Model/ListPlacement`, `Model/Navigation+ListPlacement`, `Views/List/ListDrawer`): the list is a
  column beside the screen or a drawer. Every compact width gets the drawer: a phone in either orientation, a folded
  foldable, a narrow iPad window. So does a phone at regular width and height whose split view is narrower than the
  narrowest transcript plus the narrowest list column (560 + 280 = 840 pt; an unfolded foldable in portrait, a simulator
  phone with forced regular size classes). A phone at a regular width and a compact height (a large phone in landscape),
  a wider phone window and the iPad at a regular width keep the column. Where the list is a drawer the split view stands
  at the screen alone (`.detailOnly`, its own column empty, with the system's button and edge gesture off; the column's
  probe hides the column itself while the list is still a drawer, because at a regular width the split view lays its
  column over the screen and ignores the `.detailOnly` SwiftUI writes after that). A turn straight from a compact width
  to a column's width (a large phone from portrait to landscape) shows the list column as any entry to that width does:
  the navigation learns the placement one update after the window, so in that update the split view's visibility
  follows the window's own placement and the column as the owner left it, and the split view's write at the expansion
  is not taken as the owner's hide. A list the owner hid in the column (the toggle, Cmd+B) stays hidden through turns
  to the drawer and back. At a compact width the split view stays collapsed with the detail always
  on top (`preferredCompactColumn` `.detail`, also with no screen open), its system back button hidden and both pop
  gestures of its navigation controllers (the edge swipe and the swipe over the content) off
  (`Views/SplitPopGestureGuard`, applied at every window entry, size class change and layout, because a navigation
  controller the split view makes at a fold starts with them on); a write of the collapsed split view to its list column
  takes nothing (`Navigation+SplitWrites`). One collapsed split view for every compact width keeps the same session
  screen and the same view of an opening terminal through a turn, a fold and an unfold. The width change takes the
  screen out of the window and puts it back before the main actor's next job, so its dictation and voice conversation
  run on; a screen still out of the window at that job ends them (`leaveVoiceUnlessBack`). The header's list toggle stands
  in the top left corner by the title, where the system back button stood (`Views/Header/HeaderTitleSlot`); at a compact
  width the title's ceiling follows the phone bar's margins, loses the badge's overhang and counts the icons that stand
  in the top right corner, taken from the same value the corner draws (`HeaderMetrics.phoneTitleMaxWidth`,
  `HeaderTrailingIcons.standing`). A session shows two icons, so on a 402 pt phone with three one-digit counts on the
  badge at the header's text ceiling about 141 pt remain (about 78 pt beside the widest badge, three "99+"); while a
  voice conversation's lit circle stands as the third the title narrows by one icon and its gap (52 pt). Toggle, title
  and the icons that stand fill the bar's row, so the icons never go to its overflow "⋯": where the row runs short the
  badge's counts give way first (below). A longer title truncates there;
  VoiceOver and the large content viewer get the whole title. Beside the column (the iPad) the ceiling keeps room for
  three icons whatever stands, so the title does not move. The Inbox stands as one screen of the detail column, as on
  the iPad.
  `MainSplitView` draws the list over the split view: on the whole window while no screen is open,
  off the leading edge while a screen is open (closed), and in its box at the column's ideal width over the dimmed
  session when the header's toggle, Cmd+B or the menu opens it. The closed drawer keeps its list built but out of the
  accessibility tree: its navigation stack's view lists no accessibility elements (`DrawerStackAccessibility`), so
  neither VoiceOver nor a query of the screen reaches its rows. A tap on the session beside the open drawer, Esc,
  VoiceOver's escape gesture, a screen picked or opened (also the one on screen, from its session or terminal row)
  and the window leaving the drawer close it. A leftward drag on the dimmed session, or on the drawer off its rows
  (the header, the filter row where it fits, the footer), takes the drawer out under the finger, the dim lightening
  with it (`ListDrawerPush`, the right panel's push mirrored): its first step settles the direction, a vertical one
  scrolls; lifted at least 40 pt out it closes and slides on off screen, shorter or cancelled it goes back. A drag that
  starts on a row (a cell of the list's collection view, found by a hit test of the drag's start in the window)
  stays the row's: its own swipe actions and the scroll. So does a drag that starts on a view that scrolls sideways
  in its first step's direction, read from the same hit test as the window's swipe reads it
  (`PanelSwipe.startsAtMotionOwner`): where the filter segments run past their row (the largest text sizes), the
  row scrolls and the drawer stays. On the dim the drag goes before the tap, and once it takes the horizontal
  direction the filter segments, the Inbox button, the list bar's buttons (the magnifier, the voice conversation,
  New Session and Settings) and the jump pills wait until a moment after the lift (`InspectorDrawerTapGate`), so a
  short drag that started on one of them neither switches the filter, opens the Inbox or a window of the bar, starts
  or ends the voice conversation nor jumps the list. Under Reduce Motion
  the drawer stays in place and a horizontal drag of 40 pt, counted from its start, closes it on the lift. A
  rightward swipe that starts anywhere on the screen (the window's swipe, below) pulls the closed drawer out under
  the finger: lifted after 40 pt (`ListDrawerPull`) it opens the drawer (`DrawerCause.swipe`), shorter it springs
  back; under Reduce Motion the drawer does not follow the finger and only a lift at least 40 pt in opens it, so a
  cancelled swipe or a finger brought back short of it leaves it closed. From a lift that opens the drawer, or that
  closes it by the drag above, Core Animation slides the drawer and the dim to rest outside the app's main thread
  (`DrawerSlide`), and the open state flips two frames after the lift, so the work that flip starts does not
  stop the slide halfway. In those two frames the screen already stands as the lift left it: under a drawer on its way
  open it reads the cover when a key comes (`RarogNavigation.listDrawerCoversScreen`), so Return, Esc and a covered
  terminal's keys act on nothing, and the drawer and the dim take touches; after a lift that closes the drawer they
  take none. A tap, the toggle, Esc on a screen that hands it to the drawer (the session screen; a terminal only
  holds it), the right panel's drawer opened (Cmd+I) or a screen opened or picked again in those frames (a
  notification, a link) ends the opening, and the drawer stays closed. A drawer that goes in those frames (the list
  leaving the drawer, another screen taking the window from the split view) ends its opening the same way, and a
  close its lift asked for still lands (`DrawerSlide.finish()`). A drag on the drawer or a swipe that
  starts while a slide still runs takes the drawer from where it stands on screen (`DrawerSlide.takeOver()`): a flip
  still waiting runs first, the slide stops, and the finger moves the drawer on from there, the dim going on from how
  dark it stands then; the finger's own travel decides the lift. The right panel's drawer slides after a lift and on
  every other flip the same way ("Right panel on a phone", below). Every other flip of the open state over a screen (the
  toggle, Cmd+B, the menu command, a tap or Esc beside the drawer, VoiceOver's escape, a screen picked or opened)
  moves the drawer and the dim by the same slide, started in the flip's own update: the state flips at once, the
  drawer waits at its old place while the flip's work runs, then slides without a stop, and a flip that comes while a
  slide still runs goes on from where the drawer stands on screen; the list coming to fill the window (the last screen
  gone) stops a slide still under way. Under Reduce Motion the drawer fades instead. The
  dim beside the open drawer takes touches in the
  window's safe-area insets too, and none from the moment the drawer closes, while it fades, so a tap right after the
  close reaches the uncovered screen. The open
  drawer covers the session without taking it off screen, so a dictation in its message field runs on; a session
  picked in the drawer replaces the screen and ends it. A message the screen draws under either drawer is not read:
  the device's "read up to" (`LastSeenMemory`) takes only the newest message drawn while no drawer covered the screen
  on its route, or shown by the last drawer closing, so the next visit has the NEW line above the covered message. The
  open drawer holds the keyboard as the right panel's drawer does (`InspectorDrawerKeyResponder`, placed only while
  the drawer is open over a screen): Esc closes it, Tab, the arrows and Space go on up from it to the keyboard focus
  that walks the drawer's rows, other keys without Cmd stop there (Return never goes on), so the covered message field
  and cards and a covered terminal take no keys (Return sends nothing, Esc neither interrupts the turn nor reaches the
  program), and the responder from before the drawer gets the keyboard back when it closes, only if it had it.
  A screen covered by either drawer, this one or the right panel's, follows
  one rule (`RarogNavigation.drawerCoversScreen`, read when the key or the focus comes, never handed down by a
  render): it takes no keyboard focus from code (the session screen's `canBecomeFirstResponder`,
  `ComposerTextView.focusHeld` and `TerminalScreenViewController.focusHeld`), so the field's entry focus, a queue
  take-back, a blank send, a question card that comes under the drawer and a field or terminal coming back after a
  fold leave the keys with the drawer; and Return, a digit and Esc that reach the covered screen anyway neither send,
  answer, deny a card nor interrupt the turn (Return, Shift+Return and Cmd+Return are swallowed, with no new line in
  the hidden draft), ↑ takes no queue back, Tab and the arrows leave the command suggestions alone, Cmd+X neither
  cuts from the hidden draft nor arms a close of the tab (the field refuses Cut and Paste while covered, also while it
  still holds its selection before the drawer takes the keys), and neither the dictation shortcut nor the voice
  conversation's starts anything. Nothing the user
  types reaches the program from a covered terminal, including the keys and repeats the terminal encodes itself
  (`TerminalSurface.keysHeld`) and the keys of its key bar (Ctrl and Cmd arm nothing, an arrow pad series stops at
  its next beat); it refuses a paste, History (Cmd+Y or the key bar's) and Cmd+X, Copy still copies, and the
  emulator's own replies to the program and its focus reports still go out. When the
  drawer leaves the window, a card that came under it takes the keys, also from the message field put away for it;
  so does a card that came under a drawer's opening from a lift that ended with the drawer closed.
  The right panel's drawer counts on every phone, in both orientations. The drawer's own fields type as usual: a rename
  field and the session search window opened from its magnifier take the keyboard, and the search window gives it back
  to the drawer when it closes; a holder from before the search window that is gone or takes no keys back by then (a
  rename field, which the window's taking the keys ended) leaves them to the open drawer
  (`InspectorDrawerKeyResponder.reclaim(in:)`). While the drawer is open and nobody holds the keyboard, it takes the
  keyboard back:
  after a field ended its editing (a rename ended with Return) and when the scene becomes active again (the
  search window closed with the scene and gave the keys to nobody); not under a presentation in the window, not while
  the session search window stands (its field that lets go of the caret hands it to the window's own receiver) and not
  while the scene is inactive. The responder from before the drawer stays the one that gets the keyboard when the
  drawer closes; the panel's drawer opened over it (Cmd+I) closes it and takes that responder over, and the reverse,
  whoever holds the keyboard inside the closing drawer (its responder, the panel's file search, a rename field).
  A command that closes the session search window and opens either drawer (Cmd+I or Cmd+B with the search window
  open) hands the drawer the responder the window held the keyboard for, without giving it the focus in between
  (`SessionSearch.handOverFocus`), so the message field gets its caret back when the drawer closes.
  A responder that left the window meanwhile (a card's screen gone with a session picked in the drawer) gets
  nothing. The terminal window (Cmd+F) opened over the drawer gives the keyboard back when it closes to whoever held
  it under the window, only if nobody took it meanwhile and that responder still stands in a window, as the app's
  other windows do (`SheetKeyboardAnchor`); a holder that takes no keys back by then (a rename field, which the
  window's taking the keys ended) leaves them to the open drawer, which takes them back on the same conditions as
  after a field ended its editing (`InspectorDrawerKeyResponder.reclaim(in:)`). The session screen's Esc also closes
  the drawer while it covers the screen on the route, as a safety net (`SessionViewController.drawerAbsorbsEscape`).
  A result that ends under the open drawer, or under one on its way open from a lift, is not received (no `…/seen`, on
  the session screen and on the state-only and terminal screens, `ResultViewedReporter`, which reads the cover when it
  would send) until the drawer closes on the same screen. Every screen looks again whenever the screen comes out from
  under a drawer (`RarogNavigation.screenUncovers`: either drawer closing, or a lift's opening ending with its drawer
  closed), so a result or a message that came under an opening that ends that way is received and read with no new
  frame from the server, and a drawer that opens and closes again between two renders still makes it look again. A
  session picked in the drawer leaves it unread. The session screen counts the
  right panel's drawer the same way (the rule `drawerCoversScreen`): a result under it waits, and the panel's drawer
  opened over the list's (Cmd+I) keeps it waiting until the last drawer closes.
  Under the drawer the screen still clears its memory of a receipt once no result stands (acknowledged, a turn, marked
  unread by hand), so a result another device marks
  unread with the same moment is received again when the drawer closes. The detail column stays in the window under
  the open drawer and under the list filling the window with no screen open (`RarogNavigation.listCoversDetail`), so
  there a toast with an action (Undo after a note cleared from the drawer's project menu) stands over the list once,
  and the column under it draws no toast (`ToastPlacement.listDrawer`); a toast without an action is not drawn there,
  and a terminal window over the list keeps the toast. A refusal posted there (the sentence under the bar: New Session
  from a project's menu at the pane limit) stands at the top of the list (`ListNoticeOverlay`), and the header under
  the list leaves its card out. While the session search window stands, both leave it out and the window draws it
  beside its field (`SessionSearchWindow.notice`). Closing slides the whole drawer out, opaque, to past the leading
  edge with its shadow, where it waits; under Reduce Motion it fades in place instead. The drawer's state lives in
  memory and never writes the column's stored `listCollapsed`, so the column's choice survives a rotation; a screen
  always opens with the drawer closed. The list keeps one identity across those states, so it keeps its scroll.
  Readers ask the navigation, not the size class: `listBeside` (the column takes width beside the screen: the panel's
  room, the detail's app banners), `listOnScreen` (alone, beside or the open drawer: list filter keys, the terminal
  list poll) and `listLooksBeside` (the box and the open session's highlight, also in the open drawer). Over a closed
  drawer the toggle carries a grey capsule on its top trailing corner (`ListToggleBadge`, `ListToggleBadgeCapsule`):
  the list filter's Unread, Needs You and Working counts, in that order, each after a dot in its state's colour (blue,
  amber, green); a zero hides its dot and number, a count above 99 reads "99+", and with all three at zero the toggle
  stays plain. The capsule hangs past the circle's trailing edge; the toggle takes that overhang as trailing room, so
  the title moves aside, and reports it for the title's ceiling (`HeaderMetrics.titleMaxWidth` and
  `phoneTitleMaxWidth`, `badgeOverhang`). The capsule gives way before the icons of the right corner: it may hang past
  the circle at most as far as the title's ceiling without it reaches, and where it would reach further its counts
  leave it, Working first, then Unread, Needs You last, down to the plain circle (`ListToggleBadge.fitting`). So the
  row of the toggle, the title and the icons that stand always fits, also on a 375 pt phone with three icons and an
  armed terminal "×" beside three "99+" counts. A hidden copy of the full capsule measures each count, so a count
  comes back when room returns. VoiceOver reads every count after the label ("2 finished, 1 waiting, 3 working"), also
  those that left the capsule. The drawer is the app's own, because at that width the system's column picks an overlay
  or a squeezed column on its own, and the session header does not fit beside it. Where the list is a column, its
  visibility reaches the split view through `Views/SplitColumnProbe` too, which hides or shows the column on the
  `UISplitViewController` when it disagrees with the navigation, since in a hosted window a split view already laid
  out did not take a new visibility from SwiftUI.
- **Window swipe** (`Model/PanelSwipe`, `Model/Navigation+PanelSwipe`, `Views/Common/PanelSwipeHost`): on every
  phone and iPad window, a horizontal swipe that starts anywhere on the screen brings in a side panel. One pan
  recognizer on the window, a subclass of `UIPanGestureRecognizer` (the terminal's surface refuses every other pan
  of that exact class), decides once, at its first step, with
  `PanelSwipe`. The step's axis is the vector since the touch went down: horizontal only below 45°, so a drag at 45°
  or steeper scrolls the content under it. Rightward over any open screen (a Claude
  session, a terminal, a project, the Inbox) it opens the list's drawer under the finger, or shows the hidden list's
  column beside the session on a lift at least 40 pt in (`ListCause.swipe`); leftward over a Claude session it opens
  the panel's drawer under the finger; leftward elsewhere it does nothing. It starts anywhere, the window's edges
  included, also on the terminal and on the message field's draft. With no screen open, from inside the list's column
  and while either drawer is open it does nothing: an open drawer closes with its own gestures. It is exclusive with
  the gestures under the finger: one that moved first (the transcript's or the terminal's scroll, the caret, a
  selection's handle, the terminal's arrows) keeps the touch, and once the swipe moves, the scroll under it stops.
  It also gives way where it starts on a view that owns horizontal motion (`PanelSwipe.startsAtMotionOwner`, the chain
  under the touch read by `Views/Common/PanelSwipeOwners`): a scroll view that can scroll sideways now (a wide table,
  a strip of pictures, a code block, the project tabs); the terminal's key bar with its arrow pad, also where the bar
  fits and does not scroll; selected text or a selection's handle, in a message and in the message field; the terminal
  while it has a selection, where the move goes to the terminal's selection drag; and an Inbox row with a swipe
  action, only in the direction of its action (it keeps a leftward swipe for Remove and gives a rightward one to the
  list). The session list's rows need no such rule: they stand in the list's column or in an open drawer, where the
  swipe never begins. Views that adopt `PanelSwipeMotionOwner` (the key bar, the terminal's surface, the Inbox list)
  answer for themselves. The terminal without a selection and the message field's unselected draft own nothing: a
  rightward swipe there opens the list, slow or fast. A start in the strip along the window's edges is the swipe's
  even on an owner, so the list always comes out from the edge. It does not begin while a sheet or popup, a controller
  presented in the window or the session search window stands (`InspectorDrawer.edgeBlocked`); one that comes up
  during the swipe, a new route or a new window size
  cancel it, and the drawer goes back to where it stood. A narrow iPad window has no right panel, so there a
  leftward swipe does nothing. On an iPad at a regular width the swipe moves the panel's column, rightward it closes
  the open panel before it shows a hidden list, and a start on the panel or on its width handle is theirs (next to
  "Right panel on the iPad"). Where the swipe works, the split view's own edge gesture is off (`presentsWithGesture`,
  set by `SplitDisplayModeProbe` on the detail column and held there, since SwiftUI turns it back on at some of its
  own updates of the split view): beside it a fast swipe from the leading edge was the system's and laid the list
  over the session. Only beside a phone's list column does the edge gesture stay on.
- **Right panel on a phone** (`Model/InspectorSheet`, `Views/Inspector/InspectorDrawer`): a phone never stands the
  panel beside the transcript. On every phone, at any width and in both orientations
  (`RarogNavigation.inspectorPresentation(phone:) == .drawer`), the panel is a drawer over the session from the
  trailing edge: the panel's box at its default width, cut as the list's drawer is so 64 pt of the session stay
  beside it on a narrow phone (`InspectorDrawerMotion.frameWidth(window:)`, `InspectorPlacement.drawer`, no width
  handle), full height, over a dimmed session that keeps its width; it covers the header's panel button, and the
  list stays as it is (column or drawer). The box slides in from beyond the screen's trailing edge and leaves past it
  (`Motion.Move.surface`): it travels its width, the trailing safe area and its shadow (`InspectorDrawerMotion`), so
  the curve's slow end runs off screen rather than beside a landscape phone's system strip; under Reduce Motion it
  cross-fades, and the dim fades either way. The header's panel button, Cmd+I, the status line, the background pill
  and a leftward swipe on a Claude session (the window's swipe, above) open it. A tap or a rightward drag on the
  dimmed session or on the panel, Cmd+I, Esc and VoiceOver's escape gesture close it; the dim
  takes touches in the window's safe-area insets too, so a tap beside the drawer, also where the covered message field
  or the header stands, closes it and reaches nothing under it. From the moment the drawer closes the dim takes no
  touches while it fades, so a tap beside the leaving box reaches the session. The box stands in its own navigation
  stack, which stays while the drawer is active and whose view carries the box with its rim, shadow and screen inset;
  the panel is built in it only while a box is shown, and the stack takes touches only on the box. The leftward swipe
  and the rightward drag move the box
  under the finger on the same path as the buttons' move, the dim following the share of the path the box has covered
  (`InspectorDrawerMotion.pulled`, `shade`): the swipe brings the box in from beyond the trailing edge, the drag
  pushes it out from its place. The drag takes its direction from its first step (`InspectorDrawerPush`): a mostly
  vertical one is the panel's scroll and never moves the box, a horizontal one moves it from that step on; on the dim
  the drag goes before the tap, so a short drag is not taken as a tap that closes the drawer. On the panel the drag
  goes along with the rows' buttons, so once it takes the horizontal direction the rows' taps wait until a moment
  after the lift (`InspectorDrawerTapGate`): a file or folder row and a link row do not open on that lift, which a
  short drag inside the row and a long one carrying the row along with the box would otherwise do; a plain tap still
  opens the row. On the lift the list drawer's rule decides (`ListDrawerPull`, 40 pt of travel, no velocity): at least
  that far the drawer opens or closes, shorter, and on a finger brought back or a cancelled gesture, the box goes back
  where it started with `Motion.Move.surface`. From a lift that opens the drawer, or that closes it by the drag, Core
  Animation slides the box and the dim to rest outside the app's main thread (`DrawerSlide` on the stack's view), and
  the sheet flips two frames after the lift, as the list drawer's open state does. Opening, the box stands at its place
  in the stack and the stack comes in from where the finger left the box; closing, the stack carries the box on past
  the screen's edge and holds it there until the box leaves it, because the stack clips the box to its bounds. In
  those two frames the screen stands as the lift left it: under a drawer on its way open it reads the cover
  (`RarogNavigation.noteInspectorDrawerOpening()`), so Return and Esc in the message field act on nothing, the box and
  the dim take touches and the window's swipe begins neither way; after a lift that closes the drawer they take none.
  The button, Cmd+I, Esc, a tap, the list's drawer or a screen opened or picked again in those frames end the opening,
  and the drawer stays closed; so does the session search window or a presentation that comes in front of the session
  in those frames, which keeps the keys. A drawer that goes in those frames ends its opening the same way, and a close
  its lift asked for lands. A drag on the box or a swipe that starts while a slide still runs takes the box from where
  it stands on screen (`DrawerSlide.takeOver()`, `InspectorDrawerMotion.taken`): a flip still waiting runs first, with
  no animation, the slide stops, and the finger moves the box on from there, the dim going on from how dark it stands
  then; the finger's own travel decides the lift. Every other open and close (the button, Cmd+I, the status line, the
  background pill, Esc, a tap, VoiceOver's escape, the list's drawer, another screen) moves the box and the dim by
  the same slide, started in the flip's own update: the sheet flips at once, the box waits at its old place while the
  flip's work runs, then slides without a stop. Opening, the box stands at its place and the stack comes in from off
  screen; closing, the box stays at its place and the stack carries it out and holds it there until the box leaves
  it. A flip that comes while a slide still runs goes on from where the stack stands on screen, also an opening while
  the stack holds a closed box out. A drawer closed or opened while a finger holds its box, or while the box settles
  off screen after one, gets no slide: the finger or the settle moves the box. The drawer's key responder leaves with
  the motion, not at the flip. A drag on the open drawer, this one or the list's, counts the finger's travel from where
  it went down, less at most the first 20 pt toward the close, which the drawers' own drags wait for before their
  first step (`InspectorDrawerPush.lead`), so a first step that comes late, the main thread busy as the drag began,
  does not keep a flick from closing the drawer, and a finger brought back to where it went down closes nothing. A
  drawer closed from elsewhere while the finger holds its box (Cmd+I, the list's drawer, another session) takes the box
  off screen at once. A box only pulled by the swipe is not the open drawer yet: it
  takes no touches and neither the keyboard nor VoiceOver's focus. Under Reduce Motion the box does not follow the
  finger: only a lift at least 40 pt in opens the drawer, never a step while the finger is down, and a horizontal
  drag of 40 pt, counted from its start, closes it on the lift. The open drawer holds the keyboard
  (`InspectorDrawerKeyResponder`, the session search's receiver pattern): Esc closes it, Tab, the arrows and Space
  go on to the keyboard focus as in the list's drawer, other keys without Cmd stop there, so the covered message
  field and cards take no keys, and the responder from before the drawer gets the
  keyboard back when it closes, only if it had it; while it is open and nobody holds the keyboard, it takes the
  keyboard back as the list's drawer does; the covered screen follows the list drawer's rule
  (`RarogNavigation.drawerCoversScreen`): no focus from code, and Return, a digit and Esc that reach it act on
  nothing; the session screen's Esc also closes the drawer as a safety net
  (`SessionViewController.drawerAbsorbsEscape`).
  The open state is the phone's `inspector.sheet`: opening the list's drawer takes the panel's drawer
  down and the reverse, and the drawer that opens takes over the responder the closing one kept, so the message field
  still gets its focus back; a session switch, another screen or the screen on display picked again (its row, a
  link, a push) closes it. The split view's display-mode probe (`SplitDisplayModeProbe`) stands on the detail column
  too, so a launch straight onto a session shows only the app's list toggle; that probe alone sets the edge gesture,
  and it writes its value back whenever SwiftUI turns the gesture on again. The same probe on the drawer's empty list
  column only turns the button off and hides that column: SwiftUI updates the two one after the other when a phone's
  list turns between the drawer and the column, and two holders at different values would write each other's value
  back without end. The list leaves the split view for the drawer, so the empty list column carries the list's
  `.toolbar(removing: .sidebarToggle)`: without it SwiftUI would turn the system sidebar button back on at each turn
  from the column to the drawer.
- **Right panel on the iPad** (`Views/MainSplitView.swift`, `PanelPlacement`, `PanelMotion`): the panel is a sibling
  of the split view on the full height of the window, and the split view leaves it the panel's width as trailing
  padding (`PanelPlacement.reserve`). Opening and closing move only the panel's box: it slides in from beyond the
  trailing edge by its own width, fading in, and leaves the same way (`Motion.Move.surface`, 0.42 s). The padding
  takes its new width at once, at the start of the move, so the session column, and with it the transcript, is laid
  out once at its final width and its text does not re-wrap during the slide. Opening, the box slides over the ground
  the column freed; closing, the column widens under the box, which stays over the column while it leaves
  (`zIndex`). Under Reduce Motion the box cross-fades instead. A session switch with the panel open, a drag of its
  edge and a new column width change the placement without animation.
  The window's swipe opens and closes the panel too (`Views/Inspector/PanelColumnSwipe`,
  `RarogNavigation.commitPanelSwipe`). While the finger is down only the panel's box follows it, over the session,
  and nothing else moves or is stored; a lift at least 40 pt along commits, and the box settles from where it stands
  while the padding takes its new width at once, so the transcript is laid out once, after the lift. Shorter, or
  cancelled, the box goes back. Leftward over a Claude session with the panel closed it opens the panel. The room
  comes from the window's width, not from the last measurement of the detail column: beside the list where both fit
  (920 pt of detail column, a 13" iPad in landscape); in the list's place where the panel fits only without the list
  (an 11" iPad in landscape, a 13" in portrait), and that lift hides the list column with the toggle's animation,
  stored as the toggle stores it, and stands the panel in the same update; nowhere where even the whole window is
  too narrow (an 11" iPad in portrait), and then nothing happens and nothing is stored. Rightward with the panel open
  it closes the panel and leaves the list as it is, so a list the swipe hid stays hidden, also after a relaunch, until
  a rightward swipe or the toggle shows it. A start on the panel's column does nothing, and a start on its width
  handle, whose strip reaches 6 pt out over the session, keeps resizing the panel. Under Reduce Motion the box does
  not follow and a lift past the threshold cross-fades it as the button does.
- **Navigation change trace** (`Model/NavigationChangeTrace`, `Views/NavigationChangeTraceHost`): what made the list
  show again, on the foreground budget, each line with the window's size classes and the app state at that moment:
  the right column emptied with the writer that did it
  (`navigation: route session …8b1746 → none (session closed); h=regular v=regular, app inactive`; the causes are
  the link, list deselect, session closed, project closed, terminal exit, unknown route, and `unnamed` for a
  writer that does not name itself), a change of the stored list visibility with its cause (toggle, link, swipe,
  or the split view's own visibility write), the split view's writes the root view does not take (a visibility with no
  route or at a compact width, either while the app is not active, any visibility while the list is a drawer, and a
  collapsed split view's write to its list column with a route on screen), the drawer opened or closed with its cause
  (`navigation: drawer closed (outside)`; toggle, swipe, outside, route, placement, panel), and every change of the size
  classes, which the layout line can miss. Opening or switching a session writes nothing. Short session ids only, no
  paths or titles.
- **Copy lives in the catalog** `Copy/Localizable.xcstrings` (`docs/localization.md`); the `Copy/UICopy*.swift`
  registry is a facade (`static var x: String { L("area.key") }`, `L("area.key", a, b)`). Plurals are variants of one
  key, a sentence stands whole in the catalog, and a list goes through `UICopy.list(_:_:)` ("Plurals" and "Sentences
  and lists" in `docs/localization.md`). Time and date come from `Copy/Formatting.swift` on the app locale. The tool
  verb dictionary lives only in `Copy/ToolActivity.swift`, the only exception of the CLI name guard. A sentence that
  names the server machine takes the word as a parameter (`UICopy.macSectionTitle(_:)`, `UICopy.revokedBody(_:_:)`…,
  a `ServerMachine`) and picks the base key or its `.vps` variant; views and models pass `store.state.serverMachine`
  ("The server's machine" in `native/Rarog/Localization/TRANSLATION.md`).
- **Transcript:** `SessionViewController` is a `UICollectionView` (compositional list) with a diffable data source and
  stable ids (`m<seq>.<block>`, `t<seq>`, `r<seq>`, `c<seq>`, `open`, `o<entry>`, `p<permId>`). The pure function
  `TranscriptRows.build` assembles the rows; a changed row is reconfigured and the rest stays, so a streaming reply
  rebuilds only the `open` cell, at most every 60 ms. `MarkdownCache.live` keeps the last version of the streaming
  reply, and the finished message takes it without a new render. A message text is ONE `UITextView` on TextKit 2
  (selection across the whole reply, tappable links); cards, tool lines and outbox statuses are SwiftUI in
  `UIHostingConfiguration`.
- **Entry in flight:** an outbox entry uses the same markdown render as its echo, so the bubble does not jump on
  confirmation. A shimmer runs across the dimmed bubble while the entry waits for its echo (`Session/PlateShimmer`),
  including an entry in the CLI queue (`pending(queued:)`), which can wait for minutes; VoiceOver hears the queued
  role prefix there (`UICopy.queuedRolePrefix`). With Reduce Motion there is no band, only the dimming. Not confirmed
  and a refusal stay dimmed, without the band, with a status row (`pending.status`); a queued entry gets one only
  while its queue is being taken back ("Queue take-back" below). All bands move in one phase: each
  starts at a cycle boundary of one shared clock (media time, `PlateShimmerClock`), so a new bubble, a reused cell
  and a band re-added after the app returns from the background join the others in step. An attachment-only entry
  gets the band over its tile (`EchoWaitShimmer`), on the same clock.
- **Turn boundaries:** 32 pt above a prompt, 10 pt between a prompt and the reply (Standard spacing; Relaxed scales
  them, "Transcript spacing" below). `TurnBoundaries` computes the
  boundary at the MESSAGE level, and the first VISIBLE row of the message block carries it (`TranscriptRow.turn`,
  `TurnGap`), including a time marker or the NEW line standing above it. A prompt is a human message
  (`isHumanPrompt`); a harness notice with the raw role `user` does not start a turn. Outside a boundary the row rule
  applies (a voice change 12 pt, a run of one voice 2 pt). A SwiftUI row cell is as tall as its content
  (`UIHostingConfiguration.minSize(height: 0)`), because the system minimum row height would center a short row in a
  taller cell; each row keeps its own touch target of at least 44 pt.
- **Prompt bubble, roles and time:** a prompt stands in a bubble on the LEFT, as wide as its content. The text lays
  out at min(column, the readable measure) minus 12 pt insets (`MessageContentView.plateCap`: 47.5 em in Standard
  spacing, 16 pt → 760 pt; 38 em in Relaxed, 608 pt), and the bubble
  background is a decoration as wide as the widest line from `usageBoundsForTextContainer`, so one layout pass, and
  the render cache key does not depend on the bubble width. A bubble with a code block, a table or a rule takes the
  full allowed width. There are no role labels on screen: spacing and the bubble carry the turn. VoiceOver always
  hears the role first (`UICopy.rolePrefix`), and the first row of each prompt has the header trait, so the rotor
  jumps between prompts. The time (`caption`, fixed-width digits, `muted2`) stands at the LAST row of a human message
  (`TurnMark.clock`): on its own line under the bubble, from its left edge, 4 pt below
  (`MessageContentConfiguration.clockUnder`); VoiceOver reads it as "sent at".
- **Reply time:** a closed agent reply gets one time, its last agent text row's message time, ALWAYS under that
  row's last line, from the prose's left edge, 4 pt below (`MessageContentConfiguration.clockUnder`); the row grows by
  that line, and a reply ending in a code block keeps the time below the box. Same font and color as the prompt
  time; VoiceOver reads it as "replied at". A reply is closed by the next human prompt, and the last one once the
  turn is over (`TranscriptRows.turnEnded`: the session outside the turn states of `ActivityBand`, no card waiting
  for a decision, no streaming row); the time then appears without a reload. Text between tools, tool cards, notes,
  the streaming row and a reply without text have no time.
- **No Copy under a reply:** reply text is copied by selection, a code block by the icon in its bar.
- **Select More:** a system selection (a finger, the pencil) lives in one text view and does not cross cells, so the
  edit menu of a message text (`MessageContentView`, `textView(_:editMenuForTextIn:suggestedActions:)`) ends with
  Select More…, also in a table cell, whose own text field (`MarkdownTableView`) asks the message above it for that
  menu. It opens the Transcript Text window (`Session/TranscriptSelectionSheet`, `AppSheet.transcriptText`): one
  read-only `UITextView` with the loaded messages as plain text, a role and time header line per message and a blank
  line between messages, Markdown without markup, a table as tab-separated rows, a tool card as its line, an image as
  its VoiceOver label. The pure function `TranscriptSelectionText.build` makes the text when the window opens, so a
  reply arriving behind it does not change it, and nothing is fetched from the server. The cursor starts at the
  message the menu came from; Copy All and closing work as in terminal History. Tests: `TranscriptSelectionTextTests`,
  `TranscriptSelectionSheetTests`.
- **Pointer selection:** a pointer (a trackpad on the iPad, a mouse or trackpad on a Mac) selects across messages on the
  session screen itself. One selection over the rows, by row id and UTF-16 offset (`TranscriptPointerSelection` in
  `Model/`), survives cell reuse; the screen runs it in `SessionViewController+PointerSelection` and paints each row's
  part under its text (`MessageContentView+PointerHighlight`, the fill of the system text selection). The list's press
  recognizer takes only `.indirectPointer` with the primary button, and a message field refuses its own recognizers, the
  system's private ones too, for a pointer press the screen claims (`MessageTextView.gestureRecognizerShouldBegin(_:)`,
  `yieldsPointerPress(at:)`): a press on a message's text, not on Show All, a code block's copy icon, a table, a queued
  bubble that takes the queue back or a card; a right click only on the visible highlight (not on the folded lines of a
  prompt). Hover keeps the text cursor shape (over inline code that opens a file the next item asks for another); a
  finger and the pencil keep the system selection above. A drag selects from the press point and takes the character
  whose glyph holds it: forward from its start, backward from its end (`pointerPressedCharacter(at:from:)`); on white
  space, a margin or past a line's end it starts at the nearest caret. The focus follows the nearest caret; over a
  card or a gap it snaps to the nearest text row. The press point, the double or triple clicked unit and the
  selection follow a streaming reply into its message when it closes; a press whose text changed before its point
  ends there. Near or past the top or bottom edge of the list (a 44 pt band) the list scrolls by itself, faster the
  farther the pointer, and the selection grows with it every frame, also with the pointer still
  (`+PointerAutoscroll`). The press holds the list like a finger
  (`PinnedCollectionView.pointerScrolling`): while it lasts the pin follows the distance from the bottom and the list
  does not follow a streaming reply; on release the pin and the reading place follow where it stopped. A click without
  movement clears the selection, and on a link opens it once the double click window passes; a double click selects a
  word, a triple click a paragraph. Cmd+C copies what is highlighted (rows of one message joined by a line break,
  messages by a blank line, cards, tools and images left out), unless the message field has a selection of its own, and
  gives the focus back to the field; the right click on the highlight offers Copy and Select More…. A pointer selection
  clears the system selection in the cells and in their tables, and the other way round. `client.log` gets the first
  press of each touch kind and the first three selection gestures per process, without text
  (`TranscriptPointerTraceBudget`). Tests: `TranscriptPointerSelectionTests` (RarogUI and `RarogUIKitTests`),
  `TranscriptPointerTraceBudgetTests`, `TranscriptPointerSelectionUITests`.
- **File path in the transcript:** a pointer click without movement or a single finger or pencil tap on inline code
  (`rarogInlineCode`) in a message of the session screen opens the session file it names in the Files tree's preview
  (`SessionViewController+FileOpen`). The whole inline code run under the character is the candidate
  (`MessageContentView.inlineCode(at:from:)`, `Model/TranscriptFilePath`): a trailing line reference and a leading
  `./` go, an absolute path under the session directory becomes relative, anything else outside it, `~`, `..`, a URL
  or white space is no candidate. It resolves against the session's file index as an exact path, else as the one index
  path ending with it (a bare name only with an extension, and only in an index no ceiling cut). The screen's one
  `Model/TranscriptFileOpener` asks for the index itself (`RarogStore.sessionFileIndex`, without the Files panel),
  keeps it, asks again only on a miss once the index is older than the refresh gap, and hands the path to
  `FilePreviewModel` with the index's limit, so the fetch, the bubbles and the copy are the tree's; the preview stands
  from the session screen (`FilePreviewPresenter`). The open waits for the double click window like a link: a double
  click or double tap selects a word instead, and a new touch in a message, a system selection, a scroll or leaving
  the screen ends it; an open still pending 5 s after the tap ends silently. A finger touch held 0.5 s or longer is
  a long press, not a tap; a tap that stops a moving list or comes while a system selection stands opens nothing.
  A link on the character wins, a queued bubble keeps its take-back tap, and Show All, a code block's copy icon,
  tables, cards, a paragraph with right-to-left script (its code has no `rarogInlineCode`) and Inbox cards open
  nothing. A miss shows nothing and
  `client.log` gets one line per reason per screen, without the path (`transcript file: not opened, <reason>`).
  Inline code looks as before at rest. Under the pointer, a run that resolves to a session file gets a dotted underline
  in the inline code ink, and a pointer interaction on that underline keeps the system pointer over the run instead
  of the text beam, with no pointer effect, since an effect draws a glass shape over the path
  (`SessionViewController+FileHover`, `MessageContentView+FileHover`); elsewhere nothing is added and the text beam
  stays. The hover takes the click's decision (the same run,
  the same rules for links, controls, tables, cards, queued bubbles and Inbox cards) and asks the same opener, which
  answers from the index it keeps, never refreshes it on a miss and writes no trace. Without an index the hover starts
  the one load (or joins a click's), and when it ends the decision runs again where the pointer is; after a failed
  load the hover does not ask again within the refresh gap. The underline is a view inside the message field, above
  its text (the inline code background would cover a view under it): the text and its layout do not change, and its
  hit test answers only for the pointer, never for touches, so clicks, taps and presses reach the field and the list
  as before. It goes when the pointer leaves the run or the list, the list scrolls, a press or a touch begins, the
  screen leaves, or the row shows other text. On a Mac (Designed for iPad) the same shape is asked for. Git-ignored
  files are not in the index and do not open. Tests: `TranscriptFilePathTests`, `TranscriptFileOpenerTests`
  (RarogUI), `TranscriptFileOpenTests` (`RarogUIKitTests`).
- **Tool card:** consecutive tool rows with nothing between them draw as ONE card: a `toolCard` fill, corners rounded
  only on the outside (`UnevenRoundedRectangle.block(top:bottom:)`), a one-pixel `border` line where rows meet. The
  chain is computed over ROWS, across message boundaries (live, each call can be a separate message):
  `ToolChains.mark` gives `.tool` and `.toolRun` a `ToolChainPlace` (alone, first, middle, last). Any other row breaks
  the chain, and so does a turn boundary or a voice change; an edit's mini diff does not. The run toggle
  (`UICopy.toolRunLabel`) is a row of the card. Each row is its own cell and VoiceOver element (`tool.<id>`,
  `transcript.toolRun`). There is no header with kinds and no error rows: the `ToolCallBlock` contract carries no
  result, and the client does not decide by tool name (that knowledge lives on the server).
- **Long prompt:** a human message longer than 15 lines collapses to 6 lines with a Show All · N lines button at the
  bottom of the bubble; expanded, it shows Show Less. The criterion is LENGTH, not paste detection: the server strips
  the `pasted_content` markers, and Rarog sends almost everything by pasting. Lines come from the text, not the
  layout (`PromptFolds.lines`): each source line is ⌈characters / 100⌉, an empty line is 1, a character is a
  grapheme, so the number does not depend on the width, font or rotation. It counts per text BLOCK. The fold
  (`PromptFold`) rides on the echo's text row and on the entry in flight by the same rule (`markPrompt`), so the
  bubble does not jump at the echo; the expanded state lives in the visit (`TranscriptReading.expandedPrompts`) and
  passes from the entry to its echo (`carryPrompts`).
  - **View:** the text view keeps its full height inside a window (`clipView`) clipped to 6 line heights
    (`MessageContentView.foldHeight`), with the bottom half line fading into the bubble (`PromptFoldFade`). So
    VoiceOver, selection and the code block icon get the WHOLE text, and expanding does not widen the bubble.
  - **Button** (`PromptFoldButton`): under the text window, `footnote`, `muted`, a target of at least 44 pt that never
    covers the last line when expanded; id `<field>.fold`. Expanding keeps the TOP of the bubble in place, collapsing
    keeps the bottom of the row, so the button stays under the finger (`togglePromptFold`); a pinned transcript stays
    pinned. The prompt bar and the "Prompts in This Session" list show the prompt shortened. Tests: `PromptFoldTests`.
- **Prompt bar and prompt history (`Session/PromptBarView`, rules in `Model/PromptBar`):** the bar quotes the prompt
  whose result is on screen and hangs from the header's bottom edge (the safe area's top): square top corners,
  `Radius.block` on the bottom two, the full `userPlate`, a dark shade along the top edge and a drop shadow below. It
  slides down from under the edge in 180 ms (decelerating) and back up in 120 ms (accelerating); a mask hides whatever
  is above the edge. With Reduce Motion it fades in place; without a window scene (tests) it flips at once. The
  logical state is `isShown`; `isHidden` turns true only at the end of the slide out, and the "N new" pill is placed
  again then. The touch target is 44 pt below the edge. A tap opens the popover as a timeline: on the iPad a title
  (`headline`) with the prompt count (`footnote`, `muted`), on the phone the sheet's title bar; rows inset 8 pt without
  separators, a dot on a 2 pt rail (none above the newest and below the oldest), the time (`caption`, fixed-width
  digits) above up to two lines of the prompt. The current turn has an `ahead` dot with a halo, the `userPlate` row
  background and semibold text; under the pointer another row gets the shared hover wash (`rarogHover(.fill)`) in the
  same rounded shape. Newest on top, keyboard focus on the first row, a tap jumps to the turn and puts the
  prompt 6 pt under the bar, as the "N new" jump does with its line (`NewLineJump`). Tests: `PromptBarViewTests`.
- **Markdown (own parser, no dependency):** `MarkdownParser` (blocks) and `MarkdownInlineParser` (code, links, bare
  addresses, emphasis, strikethrough, `\*` escapes) → `MarkdownLayout` (paragraphs with a role, gap and quote depth)
  → `MarkdownRenderer` (iOS: `NSAttributedString`, Dynamic Type through `UIFontMetrics`). Everything except the last
  step has macOS tests.
  - **Sizes and ink:** transcript text `callout`, 16 pt; a table 13 pt; a code block 14 pt monospaced; inline code on
    `inlineCodeBackground` in the warm `inlineCodeInk`. An agent reply (`MarkdownRenderer.Style.reply`, in the
    transcript, the streaming reply and the Inbox card) writes plain paragraphs and lists in `Palette.replyProse`,
    the question, the summary quote, tables and code in `Palette.prose`, and its bold and headings in
    `Palette.strong`, so bold stands out by lightness; in the light theme all three are `text`. Code under a
    standing decision goes back to `prose`, not to `replyProse` (`MarkdownRenderer.inks(_:style:)`). Tests:
    `PaletteContrastTests`, `TranscriptLeadTests`.
  - **Lead:** in an agent reply the bold sentence that opens a top-level paragraph or a list item's first paragraph
    (`MarkdownLead.lead`: ends in `.`, `!`, `?` or `…` inside the bold, at most 120 characters, not in a quote or the
    question) is set in `MarkdownFonts.lead` (1.125 of the body size in a paragraph, the body size in a list item).
    When exactly one space and content follow, that space becomes U+2028 with a `MarkdownReplacement` of a space, so
    copy and VoiceOver get the original text (`MarkdownRenderer+Reply.swift`). Tests: `MarkdownLeadTests`,
    `TranscriptLeadTests`.
  - **Question to the user:** a paragraph from a bold `MarkdownQuestion.markers` entry (`Do Ciebie:` or `To you:`)
    to the end of the text stands behind a 3 pt `wait` bar (`MarkdownLayoutFragment.questionBar`), only in an agent
    reply (`MarkdownRenderer.Style.questions`).
  - **Summary:** a top-level paragraph from a bold `MarkdownSummary.markers` entry (`TLDR:` or `TL;DR:`), or a
    quote whose first block is one (`> **TLDR:** …`), is the agent's summary; the first one counts. A marker in a
    list item, heading, code block or nested quote does not. Tests: `MarkdownSummaryTests`. In an agent reply every
    top-level quote that opens with the marker is marked (`MarkdownParagraph.summary`, layout with `summaries`) and
    written in `prose`, a quote nested in it stays `muted`; every top-level quote of a reply has a bar as wide as the
    question's, in `muted`, which runs past a nested quote too (`MarkdownParagraph.summaryBar`, `MarkdownLayoutTests`).
  - **Fold:** `MarkdownFold.fold` decides what a collapsed message shows; the Inbox card calls it. Lines are source
    lines with a visible character. Up to 12 lines the text stands whole. A longer one with a summary before the
    question block gives the summary's lines, the question block to the end, and the number of the other lines
    before the question, wherever they stand. Without such a summary it gives its first paragraph (the first 4
    lines when it does not start with a paragraph), the question block and the number of lines hidden between
    them. A question in the first block, or a fold that would hide fewer than 2 lines, leaves the text whole.
    Tests: `MarkdownFoldTests`.
  - **Links:** a `https://claude.ai/…` address gets `#no_universal_links`, so the browser opens it, not the Claude app
    (`BrowserLinks`).
  - **Decorations:** `MarkdownLayoutFragment` draws the rule, quote bars and the inline code background (4 pt
    corners; `.kern` makes room for the side margin, so the background does not cover punctuation). The code block
    background with its bar is a view UNDER the text (`CodeBlockBox`), because fragment views lie above the selection
    highlight. Pixel test: `CodeBlockTests`.
  - **Table:** a TextKit 2 attachment with a horizontally scrolling view (`MarkdownTableAttachment`) and its OWN text
    view (`MarkdownTableText`: a row is a paragraph, columns on tab stops). It selects as in a browser, and a copy goes
    by cells (`MarkdownPlainText.tableCopy`). Tests: `MarkdownTableTextTests`, `MarkdownTableSelectionTests`.
  - **Plain text:** layout characters carry `MarkdownReplacement`, so the clipboard and VoiceOver get the text, not
    the layout (`MarkdownPlainText`).
- **Prose leading:** paragraphs, list items, quotes and headings stand at 1.5 times the font size (16 pt → a line
  every 24 pt) at every Dynamic Type size, through `lineSpacing` (`ProseLeading`): `minimumLineHeight` and
  `lineHeightMultiple` would put the padding ABOVE the glyphs, also above a first line. The padding is computed from
  the NATURAL line spacing of the TextKit 2 layout, measured once per typeface and size, not from `UIFont.lineHeight`
  (TextKit 2 sets 16 pt lines every 21 pt, the metrics say 19.09). `TextKitTypesetProbeTests` checks these facts.
- **Prose width:** paragraphs, list items, quotes and headings end at most the readable measure of the text font
  from the content edge (`TranscriptSpacing.readableEm`, per density: 47.5 em in Standard, 16 pt → 760 pt, where the
  widest prompt bubble ends; Relaxed below). Code blocks, tables, rules, tool cards and diffs span the whole column.
  The limit is a fixed positive `tailIndent` (`MarkdownRenderer.tailIndent`) counted from the container edge and
  clamped to it, so on the iPhone lines wrap as without the limit, and a rotation changes only the TextKit 2
  container: the text is not rebuilt, the selection stays, and the render cache key does not depend on the width.
  Settings → Text Size → Transcript Width chooses Readable (the default) or Full Width per device (`TranscriptWidth`,
  key `rarog.transcriptWidth`): full width sets `MarkdownRenderer.Style.fullWidth` on agent replies and notices, so
  their prose runs to the container edge (`TranscriptSpacing.proseCap(fullWidth:)` is `nil`); the prompt bubble and
  the quote bar keep their cap. The mode is part of the style, so of the render cache key, and of `TranscriptLook`;
  the session screen follows it (`TranscriptWidth.follow`) and rebuilds its cells at once.
- **Transcript spacing:** Settings → Text Size → Transcript Spacing chooses Standard (the default) or Relaxed per
  device (`TranscriptDensity`, key `rarog.transcriptDensity`; no entry or an unknown value means Standard). Both
  read one token table, `TranscriptSpacing`: Standard is the base and draws exactly the values above. Relaxed
  multiplies every vertical gap BETWEEN elements by one factor, 1.25, rounded to whole points: the turn gaps
  (32 → 40, 10 → 13, photos under the bubble 4 → 5), the row rule (voice change 12 → 15, a run of one voice 2 → 3,
  the bottom margin 2 → 3), a time marker 14 → 18, and the markdown gaps in em (`MarkdownGap`: item 0.3 → 0.375,
  paragraph 0.65 → 0.8125, block 0.85 → 1.0625, section 1.5 → 1.875). One factor keeps the order turn > voice
  change > run and section > block > paragraph > item, and a Relaxed paragraph break stands at least 1.5 line
  pitches (WCAG 1.4.8). The side margin of transcript content grows with the column: 16 pt in Standard; in Relaxed
  20 pt below a 600 pt column, 24 pt from 600 pt, 32 pt from 840 pt. The column is the list's width without its side
  safe areas. Every cell keeps its own 16 pt; the rest is an inset of the list section around the cells
  (`SessionViewController+Spacing`), measured from the side safe areas and asked on every layout pass and safe-area
  change, and the quote bar follows the same margin. A decision card's cell (consent, question, terminal dialog, the
  pending placeholder) keeps the field card's side in Standard, 8 pt on the phone and 16 pt on the iPad
  (`cellSide(for:)`), and its focus ring stands 3 pt outside the card (`CardFocusRing.frame(in:side:)`). The foot
  follows the margin too: in Relaxed the field card, the activity row's own card, the dock and the state card stand
  at the transcript's margin from the safe area, so their edges line up with the content and with a decision card.
  The foot stack's arrangement takes that margin less 10 pt (`SessionViewController.placeFootSides`), so the stack
  itself keeps the full width; each card keeps its own 10 pt
  (`ListFooterMetrics.cardSide`), the field card too while the margin is widened (`ComposerView.cardSideOverride`).
  Standard keeps every foot card at its own side. Relaxed also narrows the readable
  measure to 38 em (16 pt → 608 pt, about 82 characters of average text, near the 80 of WCAG 1.4.8): readable prose,
  the prompt bubble and the quote bar end there, in both width modes for the bubble and the bar; code blocks and
  tables still span the column. Line height (1.5), the insides of elements (bubble, code block, table, tool card
  padding) and the header stay as in Standard. The density is part of `MarkdownRenderer.Style`, so of the render
  cache key, and of `TranscriptLook`; the session screen follows it (`TranscriptDensity.follow`), rebuilds its cells
  and asks the layout for the new insets at once; hosted rows read the tokens from the `transcriptSpacing`
  environment value.
- **Syntax highlighting:** `Markdown/SyntaxHighlight` is an own token scanner without dependencies: language families
  with word lists (JS/TS, JSON, shell, Python, Ruby, Go, Rust, the C family, SQL, CSS, YAML/TOML/INI, HTML/XML tags,
  diffs; aliases in `familyByName`), a cap of 40,000 characters, one pass without backtracking, output in UTF-16
  ranges. `MarkdownLayout` highlights the WHOLE block, so a block comment and a heredoc cross lines. Finished blocks
  take tokens from `SyntaxCache` (64 blocks, 250,000 tokens, LRU). The renderer sets one color attribute per token
  (`Palette.syntax`), so selection, the clipboard and VoiceOver see the same code. A shell command in a tool card and
  a permission card with `inputKind: shell` (not a plan) are colored; under a pending decision the transcript falls
  back to the line ink (`MarkdownRenderer.withoutSyntax`), because dimmed colors would not keep 7:1. Tests:
  `SyntaxHighlightTests`, contrast in `PaletteContrastTests`.
- **Copying:** the code block icon (`Session/Copy/CopyButtons`) is an ordinary button ABOVE the text; the
  confirmation is a checkmark for 1.6 s, a failure says so in a sentence. After a copy by pointer the focus returns to
  the message field (`SessionViewController+Copy`).
- **Reading the transcript** (visit state `TranscriptReading`): a tool card expands its full input; an edit stands
  with its mini diff open (12 lines, the tail behind "… N more lines"), and a decision card collapses such diffs ONCE.
  A run of added and removed lines in the mini diff is one tinted block with a 4 pt radius on its outer corners;
  its lines meet square (`DiffBlockCorners` in `Session/Rows/ToolCardView.swift`).
  A run of 3 or more tool-only messages collapses to the newest step with the `r<seq>` toggle (see "Tool card").
  - **Markers** are separate rows: `t<seq>` is a `— HH:MM —` separator after a gap of 10 min or more (not above a
    prompt or a tool step), and a calendar day change gives the date (device time zone; tests inject the calendar).
  - **The NEW line** (`new`) is decided on a fresh state from the server and then stays.
  - **Dimming:** under a pending decision every cell except the cards dims, but ink never drops below 7:1
    (`Model/TranscriptDim`).
- **Bottom of the transcript:** the list reaches the bottom of the screen and the foot floats over it
  (`SessionViewController+UnderFoot`). The foot is one stack (`footStack`): the narrow activity card
  (`FootActivityCard`), the field card, the decision dock and the state card. `adjustedContentInset.bottom` is the
  distance from the top of the foot stack (`footTop`: the field card, whose first line is the activity band open for a
  turn unless the floating row's status pill holds the line, or with the field hidden the narrow card's reserved
  band) to the bottom of the view plus 12 pt
  (`transcriptBottomInset`, `FootRest.transcriptInset`); the scroll indicator gets the same inset. Each foot card
  carries the system soft scroll edge over the transcript (`UIScrollEdgeElementContainerInteraction`, bottom edge):
  the narrow activity card, the field card (`ComposerView.card`) and the command suggestions over it, the dock and the
  state card. The foot stack is no container of its own, because every control inside a container shapes the edge:
  the field's floating row would raise it by the row's height across the whole width. So the edge starts at the field
  card's top and the row's circles float over the transcript with no band behind them; the inset still ends above
  the row. An inset
  change keeps the offset while it stays in the legal range, otherwise the offset comes down to the bottom. The Scroll
  to Bottom button and the toast hang 8 pt over `footTopAnchor`. Card choice and focus rescue use only the part
  above the foot (`uncoveredCells`). Tests: `TranscriptUnderFootTests`.
- **Pinned to the bottom** is layout state: only a gesture changes it (within 40 pt of the bottom = pinned); growing
  content, a card and the keyboard do not, and sending pins. The bottom arrives in ONE frame (`settleAtBottom`): the
  list lays out, goes to the bottom and repeats until the content height settles (at most 5 passes, no animation).
  An animated Scroll to Bottom jump suspends the automatic descent until its animation ends (`jumpAnimating`).
  - **Scroll to Bottom button** (`JumpToBottomBar`): an arrow in a 36 pt circle, no title, a 44 × 44 pt touch target;
    the name goes to `accessibilityLabel` and `largeContentTitle`. With a decision outside the dock it is named Scroll
    to Decision, and only the arrow and the outline change, to the waiting color. Shown when unpinned, its jump pins,
    and it disappears at once after a tap. Its background is always an explicit color, because `nil` in a button
    configuration means the tint color, which is the text color here.
  - **New messages pill** (`NewMessagesPill`): at the top when the NEW line lies above the screen
    (`NewMarkerDecision.pill`); its height comes from its own insets (`verticalInset`), not from the circle. Only the
    line coming on screen under a gesture or a tap removes it.
  - **Reading position** when unpinned (row plus offset, not pixels) lives in process memory
    (`TranscriptPositionMemory`, 32 sessions): a return to the session and a window size change go back to that row,
    and every manual content change updates it (`TranscriptReading.takeMoved()`).
  - **Move trace** (`SessionViewController+MoveTrace`, diagnostic only): an offset change with no finger, fling or
    pointer on the list and no reader action (Scroll to Bottom, the NEW line, a prompt, a card focus) writes
    `transcript: moved y=<from>→<to> d=<delta> n=<moves> pin=<0|1> path=<paths> in=<layout|render|-> dh= ib= at= ab=
    bh= dfb= unpin=<cause> end=<drag|fling>/<distance>/<pin>`. `path` names the screen's code that ran the move
    (`bottom`, `settle`, `clamp`, `hold`, `keep`, `restore`), `none` = UIKit or the system; `dh`, `ib`, `at`, `ab`,
    `bh` are the changes of content height, bottom inset, adjusted top and bottom inset and list height since the
    last quiet point; `dfb` the distance from the bottom before the move. A pinned list following the bottom it stood
    on writes nothing. A pin flip writes `transcript: pin <old>→<new> by=<cause> n= y= dfb=`. Lines 250 ms apart
    coalesce, at most 30 a minute per screen (`drop=<n>` after the kind counts the rest) and 240 an hour
    (`TraceBudget.transcriptMoves`); numbers only.
- **Terminal navigation (`Model/Navigation+Terminal`):** the route `.terminal(id)` (a tab, a notification target with
  `termId`) and `.openingTerminal` (the invite = slot 1; New Terminal and Cmd+Shift+N = `slot: next`).
  - **Identity:** `terminalRoute(state)` gives the session target and the screen IDENTITY (the view's `.id`). The
    first `POST` reply moves the New Terminal route to `.terminal(id)` with the same identity (`terminalIdentified`),
    so the controller, the session and the socket stay; a terminal the server moves under another id does the same. A
    New Terminal view rebuilt BEFORE the first reply does not ask for `next` again (`claimsOpening`); it says it is
    unknown whether the terminal was created and offers Try Again. A Codex entry with `termId` draws its terminal with
    the same identity as its tab. Navigation remembers the directory of a terminal `GET /api/term` does not list yet
    (`terminalCwds`). The screen's "×" closes through `RarogNavigation.closeTerminal` and (`terminalClosed`) goes back
    to the project's last active session, then another session, then the list (`AppState.terminalExitSession`).
    While a close is in flight (`RarogStore.isClosingTerminal`; the store keeps one task per id, and a second close
    awaits it with no second `DELETE`) a session of that terminal holds a start or restart (`TerminalSession.holdsStart`,
    checked before the automaton, since even a socket without `POST` would be dropped by the close and its retry would
    re-create the shell). At the answer the id stops closing first. A refusal from the server or the gate (the shell
    lives) starts the held sessions (on the scene's return when it came in the background); a failure without an answer
    starts nothing, since the close may have ended the shell, and the screen shows the close-unknown line with Try
    Again (`TerminalSessionEvent.closeUnknown`); a close or a 404 stops them, and `RarogNavigation.closeTerminal`
    leaves a route on the terminal opened meanwhile, as the row's close leaves it. An answer that comes after a logout
    is `.loggedOut`: it touches no session of the new login, moves no route and posts no card.
  - **Tab bar** (`projectTabModels`): sessions oldest first, then terminals by slot with a
    glyph and the terminal's label (`UICopy.terminalTabLabel`: the name the user gave it, whole, else the process, at
    most 12 characters), without a state tone; Codex with `termId` has no tab of its own. The bar, the Cmd+1…9
    numbering and taps use one list (`stripTabs`): Cmd+1 is the project's open session, Cmd+2…8 the terminals in
    this order, Cmd+9 the last terminal (`ShortcutMenu.Numbering`). A project without a terminal shows the invite
    (`tabs.terminal-invite`); with `termEnabled: false` it is dimmed and a tap explains that the server has the
    terminal off; without the version probe it is absent (`AppState.terminalFeature`). "+" is a menu with New Session
    and New Terminal; New Terminal states in a sentence that creating is blocked or all 4 slots are taken
    (`terminalRefusal`). The terminal list refreshes at least every 5 s while a project screen stands, while the list
    stands alone or beside the Inbox in a regular-width window (its expanded cards end with their terminals row), or
    while the session search window is open, whose rows carry the terminals of every project
    (`Terminal/TerminalListWatch`, the one caller of `watchTerminals`; the condition is `TerminalListPoll.watches`);
    the phone's Inbox and the Inbox beside a collapsed list do not poll.
    The current tab carries its "×" (`Views/Projects/TabCloseButton`, model `RarogNavigation.tabClose` in
    `Model/TabClose.swift`) right after the label, outside the tab's button. On a session tab a press calls `requestClose`,
    and a second one within 5 s `close`, the same as Cmd+X and the state card's close button; the arming says its
    sentence to VoiceOver once, in `requestClose` (`announceArming`), and `HeaderTabsSlot` runs the 5 s clock. On a
    terminal route (a terminal tab, an agent inside a Rarog terminal, New Terminal while it opens) a press calls
    `TerminalChrome.tapClose`, the same executor as Cmd+X there; the screen keeps the arming and its 5 s
    (`TerminalCloseArm`), says the sentence once when it arms, and reports its state to the bar
    (`TerminalChrome.closeState`, a dimmed "×" until a screen is attached). `HeaderTabsSlot` draws one arming card
    (`Views/Projects/CloseArmCard`, from `closeArmCard`) under the bar from the session's or the terminal's arming,
    and an error notice shows instead of the card; under the open list drawer the notice stands over the list instead.
    Without a known project directory there is no bar, and the
    terminal's "×" stands in the header icon group (`RarogNavigation.terminalCloseInCorner`).
    The "×" stands in a room every tab has (`TabCloseRoom` in `TabCloseRoom.swift`), open only on the
    current tab; the bar animates its width on a change of the current tab within the same list
    (`TabCloseRoomMotion`, compared with the identifiers of the last layout; a jump when the list changes too and
    with Reduce Motion). The tab's content sits in geometry groups, so it moves with the tab and switches at once; the
    plate is one capsule under the whole tab (`TabCurrentPlate`), drawn on every tab and shown only on the current
    one, so on a change it lights up at once at the width the tab had before (where the pointer's hover plate stood) and
    grows with the room while the items after it slide in the same frames; the siblings chip slides as one piece
    (a geometry group). Frame by frame, on both widths: `ProjectTabBarTests+Motion.swift`.
    `Model/TabBarTerminals` keeps only the current session as a tab and puts the project's other sessions behind the
    siblings chip (`TabSiblingsChip` in `Model/ProjectRows`, view `SiblingsChip`). On a terminal the project's last
    session keeps its tab (`ProjectTabModel.kept`): `RarogNavigation.noteVisit` records the last session tab per
    project in `sessionTabMemory` (a terminal does not overwrite it, stored under `rarog.projectSessionTabs` in
    `NavigationPreferences.serverScoped`), and `keptSession` hands it to the bar only while that session still has a
    tab in the project, and on a regular width only while the folded row still fits the bar (otherwise the kept
    session goes behind the siblings chip too); `HeaderTabsSlot` and Cmd+1…9 read the same `stripTabs`.
    On a compact width (the phone, a narrow window) and on a phone at any width, beside the list too (an unfolded
    foldable, a large phone in landscape; `TabBarTerminals.scrolls`), the whole row scrolls sideways
    (`ProjectTabScrollRow`): the
    current or kept session tab, the siblings chip, the line, every terminal as a tab, then the note and "+" at the
    row's end, nothing pinned. A tab's label there stands whole up to 24 characters and past that keeps its head and
    a tail ellipsis in 24 characters (`TabBarTerminals.scrollingLabel`; the label is mono, so the cap is a width too,
    and nothing else truncates it). The first tab stands at the bar's side inset at the start; an edge past which the
    row goes on fades over `TabTokens.edgeFade` (a mask; no scroll indicator). On appear, when the current tab
    changes and when the bar's visible width changes (a rotation, a resized window; the row's own width does not
    count), the row scrolls by the least amount that brings the current tab with its "×" clear of the fade
    (`TabBarScroll.reveal`, through `ScrollViewProxy.scrollTo` on the tab's identifier with the unit anchor
    `TabBarScroll.anchor`), animated after the first time unless Reduce Motion, and not at all when it already stands
    there; a scroll by the user stays where it is. The row is a plain stack, so tabs out of sight stay in the
    accessibility tree (`PhoneTabsUITests`; the UIKit test process gets no elements from inside a SwiftUI scroll
    view, so `ProjectTabBarTests+Scroll.swift` reads the current tab's plate from the pixels). On a regular width the
    row never scrolls: the terminals other than the current one fold into a chip whose popover lists them on the
    app's glass (`TerminalsChip`) when the column is
    narrower than the row with every item at its smallest width (`TabBarMinimums`); the chip takes its room before
    the session's label, so a long current tab truncates, not the count. Under the pointer both chips take the faint
    hover plate. The siblings chip opens the
    window of the project's tabs through one call (`HeaderTabsSlot.openProjectWindow`); a tap on the current tab
    opens the session search over every project (`HeaderTabsSlot.select`). The
    numbering of Cmd+1…9 (`RarogNavigation.tabNumbering`) gives Cmd+1 to the open session (the one on screen, else
    the kept one, else the project's last active one) and Cmd+2…9 to the terminals, whatever the chip folds; the
    project's other sessions get no digit; the bar draws no digit.
    The bar's look: `docs/design.md`, "Tab bar in the session header".
  - **Windows Cmd+F (`popup`) and Cmd+G (`lazygit`):** `togglePopup` toggles the pair (role, project), one window at a
    time. A Cmd+F window whose `popup` pane the terminal list knows connects without `POST`
    (`AppState.projectPopupTerminal`); lazygit and an unlisted window go through `POST`. The header's Pop-Up
    Terminal icon (`header.terminalPopup`) has the same action and gate (`canTogglePopup`). The terminal glyph in a
    project header of the tree (`tree.terminal.<name>`) toggles the window for that project
    (`togglePopup(_:in:state:)`); it stands also with the terminal off, and its tap then says so. While a window
    is open, Cmd+F and Cmd+G act on its project, not on the one on screen, also with no project on screen. Without a window they act on the
    screen's own directory (`currentActionCwd`): on a session screen the session's `cwd`, so a session in a linked
    worktree opens the window in that worktree, not in the main checkout of its group. A screen change closes the
    window, and an open window blocks Cmd+1…9.
  - **Window** (`Terminal/TerminalWindow`): a sheet over the whole split view, a `UINavigationController` with
    `TerminalPopupController` as root (UIKit, so UIKit tests can check terminal focus and Esc). The close button on the
    LEFT only detaches; the "×" of a route kills the shell. The bar title is "KIND project" as in the other windows
    (`terminal.popup.title`). Size: the shared window frame (`windowFrame(width:)` in `SheetScaffold`, measured from
    the app WINDOW); the terminal fills the window 16 pt below the bar, 8 pt from the sides, with the bottom gap
    from the corner radius the system reports (`WindowLayout.terminalBottomInset(radius:)`). The window takes the
    keyboard in `viewIsAppearing` and again in `viewDidAppear`.
  - **Esc** (`EscapePolicy`, `Views/Presentation/EscapeDismiss`): it closes the shell window (Cmd+F); in the lazygit
    window (Cmd+G) it goes to the program as an ESC byte while the program lives, otherwise it closes the window.
    Cmd+. and the key bar's Escape key give the byte in the shell window. One decision covers both key paths
    (`TerminalScreenViewController.takeEscape`), a sheet above the terminal goes first (`PresentedSheet.above`), and
    Esc commands do not repeat (`repeatBehavior`): a held key must not close the next layer, interrupt a turn or deny a
    card under a closed window.
  - **History** (`Terminal/TerminalHistorySheet`; opened by Select Output with the text selection icon): a read-only
    `UITextView` scrolled to the end, the row count, the 1000 line cut and a button to load up to 5000 lines. From a
    route it is an app sheet; from the terminal window it is a PAGE of that window (`TerminalHistoryPage`): the terminal
    stays the root with the same connection and sends nothing while the page is on top (`inputSuspended`). Both draw
    `TerminalHistoryBody`. After loading, the text takes the keyboard (`SheetKeyboardAnchor.handKeyboard`), so Cmd+A and
    Cmd+C work at once.
- **Terminal screen** (navigation plugs in the route, tabs, history and windows; see "Terminal navigation"):
  `Terminal/TerminalScreenViewController` is the surface and the key bar in one stack pinned to `keyboardLayoutGuide`;
  while the on-screen keyboard slides, the surface moves with the key bar and its grid changes where it is out of
  sight (see "Size").
  "⋯" (Copy, Paste, Select Output) stands in the navigation bar's icon group and "×" in the current tab (`TerminalChrome`
  for `HeaderSessionSlot` and `HeaderTabsSlot`; in the icon group only without a tab bar). Keys draw at 36 pt in a
  44 pt target. The status line overlaps the top of
  the surface, so connection messages do not change the grid; otherwise every connection and gesture would give two
  SIGWINCH in the pane.
  - **Surface:** the `TerminalSurface` protocol (`SwiftTermSurface` from `RarogTerminal`), created from a target
    (`store.terminalSession(target)`) or an existing session, and handed to SwiftUI through `TerminalScreen` in a NEW
    `TerminalScreenHolder` each time the tab shows. `shutdown()` closes the socket, drops late results and releases
    the renderer (`TerminalSurface.close()`, because SwiftTerm's `CADisplayLink` would keep the emulator in memory).
  - **Kitty graphics** enter the emulator only with the content inside the sequence (`t=d`):
    `KittyFileTransmissionFilter` breaks commands from a file (`t=f`), a temporary file (`t=t`) and shared memory
    (`t=s`), with their continuations, before SwiftTerm runs them: no `stat`, no image, no reply. Paths from a herdr
    pane point to Mac files. The filter tracks SwiftTerm's parser state between chunks and buffers no bytes.
  - **Screen parking.** Leaving a tab and closing a Cmd+F/Cmd+G window do not end the screen at once: the tab
    container (dismantle of `TerminalScreenHolder`) and the window (`TerminalPopupController.dismantle`) hand it to
    `TerminalScreenParking` (created next to the store in `RarogApp`). A screen with a live session waits up to 2 min,
    at most 4 at a time, a tab under its terminal id and a window under `.popup(ProjectPath.normalized(cwd), role)`;
    the ledger (`TerminalParkingLedger`) is pure logic. A return takes the same screen, session and socket; a window
    builds a NEW `TerminalPopupController` around it. `park()` gives up the keyboard, suspends input and detaches the
    callbacks; `activate(parkedFor:resumesInput:)` reattaches them and leaves a trace. A screen without an id, after
    `shutdown()` or with a session that is not reusable (`isReusable`) ends at once, and so does everything when the
    scene goes to the background, on a memory warning and on logout. The order of SwiftUI make and dismantle is not
    guaranteed: parking remembers the last screen issued under a key, an older screen parked under the key of a newer
    one ends (one socket per terminal), and a window acts on the screen only while it is its child (`holdsScreen`).
    Bytes reach the emulator outside the window, and after the return the view draws the current screen
    (`SwiftTermSurfaceParkingTests`).
  - **Closing:** a second press of "×" sends `DELETE`. A refusal keeps the screen and reconnects; no reply ends with a
    sentence and Try Again without reconnecting, because a `POST` would create a new shell if the `DELETE` did arrive.
  - **Input:** one input path (`sendInput`: armed modifiers of the bar → `in` frames) and a separate paste path
    (`paste` → `pa` frames). The surface NEVER wraps a paste and never guesses mode 2004; SwiftTerm's `paste(_:)` is
    overridden, and the edit menu, Cmd+V, the bar's Paste key and a text drop hand over the raw clipboard text.
  - **Size:** `ResizeSettler` (pure logic) lets through the last size after 250 ms of quiet, within 1…1000 and on an
    active scene. Surface focus on a live socket marks the next settled `rs` as forced and restarts the quiet: the
    on-screen keyboard that comes up after the tap extends it, so ONE `rs` with `force` goes out, with the grid after
    the keyboard (an `rs` with the old grid would make herdr redraw the old screen into the smaller grid). Without a
    layout change the same grid goes out again, because after another client of the same terminal leaves, the pane
    keeps that client's size and the server does not say so. When that quiet ends on an inactive scene, the forced
    `rs` waits and goes out after the scene's activation. Before the socket is live focus adds nothing: the
    opening socket sends its own forced `rs`. A new socket resets the emulator before the first bytes.
    The surface (`SwiftTermSurface.layoutSubviews`) does not pass a layout to SwiftTerm while the view is smaller
    than one cell or its scene is not `foregroundActive`: grid and content stay and `onResize` does not fire,
    because without history (`scrollback: 0`) a smaller grid drops the top rows for good. On its scene's activation
    the surface lays out again. A view without a window or a scene lays out as usual, and so does the first layout
    of a new surface: there is no content to keep yet and a new socket takes its grid from the layout.
    The container places the surface itself in every layout pass and clips it (`placeSurface()`,
    `TerminalScreenViewController+Keyboard`; rule: `TerminalKeyboardSlide`), so the on-screen keyboard changes the
    grid only where the change is out of sight. Keyboard up (a layout pass inside an animation that brings the
    keyboard layout guide above the safe area, with no hardware keyboard and the stack not held by a closing
    window): the surface keeps its height and, in the keyboard's animation, its top moves up by the rows SwiftTerm
    will drop from the top (`TerminalSurface.rowsLeavingTop(shrinkingTo:)`: rows below the cursor go first, the rest
    leaves the top), so the text travels with the key bar and the top rows go under the container's top edge. At the
    end of the slide (`keyboardDidShowNotification` or `keyboardDidHideNotification`) the surface takes the
    container's height without animation: the grid shrinks then and draws the same rows in the same places. A
    settler quiet that ends during the hold waits for that end, so a tap still gives ONE `rs`, with the grid after
    the keyboard. Keyboard down: the surface takes the final height at once, outside the animation; the grid grows
    in the first frame and the new rows wait under the key bar until it slides away. Any other layout (rotation,
    split view, a hardware keyboard and its shortcut bar, the keyboard already up, a width change during the hold)
    resizes the surface in the same pass, as part of its animation. Edge bands of a held surface stop at the
    container. The surface's scroll edge effects are off: a held surface stands under the header, and the top
    effect blurred the rows going up. The rise comes from the cursor in the layout pass that changes the container:
    output that moves the cursor many rows further into the slide makes the text jump at its end. If the hold ends
    before the keyboard arrives (it turns back), the waiting `rs` still goes out after a new quiet.
    The surface layer does not scale its drawing to animated bounds (`contentMode = .topLeft`): the text
    stands at its final size and place, and a strip the drawing does not cover shows the layer background in the
    terminal's theme colour. SwiftTerm's own layout runs without animation, so the caret jumps to its row instead of
    sliding across the text (`SwiftTermSurfaceKeyboardAnimationTests`, `TerminalKeyboardSlideTests`,
    `TerminalKeyboardSlideScreenTests`).
  - **First screen:** the first screen of every fresh socket collects bytes for 80 ms from the first byte
    (`firstScreenWindow`), then a `reset` and all `feed` calls in one pass, so SwiftTerm paints them in one frame and
    the server's full frame joins the program's redraw after SIGWINCH. A retry, suspend, disconnect or error discards
    the window, `exit` flushes it, and typing during the window goes out at once.
  - **Opening trace** (`TerminalOpenTrace`): the first screen of a fresh attempt leaves one `client.log` line with the
    `terminal:` prefix and the time to the first screen split into `POST`, socket, first bytes and the window. Numbers
    and fixed words only, a sub-budget of 6 per hour (`TerminalOpenTraceBudget`) within the app's 20 per hour; a
    screen from parking writes its own line with the parked time.
  - **Return trace** (`TerminalReturnTrace`): from `UIScene.willDeactivateNotification` (handled at once on the main
    thread) the screen notes every grid change and every layout the surface skipped, each with the scene state at
    that layout: `a` active, `n` inactive in the foreground, `t` background. Only a return from the background
    writes lines; deactivation and activation without the background drop what was noted. From the scene's
    activation it samples the layout every 50 ms and on every grid change for 3 s, then writes up to three
    `terminal:` lines. The first holds the background section (`n134×26` for a grid, `n~410pt` for a skipped
    layout with the height of the surface view; repeats in a row merge, at most 6, the rest as `+N`), the first
    screen of the new socket and the byte chunks after it (closer than 100 ms merged, at most 6). One or two layout
    lines follow with the samples in order. A sample holds the surface container height, `x` and `y` of its top left
    corner in window coordinates, the grid, `p` (`contentOffset.y`) and `w` (`adjustedContentInset.bottom`) of the
    surface view, `k` (keyboard layout guide above the bottom of the screen view) and focus. Equal samples merge;
    the first sample of a line lists every field, the next ones only the fields that changed. All times are ms from
    activation. `RarogStore.trace` keeps 200 characters, so every line stays within 200: the first line drops byte
    chunks from the end, then elements of the background section, and the last layout line drops samples (also
    those beyond 12); what is dropped becomes a trailing `+N` count. Read-only, numbers only, a
    sub-budget of 4 returns per hour (`TerminalReturnTraceBudget`, one check per return). A parked, shut down or demo
    screen, or one without a window, collects nothing; a new background or shutdown inside the window drops it
    without a line.
  - **Key bar** (`TerminalKeyBar`, `TerminalArrowPad`): only without a hardware keyboard (`TerminalKeyboard.isConnected`
    over `GCKeyboard.coalesced`; in Debug `RAROG_UI_TEST_NO_HW_KEYBOARD=1` fakes its absence and
    `RAROG_UI_TEST_HW_KEYBOARD=1` its presence, because the simulator reports a hardware keyboard inconsistently).
    Ten keys in a fixed order (`TerminalBarKey`): Esc, Tab, Ctrl, Cmd, Copy, Paste, Enter (CR, through the same
    path as Esc and Tab, so an armed Cmd makes it Meta+Enter and Ctrl leaves it as it is), the arrow pad, Keyboard,
    Select Output. Each key is a target of at least 44 pt. At `TerminalKeyBarMetrics.minimumWidth(keys:)` or wider the
    keys share
    the bar's width and the row does not scroll; below it (for example an iPhone 375, 393 or 402 pt wide in
    portrait) they keep 44 pt and the row scrolls sideways without an indicator. A drag that starts on the pad sends
    arrows and never scrolls the row; a drag that starts on another key may scroll it.
  - **Keyboard button** (`TerminalKeyboardControl`, `TerminalScreenViewController.toggleKeyboard`): hides the on-screen
    keyboard and brings it back; the terminal stays connected and the bar's keys still send. It names what it does and
    is filled blue while the keyboard shows, like Keyboard in the session's floating row. It is a key right of the
    arrow pad; where the window has a vertical bar (the strip of a folded foldable) it stands there instead and the
    key leaves the row: on the terminal screen as `HeaderStripItems`' item, in the Cmd+F/Cmd+G window as
    `TerminalPopupController.keyboardItem`. With a hardware keyboard there is no button.
  - **Hardware keys** (`TerminalSurfaceContainer`, map `TerminalKeyMap`): Cmd+. = Esc, Cmd+←/→ = Home/End in SS3,
    Cmd+↑/↓ = PageUp/PageDown, Cmd+letter = Meta except the app's letters (`TerminalKeyMap.appLetters`; Cmd+K
    opens the session search and Cmd+S does nothing, so the shell gets Meta-K and Meta-S only from the bar's "Cmd"
    pill, and the screen clears with Ctrl+L or `clear`), Cmd+Y = Select Output, Cmd+X = the terminal's "×" (the first
    press arms, the second within 5 s closes the shell; off in the Cmd+F/Cmd+G window through `closesByKey`).
  - **Arrow repeat** (`TerminalKeyRepeat`): the surface, not SwiftTerm, repeats hardware arrows: the first at once,
    then every 33 ms after 300 ms, bytes 1:1 with SwiftTerm's non-kitty path (`TerminalKeyMap.arrowBytes`). The series
    stops on the release of THAT arrow (`TerminalSurface.hardwareKeysEnded`), a new key, focus loss, leaving the window
    or a keyboard disconnect; the fallbacks are `GCKeyboard` and a 20 s cap. A fallback in the `client.log` trace
    means the release did NOT reach the container.
  - **Selection** has two paths. TOUCH: SwiftTerm's taps ×1/×2/×3 and long press with its menu. POINTER (trackpad,
    mouse): the surface's own recognizer (`pointerSelection`, `TerminalClickCounter`) works as on a Mac: a click clears
    and sets focus, a drag selects by cells, ×2 by words, ×3 by rows, no menu on release. Two fingers scroll and clear
    the selection. The selection covers the visible screen; longer text comes from History.
  - **Copy:** every path (Cmd+C, Copy in the selection menu, the key bar and "⋯") ends in
    `TerminalScreenViewController.handleCopy`: it copies the selection or the visible screen, removes the selection
    (`TerminalSurface.clearSelection`) and reports "Copied to the Clipboard." as an app toast in the confirmation style
    (`onCopied`, wired by the tab and the Cmd+F/Cmd+G window to `ToastCenter.confirmation`). An empty screen still
    reports in the status line, and so does a screen whose host has no toast center.
  - **Status line** (`TerminalStatus`) states each state in a sentence and offers Restart or Try Again only by gesture;
    every `err` is the server's sentence. Paste from the bar and from the "⋯" menu reads the clipboard in code
    (`handlePasteCommand`), so iOS may ask. The bar's Paste is a plain key, not a system `UIPasteControl`: on the
    phone that control could stop drawing and taking taps until the app restarted, in new terminals too.
  - **Font** (`TerminalFontSize`): Menlo 13 pt on the iPad and 11 pt on the phone, with the Symbols Nerd Font Mono
    cascade (see "External dependencies"), at the system's text size. The app's text size moves it like body text:
    points = 13 or 11 × body(effective category) / body(system's category), rounded to a whole point
    (`TerminalFontSize+TextScale`, both categories passed as traits), so with no step stored, or the system at an
    accessibility size, it stays 13 and 11 pt; neighbouring steps may round to the same point. A step reaches the
    living surface on the next turn of the main actor (`SwiftTermSurface+TextScale`, Observation of `TextScale`):
    the four Menlo fonts change and the next layout changes the grid like a rotation, one `onResize` and `rs`, without
    a new connection or a reset of the terminal's modes; a parked surface resizes when it returns. The history sheet
    keeps its own scaling (`UIFontMetrics` of body text). Tests: `RarogTerminalTests/TerminalFontScaleTests`.
    Content stands 8 pt from the sides (`sideInset`) as the SwiftTerm view's frame, not a content inset, so columns
    and selection points hit the same cells (`TerminalScreenInsetTests`). In the Cmd+F/G window the screen stands
    16 pt below the bar (`WindowLayout.terminalTopInset`), and `TerminalEdgeFill` paints the gaps on every side, the
    one under the bar included, with the color of the outermost cells (`TerminalEdgeReader`, `TerminalEdges.top`).
- **Harness notices:** a message with a `notice` field is one `harnessNotice` row in the system voice, without the raw
  entry. The wire `role` stays `user`; the effective role comes from `TranscriptMessage.effectiveRole` and
  `isHumanPrompt` (RarogCore, `EffectiveRole.swift`), and anyone looking for human messages asks there.
  `UICopy.harnessNotice` composes the sentence from server facts (kind, result, name, exit code). A missing result
  says the result is unknown, not success; the `waiting` result gives a waiting subagent a calm sentence.
- **Prompt blocked by a hook:** a `system` message with a `promptBlocked` field is a `.promptBlocked` row (`m<seq>.b`,
  `Model/PromptBlockedRows`, `Rows/PromptBlockedRowView`): a `wait` triangle, a fixed title, the hook's reason and an
  optional quote of the prompt; over 8 lines it folds like a long prompt. The Restart and Send button stands only
  under the notice whose `seq` matches `SessionSummary.promptBlocked`; one tap, no arming (the server checks the
  gates). A refusal stands as the server's sentence under the button, and the button stays; the screen keeps the
  outcome by the block `id` (`TranscriptUIState.promptBlocked`). Tests: `PromptBlockedRowTests`,
  `PromptBlockedUITests`.
- **Images in messages:** a `media` row: consecutive `image` blocks as one gallery, message attachments as one row
  under the content (`m<seq>.a`). A tile keeps the image's aspect ratio (`ThumbnailGeometry.tileSize`): 96 pt high,
  up to 256 pt wide, down to 48 pt high for wide images, and cropped (never with empty bands) outside 16:3…1:2. The
  skeleton and the "Photo" tile (a 404) are 96 pt, so loading changes the row height only for wide images. A tile has
  the identity of its content key (`.id(key)`), so a reused cell never shows an old image. ImageIO decodes off the
  main actor; decoded thumbnails stay in memory until the end of the login (`cacheKey(sessionId:)`). A tap opens
  QuickLook alone, full screen (`PreviewPresentation`, `RarogQuickLookController`): its own close button, which
  VoiceOver reads, and its own keys. Esc closes an image or a PDF and leaves a text file open, as in the Files app.
  A photo opens on black without bars; a tap shows them. An Esc that comes back to the app closes the preview too.
  A file preview from the panel's Files tree stands the same way
  (`Views/Inspector/FilePreviewPresenter`; the inspector entry of `native/Rarog/docs/file-layout.md`). On a Mac the
  system shows the macOS Quick Look panel in a window of its own; the controller then stands in an invisible
  navigation controller over the app (`ImagePreviewNavigation`, `.overFullScreen`, alpha 0), and closing the panel
  closes both.
- **Outbox entry attachments (`Model/PendingMedia`, `Rows/PendingMediaRowView`):** the `attachments` row (`a<entry>`)
  has the layout of the echo's image row, so nothing jumps on confirmation. An image in transit has a dark overlay
  with a thin white ring (`PendingIndicator`): a spinning arc while preparing, a ring filling with the byte fraction
  while uploading, and a fade at the 202. Not confirmed and a refusal put a warning triangle in place of the ring; a
  file chip has the same ring in place of its icon. VoiceOver hears the name and the state with a percentage. The
  echo takes over the decoded image in the render in which the entry settled (`EchoThumbnailHandoff`), only when the
  message is still the entry's echo.
- **Google Vertex mark** (`VertexMark` in RarogCore, from `SessionSummary.vertex` and `vertexProcess`): the tag on the
  session row, the outline and the label of the message field (`ComposerView+Vertex`) and, for `.notRunning`, the
  block `SendBlock.vertexNotRunning` with the warning card over the closed field (`VertexWarningCard`). A field the
  server did not send gives no mark, and an unknown `vertexProcess` no warning. A decision, a state card and Stop go
  before the block. The card's button (`VertexCardModel`, `RarogStore.resumeThroughVertex`) restarts a live session and
  resumes a finished one; the server keeps both on Vertex, and the draft stays in the field. It is off without the
  capability to start through Vertex. A finished session shows its state card in place of the field and of this card;
  Resume there goes to the same route. Look: `docs/design.md`, "Composer". Tests: `VertexMarkTests` and
  `StoreVertexTests` (RarogCore), `VertexMarkModelTests` and `VertexCardModelTests` (RarogUI), `VertexMarkViewTests`
  (`RarogUIKitTests`; PNGs of the field and the list with `TEST_RUNNER_RAROG_CARD_SNAPSHOT_DIR=<dir>`).
- **Message field** (`ComposerView`) stands on `view.keyboardLayoutGuide`: above a raised keyboard (also a floating
  one) the foot ends at its top.
  - **Shortcut bar pill:** with a hardware keyboard iPadOS reports the shortcut bar pill as a guide across the whole
    window, so the height decides: a guide lower than 150 pt (`FootRest.shortcutBarMaxHeight`) lets the foot go under
    it, to rest. A `client.log` trace (up to six lines per process) gives the guide's size and the field's gap.
  - **At rest** the field card (or the dock or the state card in its place) ends `ListFooterMetrics.bottomGap` from
    the bottom of the screen; the list footer bar's text ends 1 pt above it (the gap minus `contentDrop` 3 pt plus
    the 4 pt padding), so on the iPad both meet one line:
    `FootRest.gap` (`safeBottom > 0 ? max(12, safeBottom − 16) : 8`) with a 14 pt floor. The 10 pt band under the
    card (`ComposerView.bottomInset`) is part of that distance and the air over a raised keyboard. `SessionScreen`
    and the detail background ignore all safe area regions; with the container's safe area alone SwiftUI would count the
    shortcut bar pill as a separate region and the field would stand 33 pt above the edge. A source guard
    (`FootRestTests`) checks both modifiers, because the simulator shows neither the pill nor the keyboard.
  - **Keys and editing:** Enter on a hardware keyboard sends, Shift+Enter and Cmd+Enter break the line, and during
    IME composition Enter belongs to the editor. The field clears after Send by an edit
    (`ComposerTextView.replace(all:)`), so Cmd+Z gives the sent text back. The shortcut bar gets no groups from the
    field (`ComposerShortcutsBarTests`). A refusal puts the text back into the field.
  - **Keyboard on demand** (`ComposerView+Keyboard`, `SessionViewController+KeyboardOnDemand`): under the
    dictation-first rule (`DictationFirstPolicy`: a phone without a hardware keyboard and without VoiceOver) the
    field's input view is an empty view, so a tap gives the field focus, a caret, the selection handles and the edit
    menu with no keyboard. Keyboard in the floating row asks for the
    system keyboard (`inputView = nil` and `reloadInputViews()`, with the system's show animation) and, pressed again,
    swaps the empty view back; the field keeps its focus and caret both ways. The request lasts one focus: when the
    field loses focus the empty view comes back, so focus from code never raises the keyboard. "Keyboard shown" comes
    only from the screen's keyboard layout guide reaching into the view (`keyboardCoversScreen`), never from the input
    view, since a sheet lowers the keyboard while the field keeps `inputView == nil`; the floating row
    reads it. What the keyboard does:
    - Send: stays as it was, the field keeps its focus;
    - a queue take-back, a card's keys: focus from code, no keyboard;
    - another session (through the list or a tab): the new screen starts without focus and without the keyboard;
    - the background and back: the system brings back what was shown;
    - the right panel as a drawer: the drawer takes the keys, so the field loses focus and gets it back without the
      keyboard;
    - the list as a drawer: the drawer takes the keys, so the field loses focus and gets it back without the
      keyboard.
    A hardware keyboard connected or VoiceOver turned on ends the rule at once, also with the field focused: the
    field gets the system keyboard back, the floating row goes, and the control row's keyboard button (only with
    focus) hides the keyboard by taking the focus away, as on the iPad. Tests: `ComposerKeyboardOnDemandTests`,
    `KeyboardOnDemandUITests`, the drawers' give-back in `MainSplitViewTests`; the finger on a device (caret, handles,
    edit menu, no flash of the keyboard on the first tap) is checked on the device only.
  - **Floating row** (`ComposerFloatingRow`, `ComposerView+FloatingRow`): while keyboard on demand holds and the
    field takes text (with or without focus, the keyboard down or up), five buttons stand over the card's trailing
    corner: Search, Paste, Delete, Enter and Keyboard. Each is the same app button: a 32 pt filled circle in the field's control
    look (the paperclip's and the microphone's fill and ink, `RoundIconLook` on the card's ground) centred in a 44 pt
    touch target, with glyphs smaller than the control row's (13 pt against 15 pt, Keyboard 11 pt against 12 pt), so the
    glyph sits inside the smaller circle with the same air as the paperclip. The circles stand the control row's gap apart
    (`ControlMetrics.Icon.fieldSpacing`, 6 pt) and 8 pt above the card; the 44 pt targets overlap by 6 pt and the
    button on the right takes a touch in the overlap. The row is
    part of the field's height, so it rides the keyboard with the foot and the transcript's inset, the jump-to-bottom
    circle and a toast stand over it; the control row then has no keyboard button. Beside the buttons the row's band
    passes a touch to the transcript under it (`ComposerView.passesTouch(at:with:)`, read also by `SessionFootStack`),
    except over the status pill.
  - **Status pill** (`ComposerStatusPill`, `ComposerView+StatusPill`, rules in `Model/ActivityBand.place` and
    `Model/ActivityBand.layout`): while the floating row shows, the field's status line (the activity row, the
    recording's row or the conversation's row, one at a time as in the band) stands in a capsule at the row's leading
    side instead of the card's first line, so the card has no band. The capsule is 32 pt high like the circles, on
    their height, in their fill (`RoundIconLook` at rest on the card's ground, opaque over the transcript), with a
    44 pt touch band. Its leading edge stands as far from the card's edge as the last circle from the other edge; it
    hugs its line and stops 6 pt before the first visible circle (Search may be hidden, and with the command
    suggestions only Keyboard stays). The line keeps its texts, fonts, truncation (the detail first, then the label,
    never the clock or the time left) and VoiceOver behaviour, with 10 pt sides in the capsule
    (`FieldStatusFit.pill`). The line never squeezes the buttons: its pin to the pill gives way under their 44 pt
    widths and the pill clips what overflows. The narrow pill's room (from its leading edge to 6 pt before the first
    visible circle) reaches the activity row (`measureStatusPillRoom`, `FieldStatusLine.limit`), where the label comes
    first: the workflow bar shows only beside the whole label, narrowed from 12 pt down to 4 pt per segment if needed,
    and hides otherwise. In the narrow and the widened pill alike the detail shows only whole or at least 48 pt wide
    after the label and the bar. A part that hides takes its gap along, so a cut label runs up to the gap before the
    clock (`Model/WorkflowBarFit`). The widened pill always shows the bar. On the
    pill's fill the texts that were `muted2` in the card (the detail, the clock) and the conversation's sentence take
    `muted`, which holds 4.5:1 in both themes; the conversation's and the recording's dot alone carries the tone. The
    pill shows only while its line has content: the working line, a transient status, a recording, a conversation;
    nothing is reserved through a turn, since the pill moves nothing. A tap widens it over the whole row, to the mirror
    of its leading edge, and the buttons take no touch under it; it narrows after 4 s, on a second tap, and when another
    row takes it or the line goes (`Model/StatusPillExpansion`). The narrowing timer runs only in a window: off screen
    the model keeps the hold's end and the return arms it. The move takes 0.2 s and the pill fades in and out over
    0.15 s, neither with Reduce Motion. While it narrows or fades, the pill as drawn on screen (its presentation layer)
    still covers the buttons under it, so they take no touch until the move ends, also when a tap interrupts it. When
    the row hides (a hardware keyboard, a field that takes no text) the line goes back to the card's band, and back to
    the pill when the row returns.
    Paste (the terminal key bar's Paste symbol, `TerminalBarKey.paste.symbol`) is a plain button, not the system
    paste control: a tap reads the pasteboard's items in code (`ComposerFloatingRow.pasteboardItems`), so iOS may ask "Allow Paste" for content from another app unless
    Settings → Rarog → Paste from Other Apps says Allow. It reads only when the field takes text and is not dimmed on
    an empty pasteboard; an empty paste does nothing. Search (SF Symbol `magnifyingglass`, VoiceOver "Search Sessions"
    like the list's magnifier) opens the session search over every project through the session screen
    (`SessionViewController+SessionSearch`, `SessionSearchHost.openGlobal`); it never gives the field focus and leaves
    the draft alone. With the system keyboard up the search field takes the focus and the keyboard stays; with it down
    the window's receiver takes it, so the list has the whole height and a tap on the search field starts typing. A
    close without a jump gives the field its focus back, and a keyboard the field showed on request comes back with
    it (`SessionSearchKeyboardLender`), though losing the focus ends a request elsewhere. The items go the field's
    paste way
    (`ComposerTextView.pasteItems(_:)`): attachments to the strip, text before an address, at the caret as it stands
    when the item has loaded; an item that fails to load (a denied paste) changes nothing. This path adds no smart
    space around the pasted text, unlike the edit menu's Paste. On the iOS 27.2 simulator the read of content another
    app put on the pasteboard fails with no prompt ("Operation not authorized"); content the app copied itself pastes.
    Delete removes what Backspace would (the selection, else the character before the caret, a whole emoji or flag)
    through the text view's `deleteBackward()`, reported to the delegate first, so undo takes it back and dictation at
    the cursor sees an edit at the caret; held, it repeats after 0.5 s every 0.1 s and stops when the finger lifts or
    leaves, the row hides, the screen goes away or the app leaves the foreground; VoiceOver's activation deletes once.
    Enter (SF Symbol `return`) inserts a line break at the caret, in place of a selection, through the field's own
    edit path (`ComposerTextView.insertFromCode`); it never sends (the hardware Return's send is a key command, and
    Send has its own button). Keyboard shows and hides the system keyboard (filled blue while it shows). Paste, Delete
    and Enter on a field without focus give it focus first (no keyboard) and act at its caret. While the command
    suggestions show, Search, Paste, Delete and Enter hide, Keyboard stays, and the list stands over the row. Tests:
    `ComposerFloatingRowTests`, `SessionSearchPromptEdgeTests` (the keyboard after a close),
    `ComposerFloatingRowUITests`, and the dictation case in `ComposerDictationTests`; the
    "Allow Paste" prompt and a paste from another app, and the feel of the held Delete, are checked on the device
    only.
  - **Command text traits:** text starting with `/` goes without autocorrection, capitalization, spell checking and
    smart punctuation (`Session/ComposerTextTraits`), because iOS turns `--force` into `—force`; only a change of the
    set reloads a raised keyboard. The core gives the "this is a command" rule (`SlashCommandText`).
  - **Slash command suggestions** (`Session/CommandSuggestions`, `CommandSuggestionsView`): a token from `/` to the end
    of the field opens the session's command list above the field card while the field has focus. The filter is a
    case-insensitive name prefix; a row shows `/name`, the argument hint and the description, 1 to 6 rows of 44 pt.
    The list floats over the transcript without moving the layout. A tap puts `/name ` in place of the token as a
    keyboard edit (with undo). With a hardware keyboard ↑/↓, Tab and the first Return pick a command (a second Return
    sends); Esc with the list open only closes it (`EscapeInterruptRule.suggestionsOpen`). Tests:
    `CommandSuggestionsTests`, `CommandSuggestionsKeysTests`, `CommandSuggestionsUITests`.
  - **Room for the field:** the field grows with its text to 8 lines and to the room the foot has, from its bottom
    (on the keyboard or at rest) up to 8 pt under the header (`SessionViewController.placeFieldCeiling`,
    `ComposerView.fieldCeiling`); past that the text scrolls inside the field, so the control row never ends under
    the keyboard. The suggestions list's floor under the header (`ComposerView.suggestionsFloor`) holds only while
    the list shows. Test: `CommandSuggestionsKeysTests`.
  - **Queue take-back** (`+QueueTakeBack`, `RarogStore.takeBackQueue`, `docs/dialogs.md`, "Taking the queue back"):
    while the session has a queued bubble or keeps a take-back without an answer (`AppState.canTakeBackQueue`), ↑ on
    an empty field without an open suggestion list, a tap on a queued bubble (`MessageContentView+TakeBack`: anywhere
    on the bubble except "Show all" and a code block's copy icon) and the bubble's VoiceOver action take the whole
    queue back. While a take-back is kept, a Not confirmed bubble has the same tap and action
    (`TranscriptRow.pending`, `replaysTakeBack`), so the replay stays reachable after 15 s of idle; a reconnect does
    not replay by itself. The texts stand one per line in queue order before the field's text (`QueueTakeBackField`);
    the cursor goes to the end of the field after ↑ and to the end of the tapped bubble's text after a tap. Where the
    texts go is decided at answer time, by whose live field writes the session's draft next: the latest screen of the
    session in a window (screens register in `ComposerDrafts`; also a screen opened after the gesture), or else the
    latest one still alive out of the window, which keeps its field when it comes back. That screen first takes a
    failed send's text that waits for it into the field (`takeWaitingDraft`, as under `SendRecovery` below), then
    merges the taken texts once before the field's text and writes the field to the draft; only with no screen
    of the session alive do they go on top of the stored draft (`ComposerDrafts.saveTaken`).
    The store removes the bubbles of the returned `clientMessageId`s and frees the id only after the disk confirmed
    the write (`persistDraftConfirmed`); a refused write keeps the bubbles and the id, takes the taken texts out of the
    field again unless it changed meanwhile (a failed send's text it took stays), and says so under the field
    (`composer.takeBackNotSaved`). A prompt without
    `clientMessageId` (typed at the Mac, or a message pasted onto a draft at the desk) only adds its text, so the
    bubble of such a message stays until Not confirmed. A refusal leaves the bubbles and puts the server's sentence
    under the field, a 404 the server update, `incomplete` a note that part of the queue stayed in the terminal. A
    second gesture during the request sends nothing; a request without a definitive answer keeps its `operationId`
    for the automatic retry and the next gesture. Esc still interrupts the turn.
    The gesture shows at once, because the server answers only after a second or more: the store starts the
    take-back synchronously (`RarogStore.startTakeBack`, then `finishTakeBack` in a task), the screen renders in the
    same turn (`renderNow`) and gives one light haptic tap (`queueTakeBackFeedback`); an ignored gesture (one in
    flight) gives neither. Until the answer every queued bubble of the session is taking back
    (`TranscriptRow.pending`, `takingBack`): dimmed further than a queued bubble (`MessageContentView.alpha`; the
    shimmer fades with the bubble, its band and timing unchanged), with the muted status row "Taking back…" under it
    (`PendingStatus.takingBack`, no buttons) and the same state in its VoiceOver label
    (`transcript.takingBackRolePrefix`). The answer ends it: taken bubbles leave, after a refusal or an unsaved draft
    the bubbles look as before and the sentence stands under the field. A Not confirmed bubble keeps its own status
    row during a replay.
    Tests: `StoreQueueTakeBackTests`, `QueueTakeBackFieldTests`, `TranscriptRowsTests`, `QueueTakeBackUIKitTests`.
  - **App commands** (`docs/slash-commands.md`, "App commands"): `AppCommand.all` (`Session/AppCommands`: `/model`,
    `/effort`, and `/usage` with the aliases `/cost`, `/stats`). The whole field text is an app command when it is `/`
    and a name or alias from the list, followed by the end or whitespace; `/modelx` goes the usual way. Send handles it
    at the start of `send()` (`+AppCommands`): no request, outbox or echo. `/model` and `/effort` open the model
    pill's popover (`ModelSheetRequests`); a blocked popover or a session without a pill gives a sentence and the text
    stays. `/usage` opens the Usage sheet (`+UsageSheet`, `Views/Usage/UsageSheet`), which reads `GET
    /api/usage/details` once per opening. In the suggestion list app commands stand between the server's commands with
    a note (`AppCommand.merged`). Tests: `AppCommandsTests`, `UsageSheetModelTests`, `UsageUITests`.
  - **Model and Effort sheet** (`Views/Header/ModelSheet`, rules in `ModelSheetModel` and `ModelDraft`): three rows
    with the field name above. Model: a row of chips (`Views/Common/RecentChip`, the recent project chip of New
    Session) with the positions of `ModelSheetModel.options`. Effort: chips of the chosen model's levels
    (`ModelSheetModel.efforts`) in the same kind of row; a model without levels shows a sentence in its place
    (`header.effortNone`). Ultracode, only for a model with `ModelChoice.ultracode`: a system segmented control
    Yes / No; without proof on the card no segment is selected, and No sends an explicit `false`. A chip row that
    does not fit the sheet's width (large text) flows into further lines (`FlowLayout` in `Views/Header/HeaderLayouts`,
    rule in `Model/ChipFlow`), so every chip stays whole; a row that fits stands in one line. A tap only chooses; Apply,
    18 pt under the last row, sends the difference (`ModelSheetModel.patch`). A Google Vertex conversation
    (`SessionSummary.vertexKeepsModel`) keeps its model: the Model chips are dimmed and disabled with the sentence
    `header.modelVertexLocked` under them, and `ModelDraft.keepingModel(_:)` drops a model chosen before the session
    was known to be from Vertex; Effort and Ultracode still change. On a phone the sheet is as tall as its
    content (`popoverSheetChrome(title:fitsContent:)` leaves the detent to the sheet). The content stands 20 pt
    (`PopoverLayout.contentInset`) from every edge of the iPad popover, also from the one toward the pill ("Popover
    content inset"). In the phone sheet the 20 pt count from the title bar at the top and from the home indicator under Apply.
    The sheet that sent Apply keeps
    its form with the spinner until the reply (`AppState.modelSheetReason(for:ownRequest:)`), closes on 202 and shows
    the server's sentence on a refusal. Tests: `SessionPillsTests`, `ChipFlowTests`,
    `HeaderUITests.testModelSheetApply`, `HeaderUITests.testModelWindowInsetIsEven`.
  - **Model pill in flight** (`ModelPill` in `Session/ComposerPills`, `ModelPillModel.make(_:choices:target:)`): Apply
    in the model popover records the sent body as the session's change in flight (`SessionControlsState.modelChanges`,
    before the request). Until the list shows every sent value, or 20 s pass (`SessionControlTiming.modelChangeWait`),
    the pill shows the target set over the session's values in the quiet tone (`muted2`) with a mini spinner, and
    VoiceOver hears "…, switching…". The core ends the change on the first list frame that shows every non-empty
    target value, compared exactly (`ultracode: false` needs `false` on the card), and does not bring it back when the
    next frames report the engine's model id. A refusal or the deadline removes only its own attempt. While a change
    is in flight a second Apply sends nothing (`.inFlight`), and a tap on the pill or `/model` and `/effort` open the
    popover with the in-flight sentence and no Apply (`modelChangeReason`); the command text stays in the field.
    Tests: `ReducerSessionTests`, `StoreSessionTests`, `SessionPillsTests`.
  - **Look:** the placeholder starts where typed text starts (`ComposerLayoutTests`). The field card is glass
    (`Views/Common/GlassSurfaceView`, the material of `glassCard`, `docs/design.md`, "Glass") with a `border` line,
    radius 26 pt (`ComposerView.cardRadius`), 16 pt from the column's sides on the iPad and 8 pt on the phone
    (`ComposerView.cardSide(idiom:)`, the view's own margins following the idiom trait; a decision card in the
    transcript stands at the same side; in Relaxed spacing the card stands at the transcript's margin,
    `placeFootSides()`, "Transcript spacing"), the
    `callout` font. Its first line is the activity row in a band (`activitySlot`) open from the start of a turn to
    its end and closed while idle (always closed while the floating row shows: the line then stands in the row's
    status pill), unless a voice conversation or a recording of the field runs: then its status row
    (`VoiceAgentStatusRow`, `DictationBandRow`, `ComposerView.installTopLine`) holds the band and hides the activity
    row, the conversation before the recording (`Model/ActivityBand.line`, `SessionViewController.placeActivityRow`;
    the recording's notices stay under the field in `VoiceStatusView`) (`Model/ActivityBand`,
    `SessionViewController.placeActivityBand`: the card grows
    upwards over 0.2 s, none with Reduce Motion), with a 1 pt `border` rule under it in the same band
    (`ComposerView.activityRule`, so a closed band clips it); its last line the message line (`composer.hint`), which
    wraps and grows the card upwards. A disabled field dims its content to 0.7, not the card (alpha on a glass
    ancestor breaks the effect), and swaps the edge line for a dashed outline. The
    paperclip is a 32 pt filled circle; the voice agent button, the microphone (`RingButton.plated`, a `text2` icon at
    rest), and Send (`SendButton`, amber when filled) stand side by side, all 40 pt with a 44 pt target, 6 pt apart
    like the left-hand controls. Untoned circles take `RoundIconLook` on the `.field` ground (`RingButton.restyle`);
    the model and mode pills are `PillLabel` `.ctl(.field)`, and the model pill takes the open look (`open:`, the
    selected fill and rim) while its sheet stands. The row owns the pills' width: their hosting controller
    (`ComposerPillsHost`) sits in a slot (`ComposerPillsSlot`, `Session/SessionViewController+Controls`) whose
    intrinsic width is the content's widest form, with a floor just below required at the narrowest form, so the row
    squeezes the pills down to it but never further. The slot measures both again on every SwiftUI layout of the
    pills, so a new label reaches the row and a row that narrowed for a moment (a fold, a rotation, a panel opening)
    gives the pills their full width back. The model pill steps down a ladder by the width the row offers, not by
    size class (`ModelPillModel.ladder(modeShown:)`, drawn by `PillLadder` in `Session/ComposerPills`): the full text
    (`Opus 5.5 · high`, with ultracode when on), the model without effort (`Opus 5.5`), the family (`Opus`), and
    last the model pill steps aside so the mode pill stands alone; a session without a mode ends the ladder at the
    family, so the row never stands empty. The mode pill never shortens. Each form keeps its full text, so a pill is
    never cut or drawn as an empty capsule; VoiceOver and the large content viewer always get the full label. Rules:
    `docs/design-controls.md`, "Message field". Tests: `ComposerCardTests`, `ComposerRowHoverTests`,
    `ComposerLayoutTests`, `ModelPillLadderTests`, `ModelPillCompactTests`.
  - **Activity row placement** (`+FootActivity`): one `ActivityRowView`, reparented. With the field shown it is the
    field card's first line, except while the field's floating row shows (a phone under the dictation-first rule, the
    field taking text): then it stands in the row's status pill and the card has no band ("Status pill" under the
    message field). With the field hidden (a decision, the state card, the grace period) it stands in the
    narrow glass card (`FootActivityCard`), which shows its glass only while the row has content. The row's clock,
    glyph tick and VoiceOver sentences run only while it is on screen (`ActivityRowView.isOnScreen`,
    `visibilityChanged()`; `ActivityRowViewTests`).
  - **Activity row line** (`Session/ActivityRowView`, model `Model/ActivityRowLine`): one quiet line of a
    glyph (SF Symbols, 16 pt box), the label (`footnote` medium, `prose`), the detail (`footnote`, `muted2`, monospaced
    only for read, search, edit and run tools), the delegation segments (2 pt high, 12 pt wide, one per plan phase)
    and the turn clock in a fixed field at the trailing edge (`muted2`, digits of one width); in the status pill the
    detail and the clock are `muted`. The detail truncates first, then the label; the clock never, also at the largest
    text size. In a card the segments never narrow; in the narrow status pill they narrow and hide as that bullet
    says. The label is the tool's own description, else the action
    of a known tool, a readable MCP name (`mcp__server__tool` → "Server tool") or the raw name; "Thinking" while no
    tool runs, "Quiet for 2m" after 90 s of silence, the delegation sentence; the detail is the summary
    (the file name for a read or an edit), "still running · 3m" after 60 s of one tool, "last update 42s ago" on a
    broken stream. The glyph is green (`run`) only in a turn on a live stream; quiet, offline and interrupt are
    `muted2`; the row uses no amber or red. Tool names choose the glyph and the typeface only in
    `Copy/ToolActivity` (the one exception of `SourceGuardTests`). Three time bases (`ActivityClocks` in RarogCore):
    the turn clock from `turnSince` (without it `stateSince`), standing on a broken stream; the tool time from the
    tool activity's start; the silence from the newer of the last message and the last activity.
  - **Hold and motion:** every render and clock tick passes the candidate line through `ActivityLineHold`: a line
    stays at least 0.7 s and a tool gives way to thinking only after 1.5 s of it; an empty line (end of turn, a
    decision), offline, interrupt and the agent start pass at once. The row repaints once more at the moment the hold
    returns (`wakeAt`), not at the next clock tick. Motion comes only from data: when the session's own stream
    brings an event in a turn (`AppState.turnEvents`) and the row is on screen, the glyph ticks once (scale 1 → 1.12
    → 1, opacity 0.5 → 1 → 0.75, its resting opacity, 450 ms ease-out); a new event restarts it, events seen while
    the row was hidden do not tick when it shows again, and Reduce Motion keeps the fade only. While the line says
    the agent works (`ActivityRowLine.isWorking`: thinking before the silence threshold, an open tool call, a
    delegation, on a live stream) and the row is on screen, the glyph breathes (`.breathe.plain`: scale only, full opacity) and a light
    band sweeps the label (`ShimmerLabel`: a gradient mask, text at 65 %, a 1.6 s sweep and a 0.8 s rest); waiting,
    silence, offline, agent start, interrupt and Reduce Motion stand still, decided again on every paint. A glyph
    change uses
    the `replace` symbol transition, a label change a 0.2 s cross-fade. VoiceOver hears the label, the detail and the turn time on
    a change of the line's content key (`contentKey`, without numbers), not on clock ticks. The list card line keeps
    `ActivityText.cardText`.
- **Store observation:** `withObservationTracking` in `SessionViewController` (one state change = one ordered render);
  SwiftUI views read `store.state` directly.
- **Color = state:** tokens from `docs/design.md` in `Theme/PaletteTokens.swift` (values, compile on macOS) and
  `Theme/Palette.swift` (UIKit colors). Amber means only "someone is waiting" (an agent waiting for an answer, the
  Mac waiting for a click in the macOS folder banner) and Send; Allow is filled green, Deny a red outline. The light
  `muted` is `#51515A`, because the dimmed transcript must stay above 7:1 and the neighboring `#52525B` has 6.93:1.
  `PaletteContrastTests` checks the thresholds. The only color outside the state vocabulary is syntax (`hl*`), only
  in code; every syntax color keeps at least 4.5:1 on its backgrounds. System buttons use an
  achromatic tint (`.tint` = `text`). The list column stands on `background`, not the system `.sidebar` background,
  on which `muted2` would drop to 4.228:1. An agent row's clock, the state word before it and its second line's
  leading words are text in the state's colour only for a session that needs a look (`SessionRowModel.lineInk`,
  `PaletteTokens.rowLineState`: waiting, failed, an unread result; the light waiting ink is the deeper amber of the
  project's window, because the light `wait` falls to 4.4:1 on the selection plate over the phone's list); work and
  calm states write `muted`, and so does the stage. A folded coordinator's state dots end the second line with bare
  counts, the counts of waiting and failed in their colour and bold; on one line they keep their width and only the
  text before them ends in an ellipsis. With Differentiate Without Color each count says its group in words. `idleInk` (`#606067` dark) stays a deliberate exception within
  2.5–4.5:1 on the list box, the phone's list, the side column and `background`.
- **Corner radii = one scale** (`Theme/Radius.swift`): `block` 12 pt for every standalone block (bubble, tool row,
  banners, the prompt bar, the list row selection, the command block on a card); `inner` 8 pt for an element inside a
  block (code block, form fields, thumbnails in the field); `focusRing` =
  `block + 3`; `ghost` 4 pt (skeletons, the key outlines of the session search); `tabSquare` 2.5 pt. The message field and the
  decision cards take `field` 26 pt and text buttons `button` 10 pt; the whole scale is in
  `docs/design-controls.md`, "Radii". Pills, round buttons, the live dialog card's keys and dots stay
  capsules. The curve is always continuous (`.block`, `.inner`, `.ghost` in SwiftUI, `CALayer.roundCorners(_:)` in
  UIKit). Blocks share one radius, because close radii side by side read as inconsistency. `CornerRadiusSourceTests`
  catches a radius outside the scale.
- **Popover glass** (`Views/Presentation/PopoverSurface`, `PopoverBlurView`): `popoverSurface()` puts
  `PopoverGlassFill` under the popover's content and clears the presentation background; `PopoverChrome` clears the
  system platform and, under a SwiftUI popover, hides it beside the content, where the system keeps its own blur
  whatever the platform's color says. A UIKit popover (prompts, Usage) calls `clearPopoverGround()` before it is
  presented and draws `popoverHostGlass()` in its root; the session search window, an overlay, takes
  `floatingGlassCard`. The blur is `systemUltraThinMaterial` set by a `UIViewPropertyAnimator` paused at
  `PaletteTokens.popoverGlassBlur` and, once the view is in a window, stopped where it stands, so the effect keeps
  that share and no animation stays running (a running one keeps the app from going idle for XCUITest); the view
  builds it again when the app becomes active, the theme changes or the view moves to another window. The glass is
  drawn in one place, so a popover stands on one layer: a footer row stands under the scrolling rows
  (`popoverFooter`), not over them. Values and contrast: `docs/design-controls.md`,
  "Popovers". Tests: `PopoverGlassTests`, `PopoverSurfaceSourceTests`, `PopoverGlassUITests`.
- **Popover content inset** (`Views/Presentation/PopoverLayout`): an iPad popover keeps a safe-area inset of its own
  on the edge toward its source (13 pt on iPadOS 27.2, which draws no arrow there), and its scroll view insets the
  content by it, so a full padding would stand 13 pt further from that edge than from the others. The content takes
  that inset off its padding (`PopoverLayout.contentPadding`, applied by `popoverContentPadding` with the insets read
  by `popoverSafeAreaReader` on the popover's outermost view); an inset above 20 pt (the keyboard) leaves the padding whole. On a
  side edge the content lays out inside the inset instead: the note popover beside the tree keeps 33 pt on its
  leading edge against 20 on the trailing one, the text and the Edit footer in line. Apart from that the model, git,
  note and Limits popovers keep 20 pt (`PopoverLayout.contentInset`) from every edge their content meets, and the
  background popover 16 pt over its header and 20 at the sides; the server update popover applies the same rule.
  A pinned footer row (Diff, Edit, Open in Inspector) stands flush with the bottom edge, under the scrolling rows
  (`popoverFooter`), so the content's bottom edge keeps its padding over it. A phone and the sheet of a narrowed
  iPad window keep the full padding. Tests: `PopoverLayoutTests`, `PopoverInsetUITests`,
  `HeaderUITests.testModelWindowInsetIsEven`.
- **Pointer hover without system glass** (`Views/Common/Hover`): `RarogHoverReader`, `.rarogHover(.ink(rest:))`,
  `.rarogHover(.fill)` and `RarogHoverTracker` for UIKit; values in `Theme/PaletteTokens+Hover` (`HoverTokens`). Each
  element has its own response (a row gets the selection fill at half opacity, icons go ink → `text`, pills get the
  `hoverStroke` line). `onHover` does not hear touch, so the pointer response never lights under a finger, and
  allowing still goes only by gesture. The one touch response on the list is separate: an agent row of the list
  alone (no screen open) shows the full selection plate while its UIKit cell is highlighted (`PlainListRow`,
  `ListCellFocusBridge`), a background change only, which waits for the list's touch delay and goes out when it
  scrolls. The simulator cannot produce pointer state, so UIKit tests set it directly. `RarogUI` has no system
  pointer effect (`.hoverEffect`); `HoverTokensTests` checks this.
- **Layer colors follow the theme:** a `CGColor` is resolved from the view's traits (`resolvedColor(with:)`, never a
  bare `.cgColor`) and computed again in `registerForTraitChanges`. When going to the background iOS takes app
  switcher snapshots in both themes, so the code block background is a view with a dynamic color (`CodeBlockBox`),
  and a text cell refreshes decoration colors in the foreground ONLY when the theme and font differ from its
  configuration (`SessionViewController+Look`), so returning to the same theme changes neither heights nor selection.
- **Accessibility:**
  - **One announcement channel:** every VoiceOver sentence goes through `Announcer.shared.say` (`Model/Announcer`),
    with iOS 17 priorities `urgent`, `normal` and `ambient`; the same sentence within 1 s is one announcement, and
    events carry an `eventID`. The gates are view values tested on macOS: `ActivitySpeechGate` (the activity row
    speaks at the first activity, on a kind change, otherwise at most every 20 s) and `DecisionCardSpeech` (a card
    born during the visit announces its header).
  - **State never by color alone:** a row dot has a state word in the row's VoiceOver sentence, and with
    Differentiate Without Color on screen too (the words of work and of a result come back before the clock;
    `SessionRowModel.lineTail`), a folded project header's line of state dots
    carries counts, words with Differentiate Without Color, and the groups in the header's value (its grey agent
    count only counts; the header's sentence names the most urgent state), a pinned project's pin
    glyph is hidden from VoiceOver, which hears "pinned" in the header's value, a tab a VoiceOver sentence
    and, with Differentiate Without Color, a glyph shape (`Model/StateGlyph`), the note glyph a VoiceOver value,
    usage thresholds use font weight (`UsageInk.weight`), and a risky permission has the word "risky" in the header.
  - **Dynamic Type:** `Fonts` go through `UIFontMetrics`. The list footer bar steps down (`ViewThatFits`): without the
    machine columns, then with the limit fields stacked, always so at accessibility sizes (the machine numbers are in
    the Usage sheet); project names wrap, the tab bar takes its height from the content. The field's
    pills grow up to xxxLarge (`PillLabel.barCeiling`), then the large content viewer. Text never uses `caption2`,
    which does not scale (guard `DynamicTypeSourceTests`). A UIKit font, or a size derived from one, takes the
    view's text size, never the system's (`preferredFont` and `UIFontMetrics` without traits give the system's):
    a label with `adjustsFontForContentSizeCategory`, `compatibleWith:` the view's traits, or SwiftUI's
    `dynamicTypeSize`. So a text size set on the scene reaches the card block ceilings, the dictation row's
    "Settings" title, the note reader (it renders again on a trait change) and the shortcut sheet's key caps, also
    on a view already on screen (`RarogUIKitTests/TextScaleOverrideTests`).
  - **Motion and transparency:** Reduce Motion keeps only the fade of the activity glyph's tick, stops the
    activity glyph's breath and label shimmer, the skeleton pulse and the tab bar slide; Reduce Transparency turns
    glass into a plain `surface` (`Palette.glassFallback`), a popover's glass into its tint drawn solid
    (`PopoverGlassFill`), and the list's header block and footer bar over rows into their glass color drawn solid (`Views/List/ListEdgeSurface`). The New Session footer is always opaque.
  - **Temporarily unavailable controls** stay tappable and muted: a tap gives the reason, and VoiceOver hears it in the
    hint. A hard `.disabled` stays only for actions in progress (guard in `HeaderModelTests`).
- **Decision card look:** the header is the shared `.eyebrow(...)` label (monospaced small caps, red for a risky
  permission, amber for permission, question and dialog); VoiceOver gets it as a plain sentence. The command block and
  screen excerpt are a `commandBlockFill` block, a step lighter than the card, with an inner line and the `block`
  corner (`commandBlock()`, `CommandBlockSurface`, text inset `CommandBlockSurface.inset`). Every card with
  `cardSurface()` (`CardSurface`) has the field's 26 pt corner, the solid `glassCardSolid` fill and the `border` edge.
  The permission card has no rule above its buttons (`CardFooterStyle.open`). Footer buttons are 36 pt
  `RoundedRectangle.button` rectangles with a 44 pt target (`FootButtonMetrics`, from `ControlMetrics.TextButton`);
  Deny is `OutlineButtonStyle.danger`; the main action of a presentation is `PrimaryButtonStyle`. `RarogUI` has no
  system `.bordered` styles (guard `PresentationSourceTests`). The escalating option is a two-line `GestureOnlyButton` on
  `ControlGround.field.rest` after Deny, in the same row when it fits, otherwise wrapped whole under Allow; without
  Deny it starts its own row (`cardFooterNewLine()`). Two lines: the bold start of the label and the rule's scope
  under it, with the home directory as `~`. Rules: `docs/design-controls.md`, "Decision cards". The split
  knows four label starts from the permission dialogs; another label stands whole (`AlwaysLabelParts`), and VoiceOver
  hears it verbatim.
- **Allowing only by gesture:** Allow, the escalating option, allowing a recognized dialog and Enter of the live
  dialog card are a `GestureOnlyButton`, not a `Button`, because a system button also fires on Space/Enter with focus
  (Full Keyboard Access). The default accessibility action allows only under VoiceOver and only without a hardware
  keyboard, because VO+Space arrives through the same action as a tap (`ApprovalGate`). Cost: VoiceOver with a
  keyboard, Voice Control and Switch Control allow by touch without VoiceOver or in the terminal.
- **Fold tap guard (`Model/FoldTapGuard`, `Views/FoldTapGuardScenes`):** on a foldable phone the finger that folds or
  unfolds the device can land on the screen, so the touch actions that send drop a tap while the hinge moves and for
  600 ms after the hinge moved, reached its rest or the window changed size. Guarded: the message field's
  Send/Stop button (`ComposerView.primaryTapped`), the decision buttons and live dialog keys of the session's
  permission and dialog cards (`cardTapped`), the Inbox's card decisions and live dialog keys
  (`InboxDecisionHost`) and the Inbox reply's ↑ (`InboxReplyHost.send`). Not guarded: Return and Esc from the
  keyboard, the voice agent, question cards and the Inbox's Merge. The hinge comes from `UIHingeInteraction` (iOS
  27.1) on each scene's first window and the size from the scene's geometry; a phone left half open takes taps once
  the hinge stops (an angle change under 2° is no movement), and the angle at rest is ignored. The rule is on the
  action's time, because SwiftUI buttons do not expose the touch start: a finger resting through a fold and lifted
  after 600 ms acts. A device without a hinge, and every device before iOS 27.1, never drops a tap.
- **Keyboard on cards (`+KeysCards`, `Model/CardKeys`):** keyboard focus lands only on cards with a decision and shows a
  `CardFocusRing`. Esc on a permission or dialog card is Deny, and on a card that shows the live dialog card it is Esc
  to the dialog (only while the live card takes Esc, a question card that shows it too); on any other question card
  it is no decision. Tab with a card
  standing focuses the card. During a decision the session screen takes the keyboard (`claimKeyboardForCards`), and
  afterwards it goes back to the field.
- **Live dialog card (`Model/LiveDialogCardModel`, `Session/Cards/LiveDialogCard`, `+LiveDialog`):** when the server
  sends the session's `herdrDialogLive`, the dialog in the terminal card without an approve button and the first
  permission card without an approve action, from the screen or from the consent channel while its hook waits for the
  decision (`TranscriptRows.liveCarrier`), draw the live card instead; a card with an approve button (a channel card
  with "Allow" too), a channel card past its decision or unsupported (it keeps its sentence, the next card without an
  approve action carries the live card) and a locked card stay as they are, and a card without the field draws
  as before. Without such a permission card, the first pending question the phone cannot answer from its card (no
  option it may pick, every one terminal-only as in the pause after an API refusal, no exit and no custom answer field;
  `TranscriptRows.liveQuestionCarrier`, `QuestionCardModel.answerable`) draws the live card instead, in the transcript
  and in the dock, and takes no gesture or key of its own; a question with an option, an exit or the field stays as it
  is. A permission carrier keeps the live card when both stand, so one card per session shows it. When the only
  pending cards are channel cards past their decision (the server keeps an `unknown` card the phone answered), the
  dialog in the terminal card stands after them and carries the live card (`AppState.herdrDialogShown`), so the next
  dialog still has keys; any other pending card, a question or an unsupported channel card keeps it away, and without
  `herdrDialogLive` it stands only with no pending card. On a channel card
  with the sandbox switched off the sandbox warning stands above the first sentence,
  because Enter approves the request. The card has the "screen dialog · live" header, a first sentence, the dialog
  region in a monospaced
  `input` block (no wrapping, both axes scroll under the finger, no selection or typing, anchored at the bottom, the
  single line starting with `❯` in the waiting tone, with the plan block's `CardBlockCeiling`), the line "N lines
  above not shown" (without the number when the dialog does not name it) with "Show" only when the server sent
  `operation`, which opens the full-input window (`ConsentInputSheet`) titled "Full operation" with "From the session
  transcript. It may differ from the dialog." above the text, and a green-dot "live" line. The footer, pinned in the
  dock: "Enter sends: <option>" (the option bold, "· saves permanently" in the waiting tone when `lasting`; "Enter
  toggles: …" and the matching first sentence for a check box, any box the server reads as one: `[ ]` `[x]` `[X]`
  `[✓]` `[✔]` `☐` `☑` `☒`, with or without a space), the server's refusal reason when Enter is
  not among the keys, "Sent <key>. Waiting for the terminal." while a key waits, the uncertain-result sentence above
  the Enter line after a key whose answer was lost (the keys stay on), and the keys: Esc ↑ ↓, then ← → only when the
  server lists them in `extraKeys` (the side keys of a question form with tabs; VoiceOver says "Left Arrow" and
  "Right Arrow"), all 44 pt capsules on the field control fill with a `border` outline, the selected fill while
  pressed, outline only when off; and Enter (a filled 44 pt `GestureOnlyButton` in the waiting tone, greyed without
  fill when off). The row (`LiveKeyRow`)
  never scrolls and takes the first form that fits the card: 52 pt arrows; 44 pt arrows with tighter gaps and label
  padding (room for Esc, four arrows and Enter on a 375 pt iPhone); the keys on one line with Enter alone below it.
  Every key keeps a 44 pt target, the whole rectangle and not only the capsule. Each key enables only when
  it is in `liveDialogKeys` or `liveDialogSideKeys`, so all keys are off between a key and its answer; the side keys
  stay drawn meanwhile, so the row keeps its layout unless a new revision of the same card drops them, while Enter
  stays at the trailing edge. A side key goes to the key route as `left` or `right`.
  No hardware arrow key is mapped to the live card. A key goes through
  `RarogStore.pressDialogKey` with the card the gesture saw; a refusal before any key (another view, an expired card,
  offline…) puts its sentence on a red-tinted plate in place of the first sentence
  (`TranscriptUIState.liveDialogNote`, a `LiveDialogNote` bound to the occurrence `id` the key was aimed at: it stays
  on the next view of that occurrence and goes with the next key, the card or another occurrence; an answer that
  comes after another occurrence appeared is neither kept nor said; the Inbox keeps the same rule).
  Deny of the card the live card replaces and the hardware Esc go through the same Esc key, never through the
  permission or dialog route; the hardware Esc follows the live card's Esc whatever the phase of the card under it
  (`CardKeys.escapeDenies`).
- **State card instead of the field:** the field and `stateCardSlot` share one stack; a usage limit, an interrupted
  session, an error, `resumable`, `done`, an unsupported session, a state-only row (Codex, Antigravity CLI: the
  eyebrow and the sentence name the engine) and a pane out of reach show a card (`StateCards.make`). An action's
  result belongs to the card it came from (`StateCardModel.key`).
- **MERGED card:** a merged coordinator thread shows the quiet MERGED card ("Merged to main. Removing this thread from
  the list deletes nothing.", Remove from List with the two-tap close) over whatever the session's own state is, so a
  closed pane, a deleted branch (0/0) or a closed coordinator change nothing.
- **Ready card of a coordinator thread (`Model/MergeCardModel`, `Session/Cards/MergeCard`, `+MergeCard`):** a thread
  `ready` or `merging` with its coordinator on the list stands the card in `mergeCardSlot`, the first element of the
  foot, OVER the field: READY TO MERGE in amber, "3 commits, 6 files. Checks passed.", Show Changes on the left (only
  with the server's `coordination`; it opens the diff window on the branch routes, `DiffRequest.branch`) and Merge on
  the right in ink. Merge sends `Merge: <name>` to the coordinator through the message route; while the coordinator
  does not take a message (`sendBlock` of the coordinator) Merge is drawn as an outline in `muted2` but stays
  tappable, and the tap puts the reason under the card: the coordinator's permission, question or interrupted turn by
  name, any other block in its message field's sentence. After a start from the cache a coordinator never opened is
  not fresh for the message gate (`sessionStale`) although the list is: Merge is muted too, and the tap first reads
  the coordinator's transcript once (`RarogStore.freshenCoordinator`, a session stream closed after its snapshot,
  within the gate's wait); a Merge the gate still refuses says "Connecting to the server…" (`UICopy.staleAction`). One
  card sends one prompt: Merge is bound to its outbox entry (`RarogStore.merge`, the one-message guard of
  `WaitCheckState` keyed by the thread and the moment it became ready), so while the entry is written, on its way or
  taken by the server Merge stays disabled until the card changes (`MergeCardModel.mergeBusy`), and a Not confirmed or
  retryable refused Merge goes again on the next tap as that same entry, with the same `clientMessageId`, never as a
  new prompt; the server's `outcome: not-merged` shows "The coordinator didn't merge…" until a tap's own line replaces
  it. `merging` keeps the card with a green MERGING eyebrow and no Merge, and hides the field (`FootContent.merging`;
  the draft stays in it). The hidden field, also under the MERGED card, is closed (`AppState.mergeClosesField` in the
  core, read by `ComposerModel`; the thread's Inbox card closes its reply field by the same rule): no text, no new
  recording and no send, also from the Lock Screen; a recording ends with its words kept in the draft. Without the
  coordinator on the list the card goes and the field comes back. `MergeCardView` takes
  a model and two actions, so the Inbox card stands the same card with its own arming.
  A coordinator session's field says "Tell the coordinator what to do…" (`ComposerModel.placeholder`, also its
  VoiceOver label), and its empty conversation says "Tell the coordinator what to build. Each request becomes a
  thread on its own branch. Nothing reaches main until you tap Merge." where an ordinary session says what to tell
  the agent (`UICopy.emptyTranscript`); a working or waiting coordinator keeps the sentences of its state.
- **Dictation (`Session/Voice/`):** `VoiceRecorder` (states, a minute of silence, the session limit, a countdown
  in its last two minutes) over one `DictationStream` per route, on an injected clock, socket and microphone
  (`VoiceTests`, `SonioxBacklogTests`). The session limit counts from the microphone's open, and a reconnect does not
  renew it: the key's `maxSessionSeconds` (15 minutes without a key), capped by the host (`voiceSessionLimit`); the
  message field caps it at 10 minutes (`ComposerDictation.sessionCeiling`), a note and an Inbox reply keep 15, and
  the end sentence names the limit's minutes. The order is `prepare()` → microphone → `start()`, so a refusal in
  `prepare()` never opens the microphone; on the Soniox route with the microphone permission already granted,
  `start()` (the key fetch and the socket) runs while the microphone opens, and a refused microphone ends it with
  no socket left. Recording starts when the microphone opens: until the first connection streams, `SonioxStream`
  keeps the speech (the last 5 s) and sends it in one burst right after the config frame; a first attempt that
  fails keeps it for the next, reconnects after the first connection drop audio, and an edit of the field drops
  what was not sent yet. `SonioxStream`: a key from the server at every attempt, three attempts, a wait for the
  last words of 2.5 s plus the speech sent in the burst; a stop while speech waits for the first connection waits
  for it at most 3 s and ends with the failure notice when it does not open, or when it fails before its first
  result (a 429 frame gives the rate-limit notice). After an edit of the field it skips tokens that start before
  the audio already shown (`start_ms`, per connection), so the hypothesis Soniox confirms after a pause does not
  land in the field twice. A Soniox recording writes one `client.log` line when it is ready, with the stage times
  from the tap (microphone, key, socket) and the burst length, never the text.
  `SystemDictationStream` (`Session/Voice/System/`, `SystemDictationTests`): `SFSpeechRecognizer` on the device when
  the language has a model there, otherwise on Apple's servers (`SystemDictationPolicy`); a new task after the
  one-minute task limit and after an edit of the field; it downloads no speech assets. `MicrophoneCapture` sends
  16 kHz mono frames of 100 ms for both routes, the composer, a note and an Inbox reply. It opens the microphone
  with the system's voice processing, as the voice agent does (`DictationAudioOpen`): `playAndRecord` with
  `defaultToSpeaker` and `allowBluetoothHFP`, mode `voiceChat`, voice processing on the engine's input and output
  nodes, because a built-in microphone on some devices delivers a loud constant noise without it. On that path a
  connected hands-free headset is dictation's input, as in the conversation. Any refusal on that path (category,
  activation, voice processing, an input format without samples, an engine that does not start) falls back to
  `record` with the `default` mode and no voice processing, which keeps the built-in microphone; an engine whose
  voice processing does not turn off gives way to a new engine first. Only the fallback's own failure ends the start
  with an error. With voice processing a multichannel input (the app on a Mac) takes channel 0 instead of a downmix
  (`MicrophoneConverter`), and an engine configuration change on the same input port (the same port identity, not
  just the same type) restarts the engine (`DictationRestarts`; more than 3 in 10 s end the recording). A headset
  connected or gone during a recording is another port and ends it; without voice processing any configuration
  change ends the recording, and once the recording takes its last frame a change restarts nothing. Both categories
  silence other audio for the recording. `URLSessionVoiceSocket` is a separate URL session without cookies, straight
  to Soniox in the EU. The microphone stands in every field that takes text; a tap follows
  `RarogStore.dictationRoute`: `ask` opens the Dictation screen (`Views/Dictation/`; a sheet from the composer, a
  page in the note) without recording,
  and the next tap records. A system recording writes one `client.log` line with the API, the path (on the device or
  Apple's servers) and the locale, never the text. During a voice agent conversation the composer microphone and the
  dictation shortcut mute the conversation instead of dictating (`docs/companion.md`, "Conversation").
  `VoiceFieldText` and `ComposerDictation` keep typed text and the dictation apart. In the message field the dictation
  goes in at the caret when the field has focus (at the end otherwise), the text after the caret stays after the
  dictated words and a caret at their end follows them (`voiceCaret`); typing before that text keeps it there, an
  edit inside it sends the rest of the recording to the end. That holds on an iPad, with a hardware keyboard and with
  VoiceOver; under the dictation-first rule (`DictationFirstPolicy`: a phone without a hardware keyboard and without
  VoiceOver, read when a recording starts) the message field keeps the dictation at the cursor for the whole recording
  instead (`DictationCursorBinding`, `DictationAnchor`): a caret moved elsewhere, also by the field taking focus during
  the recording, ends the dictated stretch where it stands and takes the next words at the caret; an edit before the
  stretch moves it, an edit touching it or after it takes the next words at the caret, never at the end. A selection
  that is not empty waits: the stretch keeps its place, and a recording that ends meanwhile (Stop, Send, the microphone
  taken, the background) puts its last words there; a recording that already finishes ignores caret moves. Each write
  replaces only the stretch's range (`ComposerView.replaceText(in:with:)`), and the recording rebases only when the
  stretch held words, so a dragged caret rebases once. The
  field's smart punctuation may store the words with its own characters (`'` as `’`, `--` as `—`): the stretch is then
  what the field holds (`DictationAnchor.adopt`). A note and an Inbox reply take the dictation at the end. The
  background, a call and closing the screen end the recording with the text in the field, saved into the persistent
  draft. The background keeps a
  message-field recording whose microphone opened (`VoiceRecorder.microphoneOpened`) while its Live Activity tile
  stands on a phone, or until the screen locks on an iPad (`BackgroundRecording`), and its text keeps landing in the
  same field; a note's recording still ends (`docs/voice-agent-sessions.md`, "Locked phone"). Every message-field
  recording
  ends with one `client.log` line, `dictation: ended <reason>`, never its text (`DictationEndTrace` for a recording
  that ends by itself). A recording that got microphone frames adds its level lines after it, each at most 200
  characters, never audio (`DictationLevelTrace`), on a budget of their own of 150 lines per hour
  (`TraceBudget.dictationLevels`), so they never drop an end line or a voice agent line:
  - `dictation: levels <N> frames, <K> voiced; peak p10 … p50 … p90 … max …; rms p50 … p90 …; mean p50 …`: per-frame
    peak, RMS and signed mean of the 16 kHz frames on a 0…1 scale; `voiced` counts frames at or above the silence
    threshold;
  - `dictation: levels by time; first 1 s peak p50 … rms p50 …; rest peak p50 … rms p50 …`: the first ten frames
    against the others, `-` for a part without frames;
  - `dictation: input <port type> <data source> <rate> Hz <channels> ch; node in <n> ch; session <n> ch; preferred
    <port type>; polar <pattern>; sources <names>`: the audio route and the input node's formats at microphone open,
    `-` where there is none; a list of data sources that does not fit ends in `…`; `dictation: input -` alone for a
    fake microphone;
  - `dictation: session mode <mode>; gain <gain> settable yes|no; device <model identifier> iOS <version>;
    processing on|off (fallback)`: `processing on` when the microphone runs with voice processing, `processing off
    (fallback)` when the system refused it and the recording runs in `record`;
  - `dictation: tap <rate> Hz <channels> ch; rebuilds <n>; channels max/rms-p50 <max>/<rms> …`: the first tap
    buffer's format, the converter rebuilds for another format, and per channel (at most four) the max peak and the
    p50 of the buffers' RMS before the conversion to mono (`MicrophoneTapLevels`); no line for a fake microphone.

  The lines never carry the port's name or the device's name. Send during a recording
  ends it like a second microphone tap, waits for the last words (at most the finalization wait above, plus up to
  3 s for a first connection that still holds the speech) and sends the whole text once; leaving the screen during
  that wait sends what the field holds then.
- **Session search (`SessionSearch/`, matching and order in RarogCore `SessionSearch/`):** the look and the rules
  stand in `docs/design.md`, "Session search". Cmd+K is a command of the scene's menu (`AppShortcut.search`,
  `RarogCommands`) that goes to the search before the rule that a menu shortcut closes the window, so a second
  Cmd+K closes it instead of opening it again; in the terminal K is one of the app's letters (`TerminalKeyMap`).
  The magnifier stands in the list's toolbar (`NewSessionListButton`), a tap on the current tab opens the global
  window too (`HeaderTabsSlot.select` → `SessionSearchHost.openGlobal`, the field focused only with a hardware
  keyboard), and the siblings chip the scoped one (`HeaderTabsSlot.openProjectWindow` →
  `SessionSearchHost.openScoped`). The window is an overlay of the root view over
  the whole app window, not a presentation. On the phone the global window's field stands at the bottom and the window
  ends 8 pt over the top of the message field with its floating row, which the session screen on display reports in
  window coordinates on every layout pass, written only when it moves (`SessionSearch.promptEdge`,
  `SessionSearchPromptEdge`; none while the field hides, the screen is out of the window or a drawer covers it, and a
  screen leaving clears only its own report), so a standing window follows the foot when the keyboard comes or goes.
  With little room the list inside scrolls; where the room over the field does not hold the search field and one row
  (a phone turned sideways), or with no field reported, the window stands 8 pt over the keyboard or the bottom edge
  (`SessionSearchPlacement.overField`). The iPad's window stays centred. Its field is a `UITextField` (`SessionSearchTextField`), so the
  window's key table wins over the field's own Return, Tab and arrows and steps aside while a character is being
  composed (`markedTextRange`). A zero-size receiver (`SessionSearchKeyResponder`) takes the focus at the opening,
  hands it to the field and, after a close without a jump, gives it back to the responder from before the window on
  the next turn of the main loop, if nobody took it meanwhile. The Esc guards of the session screen (turn
  interrupt, cards) and of the terminal hand Esc to the window while it stands (`SessionSearch.absorbsEscape`), so
  no Esc interrupts a turn, dismisses a card or reaches the program. The global window with an empty field opens with
  the selection on the tab on screen when it is a row (`SessionSearchMachine.firstSelection`), so Return there only
  closes the window and one arrow reaches the next row; a query and Tab start on the first row, and the scoped
  window on the tab on screen. A session row draws the list's `StatusDot` with the breathing ring of a fresh unread
  result (`AppState.freshResult`; none for a result marked unread by hand, none under Reduce Motion), a Rarog
  terminal with an agent inside the same ring around its glyph, and the list's `ScheduledClock` right after the
  title; the ring is a background that overflows the mark's column, so it changes neither the row's height nor the
  title's place. The visit order of the empty global window is the server's when it has the capability
  `session-visits` (`AppState.serverVisitOrder`, RarogCore `SessionVisitOrder`): the session whose visit is on its
  way, then `visitedAt` newest first, read from the global stream's list and, before that brings anything, from the
  list restored from the cache; this device's history does not enter it. Without the capability, or before the
  version probe answers, the order is this device's history (`RarogNavigation.sessionHistory`, which also keeps the
  list's last-visit mark). An opening goes to the server when the list selection names a session and the screen or
  the session changed since the last one sent (`RarogNavigation.takeServerVisit`, `Navigation+SessionVisits`): one
  `POST …/visit` (`RarogStore.reportSessionVisit`, `RarogStore+Visits`), no queue and no retry, a 401 logs out its
  own login, other errors are silent. A terminal has its own visit, with the capability `terminal-visits`: opening one
  sends `POST /api/term/<id>/visit` (`RarogNavigation.takeTerminalVisit`, `RarogStore.reportTerminalVisit`), and its
  `visitedAt` from the terminal list places the row among the sessions; a terminal with an agent inside takes the newer
  of its own visit and the agent's. Another device's terminal visit comes with the next list read (every 5 s at most),
  and a window already open does not move its rows. A resync bringing the watched terminal's agent back, the app's return to the
  foreground and a drawer closing send nothing. Rows the ranking leaves tied stand in the order of their projects'
  paths, so that order is the same on every device too.
  Project rows: the machine takes the projects of the list (`RarogNavigation.searchProjects`: `projectGroups` with
  the device's pins, then projects with only a terminal and the one on screen, by path) at the opening and while the
  window stands (`SessionSearchMachine.projectsChanged`; a project being closed is not one, its terminals do not
  bring it back), ranks them by name in RarogCore
  (`SessionSearchRanking.projects`: three folded characters at least, exact, prefix, inside, two at most) and adds the
  Tab scope's own project whatever the query (`SessionSearchMachine+Projects`). `SessionSearchMachine.items` is the one
  order of every row from the field outward, which the arrows walk and the window draws; it starts with the project
  rows when the window opened with the field at the bottom (`rowsBottomUp`, the phone's centred window), and
  `selection` (`SessionSearchItem`: a tab or a project) is the highlighted row, `selected` its tab. While both groups
  are drawn, the window's hairline (`Palette.border`, 1 pt, 4 pt of padding above and below) stands between the
  results and the project rows, on the group's side that faces the results (`SessionSearchRows.projectsLine`); it is
  no row, so the arrows, the selection and the count read to VoiceOver do not see it. Return on a project
  row, its Terminal button (`SessionSearchProjectRowView`) and Option+Return on any row (`SessionSearchKey.terminal`
  in `SessionSearchKeyTable`) give `Effect.start`; the host checks the gate and the scene as for a jump and starts it
  (`SessionSearchHost.start`: `RarogNavigation.createSession(in:store:)`, the action of the list header's "+", or the
  list's New Terminal action `ProjectTreeRows.terminalActions(_:navigation:store:)` with its gate) only to a project
  that is still one of them now (`RarogNavigation.searchCanStart`), and the window closes only when it went.
  Option+Return reads the set first (`SessionSearch.key`): a highlighted row that left meanwhile moves the selection
  on and starts nothing.
- **Changeable shortcuts (`Model/AppShortcutSettings`, `Views/ShortcutSettings/`):** the Dictation page of Settings
  has a Keyboard Shortcut section with the dictation row (⌥⌘M by default), and the Voice Agent page, while the agent
  is on, one with the voice agent row (⌥⌘V by default); the value is the glyphs of the shortcut in force, and the
  Settings list repeats them in the subtitles of both rows. The first-mic Dictation sheet and the note's Dictation
  page have no shortcut section. The shortcut is changed in the row (`ShortcutRowEditor`): a tap on the capsule
  makes the row listen ("Press shortcut…") and an invisible capture view over it takes the hardware keyboard
  (`ShortcutCaptureView`, which keeps the previous responder and gives the keyboard back after); the first
  combination the rules accept is saved at once, and a refused one leaves a sentence under the row while the row
  keeps listening. Esc without modifiers, a second tap on the capsule, a tap anywhere else, the row leaving the
  screen, another responder taking the keyboard and the keyboard disconnecting end the listening without a save.
  While the row listens every key press stays with it, so ⌘W and the menu shortcuts are recorded (or refused), not
  run, and Esc does not close the sheet. An arrow in a circle next to the capsule (Restore Default) gives the default
  back while the shortcut differs from it. Without a hardware keyboard the capsule only shows the shortcut and the
  footer says a keyboard is needed. The choice belongs to the device
  (`UserDefaults`, keys `rarog.shortcut.<name>`), nothing saved means the default, and it does not go to the server.
  A combination is refused with one sentence under the row and not saved when it lacks ⌘, ⌥ or ⌃ (Shift alone does
  not count), its key is not a letter or a digit, the system owns it (`AppShortcutSettings.systemCombinations`: ⌘M,
  ⌘H, ⌘Q, ⌘Tab, ⌘Space, ⌘, and the text editing ⌘A, ⌘C, ⌘V, ⌘Z, ⇧⌘Z), or another app shortcut that works at the same
  time uses it (`AppShortcut.overlaps`, the menu's ⌘1–9, ⌥⌘0–4 and ⌘0 included; dictation and the voice agent exclude each
  other). ⌘= and ⌘- of the text size are refused as not a letter or a digit. ⌘K belongs to the session search, and
  its refusal sentence names the search (`AppShortcutSettings.Refusal.takenBySearch`); ⇧⌘K and ⌘S stay free.
  A stored value a rule refuses today reads as the default (a stored ⌘K too). When that default is the stored value
  of the other changeable shortcut, that one reads as its own default as well, so the two never share a combination.
  `AppShortcut.key` and `modifiers` read the setting, so the session screen's key commands, the note form's
  shortcut, the pointer tips, the shortcut sheet and the menu bar follow a save without their own code; SwiftUI draws
  again through Observation (`AppShortcutSettingsTests`, `ShortcutRowEditorTests`, `ShortcutCaptureViewTests`).
- **App text size (`Model/TextScale`, `Views/TextScale/`):** with a hardware keyboard ⌘+ (registered as ⌘= and
  ⇧⌘=) makes the app's text one step bigger, ⌘- one step smaller and ⌘0 (Actual Size) gives the system's size back;
  the menu bar lists them under View and the shortcut sheet in Tabs and View. The steps are the seven standard
  Dynamic Type sizes, Extra Small to Extra Extra Extra Large; the first step starts from the system's size, and a
  command at the end of the range is disabled. The step goes on the scene
  (`UIWindowScene.traitOverrides.preferredContentSizeCategory`, `TextScaleSceneBinding`), so every text that follows
  the system slider follows it too, ceilings and layout thresholds included; the terminal scales its Menlo size by
  the same ratio ("Terminal screen", "Font"). The
  choice belongs to the device (`UserDefaults`, key `rarog.textSize`), applies when the scene connects, and an
  unknown stored value means none. Nothing stored follows the system. While the system uses an accessibility size the
  app follows the system, ⌘+ and ⌘- are disabled, and the stored step comes back when the system leaves it; the
  system's size is read from the screen, because the scene carries the override, and followed through
  `UIContentSizeCategory.didChangeNotification`. ⌘0 resets the size also with the session search open, which
  stays open and picks nothing.
  The Text Size row of Settings shows the state (System Size or the step's name) and opens the Text Size page
  (`Views/TextScale/TextSizeSettingsPage`, rules in `TextScaleSettingsRow`): the seven steps, each name drawn in its
  own size, a check on the stored step, and Use System Size, shown only while a step is stored: the way back without
  a keyboard. A tap stores the step, also the one equal to the system's size; only Use System Size and ⌘0 follow the
  system again. While the system uses an accessibility size the steps are disabled and none is checked, and Use
  System Size still forgets a stored step (`TextScaleTests`, `RarogUIKitTests/TextScaleSceneTests`,
  `RarogUITests/TextScaleUITests`). The accessibility audit walks the main screens at both ends, the system at Small
  with the largest step and the system at Extra Extra Extra Large with the smallest, without its Dynamic Type check:
  that check moves the system's size, which the app's step holds back on purpose.
  The iPad app on a Mac gets one size per text style at every content size category, in UIKit and SwiftUI alike, so
  the override moves no font there and the app scales the text itself (the flat path, `Theme/TextStyle/`).
  `TextStyleScaling.isFlat` measures it once per process (body at Extra Small equals body at Extra Extra Extra
  Large). `TextStyleTable` holds the size of eleven text styles at the seven steps. Every font goes through the
  contract: `AppFont` and `.appFont(_:)` in SwiftUI, `TextStyleScaling.font` and `Fonts` in UIKit,
  `@AppScaledMetric` and `TextStyleScaling.scale` for lengths that grow with a style. On the flat path they take the
  table size at the model's category (`TextScale.effective`) and build the font from the style's descriptor, which
  keeps the style's leading. Every root of SwiftUI views carries `.textScaleHost()` (`Views/TextScale/TextScaleHost`):
  the app's root, `SheetHost`, and each `UIHostingController` or `UIHostingConfiguration` inside UIKit. On the flat
  path it puts the model's category on the views as `.dynamicTypeSize` and the body font as the default font, so
  text without a font grows too; local `.dynamicTypeSize` ceilings below it hold. UIKit views set their fonts again
  after a step (`Fonts.follow`, `TextScaleObservation`), because no trait change comes with it there, and the
  terminal takes its ratio from the table. The accessibility sizes give the table's largest step, so on a Mac text
  stops at Extra Extra Extra Large. The commands, the Text Size page and the stored step work the same on both
  paths. On the standard path (iPad, iPhone) the contract makes exactly the system's call (`preferredFont`,
  `UIFontMetrics`, the SwiftUI text style) and the host adds nothing. `FontContractSourceTests` refuses a font taken
  from the system's text styles outside the contract and names the replacement (`RarogUIKitTests/TextStyleTableTests`,
  `AppFontTests`, `TextScaleMacPathTests`, `TextScaleMacPathPanelTests`).
- **A failed send keeps the text (`SendRecovery`, applied by `MessageSendRecovery` for every field that sends a
  person's message):** with the session screen alive the text goes back into the field;
  when the screen is gone the refusal entry STAYS in the outbox with Retry and Discard, and text without an entry goes
  into the session's draft and attachments onto the shelf. A screen still alive out of the window (under a full-screen
  presentation) leaves that text waiting in `ComposerDrafts` memory. Before a write of its changed field (after a
  typing pause, on leaving the screen, on going to the background) and before a take-back answer's write, the screen
  takes the waiting text on top of the field (`takeWaitingDraft`), without the stored draft under it, which the field
  already holds (`ComposerDrafts.takeWaiting`), so the write does not drop it. An unchanged field writes nothing, and
  the text keeps waiting, with its reason, for the next opening.
- **Persistent draft (`ComposerDrafts`, `+Drafts`):** each session's text and unsent attachments live in
  `<server space>/drafts/` (a manifest `<key>.json` and content files in `<key>/`; protected until the first unlock,
  excluded from backup, at most 64 drafts). Saved 300 ms after the last CHANGE of the field
  (`Model/DraftSaveSchedule`), on leaving the screen and on going to the background; an empty state deletes the draft.
  The previous files go only after the manifest is saved, so a refused write keeps the previous draft whole. An
  attachment set loading onto the shelf reaches the draft after loading (`persistAfterLoading`).
- **Pinned projects (`ProjectTreeHeaderModel.pinned`, `Views/List/ProjectTreeHeaderRow`):** a pinned header shows a
  small `pin.fill` glyph after the name and the agent count, in the count's colour (`PaletteTokens.treeHeaderCount`),
  fixed in size, so the name truncates first and the header buttons stay; VoiceOver hears "pinned" before the fold
  state in the header's value (`spokenValue`). Pin Project and Unpin Project stand in the header's context menu and as
  its VoiceOver action, and both call `ProjectTreeRows.pin`: `RarogNavigation.setProjectPinned` changes the observed
  `pinnedProjects`, so the list redraws even when the order of the rows stays, and the anchor keeps the selected row
  in place. Order and memory: `docs/design.md`, "Native app list: project tree", and `native/Rarog/docs/rarog-core.md`.
  The pin, fold and coordinator memories keep every project of `AppState.projectMemoryKeys` past their cap: the
  tree's groups and the projects being closed, so a partial close brings a project back with its pin and fold.
- **Open project without agents and Close Project (`Model/ProjectClose`, `Model/Navigation+ProjectClose`,
  `Views/List/ProjectCloseAlertPresenter`):** an open project with no session has a header whose second line is
  `ProjectTreeHeaderModel.emptyLine` ("no agents", also the header's reader value) in the branch's place, with no
  count and no chevron; its tap opens the project screen (`tap == .open`). The list draws the tree while
  `[ProjectTreeRow].showsTree` holds (sessions listed, or a header without them), and the collection, the scroll
  anchor and the jump pills take the same rows. Close Project (`tree.close.<project>`) ends the "⋯" menu after a
  separator, with the destructive role, only while the server has the `open-projects` capability and the list is
  not from the cache. `RarogNavigation.requestProjectClose` reads the counts through
  `RarogStore.projectCloseImpact(_:)` and then either sets `projectCloseAlert` (`ProjectCloseAlert`: the title names
  the project; the message is one sentence of what the close ends, agents with Codex, a clause for the working ones
  only when someone works and one for the project's terminals only when it has any, or the number of terminals with
  no agent, one whole catalog sentence per combination with plural substitutions, then "The project leaves the
  list."; the buttons are Cancel and the red Close, `projects.closeProjectConfirm`) or closes at once,
  only for a project confirmed empty (`ProjectCloseImpact.closesAtOnce`: no agent, no terminal, and the terminal read
  succeeded); after a failed read the alert stands, with "The project leaves the list." alone when no agent and no
  terminal is known. A read that ended the login sets no alert.
  One count runs at a time (`projectCloseCount`): a second request meanwhile, for any project, does nothing, and so
  does one while the alert stands or the project's close runs (`closingProjects`).
  `ProjectCloseAlertPresenter` stands once on the list (`projectClose.confirm`, `projectClose.cancel`) and hands the
  alert it shows to `confirmProjectClose`, because the system may clear the presentation before the button's action.
  `ProjectCloseScope` records the project's sessions, terminals and directories before the alert and merges the
  project as the state knows it at the confirmation; during the request a session or terminal route opened in the
  project joins it (`noteProjectCloseRoute`, from `detail`'s `didSet`). After the answer `finishProjectClose` moves a
  route of the project (the project screen, one of its sessions, its terminal, a terminal being opened there) whose
  target the close ended: a full close empties the right column and closes the project's pop-up window; a partial
  close opens the project's screen when the route's session or terminal is not among `left` (an agent in a Rarog
  terminal survives with its terminal under either id), or a terminal was being opened; a refusal or a failure
  opens the project's screen (the project still listed) or empties the column only when the list no longer has the
  route's session or terminal. The answer decides what ended, so the list catching up
  before or after it moves the same way. Any outcome but a full close posts `UICopy.closeProjectMessage(_:)` under
  the tab bar: how many items are left after a partial close, the server's sentence of a refusal, its own sentence
  for a timeout.
- **Coordinator element (`Model/SessionRowModel+Coordination`, `Views/List/CoordinatorRowParts`):** the tree's rows
  pass through `[ProjectTreeRow].coordinated` in `ProjectTreeRows`, which gives each session row its place under a
  coordinator (`SessionRowModel.coordination`) from the rows on screen: a thread is a row whose coordinator's row
  stands above it in the same project, so the threads a filter segment, the selection or the last opened row put
  under a collapsed coordinator get their connectors too. The coordinator's row has the hub (`CoordinatorHub`, 14 pt
  in the state's tone) in its dot's place, centred on the dot's slot so the connectors keep their axis, and ends its
  second line with the number of threads nested under it ("6 threads", the count of
  `AppState.coordinatorAggregate`; the line holds the count alone when nothing else needs words); its padding is an
  agent row's, so it stands taller only by its lines. A coordinator
  with threads in an expanded project has a borderless chevron (`tree.coordinatorToggle.<id>`) at the trailing end of
  its row, on the title line, outside the row's own element: its circle ends where the row's content ends, further in
  than the header buttons, and its target, at least 44 pt wide, reaches `CoordinatorRowMetrics.chevronReach` past it
  through the row's trailing inset to the cell's trailing edge, where the header's last button ends. The row leaves
  `chevronReserve` for the target, so the name wraps and the row's clock ends just left of the chevron.
  The chevron calls `ProjectTreeRows.toggleCoordinator`
  (`RarogNavigation.setCoordinatorExpanded` for the project key and `RarogStore.projectsToggled`, the anchor told
  the new rows) and never opens the coordinator, while a tap on the rest of the element selects it like any row.
  VoiceOver hears "Show 6 threads" or "Hide threads" with the disclosure value. The coordinator's dot, name and plate
  start where any agent row's do. A coordinator without threads has no chevron, and neither has one in a
  collapsed project, where its threads fold whatever the chevron said. While the threads are folded (the coordinator
  collapsed, or its project collapsed) the dot takes the aggregate's most urgent tone (it pulses only for the
  coordinator's own fresh result) and the second line ends with one dot per group with its count, most urgent first
  (`CoordinatorDotsLine`), which the row's sentence reads as one label. A thread row stands deeper: its plate starts
  after a dotted branch connector hung from the coordinator's dot axis on the thread dot's centre (`TreeDotAnchor`),
  the vertical running on (├) or ending at the last thread's branch (└). The connector is drawn by `TreeGuideLine`
  (`TreeConnectorShape`, `TreeDottedLineView`) on every thread row, also in a folded card that keeps a thread, and
  while the row is swiped the stand-in carries a copy of it. The coordinator's chevron stands in a 24 pt circle,
  darker than a control (white 4 % folded, 8 % with a flat rim unfolded). A thread row is one line: its name and, at
  the line's end, a state word that stays on the row (a merge state, a failure, a decision; the words of work and of
  a result only with Differentiate Without Color); no clock, no waiting line, no stage line, and the reader hears its
  name and state word alone. A merge state says its own word (`RowStatus`: ready to merge, merging, merged), which
  the tabs and the Inbox read as well. The session header puts the role after the path in a tag on the
  column's control fill (`CoordinationHeaderTag`, `header.roleTag`): "coordinator · 6 threads" with the list row's count,
  "coordinator" without threads, "thread"; the path truncates in the middle, the tag never.
- **Rename on the list row (`Model/SessionRename`, `Views/List/SessionRenameField`):** the look and the rules for
  the person are in `docs/design.md`, "Native app list: project tree". `SessionRename` holds the rules (when the row
  offers the item, the field's limit and line breaks, the save, the label the card will get); `SessionRenamer`, one
  per list (`SessionListView`), knows which row is a field, the name that field started with (Return compares the
  draft with it, not with what the row shows by then), and which names wait for the server's label; the row model
  shows a pending name through `SessionRowModel.renamed`. The field is a `UITextField` (`RenameTextFieldView`): it
  passes every keystroke and paste through `SessionRename.edit`, which inserts only what fits in the room left and
  keeps the rest of the name, so a full field refuses a character typed anywhere. It selects all when it takes focus
  (retrying while the context menu leaves), hears Esc as a key command with priority, and treats losing focus as
  a cancel. While it is open, the list (the nearest scroll view above it) carries a tap recognizer (`TapBeside`) that
  neither delays nor cancels touches: a tap beside the field cancels it, and the tapped row still opens. The list may
  hand the next field of a row the text field view of the previous one (`makeUIView` does not run again), so
  `SessionRenamer.begin` counts the edits (`edit`) and `RenameTextFieldView.start` starts the view over on a new
  number: the name, Return, `TapBeside` and the focus with all selected; the same number leaves the typing alone.
  Without a hardware keyboard (`TerminalKeyboard.isConnected`) a borderless Cancel button (`list.renameCancel`)
  stands at the end of the field's line and cancels like Esc; the hint is `SessionRename.hint(hardwareKeyboard:)`.
  `SessionListView` cancels the field when `RarogNavigation.detail` changes, when the drawer closes (`drawerOpen`)
  and when the scene goes to the background. Return decides the save before the first suspension (`Task.immediate`
  in `ProjectTreeRows`), so a cancel right after it cannot drop the save. The pointer
  double click is a two-tap `UITapGestureRecognizer` on the list cell limited to `.indirectPointer` that neither
  delays nor cancels touches (`RenameDoubleClickView`). A save goes through `RarogStore.send(text:to:)`. The
  confirmation window of `SessionRename.confirmWithin` starts at Return and ends the wait itself, however long the
  send takes. The list watches the labels of the waiting rows (`SessionRenamer.awaitedLabels`): a change to the new
  name's card label ends the wait at once, and the row shows the server's label from then on; the label the row had
  at Return confirms nothing, so a new name with the same card label waits out the window. A refusal, or no label
  by the end of the window, brings the old name back with `RarogNavigation.post`; a refusal after the window posts
  its sentence too. A paste over a selection moves the caret after the kept part even when the text stays the same,
  and a field that leaves the list without Return or Esc takes `TapBeside` off it (`didMoveToWindow`).
- **Terminals row of a project card (`Model/ProjectTerminalsRow`, `Views/List/TreeTerminalsRow`,
  `Views/List/ProjectTreeRows+Terminals`):** under the All segment an expanded card with shell terminals ends with one
  row (`ProjectTreeRow.terminals`, added by `withTerminalRows` after the card's last row; a collapsed card, a filter
  segment and a server with the terminal off have none). The row stands in a 44 pt cell: the terminal glyph where an
  agent's dot stands, the count ("2 terminals", `text2`, semibold mono), the labels joined in slot order (`muted2`
  mono, truncated at the tail) and a chevron; VoiceOver hears the count and the labels as one button
  (`tree.terminals.<project>`) with expanded or collapsed as its value (`UICopy.disclosureExpanded`,
  `UICopy.disclosureCollapsed`), as other disclosure controls say it. A tap unfolds the project's terminals under the
  row as list rows of the card (`ProjectTerminalsRowModel.unfolded`, inserted by `unfoldingTerminals` for
  `RarogNavigation.treeRows`): a row per terminal (`ProjectTreeRow.terminal`), then New Terminal (`newTerminal`),
  the card's bottom slice; a second tap folds them, and a tap on another card's row moves them there. The rows come
  and go like a card's agent rows (`ProjectTreeRows.toggleTerminals`): an unfold is one update on the card's curve
  (`Motion` `.cardCollapse`), so the rows fade in while the cards below slide down; a fold, and the card that gives its
  terminals up in a move, goes in the card fold's two steps (`ProjectTreeRows+Fold`,
  `PendingFold.Change.terminals`, rows from `RarogNavigation.rowsFoldingAway(terminals:state:)`), and with Reduce
  Motion in one step without animation. The first step keeps only the card the tap unfolds (`nil` for a fold); the
  second reads the state as it is then (`TerminalMenuState.settled`), so it keeps a state that already names that
  card, with a rename or a `keep` made between the steps, and starts a fresh one otherwise. The gesture tells the
  anchor the rows it gives, as one card's chevron does. Each row is its own cell with its own plate (`PlainListRow` in
  the card, like an agent row): unfolded, the terminals row takes no selection plate, so only its chevron turns down
  like a card's; folded, it takes the plate an open agent's row takes while one of its terminals is on screen and no
  agent's row holds the plate (`RarogNavigation.showsTerminalSelection`), because no row of that terminal stands then.
  A collapsed card has neither row, so its header takes that plate under the same terms, and expanding the card hands
  it to the row; on the plate the header's count and pin take `PaletteTokens.treeHeaderCountOnPlate` (the quieter
  count ink falls under 4.5:1 on the dark plate), and the reader hears the header selected.
  It, a terminal's row and New Terminal take the pointer's plate over their cells (New Terminal none while disabled,
  `PlainListRow.pointerPlate`). None of these rows is a list selection. The first terminal's row is a VoiceOver
  container named after the project's terminals (`UICopy.terminalMenuSpoken`, `ProjectTerminalRowModel.leadsGroup`), so
  the reader hears the name once, on entering them, and not on every row; the other rows carry only their own labels and
  identifiers. Which card's terminals stand unfolded, and which of them is being renamed, is one value,
  `RarogNavigation.terminalMenu`
  (`TerminalMenuState`): one card at a time (`toggled`), folded with its card (`folding`, from
  `ProjectTreeRows.toggle`, whose two-step fold hides the card's unfolded terminals with its agents), and a field
  whose terminal leaves the list ends (`keep`), as does one in a closing drawer (`setDrawerOpen`); each new edit gets
  its own number (`SessionRenameField.edit`). A terminal's row stands one step deeper than the row's glyph and shows the glyph, the label in mono and, under a name
  the user gave, the process (`tree.terminals.open.<id>`); a tap opens the terminal as its tab does and leaves the
  terminals unfolded. The row of the terminal the detail shows (`currentTab` is `.terminal(id)`) takes the card row's
  selection plate an open agent's row takes (`RarogNavigation.showsTerminalSelection`, read by
  `ProjectTreeRows.highlighted`), so another tab moves it; the row is still no list selection. A terminal's row
  behaves like an agent row (`ProjectTreeRows.terminalRowActions`): beside a screen a double tap or a double click
  (`RenameDoubleClick` with `touches`, fingers too, holding no touch back) and, in the context menu, Rename
  (`UICopy.renameSession`) open the rename; the menu's Close Terminal (`UICopy.terminalClose`, destructive role) and the
  trailing swipe's red pill (icon only, no role, as an agent's
  close: the row leaves only with the list) close the terminal at once (`RarogNavigation.closeListedTerminal`), and
  VoiceOver has both as actions of the row. A close of the terminal on the route first leaves it as the tab's "×"
  does (`AppState.terminalExitSession`), so no view of the route asks for the shell again by `POST`; then
  `RarogStore.closeTerminal` stops the terminal's sessions, sends `DELETE /api/term/<id>` and drops the entry, and a
  refusal or no answer posts a sentence card (the server's reason, else `UICopy.closeFailed`). Until the answer a tap
  on the row opens nothing and a second close does nothing (`RarogStore.isClosingTerminal`). The row's swipe watch
  (`ProjectTreeGuide`) keeps the card slice in place during the swipe, as for an agent. A stale list and a row being
  renamed have none of these. The rename turns
  the row into the one-line form of `SessionRenameField` (`oneLine`: the field, its counter after it and, without a
  hardware keyboard, Cancel in its 44 pt target, without the keys line) with the terminal's rules
  (`RenameFieldRules.terminal`, `Model/TerminalRename`: at most `TerminalName.maxChars` Unicode scalars, counted as
  the server counts, control characters dropped). The field stands over the terminal's row, which stays in the cell
  invisible, without touches and hidden from VoiceOver, so the cell keeps the row's height (one line or two) and
  opening the field and closing it with Return or Esc move no card below. A stored name that adds or removes the
  process line (a first name, a cleared one) changes the row's height when the list entry changes. Return sends the
  trimmed name, `null` for an empty one, and nothing when it equals the current name (`TerminalRename.save`);
  `RarogStore.renameTerminal` (`PATCH /api/term/<id>`) puts the stored name on the list entry at once, so the row, the
  terminal's row, the tab bar and the terminal's VoiceOver label show it, and a refusal leaves the old name and posts
  a sentence card (`RarogNavigation.post`). Of two renames of one terminal in flight together only the one sent last
  sets the name, in whatever order the answers come. Under a line, which belongs to the New Terminal row above its
  plate (`ProjectTreeRows.plateTop`) and runs inside the card with the same margin on both sides
  (`TreeCardMetrics.contentTrailing` inside the plate), stands New Terminal with Shift+Cmd+N (`tree.terminals.new`)
  for the card's project (`ProjectTreeRows.terminalActions`): it calls `openTerminal(.next, in:state:)`, is disabled
  as the header menu's item is (no terminal on the server, a create in progress), does not fold the terminals and has
  no context menu or swipe. The pop-up terminal has no row here: the card header's terminal button, Cmd+F and the
  menu bar open it.
- **Banner strip (`Views/BannerStack`, columns and order in `Model/BannerSlots`):** cards, never a modal; an empty
  strip takes no height. An app banner is one line with a dot: red when something does not arrive or the version
  blocks changes, gray for information and the connecting card. The macOS folder banner
  (`Views/Banners/MacFolderBanner`) is the same card with an amber dot (`Palette.wait`: the Mac waits for the human),
  a semibold title and a muted second line; all three folder states (waiting for a click, denied, unchecked) are
  amber. The list banner stands among the global banners, after the version, connection and herdr banners and
  before the push delivery banner, then come the new-device notices and the push invite; with the list hidden
  (a session on the iPhone, Cmd+B) it stands in the right column, unless the session banner stands there. It names
  the leading state (waiting, then denied, then unchecked) with its folders: Desktop, Documents and Downloads by
  their Finder names in the app language, any other folder as the server names it; waiting says that a macOS window
  probably waits on the Mac and since when. Its second line gives the reach (one session by its list name, several
  by count with their folders, none: the folder cannot be opened in a new session now) and what to do; folders in
  another state follow with one sentence each. The session banner stands in the session column, after the version,
  connection and transcript banners, while the session's directory is a closed folder or lies under it
  (`~/Desktop2` is not under `~/Desktop`): messages and permissions work, git, files and attachments do not, and
  why. A column with the session banner shows no list banner. While the server does not answer there is no folder
  banner.
- **Filter segments over the list (`Views/List/ListFilterBar`, `Model/Navigation+ListFilter`):** one row under the
  navigation bar and the banners (a notice about the app comes first), in the list's top inset: All · Needs You ·
  Working · Unread, each a glyph with its count (`ListFilterBar.glyph`: a list, a question bubble, a bolt and a check
  mark); the word is what VoiceOver says and the pointer's tip (`pointerTip`). Option+Cmd+1…4 choose the segments
  in this order from the app menu while the list is on screen (`RarogCommands`); Option+Cmd+0 turns the Active only
  mode (below) on or off under the same condition. Under the
  pointer a segment gets the hover fill without a rim (`Palette.hoverFill`) and its glyph lights to `--text`. A session belongs
  to a segment by its dot (`AppState.listFilterContains`): Needs You is waiting or failed; Working is working, also a working background
  task; Unread is a fresh result whose dot pulses (`AppState.freshResult`). So the segments never overlap, a result
  marked unread by hand (a still blue dot) is in no segment but All, a result held on the list after it was read is
  not Unread (its tone is quiet), and an unread result with a working background task counts under Working. A
  coordinator's thread with a merge state belongs by it alone (`SessionSummary.threadMerge`): ready to merge in Needs
  You, merging in Working, merged in no segment but All; a standing thread keeps its coordinator row above it
  (`AppState.projectTree`). Counts
  take every session, also in folded projects; Needs You is amber (`PaletteTokens.filterCountWait`: `wait`, deeper
  in the light theme so a small digit's anti-aliased pixels keep 4.5:1 on the selected fill), Unread blue
  (`PaletteTokens.filterCountUnread`: the unread blue, deeper in the light theme); any other count takes its glyph's
  ink, `--muted` at rest and `--text` on the plate or under the pointer. The four segments share one capsule track,
  a flat control on the list's ground, no glass: the track in the control fill (`ctl`) of the box beside a session
  and of the phone list while the list stands alone (`ControlGround`), the chosen segment on one plate that slides
  under it on a new choice (`Motion.Move.segmentPlate`, still under Reduce Motion), `ctlOn` laid over the track's
  fill in the dark theme (`PaletteTokens.segmentPlate`), with the selection rim and the glyph and count in weight 600,
  4 pt inside the track and 2 pt from its neighbours, so the plate is one segment of the track
  (`ListFilterSegmentWidths`, the inset and gap of every segmented control); track and targets are 44 pt tall. The
  track stands 12 pt from the column's sides (`ListFilterBar.glassEdge`), 8 pt under the navigation bar
  (`ListFilterBar.barGap`) and 6 pt over the header block's lower edge (`ListFilterBar.edgeGap`), with no
  background around it: the header block's own surface (`ListEdgeSurface`) is the list's ground at rest and glass
  while the list is scrolled up, on a Mac too, where the iOS app gets no scroll edge effect. The Inbox circle stands
  on the track's right in the same row
  (`SessionListView`). The top inset (banners and this row together, so the
  opaque row never covers a banner) rises 4 pt into the empty space the navigation bar leaves under the title
  (`ListFilterBar.rise`), so the plates stand close under it without touching it. The segments share the track's
  width equally (a segment whose content is wider than an equal share keeps its width), so the row fits
  without scrolling; only when even the glyphs do not fit it scrolls sideways instead of truncating. It stands from
  the first frame: on the skeleton and on an empty list the segments are disabled and the counts muted, so the list
  appearing does not move the top inset. A list with no session but an open project's card is not empty
  (`AppState.listFilterReady`): the segments stay tappable, so a segment chosen before the last session closed can
  go back to All, where the card stands. VoiceOver hears a "Filter" group and segments such as "Needs You, 4" with
  the selected trait. The filter is a parameter of the tree,
  `AppState.projectTree(collapsed:pinned:filter:held:expanded:hidesIdle:)`; `RarogNavigation.treeRows` gives the rows to the list and to
  the anchor's announcement on a fold (`ProjectTreeRows.toggle`), so both see the same rows. Under a segment other than
  All an agent row stands when the unfiltered tree shows it and it belongs to the segment, is held, or is the
  selected session (`AppState.listSelection`; recently opened rows are not kept). Held rows are the segment's sessions
  shown under the current segment choice: a row that leaves the segment (an agent finishes, a permission is answered)
  stays until another segment is chosen, the active segment is tapped again or the app goes to the background, so no
  row disappears under a finger. Order never changes; a header stands only over a project with a visible row, and its
  "collapsed, N of M shown" counts the filtered rows. A segment with no visible member starts the list with one sentence
  row (`ProjectTreeRow.emptyFilter`, a tree row, so the collection's items stay the tree's rows), with any held or
  selected row under it; All on an empty list keeps the list's own sentence. The chosen segment and the held rows live
  in memory only: the app always starts on All, because a forgotten filter would hide sessions without a trace.
- **Active only mode (`Views/List/ListHeader`, `Views/List/IdleHiddenRow`, `Model/Navigation+ListFilter`):** All
  without idle sessions, chosen by the human and kept across launches (`RarogNavigation.listHidesIdle`,
  `setListHidesIdle`). A session is idle when `SessionSummary.isListIdle`: its list rank is above 2 (a read result,
  idle, done, a merged thread), except a wait on a background task, which stays as an active row, still quiet. Under
  All the mode drops idle rows (`projectTree(…hidesIdle:)`); a held or selected idle row stands until a gesture
  releases it (a mode switch, a segment choice or a tap on All, the app going to the background), as under a segment.
  A collapsed coordinator stands as one row while it or a thread is not idle; a project with only idle sessions drops
  with its header unless it has terminals, and a card without sessions stays. Other segments, their counts and rows
  do not change; All's count becomes the active sessions (`AppState.listActiveCount`). Two traces keep the mode from
  hiding sessions unseen. The list bar's title reads "ACTIVE (N)" instead of "AGENTS (N)" (the bar sizes its circles
  and margins by the wider of the two, `ListHeaderTitleText.sizing`; VoiceOver hears "Active, 5 of 13"), and the list ends with a row
  "N idle hidden · Show" (`ProjectTreeRow.idleHidden`, N = `AppState.listIdleCount`), one button that turns the mode
  off, standing the gap between cards below the card above (`ProjectTreeRowLayout.gapAbove`), so its pointer plate
  does not touch that card; with no active session the mode's sentence row stands above it. A tap on the title opens a system menu: "All
  Sessions · N" and "Active Only · N" with the second line "Idle sessions hidden", the current one checked. A chevron
  after the title says it opens a menu where it fits: the title, a 4 pt gap and the chevron keep the title's 16 pt
  before the first button (`SessionListMetrics.headerChevronFits`); otherwise the title stands without it. On a
  folded foldable the same menu is the first item of the vertical strip, labelled with the title
  (`ListStripItems`).
- **Jump pill (`Model/ListJumpPill`, `Views/List/ListJumpPillTracker`, `Views/List/ListJumpPillView`):** a capsule at
  the bottom or top edge of the list says how many agents stand below or above the visible part (under the bar, the
  filter segments and the banners, above the footer card) that need the human or work: waiting, failed, with an
  unread result (a pulsing dot, or the still dot of a result marked unread by hand) and working, a wait on a
  background task included. Idle agents (a read result, idle, done) and merged threads count nothing, so a side with
  only them has no pill and an idle row is never the target. The pill names only the waiting and the failed ones
  (`ListJumpPill.named`, by the agent's dot): `3 below ↓ · 1 failed`, `12 below ↓` when none waits or failed, or for
  one agent in a row its state when it has one and its name (`1 waiting below ↓ · rotate keys`, `1 below ↓ · tidy
  config`, the tree row's `SessionRowModel.treeTitle`); a row that stands for one counted agent other than its own
  (a quiet folded coordinator over one working thread) shows no name. An agent row counts its agent; the
  header of a collapsed card counts, at its own place, the card's agents its rows do not show: the header's aggregate
  (`ListJumpPill.Row.folded`) less the rows the card keeps on screen (the selected row, the coordinator kept above a
  selected thread), which count themselves, so no agent counts twice; a kept idle row takes nothing from it, and
  rows and the aggregate read the same dot tone (`SessionSummary.statusTone`), so collapsing a card keeps the count;
  one agent in a collapsed card shows no name.
  A folded coordinator's row in an expanded card counts itself and its threads by their states
  (`ListJumpPill.Row.threads`, its dots line's `CoordinatorRowModel.groups`, so the pill takes the coordinated rows)
  less the thread rows standing under it, so on the unfiltered list unfolding it keeps the count, and a row standing
  for several agents shows no name; under a segment it counts every thread its dots show, also those the segment
  hides, so there unfolding it lowers the count; in a collapsed card it counts only itself, as its threads are in the
  header's aggregate. The aggregate does not follow the filter segment, so under a segment a collapsed card counts
  every counted agent its dots show. An expanded header and the segment's sentence count nothing. The rule takes the
  filtered tree rows (`ListJumpPill.Row.init(_:)`), the ids the collection holds
  and the collection's frames: a row is on screen when half of the smaller of its height and the visible part's lies
  in the visible part; a counting row off screen is below when its center is under the visible part's center; on a
  side that has a pill, counting rows the pill would cover count too, so a row visible just over the footer does not
  call up a pill over itself. The capsule stands 11 pt from its edge (`ListJumpPill.edgeGap`; the 44 pt touch frame's
  own air counts toward it, `ListJumpPill.frameOffset`). The height both rules take is the pill's band at the current
  text size: the gap and its touch frame around as many lines as its text may take (`ListJumpPill.band`), measured on
  a hidden empty text in the capsule's style (`ListJumpPillTallest`), also before any pill shows.
  The frame of the pill on screen never feeds the count: it follows the text, the text follows the count, and at
  accessibility sizes a pill with a name takes two lines and a pill with counts one, so a
  row at the edge would go in and out of the count on every layout and the app would freeze. A one-line pill at
  those sizes therefore also counts a row about one line above it. The target is the nearest row off screen that
  stands for a waiting or failed agent: its own row, the header of the collapsed card that hides it, or the row of the
  folded coordinator over its thread (a row under the pill does not count, as it stands on screen); only when that
  side has none, the nearest counting row off screen, an agent row or a collapsed card's header.
  `ListJumpPillTracker` counts on every layout of the collection (a scroll, new content, size or safe area, through
  a helper view laid out after the collection), on every list body (a row changing state or name with the same
  ids), after the collection applies new rows, when the tallest height changes (a new text size) and when the list's
  size or safe area changes (a taller footer card or filter row); the observed result changes only when it differs,
  so scrolling redraws nothing. The pills stand only while together they cover at most half of the visible part
  (`ListJumpPill.fits`); otherwise both give way, so a finger always finds rows to drag (at the largest text in
  landscape a pill is about as tall as half the visible list). A pill that gives way keeps its count and stays in
  the layout, but is not drawn, takes no touch and is hidden from VoiceOver; at regular text nothing changes. It
  hears the collection through
  `TreeListAnchor.addRecipient`, the same report `TreeReturnScroll` hears.
  The pills are overlays on the list inside its safe area: "below" its 44 pt touch target on the footer card, "above"
  at the top edge, the lower capsule centered inside; they change no inset or margin. The capsule hugs its text (10 pt
  over and under it, at the ends its radius, so the air looks the same on every side), on its own glass
  (`Theme/PaletteTokens+JumpPill.swift`): in the dark theme `#1E1E22` at 55 % over a thin material, a white sheen from
  3 % at the top to 1 %, a white 7 % rim with a white 8 % line along its top edge, a soft black 30 % shadow 2 pt down
  with a 4 pt blur; in the light theme `surface2` at 48 % over the material and an 8 % shadow; under Reduce
  Transparency the tint alone, opaque, without the material. Under the pointer the app's hover fill
  (`Palette.hoverFill`) lies over the tint, as on a filter segment. The count, the direction and the dot are in text
  ink, each state in its color (amber, red), the name last
  and cut at its end; at accessibility sizes the text may take two lines. VoiceOver hears one
  button with the whole sentence ("3 sessions below: 1 failed", "12 sessions below") and the hint "Scrolls to the
  nearest one." A tap centers the target, a collapsed card's header too (`scrollToItem`,
  without animation under Reduce Motion) and changes no selection. When the motion ends (the animation stops, or its
  offset stands still between two checks 50 ms apart) and the target is not on screen, because its height was an
  estimate, one correction places it without animation; a finger on the list, another segment or the target leaving
  the tree cancels it, and while the collection still holds an older tree than the list's rows it waits for the new
  rows, so it never takes the target's old index. No pill on the skeleton, on an empty list or with the list column
  hidden (Cmd+B).
- **Reveal of the screen's row (`Model/ListRevealScroll`, `Views/List/TreeRevealScroll`):** a session or terminal
  screen opened elsewhere than the list (a tab, Cmd+1 to 9, the session search, a notification, a toast, the voice
  agent) brings the row that carries its plate into view when that row does not stand whole in the visible part (under
  the bar and a drawn top jump pill, above the footer card and a drawn bottom jump pill: the pills float over the list
  without changing its insets, `ListRevealScroll.PillBands`): the list centers it between them
  (`ListRevealScroll.centered`, held within the content by the list's own insets), once per route change. A row
  already whole on screen does not move the list, and a row picked in the list itself never scrolls it: the list names
  its own writes of the route (`RarogNavigation.pickedInList`, `RouteCause.listPick`: an agent row, a terminal's row,
  New Terminal, a header that enters its project), and such a write leaves no reveal (`ListRevealScroll.pending`);
  the mark lasts for that write only, so a refused pick leaves nothing behind. A new session started from a header's
  menu opens after the server answers and counts as a route from elsewhere; when that answer comes before the
  sessions frame, the reveal waits for the new session's row while the launch lasts (`RarogNavigation.launchGrace`,
  target `ListRevealScroll.Target.launching`), and after it falls back as for any session the list does not know.
  The route change records the reveal
  (`RarogNavigation.listReveal`); the route moving to the terminal its agent stands in neither adds nor clears one.
  The row: the session's (also the agent standing in the terminal on screen); a terminal's own row where its card's
  terminals stand unfolded, else its card's terminals row, else (a collapsed card, a filter segment) its card's header
  (`ListRevealScroll.row`); a collapsed card's header then carries the plate itself (`showsTerminalSelection`), an
  expanded card's header under a filter segment does not. Nothing expands and no filter changes: the tree keeps the
  selected session standing in a collapsed card, under a segment and in the Active only mode, once the core mirrors
  the list selection one update after the route, so the reveal waits for that update before it falls back to the
  session's header; that header takes no plate, as a known session always has its row by then. Beside the
  screen in sight the list slides to the row (no animation under Reduce Motion), over at most one visible height after
  a jump measured out of sight, so no row changes height under the slide; with the drawer closed or the column hidden
  the offset is set at once, so the drawer opens on the row with no jump after it. A route that already stands when
  the list lays out its tree the first time (a launch, a restored screen) is no switch: it is spent without a scroll,
  and the list starts at its top as before. A new route while the slide to the previous row still runs stops that
  slide where it is before the new row is judged, so a row whole on screen now is not carried away; a jump pill's
  scroll in flight goes on (`ListJumpPillTracker.jumping`). Apart from those
  waits, the reveal is spent at the first
  layout that holds the rows for the route, whatever the verdict, so a refresh after it or the human's own scroll never
  brings it back; it stands aside while a finger moves the list or `TreeListAnchor` holds a reading, which keeps a
  whole selected row in place. Tests: `ListRevealScrollTests`, `TreeListRevealScrollTests`.
- **Inbox model (RarogCore: `Inbox`, `InboxRules`, `Reducer+Inbox`, `Selectors+Inbox`, `RarogStore+Inbox`; the screen:
  next item):** the last message of each agent's turn as one card per session, from the server's Inbox
  (`docs/implementation-spec.md`, "Inbox"). When a card stands and what counts on the Inbox button live in one file,
  `InboxRules.swift`; the server decides each card's content and its removals. The global stream always opens with
  `inbox=1`; `inbox-heads` replaces every head (reconnect, server switch), `inbox-head` updates one, and
  `inbox-removed` drops the card only when its `turnId` is the stored one. Logout, a server switch and a version
  probe without the capability `inbox` clear the cards (`inboxAvailable` says whether the server has an Inbox);
  `inboxOpened()` and `inboxClosed()` mirror navigation and survive that.
  - **Visible cards** (`inboxItems`): the head's state and the session's live state both show the card
    (`waiting-input`, `waiting-permission`, `waiting-question`, `error`, `limit-reached`, `interrupted`), whatever the
    tone, so a background command or a stopped subagent does not hide it. The head is read about half a second after a
    state change, so a session that just left its turn hides the old card until the new head comes, and a session in
    any other state (`starting`, `running`, `done`, `resumable`) hides its card at once. Newest `at` first. A card a
    person acted on stays in place (`holdInboxCard`): visible in any state, ordered by the `at` it had when the hold
    began, so a new result changes its text without moving it. A head in a visible state (its new result or decision)
    becomes the held head with its text (`InboxHold`). While its session works, the server's card is the last turn
    that ended with a result, or none after a decision in the first turn (`inbox-removed`), so a held card shows the
    last head it took and that head's text until a head in a visible state comes. `inboxClosed()` (another screen; not
    "Open session", nor the list's drawer opening or closing over that session) ends every hold.
  - **Counter** (`inboxCount`): every visible card, a received result and a held card of a working session too, so
    the badge and the Inbox header show the same number. Seeing, scrolling or expanding a card does not mark it
    received.
  - **Text:** a card shows the text read for its head's `version` only (`InboxItem.card`, `nil` while it loads). Texts
    load only while the Inbox is open: `GET /api/inbox` when it opens and after each `inbox-heads`, then one `GET
    /api/inbox/<id>` per new head version, also when the answer carries a newer version than its head. An answer of
    another version, or an empty one, does not replace a text of the current head's version (a read that answered
    late); a list text dropped that way is read again when its head comes.
  - **Removal and Undo** (`removeInboxCard`, `undoInboxRemoval`): the card hides at once and the request goes out at
    once. The removal concerns that card only, by its `turnId` and `version`: the next head of the session, also the
    next decision or the result of the same turn, shows, and the end of the Undo window drops only the removed head. A
    409 brings the card back and reads its text again, any other failure brings it back, and a 200 with `receipt:
    "skipped"` is a removal. Undo within `CoreTiming.inboxUndoWindow` (5 s, `inboxUndoable`) sends `restore` with the
    same `{turnId, version}`, after the removal's answer when it is still in flight; it shows the card again before
    the server's head, also after `inbox-removed`. The toast belongs to the screen.
  - **Decisions** (`inboxDecision`): the card's `requestId` names the pending card in the session's transcript, the
    one source of current dialogs for the session screen and the Inbox; the buttons take the existing actions
    (`decidePermission`, `answerQuestion`, `releasePermission`) and show their requests in flight. For each visible
    decision card with a `requestId`, and each card of a dialog in the pane without a card (`InboxHead.paneDialog`, by
    the head or the text), whose transcript was not loaded for the head's version, the open Inbox opens that
    session's stream without a cursor, takes its `transcript-snapshot` and closes it: one read at a time, never for
    the session on screen (its own stream is live), at most for the first `CoreLimits.maxTranscripts` − 1 such cards
    (more would push each other out of the transcript memory), and again when the head's version changes. A stream
    that answers 404 (no stream for the session) is not opened again while that head version stays and takes no place
    in the queue, so the next card's read starts. Versions repeat, so the 404 is forgotten when the head leaves,
    changes its version or its session goes, and on every `inbox-heads` (reconnect, server switch). The buttons stay
    current without a live stream because the server changes the head's `version` with the pending card and its
    buttons. Each SSE stream holds a connection, so the Inbox keeps none open. A card without a `requestId` has no
    decision and loads no transcript. A pane dialog card has no `inboxDecision` either: its dismiss is `decideDialog`,
    which needs the signature of the transcript's pane dialog card (`herdrDialogSignature`), so the read gives the
    dismiss action and its request together. A session in a Rarog terminal has no transcript (`showsTranscript`) and
    gets no read: its card offers "Open session" only.
  - **Reply** (`replyFromInbox`, `RarogStore+InboxReply`): a result card takes a reply when its session has a
    transcript (`InboxHead.takesReply(of:)`, the session screen's `showsTranscript`); a session in a Rarog terminal
    is answered in its terminal, because the reply's echo has no stream to come back on. A coordinator's thread whose
    merge closed its field takes none either (`AppState.inboxTakesReply`: `mergeClosesField`, the thread screen's
    rule: the coordinator merges it or merged it), so nothing typed lands in a thread being merged. The reply is the
    person's ordinary send (`send(text:attachments:to:)`, no sender pair), also to a session never opened. Before
    anything goes out the card must still stand with the turn the person answered (`inboxReplyTarget`, from
    `inboxItems`); a card that hid (its session works), moved to another turn, became a decision, whose session moved
    into a Rarog terminal or whose thread's merge closed the field gives `cardChanged` and nothing goes out. A refusal
    the send would give anyway (a dialog that came while the head still shows the result) gives the send's own
    refusal. Otherwise the card is held before the request, so
    it stays in place while its session works on the reply. The entry of a session whose stream is not open waits for
    the opening before any deadline, where the transcript snapshot reconciles it (`native/Rarog/docs/rarog-core.md`).
  - Tests: `InboxModelTests`, `StoreInboxTests`, `InboxClientTests`; the fold of a long card: `MarkdownFoldTests`.
- **Inbox screen (`Views/Inbox/`; the rules in `Model/InboxCardModel.swift` and `Model/Navigation+Inbox.swift`):**
  - **Button** (`InboxButton`): the tray glyph in a 44 pt circle of the control fill (`RoundIconButtonStyle` on the
    filter row's `ControlGround`) on the right of the filter track, apart from it because it opens a screen instead
    of filtering, only while the server has an Inbox (`inboxAvailable`); no row of its own. The counter
    (`inboxCount`) is an amber badge over the circle's top right (`PaletteTokens.inboxBadge`, digit `inboxBadgeInk`);
    no badge at zero. The name is the pointer's tip and what VoiceOver says. The open Inbox has the selected fill
    with the selection rim. A tap opens `Detail.inbox`.
  - **Route** (`Detail.inbox`): the screen stands in the right column on the iPad, without the inspector (Cmd+I opens
    nothing) and without the session's status line, tabs and icons. The header title is "Inbox" followed by the number
    of cards on the screen (`HeaderTitleSlot.count`: every standing card, not the button's counter), in quiet
    monospaced digits (`muted2`), none at zero; VoiceOver reads it as "7 cards".
  - **Cards** (`InboxViewController`): a UIKit list, one cell per session in the order of `inboxCardModels`, the card
    drawn by SwiftUI (`InboxCardView`) on the `surface` block. The header is the list row's model (dot, "project ·
    session", state word and clock) with "Open session" (↗) and "Remove from Inbox" (✓) on the right, 44 pt each,
    the glyph in full text under the pointer and the name in a pointer tip. The
    message is the transcript's markdown (`InboxMessageText`); a long one shows the fold of `MarkdownFold` (the agent's
    "TLDR:" summary, or the first paragraph without one, the row "N more lines · Show all" and the "To you:" block
    with the transcript's question stripe); an expanded card stays expanded until the Inbox screen is built anew;
    three skeleton bars while the text loads; a message the server cut says so above it. Under
    the message: a decision card with buttons takes the transcript's permission card (`PermissionCardView`,
    `InboxDecisionHost`); a dialog in the pane without a card takes "Open session", and above it the transcript's pane
    dialog card (dismiss with Esc; the live dialog card with its keys when the server sends it, Enter and Esc holding
    the card in place) once the transcript read gave it, by the session screen's rule (`herdrDialogShown`,
    with its grace before the card; the footer renders once more when the grace ends); a decision whose buttons are
    not known here takes "Open session"; a result takes the reply field, or "Open session" when its session stands in
    a Rarog terminal or its thread's merge closed the field (`AppState.inboxTakesReply`); a stop takes nothing. A
    result of a coordinator's thread whose head carries `merge` stands the thread screen's ready card
    (`MergeCardView`) between the message and the reply field while the fresh list has the
    thread `ready` with its coordinator on the list (`Model/InboxMerge`, `MergeCards.listed`; the numbers come from
    the thread's merge state). The thread's own transcript is not needed: after a start from the cache a thread never
    opened waits for it, and the Inbox reads none for a result card; the thread screen still waits for it
    (`MergeCards.make`), because its own stream brings it in a moment. A coordinator not fresh yet mutes Merge and is
    read before the prompt goes, as on the thread screen. Its Merge takes two taps: the first arms it for 5 s (the
    window of the armed close of a tab), the button says "Sure?" and VoiceOver hears "Activate again to confirm the
    decision."; a second tap within the window holds the card in place
    and sends `Merge: <name>` with the head's name to the head's coordinator; after the window the button is Merge
    again. The arming belongs to the card and its checked commit, and the second tap reads the state, so a thread that
    left `ready` sends nothing. While the coordinator takes no message the tap neither arms nor sends: the line under
    the card says where to act, as on the thread screen.
  - **Reply field** (`InboxReplyFieldView`, `InboxReplyHost`, the pure state in `Model/InboxReplies`): one to six lines,
    the dictation mic, the voice agent button (where the app offers it) and ↑ (44 pt each) under a result card's
    message. Its text is the session's draft (`ComposerDrafts`, the draft the session screen's field takes): read
    without taking it when the field first shows (`peek`), so a field left untouched leaves a waiting text and its
    reason to the session screen; written after a typing pause, on ↑, before "Open session" and when the screen
    leaves, with the session's unsent attachments, which the field does not show.
    The write replaces the draft, so before each one the field takes the texts that came into the draft after its
    read (a send that came back, a late queue take-back) on top of its text, as the session screen does, with their
    reason when it is a new one (`ComposerDrafts.takeWaiting(for:after:)`, `InboxReplies.placeWaiting`); the first
    write takes the draft over. Each field is read again after the screen comes back, so a draft the session screen
    changed in between shows. The first character records the turn the card shows; ↑ sends with that turn
    (`replyFromInbox`) and empties the field.
    A reply that did not go out comes back on top of the field with its reason while the card still has the field on
    screen ("The card changed before sending…" or the send's sentence, by `MessageSendRecovery`), now answering the
    turn shown; otherwise the text goes to the session's draft with the reason, also when the person left the Inbox
    and the screen let the host go before the answer. A card that lost its field before the answer (it hid or became
    a decision) first writes what the person typed after ↑ to the draft, typing pause or not, and the reply's text
    stacks on top of it; a field no longer there writes nothing.
    **Dictation** (`InboxDictation`, the field as its target in `Model/InboxDictationTarget`): the mic records straight
    into the card's field by the dictation route (`RarogStore.dictationRoute`): the asking route opens the Dictation
    sheet and records nothing, the system's speech recognition or Soniox record; a second tap ends the recording with
    its last words in the field. One card records at a time, the dictated text goes at the end of the field like typed
    text, and the line under the field says the recording's state or why it stopped. Every change of the field during
    a recording (typing, a reply that came back, a text waiting in the draft) is a new starting point, so the next
    words neither write over it nor double it. ↑ during a recording ends it, waits for the last words and sends the
    whole text once; ↑ stays enabled while the field records. The background ends the recording and writes the field
    to the draft at once; leaving the Inbox, "Open session" and another place taking the microphone make the
    hypothesis the field's text and write it to the draft. While the card's own voice conversation runs or connects,
    the voice strip stands in the row's place, so the dictation mic is not there and does not end the conversation;
    a conversation started during a recording takes the microphone and the hypothesis stays in the field. A recording
    whose card loses its field (the card hid or became a decision) keeps writing into the field the host still holds,
    which goes to the draft, until its end; a reply's outcome that lets that field go ends the recording first, with
    the hypothesis as its text. A thread the coordinator starts merging, or merged, closes its card's field at once,
    as the thread screen closes its own (`InboxScreen` hands the closed cards to `InboxReplyHost.mergeClosed`): the
    recording ends with the hypothesis as the field's text, the field goes to the session's draft, and the mic of a
    field closed since it drew records nothing.
  - **Voice agent** (`InboxVoice.swift`, the owner `VoiceAgentInboxConversation`, the strip's state and the
    block's shown text in `Model/InboxVoiceStrip.swift`): with the voice agent offered, a result or decision card of a
    session with a transcript has the waveform button (44 pt ring, like the mic) in its bottom row, also as a VoiceOver
    action of the card: in the reply row between the mic and ↑, in a row of its own under a permission card's buttons
    (never inside `PermissionCardView`, which the session screen shares), and on the right of "Open session"
    elsewhere. It is dimmed to 40 % while another card's conversation runs.
    - **Voice strip.** While the card's conversation runs or connects, that bottom row becomes the strip: four bars from
      the conversation's levels (`VoiceAgentBars`, still with reduced motion), the state sentence of the session
      screen's status row (`UICopy.voiceAgentStatus`) on a tint of the state's color (`VoiceAgentIndicator.tone`),
      then Mute in the mic's place (the microphone turned off shows the slashed mic in the error tone) and End filled
      with the state's color with the bars in it. Mute and End are also VoiceOver actions of the card. After the end
      the reply row comes back, and the end sentence stands under the card's bottom row until a tap; one of a card no
      longer on screen shows as a notice.
    - **Prompt block.** On a result card the agent's prompt stands in its own block above the strip ("Prompt for the
      agent", on `surface2`), its text plain in the text's ink; nothing reads it aloud. Edit turns the same block into a
      text field with the agent's text and an amber frame ("Edited · send with the button"), Cancel goes back to the
      agent's text; Send (amber) sends the block's text, the edited one while editing, and is dimmed while a send is
      in flight or the text is blank. While the edited text goes, the block keeps showing it under the edited label. A
      send that comes back leaves the block with its text and the reason under it in the error tone. A decision card
      has no block. Mute while the conversation connects shows at once and holds once it runs.
    The conversation itself: `docs/companion.md`, "Conversation from an Inbox card".
  - **New cards above** (`InboxNewCards`): when the screen is not at its top, a new card does not move it (the first
    visible card keeps its place on screen) and the pill "N new ↑ · 1 waiting, 1 unread" stands over the cards in the
    list pill's look; a tap scrolls to the top, and reaching the top clears it.
  - **Removal:** "×", the swipe to the left on the iPhone (trailing action "Remove", a full swipe removes), the
    VoiceOver action, and ⌫ or forward delete on the card with the keyboard focus all take the same path
    (`InboxScreen.remove`): the card goes at once, the request goes out, and the toast "Removed “…”" offers "Undo" for
    the Undo window; a removal or an Undo that did not happen says why in a toast. The keys are not repeatable and are
    not the Inbox's while a field is typing, a sheet or a drawer stands over the screen (also the list's drawer on its
    way open from a lift, `RarogNavigation.drawerCoversScreen`) or no card has the focus
    (`InboxCardModel.keyRemovalTarget`). A card takes the keyboard focus (Tab, arrows) and shows it with the decision
    cards' ring (`CardFocusRing`), because the cell's background is clear.
  - **VoiceOver:** each card is a container with the header as a heading and the actions "Remove from Inbox", "Show
    all" (while folded) and "Open session", so nothing needs a gesture.
  - **Empty:** "Nothing new" and one sentence under it, from the left like the empty transcript.
  - **Phone:** at a narrow width the list is a drawer, so the Inbox is one screen of the detail column, as on the iPad:
    "Open session" replaces the Inbox, and the Inbox button in the list (in its drawer at a narrow width) brings it
    back. The Inbox origin (`InboxOrigin`) keeps the holds while the session opened from a card stands, also once a
    Claude session in a Rarog terminal takes its terminal's route (`settleHostedRoute`) and when that session is
    picked again in the list; another screen ends them.
  - Tests: `InboxScreenTests` (UIKit: button, cards, decisions, pill, removal, keys, header number, the phone's
    drawer, reply field), `InboxCardModelTests`, `InboxRepliesTests`.
