# Design brief — Rarog

> This brief describes the look of the native app (`native/Rarog`), Rarog's only client. Rarog follows Claude Code
> sessions that run in panes of herdr, a terminal multiplexer on the computer that runs the Rarog server. The brief
> states the rules; the code holds every value and is the source when the two differ: colors in
> `RarogUI/Theme/PaletteTokens.swift` and `Palette.swift` (the color table below copies them), radii in
> `Theme/Radius.swift`, pointer looks in `Theme/PaletteTokens+Hover.swift`, the tab bar in
> `Theme/PaletteTokens+Tabs.swift`, list spacing in `Model/SessionListMetrics.swift` (paths under
> `native/Rarog/Packages/RarogUI/Sources/`). Token names here (`--wait`, `--surface`…) are role names; in Swift the
> same token is `wait`, `surface`, `muted2` (`--muted-2`), `text2` (`--text-2`). Where the app departs from a rule on
> purpose, a code comment says so.

Direction: **a night-time control instrument**, not a chat. People check the app often, one-handed, in a dark room,
so the dark theme is the primary mode. The main screen has one job: answer "is any agent waiting for me?" in under
2 s.

## Core principle

**Color = state, not decoration.** The interface is achromatic (neutral black and white); colors carry the meaning of
session states. Buttons have no accent color of their own: contrast, fill and outline set them apart. Only Resume on
the state card and Send in the message field, while there is something to send, have the accent
(`docs/design-controls.md`, "Message field"). So amber next to a session (the dot, the tab mark, the decision card,
the Scroll to Decision button) means
"someone is waiting for you". Outside a session amber carries only warnings: the hourglass of a subagent that has
waited long on its own command (the stage line of a session row and the Background section), `auto` mode (the
mode pill, the new session form), the warning threshold of usage, a modified file in the git line, and the dot of the
dictation status row while recording connects or finishes (while it records, the dot is `--err`). Your own message
bubble follows the rule too: it sits on a tinted grey, not a color ("Colors").

**First exception: syntax highlighting.** The `--hl-*` tokens apply in exactly three places: inside a code block, on
a tool card with a shell command (the collapsed `Tool: target` line and the expanded input), and in the command block
of a permission card with `inputKind: 'shell'`. The limit is structural, not a convention: the colors come from one
scanner only (`RarogUI/Markdown/SyntaxHighlight.swift`). The server sets `inputKind` only when the card text is
literally a shell command, so dialog lines from the screen, a plan and a command the server shortened with a
truncation footer (`clipForDisplay` in `server/src/drivers/tool-text.ts`) stay in one ink. On a permission card the
colors stay inside the command block, never on the header, the buttons or the screen excerpt. Code blocks and tool
cards are machine surfaces: no state dot or decision button sits on them. Under a pending decision tool cards lose
their colors, because the dimmed transcript keeps 7:1 only with plain ink. The hues (violet, cyan, blue, muted green,
ochre) differ on purpose from `--wait`/`--run`/`--err`, so a neighbor never poses as a signal; `--run`/`--err` enter
only on the `+`/`−` lines of a ```` ```diff ```` fence, as in an `Edit` card. Light shades keep ≥ 4.6:1 on every code
surface (`PaletteContrastTests`).

**Second exception: the question stripe in the transcript.** An agent's question to you (a paragraph that starts with
a bold `Do Ciebie:` or `To you:`, to the end of the text block) stands behind a `--wait` stripe. In the transcript
that amber means "a question to you", on answered questions too: the app does not track answers, and questions are
not always answered at once. The exception covers this transcript ornament and one list marker: a session list row
whose agent's question waits for you (no message from you since, `SessionSummary.ownerTurn`) has a short bar in the
same amber right before its clock (see "Layout"). The tab and push notifications have no "asks" state. The look of the
stripe: "Turns in the transcript".

## Tokens

### Colors

Dark is the primary mode; light follows the system setting. The table copies `PaletteTokens.swift` (`--border` and
`--accent`: `Palette.swift`); when the table and the code differ, the code is right. The tokens of the shared
controls and their grounds (the list box, windows, selection rims, hover) are in `docs/design-controls.md`, "Colors".

| Token | Dark | Light | Role |
| --- | --- | --- | --- |
| `--bg` | `#0A0A0A` | `#F2F2F7` | screen background (neutral black, not `#000`) |
| `--sidebar` | `#111111` | `#EDEDF2` | not drawn: the list and the inspector stand in boxes (`docs/design-controls.md`) |
| `--surface` | `#171717` | `#FFFFFF` | cards, banners, the command suggestions |
| `--surface-2` | `#1C1C1C` | `#F7F7FA` | raised: pills, selection plates |
| `--stacked-plate` | `#1C1C1C` | `#FFFFFF` | not drawn: the stacked list's rows stand on project cards |
| `--input` | `#141414` | `#FFFFFF` | command block and screen excerpt on a card |
| `--composer-rest` | `#111111` | `#F7F7FA` | the model and mode pills in the field card |
| `--mic-plate` | `--text` 14 % | `--text` 10 % | the dictation microphone's plate (over `--composer-rest`) |
| `--mic-plate-live` | `--err` 16 % | `--err` 12 % | the microphone's plate while recording or muted |
| `--border` | white 8 % (22 %¹) | black 10 % (25 %¹) | hairlines, outlines, separators |
| `--text` | `#F5F5F5` | `#1C1C1E` | primary text |
| `--text-2` | `#CCCCCC` | `#36363C` | secondary text |
| `--prose` | `#D4D4D4` | `#1C1C1E` | agent reply question, summary, tables, code |
| `--reply-prose` | `#B8B8B8` | `#1C1C1E` | agent reply paragraphs and lists |
| `--strong` | `#FFFFFF` | `#1C1C1E` | agent bold and headings |
| `--muted` | `#A3A3A3` | `#51515A` | metadata |
| `--muted-2` | `#8E8E93` (`#9E9EA3`¹) | `#6B6B73` (`#5A5A62`¹) | the second muting step |
| `--switch-on` | `#248A3D` | `#248A3D` | the track of a switch that is on; the only green outside states |
| `--idle-ink` | `#606067` | `#92929A` | the row of an idle agent |
| `--wait` | `#FFB454` | `#9B5700` | **waiting for you**; a long wait on a background task |
| `--wait-quiet` | `#7D5A2D` | `#B17E3E` | the owner-turn bar on a dimmed idle row |
| `--run` | `#4ADE80` | `#1C773D` | working |
| `--run-smoked` | `#328D53` | `#52966C` | waits on a background task that does not work (standby subagent, monitor) |
| `--err` | `#F87171` | `#B31B1B` | error, refusal |
| `--new` | `#7EB6FF` | `#0B57D0` | unread result, the NEW line |
| `--done` | `#71717A` (`#8E8E96`¹) | `#676770` (`#55555D`¹) | done, interrupted: silence |
| `--on-state` | `#0A0A0A` | `#FFFFFF` | ink on a full state color |
| `--accent` | = `--wait` | = `--wait` | the default action (Send, Resume) |
| `--ahead` | `#C084FC` | `#6D28D9` | commits to push (`↑3`) |
| `--behind` | `#22D3EE` | `#0E7490` | commits to pull (`↓1`) |
| `--user-plate` | `#262227` | `#E5E1E8` | your message bubble |
| `--note-ink` | `#DDB988` | `#6E4914` | project note glyph with content, scheduled-task clock (= inline code ink) |

A background in a state tone (an error pill, diff lines, the plate under an indicator) is the state token at an
opacity, not a separate color. `--run-smoked` is the exception: `--run` at 62 % (dark) and 75 % (light) over `--bg`,
stored opaque. Dark is a step below 70 % so the smoked green reads as clearly quieter than work; light stays at 75 %,
because 70 % there gave 2.91:1, under the 3:1 a state element needs. It keeps 3:1 over `--bg` and `--surface` in both
modes, and the dark tile digit keeps 4.5:1 on it. `--wait-quiet` is built the same way: `--wait` at 47 % (dark) and
75 % (light) over `--bg`, the lowest opacity that keeps 3:1 over both `--bg` and `--sidebar`. `--note-ink` is not a
state: it is the warm, muted amber of inline code, less saturated than `--wait`, and only a note glyph with content
carries it. `PaletteContrastTests` checks the
contrasts, so a token value changes together with its test. `--ahead` and `--behind` stand outside the state
vocabulary: no dot or pill carries them, and the arrow reads the same in monochrome (VoiceOver gets "3 commits to
push").

**¹ Increase Contrast strengthens three tokens of this table and nothing else in it.** With the iOS setting on,
`--border`, `--muted-2` and `--done` take the values marked ¹; every other token here keeps one value per mode, and
the default look is unchanged. The selection rims of the controls also strengthen (`docs/design-controls.md`,
"Selection and hover").
Each of the three has a strictly higher contrast against the background than without the setting, in both modes;
`--muted-2` stays quieter than `--muted`, and the resting hairline stays weaker than the hover outline. `--idle-ink`
does not change (about 2.8:1, a deliberate exception). Layers that hold a resolved `CGColor` (the message field, the
command suggestions, markdown rules) and the markdown cache follow the setting without a new configuration
(`PaletteContrastTests`, `ThemeChangeTests`).

**The user bubble (your message) sits on plum grey** (`--user-plate`: the plum `#322C34` / `#E0D9E1` at 70 % opacity
over the transcript background). A sent prompt is not a state, and amber, green, red, blue, violet and cyan already
have meanings, so the bubble gets a tinted grey (chroma ~4). Its hue is close to the violet of `--ahead`. That is
accepted, because the `↑` commit arrow stands only in the session header and the project list, never in the
transcript; a cool grey would instead sit on the blue of `--new` and of links. Against a code block (`codeBlockFill`)
the bubble differs in lightness barely (1.10:1 dark, 1.04:1 light), so shape and type (prose, not mono) carry the
rest. The quote bar above the transcript wears the same plate.

### Typography

- **Mono** (the system `.monospaced()` face) is the machine's voice: state labels, timers, the branch and git
  counters, commands, tool lines, section labels (uppercase, 0.08 em tracking) except the right panel's
  ("Element types").
- **Proportional** system face: the agent's text and yours. Transcript prose uses `callout`; code in a block is
  2 pt smaller.
- Type follows Dynamic Type: sizes are system text styles. Exception: the terminal ("Anti-patterns").
- No fonts of its own: the mono ↔ proportional contrast carries the personality. The only font the app ships is the
  Nerd Fonts symbols in the terminal (powerline glyphs, program icons).
- Comparable numbers (timers, counters) use tabular digits (`monospacedDigit`).

### Layout

- Where the list stands follows the window's width (`ListPlacement`, described in `native/Rarog/docs/rarog-ui.md`).
  At a narrow width (a phone, a folded foldable, an unfolded foldable in portrait, a narrow iPad window) the open
  screen fills the window and the list is a drawer over it, opened from the list toggle in the header's top left
  corner or by a swipe from the left edge; with no screen open the list fills the window. At a wide width (the iPad, a
  large phone in landscape) the list and session columns stand side by side, with the session inspector (the
  right-hand panel) on demand. Actions sit low (the message field, decision cards at the bottom of the transcript),
  touch targets are ≥ 44 pt (exceptions: "Shape, surfaces and density"), safe-area insets apply.
- Beside a session (iPad, Mac) the list and the inspector stand in boxes on the `--bg` column ground: the `box` fill for
  the list, a fill close to the ground for the inspector ("Session inspector (iPad)"), the `Radius.box` corner, 8 pt
  from the top, bottom and outer edges of the window (`docs/design-controls.md`, "Metrics"), flush with the session
  column and with no line between the columns. The box clips what scrolls in it and carries a rim: a light inner ring, a
  dark outer line and a shadow (`docs/design-controls.md`, "Box rim"). The list's 320 pt column holds a 312 pt box; the
  rows keep their 4 pt and 8 pt margins and the 8 pt plate edge from the box's edges. Code: `ColumnBox` in
  `Views/RarogRootView.swift`. The list's drawer over a screen stands in the same box; the list alone, with no screen
  open, fills the window without a box.
- An agent row has NO state rail on its left edge: the dot carries state, and words stand only where the dot alone
  does not say enough. The row is the 9 pt dot, 10 pt of air, then one line, two at most besides the title's own
  wrap. The first line: the title in `--text` at weight 500 (an idle row: regular, `--idle-ink`), up to two lines,
  with the scheduled-task clock and a state-only row's engine tag (`codex`, `agy`) or a Google Vertex conversation's
  tag (`Vertex`) right after it; at the line's
  trailing end the clock (`11m`) in `caption` mono with tabular digits, on the title's first baseline. The clock never
  wraps and never ends in an ellipsis: the title gives way. A row without a clock has none. The words of work and of
  a result (working, working in the background, done, idle, discussed by voice) are not on screen: the dot and its
  ring say them. With Differentiate Without Color they come back before the clock (`working · 11m`). The second line
  stands only for what needs words, the first of: what a decision waits for (`permission: Bash · pnpm test`), a
  decision's state word until its detail arrives, a state word that stays (failed, limit reached, interrupted, to
  resume, unsupported, stuck on a command, a thread's merge word) with the stage after it, the stage alone with its
  green work dot or hourglass (`subagent: Task 1.1 capability map`, `phase 2/4 Implementation · sidebar-rows`, the
  workflow bar under it). A coordinator's thread count or the dots of its folded threads end that line after ` · `,
  and make it alone without anything else. The clock, the state word before it and the second line's leading words
  take the state's colour when the session needs a look: waiting (`--wait`, in the light theme the deeper amber of
  the project's window), failed (`--err`), an unread result (`--new`); work and calm states write `--muted`, an idle
  row `--idle-ink`; the stage stays `--muted` (`SessionRowModel.lineTail`, `secondLine`, `lineInk`;
  `PaletteTokens.rowLineState`). A one-line row is the list's 44 pt minimum row with its content centred; a two-line
  row is 52 pt, 60 pt with the workflow bar: the bar stands 6 pt under the text and as far from the plate's bottom
  edge as the title from its top one. At accessibility text sizes the title has no line limit and the line's end (bar,
  word, clock) goes under it as a line of its own that wraps. When an agent's question waits for you, a vertical bar
  in `--wait`, 2 pt
  wide and as tall as the clock's letters, stands right before the clock (or before the state word where one stands
  there), alone at the line's end on a row without a clock. On a dimmed idle row the bar dims with the row to
  `--wait-quiet`, while the row's text keeps the idle ink. The title stays as it is. VoiceOver hears the whole state
  in words: "your turn" before the state word, then the state word, the clock and the detail. A row without contact
  with its source has no marker, and neither have the session search, the Inbox, the tabs and the session detail
  (`SessionRowModel.ownerTurn`, `SessionRow`). The branch with `↑`/`↓` sits in the project header.
- List order: pinned projects first, then the rest; in both parts projects by name, alphabetically in the app language
  with numbers in natural order ("app2" before "app10"), then by path; under a project, agents from the oldest. Pins
  are kept per device. Activity and an agent's state NEVER move a project or a row: the agent dot colors answer "is
  anyone waiting?", and a folded project keeps the count of its agents by state (`ProjectCardAggregate`). The order by
  attention belongs to the session search (Cmd+K, the magnifier): with an empty field it puts first the tabs that need
  the owner.

## Signature

There is no fixed attention strip at the top of the screen: the state dot colors of the agent rows answer "is
anyone waiting?". Permissions, red ones included, are approved with a TAP: the command text is on the card, so a
press-and-hold would be friction without information; the red card and the `permission · risky` label stay. The
permission footer is one row from the left: Allow, then Deny, and a "Yes, and don't ask again…" option sits under
the pair as a tile with its VERBATIM label (wrapped, never cut).

### Decision cards: layout rules

A permission, a question, a plan and a dialog from the terminal are ONE card family with one set of rules (shared
parts: `Session/Cards/CardChrome.swift`). The principle: **a card is a translated CLI dialog**. The terminal shows a
`1. … 2. … ❯` list; the card shows the same rows to tap, with the digit in a key column.

**Plan card:** the agent asks to leave plan mode and shows its plan. The primary gesture, Approve and Return to Auto,
picks the dialog option that approves the plan and puts the session back in the `auto` permission mode. The server
sends that option as `allowAlways`; the card recognizes the plan by `subject = plan` and a present `alwaysLabel`. The
full plan stays readable before the decision. Without that option the card cannot approve: it says the option is
missing and offers Deny.

**Permission card:** Allow (filled with `--run`) and Deny (outlined in `--err`, so a denial is not louder than an
approval) are 36 pt text buttons with a 44 pt target, on one row even with the longest label on iPhone; a risky card
spaces the buttons wider. The escalating option is a quiet button after Deny, in the same row when it fits, otherwise
whole under Allow from the left: the bold start of the label ("Yes, and don't ask again", "Yes, and always allow",
"Yes, and allow", "Yes, allow reading") over the scope of the rule in small type, with `~` for the home directory and
`$TMPDIR` for the macOS temp directory. Shapes, fills and gaps: `docs/design-controls.md`, "Decision cards". No key
gives a permission, on a red card too: Allow buttons react only to a
gesture (touch, pointer click, VoiceOver action).

**Surface and header**

- **No tint, no shadow, no padding of its own.** A permission or dialog card stands in the message field's frame (its
  radius, solid
  color and edge; `docs/design-controls.md`, "Decision cards"), a question card is `--surface` with a hairline and
  the block radius; a tint would raise its weight, not its information.
  Option rows and the footer run edge to edge.
- **The header is one line**: the label, the tool, the path, the clock. Only the metadata shrinks; the uncut path
  stays in the accessibility label, and at accessibility text sizes the header becomes a stack. A question card's
  label wraps beside the clock and is never cut.
- **The label comes from ONE vocabulary** (`UICopy+Cards`, in the `Eyebrow` style), as `<kind>` or
  `<kind> · <detail>`: `permission · Bash`, `permission · risky`, `plan`, `question · Release M1` (a single
  question carries the CLI header in its label; a form has `question` and sections `question 2/3 · <header>`),
  `dialog in the terminal · multi-select`, `directory trust`. It shows before the content, so its form is an interface
  contract: separate strings would give a "permission" that does not say for what. On a red card the word risky wins
  and the tool name moves to the metadata.
- **Red DOUBLES the word risky** and never stands in for it: hue alone is nothing in monochrome and for VoiceOver.

**Rows and the key column**

- **Options are card ROWS** (at least 44 pt, hairlines between them), not boxes or a framed list, which would make a
  second card inside the card. The description sits under the label as a `--muted` block, so it does not drown the
  label in the wide iPad column; an unbreakable string (a path, a rule identifier) wraps.
- **The key column** shows the number of the n-th VISIBLE option, exactly what keys 1–9 address, NOT the number on
  the CLI screen (the card hides chrome and lifts the recommendation). Selection swaps the digit for an amber `❯`;
  multiple choice shows `[ ]` / `[x]`; a row that cannot be picked has `–`.
- **Dimming must not eat legibility**: a terminal-only option dims by COLOR and the `–` key, not by alpha, and a
  "terminal only" note says why. A dashed outline is reserved for the disabled message field, and a control that is
  not a target reacts neither to a finger nor to the pointer.

**One footer**

- **ONE footer per card.** The permission card puts Allow first from the left, then Deny; the question and dialog
  cards have the exit on the LEFT and the main action (Answer) on the RIGHT. The LABEL sets a button's width, not half
  the column: two half-width buttons would read as two equal options where one is an escape from the decision.
- **No button points to herdr**: a card that cannot be approved has Deny and a sentence, because the effect of such a
  button was on the server machine, and the phone showed nothing. The person finds the pane in herdr on their own.
