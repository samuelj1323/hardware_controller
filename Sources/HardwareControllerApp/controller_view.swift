import AppKit
import HardwareControllerCore
import HardwareControllerMac
import SwiftUI

struct ControllerView: View {
  let model: AppModel
  let manageProfiles: () -> Void

  var body: some View {
    ZStack {
      Color(nsColor: .windowBackgroundColor)
        .ignoresSafeArea()

      ScrollView {
        VStack(spacing: 18) {
          header

          if let notice = model.recoveryNotice ?? model.lastError {
            NoticeBanner(
              message: notice,
              dismiss: model.clearNotice
            )
          }

          if let message = model.hardwareInputMessage {
            NoticeCard(
              systemImage: "cable.connector.slash",
              title: "Controller unavailable",
              detail: message
            ) {
              Button("Retry", action: model.retryHardwareInput)
                .buttonStyle(.borderedProminent)
            }
          }

          if model.requiresInstallation {
            NoticeCard(
              systemImage: "arrow.down.app.fill",
              title: "Install before using",
              detail:
                "This copy is running from a disk image. Drag Hardware Controller to Applications, quit this copy, eject the disk image, and reopen the installed app."
            ) {
              Button("Show Installer", action: model.revealInstaller)
                .buttonStyle(.borderedProminent)
            }
          }

          if !model.accessibilityTrusted && !model.requiresInstallation {
            NoticeCard(
              systemImage: "hand.raised.fill",
              title: "Allow focused-app control",
              detail:
                "Accessibility lets Hardware Controller insert local text and send your chosen shortcuts. Only the optional Local AI nearby-text setting reads a bounded window from the selected nonsecure field. The app never monitors your keystrokes."
            ) {
              Button("Open Settings") {
                model.requestAccessibility()
                model.openAccessibilitySettings()
              }
              .buttonStyle(.borderedProminent)
            }
          }

          if model.hasDictationAction
            && model.microphonePermission != .authorized
            && !model.requiresInstallation
          {
            NoticeCard(
              systemImage: "mic.fill",
              title: "Allow microphone access",
              detail:
                "Hardware Controller needs the microphone only while a Local Dictation control is active."
            ) {
              PermissionActionButton(
                status: model.microphonePermission,
                request: model.requestMicrophone,
                openSettings: model.openMicrophoneSettings
              )
            }
          }

          if model.hasDictationAction
            && LegacySpeechPermission.isRequired
            && model.speechRecognitionPermission != .authorized
            && !model.requiresInstallation
          {
            NoticeCard(
              systemImage: "waveform",
              title: "Allow speech recognition",
              detail:
                "macOS 15–25 requires Speech Recognition access for Apple's on-device recognizer."
            ) {
              PermissionActionButton(
                status: model.speechRecognitionPermission,
                request: model.requestSpeechRecognition,
                openSettings: model.openSpeechRecognitionSettings
              )
            }
          }

          if model.actionDispatchFailed {
            NoticeCard(
              systemImage: "keyboard.badge.exclamationmark",
              title: "Action could not start",
              detail:
                "The physical press was received, but the configured action could not be dispatched. Check the permission cards and try again."
            )
          }

          if model.connectedDevices.isEmpty {
            ControlStageView(
              model: model,
              device: nil,
              descriptor: model.defaultDeviceDescriptor
            )
          } else {
            ForEach(model.connectedDevices, id: \.id) { device in
              ControlStageView(
                model: model,
                device: device,
                descriptor: device.model
              )
            }
          }

          if model.hasLocalDictationAction
            || model.transcriptionSnapshot.phase != .idle
          {
            TranscriptionStatusView(model: model)
          }

          if model.hasLocalAIAction
            || model.localAIDictationSnapshot.phase != .idle
          {
            LocalAITranscriptionStatusView(model: model)
          }

          if model.hasLegacyDictationShortcut {
            NoticeCard(
              systemImage: "arrow.triangle.2.circlepath",
              title: "Switch this control to Local Dictation",
              detail:
                "A Control–Option keyboard shortcut is still selected. That asks macOS to handle the key command; it does not use Hardware Controller's local transcription. Change the control's Action below to Local Dictation."
            )
          }

          ForEach(
            model.supportedDeviceDescriptors,
            id: \.modelID
          ) { descriptor in
            if let configuration = model.activeProfile.configuration(
              matching: DeviceMatchRule(modelID: descriptor.modelID)
            ) {
              DeviceBindingEditor(
                model: model,
                descriptor: descriptor,
                profileID: model.activeProfile.id,
                configurationID: configuration.id
              )
            } else {
              UnconfiguredDeviceCard(
                deviceName: descriptor.name,
                manageProfiles: manageProfiles
              )
            }
          }

          footer
        }
        .padding(26)
        .frame(maxWidth: 980)
        .frame(maxWidth: .infinity)
      }
      .scrollIndicators(.hidden)
    }
    .frame(minWidth: 820, minHeight: 660)
    .tint(StudioDesign.accent)
  }

