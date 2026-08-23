import AppKit
@preconcurrency import ApplicationServices
import Foundation
import HardwareControllerCore

public struct FocusedTextRange: Equatable, Sendable {
  public let location: Int
  public let length: Int

  public init(location: Int, length: Int) {
    self.location = location
    self.length = length
  }
}

public enum BufferedTextEventDestination:
  Equatable,
  Sendable
{
  /// Routes text directly to the captured application process.
  case capturedProcess

  /// Routes text through the current foreground input path.
  case focusedForeground
}

public enum FocusedTextDeliveryCapability:
  Equatable,
  Sendable
{
  case finalOnly
  case liveComposition(anchor: FocusedTextRange)
  case bufferedEvent(
    anchor: FocusedTextRange,
    destination: BufferedTextEventDestination
  )
  /// Delivers the finalized transcript by writing it to the pasteboard and
  /// synthesizing a paste. Reaches editors that expose no settable
  /// Accessibility text and ignore synthetic keystrokes, such as GPUI (Zed).
  case pasteboardPaste

  var showsInlineProvisionalText: Bool {
    if case .liveComposition = self {
      return true
    }
    return false
  }

  /// Buffered transports cannot revise already-sent text, so they accumulate
  /// all recognition and emit exactly once at finalization.
  var buffersUntilFinalization: Bool {
    switch self {
    case .bufferedEvent, .pasteboardPaste:
      true
    case .finalOnly, .liveComposition:
      false
    }
  }
}

struct FocusedTextTargetMetadata: Equatable, Sendable {
  let applicationBundleIdentifier: String?
  let role: String?
  let roleDescription: String?
  let description: String?
  let identifier: String?
  let contextLabels: [String]
  let contextRoles: [String]
}

private struct FocusedTextTargetContext {
  let labels: [String]
  let roles: [String]
}

enum FocusedTextDeliveryPolicy {
  private static let cursorBundleIdentifier =
    "com.todesktop.230313mzl4w4u92"
  // This raw role keeps web-content detection available before macOS 26.
  private static let webAreaRole = "AXWebArea"

  /// Electron editors physically verified to drop synthesized keycode-0
  /// Unicode foreground events while accepting real Command-V pastes. The
  /// list stays conservative and grows only with physical verification,
  /// matching the terminal allowlist precedent.
  private static let electronEditorBundleIdentifiers: Set<String> = [
    "notion.id"
  ]

  /// Identifies allowlisted Electron editors that must receive pasteboard
  /// paste instead of buffered foreground events.
  static func isElectronEditor(
    _ metadata: FocusedTextTargetMetadata
  ) -> Bool {
    guard
      let bundleIdentifier =
        metadata.applicationBundleIdentifier
    else {
      return false
    }
    return electronEditorBundleIdentifiers.contains(
      bundleIdentifier
    )
  }

  /// Resolves buffered event routing from semantic target evidence.
  static func bufferedEventDestination(
    for metadata: FocusedTextTargetMetadata
  ) -> BufferedTextEventDestination? {
    if isTerminal(metadata) {
      return .capturedProcess
    }
    if metadata.contextRoles.contains(webAreaRole) {
      return .focusedForeground
    }
    return nil
  }

  /// Delivery for a focused, non-secure editor that exposes no settable
  /// Accessibility text: Electron (Notion), GPUI (Zed), and terminals outside
  /// the validated allowlist. Pasteboard paste is the one transport these
  /// custom text engines reliably accept, since it depends only on the app
  /// holding keyboard focus. This is a fallback only — it never displaces the
  /// Accessibility, web-area, or captured-process paths, so no currently
  /// working target changes.
  static func pasteboardFallbackCapability()
    -> FocusedTextDeliveryCapability
  {
    .pasteboardPaste
  }

  /// Identifies the physically validated terminal compatibility targets.
  static func isTerminal(
    _ metadata: FocusedTextTargetMetadata
  ) -> Bool {
    guard
      [
        kAXTextAreaRole as String,
        kAXTextFieldRole as String,
      ].contains(metadata.role)
    else {
      return false
    }

    guard
      let bundleIdentifier =
        metadata.applicationBundleIdentifier,
      bundleIdentifier == "com.apple.Terminal"
        || bundleIdentifier == cursorBundleIdentifier
    else {
      return false
    }

    let terminalEvidence = [
      metadata.roleDescription,
      metadata.description,
      metadata.identifier,
      metadata.contextLabels.joined(separator: " "),
    ]
    .compactMap { $0?.lowercased() }
    .joined(separator: " ")
    return ["terminal", "shell", "xterm"].contains {
      terminalEvidence.contains($0)
    }
  }
}