- **There is NO footer where it would carry nothing** (a single single-choice question without Chat about this).

**States**

- **After a tap the card SAYS what went out, and it does not vanish in the same frame.** A status row stands in the
  footer's place (`Sent “Yes” → waiting for the screen to update`, then the acknowledgment). On the permission and
  dialog cards the footer stays in the layout, invisible, so the card keeps its height. After a 200 a consent channel
  card's status row (and VoiceOver) says only that the decision went from this device (`Sent Allow from this
  device.`), because the hook may not have taken the answer yet; the card's state line says how far the channel got.
  The permission card leaves when the server stops waiting. The question card holds the confirmation for 1.5 s. The
  next step of a form arrives only after the server reads the screen again, so the card waits up to 6 s for it
  (`QuestionTiming`). In that window no dialog in the terminal card appears: it would say that Rarog does not know
  what blocks the agent, a second after Rarog itself answered. A refusal (422) and a network error go back to the
  choice with the reason. Unpicked rows dim to 0.4: a transient state, so alpha is allowed.
- **A decision from this device leaves a quiet trace row** in the transcript once the server accepts it (200):
  `Allowed: Bash · npm test`, `Denied: …`, `Approved: plan`, `Answer: Postgres`, and for a form
  `Answers: Postgres · PWA, Swift` (questions split by `·`, values of one question by commas). The subject is the
  card's: the tool name and the command's first line, both cut to 60 characters with `…`, the same for a custom
  answer. The row stands where the decision was taken, under the last message of that moment, so new messages arrive
  below it; it does not fade like the 6 s trace of a card resolved elsewhere. It stays under the same message after
  a server restart, which numbers the transcript anew (the anchor is then the message's server time), and a run of
  tool steps breaks at it, so the run toggle never hides a step from before the decision below the row. It looks
  like a harness notice: a small
  glyph in `--muted-2` (check, cross, reply arrow) and the sentence in `--muted`, no buttons, no red, because the word
  carries the outcome. A decision that did not go through (error, 409, 410) and a decision taken elsewhere leave no
  trace row. A consent channel card gets its row only when it leaves the screen after the server accepted the
  decision, in either order of the 200 and the removal: `Sent Allow: Bash · npm test` or `Sent Deny: …`, never
  `Allowed`, because the 200 means only that the answer went to the hook; the removal leaves no "expired" trace. The
  "sent" state of a card is kept with the decision in the app's store, not in the session screen, so the card still
  says `Sent Allow from this device.` after switching sessions and back. The trace lives in the app's memory only and
  is gone after the app quits.
- The question sentence keeps the screen's line breaks. The Review your answers step is a LIST from `Question.review`
  (the server computes the pairs), one answer per line, so a label with a comma does not merge with the next. The
  Submit answers / Cancel options stay verbatim, because the choice travels by label.

**Content blocks and the screen**

- **The command block** has a cap in LINES: 10, or 16 in the wide iPad column; a plan, text to read before the
  decision, gets 20 and 32 (`CardBlockCeiling`). The cap grows with the text size. A
  `⌄ showing N of M lines—scroll the block` row appears only when the block really cuts.
- **Under a height cap the card is compact** (`decisionDockCeiling`; without a cap nothing changes): the permission
  and dialog cards keep the header (its path on one line) and the footer inside the frame and scroll the content
  between them, with the sandbox warning first; the question card does the same with its sections. A card lower than
  the cap keeps its own height. Sentences next to the buttons (a status row, an error, a lock reason) take at most
  three lines there (two for the status over a footer), cut in the middle for the status, and VoiceOver reads them
  whole. When the header and the footer together are still taller than the cap (large text, low cap), the scrolled
  content keeps its height up to a third of the cap, the header up to another third, and the footer gets the rest; each
  of the three parts scrolls inside its share, so every option, the Type your answer field, the buttons and the error
  stay reachable. A docked card is never taller than the cap (`DecisionDock.compactHeights`). A new card in the dock
  starts scrolled to the top; renders of the same card keep its scroll position and focus.
- **A card without buttons shows the SCREEN, right away.** The dialog in the terminal card and the degraded card carry a
  What the terminal shows block under the refusal reason, with a lower cap of 8 lines. It starts at the BOTTOM
  (`ScreenBlockView`, `⌃ showing N of M lines—scroll up`), because a dialog sits at the bottom of the pane: a card
  that cannot offer a decision must at least show what the decision is about.
- **With the server's live dialog field, a card without buttons becomes the terminal.** The live dialog card stands in
  its place: the header "screen dialog · live", the dialog region as monospaced text that scrolls under the finger,
  "Enter sends: <option>" with "· saves permanently" in amber for a lasting option, and the keys Esc ↑ ↓ Enter as
  44 pt capsules, with ← → before Enter when the server lists side keys (a question form with tabs). The keys
  before Enter stand on the neutral control fill; Enter is the only key filled in amber, and it is
  gesture-only; it is greyed without fill whenever
  the server does not take it, also between a key and its answer. A dialog cut at the top says so in one line, with
  "Show" for the full operation from the transcript, marked as possibly different from the dialog. A refusal before
  any key stands on a red-tinted plate where the first sentence was. A card with buttons never turns into it.

**Question text**

- **The question card shows ANSWERS, not the CLI screen item for item.** The chrome Claude Code adds to every form
  tab stays off the card: Type something (a digit in the TUI only OPENS the field, so the answer could never leave
  the phone) and Chat about this (an exit from the form, not a decision). The SERVER marks chrome with the `role`
  field (`custom`/`exit`); the card reads the field, not the text. Every other option goes verbatim, terminal-only
  items included: the card hides chrome, never the author's content.
- **The question card has an EXIT, on the card itself.** Chat about this comes back on the left of the footer as a
  quiet text button that **carries EXACTLY that label**, so the button, the send and the caption after the tap say
  the same thing. The question card does not take `Esc`, and no dialog in the terminal card can appear next to it, so
  the button may not be left out. It is absent only where Rarog does not know its digit: on a multi-question card
  and on a hook-channel card. The server answers a question card by one of two channels (`QuestionRequest.channel`):
  on the `keys` channel it types the digit of the chosen option into the pane; on the `hook` channel it writes an
  answer file that the waiting `PermissionRequest` hook process reads, and no key goes to the pane.
- **Recommendation is carried by POSITION and WORD.** An option with the `(Recommended)` / `(Rekomendacja)` suffix
  goes first with a recommended text badge (no background: on this list a background means selection), and amber
  doubles the word. The label stays VERBATIM, because the server finds the digit to type by the label.
- **A text field exists only where the text can be delivered**: Custom Answer is the last row (key `…`) of every
  question on a hook-channel card and absent on a `keys`-channel card (`customAnswer`, computed by the server),
  because a digit in the TUI only opens the field. The row has no digit: digits 1–9 belong to the author's options.
  Typed text and a selection are TWO answers to one question, and the NEWER one stays; the 2000-character cap is
  shared with the server.
- **A card without Answer says that a tap sends**, in one quiet line and as the VoiceOver hint of every option.
- **An option preview is a command block, not a picture**: the verbatim, unwrapped preview of the SELECTED option (a
  mock-up broken mid-line lies), scrollable on both axes, with the plan cap. On such a card a tap shows the preview
  and Answer sends; a choice without a preview has no block.
- **A note to the choice** is a field under the preview, only with `notes: true` from the server (cap 8192
  characters); it survives a change of choice, goes with Answer, and a refusal (422) keeps its text.

**Keyboard and app frame**

- **A hardware keyboard over a decision card**: `1`–`9` pick the n-th VISIBLE option of a question and `Enter` sends
  the question's answer; on a permission card no key approves. `Esc` with focus on a permission card or a dialog in the
  terminal card means Deny and only that. With focus on a question card Esc does nothing: it is not a decision
  there, and focus in the transcript also keeps Esc from interrupting the turn. Focus on cards is visible (a ring).
  Without card focus, digits and `Enter` go to the first pending question card (with the dock, the docked one); focus
  elsewhere takes them away, so
  `Enter` on a button stays its native activation. A digit in a text field is text, a modifier hands the key to the
  app (`Cmd+1` is the project's open session), and a held key is not a second decision.
- **Two questions on one card** are split by more space than a question and its own options.

## Motion

Minimal and deliberate. Where the list is a drawer (a narrow width) a new screen replaces the open one in place, and
the list's drawer slides in from the left edge over the dimmed screen and out past it (`surface`; under Reduce Motion
it fades). Beside the list column (a wide width) only the inspector moves: opening or closing it, its box slides in
from the right edge or out to it (`surface`, 0.42 s), while the session column takes its new width at once, at the
start of the move, so the transcript is laid out once and its text does not re-wrap during the slide; opening, the box
slides over the freed ground, and closing, it slides away from over the widened column. Under Reduce Motion the box
fades instead. A session switch with the inspector open, a drag of its edge and a new column width change it at once,
and the list column has no motion of its own (`PanelMotion` in `Views/MainSplitView.swift`). On a phone the
inspector's drawer slides in from beyond the screen's right edge and leaves past it, safe area and shadow included, so
the slow end of the move is off screen (`InspectorDrawerMotion` in `Views/Inspector/InspectorDrawerMotion.swift`).
A swipe from the right edge and a rightward drag on the open drawer move its box along the same path under the finger,
the dim deepening or fading with it; on the lift the box settles open or closed from where it stands, with the same
curve, as the list's drawer does.
The activity row's glyph ticks once when the session's own stream brings an event, and while
dictation records, the wave after its sentence in the field card's band is a moving history of the voice level: each
microphone frame (100 ms) adds a bar on the right and the older bars slide left, a bar's height follows the frame's
loudness in decibels, and a frame under the silence threshold is a dot, so silence is a flat line of dots (under
Reduce Motion the bars stand still; `VoiceWave` in `Session/Voice/VoiceWaveView.swift`); nothing in the activity row
moves on its own.

The state dot in the list moves once when its state changes: the old colour shrinks to a point (`dotFadeOut`,
0.16 s) and the new one grows back with a slight overshoot (`dotGrow`, 0.34 s after 0.14 s); entering "waiting" adds
one ring of `--wait` that spreads 9 pt past the dot and fades (`dotRing`, 0.9 s), so the eye finds the row. Back to
work is quiet, without the ring. The dot keeps its size and place, so the row does not move, and the row itself gets
no flash. A change from or into a row without live data stands still, so a list back from the cache does not move
every dot at once, and so does the first appearance. Under Reduce Motion nothing scales and no ring runs: the new
colour cross-fades over the old one (`StatusDotChange`, `StatusDot` in `Views/List/StatusDot.swift`). A fresh
unread result has a ring around its dot: a 1.5 pt stroke in the dot's colour, 4 pt outside the dot, whose opacity
breathes 0.15 → 0.8 → 0.15 in 3 s, ease-in-out (`dotBreath`, 1.5 s each way), without changing size. Under Reduce
Motion there is no ring (`FreshResultRing`).

**The transcript does not animate layout.** Disclosures in the transcript (a tool card, a collapsed step series, a
long prompt) change the layout in one step, and an agent delta moves nothing by itself. The step may not take away:

- **the pin to the bottom**: growing content does not unpin a pinned transcript (threshold 40 pt from the bottom);
- **the spot under the finger**: an unpinned transcript keeps the changed element in place (the series disclosure,
  the top of an unfolded prompt, the button of a collapsed one).

Outside the transcript disclosures animate briefly (0.16–0.25 s): projects in the list tree, the inspector's
directories and changes, diff sections, the note conflict banner. The keyboard and VoiceOver unfold by the same path
as a finger: the disclosure state is the truth, not the animation. Reduce Motion turns off disclosure animations and
the scale of the activity glyph's tick (its fade stays); progress stays, because it is information.

The shared controls take their curve, durations and Reduce Motion rule from `Motion`: `docs/design-controls.md`,
"Motion".

## Interface voice (copy)

The app speaks English and Polish and follows the device language; any other language falls back to English
(`docs/localization.md`). The English copy follows Apple's HIG Writing. Screen and sheet titles, buttons and menu
items use title case, with a plain verb first: Allow / Deny / Resume / Stop / Try Again / New Session; the Polish
copy keeps Polish sentence case there. Everything read as a sentence (messages, banners, toasts, empty states) uses
sentence case. State words are lowercase human words: waiting for permission, working, interrupted ("Session
interrupted." with Resume), plan limit ("Plan limit reached. Try again after 14:00."). Errors say what failed, then
what to do next: "The server isn't responding. Check Tailscale." The app never speaks in the first person: progress
is a verb with an ellipsis (Connecting…). An empty transcript says "Tell the agent what to do." from the LEFT, where
the transcript content starts: it is the first line of the conversation, not a poster in the middle of the window.

## Visual direction

Neutral black, hairlines instead of frames, the density of a work tool and a single message field card. What the
direction does not cover: at the end of this section.

### Turns in the transcript

**No role labels.** The bubble and the turn rhythm make a prompt easy to find (more space above a prompt than between
prompt and reply, prose line height 1.5). The bubble sits on the LEFT, where reading starts on a 13" iPad in
landscape, as wide as its content, at most the readable measure, with its time next to it or under it. VoiceOver hears the role
("You:", "Agent:"). There is no button to copy a whole reply: text is copied by selection, a code block by the icon
in its bar. Details: `native/Rarog/docs/rarog-ui.md`, "RarogUI: how it draws".

**Prose at a readable measure.** Paragraphs, lists, quotes and headings end at the line of the widest bubble (47.5 em,
or 38 em in Relaxed spacing), because in an
iPad column in landscape a line would otherwise have 150–190 characters. Code blocks, tables, tool cards and diffs
keep the full width; on iPhone and in a narrow window the limit is off. Settings → Text Size offers Full Width per
device, which drops the limit for agent replies; the prompt bubble keeps its own. Details: `native/Rarog/docs/rarog-ui.md`, "Prose
width".

**Relaxed spacing scales the gaps, not the type.** Settings → Text Size → Transcript Spacing offers Relaxed per device
for more air: every gap between elements (turns, voices, paragraphs, lists, headings) grows by one factor, 1.25, so
the rhythm keeps its order, and the side margin grows with the column (20 pt on a phone, up to 32 pt in a wide iPad
column) while a phone line keeps at least 97% of its width. The message field, the dock and the state card move in to
the same margin, so the foot lines up with the transcript. The readable measure narrows from 47.5 em to 38 em (about 82
characters at 16 pt instead of about 103 on a wide iPad), for the bubble and the quote bar too. The font size, the 1.5
line height and the insides of bubbles, code blocks, tables and tool cards stay, because they belong to the element,
not to the space between elements. Details: `native/Rarog/docs/rarog-ui.md`, "Transcript spacing".

**The quote bar looks like a bubble**: the bar with the previous prompt at the top of the transcript wears the
bubble's plum plate (`userPlate`), aligned with the content, so it reads as the prompt that the content under it
belongs to. Details: `native/Rarog/docs/rarog-ui.md`, "RarogUI: how it draws".

**Adjacent tools as one card.** Consecutive tool rows with nothing between them form one plate with a hairline between
rows, because a wall of separate cards would break up the reply; the disclosure of a collapsed step series
(`UICopy.toolRunLabel`) is a row of that card. Each row unfolds on its own and is a separate VoiceOver element. There
are no error rows: the protocol carries no tool result, and the client does not decide by tool name. Details:
`native/Rarog/docs/rarog-ui.md`, "Tool card".

**A long prompt collapses.** A prompt longer than 15 lines shows 6, fading into the bubble color, with a quiet
Show All · N lines button inside the bubble. The criterion is text length, not paste detection (the server strips
paste markers), and the line count does not depend on the window width. VoiceOver, selection and copy get the whole
text. Details: `native/Rarog/docs/rarog-ui.md`, "Long prompt".

**A question to you behind an amber stripe.** A top-level paragraph of an agent reply that starts with a bold
`Do Ciebie:` or `To you:` (the Polish and English markers of the agents' reply style rule, same rules for both,
`MarkdownQuestion.markers`), and everything under it to the end of the text block, stands behind a `--wait` stripe at
the left content edge, indented like a quote but in prose ink. The stripe runs unbroken through the gaps and looks the
same on every question ("Second exception"). Quotes, list items, headings, code blocks, human bubbles and project notes
do not count; streaming replies do. VoiceOver reads the marker from the text. Simulator screenshot: the demo seed
`demo-map-view`.

**An agent reply reads by its leads.** A bold sentence that opens a top-level paragraph or a list item's first
paragraph (it ends in `.`, `!`, `?` or `…` inside the bold and has at most 120 characters, `MarkdownLead`) stands on
a line of its own: the single space after it becomes a line break, which copies and reads as the space. In a
paragraph it is 1.125 times the body size, in a list item the body size. The rest of the paragraphs and lists is
`--reply-prose`, a step under the question, so the leads in `--strong` and the question in `--prose` carry a skim.
The summary quote (a top-level quote that opens with a bold `TLDR:` or `TL;DR:`) writes `--prose` with bold in `--strong`
behind a `--muted` bar as wide as the question stripe: neutral, because a color would mean a state. Other quotes of a
reply stay `--muted` behind the same bar; a quote nested in a quote keeps a hairline bar. Quotes, the question, headings, human bubbles and project notes get no lead line.

### Rhythm and layer tokens

The rule: **a literal in a component rule is a bug** when a token with that role exists. Tokens cover colors
(`PaletteTokens`, `Palette`), radii (`Radius`; a numeric radius appears only there, `CornerRadiusSourceTests` checks
it), the pointer look (`HoverTokens`), the tab bar (`TabTokens`), list spacing (`SessionListMetrics`), the prose
line height (`ProseLeading`) and the transcript's gaps and side margin in both spacing modes (`TranscriptSpacing`).

- **Controls** have a 44 pt touch target; the visible sizes are 32 pt (message field circles), 36 pt (card footer
  buttons) and 40 pt (Send).
- **Hairlines** use one ink, `--border`, for every outline and separator.
- **Selecting in the transcript keeps focus; focus returns to the prompt field after a copy.** A click or a drag in
  the transcript NEVER touches focus, because moving focus to the field would move the selection the person is making.
  The paths back to the field:
  - **A selection copy** with the pointer (Cmd+C, the Copy menu) returns focus right after the copy; after a finger
    it does not, because it would open the on-screen keyboard.
  - **Esc** interrupts the turn; it is not a "back to the field" key. A focused card (Esc = Deny), an open window,
    character composition and the command suggestion list come first; Esc in a window does not interrupt the agent.
  - **Tab** outside an edit field goes to a pending decision card first, otherwise to the prompt field. Inside an
    edit field Tab belongs to the field; Shift+Tab stays with the system.
- **Focus on return to the app** stays in the field it was in.
- **Keyboard focus is visible**: a `--text` ring on list rows and around decision cards; the message field shows
  focus by its text cursor. Focus without a visible indicator may not sit anywhere.
- **Dimming** follows the role, not one number: a disabled main action loses its fill, a disabled card button and
  unpicked options after an answer go to 0.4, a row in flight or frozen to 0.55. The transcript under a decision card
  dims per row ink, at most to 0.8, so dimmed content keeps ≥ 7:1 (`TranscriptDim`).

### Element types

Between the tokens and the screens sits a layer of TYPES: an element of a type takes its definition instead of
repeating it.

- **eyebrow** (`Eyebrow`): a machine label in mono `caption`, medium weight, uppercase, tracked, `--muted`: card
  and popover section labels, AGENTS (N). Uppercase is visual only: VoiceOver gets normal case. Form `Section`
  headers are system headers in `--muted`, as in Settings.
- **panel label** (`BackgroundSectionTitle` in the right panel): the words as written, without capitals or tracking,
  16 pt semibold in the proportional system face, `--muted`.
- **state dot**: the state color stays with the element (`--wait`, `--run`, `--err`, `--new`, `--done`).
- **pill** (`PillLabel`): a capsule with a 44 pt target, mono, one line, a `--border` hairline. A tone (`auto` in
  amber, `plan` in `--new`) changes the text and the background, not the shape. The `.ctl` variant (the message
  field's and the status line's pills) stands on the control fill without a line (`docs/design-controls.md`,
  "Control pill").
- **surface**: question card, banner: `--surface`, a `--border` hairline, `Radius.block` (12 pt). An element inside a block
  (a code block) has `Radius.inner` (8 pt). The permission, dialog, merge and state cards stand in the message
  field's frame instead (`docs/design-controls.md`, "Decision cards"). The component adds elevation, not the type.
- **banner**: a surface card with a tone dot (`--err` or `--done`) and a sentence to the person, never an
  edge-to-edge bar, which reads as a system failure notice. Banners stack in a strip that takes no space when empty.
  The connection is one card in the place of the missing-server banner, in the column the person looks at (the list
  column, or the session column when the list is hidden, also on iPhone): "Connecting to the server…" with a
  `--done` dot while no attempt has failed, then the same card turns into "The server isn't responding" with an
  `--err` dot. A drop while the app is in use shows the card at once; a start and a return from the background show
  it only after 3 s, because iOS drops the stream every time the screen sleeps, the iroh tunnel takes up to ~1.4 s to
  carry requests again after a few minutes in the background, and a card that comes and goes would move the list
  twice on every unlock (`ConnectionMemory.connectionCard`, `Model/BannerSlots`). The red card needs a failed attempt
  that ends 3 s or more into the gap, whatever started it: the first attempt after a return often runs on the tunnel
  that died in the background, and a VPN interface that blinks for a moment makes iOS report a network change and
  restart the streams; in both cases the first attempt fails at once and the stream is back within a few seconds.
  The same gray
  card stands when the open session's stream has not come online for 3 s while the global stream is online, counted
  from whichever comes last, the session stream's start or the global stream coming online, and from zero after a
  session change (`ConnectionMemory.sessionStreamCard`). A failed or dropped session stream shows only "The transcript isn't
  coming through", and the red card comes only from the global stream: one failure, one banner. A scene back from the
  background as inactive, whose streams wait for active, counts as a start. The card enters at its moment by itself,
  with no other change of state (`Views/BannerStack`).
- **popover** (on iPad: git, background tasks, model, prompts, note, Usage; also the session search window): the
  app's own glass, a dark (light theme: white) tint over a weakened system blur, NOT the iOS system glass, because
  over the dark transcript the system glass drops `--muted-2` to 1.75–3.6:1 and at full strength blurs the content
  behind into one flat grey. The content behind shows through as soft blurred bands, shapes and colours, and every
  ink keeps 4.5:1 over the worst blurred backdrop. The popover platform is clear, so iOS draws no arrow and the
  popover is a rounded rectangle at its control, like a system menu ("Windows, popovers and forms in the native app";
  values: `docs/design-controls.md`, "Popovers").
- **header icon button** (`HeaderIconButton`): no background or outline, the glyph `--muted-2` → `--text` under a
  finger and the pointer, a 44 pt target. The session header draws its icons as filled circles instead
  (`docs/design-controls.md`, "Session header").
- **main action**: filled with text ink, the label in the background color (Answer, Launch).
- **The touch response is BACKGROUND, never geometry.** A press changes background and outline; a tab dims. There is
  no press scale: on a decision card, where the tap IS the decision, a shrinking row would read as a rendering glitch.
- **Hover belongs to the POINTER, a press to both.** The pointer highlight exists only with a trackpad or a mouse; on
  touch the press is the only signal, and a highlight left on a tapped element would lie about state.
- **A button with a shortcut names it under the pointer** ("New Session (⌘N)"): the app's own tip (`ShortcutTip`)
  appears after the pointer rests on the button for 0.6 s, below it (above it at the bottom edge of the window), on a
  `--surface` plate with a hairline and `inner` corners, and goes away when the pointer leaves or the button is pressed.
  A finger never shows it. The system tip (`help(_:)`) does not appear on the iPad, and on the Mac it would stand next
  to the app's own, so these buttons do not set it. Name and keys come from one definition (`AppShortcut`), which the
  shortcut registrations read too; key glyphs stay outside the catalog, in the order ⌃⌥⇧⌘. VoiceOver does not read the
  tip: the button label names the action, and the hint never spells a glyph. Buttons with a tip: New Session (list
  and the tab bar "+", one line per menu item, with New Terminal ⇧⌘N), the list toggle (⌘B), the inspector (⌘I),
  Terminal in a Window (⌘F), the session and terminal "×" (⌘X), the note (⌘J), the microphone (⌥⌘M, or the
  shortcut chosen in Settings), Send and Stop (↩, Esc), the sheet close button (Esc, ⌘W), Launch in New Session (⌘↩)
  and Select Output on the terminal key bar (⌘Y). The sidebar's icon buttons without a shortcut show their name alone in
  the same tip (`pointerTip`): Settings at the top of the list, and Terminal in a Window, Recent Sessions and the note
  in a project header.

### Shape, surfaces and density

- **Compact over air.** This is a work tool, not a landing page: less padding, more information per screen. An agent
  row is one line, the session name with its clock at the end, and a second line only for what needs words (tree
  spacing: "Native app list: project tree"); the
  session header is the navigation bar, the tab bar and the status line with git; the message field grows with its
  content up to 8 lines.
- Radii: blocks use one block radius (`Radius.block`, 12 pt: cards, the message field, bubbles, list row
  selection) and one inner radius (`Radius.inner`, 8 pt); the floating message field card near the screen corners takes `Radius.field`
  (26 pt), and so do the permission, dialog, merge and state cards; text buttons take `Radius.button` (10 pt); pills are
  capsules, and round buttons and the Scroll to Bottom button are circles. A child radius is ≤ its
  parent's radius. The whole scale, with the steps of the shared controls, is in `docs/design-controls.md`,
  "Radii"; their sizes are in "Metrics" there.
- Hairlines instead of strong outlines; where a list is dense (git files, question options), a hairline between rows
  instead of full cards.
- Touch targets STAY ≥ 44 pt: compactness comes from visual padding, not from smaller hit areas. The exceptions live
  in the continuous transcript content: the tool card header (36 pt) and the code block copy icon (44 × 36 pt). One
  more stands in the tab bar: the "×" of the current tab is 36 × 44 pt (at least the tab's height), because
  a 44 pt width would push the glyph far from the label it closes; the tab's label beside it is a target of its own.

### Tab bar in the session header

The bar navigates THIS project, so its 44 pt is a fixed cost of every session screen. Only the current session is a
tab; the project's other sessions stand behind one chip after it, so the terminals stand right next to the session.
A session tab is its text and a state square before the label, a terminal tab its glyph and name; the current tab adds
a plate and its "×". Numbers: `TabTokens`; views: `Views/Projects/ProjectTabBar.swift`,
`Views/Projects/ProjectTabButton.swift`, `Views/Projects/TabCloseRoom.swift`, `Views/Projects/TabCloseButton.swift`;
the phone's scrolling row: `Views/Projects/ProjectTabScrollRow.swift`; what stands as a tab and what folds, the
label limit and the scroll: `Model/TabBarTerminals.swift`, the chip: `TabSiblingsChip`
(`Model/ProjectRows.swift`).

- **The project's other sessions stand behind the siblings chip** ("●● +N"): a 28 pt capsule of the control fill
  (`ctlColumn`) in its 44 pt target, a 6 pt dot per sibling in the color of its session list dot, most urgent first
  (error, waiting, unread, working, waiting on a background task, quiet; a tie keeps the bar's order), at most three
  dots, then "+N" in mono `--text-2`. A tap opens the session search scoped to the project; while that window
  stands the chip takes the selected fill (`ctlOnColumn`), `--text` and the lit
  `selectedRim` of an open control (`TabTokens.chip`); under the pointer the `hoverFill` plate over its fill, without a
  rim, like a tab that is not current. VoiceOver hears "Other sessions: N" and the most urgent state
  that is not quiet. One session has no chip. On a terminal no session is current: the last session tab this device
  stood on in the project stays a tab beside it, without the plate and the "×", and a tap goes back to it; the other
  sessions stand behind the chip. When that session closes its tab goes and no older session takes its place. The
  chip changes nothing in the shortcut numbering: Cmd+1 is the project's open session, Cmd+2…9 its terminals
  ("The shortcut tile").
- **State is a MARK before the label, in the color of the session list dot** (`PaletteTokens.tone`): a small square on
  a session tab. A new state changes the square's color in 0.2 s, after the list dot has started to change
  (`Motion.Move.stateColor`; a cross-fade under Reduce Motion). Quiet tabs are neutral; working, unread, waiting, error
  and waiting on a background task take the full state color. With "Differentiate Without Color" a tab waiting on a
  background task has an hourglass mark, opaque (other marks sit at 70 % on a tab that is not current,
  `TabTokens.markAlpha`), and its VoiceOver sentence adds "waiting on a background task" after the status word. A long
  wait of a subagent on its own command does not change the tab: it warns on the hourglass of the session row's stage
  line (`subagent-long-wait.md`, "Session row"). The mark is ALWAYS there and the tab width does not depend on state
  (`HeaderChromeTests`); only being the current tab adds width (the "×", below).
- **"You are here" is the plate and the label.** The current tab sits on a capsule 32 pt high (8 pt under the target's
  top, 4 pt over its bottom), the plate of where you are (`rowSelected`, white 6 % over the column in dark mode,
  `tabPlate`) with the flat `selectedRowRim`, and has a semibold `--text` label. In light mode the plate is
  `surface2`, a step lighter than the column, and the rim draws its edge (`docs/design-controls.md`, "Selection and
  hover"). Other tabs have no background and a `--muted-2` label; under the pointer such a tab and the note get
  `hoverFill` (ink 4 %) without a rim, so hover never reads as the current tab. A tapped tab dims and comes back in
  one step: a smooth return would look like a new tab lighting up. The tab's content stands 12 pt in from its target
  (`HeaderMetrics.tabLabelInset`). Beside the list the first tab's content stands on the header's 16 pt inset; at a
  compact width the first tab's target starts on the navigation bar's margin (20 pt on a wide phone, 16 pt on a
  narrower one, `HeaderMetrics.tabBarSideInset`).
- **Terminals and + are ORDINARY items at the end of the one row**: items pinned to the right edge would split the bar
  in two. A 1 × 18 pt line (ink 10 %, `TabTokens.separatorAlpha`) stands between the sessions (the current tab and the
  chip) and the terminals. A terminal carries its glyph and a mono label (the process name), no square
  (`live` is a technical fact, not work): the glyph is `--muted-2` on a sibling and `--muted` on the current tab. The
  terminal invite and + have no mark: they stand for no shell and no session. The note tab is a glyph-only target
  after the terminals; the note glyph color says whether the note has content (VoiceOver hears it in the value), and
  an `--err` dot says there is text not saved on the device ("Project note"). + is a 22 pt circle of the control
  fill (`ctlColumn`) with a `--muted` glyph (`--text` under the pointer) in its 44 pt target.
- **On a compact width, and on a phone at any width, the whole row scrolls sideways**
  (`Views/Projects/ProjectTabScrollRow.swift`; an unfolded foldable and a large phone in landscape stand beside the
  list at a regular width, and the row scrolls there too, as on a phone in portrait), so names stay
  readable: every terminal is a tab, and the note and + scroll at the row's end, nothing pinned. A label stands whole
  up to 24 characters; a longer one keeps its head and a tail ellipsis in 24 characters, so no tab shrinks to a bare
  "…". At the start the first tab stands on the bar's side inset. An edge past which the row goes on fades over
  24 pt (`TabTokens.edgeFade`), with no scroll indicator. On appear, when the current tab changes and when the bar's
  width changes (a rotation, a resized window), the row scrolls by the least amount that brings the current tab with
  its "×" clear of the fade (animated after the first time, not under Reduce Motion), and not at all when it already
  stands there; a scroll by the user stays where it is. Every tab stays reachable by VoiceOver.
- **On a regular width the bar does not scroll.** The terminals fold into one chip (`TabBarTerminals`) only when the
  column is narrower than the row with every item at its smallest width: the terminal glyph and their count on a
  28 pt capsule of the control fill (count in `--text-2`), after the line; it takes its room before the session's
  label, so a long current tab truncates, not the count. A tap opens a popover of those terminals under the chip on
  the app's glass (glyph and mono label per 44 pt row, `hoverFill` under the pointer), the chip in the siblings chip's
  open look while it stands, and a pick opens the terminal as its tab would; VoiceOver hears "Terminals: N". The
  current terminal stays a tab, because its "×" stands in it, and so does the terminal invite. When the row runs out
  of room, the labels truncate: the terminals' first, the session's last; the note and + keep their place.
- **Each tab is its full-height box**, so the 44 pt target needs no extension; the content sits slightly below the
  middle (`HeaderMetrics.tabLabelDrop`), nearer the git line.
- **The current tab carries its "×"**, so the close sits on the tab it closes: a session tab, and a terminal tab,
  also one with an agent inside it and New Terminal while it opens. Right after the label, with no divider, stands
  the "×": a quiet `xmark` in `--muted` (`--text` under the pointer) in an 18 pt circle, centred in a target of its
  own, 36 pt wide and as tall as the tab ("Shape, surfaces and density"), outside the tab's button; the label gives
  up its trailing inset to it. A tap on the label opens the session search of the project;
  VoiceOver hears the "×" as its own element named by its effect (Close Pane in herdr, for a finished session Remove
  from List, on a terminal Close Terminal), and the tab's sentence goes without it. The plate spans the label and the
  "×". Siblings, the invite and + have neither. The header's top right corner has no "×", with one
  exception: a terminal opened from a link before the list knows its project has no tab bar, so its "×" stands in
  the header icon group, where an armed press asks "Sure?" in text.
- **A running voice conversation across sessions lights a circle first in the header icon group** where the list
  header is off screen (the list's drawer closed over a screen, the list column hidden): the list
  header's circle at the size of the circles beside it (44 pt) filled with the state's tone, with the voice bars
  inside, in the same 44 pt target; a tap
  ends the conversation. The group holds three icons at most, so on a terminal without a tab bar Pop-Up Terminal
  gives way to it (`HeaderTrailingIcons`). With the list column beside it or the list's drawer open it stands in
  the list header only. After an end, the end sentence stands in one
  line, a dot in the state's tone and the whole sentence, under the list header or above the screen; a tap removes
  it.
- **The current tab is wider by the "×", and only by it.** The place for the "×" depends on
  lasting traits alone (a session or terminal tab, current), so a passing state changes the glyph and never the
  width: the list from the cache and a session the app cannot close (Codex, an unknown engine) show a dimmed "×"
  without an action, and so does a terminal whose screen is not attached yet; a close on its way shows a spinner
  (`HeaderChromeTests`).
- **A change of the current tab within the same row slides instead of jumping** (on the iPad, from one terminal to
  another). Every tab has the room for the "×" after its label, open only on the current tab: the old current tab's
  room closes while the new one's opens, in 180 ms ease-out (`TabTokens.closeRoomSlide`), so the tabs between them
  glide by the room's width. Nothing else moves or fades but a state square's color: the plate leaves the old tab and
  stands on the new one at once and grows with its room, and the weight, the colors and the "×" switch in one step,
  because a plate or a label that eased in would look like a tab lighting up. The room clips the "×" while it opens,
  so it never lies over the next tab. When a tab comes or goes with the change (another session, New Terminal,
  closing the current tab) and with Reduce Motion, the bar takes its new layout at once (`TabCloseRoomMotion`).
- **Closing takes two presses.** The first press, by the "×", ⌘X or the state card's close button, arms for 5 s: the
  "×" turns `--err` on an `--err` wash that fills its circle, in the same width, and a card under the bar, on the notice's surface, says
  what the next press does ("Press again to close the pane.", for a finished session "Press again to remove the
  session from the list.", for a live coordinator "Press again to close the coordinator. The sessions it started keep
  running.", on a terminal "Close terminal: press again to end the shell on the Mac", or on the VPS).
  VoiceOver hears that sentence once, when the close arms, also while an error notice shows instead of the card. The
  card follows the arming: it goes after 5 s, on a tap on another tab, when the message field takes or gives up
  focus, on a screen change, when the app leaves the foreground, and on the confirmation. It takes down only itself,
  and a newer error notice shows instead of it. A second press within the 5 s, by any of the three ways, closes, with
  a spinner in the glyph's place on the way. A terminal arms by its "×" or ⌘X and keeps its own 5 s on the terminal
  screen; the late result of a terminal's close leaves the arming of the tab the human moved to.
- **The shortcut tile.** No tab carries a digit: the bar shows one session, so a digit on it would number a list
  the bar does not show. `Cmd+digit` opens a tab of the project: Cmd+1 its open session (the one on screen, else
  the one kept beside a terminal, else its last active one), Cmd+2…8 its terminals in the bar's order, and Cmd+9 the
  last terminal (`ShortcutMenu.Numbering`). The project's other sessions have no digit: the session search (Cmd+K)
  reaches them. The digits stand where that whole list is drawn: with a hardware keyboard, as "⌘N" in mono at the end of
  each row of
  the project's window ("Session search", "Project's window").

### Composer

One floating message field card of glass ("Glass"), 26 pt radius, 16 pt from the column's edges on the iPad and
8 pt on the phone, like a decision card in the transcript (in Relaxed spacing both stand at the transcript's
margin), with a hairline
edge. While the field's floating row shows (a phone under the dictation-first rule, the field taking text), the
status line below stands instead in a capsule pill at the row's leading side, on the round buttons' height and fill,
and the card has no band; a tap widens the pill over the row for 4 s, and on the pill's fill the line's quiet texts
take `--muted`. Otherwise the card's first line is the activity row's band, parted from the text by a hairline rule:
it opens at the start of a
turn (the session working or starting, or
the row with a transient status: interrupting, connecting…, the agent starting) and closes at the turn's end, so the
card keeps its height while the line goes out and comes back in a turn, and an idle card is only as tall as the field.
A voice conversation or a recording of the field holds the band open, also outside a turn, and its status row takes
the activity row's place (the conversation first, then the recording): the recording's row has a dot (`--err` while it
records, `--wait` while it connects or finishes), its sentence and the wave. Its notices (silence, a failed stream, a
refused microphone with Settings) stand in the row under the field.
The card grows and shrinks upwards (its bottom, the field and the buttons stay) over 0.2 s, without motion under
Reduce Motion (`ActivityBand`). Its last line is the message line (a failed send, an interrupt refusal), which wraps and
shows only with a sentence. The text field grows with its content up to 8 lines, and the card's top up to 8 pt under
the header; past that the text scrolls inside the field, so the card never ends under the keyboard (a low window, a
phone in landscape). Under the text a row of controls: the paper clip, the model pill, the permission mode pill, the
keyboard button on iPhone with the field focused (it only dismisses the keyboard), and on the right the voice
agent's waveform (when the feature is on), the microphone and
**a round ↑ button** (accessibility name Send). The three stand side by side, all 40 pt, on one centre line and 6 pt
apart; the waveform coming or going moves neither the microphone nor Send. The controls are filled circles; the
microphone has a brighter icon than the others, because dictation is the main way in. While recording, or with a
voice conversation muted, the microphone turns
`--mic-plate-live` and its outline and icon `--err`. Send is filled amber when there is something to send (text
other than whitespace, an attachment, dictation in progress), otherwise outlined and still enabled (a tap focuses the
field). Fills, sizes and the short model pill on the phone: `docs/design-controls.md`, "Message field".
On a phone without a hardware keyboard and without VoiceOver a tap in the field gives a caret and no keyboard, and the
control row has no keyboard button: a floating row of five equal 32 pt circles in 44 pt targets stands over the
card's trailing corner, 8 pt over the card and 6 pt apart like the control row's buttons, riding the keyboard with
it, filled and inked like the paperclip and the microphone, with glyphs a little smaller than the paperclip's (13 pt,
Keyboard 11 pt) so they sit inside the smaller circle: Search (the magnifier; it opens the session search, with the
keyboard left up or down as it was), Paste (the terminal key bar's paste symbol; it reads the clipboard, so iOS may
ask "Allow Paste"), Delete (Backspace, repeating while held), Enter (the `return` symbol; a line break at the cursor,
never a send) and Keyboard; Keyboard shows the keyboard and hides it again with the cursor kept and is filled `--new`
blue while the keyboard shows. While the command suggestions show, only Keyboard stays, under the list. A state-only
session (Codex, Antigravity CLI) has no pills: it has no model or mode to change. Code: `Session/ComposerView.swift`,
`Session/ComposerActionBar.swift` (`RingButton`, `SendButton`).

In a Google Vertex conversation the card has a 1.5 pt outline in `vertexEdge`, a toned-down `linkInk`, instead of its
hairline edge, and the label `Vertex` in `caption` mono on that outline, 20 pt from the trailing corner. The card's
content starts under the label at every text size, so the label covers neither the message nor the activity row. When
the server says the session does not run through Vertex now, a message would go to the subscription: the outline is
dashed in `--wait`, the label says `not on Vertex`, the field is closed with its draft kept, Retry of a waiting
message is refused with the field's sentence, and a card stands over it
with the title "This session isn't running through Vertex", one sentence why Rarog doesn't send and the button Resume
Through Vertex: one tap brings the conversation back to Vertex, and the button is busy and refused like Restart on a
state card. On a server that can't start sessions through Vertex now the button is disabled, with a sentence under it
that Vertex has to be checked on the server's machine with `rarog vertex status`. Answers to decisions, Stop (also with
a draft in the field), the mode and the effort still work. When the server does not know yet how the session runs, the
field looks like any Vertex field, without a warning. VoiceOver hears the label after the field's own. Code:
`Session/ComposerView+Vertex.swift`, `Session/Cards/VertexWarningCard.swift`; the rule: `VertexMark` in RarogCore.

The transcript runs to the bottom edge of the screen and the foot floats over it: the field card, or with the field
hidden the activity row's narrow card above the dock, the state card or nothing. Around the cards the transcript shows
through, and under them it fades into the system's soft scroll edge. The transcript's bottom inset is the distance
from the top of the foot to the bottom of the screen plus 12 pt, so it follows the activity band; a transcript pinned
to the bottom stays there when the band opens or closes, an unpinned one keeps its rows. The scroll indicator has the
same inset. With the keyboard down the field card, the dock and the state card end as far from the bottom edge as the
content of the list footer bar (`ListFooterMetrics.bottomGap`), so on the iPad the field card ends on the line where
the footer's text does; over a keyboard
they keep 10 pt of air. The Scroll to Bottom button and the toast above the prompt stand 8 pt over the top of the foot. Card choice,
focus rescue and revealing a focused card count only the part of the transcript above the foot.

The field card and the narrow activity card cast a delicate black shadow, radius 16 pt, 4 pt down, at 0.9 in the dark
theme and 0.16 in the light one, drawn only outside the card (`PaletteTokens.cardShadow…`); the field card has no
change of look on focus, and its controls have no glass of their own: among them only a filled Send has a shadow. A
disabled field (the message will not arrive) gets the dashed outline reserved for the disabled state, and its content
dims; the activity row and the message line do not. While the agent starts, the activity row has its start glyph
before the reason sentence. When nothing can be sent (interrupted, limit), a state card with a sentence and an action
(Resume in the accent) stands in the field's place, 10 pt from the edges like the list footer card.

**A waiting decision hides the field.** A permission card, a dialog in the terminal card and a question card stand at
the bottom of the transcript, and while one of them waits for a decision the field is hidden and the foot keeps only
the activity row's reserved band. While the row has something to say (interrupting, connecting…, the agent's work),
it stands there alone, in a narrow card of the field's glass. The foot is one stack of the activity row's card, the
field, the decision dock and the state card; of the last three at most one shows (`FootContent`, placement in
`DecisionDock.placement`). The field also hides during the 2 s grace period before a dialog card
(`DecisionGraceTiming`), when the placeholder without buttons (Waiting for the dialog…) is the last transcript row
and the card that arrives takes its place, and before the first transcript snapshot of a waiting session. The held
confirmation of an answer alone does not hide the field: the session is already running. A locked card (herdr
unavailable or read-only) keeps the field, read-only with its sentence. The field hides with the keyboard,
unless focus is in a card's Type your answer field; dictation in progress ends and keeps its text; the draft,
attachments and dictated text come back after the decision, without the keyboard. VoiceOver focus in the field moves
to the card's cell.

**Decision modes.** One constant, `DecisionDock.mode`, picks where a decision card stands; switching means changing it
and building the app again. `.transcript` (the default) is the behavior above. `.dock` puts the first card of the
queue in the field's place: with more than one card a `1 of N` header on a capsule of the same glass stands above it
and the rest wait in the
transcript; the card is at most `min(0.5 × screen height, room above the keyboard − 120 pt)` tall
(`decisionDockCeiling`), so on an iPhone the Type your answer field stands above the on-screen keyboard; the dock clips
a taller card; under the card stays the same rest as under the field; the grace placeholder stands in the dock, and
before the first snapshot the dock is empty. `.readOnlyComposer` keeps the cards in the transcript and the field under
them read-only with its sentence.

**The MODE pill is a control**: while sending is blocked it stays tappable to say why the change will wait, and a tap
toggles `plan` ↔ `auto` (`POST /api/sessions/:id/mode`). Success does NOT flip the pill: the list stream brings the
new mode after the server reads the pane footer. `auto` has the amber tone (the pane does not ask for permissions),
`plan` the `--new` tone. The MODEL pill opens the model and effort popover (`ModelSheet`; on a phone a sheet as tall as
its content): Model and Effort are rows of the recent project chips of New Session (`Views/Common/RecentChip.swift`,
their fills computed over the popover's `--surface`; `docs/design-controls.md`, "Controls") that flow into further
lines when they do not fit, and, for a model the server announces it for, Ultracode is a system
segmented control Yes / No.
In a Google Vertex conversation the Model chips are dimmed and disabled, with a sentence under them why; Effort and
Ultracode still change.
A model without effort levels shows a sentence instead of the Effort chips. Without proof on the session card no
Ultracode segment is selected; a session with ultracode ends the model pill text with that word.

**Stop is the same round button as Send**, in `--err` with a ■ icon. It stands in Send's place when the field is
empty and the session works OR has an entry in flight (an optimistic send does not change the session state, and the
phone has no Esc), except for 0.7 s after a send, so a double tap does not interrupt the fresh message. "In flight"
means NOT EXPIRED: an entry Not confirmed 15 s after the server accepted it proves no turn, and a CLI queue entry
proves a turn only while the session is in that queue. An expired entry has a `Not confirmed. [Retry] [Discard]` row:
Retry sends THE SAME entry again (the same `clientMessageId`), Discard drops it locally, for when the message arrived
but its echo did not match.

**Elevation and hover are RANK, not ornament**: only a filled Send gets a shadow, as it is the default action; an
empty (outlined) or disabled Send, Stop, the microphone and the paper clip lie flat. Under the pointer the whole row
follows one rule: a filled circle keeps its fill and lights its icon to `--text`, the empty Send gets `--text` ink and
a stronger outline (`HoverTokens.outlineStroke`), a toned pill keeps its color, a filled Send mixes the background ink
into its fill, Stop and the recording microphone lighten their fill (`Palette.filledHover`), and a disabled control
does not react.

**An interrupted turn speaks in TWO places, split by one question: did the server TOUCH the pane at all. The
transcript carries what happened on the server's side; the message line of the field card carries what the PHONE
knows**
(`Model/InterruptPresentation.swift`).

- **The transcript** carries the RESULT, written by the SERVER: at most one system entry per gesture. The success
  sentence (`INTERRUPT_DONE_MESSAGE` in `server/src/drivers/herdr/commands.ts`) appears only when Esc really found a
  turn in progress. A refusal the pane SHOWED (herdr refused, the pane vanished, read-only mode, an unknown failure)
  goes there as a ⚠ warning with its cause. So the effect reads together with what the agent wrote, survives typing,
  and shows on a second device and after coming back to the session.
- **The activity row** at the top of the field card carries the transient STATUS interrupting, with its own stop glyph
  and the turn clock, in the band the turn already holds open: a new line would shift the field on every Esc, and a
  spinner on Stop fails because the button is sometimes hidden exactly then. When a decision hides the field before
  the interrupt's reply, interrupting stays on screen in the row's own narrow card.
- **The message line** at the bottom of the field card, the one that shows a failed send, is for everything but
  success: "Couldn't confirm
  that the interrupt went through. You can try again." and EVERY refusal. The transcript is sometimes mute (a refusal
  at Rarog's gate writes nothing there, and an event stream can die silently), and without this line a failed
  interrupt would look like a successful one. After a SUCCESSFUL interrupt the line goes out: one event, one trace.
- **The message field** ends as Claude Code's own field does. It gets only the prompt the CLI handed back to its
  field, as the interrupt answer reports it (`returnedPrompt`), never a text from the app's memory: a queued prompt
  runs after Esc, so a copy in the field would be sent twice. An empty field holds the handed-back prompt; text typed
  while the answer travelled stays, with the prompt on its own line before it (the queue take-back's order) and the
  cursor where the typing stopped. Without a hand-back the field stays as it was. VoiceOver hears "Interrupted. The
  prompt is back in the field." or "Interrupted." The prompt belongs to the session, not to the screen of the
  gesture: an answer after that screen closed or gave way to another goes to the field of the session's screen that stands
  then, or else into the session's saved draft, by the same rule. Only an answer from before a logout is dropped.

**A refusal says WHO refused, because the person's next move depends on it.** When Rarog cut the key off before the
pane (sending to herdr disabled, read-only mode, a pane outside the allowed directories, an unknown session), the
pane works, so the sentence does NOT send the person to the Mac: "Rarog didn't interrupt the turn. It isn't allowed
to write to this pane or has no way to." When the key TRIED and failed: "Couldn't interrupt because the pane didn't
accept Esc. Open it in herdr on the Mac and press Esc there." (in `--err`). Interrupting and "Couldn't confirm…" stay
NEUTRAL, because red means an error or a destructive action. A retry is the same gesture again (Esc or Stop), with no
button of its own.

**Whoever had the cursor before a paste keeps it after.** The thumbnail strip enters ABOVE the field, so it is the
only thing in the card that could take the caret. The strip is chrome, and focus goes back ONLY to whoever had it:
pulling the cursor into the field after the paper clip or a drag would open the on-screen keyboard for someone who has
just picked a photo. Programmatic focus shuffling in the field is forbidden.

### Glass

Glass (the system material with blur) makes sense only when something flows under the element. The app uses it for two
small elements over the scrolling transcript: the Scroll to Bottom button and the N new messages pill (with Reduce
Transparency, solid `--surface`), and for the floating cards of the session foot: the message field card, the narrow
activity row card and the "1 of N" header of the decision dock ("Composer"). The list's header block and footer bar
turn to a system blur without a rim only while rows pass beneath them, solid otherwise ("Native app list: footer
bar").
Opacity and blur go together: without blur the transcript letters would pass sharply through the text. Everything else
is solid: the command suggestions are `--surface`, windows are `--bg`, and the controls inside a glass card keep
their own fills. Popovers and the session search window stand on the app's popover glass (see the popover type).

The floating cards share one material, which comes from a contrast measurement, not from the system default: in
the dark theme every ink on the message field card keeps 4.5:1 over `--bg` and over the text and code blocks
scrolling beneath it. There a Liquid Glass tint darkens the glass, so the card is untinted `.regular` glass under
a `glassCard` layer (`#141414` at 0.92); the brightest glass measured under the field (prose and a code block,
iPhone screenshots) is `#3D3D3D`, which the layer turns into about `#171717`, `--muted-2` above 4.5:1. The light
theme tints the glass white at 0.4. Reduce Transparency gives the solid `glassCard` (`#141414`, white). The 1 px
`--border` line draws the edge, stronger with Increase Contrast. Values: `PaletteTokens+Glass`, contrast:
`GlassCardContrastTests`. The session foot is UIKit and uses `GlassSurfaceView` with these values
(`Palette.glassCardLayer`, `glassCardTint`, `glassCardSolid`). Screen chrome is the system navigation bars; in a
sheet glass appears only in the system navigation layer, not in the content.

