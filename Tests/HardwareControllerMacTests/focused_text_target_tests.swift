import ApplicationServices
import CoreGraphics
import Testing

@testable import HardwareControllerMac

struct FocusedTextTargetTests {
  /// Routes standard web-content ancestry without application identity.
  @Test
  func webContentUsesForegroundBufferedDelivery() {
    let metadata = FocusedTextTargetMetadata(
      applicationBundleIdentifier: nil,
      role: kAXTextFieldRole as String,
      roleDescription: "text field",
      description: "Search",
      identifier: nil,
      contextLabels: [],
      contextRoles: ["AXWebArea"]
    )

    #expect(
      FocusedTextDeliveryPolicy.bufferedEventDestination(
        for: metadata
      ) == .focusedForeground
    )
  }

  /// Exercises semantic web-target capture against a real focused field.
  @Test(
    .enabled(
      if:
        ProcessInfo.processInfo.environment[
          "HC_RUN_WEB_TARGET_INTEGRATION"
        ] == "1"
    )
  )
  func focusedWebContentUsesForegroundBufferedDelivery()
    throws
  {
    let target =
      try AccessibilityFocusedTextTargeting().capture()
    guard
      case .bufferedEvent(_, .focusedForeground) =
        target.deliveryCapability
    else {
      Issue.record(
        "The focused target was not editable web content."
      )
      return
    }
  }

  @Test
  func nativeTerminalSearchFieldIsNotATerminalTarget() {
    let metadata = FocusedTextTargetMetadata(
      applicationBundleIdentifier: "com.apple.Terminal",
      role: kAXTextFieldRole as String,
      roleDescription: "text field",
      description: "Find",
      identifier: "search",
      contextLabels: ["Find"],
      contextRoles: []
    )

    #expect(
      !FocusedTextDeliveryPolicy.isTerminal(metadata)
    )
    #expect(
      FocusedTextDeliveryPolicy.bufferedEventDestination(
        for: metadata
      ) == nil
    )
  }

  /// A focused editor without settable Accessibility text falls back to
  /// pasteboard paste, the transport custom text engines (Zed) accept.
  @Test
  func nonSettableFieldFallsBackToPasteboardPaste() {
    #expect(
      FocusedTextDeliveryPolicy.pasteboardFallbackCapability()
        == .pasteboardPaste
    )
  }

  /// The allowlisted Electron editor routes to pasteboard paste because its
  /// Chromium build silently drops synthesized Unicode foreground events.
  @Test
  func electronEditorRoutesToPasteboardPaste() {
    let metadata = FocusedTextTargetMetadata(
      applicationBundleIdentifier: "notion.id",
      role: kAXTextAreaRole as String,
      roleDescription: "text area",
      description: nil,
      identifier: nil,
      contextLabels: [],
      contextRoles: ["AXWebArea"]
    )

    #expect(FocusedTextDeliveryPolicy.isElectronEditor(metadata))
  }

  /// Browser web content keeps its buffered foreground delivery so no
  /// currently working target changes behavior.
  @Test
  func browserWebContentIsNotAnElectronEditor() {
    let chromePageField = FocusedTextTargetMetadata(
      applicationBundleIdentifier: "com.google.Chrome",
      role: kAXTextAreaRole as String,
      roleDescription: "text area",
      description: nil,
      identifier: nil,
      contextLabels: [],
      contextRoles: ["AXWebArea"]
    )
    let unknownBundle = FocusedTextTargetMetadata(
      applicationBundleIdentifier: nil,
      role: kAXTextAreaRole as String,
      roleDescription: "text area",
      description: nil,
      identifier: nil,
      contextLabels: [],
      contextRoles: ["AXWebArea"]
    )

    #expect(
      !FocusedTextDeliveryPolicy.isElectronEditor(chromePageField)
    )
    #expect(
      !FocusedTextDeliveryPolicy.isElectronEditor(unknownBundle)
    )
    #expect(
      FocusedTextDeliveryPolicy.bufferedEventDestination(
        for: chromePageField
      ) == .focusedForeground
    )
  }

  /// Both buffered transports emit once at finalization; interactive
  /// Accessibility paths deliver incrementally.
  @Test
  func bufferedTransportsDeferUntilFinalization() {
    #expect(FocusedTextDeliveryCapability.pasteboardPaste.buffersUntilFinalization)
    #expect(
      FocusedTextDeliveryCapability.bufferedEvent(
        anchor: FocusedTextRange(location: 0, length: 0),
        destination: .focusedForeground
      ).buffersUntilFinalization
    )
    #expect(!FocusedTextDeliveryCapability.finalOnly.buffersUntilFinalization)
    #expect(
      !FocusedTextDeliveryCapability.liveComposition(
        anchor: FocusedTextRange(location: 0, length: 0)
      ).buffersUntilFinalization
    )
  }

  @Test
  func convertsAccessibilityBoundsToAppKitCoordinates() {
    let point = AccessibilityCaretGeometry.appKitPoint(
      bounds: CGRect(
        x: 120,
        y: 310,
        width: 2,
        height: 18
      ),
      mainScreenMaxY: 900
    )

    #expect(point == CGPoint(x: 122, y: 572))
  }
}

