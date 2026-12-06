import CoreGraphics

// Wspólny rozmiar i anatomia dymków apki: git, „w tle", model i prompty. Dymek jest tak duży jak treść
// (wytyczne Apple: „a popover should be just big enough to display its contents"), do sufitu wysokości; dłuższa
// treść przewija się w środku. Na iPadzie nie ma paska tytułu ani przycisku zamknięcia (zamyka go tap obok
// i Esc). Na telefonie dymek jest arkuszem, więc dostaje pasek z tytułem, detenty i systemowy uchwyt; przycisku
// zamknięcia nie ma —
// zamyka go przeciągnięcie w dół, tap nad arkuszem i gest „wstecz” czytnika, który bierze sam system (pomiar
// sondą `probe.axescape` na iPhonie: kontener prezentacji `UITransitionView`).
// O pasku rozstrzyga URZĄDZENIE, nie klasa szerokości: klasa zmienia się
// przy otwartym dymku (zwężone okno iPada, obrót dużego telefonu), a gałąź z paskiem zmieniłaby wtedy tożsamość
// treści i skasowała jej stan, np. niezatwierdzony wybór modelu. W zwężonym oknie
// iPada dymek jest arkuszem bez paska: zamyka go tap obok, gest i Esc. Detenty i uchwyt są stałe (dymka iPada
// nie dotyczą). Tło daje osobno `popoverSurface()`.
// Strażnik: `PopoverSurfaceSourceTests`.

/// Wymiary dymków — czyste liczby, testowane na macOS.
public enum PopoverLayout {
  public static let minWidth: CGFloat = 320
  public static let idealWidth: CGFloat = 420
  /// The background-tasks bubble: wider, so a task title and its command take fewer lines.
  public static let backgroundWidth: CGFloat = 500
  /// Szerokość w piśmie dostępności i sufit szerokości.
  public static let maxWidth: CGFloat = 560
  /// Sufit wysokości dymka na iPadzie.
  public static let ceiling: CGFloat = 600
  /// The height ceiling of a popover that opens downward into `room` pt (from its source to the bottom of the safe
  /// area): the iPad's ceiling where it fits, otherwise the room less a content inset, so the popover stays inside
  /// the window instead of the system moving it above the window's top. Never below one touch target.
  public static func ceiling(room: CGFloat) -> CGFloat {
    let room = room.isFinite ? room : 0
    return max(min(ceiling, room - contentInset), minHeight)
  }

  /// Wcięcie treści dymka od krawędzi.
  public static let contentInset: CGFloat = 20
  /// Najniższy dymek: jeden cel dotyku.
  public static let minHeight: CGFloat = 44

  /// The content padding on one edge of an iPad popover, `base` as seen from the popover's edge. The popover keeps a
  /// safe-area inset of its own on the edge toward its source (13 pt on iPadOS 27.2, which draws no arrow), grows by
  /// it beyond the height the content asks for, and the scroll view insets its content by it as well; a full padding
  /// inside would stand 13 pt further from that edge than from the others, so the content takes that inset off its
  /// own padding. An inset larger than `contentInset` (the keyboard, a phone sheet's title bar) is not the arrow
  /// edge and leaves the padding whole.
  public static func contentPadding(_ base: CGFloat, safeArea: CGFloat) -> CGFloat {
    guard safeArea > 0, safeArea <= contentInset else { return base }
    return max(base - safeArea, 0)
  }

  /// The bubble's ideal width: its own (`preferred`, between the floor and the ceiling), the widest in an
  /// accessibility text size (titles broke in the middle of a word).
  public static func idealWidth(preferred: CGFloat = idealWidth, accessibility: Bool) -> CGFloat {
    accessibility ? maxWidth : min(max(preferred, minWidth), maxWidth)
  }

  /// Wysokość dymka ze zmierzonej treści i stopki, do sufitu. `nil` = arkusz telefonu (wysokość daje detent).
  /// Przed pierwszym pomiarem treść ma 0: dymek zaczyna od najniższego i rośnie, zamiast kurczyć się z domyślnego.
  public static func idealHeight(content: CGFloat, footer: CGFloat = 0, ceiling: CGFloat?) -> CGFloat? {
    guard let ceiling else { return nil }
    let measured = (content.isFinite ? max(content, 0) : 0) + (footer.isFinite ? max(footer, 0) : 0)
    return min(max(measured, minHeight), ceiling)
  }