### Windows, popovers and forms in the native app

Every presentation is one of three kinds, and the task decides which:

- **popover**: next to a control, fits one screen, losing it costs nothing (git, background tasks, model, prompts, the
  project note for reading);
- **form**: writing or creating something (new session, recent sessions, the project note for writing);
- **window**: large content to read or work in (terminal, lazygit, history, diff, transcript text).

Size says how heavy a thing is, so the differences BETWEEN the kinds stay and the differences WITHIN a kind go. Code:
`Views/Presentation/` (`WindowLayout`, `SheetScaffold`, `PopoverLayout`, `PopoverSurface`).

**A sheet is a system container.** The system gives the geometry and the bar; the app tokens give the ink, the type
and the content surfaces:

- glass appears only in the system navigation bar and its default buttons, as Apple keeps glass in that layer;
- close sits on the LEFT, as an `xmark`, in `--muted` ink in the scaffold's windows and forms (Apple's guideline for
  sheets, and safety: on the terminal route the × on the right kills the shell, so a harmless close may not sit
  there);
- the title is the kind as an eyebrow, then the project name, the only thing the window content does not show;
- the window has no background, glass or radius of its own: the content paints `--bg`, and a 1 px `--border` outline
  (stronger with Increase Contrast) gives it an edge over the dimmed app;