  private var header: some View {
    HStack(spacing: 14) {
      Text("Hardware Controller")
        .font(.system(.title2, design: .default, weight: .semibold))

      Spacer()

      Picker(
        "Active Profile",
        selection: Binding(
          get: { model.envelope.activeProfileID },
          set: { model.activateProfile(id: $0) }
        )
      ) {
        ForEach(model.profiles) { profile in
          Text(profile.name).tag(profile.id)
        }
      }
      .pickerStyle(.menu)
      .fixedSize()

      Button("Manage") {
        manageProfiles()
      }
      .buttonStyle(.borderless)
      .help("Manage Profiles")

      StatusPill(
        title: headerStatus.title,
        systemImage: headerStatus.systemImage,
        color: headerStatus.color
      )
    }
  }

  /// The single data-driven header status, in strict precedence order.
  private var headerStatus: (title: String, systemImage: String, color: Color) {
    if model.isDemoMode {
      ("Demo input", "sparkles", StudioDesign.activeBlue)
    } else if model.requiresInstallation {
      (
        "Install required", "externaldrive.badge.exclamationmark",
        StudioDesign.warning
      )
    } else if model.hardwareInputFailure != nil {
      (
        "Controller unavailable", "exclamationmark.triangle.fill",
        StudioDesign.warning
      )
    } else if model.actionDispatchFailed {
      ("Action failed", "exclamationmark.triangle.fill", StudioDesign.warning)
    } else if model.isConnected && model.hasBlockedConfiguredAction {
      ("Action blocked", "hand.raised.fill", StudioDesign.warning)
    } else if model.isConnected {
      ("Ready", "checkmark.circle.fill", StudioDesign.accent)
    } else {
      ("Controller disconnected", "cable.connector.slash", Color.secondary)
    }
  }

  private var footer: some View {
    HStack {
      Label("Local only", systemImage: "lock.fill")

      Spacer()

      if let latency = model.latencyText {
        Label(
          "\(latency) input dispatch",
          systemImage: "bolt.fill"
        )
      }
    }
    .font(
      .system(
        .caption2,
        design: .default,
        weight: .medium
      )
    )
    .foregroundStyle(.tertiary)
    .padding(.horizontal, 4)
  }
}

/// Explains the safe inert fallback for an unconfigured active Device.
private struct UnconfiguredDeviceCard: View {
  let deviceName: String
  let manageProfiles: () -> Void

  var body: some View {
    HStack(spacing: 14) {
      Image(systemName: "slider.horizontal.3")
        .font(.title2)
        .foregroundStyle(.secondary)

      VStack(alignment: .leading, spacing: 3) {
        Text("\(deviceName) is not configured")
          .font(.headline)
        Text(
          "Its controls remain inactive until this Profile has a Device setup."
        )
        .font(.caption)
        .foregroundStyle(.secondary)
      }

      Spacer()

      Button("Add Device Setup") {
        manageProfiles()
      }
    }
    .padding(16)
    .studioCard()
  }
}

struct NoticeBanner: View {
  let message: String
  let dismiss: () -> Void

  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: "exclamationmark.triangle.fill")
        .foregroundStyle(StudioDesign.warning)
      Text(message)
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
      Button("Dismiss", action: dismiss)
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
    }
    .padding(13)
    .background(
      StudioDesign.warning.opacity(0.10),
      in: RoundedRectangle(
        cornerRadius: StudioDesign.compactCornerRadius,
        style: .continuous
      )
    )
  }
}

/// The status-dependent Allow / Open Settings button shared by the microphone
/// and speech-recognition permission notices.
private struct PermissionActionButton: View {
  let status: PermissionStatus
  let request: () -> Void
  let openSettings: () -> Void

  var body: some View {
    Button(status == .notDetermined ? "Allow" : "Open Settings") {
      if status == .notDetermined {
        request()
      } else {
        openSettings()
      }
    }
    .buttonStyle(.borderedProminent)
  }
}

private struct TranscriptionStatusView: View {
  let model: AppModel
  @State private var dictationSample = ""

  private var snapshot: TranscriptionSnapshot {
    model.transcriptionSnapshot
  }

