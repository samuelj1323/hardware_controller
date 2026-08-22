import Foundation
import HardwareControllerCore
import HardwareControllerMac
import SwiftUI

struct ControlEditorView: View {
  let model: AppModel
  let control: ControlDescriptor
  let position: String
  var highlighted = false
  var profileID: UUID? = nil
  var configurationID: UUID? = nil

  /// Keeps each row compact by default; fallback and dictation-shortcut fields
  /// live behind this disclosure since they are rarely changed.
  @State private var showsAdvanced = false

  private var controlID: ControlID {
    control.id
  }

  private var binding: HardwareControllerCore.Binding {
    if let profileID, let configurationID {
      return model.binding(
        for: controlID,
        profileID: profileID,
        configurationID: configurationID
      )
    }
    return model.binding(for: controlID)
  }

  private var allowsTesting: Bool {
    profileID == nil || profileID == model.activeProfile.id
  }

  private var resolvedConfigurationID: UUID? {
    configurationID
      ?? model.activeProfile.configuration(
        matching: DeviceMatchRule(
          modelID: model.defaultDeviceDescriptor.modelID
        )
      )?.id
  }

  private var keyboardFallbackFailure: KeyboardFallbackRegistrationFailure? {
    guard
      allowsTesting,
      let resolvedConfigurationID
    else {
      return nil
    }
    return model.keyboardFallbackFailure(
      for: controlID,
      configurationID: resolvedConfigurationID
    )
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 12) {
        Image(systemName: binding.action.kind.systemImage)
          .font(.system(size: 14, weight: .semibold))
          .foregroundStyle(
            highlighted ? StudioDesign.accent : .secondary
          )
          .frame(width: 30, height: 30)
          .background(
            (highlighted
              ? StudioDesign.accent
              : Color.secondary).opacity(0.10),
            in: RoundedRectangle(cornerRadius: 8)
          )

        VStack(alignment: .leading, spacing: 1) {
          Text(position)
            .font(
              .system(.caption2, design: .monospaced, weight: .bold)
            )
            .foregroundStyle(
              highlighted ? StudioDesign.accent : .secondary
            )
          Text(control.name)
            .font(
              .system(.subheadline, design: .default, weight: .semibold)
            )
        }
        .frame(width: 92, alignment: .leading)

        Picker(
          "Action",
          selection: Binding(
            get: { binding.action.kind },
            set: { setAction($0) }
          )
        ) {
          ForEach(ActionKind.allCases, id: \.self) { kind in
            Label(kind.displayTitle, systemImage: kind.systemImage)
              .tag(kind)
          }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .fixedSize()

        if binding.action.kind.ownsDictationSession {
          Picker(
            "Behavior",
            selection: Binding(
              get: { binding.interactionMode },
              set: { setInteractionMode($0) }
            )
          ) {
            Text("Hold").tag(InteractionMode.momentary)
            Text("Toggle").tag(InteractionMode.toggle)
          }
          .labelsHidden()
          .pickerStyle(.segmented)
          .fixedSize()
        } else if binding.action.kind == .keyboardShortcut,
          let shortcut = binding.action.shortcut
        {
          ShortcutRecorderButton(
            shortcut: shortcut,
            onChange: { setShortcut($0) }
          )

          Button {
            model.testBinding(controlID)
          } label: {
            Image(systemName: "play.fill")
          }
          .buttonStyle(.borderless)
          .help("Test this shortcut")
          .disabled(
            !allowsTesting || !model.canExecuteKeyboardShortcuts
          )
        }

        Spacer(minLength: 8)

        if binding.action.kind != .noAction {
          Button {
            withAnimation(.easeInOut(duration: 0.15)) {
              showsAdvanced.toggle()
            }
          } label: {
            Image(
              systemName: showsAdvanced ? "chevron.up" : "chevron.down"
            )
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(
              keyboardFallbackFailure == nil
                ? Color.secondary : StudioDesign.warning
            )
          }
          .buttonStyle(.borderless)
          .help("Advanced options")
        }
      }

      if showsAdvanced && binding.action.kind != .noAction {
        advancedSection
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
  }

  /// Rarely-changed fields: the dictation shortcut and the disconnect-safe
  /// keyboard fallback, shown only when the row is expanded.
  private var advancedSection: some View {
    VStack(alignment: .leading, spacing: 10) {
      if binding.action.kind.ownsDictationSession,
        let shortcut = binding.action.shortcut
      {
        advancedField("Dictation shortcut") {
          ShortcutRecorderButton(
            shortcut: shortcut,
            onChange: { setShortcut($0) }
          )
        }
      }

      advancedField("Keyboard fallback") {
        if let shortcut = binding.activationShortcut {
          HStack(spacing: 8) {
            ShortcutRecorderButton(
              shortcut: shortcut,
              onChange: { setActivationShortcut($0) }
            )

            Button("Clear") {
              setActivationShortcut(nil)
            }
            .buttonStyle(.borderless)
          }
        } else {
          Button("Use suggested ⌃⇧⌘D") {
            setActivationShortcut(.suggestedControlActivation)
          }
          .buttonStyle(.link)
        }

        Text(keyboardFallbackStatusText)
          .font(.caption2)
          .foregroundStyle(
            keyboardFallbackFailure == nil
              ? Color.secondary : StudioDesign.warning
          )
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .padding(.leading, 42)
  }

  private func advancedField<Content: View>(
    _ title: String,
    @ViewBuilder content: () -> Content
  ) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      fieldLabel(title)
      content()
    }
  }

  private func fieldLabel(_ title: String) -> some View {
    Text(title.uppercased())
      .font(
        .system(
          .caption2,
          design: .rounded,
          weight: .bold
        )
      )
      .tracking(0.8)
      .foregroundStyle(.tertiary)
  }

  /// Routes an Action edit to active or identified Profile state.
  private func setAction(_ kind: ActionKind) {
    if let profileID, let configurationID {
      model.setAction(
        kind,
        for: controlID,
        profileID: profileID,
        configurationID: configurationID
      )
    } else {
      model.setAction(kind, for: controlID)
    }
  }

  /// Routes a mode edit to active or identified Profile state.
  private func setInteractionMode(_ mode: InteractionMode) {
    if let profileID, let configurationID {
      model.setInteractionMode(
        mode,
        for: controlID,
        profileID: profileID,
        configurationID: configurationID
      )
    } else {
      model.setInteractionMode(mode, for: controlID)
    }
  }

  /// Routes a shortcut edit to active or identified Profile state.
  private func setShortcut(
    _ shortcut: HardwareControllerCore.KeyboardShortcut
  ) {
    if let profileID, let configurationID {
      model.setShortcut(
        shortcut,
        for: controlID,
        profileID: profileID,
        configurationID: configurationID
      )
    } else {
      model.setShortcut(shortcut, for: controlID)
    }
  }

  /// Routes a fallback edit to active or identified Profile state.
  private func setActivationShortcut(
    _ shortcut: HardwareControllerCore.KeyboardShortcut?
  ) {
    if let profileID, let configurationID {
      model.setActivationShortcut(
        shortcut,
        for: controlID,
        profileID: profileID,
        configurationID: configurationID
      )
    } else {
      model.setActivationShortcut(shortcut, for: controlID)
    }
  }

  /// Explains activation scope or the active registration failure.
  private var keyboardFallbackStatusText: String {
    if let keyboardFallbackFailure {
      return keyboardFallbackFailure.recoveryMessage
    }
    if !allowsTesting {
      return "Available when this Profile is active."
    }
    return "Triggers this Control even when its Device is disconnected."
  }
}

extension ActionKind {
  var displayTitle: String {
    switch self {
    case .noAction:
      "No Action"
    case .dictation:
      "Local Dictation"
    case .localAIDictation:
      "Local AI Dictation"
    case .keyboardShortcut:
      "Keyboard Shortcut"
    }
  }

  var systemImage: String {
    switch self {
    case .noAction:
      "minus"
    case .dictation:
      "waveform"
    case .localAIDictation:
      "wand.and.stars"
    case .keyboardShortcut:
      "command"
    }
  }
}