- windows share one width, `min(window − 32; clamp(window × 0.92; 720…1400))`, and the system size at `compact`;
  content corners stay clear of the system corner arc (`WindowLayout.bottomInset`), except the terminal grid;
- on the iPad, Settings is 620×740 pt and New Session 620×800 pt (`WindowLayout.FormWindow`), never larger than the
  page sheet the system offers there (a narrow window or a short screen gets that); the 13-inch iPad shows a form
  sheet 20 pt taller than its sizing proposes, so the proposal leaves those 20 pt out, while the 11-inch iPad shows
  the proposal itself, so there the windows are up to 20 pt shorter (720 and 780 pt). Every other form keeps the
  system `.form` size, and on the phone every form is the system sheet;
- Esc and Cmd+W close a window (otherwise Cmd+W would close the app scene), and a window gives the keyboard back to
  whoever held it.

**Three surface backgrounds**, never side by side: a popover is the app's glass (`docs/design-controls.md`,
"Popovers"), a window is content on `--bg` with an outline, a form is the
system greys, except Settings and New Session, which stand on the window ground (`docs/design-controls.md`,
"Windows"). A custom element takes the background of its presentation.

**One sheet at a time.** A window takes the place of a window (Cmd+F or Cmd+G over a diff or history opens the
terminal there; the same shortcut over its own window closes it). A form holds, because it has state: a window
shortcut over a form is silent. A popover yields to a sheet (Diff in the git popover closes the popover and opens the
window). Under a sheet the screen-changing shortcuts are silent and their menu items disabled (Cmd+1…9, Cmd+L, Cmd+N,
Cmd+Shift+N, Cmd+X, Cmd+B, Cmd+I), and letters typed there do not reach the message field. A screen change from
outside (a notification, a vanishing session) closes a window, not a form.

**Deliberate departures from Apple's guidelines:**

| Departure | Guideline | Reason |
|---|---|---|
| popovers on the app's glass | no presentation background | `--muted-2` on glass 1.75–3.6:1 |
| own window width | `.page` or `.form` | terminal, lazygit, history, diff columns |
| own title view in the bar | standard components | project name, subtitle contrast |
| no × on phone popovers | Cancel at the bar start | shortcut, tap outside, swipe down |

**The terminal window** (`Terminal/TerminalWindow.swift`) has a UIKit bar, so terminal focus and Esc can be tested.
The bar is the bar of every window: × on the left, the "KIND project" title, ⋯ on the right. The grid starts 16 pt
below the bar (`WindowLayout.terminalTopInset`), so row 0, where `clear` puts the prompt, is never under the glass;
the gap takes the top row's colours like the sides, and the grid bottom touches the corner arc.
The ×, Cmd+F or Cmd+G, Esc in the shell, a tap outside (iPad), a swipe down from the system grabber (iPhone), `exit`
and the VoiceOver back gesture close it; every close only detaches, and the pane in herdr keeps running. The device
decides about the grabber, not the window width. History is a page of the same window (‹, Copy All; Esc, Cmd+W and
Cmd+Y go back to the terminal). Esc in lazygit reaches the program only while it runs.

**The Transcript Text window** (`Session/TranscriptSelectionSheet.swift`) exists because a system selection (a finger,
the pencil) lives in one text view and does not cross transcript cells; a pointer drag selects across messages on the
session screen itself (`native/Rarog/docs/rarog-ui.md`, "RarogUI: how it draws"). Select More… at the end of a
message's selection menu (a table cell's too) and in the right click menu on a pointer selection opens it: one
read-only text view with the loaded messages as plain text, a role and time header line per message, a blank line
between messages, a table as tab-separated rows, a tool card as its line and an image as its VoiceOver label. A handle
drags across messages and the view scrolls under it. The text is taken when the window opens, so a reply arriving
behind it does not change it. The cursor starts at the message the menu came from; the title is the kind and the
project, Copy All sits on the right, and Esc, Cmd+W and × close it, as in History.