/// Exercises Electron accessibility activation around focused-element
/// resolution using a real system-wide element as a stand-in token.
@MainActor
struct FocusedElementActivationTests {
  private struct SendableElement: @unchecked Sendable {
    let element: AXUIElement
  }

  private let token = SendableElement(
    element: AXUIElementCreateSystemWide()
  )

  private func makeTargeting(
    resolver: @escaping @Sendable () -> AXUIElement?,
    activations: @escaping @Sendable (pid_t) -> Void = { _ in },
    pauses: @escaping @Sendable () -> Void = {}
  ) -> AccessibilityFocusedTextTargeting {
    AccessibilityFocusedTextTargeting(
      resolveFocusedElement: resolver,
      frontmostProcessIdentifier: { 4242 },
      requestAccessibilityActivation: activations,
      pauseBetweenActivationAttempts: { _ in pauses() }
    )
  }

  /// An immediately resolvable element never requests engine activation.
  @Test
  func resolvesWithoutRequestingActivation() {
    let state = ActivationProbeState()
    let targeting = makeTargeting(
      resolver: { [token] in token.element },
      activations: { _ in state.activationCount += 1 }
    )

    #expect(
      targeting.focusedElementWithActivationRequest() != nil
    )
    #expect(state.activationCount == 0)
  }

  /// A lazily built Chromium tree is requested once, then resolved while
  /// polling instead of failing the session with noFocusedTextField.
  @Test
  func activatesElectronEngineThenResolvesFocusedElement()
    async
  {
    let state = ActivationProbeState()
    let targeting = makeTargeting(
      resolver: { [token] in
        state.queryCount += 1
        return state.queryCount >= 3 ? token.element : nil
      },
      activations: { _ in state.activationCount += 1 }
    )

    let resolved = targeting.focusedElementWithActivationRequest()

    #expect(resolved != nil)
    #expect(state.activationCount == 1)
    #expect(state.queryCount == 3)
  }

  /// When no tree ever appears, activation is attempted exactly once and
  /// resolution gives up after a bounded number of polls.
  @Test
  func boundedRetriesStopAfterTheAttemptBudget() {
    let state = ActivationProbeState()
    let targeting = makeTargeting(
      resolver: { nil },
      activations: { _ in state.activationCount += 1 },
      pauses: { state.pauseCount += 1 }
    )

    #expect(
      targeting.focusedElementWithActivationRequest() == nil
    )
    #expect(state.activationCount == 1)
    #expect(
      state.pauseCount
        == AccessibilityFocusedTextTargeting.activationAttemptCount
    )
  }

  /// Without a frontmost process there is nothing to activate, so the probe
  /// fails fast without pausing.
  @Test
  func missingFrontmostProcessSkipsActivation() {
    let state = ActivationProbeState()
    let targeting = AccessibilityFocusedTextTargeting(
      resolveFocusedElement: { nil },
      frontmostProcessIdentifier: { nil },
      requestAccessibilityActivation: { _ in
        state.activationCount += 1
      },
      pauseBetweenActivationAttempts: { _ in
        state.pauseCount += 1
      }
    )

    #expect(
      targeting.focusedElementWithActivationRequest() == nil
    )
    #expect(state.activationCount == 0)
    #expect(state.pauseCount == 0)
  }
}

/// Thread-safe counters shared between injected test closures and assertions.
private final class ActivationProbeState: @unchecked Sendable {
  private let lock = NSLock()
  private var backing = (query: 0, activation: 0, pause: 0)

  var queryCount: Int {
    get { lock.withLock { backing.query } }
    set { lock.withLock { backing.query = newValue } }
  }

  var activationCount: Int {
    get { lock.withLock { backing.activation } }
    set { lock.withLock { backing.activation = newValue } }
  }

  var pauseCount: Int {
    get { lock.withLock { backing.pause } }
    set { lock.withLock { backing.pause = newValue } }
  }
}
