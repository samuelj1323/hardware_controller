import AppKit
@preconcurrency import ApplicationServices
import CoreGraphics
import Foundation
import HardwareControllerCore

public protocol FocusedTextInserting: Sendable {
  func insert(
    _ text: String,
    into target: FocusedTextTarget
  ) -> Bool

  func selectedRange(
    in target: FocusedTextTarget
  ) -> FocusedTextRange?

  func select(
    _ range: FocusedTextRange,
    in target: FocusedTextTarget
  ) -> Bool
}

extension FocusedTextInserting {
  public func selectedRange(
    in target: FocusedTextTarget
  ) -> FocusedTextRange? {
    nil
  }

  public func select(
    _ range: FocusedTextRange,
    in target: FocusedTextTarget
  ) -> Bool {
    false
  }
}

public struct AccessibilitySelectedTextInserter:
  FocusedTextInserting
{
  private let setSelectedText: @Sendable (AXUIElement, String) -> Bool
  private let copySelectedRange: @Sendable (AXUIElement) -> FocusedTextRange?
  private let setSelectedRange: @Sendable (AXUIElement, FocusedTextRange) -> Bool

  public init() {
    setSelectedText = { element, text in
      AXUIElementSetAttributeValue(
        element,
        kAXSelectedTextAttribute as CFString,
        text as CFString
      ) == .success
    }
    copySelectedRange = { element in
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
      let rangeValue =
        unsafeDowncast(value, to: AXValue.self)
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
    setSelectedRange = { element, range in
      var value = CFRange(
        location: range.location,
        length: range.length
      )
      guard
        let rangeValue = AXValueCreate(.cfRange, &value)
      else {
        return false
      }
      return AXUIElementSetAttributeValue(
        element,
        kAXSelectedTextRangeAttribute as CFString,
        rangeValue
      ) == .success
    }
  }

  init(
    setSelectedText:
      @escaping @Sendable (AXUIElement, String) -> Bool
  ) {
    self.setSelectedText = setSelectedText
    copySelectedRange = { _ in nil }
    setSelectedRange = { _, _ in false }
  }

  init(
    setSelectedText:
      @escaping @Sendable (AXUIElement, String) -> Bool,
    copySelectedRange:
      @escaping @Sendable (AXUIElement) -> FocusedTextRange?,
    setSelectedRange:
      @escaping @Sendable (
        AXUIElement,
        FocusedTextRange
      ) -> Bool
  ) {
    self.setSelectedText = setSelectedText
    self.copySelectedRange = copySelectedRange
    self.setSelectedRange = setSelectedRange
  }

  public func insert(
    _ text: String,
    into target: FocusedTextTarget
  ) -> Bool {
    let operation = {
      setSelectedText(target.element, text)
    }
    guard
      target.processIdentifier == getpid(),
      !Thread.isMainThread
    else {
      return operation()
    }
    return DispatchQueue.main.sync(execute: operation)
  }

  public func selectedRange(
    in target: FocusedTextTarget
  ) -> FocusedTextRange? {
    let operation = {
      copySelectedRange(target.element)
    }
    guard
      target.processIdentifier == getpid(),
      !Thread.isMainThread
    else {
      return operation()
    }
    return DispatchQueue.main.sync(execute: operation)
  }

  public func select(
    _ range: FocusedTextRange,
    in target: FocusedTextTarget
  ) -> Bool {
    let operation = {
      setSelectedRange(target.element, range)
    }
    guard
      target.processIdentifier == getpid(),
      !Thread.isMainThread
    else {
      return operation()
    }
    return DispatchQueue.main.sync(execute: operation)
  }
}

protocol UnicodeTextEventPosting: Sendable {
  func post(
    _ text: String,
    destination: BufferedTextEventDestination,
    to processIdentifier: pid_t
  ) -> Bool
}

struct CoreGraphicsUnicodeTextEventPoster:
  UnicodeTextEventPosting
{
  func post(
    _ text: String,
    destination: BufferedTextEventDestination,
    to processIdentifier: pid_t
  ) -> Bool {
    guard
      let source = CGEventSource(stateID: .hidSystemState),
      let keyDown = CGEvent(
        keyboardEventSource: source,
        virtualKey: 0,
        keyDown: true
      ),
      let keyUp = CGEvent(
        keyboardEventSource: source,
        virtualKey: 0,
        keyDown: false
      )
    else {
      return false
    }

    let units = Array(text.utf16)
    units.withUnsafeBufferPointer { buffer in
      keyDown.keyboardSetUnicodeString(
        stringLength: buffer.count,
        unicodeString: buffer.baseAddress
      )
    }
    switch destination {
    case .capturedProcess:
      keyDown.postToPid(processIdentifier)
      keyUp.postToPid(processIdentifier)
    case .focusedForeground:
      keyDown.post(tap: .cghidEventTap)
      keyUp.post(tap: .cghidEventTap)
    }
    return true
  }
}

protocol PasteboardTextWriting: Sendable {
  /// Places text on the pasteboard, synthesizes a paste into the focused app,
  /// then restores the prior pasteboard contents. Returns whether the paste
  /// keystroke was posted.
  func paste(_ text: String) -> Bool
}

/// Writes to `NSPasteboard` and synthesizes Command-V. Used only for the
/// pasteboard fallback tier (Zed and other custom text engines) per decision
/// 0028; the original pasteboard is saved and restored so the user's clipboard
/// survives. This is the single sanctioned exception to the "no pasteboard or
/// modifier synthesis" rule, and it never synthesizes Return or deletion.
struct CoreGraphicsPasteboardTextWriter: PasteboardTextWriting {
  /// Delay before restoring the pasteboard, giving the target time to read the
  /// pasted contents before they are replaced.
  private let restoreDelay: DispatchTimeInterval = .milliseconds(250)

  // Virtual key code for the ANSI "V" key (kVK_ANSI_V).
  private static let vKeyCode: CGKeyCode = 0x09

  func paste(_ text: String) -> Bool {
    let posted = DispatchQueue.main.sync { () -> Bool in
      let pasteboard = NSPasteboard.general
      let saved = snapshot(pasteboard)
      pasteboard.clearContents()
      pasteboard.setString(text, forType: .string)
      guard postCommandV() else {
        restore(saved, to: pasteboard)
        return false
      }
      DispatchQueue.main.asyncAfter(
        deadline: .now() + restoreDelay
      ) {
        restore(saved, to: NSPasteboard.general)
      }
      return true
    }
    return posted
  }

  /// Captures every representation of every pasteboard item as raw data so the
  /// clipboard can be restored faithfully, not just its string form.
  private func snapshot(
    _ pasteboard: NSPasteboard
  ) -> [[NSPasteboard.PasteboardType: Data]] {
    pasteboard.pasteboardItems?.map { item in
      item.types.reduce(
        into: [NSPasteboard.PasteboardType: Data]()
      ) { representations, type in
        if let data = item.data(forType: type) {
          representations[type] = data
        }
      }
    } ?? []
  }

  private func restore(
    _ snapshot: [[NSPasteboard.PasteboardType: Data]],
    to pasteboard: NSPasteboard
  ) {
    pasteboard.clearContents()
    guard !snapshot.isEmpty else {
      return
    }
    let items = snapshot.map { representations -> NSPasteboardItem in
      let item = NSPasteboardItem()
      for (type, data) in representations {
        item.setData(data, forType: type)
      }
      return item
    }
    pasteboard.writeObjects(items)
  }

  private func postCommandV() -> Bool {
    guard
      let source = CGEventSource(stateID: .hidSystemState),
      let keyDown = CGEvent(
        keyboardEventSource: source,
        virtualKey: Self.vKeyCode,
        keyDown: true
      ),
      let keyUp = CGEvent(
        keyboardEventSource: source,
        virtualKey: Self.vKeyCode,
        keyDown: false
      )
    else {
      return false
    }
    keyDown.flags = .maskCommand
    keyUp.flags = .maskCommand
    keyDown.post(tap: .cghidEventTap)
    keyUp.post(tap: .cghidEventTap)
    return true
  }
}

enum BufferedTextSanitizer {
  /// Removes controls that could submit or escape from the focused field.
  static func sanitize(_ text: String) -> String {
    var result = ""
    for scalar in text.unicodeScalars {
      switch scalar.value {
      case 9, 10, 13:
        if result.last != " " {
          result.append(" ")
        }
      default:
        guard
          !CharacterSet.controlCharacters.contains(scalar)
        else {
          continue
        }
        result.unicodeScalars.append(scalar)
      }
    }
    return result
  }
}

public struct AdaptiveFocusedTextInserter:
  FocusedTextInserting
{
  private let accessibility: AccessibilitySelectedTextInserter
  private let eventPoster: any UnicodeTextEventPosting
  private let pasteboardWriter: any PasteboardTextWriting

  public init() {
    accessibility = AccessibilitySelectedTextInserter()
    eventPoster = CoreGraphicsUnicodeTextEventPoster()
    pasteboardWriter = CoreGraphicsPasteboardTextWriter()
  }

  init(
    accessibility:
      AccessibilitySelectedTextInserter,
    eventPoster:
      any UnicodeTextEventPosting,
    pasteboardWriter:
      any PasteboardTextWriting =
        CoreGraphicsPasteboardTextWriter()
  ) {
    self.accessibility = accessibility
    self.eventPoster = eventPoster
    self.pasteboardWriter = pasteboardWriter
  }

  public func insert(
    _ text: String,
    into target: FocusedTextTarget
  ) -> Bool {
    switch target.deliveryCapability {
    case .bufferedEvent(_, let destination):
      let sanitized = BufferedTextSanitizer.sanitize(text)
      guard !sanitized.isEmpty else {
        return true
      }
      return eventPoster.post(
        sanitized,
        destination: destination,
        to: target.processIdentifier
      )
    case .pasteboardPaste:
      let sanitized = BufferedTextSanitizer.sanitize(text)
      guard !sanitized.isEmpty else {
        return true
      }
      return pasteboardWriter.paste(sanitized)
    case .finalOnly, .liveComposition:
      return accessibility.insert(text, into: target)
    }
  }

  public func selectedRange(
    in target: FocusedTextTarget
  ) -> FocusedTextRange? {
    accessibility.selectedRange(in: target)
  }

  public func select(
    _ range: FocusedTextRange,
    in target: FocusedTextTarget
  ) -> Bool {
    accessibility.select(range, in: target)
  }
}

public protocol TranscriptWriting: Sendable {
  func insert(
    _ text: String,
    into target: FocusedTextTarget
  ) throws

  func replace(
    _ mutation: TranscriptCompositionMutation,
    anchoredAt anchor: FocusedTextRange,
    in target: FocusedTextTarget
  ) throws
}

extension TranscriptWriting {
  public func replace(
    _ mutation: TranscriptCompositionMutation,
    anchoredAt anchor: FocusedTextRange,
    in target: FocusedTextTarget
  ) throws {
    throw TranscriptionFailure.insertionFailed
  }
}

public struct SafeTranscriptWriter<
  Targeter: FocusedTextTargeting,
  Inserter: FocusedTextInserting
>: TranscriptWriting {
  private let targeter: Targeter
  private let inserter: Inserter
  private let maximumUTF16UnitsPerInsertion: Int

  public init(
    targeter: Targeter,
    inserter: Inserter,
    maximumUTF16UnitsPerInsertion: Int = 64
  ) {
    self.targeter = targeter
    self.inserter = inserter
    self.maximumUTF16UnitsPerInsertion =
      max(1, maximumUTF16UnitsPerInsertion)
  }

  public func insert(
    _ text: String,
    into target: FocusedTextTarget
  ) throws {
    if case .pasteboardPaste = target.deliveryCapability {
      // Paste targets expose no readable caret range, so the exact-anchor
      // revalidation used for buffered events cannot apply. Confirm the same
      // application still holds focus, then paste at its live caret.
      guard targeter.isStillFocused(target) else {
        throw TranscriptionFailure.focusChanged
      }
      guard inserter.insert(text, into: target) else {
        throw TranscriptionFailure.insertionFailed
      }
      return
    }

    if case .bufferedEvent(let anchor, _) =
      target.deliveryCapability
    {
      guard targeter.isStillFocused(target) else {
        throw TranscriptionFailure.focusChanged
      }
      guard inserter.selectedRange(in: target) == anchor else {
        throw TranscriptionFailure.caretChanged
      }
      guard inserter.insert(text, into: target) else {
        throw TranscriptionFailure.insertionFailed
      }
      return
    }

    for chunk in Self.chunks(
      text,
      maximumUTF16Units: maximumUTF16UnitsPerInsertion
    ) {
      guard targeter.isStillFocused(target) else {
        throw TranscriptionFailure.focusChanged
      }
      guard inserter.insert(chunk, into: target) else {
        throw TranscriptionFailure.insertionFailed
      }
    }
  }

  public func replace(
    _ mutation: TranscriptCompositionMutation,
    anchoredAt anchor: FocusedTextRange,
    in target: FocusedTextTarget
  ) throws {
    guard targeter.isStillFocused(target) else {
      throw TranscriptionFailure.focusChanged
    }

    let expectedCaret = FocusedTextRange(
      location:
        anchor.location + mutation.expectedCaretOffset,
      length: 0
    )
    guard
      inserter.selectedRange(in: target) == expectedCaret
    else {
      throw TranscriptionFailure.caretChanged
    }

    let replacementRange = FocusedTextRange(
      location:
        anchor.location + mutation.replacementOffset,
      length: mutation.replacementLength
    )
    guard
      inserter.select(replacementRange, in: target),
      inserter.insert(mutation.replacementText, into: target)
    else {
      throw TranscriptionFailure.insertionFailed
    }
  }

  static func chunks(
    _ text: String,
    maximumUTF16Units: Int
  ) -> [String] {
    guard !text.isEmpty else {
      return []
    }

    var chunks: [String] = []
    var current = ""
    var currentCount = 0
    for character in text {
      let characterText = String(character)
      let characterCount = characterText.utf16.count
      if !current.isEmpty,
        currentCount + characterCount > maximumUTF16Units
      {
        chunks.append(current)
        current = ""
        currentCount = 0
      }
      current.append(character)
      currentCount += characterCount
    }
    if !current.isEmpty {
      chunks.append(current)
    }
    return chunks
  }
}