public final class FocusedTextTarget:
  @unchecked Sendable
{
  public let processIdentifier: pid_t
  public let applicationName: String
  public let applicationBundleIdentifier: String?
  public let role: String?
  public let supportsMultilineText: Bool
  public let selectedRange: FocusedTextRange?
  public let deliveryCapability: FocusedTextDeliveryCapability
  let element: AXUIElement

  init(
    element: AXUIElement,
    processIdentifier: pid_t,
    applicationName: String,
    applicationBundleIdentifier: String? = nil,
    role: String? = nil,
    supportsMultilineText: Bool = false,
    selectedRange: FocusedTextRange? = nil,
    deliveryCapability:
      FocusedTextDeliveryCapability = .finalOnly
  ) {
    self.element = element
    self.processIdentifier = processIdentifier
    self.applicationName = applicationName
    self.applicationBundleIdentifier = applicationBundleIdentifier
    self.role = role
    self.supportsMultilineText = supportsMultilineText
    self.selectedRange = selectedRange
    self.deliveryCapability = deliveryCapability
  }

  /// Keeps the same target lease while preventing provisional field mutation.
  /// Strips live composition so callers that deliver a single final payload do
  /// not stream provisional edits. Non-streaming transports (buffered events,
  /// pasteboard paste) are preserved, since they are the only way to reach
  /// their targets and already emit exactly once.
  func finalOnlyCopy() -> FocusedTextTarget {
    let capability: FocusedTextDeliveryCapability
    switch deliveryCapability {
    case .finalOnly, .liveComposition:
      capability = .finalOnly
    case .bufferedEvent, .pasteboardPaste:
      capability = deliveryCapability
    }
    return FocusedTextTarget(
      element: element,
      processIdentifier: processIdentifier,
      applicationName: applicationName,
      applicationBundleIdentifier: applicationBundleIdentifier,
      role: role,
      supportsMultilineText: supportsMultilineText,
      selectedRange: selectedRange,
      deliveryCapability: capability
    )
  }
}

public protocol FocusedTextTargeting: Sendable {
  func capture() throws -> FocusedTextTarget
  func isStillFocused(_ target: FocusedTextTarget) -> Bool
}

