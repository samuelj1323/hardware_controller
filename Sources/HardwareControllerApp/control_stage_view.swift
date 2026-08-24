import HardwareControllerCore
import HardwareControllerMac
import SwiftUI

/// The live Device stage: one card per connected Device with quiet,
/// monochrome control tiles. Color appears only to mark active and blocked
/// states; pressing communicates through depth and scale alone.
struct ControlStageView: View {
  @Environment(\.accessibilityReduceMotion)
  private var reduceMotion

  let model: AppModel
  let device: ConnectedDeviceSnapshot?
  let descriptor: DeviceModelDescriptor

  var body: some View {
    VStack(spacing: 14) {
      HStack {
        VStack(alignment: .leading, spacing: 2) {
          Text((device?.name ?? descriptor.name).uppercased())
            .font(.system(.caption, design: .rounded, weight: .bold))
            .tracking(1.1)
          Text(
            device != nil
              ? "Use a control to see its live state."
              : "Connect the USB controller. Your mappings are ready."
          )
          .font(.caption2)
          .foregroundStyle(.secondary)
        }

        Spacer()
      }
      .padding(.horizontal, 20)
      .padding(.top, 16)

      HStack(alignment: .bottom, spacing: 11) {
        ForEach(descriptor.controls, id: \.id) { control in
          controlView(control)
        }
      }
      .padding(.horizontal, 24)
      .padding(.bottom, 18)
    }
    .studioCard(highlighted: device?.activeControls.isEmpty == false)
  }

  private func controlView(
    _ control: ControlDescriptor
  ) -> some View {
    let controlID = control.id
    let pressed =
      device?.pressedControls.contains(controlID)
      == true
    let active =
      device?.activeControls.contains(controlID)
      == true
    let binding = model.binding(
      for: controlID,
      matching:
        device?.matchRule
        ?? DeviceMatchRule(modelID: descriptor.modelID)
    )
    let blocked =
      pressed && binding.action.kind != .noAction
      && !model.canExecute(binding.action.kind)

    return ControlTileView(
      title: control.name,
      actionTitle: binding.action.kind.displayTitle,
      systemImage: binding.action.kind.systemImage,
      pressed: pressed,
      active: active,
      blocked: blocked,
      connected: device != nil,
      width: control.visualWeight == .prominent ? 246 : 154,
      height: control.visualWeight == .prominent ? 138 : 118
    )
    .offset(y: pressed ? 6 : 0)
    .scaleEffect(pressed ? 0.97 : 1)
    .animation(
      reduceMotion
        ? nil
        : .spring(response: 0.16, dampingFraction: 0.78),
      value: pressed
    )
    .onLongPressGesture(
      minimumDuration: .infinity,
      maximumDistance: .infinity,
      pressing: { isPressing in
        model.simulate(
          controlID,
          phase: isPressing ? .pressed : .released
        )
      },
      perform: {}
    )
  }
}

private struct ControlTileView: View {
  let title: String
  let actionTitle: String
  let systemImage: String
  let pressed: Bool
  let active: Bool
  let blocked: Bool
  let connected: Bool
  let width: CGFloat
  let height: CGFloat

  private var borderStyle: AnyShapeStyle {
    if active {
      return AnyShapeStyle(StudioDesign.accent.opacity(0.9))
    }
    if blocked {
      return AnyShapeStyle(StudioDesign.warning.opacity(0.9))
    }
    if pressed {
      return AnyShapeStyle(StudioDesign.activeBlue.opacity(0.8))
    }
    return AnyShapeStyle(Color.primary.opacity(0.12))
  }

  private var actionTextStyle: AnyShapeStyle {
    if pressed && blocked {
      return AnyShapeStyle(StudioDesign.warning)
    }
    if pressed {
      return AnyShapeStyle(StudioDesign.activeBlue)
    }
    return AnyShapeStyle(Color.secondary)
  }

  var body: some View {
    VStack(spacing: 10) {
      Image(systemName: systemImage)
        .font(.system(size: 17, weight: .semibold))
        .foregroundStyle(iconStyle)
        .frame(width: 35, height: 35)

      VStack(spacing: 3) {
        Text(title.uppercased())
          .font(.system(.caption2, design: .rounded, weight: .bold))
          .tracking(1.2)
          .foregroundStyle(.secondary)
        Text(pressed ? (blocked ? "PRESSED · BLOCKED" : "PRESSED") : actionTitle)
          .font(.system(.caption, weight: pressed ? .bold : .medium))
          .foregroundStyle(actionTextStyle)
          .lineLimit(2)
      }
    }
    .frame(width: width, height: height)
    .background {
      RoundedRectangle(cornerRadius: 23, style: .continuous)
        .fill(Color.primary.opacity(pressed ? 0.07 : 0.045))
    }
    .overlay {
      RoundedRectangle(cornerRadius: 23, style: .continuous)
        .strokeBorder(borderStyle, lineWidth: active || blocked ? 1.5 : 1)
    }
    .opacity(connected ? 1 : 0.55)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(title) control")
    .accessibilityValue(
      active
        ? "\(actionTitle), active"
        : blocked
          ? "\(actionTitle), pressed, blocked"
          : pressed
            ? "\(actionTitle), pressed"
            : actionTitle
    )
  }

  private var iconStyle: AnyShapeStyle {
    if active {
      return AnyShapeStyle(StudioDesign.accent)
    }
    if blocked {
      return AnyShapeStyle(StudioDesign.warning)
    }
    if pressed {
      return AnyShapeStyle(StudioDesign.activeBlue)
    }
    return connected ? AnyShapeStyle(Color.primary) : AnyShapeStyle(.tertiary)
  }
}