**The band around the grid** takes the color of the neighboring cells, so nvim with a theme or lazygit get no frame in
the app color (`Terminal/TerminalEdgeFill.swift`). A row extends always on the alternate screen, and on the main
screen only when no cell has the default background: zsh prints an inverted `%` in column 0 after output without a
final newline, and that block must not reach the window edge. The band runs along the sides, under the bottom row and
in the gap between the bar and the top row, which follows the same rule. Next to a top or bottom row with a powerline
glyph (nvim's lualine) the band takes the row's most common background, so lualine's rounded capsules get no square
"feet".

**The Esc grace window:** for 300 ms after a presentation closes with Esc, another Esc neither interrupts the turn nor
denies the card below.

**The New Session window** (`Views/NewSession/NewSessionSheet.swift`) has three sections and a footer: Project (the
name, the shortened path, Change, and below them the recent project pills flowing into further lines, with More… as the
last pill), Start (the mode as capsule segments, one sentence about the mode, model and effort menus, an ultracode
toggle only for a model that has it, and a Coordinator toggle for a project without a live coordinator on a server with
the coordinator; each toggle starts off at every opening and shows its sentence only while on, and the footer summary
says "Coordinator" after the directory), and Conversations (one-line rows in two groups, Open above Resumable, with the
status as muted text: resume a closed one, go to an open one, or Fork). A project with a live coordinator has no
Coordinator toggle; the Project section ends with a muted line instead: the session works directly on main, work on its
own branch goes through the coordinator, and closing the coordinator's tab turns it off. On a server that can start
sessions through Google Vertex (`VertexStart`), and only there, a Vertex toggle stands first in Start, with its sentence
also while off; it starts off at every opening and nothing chosen with it is remembered. While on, it takes the model
menu, ultracode, Coordinator and Conversations off the window, because the Vertex settings file on the server decides
the model; the mode and effort stay, and the footer summary says "Vertex" after the directory. Turning it off brings the
other choices back. When the server stops offering Vertex while the toggle is on, the toggle stays on and Launch is
disabled with the reason above the summary, so a session meant for Vertex never starts on the subscription. Change and
More… open the directory browser in place of the project row: the filter field with an Up button beside it, the
clickable path under them, and compact 44 pt rows with `current`, `git` and `history` marks and a ✓ on the chosen
directory, where a tap anywhere on a row opens that directory. Up goes to the parent directory and is disabled on the
roots level. When the server creates directories in the listed one, a New Directory button (a folder glyph) stands
beside Up; it opens a name field in place, with Cancel and Create beside it (Enter sends too), and the server's sentence
under it after a refusal. A created directory opens at once, and Choose takes it without the warning; when the name is
taken, the list reloads under the sentence. While the browser is open, the footer holds a hint, Cancel and Choose <name>
for the directory on screen in place of the summary and Launch (one line when they fit, otherwise the buttons one under
the other with the name wrapping; no Choose on the roots level), and the warning before a choice stands there too; Start
folds to the settings sentence and Conversations wait for the choice. The look of the sections, the controls and the
footer is in `docs/design-controls.md`, "Windows". Amber in this window marks auto mode and the warning before choosing
a directory that is neither a repository nor has sessions (Choose Anyway is the one amber button). Forms (New Session,
Recent Sessions, Settings) share one scaffold (the system bar, close on the left; the size from "Windows, popovers and
forms in the native app"); while Launch, Resume or Fork runs, the form cannot be closed and its content is disabled.

**Buttons in presentation content** use the app styles, not the system `.bordered`: at most one main action (Launch,
Allow), filled with text ink, which loses its fill when disabled, because a grey fill would look like an active
neutral button; a neutral secondary action (Try Again); in conversation rows the whole row is the target, with Fork as
the only extra button.

**Popovers** (git, background tasks, model, prompts, and Usage from the app's `/usage` command) have one size and one
anatomy:

- width 320–560 pt (the background tasks popover 500 pt); the height comes from the MEASURED content up to a 600 pt
  cap, so a short list leaves no empty
  strip, and longer content scrolls inside;
- iPad: no title bar and no close button (a tap outside and Esc close it), eyebrow labels for sections. Usage sits at
  Send, where the command came from;
- phone: the popover is a sheet with a title bar, detents and a grabber. The device decides, not the window width: in
  a narrowed iPad window the popover is a sheet without a bar, because a bar added on the fly would wipe its state;
- the way to a bigger view is a quiet footer row: Diff in the git popover and Open in Inspector in the background
  tasks popover are the same component.

### Status and git

- Session state in the list is a colored dot and a mono word (`waiting for permission · 3m`): the dot carries the
  color, the word the meaning. In the session header the tab mark says the state ("Tab bar in the session header").
- The status line under the tab bar: `◔ 12% · main · ↓2 ↑1 · +3 ~5 −1`. A context ring with a percentage, the branch,
  the drift from upstream (`↓` in `--behind` to pull, `↑` in `--ahead` to push), then the dirty files: added (`+`,
  `--run`), modified (`~`, `--accent`), deleted (`−`, `--err`). Git counts FILES, not lines. Zeros create no segment;
  without the change kinds the file count alone shows, in `--muted`. Color doubles the sign and never stands in for
  it; VoiceOver gets a sentence. Code: `Views/Header/SessionStatusBar.swift`.
- The line shows no line sums for the WHOLE session: they would say nothing the diff does not, and grow to four
  digits. Lines are PER FILE: on iPad a tap on the status line opens the Changes popover with the changed files (the
  status letter, the path, `+a −b`) and a Diff footer; with the inspector open the tap scrolls the inspector to the
  changes instead. On iPhone the tap opens the session inspector as a drawer ("Session inspector (iPad)").

### Diff window and git popover

**The diff window** (`Views/Header/DiffSheet.swift`) is one scroll in which every changed file is a section; the
section headers are the file list. It uses the shared window frame, titled CHANGES · N files (500+ when the server cut
the list).

- **A section header** is a full-width button on the grid of the inspector's change tree: a chevron, the kind letter
  in the git line color, the path (cut in the middle) and right after it the balance, `+a −b` or `bin` for a file git
  counts no lines in, at the name rather than at the far right edge of a window over a thousand points wide. The
  header sticks to the top of the scroll: a collapsed one is a quiet row, an expanded one a `--surface-2` bar over the
  patch being read.
- **The body** of an expanded section is the patch in mono, added and removed lines on a tint of their color, hunk
  headers in `--new`; several `diff --git` blocks of one file share one header. Loading, a failure with Try Again and
  the truncation notes (a file at 512 kB, the list at 500 files) are sentences. A hairline closes every section, so
  the next collapsed header does not look like a patch line.
- A server without the per-file routes gets "The server is older than the app. Restart the server." A failed refresh
  keeps the last known state on screen, with a sentence and a retry.
- Opening from a file expands that file and scrolls to it once. A refresh neither scrolls back nor blanks the window:
  the header of the file being read stays in place.
- **The branch window** of a coordinator thread (Show Changes of its ready card) is the same window on the branch
  routes. Above the files, scrolling with them, stand one footnote line about the base ("against main, after
  rebase") and the branch commits in a window row group under a COMMITS header (`docs/design-controls.md`, "Windows"),
  newest first, each row a mono short hash in `--muted-2` and its subject; a branch without changes keeps that part
  above "No changes".
- VoiceOver reads a header as "src/notes.ts, modified, 2 lines added, 2 lines deleted", expanded or collapsed; it is a
  heading and a button.

**The git popover** (iPad only, `Views/Header/GitDetailsPanel.swift`) fetches nothing, so it opens at once: the last commit, then
the changed files from the `git-status` frame (at most 50, "showing 50 of N") with the same balance as the window. A
file tap opens the window with that file expanded; the Diff footer opens it from the top. Each file row is a 44 pt
touch target, and the rows touch without overlapping.

### Project note

The rule: **the popover reads, the form writes**. The note is a person's notepad pinned to a directory, and no agent
sees it, so wherever it could be confused with a note to a question option (which does go to the agent) it is called
Project Note. Its one color is `--note-ink` on the glyph of a note with content; the glyph without content is
`--muted-2`. `err` appears only for a failed save, the cap and the copy on the device. Code: `Views/Notes/`,
`Model/NoteTabModel.swift` (shape, color and VoiceOver value of the glyph).

**Entry points** (all vanish with `notesEnabled: false`): the note tab, ⌘J, Project Note in the project header's
context menu and in its "⋯" menu (the tree's header circles, below), and a NOTE section on the project screen
without sessions. One model (`NoteTabModel`) gives the tab's glyph and the menu item's subtitle. The note tab stands
before + in the project tab bar; its glyph is always `note.text`: in `--note-ink` when there is content, and a tap
opens the popover; in `--muted-2` when empty or unknown, and a tap opens the form; an `err` dot, or `!` with
Differentiate Without Color, means text not saved on this device, and then the glyph is grey and a tap opens the form
with that text. Only the color tells content from none; VoiceOver hears the state in the glyph's value ("has
content", "empty", "not saved on this device"), the same words the menu item shows as its subtitle.

**Popover**: a meta row (`saved 14:07`) and the text through the transcript renderer; on the phone a half or full
sheet that leaves the screen under it usable. On iPad, opened from a project header of the tree, it stands beside the
list over the detail column, its arrow at the header. A tap in the text does nothing (a hold selects, a link opens). The
footer holds Edit (⌘J) and the microphone.

**Form** (`FormSheet`; ×, Esc, ⌘W, ⌘J and the swipe down save and close): a plain text field and a bar above the
keyboard with the save state, one text action (Try Again, Restore, Undo) and a counter from 90 % of the cap. The
states are quiet mono text, such as `saved 14:07`, `saving…` (only after 400 ms),
`can't reach the Mac—the text is waiting in the app`, `empty—closing deletes the note`, `not saved · conflict`.
Read-only (no directory, notes off): a banner with a sentence and Copy.

**The markdown mirror:** the field shows the syntax and hides nothing: no character vanishes and nothing shifts (it is
not WYSIWYG). Markers are muted, headings and `**…**` semibold, inline code and bare URLs styled as in the transcript,
list lines hang-indented; code fences are muted like markers, not drawn as blocks.

**Conflict** (409, a change from a second device while the field is unsaved or recording): the field stays under the
fingers, typing goes on, autosave stops. A banner says the note was changed on another device and offers Compare and
Merge (Merge only when both sides only appended). Compare shows the two versions one under the other, with no green or
red, and offers Merge, Keep Mine, Use Server Version and, when the result fits the cap, Insert Both into the Field;
after a choice that overwrote text, the status row offers Undo for 5 s.

**Dictation:** a microphone in the popover footer and the form bar, and the dictation shortcut (⌥⌘M by default)
anywhere in the form; while recording, the microphone icon turns `err`, like the dictation dot. Until a dictation
method is chosen on the device, a microphone tap opens the Dictation page in the form's stack instead of recording;
choosing returns to the field and the next tap records. With a method chosen, the popover microphone opens the form
WITHOUT the keyboard and records at once, adding a new line at the end; the bar microphone and the shortcut append
after a space, like the message field. While recording, the status row speaks about the recording; a refused
microphone or speech recognition permission adds Settings to it. At
the cap dictation types what fits, stops and says so. Without Soniox on the server the microphone stays and System
Dictation works.

**A toast after the form closes** offers Undo for a deleted empty note and Open for a failed save; it shows over the
list on iPhone too, so Undo is not lost, and Restore in the empty form is the second path back.

### Session inspector (iPad)

The inspector is a third column, not a popover: a box like the list's ("Layout") at the right edge, on the full
height of the window, neither glass nor a line. It stands beside the split view, so the session header, the tabs and
the status line end at the session column. By default it takes 320 pt: a 312 pt box and its 8 pt from the window's
edge. Dragging the box's left edge sets that width between 280 and 560 pt, live (VoiceOver reads and adjusts the
box's width); the device remembers it, and a narrower column narrows the inspector so the transcript keeps 560 pt.
The room for it is the session column without the inspector, so it does not change when the inspector opens.
The inspector may stand open all the time, so it is quieter than the session beside it: its box is barely a step off the
`--bg` ground and has a faint rim, its rows are grey, and strong color marks only what works now or failed. The colors
are `InspectorTokens` (`docs/design-controls.md`, "Right panel"). Opening and closing move it ("Motion"). Code:
`MainSplitView` in `Views/MainSplitView.swift` (place, motion, width handle), `Views/Inspector/InspectorPanel.swift`,
the background rows in `Views/Header/BackgroundTasksSection.swift`.

- The sections stack under panel labels ("Element types"), 26 pt apart and without lines between them: BACKGROUND · N,
  RECENTLY FINISHED, SCHEDULED TASKS, ARTIFACTS, PULL REQUESTS, THREADS (a coordinator only), FILES.
- BACKGROUND and RECENTLY FINISHED share one row grammar with the background tasks popover: the FULL description at
  its state mark, under it a `state · time` line (the session list writes `working · 6m` the same way), then an
  optional meta line. The time sits under the description so the description gets the full width. Only work and
  error get color, and standby gets the smoked green. The header splits the count whenever something is listed:
  "1 working", "2 working · 1 waiting". The popover hangs the same rows on a steps axis and puts a finished task on
  one line (`docs/design-controls.md`, "Popovers").
- A working task (a command, a monitor, a workflow, a subagent not in standby) has a `--run` dot and a `--muted`
  counter (not green: green numbers ticking every second are noise). The meta line names the kind and the rest:
  `subagent · Explore · Opus 5.5 (1M)`, or for a command its TOOLS, never the whole command (`command · swift test`,
  `pnpm run check`, `grep | head`, at most three, then "+N"; `CommandTools`); Copy Command gives the whole command.
  Without contact with the source the dots go to `--done` and the clocks stop.
- A subagent works (dot and counter), waits for its own task (an hourglass in `--run-smoked` and "waiting on its own
  task · 18m") or has finished (no row). Amber stays for what waits on a human, so standby gets the smoked green of a
  session that waits on a background task; without contact with the source the hourglass goes to `--done` like the
  dot (`BackgroundTaskMark`). From a long wait on its own command the state line becomes a warning line with the
  stage's mark in `--wait` (`subagent-long-wait.md`, "Background section and pill"); the hourglass takes the same
  colour. A subagent's
  own commands hang under it on a BRANCH, one line each (`pnpm test · 21m`). A workflow run uses the same branch:
  working phases and agents ● in `--run`, finished ✓ in `--done` with `--muted` text, pending ○ in `--muted`.
- RECENTLY FINISHED (the last 3, in the inspector and in the popover) is quieter than what runs: a result mark (✓ ■ ?
  in grey, ✗ in `--err`; no result does not mean success), the whole name (`--muted` in the inspector, `--text-2` in
  the popover, a failed one in `--text`), and a line such as `code 1 · 2h ago · 12:31`, or `3d ago · Oct 9` after a
  day, recounted every 30 s.
- SCHEDULED TASKS (`docs/scheduled-tasks.md`): the crons the session's Claude Code has armed, in server order,
  shown only while at least one row is visible. A row uses the RECENTLY FINISHED grammar without an action: a
  `meta` glyph (`clock` for a task that runs once, `repeat` for a recurring one), the prompt in `--muted` cut
  at two lines, and a `meta` line that branches on `recurring` first. A one-shot task says `once · Nov 19,
  10:13 PM` from its next run, or from the cron fields without one, whatever the pattern. A recurring task says its
  schedule in words (`every 5 min`, `hourly at :05`, `daily 9:05 AM`, `weekdays 9:05 AM`, any other pattern as
  written), then `next 10:14 PM` while the next run is ahead, otherwise `last 10:12 PM` when a run is known. Run
  times are in the device zone; times from cron fields are the Mac's local time, shown as written. A row whose
  expiry has passed leaves under the panel's 30 s clock and on return to the foreground, without a new frame.
  VoiceOver hears the prompt, the schedule and the time as one sentence (`Model/ScheduledTaskRows.swift`,
  `Views/Inspector/InspectorScheduledSection.swift`).
- ARTIFACTS (`docs/artifacts.md`): claude.ai pages published in the session's current conversation, newest first,
  shown only when there is at least one. A row uses the RECENTLY FINISHED grammar with an `arrow.up.right.square`
  glyph, because the tap leaves the app: the whole row is a link to the default browser, not the Claude app. A live
  artifact has its glyph in the muted link blue (`linkGlyph`) and its title in `--muted`; under the pointer the title
  goes to `--text`. A deleted artifact has a `square.dashed` glyph in `meta` and the line `deleted · 1d ago · Oct 15`,
  and is not a button; a URL outside `https://claude.ai/artifact/<id>` gets no link.
- PULL REQUESTS (`docs/pull-requests.md`): PRs that Claude Code linked to the session's current conversation with a
  `pr-link` entry, whose author is the `gh` login and which were created after the conversation's first entry,
  newest first, shown only when there is at least one; the section does not fold, but merged and closed PRs do
  (below). A row speaks the artifact's visual
  language: an `arrow.triangle.pull` glyph in `linkGlyph` and the first line in `--muted` (`--text` under the pointer).
  The first line is the PR's title on GitHub, or `owner/repo#n` without one; under it a `meta` line `acme/widget#42 · 2h
  ago · 14:05` (the reference only when the first line is a title). When the server knows the GitHub state, its word
  opens the line in the same grey (`draft · acme/widget#42 · 2h ago · 14:05`): `open`, `draft`, `merged` or `closed`, in
  the app language; `draft` stays `draft` in Polish too. An open or draft PR with a GitHub review ends the line with a
  mark at the row's trailing edge, so the marks of a list stand in one column; the line keeps to one line and truncates
  before it. The mark is an SF Symbol in `caption` semibold: `checkmark` for approved and `exclamationmark` for changes
  requested in muted green and red (`PullRequestReviewTokens`, ≥ 3:1 on the inspector's box), `text.bubble` for reviewed
  and `clock` for review required in `meta`. The word (`approved`, `changes requested`, `reviewed`, `review required`)
  is not on screen: VoiceOver hears it after the state word, and the mark carries it as its `help` text, which SwiftUI
  shows as a tooltip on macOS and visionOS only. Merged, closed and unknown-state PRs, and PRs without a review, have no
  mark. The tap hands the URL to the system: the default browser, or an app that claims github.com links. A URL outside
  `https://github.com/<owner>/<repo>/pull/<n>` gets no link: its glyph is in `meta`. Open, draft and unknown-state PRs
  stay in view in server order; merged and closed ones fold under one last row, a button: a `chevron.right` in the glyph
  column (turned down when unfolded, like the phase and directory chevrons), "Merged and Closed" in `--muted` and the
  count "(N)" in `meta`. Folded by default; VoiceOver hears "Merged and closed: N" and the expanded or collapsed value.
  With no merged or closed PR the row is absent; with only those the section holds just this row.
- THREADS (`docs/coordinator.md`, "Closed threads"): only in a coordinator's inspector, after PULL REQUESTS and before
  FILES, shown only when at least one thread has an artifact or a pull request. The title line carries the counts on
  its right in `meta` with tabular digits, `2 open · 5 closed`, a part whose count is 0 left out. The open
  threads come first, from the session list. Each has an 8 pt state dot in the glyph column, the name in `--text`
  semibold and under it the word and clock of its session list row in `meta` (`ready to merge · 3m`); the dot
  takes that row's colour (`--wait` for `ready to merge`, `--run` working, `--done` idle). Without contact with its
  source (a session without contact with herdr, or a list from the cache) the line freezes as that row does: dimmed to
  the row's opacity, the colour kept, the clock standing at the moment contact went. VoiceOver hears the row's word,
  its clock in full words and, while frozen, the row's note ("Thread Report layout, ready to merge, for 3 minutes").
  Its artifacts and pull requests stand under it in the rows of ARTIFACTS and PULL REQUESTS, without the fold of
  merged PRs, inset past a 1 pt `--border` guide line that runs down the glyph column. An open thread with nothing
  under it is its name and state line alone. Then, on a server with `closed-threads`, the closed threads of its
  project in server order, newest close first. A closed thread with the name of an open one is the same thread file (a
  merged thread whose pane still lives) and shows once, first among the closed, with the closed state and close time;
  a thread the list shows as merged is closed too, without a time. The closed threads fold under one
  button row: a checkmark in the glyph column, `Closed` in `--muted`, then the count and the newest known close in
  `meta` (`Closed · 5 · last 12h ago`), and a `chevron.right` at the trailing end that turns down when unfolded.
  The row is at least 44 pt tall; VoiceOver hears "5 closed threads, the last closed 12 hours ago" with the expanded
  or collapsed value. Folded by default; the device remembers the choice for all sessions
  (`rarog.inspectorClosedThreadsExpanded`), and the fold fades in and out briefly with the app's content fade (its
  short linear fade under Reduce Motion). Unfolded, each closed thread has an empty glyph column, the name in
  `--muted` and under it a `meta` line `merged · 2h ago` (`merged` or `abandoned`; no time when the close is
  unknown; `· no history` when the server has neither the conversation nor its archive entry). A closed thread with
  items ends in a small outlined capsule button in `meta`, `2 artifacts · 1 PR`, that shows them under it on the
  same guide line; several may stand open at once, a merged thread keeps them open when its session leaves the list,
  and the panel forgets them when it closes. The thread lines are not buttons; VoiceOver hears "Thread Report layout,
  merged, closed 2 hours ago". The closed threads are asked for when the inspector opens, on return to the foreground,
  when the connection comes back and, while the inspector stands, when the coordinator's threads change, at most one
  request per 2 s; while a pull request waits for GitHub the request repeats every 5 s, at most 6 times. A failed
  request leaves only the open threads, without a message (`Model/InspectorThreads.swift`,
  `Views/Inspector/InspectorThreadsSection.swift`, RarogCore `ClosedThreadsStore.swift`).
- FILES is the whole tree of the session directory (`Views/Inspector/InspectorFilesSection.swift`, rules in
  `Model/InspectorFiles.swift`), with a bare title and no count: the changes show as markers in the tree and in
  Changed. The title with its chevron folds the whole tree, and the device remembers the fold for all sessions
  (`rarog.inspectorChangesCollapsed`); a directory
  folds by a tap, and directories with a change under them start open. A file row is one line: the kind letter (`A`/`M`/`D` in the git
  colours, muted) on the axis of the directory name above, the name in mono cut in the middle, and the balance `+a −b`
  on the right in `meta`. A changed file has the name in `--muted`, an unchanged one in `meta`, an ignored one in `meta`
  with a crossed eye (`eye.slash`) on the right, a deleted one in `--muted`, struck through in the muted red. A
  directory with a change anywhere under it has a small muted orange dot (`waitQuiet`) after its name, open or folded,
  and a brighter name (`--muted`); folded, it adds the `+a −b` sum. Under the tree a note says when a listing stopped at
  the server's ceiling and another when the change list does not carry every change. A tap on an existing file is its
  preview, a tap on a deleted file opens the diff on that file; a long press (a right click on a Mac) gives Preview (an
  existing file on a listing), Diff (a changed file) and Copy Path (the path relative to the session directory), on a
  directory Copy Path alone, and VoiceOver gets the same items as actions. Without the server's `files`, for a Codex
  entry and out of scope the tree comes from the `git-status` frame only, without Preview, and a tap on a changed file
  opens the diff. A row is 26 pt at the default text size and grows with the text. Under the pointer the name of every
  row (file and directory) goes to `--text`, without a plate, the app's tip shows the whole name, which the row may cut,
  and the level lines show while the pointer is over the tree; a finger lights nothing. The last commit stays in the git
  popover.
- Beside the FILES title stand All | Changed and a magnifier (both gone while the section is folded; the look is in
  `docs/design-controls.md`, "Right panel"). All is the whole tree; Changed is the tree of the change-list paths with
  every directory open, a file on a loaded listing or in the file index previewed and the rest opened as a diff. The
  device remembers the choice (`rarog.inspectorFilesMode`, All by default). The fallback tree has only changes anyway,
  so it has the magnifier alone. The magnifier shows the search field under the header and puts the keyboard in it; a
  second tap hides the field with its query, so no filter works without a field that shows it. A query kept for the
  session shows its field again when the panel comes back, without the keyboard. The field, "Search files" in mono
  `footnote` in a capsule with a magnifier, matches the path relative to the session directory without letter case, in
  the whole session directory (the server's file index; files git ignores stay in the tree only). The `.*` button on the
  right makes the query a regular expression (lit in the accent when on, a device preference
  `rarog.inspectorFilesRegex`), and "×" clears the field. The result is the tree of the first 500 hits with their
  ancestors open, the change markers, the tap and the menu of the tree; a tap on a directory there, as in Changed, folds
  it in that tree only and leaves the hand toggles of the whole tree alone. Notes under the result: no match, "Showing
  500 of N", an invalid or too slow expression (in `--err`), a cut index with the number of files searched, a server
  without the index ("Searching only the open directories."), the index on its way, and a failed index with Try Again.
  Esc in a non-empty field clears it and does nothing else; in an empty field it does nothing on the iPad and closes the
  drawer on iPhone; the field never hands Esc to the session screen, so it never interrupts the turn.
- The inspector button (`sidebar.right`) in the header icon group looks pressed while the inspector is open.

**On iPhone the inspector opens over the session**, because a phone has no room for a column beside the transcript.
Every phone, at any width and in both orientations, gets it as a drawer from the trailing edge: the panel's box at
its default width, cut on a narrow phone so 64 pt of the session stay beside it, as beside the list's drawer, full
height, without the width handle, over a dimmed session that keeps its width; the list stays as it is. Besides the
openings below, a leftward swipe from the right edge of the window opens it while nothing else (a popover, a sheet,
the session search) stands over the session, and a tap or a rightward swipe on the dimmed session or the panel, Esc
and VoiceOver's escape gesture close it; a tap on the dim reaches nothing under it, also where the message field
stands. Both swipes move the box with the finger, and a short one leaves the drawer as it was; a swipe that starts on
a file row moves the drawer and does not open the file. The open drawer holds the
keyboard: Esc closes it and never interrupts the turn, the covered message field takes no keys, and the field gets
its focus back when the drawer closes, without the on-screen keyboard where the keyboard comes on demand. Opening
the list's drawer takes the panel's drawer down, and the reverse.
It is the same view with the same sections, anchor per session, folds and diff window. The inspector button in the
header icon group and Cmd+I open it at the top and close it again, and the button looks pressed while it is open. A
tap on the left part of the status line (the context ring and git) also opens it at the top, so on a Claude session
that part of the line is always a button.
Only while the background pill stands beside it, and git has an expansion, does the line open at CHANGES: the pill
already leads to the top, and without it a jump to the bottom of the panel gets in the way. A tap on the background
pill opens the same panel at BACKGROUND instead of the background tasks popover. The phone has no git popover, and
with it no last commit row. Only a person opens the panel; a screen change closes it like any window, and coming
back to the session does not reopen it. Code: `Views/Inspector/InspectorDrawer.swift`, rules in
`Model/InspectorSheet.swift`.

### Transcript and sidebar

Readability rules for the transcript and the list. They live on the client; the protocol does not know them.

- **Single-line paths keep their last 3 segments** in the tool card summary and the list card's activity line:
  cutting the end would take the file name, the only thing that tells steps apart. The expanded `detail` stays full;
  URLs are never cut. The activity row under the field shows only the file name of a read or an edit.
- **A `— HH:MM —` time marker after a break of ≥ 10 min** stands above a reply, not on tool steps alone, the first
  message or entries in flight. The break counts from the `at` of the previous message, i.e. from the START of a
  merged turn, because the protocol does not know where a turn ends. A prompt shows its time at its bubble. A
  calendar day change gives a date separator (`— Fri, Oct 9 —`) above the first visible row of the new day.
- **The NEW line before the first unread message**: a `--new` machine label between two hairlines, like unread in
  the list, because it is the only spot in the transcript people LOOK for; no motion, no time. The DEVICE's memory
  sets the line, not the server, and during a visit it does not jump with live messages. Coming back from the
  background starts a new visit: the line moves to where the device saved its place. It stands only above a new
  agent message or notice, never above a human prompt or inside a collapsed step series.
- **Copying a reply goes through selection, with no role labels**: no copy-all button, the code block icon copies a
  block, and VoiceOver hears the role ("Turns in the transcript"). With a pointer a drag selects across messages and
  the list scrolls by itself at its top and bottom edge; with a finger a selection across messages goes through
  Select More… in the selection menu, which opens the Transcript Text window.
- **The sticky quote bar is a button** that opens the Prompts in This Session popover: a prompt per row with its time,
  the current one marked, a tap jumps to its turn. The bar hides at the bottom and at the top on purpose: the need to
  navigate comes with scrolling up.
- **Idle agents always stay on the list, muted.** A fold for 24 idle agents would hide the most common place to come
  back to. The row dims on two axes: regular weight instead of medium (a non-color signal) and `--idle-ink`, 2.9–3.2:1
  on the list box, `--sidebar` and `--bg` in the dark theme and 2.6–3.1:1 in the light one, a DELIBERATE EXCEPTION to
  4.5:1 that stays within 2.5–4.5:1: twenty idle rows are a backdrop for two active ones, and `--muted` and
  `--muted-2` differ too little on a device. The exception covers ONLY a row that does nothing; the accessibility name
  carries the content, and the state dot keeps full color. Rows with an attention rank (a decision, an UNREAD result,
  a failure), a live background task or the open session keep full color, and opening a long-idle session does NOT
  move its row. A stale row (no contact with herdr, a cached list) wins over muting: full ink at opacity 0.55,
  because "I don't know if this is true" matters more than "nothing happens here". No seam separates active and
  muted rows: a line would read as a floor header.
- **The agent list has no state floors** (no "waiting for you" / "working" headers); sessions stand in the project
  tree. A working row has a quiet stage line and a thin `--run` workflow bar, one segment per plan phase, growing in
  steps without animation, because the step is the truth. A state change gets no flash and no vertical motion; only
  the dot plays its change ("Motion").
- **The engine label marks a state-only row before the tap**: a Codex or Antigravity CLI row differs in everything
  the phone cannot do (no transcript, no send), so its first line carries a quiet engine tag after the title, `codex`
  or `agy`. It
  is a TAG, not a state: only the dot may have color. The accessibility name says the product name ("Codex",
  "Antigravity CLI") INSTEAD OF "out of scope", which would point to `RAROG_HERDR_ROOTS`, a setting unrelated to this
  row. One map gives the tag and the name to the list, the session search and VoiceOver (`UICopy.engineLabel`).
- **The Google Vertex tag marks a conversation of the user's Google Cloud**: the same quiet outlined tag, `Vertex`,
  after the title, when the server says the conversation is from Vertex. It has no state color, also while the session
  does not run through Vertex; the message field says that ("Composer"). VoiceOver hears "Vertex" after the name. The
  session header has no such label.
- **An agent in a Rarog terminal leads to the TERMINAL, not to a screen of its own**, because a screen with one
  sentence and a button to the terminal would be a stopover. Its row and notification open the terminal, with the row
  selection lit on that route, and it gets no tab of its own: its tab is the terminal tab. The sentence "Codex runs in
  a herdr pane, so Rarog sees only its state. Read and answer in herdr." (for Antigravity CLI the same sentence with
  its name) stays for a pane from a MANUAL herdr tab, where there is nowhere to go.
- **A session title wraps to 2 lines**, because a cut would take the end of the phrase. **Duplicate sessions get an
  `#n` suffix** by the project + name pair, numbered from the oldest. **The project path shows in the header only for
  an ambiguous name**: under a unique `app` header, `~/Projects/client/app` would repeat the name.
- **Project name and branch never share a line**: the header is the name with the agent count after it, and under
  it `branch ↑3 ↓1 · path`. On one line every shrink rule would pick WHICH identity gets cut, and a long branch would cut
  both. The branch is cut in the middle, the path from the start, and the arrows never.
- **The header buttons are always three 30 pt circles** at the trailing end of the header, vertically centred:
  "+", the pop-up terminal and "⋯", in that order, at every project and whatever the server offers
  (`TreeHeaderCircleStyle` in `Views/List/ProjectTreeHeaderRow.swift`). Each circle has the control fill of the
  list's ground (`ctl` of the box beside a session, of the phone list on the phone, as the filter bar and Inbox
  above them) with the `--muted` glyph of round icon buttons, lit to `--text` under the pointer; at accessibility
  text sizes a long press shows the large content viewer. The header is one VoiceOver element that ignores its
  children, so every circle is a separate button after it.
- **The "+" circle starts a session in that project at once** (`plus`), without the form: the same quick start as
  New Session in the header's context menu (`RarogNavigation.createSession(in:store:)`), dimmed while a start is
  under way. For VoiceOver: "New Session".
- **The pop-up terminal circle stands in the middle at every project**, also while the server has the terminal off:
  then a tap says so in a sentence (`togglePopup`) instead of opening a window. Otherwise a tap opens that
  project's shell in the Cmd+F window, whatever stands on the screen; a second tap closes it. The circle has no on
  state: with that window open it looks like "+" and "⋯". For VoiceOver: "Pop-up terminal in <project>".
- **The "⋯" circle opens a system menu** (`Views/List/TreeMoreMenu.swift`, `ellipsis`, for VoiceOver "More"): Recent
  Sessions (`clock.arrow.circlepath`) opens Recent Sessions of that project without entering a session, and Project
  Note (`note.text`, only on a server with notes) shows the note's state as its subtitle ("empty", "has content",
  "not saved on this device") and opens the note as the note tab does: with content the popover at the header (a
  sheet on the phone), otherwise the form. The circle carries no mark for the note; amber stays on the note tab.
  On a server that keeps open projects, a separator and the red Close Project (`xmark.circle`, destructive role)
  end the menu; the list from the cache has no such item. Close Project closes everything of the project on the
  server: its agents (Codex too), its terminals and its pop-up terminal windows. When there is any of that, a system
  alert asks first: the title names the project ("Close Project atlas?"), the message says what the close ends in
  one sentence and that the project leaves the list ("You'll close 8 agents, 2 of them working, and the project's
  terminals. The project leaves the list."; the working clause only when someone works, the terminals only when the
  project has any, and with no agent the number of terminals), and the buttons are Cancel and the red Close. The
  counts come after one fresh read of the terminal list. A project with nothing to close closes at once, but only
  when that read succeeded; otherwise the alert asks anyway.
  After a full close the app leaves the project only when the screen still shows it, one of its sessions or its
  terminal (the phone goes back to the list), and closes its pop-up terminal window. A partial close says under the
  tab bar how much is left and keeps the project open; a screen whose session or terminal the close ended shows the
  project's screen instead. A refusal says the server's sentence. The items keep a fixed order from the top. The
  header's context menu keeps New Session, New Terminal and Project Note. The session header has no Recent Sessions.
- **The header circles stand close, at equal gaps**: 4 pt between every two circles, more only where a target needs
  it; each target is 44 pt high and at least 36 pt wide, the targets touch and never overlap, and the last one
  reaches through the cell's trailing inset (`Model/TreeHeaderButtonGeometry`).
- **The Settings gear at the top of the list stands 12 pt from the list box's edge** while the title fits beside
  the buttons (`SessionListMetrics.headerBar`). The group opens with the magnifier of the session search ("Session
  search"). Every button of the list bar is a filled circle on the list's ground (`ListBarCircleStyle`: `ctl` with
  `--muted` ink, the pointer lights the ink to `--text`), 44 pt, 6 pt apart; the targets touch, each reaching half
  the gap past its circle. While New Session or Settings stands open, its circle has `ctlOn` with the selected rim
  and `--text` ink. Where the server offers the voice conversation across sessions, a waveform
  circle stands before New Session (`VoiceAgentSessionsListButton`), and the list title keeps
  room for it (`SessionListMetrics.headerMinWidth`). "AGENTS (N)" starts 16 pt inside the list box, and in the
  stack 16 pt from the column's edge (`ListHeaderLine`); it opens the menu of the Active only mode, where it reads
  "ACTIVE (N)", and a chevron follows it where it fits (`SessionListMetrics.headerChevronFits`). On a folded
  foldable the title's menu, the magnifier, New Session and Settings stand in the system's vertical strip, the menu
  first (`line.3.horizontal.decrease`), and the filter segments with Inbox take the title's row in the bar, so the
  cards start one row higher (`ListStripItems`, `ListFilterBarLine`). The bar measures
  it at the current text size and count
  (`ListHeaderTitle.width`) and keeps it 16 pt before the first button's target, counted from where the title stands
  (8 pt further in beside a session, where the box starts 8 pt in); the title line and the button group size their
  circles from the same position. Beside a session the gear ends where the Inbox circle of the filter row under it
  ends, 12 pt from the box's edge: where the title does not fit, the circles shrink to 40 pt first (four circles in
  a 340 pt column at the default text size), and the gear's margin gives way only where 40 pt circles at 12 pt
  still leave the title less than its 16 pt, down to 3.5 pt (four circles beside a two-digit count in a 320 pt
  column: 6.5 pt). On the list alone the gear's margin gives way first (a 44 pt circle down to 1.5 pt), and then the
  circles shrink to 40 pt (four circles in a 320 pt column at the default text size).
  With four buttons at the largest standard text size the title still runs under the magnifier's target: by 14 pt
  in a 320 pt column on the list alone, and beside a session by 22 pt in a 320 pt column and 2 pt in a 340 pt one. These
  overlaps are accepted: the circles keep their least size, gap and margin, and the column keeps its width. While
  that conversation runs, the title stays and a circle of the bar's circles' size filled with the state's tone, with
  the voice bars inside, stands where the waveform stood and ends the conversation on a tap
  (`VoiceAgentSessionsLitCircle`); with the list off screen the same circle stands in the session header or the
  Inbox's header. On a folded foldable the magnifier, New Session and Settings stand in the system strip on the
  trailing edge, drawn by the strip like its own items, and the bar keeps the title and the voice circle; the filter
  row under the bar does not change (`Views/List/ListStripItems`).
- **A WAITING row says what it waits for** on its second line, in the waiting colour, without the state word (the
  clock stays at the end of the first line), in the grammar `<kind>: <what> · <tail>`: `permission: Bash · pnpm test`
  (a path for `Edit`, `Write` or `Read`), `plan`, `question 1/3: Which file?`, `dialog: directory trust`, `dialog in
  the terminal · no digit`; the kind words are SHARED with the decision card label. A waiting row has no stage line.
  Until the dialog text arrives (1–2 s) the second line is the state word (`waiting for permission`), so the row keeps
  its height when the detail comes. A pane outside Rarog's roots, whose screen Rarog does not read, keeps the state
  word, and so does a row without contact with herdr.
- **The green dot at the background task line and on the N in background pill is a WORK SIGN**: it shows only when a
  task on the list works. A subagent in standby (its turn ended, it waits for its own background command) works while
  that command is known to Rarog: with only subagents in standby the line has an hourglass (green, the waiting colour
  after a long wait) in place of the word `waiting:`, then `subagent · <description>`, with the dot only while one of
  them waits on a known own command, and the pill counts every task, with the dot by the same rule. A subagent that
  waits long on its own command adds the warning mark of its stage after the pill's dot. An open workflow run on the
  list takes the line first, during a turn and after it; without one, a live delegation from the activity (`subagent:
  …`, `workflow: …`) takes precedence under a working row and keeps its dot.
- **The scroll-to-bottom button is an arrow in a circle, with no text**: a 36 pt circle on the column axis above the
  field, with a 44 × 44 pt touch target. Its name (Scroll to Bottom) reaches VoiceOver and the Large Content Viewer
  only. The arrow is a graphic, so it needs 3:1 against the circle in both themes.
- **The scroll-to-bottom button changes tone and name while a decision waits**: the arrow and the outline turn
  `--wait`, and VoiceOver reads Scroll to Decision. The decision card sits at the BOTTOM of the transcript, so the jump
  down is the jump to it. A card in the decision dock (`DecisionDock.mode = .dock`) is always on screen, so with it the
  button stays plain and reads Scroll to Bottom.
- **The N new messages pill** says how many messages the person missed, at the top of the transcript, only while this
  visit's NEW line is ABOVE the screen; a tap scrolls the line to just under the quote bar. It goes out only when a
  human GESTURE brings the line on screen, and does not come back in this visit: a scroll from code (landing on
  entry, loading, Scroll to Bottom) does not "read" for the person. It appears once the scroll settles, so it does
  not flicker while content loads. The count is agent TEXT BLOCKS from the line down (a merged turn after a server
  restart would count as one message); tools, prompts and notices do not count. It wears the scroll-to-bottom button's
  material ("Glass") at a height of its own (a `footnote` line with 7 pt above and below), and there is no permanent
  jump-to-first button.
- **The × on the pill** closes it and marks the messages as read, without scrolling: the pill and the NEW line vanish
  for the visit, "read" goes to the device memory at once, and VoiceOver offers it as the pill's Mark as read action.

### Native app list: project tree

The only list layout on iPad and iPhone. Code: `Views/List/ProjectTreeList.swift`; spacing in `SessionListMetrics`,
row roles and card slices in `ProjectTreeRowLayout` (`Model/ProjectTreeRows.swift`), the card in
`Views/List/TreeCardSlice.swift`, its colors in `Theme/PaletteTokens+Tree.swift`.

- **Tree**: one list over the column. Every project is a card (described below); its header starts it. A project
  header is 54 pt high, folded or not (`ProjectCardHeaderMetrics`): a fold chevron, the name in semibold mono and
  7 pt after it the agent count without a bracket, `willow 2`, in `caption` mono on the name's baseline, without the
  weight and in `--muted-2`, in the light theme a step darker (#66666E) (only above zero; the name truncates before
  it, the count stays), and under it the branch with `↑`/`↓` and, for an ambiguous name, the path; a project without
  a branch says "no repository" there in the same ink ("branch unknown" when only its worktree sessions know a
  branch), so every header has two lines and its chevron stands on their middle. The header circles stand at its
  trailing end. The whole header folds and lights up under the pointer as one plate.
  An agent's dot stands under the header's chevron, 16 pt inside the card, so its title starts just before the
  project name; a one-line agent row is 44 pt, a two-line one 52 pt (60 pt with the workflow bar). Agents show the
  session name alone. A folded project hides every agent, whatever its state: only the selected session and the one
  opened last stay under its header. The header's
  model counts all the project's agents by the state of their dots
  (`ProjectCardAggregate`: failed, waiting, unread, working, quiet, and merged threads apart, each agent once), and a
  folded header draws that count in the branch's place, swapping with the fold (the line going fades out before the
  line coming fades in, `Motion.swap`, so the two never overlap): one 7 pt dot per group with its
  count, the most urgent first, merged threads as an empty ring in `--muted-2` (`ProjectCardDotsLine`). Failed and
  waiting counts are bold in their state's text color, the others `--muted`; with Differentiate Without Color each
  count says its group ("1 waiting"). Both lines keep their room, so folding moves neither the name nor the height.
  The line never widens the header: a group that does not fit whole drops out with the ones after it, so the most
  urgent stay. VoiceOver hears every group after the fold state: "collapsed, 0 of 3 shown, 1 waiting, 1 working, 1 idle"
  (`ProjectTreeHeaderModel.spokenValue`); an unfolded header says "expanded" alone, its rows carry the state. Under
  a filter segment a folded project with an agent in the segment keeps its header without rows, and the segment
  shows no empty notice. The app never folds or unfolds anything by itself; a
  new project is unfolded.
  On a server that keeps open projects, a project comes onto the list with its first session and stays after its
  last one closes, until Close Project in its "⋯" menu: its card then has no count and no chevron, its second line
  says "no agents" in the branch's place (VoiceOver hears it as the header's value), and a tap opens the project
  screen with New Session. Such a card stands under All only, and the list draws the tree for it also with no
  session at all. On a server without open projects a project has a header only while it has a session: it leaves
  the list with its last session and comes back with the next new session in its directory (a pinned one comes back
  on top, its pin kept). Recent projects from the session history appear only as pills in the New Session window.
- **Pinned project**: a small `pin.fill` glyph after the name and the count, in the count's quiet color, hidden from
  VoiceOver, which hears "pinned" in the header's value next to the fold state. The name truncates before the glyph,
  and the glyph never pushes the header buttons out. There is no "Pinned" section header.
- **Scrolling on collapse.** The list does not jump when a project unfolds: it stays in place and grows downward.
  1. A manual fold or unfold of one project (the chevron, a tap on the header, Return, a VoiceOver action) does not
     scroll: the header stays to the point, and its agents appear or vanish under it with animation. When the list
     sat at its end and the content shrinks, UIKit trims the offset itself; that is not the anchor.
  2. Any other change of rows (Collapse All, Expand All, Pin and Unpin, a new or closed session, a new project)
     keeps the open session that was FULLY on screen at the same point of the visible list (`TreeListAnchor`), as
     close as the content allows at the end. The two "all" actions animate, so the session moves away and comes back
     (measured in the simulator: up to 197 pt on collapse and 940 pt on expand, over ~0.5 s). A height change alone,
     with no change of identity, is outside the rule.
  3. The anchor does nothing when the open session is not fully on screen, nothing is selected, a finger is on the
     list or it is decelerating, or the list column is hidden (Cmd+B) or absent.
- **The header context menu** (touch and hold, or a right click): New Session, New Terminal, Project Note (when notes
  work), Pin Project or Unpin Project, Collapse All, Expand All; the list has no visible +. VoiceOver gets Pin and
  Unpin as an action of the header. New Session and New Terminal do what the tab bar's +
  menu does: the session starts at once with the remembered settings, the app enters it, and its row stands selected
  under the header without unfolding a folded project. New Terminal is disabled without a terminal on the server, both
  are disabled while creating, and a start block does not disable New Session: the tap says the reason.
- **Rename in place.** An agent row's context menu starts with Rename; a double click with a pointer (trackpad,
  mouse) does the same, while a finger tap still opens the session at once. The row turns into a field: an accent
  outline (`--wait`), the whole name selected, and under it the counter `n / 48` and `↩ save · Esc cancel`. Without
  a hardware keyboard Cancel stands at the end of the field's line (a 44 pt target) and the hint reads
  `✓ save · tap outside to cancel`, because touch has no Esc. The field
  takes at most 48 characters (UTF-16 units, as the server counts a label) and turns a pasted line break into a space.
  Return sends `/rename <name>` to the session the ordinary way of a message, so its bubble stays in the transcript,
  and the row shows the new name at once, as the card will get it (at most eight words). An empty name or the current
  one sends nothing; Esc, Cancel, losing focus, a tap elsewhere, opening another screen and the app going to the
  background cancel. Every opening of the field starts over, so Return, Cancel and the tap elsewhere
  act on the next rename of the same row as on the first. Without the server's label within 10 s, or after a
  refused send, the old name comes back and a sentence card says why. The item is there during a turn (Claude Code
  renames at once and the turn goes on); a Codex session, an agent in a terminal, a session without a send channel
  and the cached list have none. Tabs and the session header do not rename.
