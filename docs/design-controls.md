# Controls: tokens and scale

> The shared controls of the native app (round buttons, segments, pills, text buttons, window rows) and the
> surfaces they stand on take their colors, radii, motion and sizes from four sources in
> `native/Rarog/Packages/RarogUI/Sources/RarogUI/`: `Theme/PaletteTokens+Controls.swift` (colors, with the UIKit
> bridge in `Theme/Palette.swift`), `Theme/Radius.swift`, `Theme/Motion.swift` and `Model/ControlMetrics.swift`. This
> document states the rules and copies the values; when the two differ, the code is right. The rest of the visual
> language (the base color table, typography, patterns) is in [design.md](design.md).

These places draw the tokens today: the message field ("Message field"), the decision cards and every text button
("Text buttons", "Decision cards"), the session header and its status line ("Session header"), the background tasks
popover ("Popovers"), the Settings and New Session windows ("Windows") and the FILES section of the right panel
("Right panel"). Where a view does not use them yet, the rules in [design.md](design.md) apply.

## Colors

> Neutral fills and rims are one ink at an opacity: white in the dark theme, black in the light one (`controlInk`).
> A fill that text stands on is stored opaque over the ground of its place, because the contrast thresholds are
> measured there.

### Grounds

Values are dark / light.

| Token | Value | Role |
| --- | --- | --- |
| `box` | `#151515` / `#FFFFFF` | the box the list stands in (iPad, Mac) |
| `InspectorTokens.fill` | `#0E0E0E` / `#F7F7FA` | the box the right panel stands in (iPad, Mac, a phone's drawer) |
| `boxFooter` | `#1A1A1A` / `#F7F7FA` | the list footer at rest inside the box |
| `boxFooterPhone` | `#121212` / `#F7F7FA` | the list footer at rest on the phone |
| `listPhone` | `#0D0D0D` / `#F2F2F7` | the ground of the list and its project cards on the phone (light = `--bg`) |
| `windowFill` | `#1C1C1E` / `#F2F2F7` | the content of a window (sheet) |
| `groupFill` | ink 4.5 % over `windowFill` / `#FFFFFF` | a group of rows in a window (dark ≈ `#262628`) |
| `rowSeparator` | ink 7 % / 8 % | the line between the rows of a group and the sections of the right panel |

`--muted-2` keeps at least 4.5:1 on every ground in the table.

### Box rim

> The list box and the inspector carry a rim of three layers (`PaletteTokens.BoxRim`, drawn by `ColumnBox` in
> `Views/RarogRootView.swift`): a light ring inside the edge, a dark line outside it and a shadow cast down.

- **Ring:** 1 pt of white just inside the box's edge, over the box's content, lit from above. Its opacity runs down
  the box: at the top edge, 64 pt below it, from 45 % to 80 % of the height, and at the bottom edge. The list box: 17 %,
  7 %, 3.5 %, 7 %. In a box under about 142 pt the 64 pt stop meets the 45 % one. The light theme has no ring: white on
  a light box shows nothing.
- **Line:** 1 pt of black right outside the edge, on a corner 1 pt rounder: 60 % / 8 %. In the light theme this
  hairline is what parts the white box from the light column.
- **Shadow:** black 50 % / 10 %, 14 pt down with a 36 pt CSS blur (an 18 pt SwiftUI radius).
- **The right panel** has its own opacities. As a column beside the session (`panelColumn`) it is the faintest box that
  still closes: ring 7 % at the top and 3.5 % below, line 50 % / 5 %, shadow 25 % / none. As a phone's drawer
  (`panelDrawer`) it lies over the session's text and its edge has to show: ring 12 % and 6 %, the list box's line and
  shadow.

The rim stays outside the box's clip and takes no touches. The list box is flush with the session column, which
covers its line and shadow on that side, so there the list box shows only the ring (light theme: only the step from
the white box to the column). Reduce Transparency keeps all three layers. A graphic, no contrast threshold.

### Controls

| Token | ink opacity | Role |
| --- | --- | --- |
| `ctl` | 8 % / 10 % | a control at rest: round button, segment track, pill |
| `ctlOn` | 12 % / 15 % | a selected control: round button, segment, plate |

Both are stored opaque over their ground, one color per ground: `ctlBox` and `ctlOnBox` over `box`, `ctlField` and
`ctlOnField` over `glassCard` (the field card and the decision cards), `ctlWindow` and `ctlOnWindow` over `windowFill`,
`ctlColumn` and `ctlOnColumn` over `--bg` (the session column: the header's circles and the status line's pills),
`ctlPhoneList` and `ctlOnPhoneList` over `listPhone` (the phone list's filter segments and Inbox circle; ink 9 % like
`ctlColumn`, because the column's opaque fill stands off the lighter `listPhone` by only 1.19:1), `ctlSurface` and
`ctlOnSurface` over `--surface` (a popover and the phone sheet it turns into: the "Model and Effort" chips).
`ctlGroup` is `ctl` over `groupFill` (the round tile of a Settings row); it has no selected color, because nothing
selected stands on a group.

- **A control at rest stands off its ground by at least 1.2:1** on the box, the field card, the window, the
  column, the phone list and the popover, in both themes. The light theme needs more ink, because black at 8 %
  gives about 1.19:1 on white. The dark column is darker than the box, so `ctlColumn` takes ink 9 % there
  (`ctlColumnAlpha`); 8 % gives 1.188:1.
- **A selected control carries `--text` ink.** `--text` and `--text-2` keep at least 7:1 on `ctlOn` on every ground;
  `--muted-2` does not reach 4.5:1 there.
- **The chosen choice chip stands on `chipPlate`**: ink 17 % / 22 % (`chipPlateAlpha`) over the chip's own `ctl`,
  the segment plate's relation in both themes but a stronger step, because no track surrounds a lone chip. Dark:
  the strongest step that keeps `--text` at 7:1 on the window; light: a step of the same size off the rest fill.
  On the popover `#2A2A2A` at rest and `#4E4E4E` chosen (light `#E6E6E6` and `#B3B3B3`); on the window `#2E2E30`
  and `#525253` (light `#DADADE` and `#AAAAAD`). The chosen plate stands at least 1.6:1 off the resting chips,
  `--text` keeps 7:1 on it and `--text-2` 4.5:1 on a resting chip.
- **On a window group** `ctlGroup` stands off `groupFill` by at least 1.2:1, and a `--text-2` glyph keeps 4.5:1 on
  it. The window's close glyph, `--muted` on `windowFill`, keeps 4.5:1.

### Selection and hover

| Token | ink opacity | Role |
| --- | --- | --- |
| `rowSelected` | 6 % / 6 % | the plate of where you are: selected row, current tab |
| `selectedRim` | 11 % / 10 % | the rim of a selected switch (segment thumb, selected pill) |
| `selectedRimTop` | 16 % / 6 % | the top edge of that rim |
| `selectedRowRim` | 10 % / 8 % | the flat rim on the `rowSelected` plate |
| `activeCardRim` | 12 % / 10 % | the rim of the active project's card |
| `hoverFill` | 4 % / 4 % | a row or tab under the pointer, with no rim |

- **The selected row plate is opaque in the box** (`rowSelectedBox`, about `#232323` / `#F0F0F0`) and translucent
  where its ground varies (`rowSelected`: the "+2" window). The tab bar always stands on the column background, so its
  plate is stored opaque over it (`TabTokens.plate`), and in light mode it is `surface2`: black 6 % there sinks the
  smoked green state mark under 3:1. In the box `--muted-2` keeps 4.5:1 on it; on the column background only
  `--muted` does, so secondary text on the plate outside the box is `--muted`.
- **Hover never reads as a selection:** it is a fill with no rim.
- **Increase Contrast raises every selection rim** to ink 20 % / 22 % (`selectedRimAlphaHigh`). The rims are graphics
  with no contrast threshold.

`ControlsContrastTests` checks the thresholds above, so a token value changes together with its test.

## Radii

> One scale in `Radius`; a radius as a number stands only there (`CornerRadiusSourceTests`). The curve is always
> continuous, and a child radius is at most its parent's.

| Step | Radius | Role |
| --- | --- | --- |
| `Radius.box` | 24 pt | the list box and the inspector |
| `Radius.field` | 26 pt | the message field card, the activity card in its place, every decision card |
| `Radius.popover` | 22 pt | the "+2" popover and bubbles |
| `Radius.card` | 16 pt | a project card, a group in a window |
| `Radius.block` | 12 pt | a standalone block (see design.md), the command block on a card |
| `Radius.button` | 10 pt | a text button (`RoundedRectangle.button`) |
| `Radius.inner` | 8 pt | an element inside a block |

Pills, segments' outer shape and round buttons stay capsules and circles, and so do the keys of the live dialog
card.

## Motion

> One curve for every move, a closed list of durations and one Reduce Motion rule. A view asks `Motion` for a move's
> timing and passes the setting in; it does not repeat the rule itself.

The curve of every move is `standard`, the cubic Bézier (0.32, 0.72, 0, 1): a quick start that settles softly. The
state dot adds three more: `overshoot` (0.34, 1.56, 0.64, 1), `easeIn` (0.42, 0, 1, 1) and `easeOut` (0, 0, 0.58, 1).

| Move | Duration | Reduce Motion |
| --- | --- | --- |
| `surface` (box, inspector in or out) | 0.42 s | fade |
| `segmentPlate` | 0.38 s | none |
| `cardCollapse` | 0.36 s | none |
| `bubble` (popover in or out) | 0.32 s | fade |
| `tabPlateShort` (near tab) | 0.22 s | none |
| `tabPlateLong` (far tab) | 0.34 s | none |
| `contentFade` | 0.24 s | fade |
| `contentShift` | 0.36 s | none |
| `dotFadeOut` (old color) | 0.16 s, `easeIn` | fade |
| `dotGrow` (new color) | 0.34 s after 0.14 s, `overshoot` | none |
| `dotRing` (entering "waiting") | 0.9 s after 0.22 s, `easeOut` | none |
| `stateColor` (tab state square) | 0.2 s after 0.14 s | fade |

**Under Reduce Motion a move of place or size stops and a move of presence or color fades.** "None" means no
animation (`Motion.timing(for:reduceMotion:)` returns `nil`, the change happens at once); "fade" is the only animation
left, a linear cross-fade of 0.2 s (`Motion.reducedFade`) of opacity only: a surface or a bubble then comes in with an
opacity transition instead of its move. On iOS `Motion.animation(for:reduceMotion:)` gives the SwiftUI
animation. `MotionTests` checks the rule.

## Metrics

> Sizes of the shared controls in `ControlMetrics`. Every control keeps a 44 pt touch target; a control drawn smaller
> gets a transparent band around it (`ControlMetrics.slack(for:)`).

- **Icon circles:** large 44 pt (the circle is the whole target), small 32 pt, the project header's 30 pt. The
  message field's buttons are 40 pt with 6 pt between them.
- **Text buttons:** 36 pt high with 16 pt horizontal padding, small 32 pt with 12 pt; radius `Radius.button`.
- **Segments:** regular 44 pt high with a 36 pt plate inset 4 pt; small 32 pt high with a 26 pt plate inset 3 pt.
- **Pills:** 32 pt high.
- **Window rows:** one line 46 pt, one line with a subtitle 56 pt, two lines 68 pt.
- **The list box and the inspector** stand 8 pt from the screen's edge; radius `Radius.box`.

`ControlMetricsTests` checks these as relations (every control fits its target, a plate fits its segment).

## Components

> Four shared controls in `native/Rarog/Packages/RarogUI/Sources/RarogUI/Views/` draw the tokens above: the round
> icon button, the control pill, the capsule segments and the window row group. Each takes the ground it stands on
> (box, field card, window or session column), and its fills are that ground's `ctl` and `ctlOn`.

### Round icon button

`RoundIconButtonStyle` (`Views/Common/RoundIconButton.swift`) draws the glyph in a filled circle. The size is
`large` 44 pt, `small` 32 pt, `projectHeader` 30 pt or `field` 40 pt (`ControlMetrics.Icon`), or `listBarCompact`
40 pt for the list bar where full-size circles leave its title too little room (`SessionListMetrics.headerCircle`);
the touch target stays 44 pt around a smaller circle. The ground is `ControlGround` (`Views/Common/ControlGround.swift`): `box`, `field`,
`window` or `column`, each with its opaque `ctl` and `ctlOn` fill.

| State | Fill | ink |
| --- | --- | --- |
| rest | `ctl` | `--muted` |
| pointer or press | `ctl` | `--text` |
| selected (its panel or menu is open) | `ctlOn` + selected rim | `--text` |
| disabled | as above | `--muted-2` |

- **Hover lights the ink and keeps the fill,** so it never reads as a selection.
- **A selected button carries the selected trait** for VoiceOver; the large content viewer shows the glyph.
- **The glyph rules are shared** with the bare `HeaderIconButtonStyle` through `headerGlyph()`
  (`Views/Header/HeaderIconButton.swift`): an icon-only label, the subheadline font, a medium image scale and
  Dynamic Type up to xxxLarge. The bare style stays for places without a circle.

`RoundIconLook.resolve` holds the state rule once; `RoundIconFace` draws one state without pointer tracking.

### Control pill

`PillLabel` (`Views/Header/SessionPills.swift`) has two variants. `.standard` is the default look with its line.
`.ctl(ground)` stands on the control fill like the round buttons beside it and has no line in any state; `bordered`
and `restFill` do not apply to it.

- **An untoned pill** is `ctl` with `--text-2` ink. The pointer and the open state (`open`, its menu or panel is
  shown) light the ink to `--text`, and the open pill stands on `ctlOn` with the selected rim. The `run` tone also takes `--text` ink.
- **A state tone keeps its color:** `wait`, `err` and `plan` fill with their tone color at 14 % and use it as ink.
- **The pointer adds the hover wash** (`HoverTokens.wash`) over the fill.

`PillLabel.ctlLook(tone:ground:open:hovered:)` holds this rule; `face(hovered:)` draws the pill in one pointer state.

### Capsule segments

`CapsuleSegmented` (`Views/Common/CapsuleSegmented.swift`) picks one value from a list. The track is `ctl` of its
ground (`ControlGround`), one `ctlOn` plate with the selected rim slides under the
chosen segment, the chosen title has `--text` ink and the others `--muted`.

- **The columns are equal** (`CapsuleSegments.Geometry`): the track inside the segment's inset, with 2 pt between
  columns. Without a proposed width (`fixedSize()`) every column takes the widest title plus 12 pt (regular) or
  10 pt (small) on each side, so callers set no fixed width.
- **The height is 44 pt (regular) or 32 pt (small)** and grows with large text; the plate keeps its inset.
- **A tap anywhere in a column's full height** chooses it. A value outside the options puts the plate under the first
  segment.
- **The plate moves with `segmentPlate`** and does not move under Reduce Motion; the setting is read on every change.
- **Accessibility is a system segmented picker** in `accessibilityRepresentation`, sized to the drawing, so
  VoiceOver, Full Keyboard Access and XCUITest see one button per segment. The component sets the accessibility label
  from its `label` parameter, so a caller adds no second label; the caller sets the identifier.

### Selection rims

`Views/Common/SelectionRims.swift` gives the selection rims: `selectedRim()`, a capsule rim lighter at the top (`selectedRimTop` to
`selectedRim`), and `selectedRowRim(_:)`, a flat `selectedRowRim` along a given shape. Increase Contrast raises both.

### Window row group

`ControlGroup` (`Views/Common/ControlGroup.swift`) groups the rows of a window. The optional header is the monospaced
caption in uppercase, tracking 0.72, `--muted`, with the header trait. The card is `groupFill` with `Radius.card` and
2 pt vertical padding. A 1 pt `rowSeparator` line stands between rows, starting at `separatorInset` (14 pt by
default); VoiceOver skips it.

`ControlsLookTests` (round button and pill) and `SegmentedLookTests` (segments and group) check the drawn states in
both themes; `CapsuleSegmentedTests` checks the segment geometry.

## Text buttons

> Every text button is a rectangle with the `Radius.button` corner, 36 pt visible (32 pt small) with a 44 pt target.
> The styles live in `Session/Buttons.swift`; there is no system `.bordered` style in `RarogUI`.

- **One shape:** `RoundedRectangle.button` draws the fill, the outline and the pointer reaction (`ButtonHover`) of
  `StyledButton`, `PrimaryButtonStyle`, `FilledButtonStyle`, `OutlineButtonStyle` and `NeutralButtonStyle`.
  `TextButtonSize` is `.regular` (36 pt, 16 pt side padding) or `.sm` (32 pt, 12 pt).
- **Main action:** `PrimaryButtonStyle`, filled with `--text` ink, the label in the background color.
- **Neutral variants** (`NeutralButtonStyle.Variant`): `.standard` is `--surface-2` with a `--border` line; `.sec(ground)`
  is the ground's `ctl` (pressed: `ctlOn`) with a `--border` rim and `--text` ink; `.ghost` has no fill and no rim,
  `--muted` ink and a muted wash on press and under the pointer.
- **Danger:** `OutlineButtonStyle.danger` is a 1.5 pt `--err` outline with `--err` ink (Deny on a decision card).
- **Gesture-only buttons** (`GestureOnlyButton`) take the same rectangle on decision cards (`FootButtonShape.Kind`
  `.button`); a two-line button (a label with a detail line) has 12 pt side and 8 pt vertical padding. The keys of the
  live dialog card stay 44 pt capsules (`.capsule`).

## Message field

> The field card stands 16 pt from the column's edges on the iPad and 8 pt on the phone. Its controls are filled
> circles on the field's `ctl`, and only Send, when there is something to send, is amber.

- **Card:** `glassCard` (`#141414` dark, white light) over Liquid Glass: a layer at 92 % in the dark theme, a 40 %
  tint in the light one (`GlassSurfaceView`), with a 1 px `--border` edge (stronger with Increase Contrast). Reduce
  Transparency draws the full `glassCard` color without the glass. The activity card and the dock's "1 of N" header
  stand on the same surface.

- **Card side:** `ComposerView.cardSide(idiom:)`. A decision card in the transcript, which takes the field's place,
  stands at the same side (`SessionViewController.cellSide(for:)`), so the two edges line up. The list footer card,
  the activity card, the state card and the decision dock keep 10 pt (`ListFooterMetrics.cardSide`); the card's
  bottom gap does not change. In Relaxed spacing all of them stand at the transcript content's margin.
- **Activity rule:** a 1 pt `--border` line 6 pt under the activity row and 16 pt from the card's sides
  (`ComposerView.activityRule`). It stands in the activity band, so a closed band hides it too.
- **Circles:** the paperclip is a 32 pt filled circle; the voice agent button, the microphone and Send are 40 pt
  (`ControlMetrics.Icon.field`) with a 44 pt target, 6 pt apart. An untoned circle is `ctlField` without an outline,
  with `--muted` ink, and the pointer lights only the ink (`RoundIconLook`, ground `.field`). The microphone has
  `--text-2` ink at rest. In a state color (the microphone recording, a muted voice conversation) the outline and the
  ink take that color, and the pointer tints the background with it; the recording microphone stands on
  `--mic-plate-live`.
- **Send** is filled with `--accent` and its arrow in `--on-state` while there is something to send, as Send in
  Inbox; under the pointer the fill mixes in the text ink (`SendButton.hoverFill`). An empty Send is outlined and still
  enabled. Stop stands in Send's place in `--err` with a ■.
- **Pills:** the model and mode pills are `PillLabel` `.ctl(.field)`. A pill that only explains on a tap (an unknown
  model, a change that has to wait, the muted tone) dims to 60 % (`ComposerPills.quietOpacity`). The model pill
  steps down by the width the row offers, not by size class (`ModelPillModel.ladder(modeShown:)`): `Opus 5.5 · high`,
  then `Opus 5.5`, then `Opus`, and last it steps aside so the mode pill stands alone; without a mode pill it stops
  at `Opus`. The mode pill never shortens. A pill is never cut or drawn as an empty capsule, and VoiceOver and the
  large content viewer always get the full text.

## Decision cards

> Every card that takes `cardSurface()` stands in the message field's frame: the `Radius.field` corner, the field
> card's solid color and its `--border` edge, without glass and without a shadow. The question card keeps `--surface`
> with a hairline and the block radius.

- **The cards:** permission, merge, state, live dialog, terminal dialog and the pending decision
  (`Session/Cards/CardChrome.swift`, `CardSurface`).
- **Surface:** `CardSurface.fill` is `glassCardSolid` (`#141414` dark, white light), opaque in both themes, because
  a card stands in a transcript cell and in the dock with no blur under it. `CardSurface.edge` is the 1 px `--border`
  line in both themes, stronger with Increase Contrast.
- **Command block:** `commandBlockFill`, ink 4 % over the card (a step lighter than the card in the dark theme, a
  step darker on the white card), with an inner ink 7 % / 8 % line (`--border` with Increase Contrast), the
  `Radius.block` corner and text 11 pt from the top and bottom and 14 pt from the sides (`CommandBlockSurface`). The
  live dialog card's region, the terminal snippet and the question card's option preview use the same block.
- **Permission card layout:** 14 pt above the header and below the buttons, 16 pt sides on the iPad and 14 pt on the
  phone, 10 pt between the header, the block and the buttons, and no rule above the buttons
  (`CardFooterStyle.open`). The terminal dialog card and the question card keep their footer rule.
- **Permission card footer:** Allow (filled with `--run`), Deny (`OutlineButtonStyle.danger`) and the escalating
  option stand in one row when they fit, 8 pt apart, 24 pt on a risky card. The escalating option is a
  `GestureOnlyButton` on `ctlField` with a `--border` rim and keeps the server's full label: the known head in bold,
  the rule's scope under it. When the row is too narrow it wraps whole under Allow from the left; without Deny it
  always starts its own row, so it never stands right beside Allow.
- **Ready card of a coordinator thread** (`Session/Cards/MergeCard.swift`, also on the thread's Inbox card): the
  permission card's rhythm and open footer. Show Changes stands from the left as `NeutralButtonStyle` `.sec(.field)`,
  Merge at the right edge as the inline `PrimaryButtonStyle`; a muted Merge is a `--muted-2` outline. When the row is
  too narrow Merge wraps whole to the next row. The line after a tap stands under the buttons (`CardResultLine`).

## Session header

> The session header's icons are filled circles on the column (`RoundIconButtonStyle(ground: .column)`), 8 pt apart,
> and the status line's pills stand on the same fill.

- **Icons:** the list toggle, Pop-Up Terminal (glyph `terminal`), the right panel toggle and the terminal menu
  (glyph `ellipsis`). The right panel toggle is selected while the panel is open.
- **List toggle badge:** over a closed list drawer the toggle carries a small capsule on its top right corner in the
  column's control fill (`ctlColumn`) with a ring of the column's ground: up to three counts in bold monospaced
  `caption`, `--text-2` digits, each after a 6 pt dot in its state colour: blue unread results, amber sessions that
  need the owner, green working sessions, in that order. A zero hides its dot and number, "99+" above 99, and with
  all three zero the toggle stays plain. The capsule grows to the right from the circle's middle, never over the
  glyph, and the title moves aside by its overhang (`ListToggleBadge`).
- **Spacing:** `HeaderMetrics.iconSpacing` 8 pt between the circles; the title keeps 10 pt from the list toggle
  (`titleSpacing`), or from the badge capsule where it overhangs the circle.
- **Title:** the project name and path aligned to the leading edge on both devices: after the list toggle on the
  iPad, right after the back button on the phone (`HeaderLeadingTitle`). A coordinator's or a thread's role tag after
  the path is monospaced
  `caption` with `--text-2` ink on a `ctlColumn` capsule.
- **Status pills:** the update pill (a newer Claude Code) first, then the background pill, both `PillLabel`
  `.ctl(.column)`; the background pill takes the open look while its popover is shown.
- **Background header:** the background section (panel and popover) splits its count whenever the list is not
  empty: "1 working", "2 working · 1 waiting" (`BackgroundHeader.split`).

## Popovers

> Every popover, and the session search window, floats over what is under it on the app's own glass: the content
> behind shows through as soft blurred bands, shapes and colors, and every ink keeps 4.5:1.

- **Glass:** `popoverSurface()` paints `PopoverGlassFill` under the popover's content, with a clear presentation
  background: the `popoverGlass` tint (`#141416` / `#FFFFFF`) at 0.72 / 0.82 (`popoverGlassAlpha`) over a weakened
  blur, the system's ultra-thin material held at 0.35 of its strength (`popoverGlassBlur`, `PopoverBlurView`: an
  animator paused at that share and then stopped where it stands, rebuilt when the app comes back to the
  foreground, the theme changes or the view moves to another window). The full material blurs the text behind
  into one flat grey, so nothing shows through; at 0.35 the lines of text behind melt into soft bands that still
  show. The contrast is computed over the worst blurred
  backdrop, `#505050` in the dark theme and `#B4B4B4` in the light one (`popoverGlassBackdrop`), measured on the
  13-inch iPad simulator over the list and the transcript's prose, headings and code with a weaker blur; a stronger
  blur only brings the extremes closer to the middle. The tint turns them into `#252526` and `#F2F2F2`, where the
  weakest ink, `--muted-2`, keeps 4.70:1 and 4.72:1 (`PopoverGlassTests`). Reduce Transparency gives the same color,
  opaque. The glass stays one layer: a pinned footer row stands under the scrolling rows (`popoverFooter`), which
  end at its line, so it needs no ground of its own, and the phone's sheet bar is clear over the glass. The system's popover
  platform (with its arrow) is cleared, and under a SwiftUI popover also hidden, because the system keeps its own
  blur there whatever the platform's color says (`PopoverChrome`); the popover is a rounded card without a visible
  arrow, also when it stays a popover on the phone (the tab bar's folded terminals). A popover presented from UIKit
  (the prompts list, Usage) clears its own view and platform before it is presented and draws the same glass in its
  root; the prompts popover still shows a faint arrow at its bar. The session search window, an overlay and not a
  presentation, takes the same glass with `floatingGlassCard`, its shadow masked to the outside of the window.
- **Controls on the glass** keep their opaque fills measured over `--surface` (`ctlSurface`, the "Model and Effort"
  chips), because a label stands on them and its contrast is measured on that fill. The session search's scope chip
  takes the fill of a chosen control (`ctlOn` over `--surface`), which shows on the glass over any backdrop.
- **Width:** 500 pt (`PopoverLayout.backgroundWidth`) within the shared 320–560 pt; 560 pt at accessibility text
  sizes.
- **Rows:** in the popover the tasks hang on a steps axis, a 1.5 pt line in `--muted-2` at 40 % from one task's node
  to the next. A working task has an 8 pt node, a waiting one a 14 pt hatched node in the mark's tone, and a
  subagent's own command a 6 pt hollow node. A finished task takes one line with its result and its time, two lines
  at accessibility text sizes. The right-hand panel keeps its rows without the axis.

## Windows

> Settings and New Session stand on the window ground `windowFill`. Their content is groups of rows (`ControlGroup`)
> under monospaced uppercase section headers, and every control in them takes the window ground (`.window`).

- **Close:** the scaffold's windows and forms (`WindowSheet`, `FormSheet` in `Views/Presentation/SheetScaffold.swift`)
  draw the × on the left in `--muted` ink, not in the bar's text tint.
- **Settings list** (`Views/Settings/SettingsSheet.swift`): a scroll column of groups 14 pt apart with 16 pt side
  padding and no section headers. A row (`SettingsHubRowView`) is a round tile on `ctlGroup` with a `--text-2` glyph
  (32 pt, 40 pt on the server row), the title in `callout` (`headline` on the server row), a subtitle in `footnote`
  `--muted` or a value in `subheadline` `--muted`, and a chevron in `--muted-2`. The least height comes from
  `SettingsHubRow.Size`: the server row 68 pt, a row with a subtitle 56 pt, any other row 46 pt
  (`ControlMetrics.WindowRow`), and larger text grows it. The line between rows starts under the title
  (`SettingsHubRowView.separatorInset`, 56 pt). Press and pointer show the hover wash on the row's plate
  (`SettingsRowPlate`): 5 pt inside the group's edge with the `Radius.cardRow` corner, as on every Settings page's
  tappable row. While pairing runs, the pairing
  card stands in a group of its own above the rows.
- **Settings pages** (`Views/Settings/SettingsPageParts.swift`): every page is a scroll column on `windowFill` with
  groups 8 pt apart (`SettingsPageScroll`). A header without a group under it, over segments, is `SettingsPageHeader`,
  in the style of the group header. A note under a group is `footnote` in `--muted-2`, in line with the rows' text
  (`SettingsPageNote`). A row has a 14 pt inset and is at least 46 pt high; the whole row is the target, with
  `hoverFill` while pressed and under the pointer. The shared rows: an option with a ✓ in `--run` and the selected
  trait (`SettingsCheckRow`), a centred 48 pt action (`SettingsActionRow`: `--err` when destructive, `--muted` when
  quiet) and a name with a quiet trailing value (`SettingsValueRow`). Text Size shows the transcript spacing and width
  as `CapsuleSegmented` on the window ground, each option keeping its own accessibility element and identifier. The
  shortcut capsule stands on `ctlWindow`, the pairing code buttons are `NeutralButtonStyle` `.sec(.window)`, the
  Voice Agent switches take the app switch style, and Licenses stands on `windowFill`.
- **New Session** (`Views/NewSession/`): the sections Project, Start and Conversations are blocks 10 pt apart, each a
  monospaced uppercase header (`sectionHeader`) above its groups, pills, segments and notes; a row inside a group has a
  14 pt inset, and a note under a group stands at the same inset in `footnote`. The project row has a 44 pt round
  folder tile on `ctlWindow`, the name in bold monospaced `headline`, the path in monospaced `footnote` and Change as
  `NeutralButtonStyle` `.sec(.window)`. The mode is `CapsuleSegmented` on the window ground (a menu pill at
  accessibility text sizes): Plan, Ask and Edits take the neutral plate, and Auto, chosen, stands on `--wait` at 22 %
  over the track with its label in amber (`PaletteTokens.autoSegmentPlateWindow`, `autoSegmentInk`: the deeper
  amber of the project's window in the light theme, where `--wait` falls under 4.5:1 on the plate). Model and
  effort are menu pills, and the ultracode and Coordinator switches share one group. Opening and closing the
  directory browser folds Start and swaps the project blocks with `cardCollapse`, and a switch's
  sentence unfolds the same way.
- **Menu pill** (`Views/Common/MenuPill.swift`): the value and the menu sign in an outlined capsule, 32 pt with a
  44 pt target, monospaced `footnote` in `--text-2`, a 1 pt `ctlLine` outline and no fill, so it reads as a menu
  beside the filled controls. `ctlLine` is `controlInk` at 12 % / 15 % (`PaletteTokens.ctlLineAlpha`), stronger than
  `--border` and at least 1.2:1 on the window; under Increase Contrast it takes the high `--border` step.
- **Choice pill** (`Views/Common/RecentChip.swift`): monospaced `--text-2` on the `ctl` of the ground it stands on
  (`window` here, `surface` in the "Model and Effort" popover), 32 pt with a 44 pt target; the chosen pill stands on
  `chipPlate` with a flat rim at the Increase Contrast step of the selection rim (`chipRim`, ink 20 % / 22 %) and
  `--text` ink. The recent project pills flow into further
  lines, and More… ends them as a pill without a fill and with the same `ctlLine` outline.
- **Directory browser:** the filter field with Up and New Directory beside it as small round buttons, the path under
  them in monospaced `footnote`, then 44 pt directory rows in a group whose lines start past the folder icon. The
  chosen directory carries a ✓ in `--run`, without a plate, and a tap anywhere on a row opens that directory.
- **Footer:** the launch summary ("willow · Auto · Opus · xhigh") is `footnote` in `--muted` with the project name
  in `--text` and the Auto word in amber. The pinned footer of a form window is opaque `windowFill`. At rest it is
  flush with the content; while content scrolls under it, the footer edge separates the two: a 1 pt hairline right above the footer in
  `controlInk` at 16 % / 14 % and an upward shadow, black at 0.7 / 0.2 with a 20 pt blur, moved 10 pt up and drawn
  12 pt smaller than the footer, so only its soft tail shows (`PaletteTokens.FooterEdge`, the CSS
  `0 -1px 0` and `0 -10px 20px -12px`). Under Increase Contrast the hairline is
  the high `--border` step and stays at rest too. The view is `formFooterBar(edge:)` in
  `Views/Common/OpaqueBar.swift`, the rule in `Model/FormFooterEdge.swift`. The quiet Cancel beside Choose is
  `NeutralButtonStyle` `.ghost`.
- **Conversations:** a row's title wraps instead of ending in "…" (the protocol caps it at 120 characters), and the
  whole row stays one target.
- **Diff window** (`Views/Header/DiffSheet.swift`): a reading window, like the terminal history and the transcript
  selection, so it keeps the column's `--bg` under the patch tints; Try Again on it is `NeutralButtonStyle`
  `.sec(.column)` and a file header under the pointer takes `hoverFill`. In the branch window of a coordinator thread
  the commits stand in a `ControlGroup` under a COMMITS header, one row per commit (`BranchDiffPreamble`).

## Right panel

> The panel may stand open all the time, so nothing in it but running and failed work has strong color. Its colors are
> `InspectorTokens` (`Theme/PaletteTokens+Inspector.swift`).

| Token | Value | Role |
| --- | --- | --- |
| `fill` | `#0E0E0E` / `#F7F7FA` | the box |
| `meta` | `#7E7E84` / `#686870` | the line under a name, marks, balances, unchanged files |
| `linkGlyph` | `#7189A6` / `#4C6A8E` | the glyph of an artifact or a pull request |
| `added` | `#5F9E77` / `#3F7A56` | the letter A |
| `modified` | `#B38C58` / `#8A5F24` | the letter M |
| `deleted` | `#C4625F` / `#B0454C` | the letter D and the line through a deleted name |
| `control` | ink 9 % / 10 % over `fill` | the search capsule |

Text keeps at least 4.5:1 on `fill` and graphics 3:1. Names are `--muted`. A running task keeps its `--text` name and
`--run` dot, a failed one its `--text` name, `--err` mark and result. Under Increase Contrast `meta` takes the high
`--muted-2`.

- **Section labels** in the panel are 16 pt semibold in the proportional system face, `--muted`, as written (the
  other section labels are mono capitals, `docs/design.md`, "Element types"), on a 21 pt line; both grow with the text
  (`BackgroundSectionTitle` in `Views/Header/BackgroundTaskRowViews.swift`).
- **Section line:** every section after the first opens with a 1 pt `rowSeparator` line across the content, 18 pt under
  the last row and 16 pt over the label (`panelSectionStart` in the same file).
- **All | Changed** (`InspectorFilesModeSwitch` in `Views/Inspector/InspectorFilesSearch.swift`) is two plain words in
  `caption` at the right side of the FILES header row, the chosen one semibold in `--text-2`, the other regular in
  `meta`, with no track or plate. When the row is too narrow, the words go under the label. They show only for the server's file tree
  and while the section is unfolded. Only the label with its chevron folds the section, so a fold saved on the device
  can always be undone.
- **Magnifier** (`InspectorFilesSearchToggle`): closes the header row at the panel's right margin and shows or hides the
  search capsule. It and each of the two words answer a finger 44 pt wide and tall.
- **Search capsule** (`InspectorFilesSearchField` in the same file): 32 pt high on `control`, with the magnifier and the
  placeholder in `--muted`; the "×" and `.*` buttons are circles as tall as the capsule. The text keeps 7:1 on it and
  the placeholder 4.5:1, in both themes.
- **Tree rows** are 26 pt at the default text size and grow with the text (`FileTreeMetrics.rowHeight`).
