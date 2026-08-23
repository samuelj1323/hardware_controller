import SwiftUI

private struct DemoIncreasedContrastKey: EnvironmentKey {
  static let defaultValue = false
}

extension EnvironmentValues {
  /// Allows deterministic increased-contrast screenshot verification.
  var demoIncreasedContrast: Bool {
    get { self[DemoIncreasedContrastKey.self] }
    set { self[DemoIncreasedContrastKey.self] = newValue }
  }
}

enum StudioDesign {
  static let accent = Color(
    red: 0.18,
    green: 0.82,
    blue: 0.67
  )
  static let activeBlue = Color(
    red: 0.25,
    green: 0.66,
    blue: 0.98
  )
  static let warning = Color(
    red: 0.98,
    green: 0.64,
    blue: 0.24
  )
  static let cornerRadius: CGFloat = 20
  static let compactCornerRadius: CGFloat = 13
}

struct StudioCard: ViewModifier {
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.colorSchemeContrast) private var colorSchemeContrast
  @Environment(\.demoIncreasedContrast) private var demoIncreasedContrast
  var highlighted = false

  private var usesIncreasedContrast: Bool {
    colorSchemeContrast == .increased || demoIncreasedContrast
  }

  func body(content: Content) -> some View {
    content
      .background {
        RoundedRectangle(
          cornerRadius: StudioDesign.cornerRadius,
          style: .continuous
        )
        .fill(.regularMaterial)
        .overlay {
          RoundedRectangle(
            cornerRadius: StudioDesign.cornerRadius,
            style: .continuous
          )
          .strokeBorder(
            highlighted
              ? StudioDesign.accent.opacity(
                usesIncreasedContrast ? 0.82 : 0.42
              )
              : Color.primary.opacity(
                usesIncreasedContrast
                  ? 0.38
                  : colorScheme == .dark ? 0.12 : 0.08
              ),
            lineWidth:
              usesIncreasedContrast
              ? 2
              : highlighted ? 1.25 : 1
          )
        }
      }
  }
}

extension View {
  func studioCard(highlighted: Bool = false) -> some View {
    modifier(StudioCard(highlighted: highlighted))
  }
}

/// The rounded, tinted icon block shared by every notice and status card.
struct IconBadge: View {
  let systemImage: String
  let tint: Color
  var weight: Font.Weight = .medium

  var body: some View {
    Image(systemName: systemImage)
      .font(.system(size: 22, weight: weight))
      .foregroundStyle(tint)
      .frame(width: 42, height: 42)
      .background(
        tint.opacity(0.12),
        in: RoundedRectangle(cornerRadius: 11)
      )
  }
}

extension View {
  /// The subheadline-semibold title shared by notice and status cards.
  func studioCardTitle() -> some View {
    font(
      .system(.subheadline, design: .default, weight: .semibold)
    )
  }

  /// The caption body text shared by notice and status cards. Defaults to the
  /// hierarchical secondary style used by notices; status cards pass a `Color`
  /// so a failed phase can render its detail in the warning tint.
  func studioCardDetail<S: ShapeStyle>(
    tint: S = HierarchicalShapeStyle.secondary
  ) -> some View {
    font(.caption)
      .foregroundStyle(tint)
      .fixedSize(horizontal: false, vertical: true)
  }
}

/// A tinted advisory card: icon badge, title, detail, and a trailing action
/// slot. The default tint is the warning color used by every current notice.
struct NoticeCard<Trailing: View>: View {
  let systemImage: String
  var tint: Color = StudioDesign.warning
  let title: String
  let detail: String
  @ViewBuilder var trailing: () -> Trailing

  var body: some View {
    HStack(spacing: 14) {
      IconBadge(systemImage: systemImage, tint: tint)

      VStack(alignment: .leading, spacing: 3) {
        Text(title).studioCardTitle()
        Text(detail).studioCardDetail()
      }

      Spacer(minLength: 12)

      trailing()
    }
    .padding(15)
    .background(
      tint.opacity(0.07),
      in: RoundedRectangle(
        cornerRadius: StudioDesign.compactCornerRadius,
        style: .continuous
      )
    )
    .overlay {
      RoundedRectangle(
        cornerRadius: StudioDesign.compactCornerRadius,
        style: .continuous
      )
      .strokeBorder(tint.opacity(0.20))
    }
  }
}

extension NoticeCard where Trailing == EmptyView {
  init(
    systemImage: String,
    tint: Color = StudioDesign.warning,
    title: String,
    detail: String
  ) {
    self.init(
      systemImage: systemImage,
      tint: tint,
      title: title,
      detail: detail
    ) { EmptyView() }
  }
}

/// The presentation contract a dictation phase supplies to `StatusCard`.
protocol DictationPhasePresenting {
  var displayTitle: String { get }
  var systemImage: String { get }
  var color: Color { get }
  var isActive: Bool { get }
}

/// The live-status card shared by the plain and AI dictation views: phase badge,
/// title with optional `→ target`, detail line, a trailing row action slot, and
/// an optional footer below the row (used for the dictation test field).
struct StatusCard<Phase: DictationPhasePresenting, RowTrailing: View, Footer: View>: View {
  let phase: Phase
  let target: String?
  let detail: String
  let detailIsWarning: Bool
  @ViewBuilder var rowTrailing: () -> RowTrailing
  @ViewBuilder var footer: () -> Footer

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .top, spacing: 14) {
        IconBadge(
          systemImage: phase.systemImage,
          tint: phase.color,
          weight: .semibold
        )

        VStack(alignment: .leading, spacing: 5) {
          HStack(spacing: 8) {
            Text(phase.displayTitle).studioCardTitle()
            if let target {
              Text("→ \(target)")
                .font(.caption)
                .foregroundStyle(.secondary)
            }
          }

          Text(detail)
            .studioCardDetail(
              tint: detailIsWarning
                ? StudioDesign.warning : Color.secondary
            )
            .textSelection(.enabled)
        }

        Spacer(minLength: 12)

        rowTrailing()
      }

      footer()
    }
    .padding(15)
    .studioCard(highlighted: phase.isActive)
  }
}

extension StatusCard where Footer == EmptyView {
  init(
    phase: Phase,
    target: String?,
    detail: String,
    detailIsWarning: Bool,
    @ViewBuilder rowTrailing: @escaping () -> RowTrailing
  ) {
    self.init(
      phase: phase,
      target: target,
      detail: detail,
      detailIsWarning: detailIsWarning,
      rowTrailing: rowTrailing
    ) { EmptyView() }
  }
}

struct StatusPill: View {
  @Environment(\.colorSchemeContrast) private var colorSchemeContrast
  @Environment(\.demoIncreasedContrast) private var demoIncreasedContrast

  let title: String
  let systemImage: String
  let color: Color

  var body: some View {
    Label(title, systemImage: systemImage)
      .font(
        .system(
          .caption,
          design: .default,
          weight: .semibold
        )
      )
      .foregroundStyle(color)
      .padding(.horizontal, 11)
      .padding(.vertical, 6)
      .background(
        color.opacity(usesIncreasedContrast ? 0.24 : 0.12),
        in: Capsule()
      )
      .overlay {
        Capsule()
          .strokeBorder(
            color.opacity(usesIncreasedContrast ? 0.75 : 0.22),
            lineWidth: usesIncreasedContrast ? 2 : 1
          )
      }
  }

  private var usesIncreasedContrast: Bool {
    colorSchemeContrast == .increased || demoIncreasedContrast
  }
}
