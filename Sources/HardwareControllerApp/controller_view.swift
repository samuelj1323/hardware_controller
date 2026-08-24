import AppKit
import HardwareControllerCore
import HardwareControllerMac
import SwiftUI

/// The Controller destination: one status line, a single setup card when
/// something needs attention, the live device stage, dictation status, and
/// the binding editor.
struct ControllerView: View {
  let model: AppModel
  let manageProfiles: () -> Void

  var body: some View {
    ZStack {
      Color(nsColor: .windowBackgroundColor)
        .ignoresSafeArea()

      ScrollView {
        VStack(spacing: 18) {
          statusLine

          if let notice = model.recoveryNotice ?? model.lastError {
            NoticeBanner(
              message: notice,
              dismiss: model.clearNotice
            )
          }

          SetupNoticeCard(model: model)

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

          if model.hasLocalDictationAction || model.hasLocalAIAction
            || model.transcriptionSnapshot.phase != .idle
            || model.localAIDictationSnapshot.phase != .idle
          {
            DictationStatusView(model: model)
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

  /// One quiet line answering "is it working": state pill plus dispatch
  /// latency. Replaces the former header block and footer.
  private var statusLine: some View {
    HStack(spacing: 12) {
      StatusPill(
        title: headerStatus.title,
        systemImage: headerStatus.systemImage,
        color: headerStatus.color
      )

      Spacer()

      if let latency = model.latencyText {
        Label("\(latency) input dispatch", systemImage: "bolt.fill")
          .font(.system(.caption2, weight: .medium))
          .foregroundStyle(.tertiary)
      }
    }
  }

  /// The single data-driven status, in strict precedence order.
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
}

/// Every blocking or advisory condition as rows of one card, so broken
/// states read as a checklist instead of a stack of tinted slabs.
private struct SetupNoticeCard: View {
  let model: AppModel

  /// One advisory condition plus the action that resolves it.
  private struct Row: Identifiable {
    enum Action {
      case none
      case retryHardware
      case showInstaller
      case openAccessibility
      case requestPermission(
        status: PermissionStatus,
        request: () -> Void,
        openSettings: () -> Void
      )
    }

    let id: String
    let systemImage: String
    let tint: Color
    let title: String
    let detail: String
    var action: Action = .none
  }

  var body: some View {
    if !rows.isEmpty {
      VStack(spacing: 0) {
        ForEach(Array(rows.enumerated()), id: \.element.id) {
          index, row in
          if index > 0 {
            Divider().padding(.horizontal, 16)
          }
          rowView(row)
        }
      }
      .padding(.vertical, 6)
      .studioCard()
    }
  }

  private var rows: [Row] {
    var resolved: [Row] = []
    if let message = model.hardwareInputMessage {
      resolved.append(
        Row(
          id: "hardware", systemImage: "cable.connector.slash",
          tint: .secondary, title: "Controller unavailable", detail: message,
          action: .retryHardware
        )
      )
    }
    if model.requiresInstallation {
      resolved.append(
        Row(
          id: "install", systemImage: "arrow.down.app.fill",
          tint: .secondary, title: "Install before using",
          detail:
            "Drag Hardware Controller to Applications, quit this copy, eject the disk image, and reopen the installed app.",
          action: .showInstaller
        )
      )
    }
    if !model.accessibilityTrusted && !model.requiresInstallation {
      resolved.append(
        Row(
          id: "accessibility", systemImage: "hand.raised.fill",
          tint: StudioDesign.warning, title: "Allow focused-app control",
          detail:
            "Accessibility lets Hardware Controller insert local text and send your chosen shortcuts. It never monitors your keystrokes.",
          action: .openAccessibility
        )
      )
    }
    if model.hasDictationAction
      && model.microphonePermission != .authorized
      && !model.requiresInstallation
    {
      resolved.append(
        Row(
          id: "microphone", systemImage: "mic.fill",
          tint: StudioDesign.warning, title: "Allow microphone access",
          detail:
            "The microphone is used only while a Local Dictation control is active.",
          action: .requestPermission(
            status: model.microphonePermission,
            request: model.requestMicrophone,
            openSettings: model.openMicrophoneSettings
          )
        )
      )
    }
    if model.hasDictationAction
      && LegacySpeechPermission.isRequired
      && model.speechRecognitionPermission != .authorized
      && !model.requiresInstallation
    {
      resolved.append(
        Row(
          id: "speech", systemImage: "waveform",
          tint: StudioDesign.warning, title: "Allow speech recognition",
          detail:
            "macOS 15–25 requires Speech Recognition access for Apple's on-device recognizer.",
          action: .requestPermission(
            status: model.speechRecognitionPermission,
            request: model.requestSpeechRecognition,
            openSettings: model.openSpeechRecognitionSettings
          )
        )
      )
    }
    if model.actionDispatchFailed {
      resolved.append(
        Row(
          id: "dispatch", systemImage: "keyboard.badge.exclamationmark",
          tint: StudioDesign.warning, title: "Action could not start",
          detail:
            "The physical press was received, but the configured action could not be dispatched. Check the items above and try again."
        )
      )
    }
    if model.hasLegacyDictationShortcut {
      resolved.append(
        Row(
          id: "legacy-shortcut", systemImage: "arrow.triangle.2.circlepath",
          tint: StudioDesign.warning,
          title: "Switch this control to Local Dictation",
          detail:
            "A Control–Option keyboard shortcut is still selected. That asks macOS to handle the key command; change the control's Action below to Local Dictation."
        )
      )
    }
    return resolved
  }

  @ViewBuilder
  private func rowView(_ row: Row) -> some View {
    HStack(spacing: 12) {
      Image(systemName: row.systemImage)
        .font(.system(size: 15, weight: .medium))
        .foregroundStyle(row.tint)
        .frame(width: 24)

      VStack(alignment: .leading, spacing: 2) {
        Text(row.title).studioCardTitle()
        Text(row.detail)
          .studioCardDetail()
      }

      Spacer(minLength: 12)

      actionView(row.action)
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 10)
  }

  @ViewBuilder
  private func actionView(_ action: Row.Action) -> some View {
    switch action {
    case .none:
      EmptyView()
    case .retryHardware:
      Button("Retry", action: model.retryHardwareInput)
        .buttonStyle(.borderedProminent)
    case .showInstaller:
      Button("Show Installer", action: model.revealInstaller)
        .buttonStyle(.borderedProminent)
    case .openAccessibility:
      Button("Open Settings") {
        model.requestAccessibility()
        model.openAccessibilitySettings()
      }
      .buttonStyle(.borderedProminent)
    case .requestPermission(let status, let request, let openSettings):
      PermissionActionButton(
        status: status,
        request: request,
        openSettings: openSettings
      )
    }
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
/// and speech-recognition setup rows.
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

/// The single dictation surface: whichever session is live takes the card;
/// while idle it shows one ready line. The test field lives in the footer so
/// Local Dictation can target this app directly.
private struct DictationStatusView: View {
  let model: AppModel
  @State private var dictationSample = ""

  var body: some View {
    if isAISessionLive {
      aiCard
    } else if isPlainSessionLive {
      plainCard
    } else {
      idleCard
    }
  }

  private var isPlainSessionLive: Bool {
    model.transcriptionSnapshot.phase != .idle
  }

  private var isAISessionLive: Bool {
    model.localAIDictationSnapshot.phase != .idle
  }

  private var idleDetail: String {
    switch model.selectedLocalAIReadiness.state {
    case .checking:
      "Checking the selected local provider…"
    case .unavailable(let detail):
      detail
    case .modelMissing(let name):
      "Install \(name) in Ollama or choose another provider in Settings."
    case .modelDigestChanged:
      "The selected Ollama model changed. Approve it again in Settings."
    case .ready:
      model.hasLocalAIAction
        ? "Ready. Hold an assigned control and speak; refinement runs locally."
        : "Hold an assigned control and speak into any focused field."
    }
  }

  /// Shared idle presentation so one quiet line covers both dictation kinds.
  private var idleCard: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 14) {
        Image(systemName: "waveform.badge.checkmark")
          .font(.system(size: 22, weight: .medium))
          .foregroundStyle(StudioDesign.accent)
          .frame(width: 42, height: 42)
          .background(
            StudioDesign.accent.opacity(0.12),
            in: RoundedRectangle(cornerRadius: 11)
          )

        VStack(alignment: .leading, spacing: 3) {
          Text(dictationIdleTitle).studioCardTitle()
          Text(idleDetail).studioCardDetail()
        }

        Spacer(minLength: 12)
      }

      if model.hasLocalDictationAction {
        testField
      }
    }
    .padding(15)
    .studioCard()
  }

  private var dictationIdleTitle: String {
    switch (
      model.hasLocalDictationAction, model.hasLocalAIAction
    ) {
    case (true, true):
      "Dictation ready"
    case (true, false):
      "Local Dictation ready"
    case (false, true):
      "Local AI Dictation ready"
    case (false, false):
      "Dictation"
    }
  }

  @ViewBuilder
  private var plainCard: some View {
    let snapshot = model.transcriptionSnapshot
    StatusCard(
      phase: snapshot.phase,
      target: snapshot.targetApplicationName,
      detail: plainDetail(snapshot),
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
      // inserts here naturally; once a transcript completes it settles
      // into a read-only display until tapped.
      if snapshot.phase == .completed, !dictationSample.isEmpty {
        Text(dictationSample)
          .font(.body)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 8)
          .padding(.vertical, 6)
          .background(
            .quaternary.opacity(0.4),
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
          )
          .textSelection(.enabled)
          .accessibilityLabel("Dictation test result")
          .onTapGesture { dictationSample = "" }
      } else {
        testField
      }
    }
  }

  @ViewBuilder
  private var aiCard: some View {
    let snapshot = model.localAIDictationSnapshot
    StatusCard(
      phase: snapshot.phase,
      target: snapshot.targetApplicationName,
      detail: aiDetail(snapshot),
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

  @ViewBuilder
  private var testField: some View {
    TextField(
      "Focus here, then hold the Local Dictation control while you speak",
      text: $dictationSample
    )
    .textFieldStyle(.roundedBorder)
    .accessibilityLabel("Dictation test field")
  }

  private func plainDetail(_ snapshot: TranscriptionSnapshot) -> String {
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
      return ""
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

  private func aiDetail(_ snapshot: LocalAIDictationSnapshot) -> String {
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
      return ""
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
