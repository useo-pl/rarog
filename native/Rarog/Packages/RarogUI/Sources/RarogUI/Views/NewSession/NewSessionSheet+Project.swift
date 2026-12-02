#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI

// Project section of the "New Session" sheet: the project row with Change and the recent project chips flowing into
// lines with More… last; while browsing, the filter field with Up and New Directory beside it (when the server creates
// directories there; it opens a name field in place), the path under them and compact directory rows (a tap on a row
// opens it, ✓ marks the chosen directory). Cancel, "Choose <the directory on screen>" and the warning before choosing
// a directory without `git` and history stand in the sheet footer (`chooseFooter`, `NewSessionChooseBar`). The rules
// live in `Model/DirectoryBrowser`. Owner: session control.

extension NewSessionSheet {
  /// Directory row height: the 44 pt touch target.
  static let dirRowHeight: CGFloat = 44
  /// The line between directory rows starts past the folder icon.
  static let dirSeparatorInset: CGFloat = 42

  // MARK: - Projekt

  var projectSection: some View {
    VStack(alignment: .leading, spacing: Self.blockSpacing) {
      sectionHeader(UICopy.projectLabel)
      if browser.browsing {
        browserRows
      } else {
        ControlGroup { projectRow }
        if !chips.isEmpty { recentRow }
        // A project with a coordinator: this session works directly on main, and how to turn the coordinator off.
        if let cwd = browser.chosen, let line = NewSessionCoordinator.existingLine(state: store.state, cwd: cwd) {
          Text(line)
            .appFont(.footnote)
            .foregroundStyle(Color(uiColor: Palette.muted))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Self.noteInset)
            .accessibilityIdentifier("newSession.coordinatorExisting")
        }
      }
      if let cwdError {
        Text(cwdError)
          .appFont(.footnote)
          .foregroundStyle(Color(uiColor: Palette.err))
          .padding(.horizontal, Self.noteInset)
          .accessibilityIdentifier("newSession.cwdError")
      }
    }
  }

  /// Row of the chosen project: a round folder tile, the name, the shortened path and the context line, and Change.
  @ViewBuilder
  private var projectRow: some View {
    if let chosen = browser.chosen {
      let cwd = ProjectPath.normalized(chosen)
      let name = ProjectPath.name(cwd)
      let shortPath = PathText.shortPath(cwd)
      let context = ProjectContext.line(cwd: cwd, in: store.state)
      // No `lineLimit`: with `lineLimit(1)` the name and path were cut at larger text sizes (accessibility audit).
      // At accessibility sizes everything stacks vertically and Change moves under the text.
      let large = typeSize.isAccessibilitySize
      let layout = large
        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
      layout {
        HStack(alignment: .center, spacing: 12) {
          if !large {
            Image(systemName: "folder")
              .appFont(.body)
              .foregroundStyle(Color(uiColor: Palette.text2))
              .frame(width: ControlMetrics.Icon.large, height: ControlMetrics.Icon.large)
              .background(Circle().fill(Color(uiColor: ControlGround.window.rest)))
              .accessibilityHidden(true)
          }
          VStack(alignment: .leading, spacing: 2) {
            Text(name).appFont(.headline.monospaced().weight(.bold)).foregroundStyle(Color(uiColor: Palette.text))
            Text(shortPath).appFont(.footnote.monospaced()).foregroundStyle(Color(uiColor: Palette.muted))
            if let context {
              Text(context)
                .appFont(.footnote)
                .foregroundStyle(Color(uiColor: Palette.muted))
                .padding(.top, 2)
                .accessibilityIdentifier("newSession.projectContext")
            }
          }
        }
        // At least 44 pt tall also at the smallest text sizes, the hit region the accessibility audit asks for.
        .frame(maxWidth: .infinity, minHeight: RecentChip.hitHeight, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(UICopy.projectSpoken(name: name, path: shortPath, context: context))
        .accessibilityIdentifier("newSession.project")
        Button(UICopy.changeProject) { openBrowser() }
          .buttonStyle(NeutralButtonStyle(variant: .sec(.window)))
          .fixedSize()
          .accessibilityLabel(UICopy.changeDirectory)
          .accessibilityIdentifier("newSession.changeDirectory")
      }
      .padding(12)
    }
  }

  /// Recent project chips flowing into further lines, More… as the last chip. A tap chooses the project at once.
  private var recentRow: some View {
    let labels = PathField.chipLabels(chips)
    let current = browser.chosen.map(ProjectPath.normalized)
    return FlowLayout(spacing: 8) {
      ForEach(Array(chips.enumerated()), id: \.element) { index, cwd in
        let pressed = cwd == current
        Button {
          cwdError = nil
          browser.pick(cwd)
        } label: {
          RecentChip(label: labels[index], pressed: pressed, ground: .window)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(UICopy.recentChipSpoken(cwd))
        .accessibilityAddTraits(pressed ? .isSelected : [])
        .accessibilityIdentifier("newSession.recent.\(PathField.basename(cwd))")
      }
      // The height sits on the label, so the button itself and its accessibility frame are 44 pt tall also at the
      // smallest text sizes.
      Button { openBrowser() } label: {
        Text(UICopy.moreProjects)
          .appFont(.footnote)
          .lineLimit(1)
          .foregroundStyle(Color(uiColor: Palette.muted))
          .padding(.horizontal, 13)
          .frame(minHeight: ControlMetrics.Pill.height)
          .overlay(Capsule().strokeBorder(Color(uiColor: Palette.ctlLine), lineWidth: 1))
          .frame(minHeight: RecentChip.hitHeight)
          .contentShape(Capsule())
      }
      .buttonStyle(.plain)
      .accessibilityIdentifier("newSession.moreProjects")
    }
    .padding(.horizontal, 2)
  }

  /// Change and More…: the browser on the parent of the chosen project; the field takes focus only with a hardware
  /// keyboard (on touch the on-screen keyboard would cover the list).
  func openBrowser() {
    browser.change()
    pathFocused = PathField.focusesOnBrowse(hardwareKeyboard: TerminalKeyboard.isConnected())
  }

  // MARK: - Browser

  /// The browser: the filter field with Up and New Directory beside it, the path under them, then the directory rows.
  private var browserRows: some View {
    VStack(alignment: .leading, spacing: Self.blockSpacing) {
      HStack(spacing: 8) {
        filterField
        upButton
        if browser.canCreate, browser.creating == nil {
          Button {
            browser.openCreate()
            dirNameFocused = true
          } label: {
            Image(systemName: "folder.badge.plus")
          }
          .buttonStyle(RoundIconButtonStyle(size: .small, ground: .window))
          .accessibilityLabel(UICopy.newDirectory)
          .accessibilityIdentifier("newSession.newDirectory")
        }
      }
      crumbPath(browser.crumbs)
      if let form = browser.creating { ControlGroup { createRows(form) } }
      if browser.view.status == .loading || !browser.view.entries.isEmpty {
        ControlGroup(separatorInset: Self.dirSeparatorInset) { directoryRows }
      }
      if let line = browser.view.statusLine {
        Text(line)
          .appFont(.footnote)
          .foregroundStyle(Color(uiColor: browser.failed ? Palette.err : Palette.muted))
          .padding(.horizontal, Self.noteInset)
          .accessibilityIdentifier("newSession.dirStatus")
      }
    }
  }

  /// The filter field in a capsule on the control fill; a value from `/` or `~` is a path.
  private var filterField: some View {
    HStack(spacing: 8) {
      Image(systemName: "magnifyingglass").foregroundStyle(Color(uiColor: Palette.muted)).accessibilityHidden(true)
      TextField(UICopy.filterPlaceholder, text: $path)
        .appFont(.subheadline.monospaced())
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .keyboardType(.URL)
        .focused($pathFocused)
        .onChange(of: path) { _, value in
          guard value != browser.input else { return }
          cwdError = nil
          browser.type(value)
        }
        .onSubmit { browser.flush() }
        .accessibilityLabel(UICopy.filterPlaceholder)
        .accessibilityIdentifier("newSession.path")
    }
    .padding(.horizontal, 12)
    .frame(minHeight: ControlMetrics.Icon.small)
    .background(Capsule().fill(Color(uiColor: ControlGround.window.rest)))
    .frame(minHeight: ControlMetrics.target)
  }

  /// Up beside the filter field, disabled where there is nowhere to go.
  private var upButton: some View {
    Button {
      browser.goUp()
    } label: {
      Image(systemName: "arrow.up")
    }
    .buttonStyle(RoundIconButtonStyle(size: .small, ground: .window))
    .disabled(browser.up == nil)
    .accessibilityLabel(UICopy.upSpoken(browser.up))
    .accessibilityIdentifier("newSession.up")
  }

  /// The New Directory field in place of a sheet: the name, Cancel and Create in one row (stacked at accessibility
  /// sizes), the sentence of a failed attempt under it. Enter sends like Create.
  @ViewBuilder
  private func createRows(_ form: DirectoryCreate) -> some View {
    let large = typeSize.isAccessibilitySize
    let layout = large
      ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
      : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
    layout {
      TextField(UICopy.newDirectoryPlaceholder, text: Binding(
        get: { browser.creating?.name ?? "" }, set: { browser.typeName($0) }))
        .appFont(.body.monospaced())
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .submitLabel(.done)
        .focused($dirNameFocused)
        .disabled(form.sending)
        .onSubmit { browser.submitCreate() }
        .accessibilityLabel(UICopy.newDirectoryPlaceholder)
        .accessibilityIdentifier("newSession.dirName")
      HStack(spacing: 12) {
        Button {
          browser.cancelCreate()
          dirNameFocused = false
        } label: {
          Text(UICopy.cancel).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(Color(uiColor: Palette.muted))
        .accessibilityIdentifier("newSession.cancelCreate")
        Button(UICopy.createDirectory) { browser.submitCreate() }
          .buttonStyle(OutlineButtonStyle(color: Color(uiColor: Palette.text)))
          .disabled(!form.canSend)
          .accessibilityIdentifier("newSession.createDirectory")
      }
      .fixedSize()
    }
    .frame(minHeight: Self.dirRowHeight)
    .padding(.horizontal, Self.rowInset)
    if let error = form.error {
      Text(error)
        .appFont(.footnote)
        .foregroundStyle(Color(uiColor: Palette.err))
        .frame(maxWidth: .infinity, minHeight: Self.dirRowHeight, alignment: .leading)
        .padding(.horizontal, Self.rowInset)
        .accessibilityIdentifier("newSession.createError")
    }
  }

  private func crumbPath(_ crumbs: [Crumb]) -> some View {
    ScrollView(.horizontal) {
      HStack(spacing: 2) {
        ForEach(Array(crumbs.enumerated()), id: \.element.id) { index, crumb in
          if index > 0 {
            Image(systemName: "chevron.compact.right")
              .appFont(.caption)
              .foregroundStyle(Color(uiColor: Palette.muted2))
              .accessibilityHidden(true)
          }
          let last = index == crumbs.count - 1
          if crumb.leads {
            Button(crumb.label) { browser.enter(crumb.path) }
              .buttonStyle(.borderless)
              .appFont(.footnote.monospaced())
              .foregroundStyle(Color(uiColor: Palette.text2))
              .padding(.horizontal, 4)
              .frame(minHeight: 44)
              .accessibilityLabel(UICopy.recentChipSpoken(crumb.path))
              .accessibilityIdentifier("newSession.crumb.\(crumb.label)")
          } else {
            Text(crumb.label)
              .appFont(last ? .footnote.monospaced().weight(.semibold) : .footnote.monospaced())
              .foregroundStyle(Color(uiColor: last ? Palette.text : Palette.muted))
              .padding(.horizontal, 4)
              .frame(minHeight: 44)
          }
        }
      }
    }
    .scrollIndicators(.hidden)
    .padding(.horizontal, 2)
    .defaultScrollAnchor(.leading, for: .alignment)
    .defaultScrollAnchor(.trailing, for: .initialOffset)
    .defaultScrollAnchor(.trailing, for: .sizeChanges)
  }

  @ViewBuilder
  private var directoryRows: some View {
    let view = browser.view
    if view.status == .loading {
      ForEach(0..<3, id: \.self) { _ in
        Text("katalog-projektu").redacted(reason: .placeholder).accessibilityHidden(true)
          .frame(maxWidth: .infinity, minHeight: Self.dirRowHeight, alignment: .leading)
          .padding(.horizontal, Self.rowInset)
      }
    } else {
      // One target per row: a tap anywhere opens the directory, as in Files. The ✓ marks the chosen directory; a
      // choice in a list of options carries the ✓ alone, no plate.
      ForEach(view.entries) { entry in
        let marks = DirectoryView.marks(entry, current: browser.chosen)
        Button {
          browser.enter(entry.path)
        } label: {
          HStack(spacing: 10) {
            Image(systemName: "folder").foregroundStyle(Color(uiColor: Palette.muted))
            Text(entry.name)
              .appFont(.subheadline.monospaced())
              .foregroundStyle(Color(uiColor: Palette.text))
              .lineLimit(1)
              .layoutPriority(1)
            if !marks.isEmpty {
              markLine(marks)
                .appFont(.caption.monospaced())
                .foregroundStyle(Color(uiColor: Palette.muted2))
                .lineLimit(1)
            }
            Spacer(minLength: 8)
            if marks.contains(.current) {
              Image(systemName: "checkmark")
                .appFont(.footnote.weight(.semibold))
                .foregroundStyle(Color(uiColor: Palette.run))
                .accessibilityHidden(true)
            }
          }
          .frame(minHeight: Self.dirRowHeight)
          .padding(.horizontal, Self.rowInset)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(UICopy.dirRowSpoken(entry, marks: marks))
        .accessibilityHint(UICopy.dirRowHint)
        .accessibilityIdentifier("newSession.dir.\(entry.name)")
      }
    }
  }

  /// "current · git · history" as one text; the word `git` is a tool name, the same in every language.
  private func markLine(_ marks: [DirMark]) -> Text {
    var line = Text(verbatim: "")
    for (index, mark) in marks.enumerated() {
      if index > 0 { line = line + Text(verbatim: " · ") }
      switch mark {
      case .current: line = line + Text(UICopy.dirCurrent)
      case .git: line = line + Text("git")
      case .history: line = line + Text(UICopy.historyMarker)
      }
    }
    return line
  }

  /// Footer while browsing: the hint, Cancel (when there is something to return to) and
  /// "Choose <the directory on screen>" (none on the roots level), or the warning before choosing a directory without
  /// `git` and history (from mockup variant C).
  /// It stands in the sheet footer, not under the list, so a long list does not push it below the fold.
  var chooseFooter: some View {
    NewSessionChooseBar(
      warning: browser.warning?.sentence,
      targetName: browser.target?.name,
      canCancel: browser.chosen != nil,
      textCeiling: sheetSize.height * Self.footerTextShare,
      cancel: {
        cwdError = nil
        browser.cancel()
      },
      choose: { commitChoice { browser.choose() } },
      dismissWarning: { browser.dismissWarning() },
      chooseAnyway: { commitChoice { browser.chooseAnyway() } })
  }

  /// A choice closes the browser, so the field loses focus; a directory error concerned the previous choice.
  private func commitChoice(_ action: () -> Void) {
    action()
    if !browser.browsing {
      cwdError = nil
      pathFocused = false
    }
  }
}
#endif