- **Terminals row.** Under All, an expanded card whose project has shell terminals ends with one quiet row, folded
  away with the card's agents: the terminal glyph where an agent's dot stands, "2 terminals" in `--text-2` semibold
  mono, the terminals' labels in `--muted-2` mono, truncated, and a chevron in a 44 pt target, no state dot. A
  terminal's label is the name the user gave it, else its process. A tap unfolds the terminals under the row, inside
  the card, on the iPad and the iPhone alike, and a second tap folds them; folding the card folds them too, and a tap
  on another card's row moves them there (one card's terminals stand unfolded at a time). Each terminal, and the New
  Terminal item under them, is a list row of the card, so they come and go the way a card's agent rows do when the
  card expands and collapses: the row stays, the rows fade in under it while the cards below slide down with them on
  the card's 0.36 s curve, and on a fold the rows go at once and the cards below slide up at the next display frame
  (the card's two-step fold); the card's bottom corners move to the last row with the motion. Unfolded, the row is
  not selected: only its chevron turns down like a card's. Each terminal is a row one step deeper than the row's
  glyph: the glyph, the label in medium mono and, under a given name, the process. A tap on the row opens the terminal,
  and the row of the terminal open in the detail takes the selection plate of an open agent's row; opening another tab
  moves it. Beside a screen a double tap or a double click on the row, and anywhere Rename in its context menu (touch
  and hold, secondary click), turns
  the row into the rename field of the list on one line (accent outline, the counter after it, Cancel without a
  hardware keyboard, no keys line) with the server's limit for a terminal name. The context menu also has Close
  Terminal, and a swipe to the left shows it as the red pill of an agent row's close; both close the terminal at
  once, the gesture being the confirmation, and the row leaves with the terminal. A terminal open in the detail is
  left first, for the project's last session, and a close that fails says why on a sentence card. Until the
  server answers, the terminal does not open again: a tap on its row does nothing, a second close sends nothing, and
  a terminal opened meanwhile from its tab is left when the close lands. VoiceOver has
  Rename and Close Terminal as actions of the row. The field takes the row's place at the row's
  height, so opening the field and closing it with Return or Esc never moves the cards below. Return stores the name
  and every label shows it at once; an empty name clears it, and a refusal keeps the old one with a sentence card. A
  first name or a cleared one adds or removes the process line under it, and the row's height changes with it. Under a
  line, New Terminal (Shift+Cmd+N) acts on the card's project, a row with its shortcut in mono at the trailing edge,
  without a context menu or a swipe; the line belongs to it, above its plate, and runs inside the card with the same
  margin on both sides. The pop-up terminal has no item here (the card header's terminal button and Cmd+F open it).
  The pointer lights the terminals row, folded or unfolded, as it lights an agent row; each terminal and New Terminal
  take the card's quiet pointer plate over their own cells like an agent row (New Terminal none while it cannot
  act). The rows under the terminals row are no list selection (a terminal's plate
  follows the detail, not the list), and VoiceOver hears the project's terminals named once, on the first terminal's
  row.
- **A sentence under the bar over the list.** A sentence card (a refused start of a session or a terminal, a refused
  close, a rename that did not take) sits under the tab bar; when the list covers the screen (alone or as the open
  drawer) it lands at the top of the list instead, and while the session search window stands, inside that window
  beside its field, so a refusal never vanishes without a word. VoiceOver hears it once
  (`RarogNavigation.post`); it goes out after 5 s or on a tap.
- **Project cards**: every project is a card with a 16 pt corner, 8 pt from both sides of the column, from its
  header to its last row on screen (a folded card keeps its selected row, and a selected thread's coordinator, inside
  it). On a folded foldable the phone's list runs under the trailing strip: the cards end 8 pt from the screen's edge,
  under the strip and its clock, while the rows' content and the header's three circles end where they would inside
  the safe area, so the strip covers neither; a swiped row's trailing action stands at the card's end, under the
  strip. No tree line. The fill is the neutral ink at 3.5 % over the column, stored opaque so the slices join without
  a seam (`treeCard`); in the light theme black at 2.5 % on the white box and a step toward white on the grey stacked
  column, where black would take the branch line under 4.5:1. Each row draws its own slice of the card in its
  content (`TreeCardSlice`: header on top, rows in the middle, the last row at the bottom), not in the cell
  background, because the list reapplies cell backgrounds only after the animation (measured: 0.47 s in a UIKit
  test, 0.7–4 s on a recording) and the card would break apart. Folding and unfolding takes 0.36 s on the app's one
  curve; a header that gains or loses its rows rounds or squares its bottom corners with it. A fold with motion goes
  in two steps (`ProjectTreeRows+Fold.swift`): the rows it takes from under the card, below its last kept row, go at
  once, card slice and content, and at the next display frame the fold runs and the cards below slide up, so the gap
  under the folding card shows only the column in every frame (with Reduce Motion one step); a card's terminals fold
  the same way, and unfold like the card's rows. A row that slides inside
  its card while the rows above it fade (a fold or unfold around a kept row) keeps an underlay below every cell, the
  card from the header's middle (from the list's top when the header has scrolled out of the list) to that row's
  middle, or to its bottom in the row's own shape while it moves down, until it rests, so the list never shows through
  the card and the underlay, a frame behind the move, never reaches a gap between cards; a card that moves whole has
  none, also when it moves past the place of rows it gives up (its terminals fold while another card's unfold above
  it), when the list sets its rows' new places out of order in the update, and when a row coming into view starts
  from the list's estimated place inside the cell above it (the two close to touching on the same curve), and neither
  has a row the list places without an animation while it scrolls (a reused cell put at its new row, a row resized
  once filled). A swiped row leaves a copy of its slice at its resting place, whole and in the card's colours from
  the swipe's first frame (it is built and enters the list outside the list's swipe animation, so neither its frame
  nor its corner and colours animate in); the copy and the underlay follow a theme change. Cards stand 8 pt apart,
  whatever their last row,
  and a card ends 4 pt under its last row (a folded card under its header: 54 + 4 pt), so the last row's plate never
  touches the card's edge; neither grows with type. Those 4 pt lie below the last row's cell, and the first card's top
  corners lie in the list's first cell. The phone's list clips its cells, each to its bounds and its first cell to
  the list's own top corners, wider than the card's, and sets that clip again whenever it places a cell (a fold or an
  unfold) or updates it for a new state, such as a finger down on the row. Clipped, a card's bottom corners end in a
  flat cut and the first card's top corners take the list's curve, off-centre on the leading side; so the cell of a
  row that rounds an edge of its card never clips: the slice watches the cell's clip and takes it off each time
  (`TreeCardSliceView.releaseCellClip`).