  var body: some View {
    StatusCard(
      phase: snapshot.phase,
      target: snapshot.phase != .idle
        ? snapshot.targetApplicationName : nil,
      detail: statusDetail,
      detailIsWarning: snapshot.phase == .failed
    ) {
      if snapshot.hasRecoverableTranscript {
        Button("Copy Text") {
          model.copyRecoverableTranscript()
        }
        .buttonStyle(.bordered)
      }
    } footer: {
      // The focusable target lives with the live status so dictation
      // inserts here naturally; the app otherwise inserts into whatever
      // external field holds focus. Once a transcript completes it settles
      // into a read-only display; tapping it returns to an editable field.
      if model.hasLocalDictationAction {
        if snapshot.phase == .completed, !dictationSample.isEmpty {
          Text(dictationSample)
            .font(.body)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
              .quaternary.opacity(0.4),
              in: RoundedRectangle(
                cornerRadius: 6,
                style: .continuous
              )
            )
            .textSelection(.enabled)
            .accessibilityLabel("Dictation test result")
            .onTapGesture { dictationSample = "" }
        } else {
          TextField(
            "Focus here, then hold the Local Dictation control while you speak",
            text: $dictationSample
          )
          .textFieldStyle(.roundedBorder)
          .accessibilityLabel("Dictation test field")
        }
      }
    }
  }

  private var statusDetail: String {
    if let failure = snapshot.failure {
      return snapshot.hasRecoverableTranscript
        ? "\(failure.recoveryMessage) Recognized text remains available to copy."
        : failure.recoveryMessage
    }
    if !snapshot.volatileText.isEmpty {
      return snapshot.volatileText
    }
    if !snapshot.finalText.isEmpty {
      return snapshot.finalText
    }
    switch snapshot.phase {
    case .idle:
      return
        "Click a text field in another app, then hold the assigned control while you speak."
    case .preparing:
      return "Preparing the on-device speech model…"
    case .listening:
      return "Listening locally. Release the control when finished."
    case .finalizing:
      return "Finishing the transcript and inserting final text…"
    case .canceling:
      return "Canceling this transcription…"
    case .completed:
      return "The local transcript was inserted successfully."
    case .failed:
      return "Local transcription could not finish."
    }
  }
}

private struct LocalAITranscriptionStatusView: View {
  let model: AppModel

  private var snapshot: LocalAIDictationSnapshot {
    model.localAIDictationSnapshot
  }

  var body: some View {
    StatusCard(
      phase: snapshot.phase,
      target: snapshot.phase != .idle
        ? snapshot.targetApplicationName : nil,
      detail: statusDetail,
      detailIsWarning: snapshot.phase == .failed
    ) {
      if !snapshot.rawText.isEmpty {
        Button("Copy Raw") {
          model.copyLocalAITranscript(refined: false)
        }
        .buttonStyle(.bordered)
      }
      if !snapshot.refinedText.isEmpty {
        Button("Copy Refined") {
          model.copyLocalAITranscript(refined: true)
        }
        .buttonStyle(.bordered)
      }
    }
  }

  private var statusDetail: String {
    if let failure = snapshot.failure {
      return failure.recoveryMessage
    }
    if let fallback = snapshot.fallbackReason {
      return
        "The raw transcript was inserted because refinement was unavailable: \(fallback.recoveryMessage)"
    }
    if !snapshot.volatileText.isEmpty {
      return snapshot.volatileText
    }
    switch snapshot.phase {
    case .idle:
      return readinessDetail
    case .preparing:
      return "Preparing on-device speech and the selected local model…"
    case .listening:
      return "Listening locally. Release the control when finished."
    case .finalizing:
      return "Finishing the raw on-device transcript…"
    case .refining:
      return "Correcting and formatting the transcript locally…"
    case .validating:
      return "Checking that protected text and target constraints are intact…"
    case .delivering:
      return "Inserting one final result…"
    case .canceling:
      return "Canceling without inserting text…"
    case .completed:
      return "The locally refined transcript was inserted successfully."
    case .failed:
      return "Local AI Dictation could not finish."
    }
  }

  private var readinessDetail: String {
    switch model.selectedLocalAIReadiness.state {
    case .checking:
      "Checking the selected local provider…"
    case .ready:
      "Ready. The model warms while you speak."
    case .unavailable(let detail):
      detail
    case .modelMissing(let name):
      "Install \(name) in Ollama or choose another provider in Settings."
    case .modelDigestChanged:
      "The selected Ollama model changed. Approve it again in Settings."
    }
  }
}