  /// Wysokość wiersza promptu (dwie linie `subheadline` z odstępami) i etykiety sekcji przy domyślnym piśmie;
  /// wołający skaluje je metryką pisma, inaczej w piśmie dostępności jeden prompt nie mieścił się w dymku.
  public static let promptRowHeight: CGFloat = 60
  public static let promptHeaderHeight: CGFloat = 44

  /// Wysokość dymka promptów z liczby wierszy (lista jest leniwa, więc treści nie da się zmierzyć z góry).
  public static func promptsHeight(
    rows: Int, rowHeight: CGFloat = promptRowHeight, header: CGFloat = promptHeaderHeight
  ) -> CGFloat {
    // Zapas 12 pt pod ostatnim wierszem; jeden prompt nie zostawia pod sobą pustego pasa.
    min(CGFloat(max(rows, 1)) * max(rowHeight, promptRowHeight) + max(header, promptHeaderHeight) + 12, ceiling)
  }
}

#if os(iOS)
import SwiftUI
import UIKit

extension View {
  /// Rozmiar dymka: szerokość 320/420/560 pt (560 w piśmie dostępności), wysokość ze ZMIERZONEJ treści do
  /// sufitu. `ceiling == nil` w arkuszu telefonu: wysokość daje detent.
  /// `width`: the bubble's own ideal width (`PopoverLayout.backgroundWidth`).
  func popoverLayout(
    contentHeight: CGFloat, footerHeight: CGFloat = 0, ceiling: CGFloat?, width: CGFloat = PopoverLayout.idealWidth
  ) -> some View {
    modifier(PopoverSizing(contentHeight: contentHeight, footerHeight: footerHeight, ceiling: ceiling, width: width))
  }

  /// Dymek na telefonie jest arkuszem: pasek z tytułem, bez przycisku zamknięcia. Na
  /// iPadzie treść zostaje bez paska, także w zwężonym oknie. Detenty i uchwyt arkusza są stałe.
  /// `fitsContent`: the content sets its own detent (a sheet as tall as its content), so no fixed detents here — the
  /// outer detents would win over the content's.
  func popoverSheetChrome(title: String, fitsContent: Bool = false) -> some View {
    modifier(PopoverSheetChrome(title: title, fitsContent: fitsContent))
  }

  /// Reads the popover's own safe-area insets for `popoverContentPadding` in its content. Stands on the popover's
  /// outermost view, outside a pinned footer (`popoverFooter`), so it reads the popover's insets and not a part of
  /// them.
  func popoverSafeAreaReader() -> some View {
    modifier(PopoverSafeAreaReader())
  }

  /// The popover content's padding, `base` as seen from the popover's top and bottom edges
  /// (`PopoverLayout.contentPadding`). `sheet`: the window stands as a sheet (narrowed iPad window), which keeps `base`
  /// whole, as on a phone. `footer`: a pinned footer row stands at the bottom edge, so the content's bottom keeps
  /// `base` over it.
  func popoverContentPadding(_ base: EdgeInsets, sheet: Bool, footer: Bool = false) -> some View {
    modifier(PopoverContentPadding(base: base, sheet: sheet, footer: footer))
  }
}

extension EdgeInsets {
  /// The same inset on every side.
  init(all inset: CGFloat) {
    self.init(top: inset, leading: inset, bottom: inset, trailing: inset)
  }
}

extension EnvironmentValues {
  /// The popover's own safe-area insets (`popoverSafeAreaReader`).
  @Entry var popoverSafeArea = EdgeInsets()
}

private struct PopoverSafeAreaReader: ViewModifier {
  @State private var insets = EdgeInsets()

  func body(content: Content) -> some View {
    content
      .environment(\.popoverSafeArea, insets)
      .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { insets = $0 }
  }
}

private struct PopoverContentPadding: ViewModifier {
  let base: EdgeInsets
  let sheet: Bool
  let footer: Bool
  @Environment(\.popoverSafeArea) private var safeArea

  func body(content: Content) -> some View {
    content.padding(padding)
  }