- **Plates in a card**: the selected row's plate is the neutral ink at 6 % over the card (3.5 % in the light theme)
  with a flat 10 % rim, 5 pt inside the card on both sides, and 5 pt under the card's top edge on a header and above
  its bottom edge on the card's last row, so its 11 pt corner is concentric with the card's; the row's content ends
  9 pt inside it. Each row of a card has its plate in its own cell, the unfolded terminals and their items too; a
  row with a line at its top (Pop-Up Terminal) starts its plate under the line. Under the pointer a row gets a plate
  without a rim, white 4 % in the dark theme
  and black 2.5 % in the light one, so it never reads as the selection; a header's pointer plate is quieter (2.5 % and
  2 %), so its branch line keeps 4.5:1 on the active card. The light steps are low because the card and its plates
  together darken white, and the background-wait dot keeps 3:1 only down to about #EDEDED: every state dot keeps 3:1
  on the card and on both plates, except the quiet dot on the dark plates, which stays in the idle ink's band.
- **The active project**, the one whose session or terminal is on screen (on the phone's list, the project of the
  last visited session, whose row keeps the selection plate), has a brighter card (5 %, light 3.5 % on
  the white box) with a 12 % rim, stronger than a row's. A coordinator's dotted thread connectors take `treeGuide`
  (`treeGuideActive` in the active card), ornament in the 1.15–1.40:1 band. The Cmd+1–9 digits stand on the tab bar
  only, not in the agent rows.
- **The scheduled-task clock:** an agent row whose session has armed crons (`SessionSummary.scheduledTasks`, without
  the expired ones) has a `clock` glyph right after its title, so it stands at the same place in every row and the
  trailing edge stays free for a coordinator's chevron; in `--note-ink` (`ScheduledClock` in `SessionRow.swift`), the muted amber
  of a note with content, not `--wait`, which means "needs you": a cron is information. The pointer shows the count
  and the next run
  ("2 scheduled tasks · next 22:14", the time in the device zone); VoiceOver hears the same at the end of the row
  sentence, and the glyph is hidden (`SessionRowModel.scheduledMark`, `scheduledText`). A list read from the device
  cache has no clock: the cache drops the field.

### Native app list: footer bar