extension TranscriptionPhase: DictationPhasePresenting {
  var displayTitle: String {
    switch self {
    case .idle:
      "Local Dictation ready"
    case .preparing:
      "Preparing"
    case .listening:
      "Listening"
    case .finalizing:
      "Finalizing"
    case .canceling:
      "Canceling"
    case .completed:
      "Transcription complete"
    case .failed:
      "Transcription needs attention"
    }
  }

  var systemImage: String {
    switch self {
    case .idle, .completed:
      "waveform.badge.checkmark"
    case .preparing:
      "ellipsis.circle.fill"
    case .listening:
      "waveform.circle.fill"
    case .finalizing:
      "text.badge.checkmark"
    case .canceling:
      "xmark.circle.fill"
    case .failed:
      "exclamationmark.triangle.fill"
    }
  }

  var color: Color {
    switch self {
    case .idle, .completed:
      StudioDesign.accent
    case .preparing, .listening, .finalizing:
      StudioDesign.activeBlue
    case .canceling, .failed:
      StudioDesign.warning
    }
  }

  var isActive: Bool {
    [.preparing, .listening, .finalizing, .canceling]
      .contains(self)
  }
}

extension TranscriptionFailure {
  var recoveryMessage: String {
    switch self {
    case .microphonePermissionDenied:
      "Allow Microphone access in System Settings."
    case .speechRecognitionPermissionDenied:
      "Allow Speech Recognition access in System Settings."
    case .localeUnsupported:
      "The current language is not supported by Apple's on-device recognizer."
    case .modelUnavailable:
      "The on-device speech model is not available. Check macOS language resources and try again."
    case .noFocusedTextField:
      "Select an editable text field before pressing the control."
    case .secureTextField:
      "For safety, transcription is never inserted into password fields."
    case .focusChanged:
      "The focused field changed, so insertion stopped safely."
    case .caretChanged:
      "The text cursor moved, so live insertion stopped safely."
    case .audioUnavailable(let message):
      "Microphone audio is unavailable: \(message)"
    case .recognitionFailed(let message):
      "On-device recognition failed: \(message)"
    case .insertionFailed:
      "The transcript could not be inserted into the selected field."
    }
  }
}

extension LocalAIDictationPhase: DictationPhasePresenting {
  var displayTitle: String {
    switch self {
    case .idle:
      "Local AI Dictation ready"
    case .preparing:
      "Preparing"
    case .listening:
      "Listening"
    case .finalizing:
      "Transcribing"
    case .refining:
      "Refining locally"
    case .validating:
      "Checking result"
    case .delivering:
      "Inserting"
    case .canceling:
      "Canceling"
    case .completed:
      "Local AI Dictation complete"
    case .failed:
      "Local AI Dictation needs attention"
    }
  }

  var systemImage: String {
    switch self {
    case .idle, .completed:
      "waveform.badge.checkmark"
    case .preparing:
      "ellipsis.circle.fill"
    case .listening:
      "waveform.circle.fill"
    case .finalizing:
      "text.badge.checkmark"
    case .refining, .validating:
      "sparkles"
    case .delivering:
      "text.cursor"
    case .canceling:
      "xmark.circle.fill"
    case .failed:
      "exclamationmark.triangle.fill"
    }
  }

  var color: Color {
    switch self {
    case .idle, .completed:
      StudioDesign.accent
    case .preparing, .listening, .finalizing, .refining,
      .validating, .delivering:
      StudioDesign.activeBlue
    case .canceling, .failed:
      StudioDesign.warning
    }
  }

  var isActive: Bool {
    ![.idle, .completed, .failed].contains(self)
  }
}

extension LocalAIDictationFailure {
  fileprivate var recoveryMessage: String {
    switch self {
    case .transcription(let failure):
      failure.recoveryMessage
    case .refinement(let failure):
      "Local refinement failed: \(failure.recoveryMessage)"
    case .delivery(let failure):
      failure.recoveryMessage
    }
  }
}

extension LocalAIRefinementFailure {
  fileprivate var recoveryMessage: String {
    switch self {
    case .providerUnavailable(let detail):
      detail
    case .modelMissing(let name):
      "The selected model \(name) is not installed."
    case .modelDigestChanged:
      "The selected Ollama model changed and must be approved again."
    case .timedOut:
      "The selected model exceeded the three-second refinement limit."
    case .invalidResponse(let detail):
      detail
    case .requestTooLarge:
      "The transcript or context exceeded the local request limit."
    case .generationFailed(let detail):
      detail
    }
  }
}