  private var padding: EdgeInsets {
    // A phone shows every popover as a sheet, whatever its width class says.
    guard !sheet, !PopoverLayout.sheetBar else { return base }
    let bottom = footer ? base.bottom : PopoverLayout.contentPadding(base.bottom, safeArea: safeArea.bottom)
    return EdgeInsets(
      top: PopoverLayout.contentPadding(base.top, safeArea: safeArea.top), leading: base.leading, bottom: bottom,
      trailing: base.trailing)
  }
}

private struct PopoverSizing: ViewModifier {
  let contentHeight: CGFloat
  let footerHeight: CGFloat
  let ceiling: CGFloat?
  let width: CGFloat
  @Environment(\.dynamicTypeSize) private var typeSize

  func body(content: Content) -> some View {
    content.frame(
      minWidth: PopoverLayout.minWidth,
      idealWidth: PopoverLayout.idealWidth(preferred: width, accessibility: typeSize.isAccessibilitySize),
      maxWidth: PopoverLayout.maxWidth,
      idealHeight: PopoverLayout.idealHeight(content: contentHeight, footer: footerHeight, ceiling: ceiling),
      maxHeight: ceiling ?? .infinity)
  }
}

private struct PopoverSheetChrome: ViewModifier {
  let title: String
  let fitsContent: Bool

  func body(content: Content) -> some View {
    let chrome = Group {
      // Stałe dla urządzenia: gałąź nie zmienia się przy otwartym dymku, więc stan treści zostaje.
      if PopoverLayout.sheetBar { bar(content) } else { content }
    }
    .presentationDragIndicator(.visible)
    // Fixed for the presentation: the branch does not change while the sheet is open.
    if fitsContent { chrome } else { chrome.presentationDetents([.medium, .large]) }
  }

  /// Pasek telefonu: sam tytuł. Zamyka przeciągnięcie w dół (uchwyt), tap nad arkuszem i gest „wstecz” czytnika.
  private func bar(_ content: Content) -> some View {
    NavigationStack {
      content
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        // The bar stands on the content's glass (`popoverSurface()`): a clear container, so the glass of the
        // presentation background is one layer.
        .containerBackground(Color.clear, for: .navigation)
    }
    .tint(Color(uiColor: Palette.text))
  }
}

extension PopoverLayout {
  /// Dymek ma pasek arkusza z tytułem (bez „×”): telefon. Jedno pytanie dla SwiftUI i dla dymka promptów z UIKit.
  @MainActor static var sheetBar: Bool { UIDevice.current.userInterfaceIdiom == .phone }
}

/// Wiersz stopki dymka: przejście do większego widoku („Otwórz w panelu z prawej", „Pokaż diff"). Kreska nad nim,
/// cichy atrament (to przejście, nie główna akcja dymka), cel dotyku 44 pt; `trailing` to skrót klawiszowy.
struct PopoverFooterRow: View {
  let symbol: String
  let title: String
  /// Skrót klawiszowy pokazany z prawej („⌘I") i związany z przyciskiem.
  var trailing: String?
  var shortcut: KeyboardShortcut?
  /// Nazwa dla czytnika, gdy sama etykieta nie wystarcza.
  var spoken: String?
  let identifier: String
  let action: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      Rectangle()
        .fill(Color(uiColor: Palette.border))
        .frame(height: 1)
        .accessibilityHidden(true)
      Button(action: action) {
        HStack(spacing: 10) {
          Image(systemName: symbol)
            .appFont(.footnote)
            .foregroundStyle(Color(uiColor: Palette.muted))
          Text(title)
            .appFont(.footnote)
            .foregroundStyle(Color(uiColor: Palette.muted))
            .fixedSize(horizontal: false, vertical: true)
          Spacer(minLength: 8)
          if let trailing {
            Text(trailing)
              .appFont(.caption.monospaced())
              .foregroundStyle(Color(uiColor: Palette.muted2))
          }
        }
        .padding(.horizontal, PopoverLayout.contentInset)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .keyboardShortcut(shortcut)
      .accessibilityLabel(spoken ?? title)
      .accessibilityIdentifier(identifier)
    }
  }
}

extension View {
  /// A footer row (`PopoverFooterRow`, the note's footer) pinned under the popover's scrolling content: the rows end
  /// at the footer's line instead of scrolling under it, so the footer needs no ground of its own and the popover's
  /// glass stays one layer.
  func popoverFooter<Footer: View>(@ViewBuilder _ footer: () -> Footer) -> some View {
    VStack(spacing: 0) {
      self
      footer()
    }
  }
}
#endif