The bottom of the list is one bar docked to the bottom edge, from one side of the column to the other, with the list
scrolling under it. While no rows stand under it the bar is solid, a step off the list (`boxFooter` `#1A1A1A` in the
box, `boxFooterPhone` `#121212` on the phone, `#F7F7FA` light), with a quiet 1 px `--border` line along its top edge.
While rows pass beneath it turns to glass: a system blur (`ultraThinMaterial`, no Liquid Glass rim) under its rest
color at 0.6, so the rows show through, with the list edge (below). The header block above the list (the navigation
bar's band and the filter row, 6 pt under the row) does the same mirrored: the list's own ground at rest, flush with
it, and `#101010` over the blur at 0.64 dark (0.84 light, the list's ground) while the list is scrolled up. The dark
values are the lowest that keep the edges' inks at 4.5:1 over the brightest rows.
The state is pure scroll geometry (`ListEdgeState`): an edge turns to glass once more than 2 pt of rows are hidden
under it, and rubber-band overscroll hides nothing.

- **Edge**: while rows pass beneath, a 1 pt hairline of white 8 % (black 14 % light, `ListEdge.lineAlpha`) right
  outside the surface, facing the rows, and a soft shadow cast onto them, the CSS `0 ∓10px 20px -12px` (black 0.7
  dark, 0.2 light). The shadow is the New Session footer's (`PaletteTokens.FooterEdge`); its hairline is brighter.
  Increase Contrast draws the high hairline in
  every state. Reduce Transparency draws the glass color solid and keeps the edge.
- **One edge**: the list has no system scroll edge effect at either end: the soft one fades the rows before the glass
  could show them, and the automatic one turns hard beside an open session (a hairline and an opaque band). On a Mac,
  where the iOS app gets no edge effect at all, the header surface keeps rows from showing sharp behind the title.
- **Contrast**: every footer ink keeps 4.5:1 at rest, on the solid glass and on the glass over the brightest rows
  beneath (`#3D3D3D`, measured under the field card); the header's title and filter labels too
  (`GlassCardContrastTests`). Values: `PaletteTokens.ListEdge`; the look per state: `ListEdgeStateTests`.

Code: `Views/List/Footer/` and `Views/List/ListEdgeSurface.swift`; geometry in `ListFooterMetrics`, content in
`ListFooterCardModel`.

- **Place**: the surface reaches the column sides and the bottom edge of the screen. The content stands 16 pt from the
  column sides (10 + 6 pt), 12 pt under the top line (9 pt padding plus `contentDrop` 3 pt), and beside a session
  15 pt over the bottom edge (4 pt padding plus `ListFooterMetrics.bottomGap` 14 pt minus the same 3 pt), on one line
  with the message field card; on the list alone (the phone) 30 pt (`ListFooterMetrics.barBottomGap`), clear of the home
  indicator; lines 8 pt apart.
  Neither the keyboard nor the iPadOS shortcut bar of a hardware keyboard lifts it; an on-screen keyboard covers it.
- **Lines**: on the left the account e-mail (cut at the end), under it the machine line ("Mac · tailnet", mono, cut
  in the middle), and under that the 5H and 7D fields side by side (one row with the label, a 5 pt bar and the
  percent, the reset under it: "in 2h 44m", from a day on "in 2d · 11/14", or "no reading"). On the right, beside the whole left
  column, a vertical hairline and three machine columns: the number on top, the label (CPU / RAM / DSK) at the bottom
  and between them a bar growing from the bottom that takes the column's height (at least 18 pt). A server without
  the machine route has no columns and no hairline.
- **Type**: 13 pt for the account lines and the reset, 12.5 pt for the labels, 14.5 pt for the percents and 13 pt for
  the machine numbers at the default text size; on the iPhone the left column (account lines and limit fields) is
  1 pt larger, the machine columns keep their size. All follow Dynamic Type.
- **Text colors**: values in `--text-2`, labels `--muted`, quiet lines and missing values `--muted-2`; `--wait` and `--err`
  only on the window or metric above its threshold (label, number and bar). Font sizes follow Dynamic Type.
- **Steady height**: the skeleton has the labels and ghost plates in the place of numbers, and the e-mail and the
  machine line each reserve their line (two at accessibility sizes), so the first reading does not move the bar.
  Larger text drops the machine columns first, then stacks the limit fields; at accessibility sizes the machine
  numbers live only in the Usage sheet.
- **Not a control**: the bar does not react to a tap or the pointer and opens nothing. VoiceOver hears it as one
  static element: one sentence of limits and machine, no hint. The details (per-model window, reading times, what
  each machine number means, stale notes) are in the Usage sheet of the `/usage` app command.
- **Server update**: when the server is older than the app, the bar's first line is a quiet update row, the bar's
  one tap target (≥ 44 pt). It opens the update steps (`ServerUpdateSheet`) with the update command: a popover at a
  regular width, a sheet in a compact window.

### Session search

A window that finds a tab of any project by the name of its session, its project or its branch, so a tab is a few
typed letters away instead of a scroll down the list. Code: `SessionSearch/` (the window, its keys and rows) and
`RarogCore/SessionSearch/` (matching and order). Three entries open it:

- **Cmd+K** (Search Sessions in the Project menu; in the terminal too) and **the magnifier**, the first icon of the
  session list's header on the iPad and the iPhone: the window over every project, with the field focused. Cmd+K
  with the window open closes it.
- **A tap** (finger or pointer) **on the current tab**, also a terminal tab: the same window over every project,
  centred. The field takes the focus only with a hardware keyboard, so the tap brings up no on-screen keyboard. The
  current tab of a terminal that is still being opened has no id yet, so a tap on that tab opens nothing.
- **The siblings chip** ("●● +N"): the project's window, the search scoped to the bar's project, standing under the
  tab bar. The chip opens it also when no session tab of the project is current (a terminal being opened, a
  terminal with no kept session); then no row is selected.

The window stays silent before login and while anything is presented (a sheet, a popover, a terminal window). It
stays open until a row is picked or the window is closed.

- **Window** (Cmd+K, the magnifier, the current tab): on the iPad centred across the app window, width
  min(560 pt, window − 32 pt), at most 70 % of its height. Its top edge stays in place whatever the number of rows:
  typing that narrows the rows moves only the bottom edge, so the field does not slide away. At the top a magnifier
  glyph, in a scoped window the chip "in harbor" (the project's name on the fill of a chosen control, `ctlOn` over
  `--surface`), and the field "Search sessions and projects". At most 8 rows without scrolling; more rows scroll
  inside, and the selected row stays in view. The popover glass (see the popover type), a hairline, the block radius
  and a shadow drawn only outside the window, so it does not darken what shows through; no dimming underneath. It
  appears and vanishes at once, without animation. On the iPhone the field stands at the bottom, above the keyboard
  when it shows (after a tap on the current tab without a hardware keyboard it does not), with a Cancel button
  after it, and the rows run upward, the project rows and then the best match nearest the field; width
  window − 16 pt, height up to the room above the keyboard.
- **Project's window** (from the chip), on the iPad and the iPhone alike: its top-leading corner
  4 pt under the tab bar, on the leading edge of the first tab's plate, so the chip stands above it; 340 pt wide
  (window − 16 pt when narrower), kept 8 pt inside the app window, as tall as the room below allows
  (`SessionSearchPlacement`). The field at the top and the rows top-down on the iPhone too. The popover glass (the
  `popoverGlass` tint over a blur, a solid color with Reduce Transparency), the popover radius (22 pt), the `--border`
  hairline and a deeper shadow. The rows keep the bar's order: sessions from the oldest, a line, then the terminals.
  A row ends with the Cmd key of its tab ("⌘1" on the open session, "⌘2"…"⌘9" on the terminals,
  `ShortcutMenu.Numbering`; the other sessions have none) in `--muted-2` mono, with a hardware keyboard only; VoiceOver
  reads the key as the row's value. The title is `--text`
  at medium weight (regular for an idle session). The you're here pill shows only while the selection stands on
  another row. The window follows the tab bar
  when the bar moves (the iPad window narrows and the list column hides). It is an overlay, never a presented
  controller, so the presentation gate never closes it.
- **Session row:** the state dot, the session's name with "#n" of a repeated name and a you're here pill on the tab on
  screen; the Cmd key stays at the end of this line. Under it "project · branch" in mono and the secondary ink, then
  the state word in its color (with "· codex" or "· agy" for a state-only entry) and the time, so a long state word
  never truncates the name; the path gives way first. A session that waits for a decision has a third line
  with what it waits for, in its state color. An idle session's name is `--muted`; a row without contact with its
  source is dimmed and shows no time.
- **Terminal row:** the terminal glyph in `--muted-2` in the place of the dot (a terminal has no state color, like
  its tab), the tab label (the foreground process) and "project · Terminal N". A Rarog terminal with an agent inside
  is one row, the terminal's tab, with the agent's session name, branch, state and time; its glyph takes the
  agent's state color.
- **Project row:** a plus glyph in the place of the dot, "New Session · project" with the matched part of the
  project's name marked, and a Terminal button at its end (the terminal glyph and "Terminal" in the secondary ink,
  with the ghost outline). When another project the window knows has the same name, the project's short path
  (`~/work/harbor`) follows the name in the secondary ink and is read after it; it is never matched. The row and the
  Terminal button are two buttons on one plate, each at least 44 pt tall, the Terminal button also 44 pt wide;
  VoiceOver reads the row as "New Session, project" and the button as "New Terminal in project". The Terminal button
  is dimmed and does nothing where the list's New Terminal does nothing (the terminal off, a session being created).
- **Matches** in the name, the project and the branch are bold `--text` on the `searchMatch` mark: the waiting ink
  at 20 % (dark) or 25 % (light) over `--surface`, opaque, so it looks the same on the glass, the hover fill and the
  selection, and shows on each. A mark covers whole characters, never half of a composed character or an emoji.
- **Selection** in both windows is the "where you are" plate of the list (`rowSelected`, white or black 6 %, with
  the flat `selectedRowRim`, the block radius), never the accent: color stays for states. Under the pointer a row
  gets the hover fill; the selection wins, and a finger lights nothing. On both the key and the secondary text go
  `--muted`, because `--muted-2` does not hold 4.5:1 there. The state words take inks that keep 4.5:1 on the glass
  and both plates: deeper amber and green in the light theme, `--muted` for an idle session and one waiting on a
  background task (`PaletteTokens.projectWindowState`).
- **Notes** in the place of the rows: "No matches." for typed text without a row, "No tabs in this project." in a
  scoped window, "No sessions or terminals." without any tab. Under the only row of a scoped window, when it is the
  current tab: "No other tabs in this project."
- **Footer** with a hardware keyboard: ↑↓ select, ↩ go, ⌥↩ terminal, tab project (in a scoped window ⌫ all), esc
  close; where the row does not fit (the phone, the window under the tab bar) the ⌥↩ hint gives way first. Without
  a hardware keyboard there are no hints and a row is picked by a tap.
- **VoiceOver** names the window "Session Search" (with the chip in a scoped window), reads the selected row after
  every change (its name, project, then the state, or the slot and "running" of a terminal, and "you're here") and
  the number of rows after it changes ("Results: N", or the note). The escape gesture closes the window.

**Matching.** Every typed character filters at once. Case and diacritics do not count (the l with stroke, U+0142,
counts as l); the dictation punctuation `. , ! ? ; :` drops out, and a query of punctuation only is an empty field.
Spaces split the query into words, and every word must match (in any field, in any order). A row's fields are the name, the project and the
branch; a terminal's are its label and the project. Each word takes its best field:

| Match of a word | Level |
| --- | --- |
| start of the field | 120 |
| start of a word | 100 |
| initials of words (2 letters or more) | 80 |
| inside a word | 60 |
| letters in order (3 or more, span ≤ 2 × length + 2) | 30 |

The level is weighted by the field (name and project 1, branch 0.6), and the row's score is the sum over the words.

**Order.** With a query: the score, then attention (waiting for the owner and errors first, then an unread result,
then working, then the rest and the terminals), then the latest activity, then the order of the bars. With an empty
field the global window puts first the sessions visited on any of the owner's devices, the most recently visited first
(the server keeps the visits, so the phone and the iPad show one order; with a server that does not, the device's own
history counts; a Rarog terminal with an agent inside counts the agent's visits, a bare terminal has none), then the
rest by attention and the latest activity. The tab on screen, usually the newest visit, stays at its place with its
pill, and the selection starts on it, so Return closes the window and ↓ Return goes to the session visited before it.
The scoped window with an empty field keeps the order of the tab bar (sessions from the oldest, then terminals by
slot), with the selection on the current tab after a tap on the chip. The global window holds the tabs of every
project, the projects in the order of their paths. The terminal invite, a terminal being opened, the note and "+" are
no rows.

**Live rows.** While the window stands a new tab comes in, a closed one leaves, and a changed name, project, branch
or terminal process ranks the rows again (a terminal that changed from `nvim` to `zsh` leaves the query `nvim`). A
change of state or time alone changes the dot and the words in place and moves no row; a new visit moves no row
either, and the next opening shows it. The selection stays on its
tab; when its tab leaves, it goes to the next row, from the last row to the previous one. A change of the typed text
puts it back on the first row (with the field emptied in the global window, on the tab on screen).

**Project rows.** A query of at least three characters (spaces and dictation punctuation do not count) that names
projects adds a row for each, at most two, so a new session or terminal is a few letters away too. Only the project's
name as the list shows it counts, never a session's title or branch, and only as a whole: the query's words with one
space between them must stand in the name, folded like every field. The exact name comes first, then a name that
starts with the query, then a name that holds it; projects matched equally well keep the order of the list (pinned
projects first, then by name, then projects where only a terminal stands). The window offers every project the list
knows: those with sessions, those the server keeps open, and those with only a terminal; a project being closed is
not among them, also while one of its terminals is still listed. After Tab the scoped
project's row always stands, also with an empty field or a short query; a window opened from the siblings chip shows
it only for a query that names it. An empty field shows no project row. The project rows stand after the session rows;
on the iPhone, where the rows run up from the field, they stand nearest the field. The arrows walk through them like
through the session rows. The selection starts on the best session row, or on the first project row when no session
matches. Picking a project row (a tap, or Return on it) closes the window and starts a session in the project at once
with the remembered settings, as the "+" of the project's header on the list does; its Terminal button closes the
window and starts a terminal there at once, as the list's New Terminal does. Option+Return first reads the rows again:
when the highlighted row has left meanwhile, nothing starts and the window stands with the selection moved on. While
the window stands the rows follow the projects: one opened, closed or pinned ranks them again.

**Marks.** A row carries the list's marks: the ring around the dot (or around a terminal's glyph) of a fresh result
nobody has opened yet, and the clock after the name of a session with a scheduled task.

**Place on the phone.** The window ends 8 pt over the message field with its floating row, also while the keyboard
moves, so the field stays in view; with little room the list gets shorter. Where not even one row fits over the field
(the phone on its side) or no field stands, it ends over the keyboard or the bottom edge.

**Keys:**

| Key | Effect |
| --- | --- |
| ↑ ↓, Ctrl+P Ctrl+N, with or without Cmd | move the selection on screen, with wrap-around |
| Return, Cmd+Return | go to the selected tab; on the tab on screen only close; on a project row New Session there |
| Option+Return, Option+Cmd+Return | start a terminal in the selected row's project (a session, terminal or project row) |
| Tab | scope to the selected row's project, clear the field, select its first row |
| Backspace in an empty field | drop the scope |
| Esc, Cmd+Esc, Cmd+. | clear the field when it holds text, else close |
| Cmd+K | close |

On iPhone the rows run bottom-up, the project rows and then the best match nearest the field, so the down arrow
moves toward the field.
Shift+Tab does nothing. Another Cmd shortcut from the menu closes the window and does its own thing (Cmd+1…9 switch
tabs as with the window closed); the text size shortcuts (Cmd+0 included) leave it open. While a character is being
composed (a keyboard with composition), Return, Esc, Tab and the arrows belong to the composition. On the on-screen
keyboard Return goes and Tab scopes.

**Focus.** Opening takes the focus from the message field or the terminal, also without a hardware keyboard, so no
key reaches the screen under the window. After Cmd+K and the list's magnifier the field holds it, after the one over
the message field only with the keyboard up; after a tap (the current tab, the chip) only with a hardware keyboard,
otherwise the window holds it without the field (the on-screen keyboard hides) until a tap on the field. A hardware
keyboard connected while the window stands focuses the field; disconnecting it leaves the window open. Esc, Return,
the arrows and Tab never reach the screen underneath. The field has no autocorrection, capitals, suggestions or spell
check. A close without a jump by the owner (Esc, a tap outside, Cmd+K, another menu shortcut, Return on the tab on
screen) gives the focus back to where it was, a draft in the message field untouched. A screen change, a presentation,
the app going inactive, logout or another view taking the focus close the window too.

**Jump.** Picking a row opens its tab in its project. The tab is checked against the tabs of every project right
before the jump: a tab closed in between is no jump, and the window stays with the rows of the moment. A project
row's start is checked the same way (no presentation up, the app active); a start that does not go (a presentation
came up, a session is being created, launches are blocked, the terminal is off, or the terminal refuses) leaves the
window standing with its selection and focus. The refusal's sentence stands inside the window, beside the field,
because the window covers the place under the tab bar; VoiceOver hears it once, and the card under the bar or over the
list stays out while the window stands. A start that goes gives no focus back to the screen underneath: the new
session or the terminal comes on screen. When the server refuses a session after the window closed, the sentence
stands under the tab bar, as after "+".

### Shortcut sheet (held Cmd)

Cmd held alone for 1.5 s shows a card of the app's shortcuts; releasing Cmd or pressing any other key hides it, and the
key works as usual. iPadOS 26 shows no shortcut list under a held Cmd, and its menu bar needs Windowed Apps or Stage
Manager, so the app draws its own. Code: `ShortcutSheet/`.

- **Card:** in the middle of the app window, width min(1000 pt, window − 48 pt), solid `--surface`, the block radius,
  a shadow, over the app dimmed black at 55 %. It stands over sheets and forms too, takes no keyboard focus and has
  no entry animation. A touch outside the card reaches the app underneath.
- **Header:** the title in bold `title3` on the left, "Release ⌘ to close" in `--muted-2` on the right.
- **You're here:** the group that works where the focus is (the message field and voice on a session, the terminal,
  the window shortcuts over a sheet) stands first, on `--surface-2` with a hairline and the block radius, its title in
  bold with a `--new` pill, its rows in two columns with labels in `--text`. Without a focus place (a project
  screen) the section is missing.
- **Other groups** in three columns: the header as a section label in `--muted-2`, labels in `--muted`.
- **Keys:** each combination is a row of caps, one per glyph (⇧ ⌘ N), outlined with a hairline and the ghost radius;
  a second combination follows after "or". A row whose feature is missing (notes, the terminal, the voice agent,
  Cmd+B and Cmd+I outside a wide iPad) is left out; a row that is only silent for a moment stays.
- **Narrow window** (iPhone, Slide Over): one column that scrolls inside the card.
- **Silent** before login, while the session search window is open, and in the app on a Mac, whose menu bar always
  lists the shortcuts. VoiceOver does not see the card; the menu bar stays the accessible list.

### Command suggestions above the field

The list of slash commands after `/` in the message field (`Session/CommandSuggestionsView.swift`) belongs to the
field, not to the keyboard: it sits right above the field card at its width and floats over the transcript, moving
neither the transcript nor the field. Its surface is the popovers' one: solid `--surface`, a hairline, the block
radius, no glass, no shadow, no animation.

- **Row** on one line with a 44 pt target: `/name`, the argument hint and the description, in falling emphasis. A long
  row is cut at the end, so the name stays whole. Built-in commands have no description.
- **Selection** (hardware keyboard) uses the `searchSelection` plate. A finger without a keyboard sees no selection,
  because Return on the on-screen keyboard breaks the line.
- **Height**: 1–6 rows, the rest scrolls inside; the top stays under the safe area.
- **Neighbors**: with the list open, the Scroll to Bottom button and the toast above the prompt sit ABOVE it. In a low
  window (a phone in landscape with the keyboard) the button stays on screen and covers the list top: a visible button
  matters more than the first row.

### Inbox (native app)

The last message of every agent that stopped, one card per session, newest first, in the right column (on the iPhone
too, as one screen). Code: `Views/Inbox/`. The card reads like a short turn of the transcript, not like a
notification: the agent's own words carry it.

- **Button:** the tray glyph in a 44 pt circle of the control fill (`RoundIconButtonStyle`: `ctl` with `--muted`
  ink, `--text` under the pointer) on the right of the list's filter track, in the same row and on the same ground;
  it stands apart from the track because it opens a screen instead of filtering. The counter is an amber badge over
  the circle's top right, reaching past it (`--wait`, the digit dark in the dark theme and white in the light one,
  bold monospaced `caption`); zero shows no badge. Amber, like Needs You, because the counter takes the cards that
  wait for the human or carry an unread result. The open Inbox has `ctlOn` with the selected rim and `--text` ink.
- **Header:** the title "Inbox" and after it the number of cards on the screen in monospaced `footnote`, `--muted-2`;
  no number on an empty Inbox. No inspector, status line or tabs.
- **Card:** a `--surface` block with the block radius, 24 pt from the column sides (12 pt on the iPhone), 12 pt
  between cards. The header is the agent row: the state dot (pulsing like the list's on a fresh result), "project ·
  session" in semibold `subheadline`, under it the state word in its color and the clock in `--muted`. On the right
  two quiet icons with 44 pt targets in `--muted-2`, `--text` under the pointer, each with its name in a pointer tip:
  ↗ Open session and ✓ Remove. The message uses the transcript's
  text styles.
- **Long message:** the agent's summary (a paragraph or quote opened by a bold "TLDR:" before the question), or
  the first paragraph when there is none, then a fold row (a hairline on each side of "N more lines · Show all" in
  medium `footnote`, `--text-2`), then the "To you:" block with the transcript's question stripe, so the question is
  always visible. An expanded card has no fold row and folds again when the Inbox opens anew. While the text loads,
  three `--surface-2` bars stand in its place.
- **Decision:** under the message the transcript's own decision card, unchanged; a stop and a result end with the
  message.
- **New cards above** never move the screen under a finger: the pill "N new ↑ · 1 waiting" in the list pill's look
  stands over the cards, and a tap scrolls up.
- **Removal** has no confirmation: ✓, a swipe to the left on the iPhone (the red "Remove" action with a trash glyph)
  or ⌫ on the card with the keyboard focus. The card goes, and the toast offers Undo for 5 s. The keyboard focus is
  the decision cards' 3 pt ring.
- **Empty:** "Nothing new" in `headline` and one sentence in `--muted` `callout` under it, from the top left, at most
  560 pt wide.

### What the direction does not cover

Per-message model switches, a token counter, a blue accent (the accent is the brand amber) and desktop density in the
phone view. The app has the project tree, iPhone included: folding projects keeps the density, and the state dots
of the agent rows serve the glance.

## Anti-patterns (what not to do)

- Only the default action of the message field and of the state card carries the amber accent (Send, Resume);
  navigation buttons are achromatic, and any other color on a control means a state or an effect (Stop in `--err`,
  Allow in `--run`). One exception: a switch that is on has the deep green `--switch-on` track, as on iOS, so on
  and off differ at a glance.
- Green ≠ done. Done is grey (nothing to do); green `--run` says working, and outside state it carries only approval
  and what git added (diff lines, `+` in the status line).
- No fireworks skeletons; a skeleton is a faithful layout of the target content.
- No modals for the connection state: a discreet banner or dot, never a screen block.
- No syntax colors (`--hl-*`) outside the code block, the tool card and the permission card command block
  ("First exception"), no scale under a finger ("Element types"), no tint or second frame inside a decision card
  ("Decision cards").
- An action repeated at every content block (the copy icon in a code block bar) is muted and visible WITHOUT hover:
  the phone has no hover, and a dozen highlighted buttons would shout over the reply. It sits on the LEFT of the bar,
  before the language name, because at the right edge of a wide screen it would get lost; the confirmation swaps the
  icon for a check mark, with no state color.
- The terminal type is **13 pt** on iPad and **11 pt** on the phone, in points, not in the text scale; the font is
  Menlo (`TerminalFontSize` in `RarogUI/Terminal/TerminalSurface.swift`).
