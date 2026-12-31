#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI

// Start section of the "New Session" sheet: the mode in capsule segments, the mode sentence, model and effort menus,
// the Vertex switch (`Model/NewSessionVertex`; while on, the model menu and the other two switches are gone), the
// ultracode switch and the Coordinator switch (`Model/NewSessionCoordinator`) in one group, with the bindings that
// keep effort in step with the model; folded to the settings summary while the directory browser is open.
// Owner: session control.

extension NewSessionSheet {
  // MARK: - Start

  /// Footer and conversation rows in one line from this sheet width (iPad); narrower sheets stack them.
  static let oneLineStartWidth: CGFloat = 520

  var startSection: some View {
    VStack(alignment: .leading, spacing: Self.blockSpacing) {
      sectionHeader(UICopy.startLabel)
      if browser.browsing {
        ControlGroup { foldedStart }
      } else {
        if typeSize.isAccessibilitySize {
          // Segments do not fit at accessibility sizes: the mode is a menu. Short names, because the system menu
          // cut long ones in the middle (AX5 frame); the mode description stands below.
          Menu {
            Picker(UICopy.modeLabel, selection: modeBinding) {
              ForEach(StartMode.segmentOrder) { mode in Text(UICopy.startModeShort(mode)).tag(mode) }
            }
          } label: {
            MenuPill(text: "\(UICopy.modeLabel): \(UICopy.startModeShort(mode))")
          }
          .accessibilityLabel("\(UICopy.modeLabel): \(UICopy.startModeShort(mode))")
          .accessibilityIdentifier("newSession.mode")
        } else {
          modePicker
        }
        Text(UICopy.startModeHint(mode))
          .appFont(.footnote)
          .foregroundStyle(Color(uiColor: mode == .auto ? Palette.wait : Palette.muted))
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 6)
          .accessibilityIdentifier("newSession.modeHint")
        menus
        let vertexRowStands = NewSessionVertex.offered(state: store.state, on: vertex != nil)
        let ultracode = vertex == nil && StartModel.ultracodeAvailable(options, model: settings.model)
        let coordinator = vertex == nil
          && browser.chosen.map { NewSessionCoordinator.offered(state: store.state, cwd: $0) } ?? false
        if vertexRowStands || ultracode || coordinator {
          ControlGroup {
            // First, so it stays under the finger when the rows below it go.
            if vertexRowStands { vertexRow }
            if ultracode { ultracodeRow }
            if coordinator { coordinatorRow }
          }
        }
      }
    }
  }

  /// While the browser is open, Start folds to the summary: the directory list stays above the fold, and the auto mode
  /// word stands in amber as in the footer.
  private var foldedStart: some View {
    let word = UICopy.startModeShort(mode)
    // Through Vertex the summary ends with the word, as with ultracode: the switch itself is not in view.
    let summary = vertex.map { UICopy.list([$0.summary, UICopy.vertexLabel], .dot) } ?? settings.summary
    let rest = summary.dropFirst(word.count)
    return HStack(alignment: .firstTextBaseline, spacing: 12) {
      (Text(word).foregroundStyle(Color(uiColor: mode == .auto ? Palette.wait : Palette.muted))
        + Text(String(rest)).foregroundStyle(Color(uiColor: Palette.muted)))
        .appFont(.subheadline)
        .accessibilityLabel(summary)
      Spacer(minLength: 8)
      Text(UICopy.startAfterChoice)
        .appFont(.footnote)
        .foregroundStyle(Color(uiColor: Palette.muted))
    }
    .frame(minHeight: ControlMetrics.WindowRow.plain)
    .padding(.horizontal, Self.rowInset)
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("newSession.startFolded")
  }

  /// The Vertex switch with its sentence, which stands also while it is off: the name alone does not say what changes.
  private var vertexRow: some View {
    VStack(alignment: .leading, spacing: 6) {
      Toggle(UICopy.vertexLabel, isOn: vertexBinding)
        .appFont(.callout)
        .frame(minHeight: ControlMetrics.WindowRow.plain)
        .accessibilityIdentifier("newSession.vertex")
      Text(UICopy.vertexNote)
        .appFont(.footnote)
        .foregroundStyle(Color(uiColor: Palette.muted2))
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 10)
        .accessibilityIdentifier("newSession.vertexNote")
    }
    .padding(.horizontal, Self.rowInset)
  }

  /// Ultracode in its own row under mode, model and effort, with the cost sentence beside the switch. No row for a
  /// model without it (the account model, Haiku, a server that does not announce it). The sentence only while on: three
  /// lines with the switch off pushed Conversations below the sheet's fold on the iPad. It unfolds with the window's
  /// fold motion.
  private var ultracodeRow: some View {
    VStack(alignment: .leading, spacing: 6) {
      Toggle(UICopy.ultracodeLabel, isOn: ultracodeBinding)
        .appFont(.callout)
        .frame(minHeight: ControlMetrics.WindowRow.plain)
        .accessibilityIdentifier("newSession.ultracode")
      if settings.ultracode {
        Text(UICopy.ultracodeStartNote)
          .appFont(.footnote)
          .foregroundStyle(Color(uiColor: Palette.muted2))
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.bottom, 10)
          .accessibilityIdentifier("newSession.ultracodeNote")
      }
    }
    .padding(.horizontal, Self.rowInset)
  }

  /// The Coordinator switch under ultracode, for a project without a coordinator on a server that knows them; its
  /// sentence only while on, as ultracode's, so the conversations stay above the sheet's fold on the iPad. Off at
  /// every opening (``StartSettings/coordinator``).
  private var coordinatorRow: some View {
    VStack(alignment: .leading, spacing: 6) {
      Toggle(UICopy.coordinationNewSessionToggle, isOn: $settings.coordinator)
        .appFont(.callout)
        .frame(minHeight: ControlMetrics.WindowRow.plain)
        .accessibilityIdentifier("newSession.coordinator")
      if settings.coordinator {
        Text(UICopy.coordinationNewSessionToggleNote)
          .appFont(.footnote)
          .foregroundStyle(Color(uiColor: Palette.muted2))
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.bottom, 10)
          .accessibilityIdentifier("newSession.coordinatorNote")
      }
    }
    .padding(.horizontal, Self.rowInset)
  }

  private var menus: some View {
    HStack(spacing: 8) {
      if vertex == nil { modelMenu }
      effortMenu
      Spacer(minLength: 0)
    }
  }

  private static let autoTint = SegmentTint(plate: Palette.autoSegmentPlateWindow, ink: Palette.autoSegmentInk)

  /// The mode in capsule segments, in the order of growing freedom; VoiceOver and XCUITest see a segmented control.
  /// Auto, the mode without permission prompts, stands on an amber plate with an amber label; the others keep the
  /// neutral plate.
  private var modePicker: some View {
    CapsuleSegmented(
      UICopy.modeLabel, selection: modeBinding, options: StartMode.segmentOrder, ground: .window,
      tint: { mode in mode == .auto ? Self.autoTint : nil }
    ) { mode in UICopy.startModeShort(mode) }
    .accessibilityIdentifier("newSession.mode")
  }

  private var modelMenu: some View {
    Menu {
      Picker(UICopy.modelLabel, selection: modelBinding) {
        ForEach(options, id: \.value) { choice in Text(choice.label).tag(choice.value) }
      }
    } label: {
      MenuPill(text: settings.model == StartModel.accountDefault ? UICopy.modelAccountShort : settings.modelLabel)
    }
    .accessibilityLabel("\(UICopy.modelLabel): \(settings.model == StartModel.accountDefault ? UICopy.modelAccountDefault : settings.modelLabel)")
    .accessibilityIdentifier("newSession.model")
  }

  /// Przy włączonym ultracode menu stoi na xhigh i jest wygaszone: flaga startu ustawia ten poziom.
  private var effortMenu: some View {
    let levels = vertex == nil ? StartModel.effortLevels(options, model: settings.model) : VertexStart.effortLevels
    let effort = shownEffort
    let current = effort?.rawValue ?? UICopy.effortAutoShort
    return Menu {
      Picker(UICopy.effortLabel, selection: effortBinding) {
        Text(UICopy.effortAuto).tag(EffortLevel?.none)
        ForEach(levels, id: \.self) { level in Text(level.rawValue).tag(EffortLevel?.some(level)) }
      }
    } label: {
      MenuPill(text: current)
    }
    .disabled(levels.isEmpty || (vertex == nil && settings.ultracode))
    .accessibilityLabel("\(UICopy.effortLabel): \(effort?.rawValue ?? UICopy.effortAuto)")
    .accessibilityIdentifier("newSession.effort")
  }

  var options: [ModelChoice] { StartModel.options(choices) }

  /// The switch: on takes the window's mode and effort, off drops them, and `settings` stands as it was.
  private var vertexBinding: Binding<Bool> {
    Binding(
      get: { vertex != nil },
      set: { on in
        vertex = on ? VertexStart(turnedOnFrom: settings, saved: savedDefaults, chosen: chosenEffort) : nil
      })
  }

  private var modeBinding: Binding<StartMode> {
    Binding(
      get: { mode },
      set: { mode in
        if vertex == nil { settings.mode = mode } else { vertex?.mode = mode }
      })
  }

  private var modelBinding: Binding<String> {
    Binding(
      get: { settings.model },
      set: { model in
        chosenModel = model
        settings.model = model
        settings.modelLabel = options.first { $0.value == model }?.label ?? model
        syncEffort()
      })
  }

  /// The effort in the menu: of the Vertex start while its switch is on (`nil` = "auto").
  private var shownEffort: EffortLevel? {
    if let vertex { return vertex.effort }
    return settings.launchEffort
  }

  private var effortBinding: Binding<EffortLevel?> {
    Binding(
      get: { shownEffort },
      set: { effort in
        if vertex != nil {
          vertex?.effort = effort
          return
        }
        settings.effort = effort
        chosenEffort = .some(effort)
      })
  }

  /// Przełącznik ultracode: stan nie trafia do pamięci urządzenia, więc każde otwarcie okna startuje wyłączony.
  private var ultracodeBinding: Binding<Bool> {
    Binding(
      get: { settings.ultracode },
      set: { on in settings.setUltracode(on, choices: options) })
  }

  /// Effort idzie za modelem według ``StartModel/resolveEffort(_:saved:chosen:)``. Ultracode znika razem
  /// z wyborem, gdy nowy model (albo odświeżona lista) go nie ma.
  func syncEffort() {
    let levels = StartModel.effortLevels(options, model: settings.model)
    settings.effort = StartModel.resolveEffort(levels, saved: savedDefaults, chosen: chosenEffort)
    settings.syncUltracode(choices: options)
  }
}
#endif
