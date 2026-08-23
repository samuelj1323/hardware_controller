import CoreGraphics
import Foundation
import HardwareControllerCore
import Testing

@testable import HardwareControllerMac

struct TranscriptionIndicatorTests {
  @Test
  func localAIPhasesRemainVisibleThroughRefinement() {
    let snapshot = LocalAIDictationSnapshot(
      sessionID: UUID(),
      phase: .refining,
      volatileText: "",
      rawText: "draft text",
      refinedText: "",
      targetApplicationName: "Notes",
      failure: nil
    )

    let presentation = TranscriptionIndicatorPolicy.presentation(
      for: snapshot
    )

    #expect(presentation?.kind == .finalizing)
    #expect(presentation?.title == "Refining")
    #expect(presentation?.transcript == "draft text")
  }

  @Test
  func passiveStatesDoNotPresentAnIndicator() {
    for phase in [
      TranscriptionPhase.idle,
      .completed,
      .failed,
    ] {
      #expect(
        TranscriptionIndicatorPolicy.presentation(
          for: TranscriptionSnapshot(
            sessionID: UUID(),
            phase: phase,
            volatileText: "",
            finalText: "",
            targetApplicationName: "Notes",
            failure: nil
          )
        ) == nil
      )
    }
  }

  /// The pill appears the moment a session becomes active, before any text, so
  /// it works as a live affordance over whatever app now holds focus.
  @Test
  func activeSessionPresentsImmediatelyWithoutTranscript() {
    let presentation =
      TranscriptionIndicatorPolicy.presentation(
        for: TranscriptionSnapshot(
          sessionID: UUID(),
          phase: .listening,
          volatileText: "",
          finalText: "",
          targetApplicationName: "Chrome",
          failure: nil
        )
      )

    #expect(presentation?.kind == .listening)
    #expect(presentation?.title == "Listening")
    #expect(presentation?.detail == "Chrome")
    #expect(presentation?.transcript == nil)
  }

  /// Inline composition inserts text into the field directly, so the pill omits
  /// the transcript to avoid duplicating it while still showing "Listening".
  @Test
  func inlineCompositionShowsAffordanceWithoutDuplicatingText() {
    let presentation =
      TranscriptionIndicatorPolicy.presentation(
        for: TranscriptionSnapshot(
          sessionID: UUID(),
          phase: .listening,
          volatileText: "visible in field",
          finalText: "",
          targetApplicationName: "Notes",
          failure: nil,
          showsInlineProvisionalText: true
        )
      )

    #expect(presentation?.kind == .listening)
    #expect(presentation?.transcript == nil)
    #expect(presentation?.detail == "Notes")
  }

  @Test
  func fallbackTargetPresentsTheActiveTranscript() {
    let presentation =
      TranscriptionIndicatorPolicy.presentation(
        for: TranscriptionSnapshot(
          sessionID: UUID(),
          phase: .listening,
          volatileText: "hello terminal",
          finalText: "",
          targetApplicationName: "Terminal",
          failure: nil,
          showsInlineProvisionalText: false
        )
      )

    #expect(presentation?.kind == .listening)
    #expect(presentation?.transcript == "hello terminal")
  }

  @Test
  func compatibilityTranscriptHasAStableSize() {
    #expect(
      TranscriptionIndicatorPlacement.size(
        showsDetails: true
      ) == CGSize(width: 316, height: 48)
    )
  }

  @Test
  func caretAnchorPlacesIndicatorBesideInsertionPoint() {
    let origin = TranscriptionIndicatorPlacement.origin(
      caretAnchor: CGPoint(x: 300, y: 200),
      size: CGSize(width: 316, height: 48),
      visibleFrame: CGRect(
        x: 0,
        y: 0,
        width: 1_000,
        height: 800
      )
    )

    #expect(origin == CGPoint(x: 312, y: 176))
  }

  @Test
  func missingCaretUsesStableScreenEdgePlacement() {
    let origin = TranscriptionIndicatorPlacement.origin(
      caretAnchor: nil,
      size: CGSize(width: 316, height: 48),
      visibleFrame: CGRect(
        x: 0,
        y: 0,
        width: 1_000,
        height: 800
      )
    )

    #expect(origin == CGPoint(x: 342, y: 28))
  }

  @Test
  func placementStaysInsideVisibleScreen() {
    let origin = TranscriptionIndicatorPlacement.origin(
      caretAnchor: CGPoint(x: 995, y: 5),
      size: CGSize(width: 316, height: 48),
      visibleFrame: CGRect(
        x: 0,
        y: 0,
        width: 1_000,
        height: 800
      )
    )

    #expect(origin == CGPoint(x: 676, y: 8))
  }
}
