# 0028: Pasteboard dictation fallback for non-Accessibility editors

- **Status:** Accepted
- **Date:** 2026-08-23
- **Amends:**
  [`0009_foreground_web_text_delivery.md`](0009_foreground_web_text_delivery.md)

## Context

Decisions [`0007`](0007_quiet_terminal_delivery.md) and
[`0009`](0009_foreground_web_text_delivery.md) route synthesized foreground
events only to validated terminals and `AXWebArea` descendants. Every other
target requires settable Accessibility selected text; when that is absent,
`capture()` threw `noFocusedTextField` and the Dictation session failed
immediately.

Physical testing showed Dictation works in native fields and browser web
content but fails silently in Notion (Electron), Zed (GPUI), and terminals
outside the Terminal/Cursor allowlist. These editors expose a focused, non-
secure element but do not honor settable `AXSelectedText`, so they fell into
the throwing branch.

A first attempt delivered synthesized foreground Unicode keystrokes to these
targets. Notion (Chromium) and terminals accepted them, but Zed ignored them:
its GPUI text engine reads real key codes and discards keycode-0 Unicode
events. Pasteboard paste is the one transport these custom engines accept,
because Command-V is a real keystroke and paste needs no Accessibility element.

## Delivery decision matrix

| Criterion | Keep throwing on non-settable | Foreground Unicode keystrokes | Pasteboard paste with clipboard restore |
| --- | --- | --- | --- |
| Reaches Chromium / terminals | No. | Yes. | Yes. |
| Reaches GPUI (Zed) | No. | No. | Yes. |
| Preserves native live composition and web/terminal routing | Yes. | Yes. | Yes. |
| Cannot regress a currently working target | Yes. | Yes. | Yes. |
| Leaves the user clipboard intact | Yes. | Yes. | Yes, after restore. |

## Decision

- Add a fallback capability `pasteboardPaste`: when a focused, non-secure
  element exposes no settable `AXSelectedText`, deliver the finalized
  transcript by writing it to `NSPasteboard` and synthesizing Command-V, then
  restore the prior pasteboard contents.
- The fallback is strictly last. Captured-process terminals, `AXWebArea`
  buffered foreground targets, and settable Accessibility fields keep their
  existing paths unchanged, so no currently working target changes behavior.
- This is the single sanctioned exception to decision 0009's "never synthesize
  modifiers or pasteboard changes" rule, scoped to this fallback tier only.
  Every other boundary holds: the secure-text-field guard still aborts, control
  characters are still stripped, and the session never synthesizes Return or
  deletion.
- Save the full multi-representation pasteboard before writing, and restore it
  after a short delay so the target reads the payload first.
- Fallback delivery is final-only. Provisional text appears only in the
  transcript HUD; the field receives one paste at finalization.

## Consequences

- Dictation lands in Electron, GPUI, and arbitrary terminal editors that hold
  keyboard focus, matching the cross-app reach users expect.
- The user's clipboard is briefly replaced during delivery and then restored.
  A restore failure or a clipboard write by another app inside the restore
  window can lose the prior contents; this is the accepted cost of the tier.
- A focused non-text element that is not secure will receive a paste; the
  secure-field guard remains the boundary against password fields.
- Targets with no focused Accessibility element at all still fail, because the
  app cannot confirm a non-secure destination.
- Real-app behavior in Notion, Zed, and non-allowlisted terminals remains a
  physical verification gate.

## Evidence

- Native fields (TextEdit) and browser web content (Chrome) delivered before
  this change; Notion, Zed, and the terminal view did not.
- Foreground keystrokes reached Notion and terminals but not Zed; pasteboard
  paste reached all three.
- Pure routing helpers (`pasteboardFallbackCapability`,
  `buffersUntilFinalization`) and the writer paste branch are unit-tested; the
  live `capture()` fallback and `NSPasteboard` restore are physical gates.