public struct AccessibilityFocusedTextTargeting:
  FocusedTextTargeting
{
  /// Chromium-based engines such as Notion build no Accessibility tree until a
  /// client requests one, so a bare query reports no focused element at all.
  private static let manualAccessibilityAttribute =
    "AXManualAccessibility"

  /// Bounds how long capture waits for a lazily built tree to materialize.
  /// Physical measurement showed Notion resolves within one attempt after
  /// activation, so the budget stays small on the session-start path.
  static let activationAttemptCount = 8
  private static let activationAttemptDelaySeconds: TimeInterval = 0.25

  private let resolveFocusedElement: @Sendable () -> AXUIElement?
  private let frontmostProcessIdentifier: @Sendable () -> pid_t?
  private let requestAccessibilityActivation: @Sendable (pid_t) -> Void
  private let pauseBetweenActivationAttempts: @Sendable (TimeInterval) -> Void

  public init() {
    resolveFocusedElement = { Self.firstFocusedElement() }
    frontmostProcessIdentifier = {
      NSWorkspace.shared.frontmostApplication?.processIdentifier
    }
    requestAccessibilityActivation = { processIdentifier in
      let applicationElement = AXUIElementCreateApplication(
        processIdentifier
      )
      AXUIElementSetAttributeValue(
        applicationElement,
        Self.manualAccessibilityAttribute as CFString,
        kCFBooleanTrue
      )
    }
    pauseBetweenActivationAttempts = { seconds in
      Thread.sleep(forTimeInterval: seconds)
    }
  }

  init(
    resolveFocusedElement: @escaping @Sendable () -> AXUIElement?,
    frontmostProcessIdentifier: @escaping @Sendable () -> pid_t?,
    requestAccessibilityActivation:
      @escaping @Sendable (pid_t) -> Void,
    pauseBetweenActivationAttempts:
      @escaping @Sendable (TimeInterval) -> Void
  ) {
    self.resolveFocusedElement = resolveFocusedElement
    self.frontmostProcessIdentifier = frontmostProcessIdentifier
    self.requestAccessibilityActivation =
      requestAccessibilityActivation
    self.pauseBetweenActivationAttempts =
      pauseBetweenActivationAttempts
  }

  public func capture() throws -> FocusedTextTarget {
    guard AccessibilityPermission.isTrusted else {
      throw TranscriptionFailure.noFocusedTextField
    }
    guard
      let element = focusedElementWithActivationRequest()
    else {
      throw TranscriptionFailure.noFocusedTextField
    }
    if attribute(
      kAXSubroleAttribute,
      from: element
    ) == kAXSecureTextFieldSubrole as String {
      throw TranscriptionFailure.secureTextField
    }

    var processIdentifier: pid_t = 0
    guard
      AXUIElementGetPid(
        element,
        &processIdentifier
      ) == .success
    else {
      throw TranscriptionFailure.noFocusedTextField
    }
    let application =
      NSRunningApplication(
        processIdentifier: processIdentifier
      )
    let applicationName =
      application?.localizedName
      ?? application?.bundleIdentifier
      ?? "Focused app"
    let context = context(from: element)
    let metadata = FocusedTextTargetMetadata(
      applicationBundleIdentifier:
        application?.bundleIdentifier,
      role: attribute(kAXRoleAttribute, from: element),
      roleDescription:
        attribute(kAXRoleDescriptionAttribute, from: element),
      description:
        attribute(kAXDescriptionAttribute, from: element),
      identifier:
        attribute(kAXIdentifierAttribute, from: element),
      contextLabels: context.labels,
      contextRoles: context.roles
    )
    let deliveryCapability: FocusedTextDeliveryCapability
    if FocusedTextDeliveryPolicy.isElectronEditor(metadata) {
      // Allowlisted Electron editors drop synthesized Unicode events, so
      // deliver the finalized transcript as a real Command-V paste.
      deliveryCapability =
        FocusedTextDeliveryPolicy.pasteboardFallbackCapability()
    } else if let destination =
      FocusedTextDeliveryPolicy.bufferedEventDestination(
        for: metadata
      )
    {
      guard
        let range = selectedTextRange(from: element),
        range.length == 0
      else {
        throw TranscriptionFailure.noFocusedTextField
      }
      deliveryCapability = .bufferedEvent(
        anchor: range,
        destination: destination
      )
    } else {
      var isSettable = DarwinBoolean(false)
      let selectedTextSettable =
        AXUIElementIsAttributeSettable(
          element,
          kAXSelectedTextAttribute as CFString,
          &isSettable
        ) == .success && isSettable.boolValue
      if selectedTextSettable {
        deliveryCapability =
          liveCompositionAnchor(from: element).map {
            FocusedTextDeliveryCapability
              .liveComposition(anchor: $0)
          } ?? .finalOnly
      } else {
        // The focused editor exposes no settable Accessibility text (Electron,
        // GPUI, non-allowlisted terminals). Fall back to pasteboard paste so
        // dictation still lands, instead of failing the session.
        deliveryCapability =
          FocusedTextDeliveryPolicy.pasteboardFallbackCapability()
      }
    }

    return FocusedTextTarget(
      element: element,
      processIdentifier: processIdentifier,
      applicationName: applicationName,
      applicationBundleIdentifier: metadata.applicationBundleIdentifier,
      role: metadata.role,
      supportsMultilineText:
        metadata.role == kAXTextAreaRole as String
        && (FocusedTextDeliveryPolicy.isElectronEditor(metadata)
          || FocusedTextDeliveryPolicy.bufferedEventDestination(
            for: metadata
          ) == nil),
      selectedRange: selectedTextRange(from: element),
      deliveryCapability: deliveryCapability
    )
  }

  public func isStillFocused(
    _ target: FocusedTextTarget
  ) -> Bool {
    guard let current = Self.firstFocusedElement() else {
      return false
    }
    var processIdentifier: pid_t = 0
    guard
      AXUIElementGetPid(
        current,
        &processIdentifier
      ) == .success,
      processIdentifier == target.processIdentifier
    else {
      return false
    }
    return CFEqual(current, target.element)
  }

  public func focusedCaretPoint() -> CGPoint? {
    guard let element = Self.firstFocusedElement() else {
      return nil
    }
    guard
      attribute(
        kAXSubroleAttribute,
        from: element
      ) != kAXSecureTextFieldSubrole as String,
      let range = selectedTextRange(from: element)
    else {
      return nil
    }

    var rangeValue = CFRange(
      location: range.location,
      length: range.length
    )
    guard
      let parameter = AXValueCreate(.cfRange, &rangeValue)
    else {
      return nil
    }
    var value: CFTypeRef?
    guard
      AXUIElementCopyParameterizedAttributeValue(
        element,
        kAXBoundsForRangeParameterizedAttribute as CFString,
        parameter,
        &value
      ) == .success,
      let value,
      CFGetTypeID(value) == AXValueGetTypeID()
    else {
      return nil
    }
    let boundsValue = unsafeDowncast(value, to: AXValue.self)
    guard AXValueGetType(boundsValue) == .cgRect else {
      return nil
    }
    var bounds = CGRect.zero
    guard
      AXValueGetValue(boundsValue, .cgRect, &bounds),
      !bounds.isNull,
      !bounds.isInfinite
    else {
      return nil
    }

    return AccessibilityCaretGeometry.appKitPoint(
      bounds: bounds,
      mainScreenMaxY:
        NSScreen.screens.first?.frame.maxY ?? 0
    )
  }

  /// Resolves the focused element, once asking Electron-style engines to
  /// build their tree when the plain query finds nothing.
  func focusedElementWithActivationRequest() -> AXUIElement? {
    if let element = resolveFocusedElement() {
      return element
    }
    guard let processIdentifier = frontmostProcessIdentifier() else {
      return nil
    }
    requestAccessibilityActivation(processIdentifier)
    for _ in 0..<Self.activationAttemptCount {
      pauseBetweenActivationAttempts(
        Self.activationAttemptDelaySeconds
      )
      if let element = resolveFocusedElement() {
        return element
      }
    }
    return nil
  }

  private static func firstFocusedElement() -> AXUIElement? {
    if let application =
      NSWorkspace.shared.frontmostApplication
    {
      let applicationElement = AXUIElementCreateApplication(
        application.processIdentifier
      )
      if let element = focusedElement(
        from: applicationElement
      ) {
        return element
      }
    }
    return focusedElement(
      from: AXUIElementCreateSystemWide()
    )
  }

  private static func focusedElement(
    from owner: AXUIElement
  ) -> AXUIElement? {
    var value: CFTypeRef?
    guard
      AXUIElementCopyAttributeValue(
        owner,
        kAXFocusedUIElementAttribute as CFString,
        &value
      ) == .success,
      let value,
      CFGetTypeID(value) == AXUIElementGetTypeID()
    else {
      return nil
    }
    return unsafeDowncast(value, to: AXUIElement.self)
  }

  private func attribute(
    _ name: String,
    from element: AXUIElement
  ) -> String? {
    var value: CFTypeRef?
    guard
      AXUIElementCopyAttributeValue(
        element,
        name as CFString,
        &value
      ) == .success
    else {
      return nil
    }
    return value as? String
  }

  /// Collects bounded semantic ancestry without reading target text.
  private func context(
    from element: AXUIElement
  ) -> FocusedTextTargetContext {
    var labels: [String] = []
    var roles: [String] = []
    var current: AXUIElement? = element
    for _ in 0..<32 {
      guard let owner = current else {
        break
      }
      if let role = attribute(
        kAXRoleAttribute,
        from: owner
      ) {
        roles.append(role)
      }
      for name in [
        kAXDescriptionAttribute,
        kAXRoleDescriptionAttribute,
        kAXTitleAttribute,
        kAXIdentifierAttribute,
      ] {
        if let label = attribute(name, from: owner),
          !label.isEmpty
        {
          labels.append(label)
        }
      }

      var value: CFTypeRef?
      guard
        AXUIElementCopyAttributeValue(
          owner,
          kAXParentAttribute as CFString,
          &value
        ) == .success,
        let value,
        CFGetTypeID(value) == AXUIElementGetTypeID()
      else {
        break
      }
      current = unsafeDowncast(value, to: AXUIElement.self)
    }
    return FocusedTextTargetContext(
      labels: labels,
      roles: roles
    )
  }

  private func liveCompositionAnchor(
    from element: AXUIElement
  ) -> FocusedTextRange? {
    var isSettable = DarwinBoolean(false)
    guard
      AXUIElementIsAttributeSettable(
        element,
        kAXSelectedTextRangeAttribute as CFString,
        &isSettable
      ) == .success,
      isSettable.boolValue
    else {
      return nil
    }

    guard let range = selectedTextRange(from: element) else {
      return nil
    }
    guard range.length == 0 else {
      return nil
    }
    return range
  }

  private func selectedTextRange(
    from element: AXUIElement
  ) -> FocusedTextRange? {
    var value: CFTypeRef?
    guard
      AXUIElementCopyAttributeValue(
        element,
        kAXSelectedTextRangeAttribute as CFString,
        &value
      ) == .success,
      let value,
      CFGetTypeID(value) == AXValueGetTypeID()
    else {
      return nil
    }
    let rangeValue = unsafeDowncast(value, to: AXValue.self)
    guard AXValueGetType(rangeValue) == .cfRange else {
      return nil
    }
    var range = CFRange()
    guard
      AXValueGetValue(rangeValue, .cfRange, &range),
      range.location != kCFNotFound,
      range.location >= 0,
      range.length >= 0
    else {
      return nil
    }
    return FocusedTextRange(
      location: range.location,
      length: range.length
    )
  }
}

struct AccessibilityCaretGeometry {
  static func appKitPoint(
    bounds: CGRect,
    mainScreenMaxY: CGFloat
  ) -> CGPoint {
    CGPoint(
      x: bounds.maxX,
      y: mainScreenMaxY - bounds.maxY
    )
  }
}
