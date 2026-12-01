#if os(iOS)
import SwiftUI

// Settings → Text Size page: the seven standard steps, each name drawn in its own size, a check on the stored step,
// and Use System Size only while a step is stored. While the system uses an accessibility size the list is disabled
// and shows no check. The page reads the shared `TextScale` through `TextScaleSettingsRow`, so it draws again after
// a tap or a keyboard step; the rules live in the row and are tested there. Below, the transcript spacing
// (`TranscriptDensity`) and width (`TranscriptWidth`) as segments, which stay enabled at every text size.
// Owner: text size.

struct TextSizeSettingsPage: View {
  var scale = TextScale.shared
  var width = TranscriptWidth.shared
  var density = TranscriptDensity.shared

  var body: some View {
    SettingsPageScroll {
      TextSizeSettingsRows(scale: scale, width: width, density: density)
    }
  }
}

/// The page's groups, notes and segments, laid out by the column around them. A view of its own so a test can host
/// the rows without the scroll view, whose content the in-process accessibility tree does not reach.
struct TextSizeSettingsRows: View {
  let scale: TextScale
  let width: TranscriptWidth
  let density: TranscriptDensity

  var body: some View {
    let row = TextScaleSettingsRow(scale: scale)
    Group {
      ControlGroup(UICopy.textSizeStepsHeader) {
        ForEach(row.steps) { option in
          stepButton(option, row: row)
        }
      }
      SettingsPageNote(text: UICopy.textSizeStepsFooter)
      if row.showsUseSystem {
        ControlGroup {
          SettingsActionRow(title: UICopy.textSizeUseSystem, systemImage: "arrow.counterclockwise") {
            row.followSystem()
          }
          .accessibilityIdentifier("textSize.useSystem")
        }
        SettingsPageNote(text: UICopy.textSizeUseSystemFooter)
      }
      SettingsPageHeader(title: UICopy.textSizeSpacingHeader)
      TranscriptOptionSegments(
        label: UICopy.textSizeSpacingHeader,
        selection: Binding(get: { density.mode }, set: { density.choose($0) }),
        options: TranscriptDensityMode.allCases, title: UICopy.textSizeSpacing,
        identifier: { "textSize.spacing.\($0.rawValue)" })
      SettingsPageNote(text: UICopy.textSizeSpacingFooter)
      SettingsPageHeader(title: UICopy.textSizeWidthHeader)
      TranscriptOptionSegments(
        label: UICopy.textSizeWidthHeader,
        selection: Binding(get: { width.mode }, set: { width.choose($0) }),
        options: TranscriptWidthMode.allCases, title: UICopy.textSizeWidth,
        identifier: { "textSize.width.\($0.rawValue)" })
      SettingsPageNote(text: UICopy.textSizeWidthFooter)
    }
  }

  private func stepButton(_ option: TextScaleStepOption, row: TextScaleSettingsRow) -> some View {
    SettingsCheckRow(
      checked: option.checked, identifier: "textSize.step.\(option.step.rawValue)", action: { row.choose(option.step) }
    ) {
      Text(option.name)
        .appFont(.body)
        .dynamicTypeSize(option.step.dynamicTypeSize)
        .foregroundStyle(Color(uiColor: row.stepsEnabled ? Palette.text : Palette.muted))
    }
    .disabled(!row.stepsEnabled)
  }
}

/// A transcript option (spacing, width) as capsule segments on the window's ground. Each option stays its own
/// accessibility element with its own identifier and the selected trait, one button over each drawn column, so
/// VoiceOver, the keyboard and the UI tests find an option the same way as when it was a row with a check.
private struct TranscriptOptionSegments<Value: Hashable>: View {
  let label: String
  @Binding var selection: Value
  let options: [Value]
  let title: (Value) -> String
  let identifier: (Value) -> String
  @State private var drawnSize: CGSize = .zero

  var body: some View {
    let size = ControlMetrics.Segment.regular
    CapsuleSegmented(label, selection: $selection, options: options, size: size, ground: .window, title: title)
      .onGeometryChange(for: CGSize.self) { $0.size } action: { drawnSize = $0 }
      .accessibilityRepresentation {
        HStack(spacing: CapsuleSegments.Geometry.gap) {
          ForEach(options, id: \.self) { value in
            Button(title(value)) { selection = value }
              .frame(maxWidth: .infinity, maxHeight: .infinity)
              .accessibilityAddTraits(value == selection ? .isSelected : [])
              .accessibilityIdentifier(identifier(value))
          }
        }
        .padding(size.inset)
        .frame(width: drawnSize.width, height: drawnSize.height)
      }
  }
}
#endif
