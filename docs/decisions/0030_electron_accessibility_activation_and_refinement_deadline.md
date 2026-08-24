# 0030: Electron accessibility activation and evidence-based refinement deadline

- **Status:** Accepted
- **Date:** 2026-08-23
- **Amends:**
  [`0029_universal_foreground_dictation_fallback.md`](0029_universal_foreground_dictation_fallback.md)

## Context

Physical verification of the decision
[`0029`](0029_universal_foreground_dictation_fallback.md) fallback against the
installed build found two defects.

First, Notion still received no dictation. Probing with a standalone harness
linked to `AccessibilityFocusedTextTargeting` showed that when Notion is
frontmost with a caret in its editor, `capture()` throws
`noFocusedTextField`: Chromium builds no Accessibility tree until a client
requests one. Setting `AXManualAccessibility = true` on the application
element made the focused element resolve on the next query, and the full
production writer chain then delivered text into Notion. The 0028 pasteboard
tier never ran because capture failed before any delivery capability was
chosen.

Second, Local AI Dictation never produced refined text. The refinement
deadline defaulted to three seconds while a probe calling
`AppleFoundationModelRefiner.refine` measured 7.5 s warm and 17.4 s cold for
short transcripts. Every real session timed out and fell back to raw text.

## Decision matrix

| Criterion | Keep failing on absent tree | Request activation, poll briefly | Ship unconditionally |
| --- | --- | --- | --- |
| Reaches Notion/Electron | No. | Yes (measured). | Yes. |
| Changes native/web/terminal targets | No. | No; request only after a failed first query. | Risk of side effects. |
| Deterministic latency cost | None. | Bounded 8 x 250 ms only when the first query fails. | Unbounded. |
| Testable without hardware | n/a. | Yes; injected closures cover all branches. | n/a. |

| Refinement budget | 3 s (previous) | 45 s (adopted) |
| --- | --- | --- |
| Warm Apple on-device refine (measured 7.5 s) | Always times out. | Completes. |
| Cold Apple on-device refine (measured 17.4 s) | Always times out. | Completes with headroom. |
| Cold Ollama model load | Times out. | Covered. |

## Decision

- When the plain focused-element query finds nothing and a frontmost process
  exists, set `AXManualAccessibility = true` on that application's element,
  then poll the query up to eight times at 250 ms intervals before failing.
- Never activate when the first query succeeds, so every working target keeps
  its exact previous behavior.
- Raise the Local AI refinement deadline to forty-five seconds and record the
  measured provider latencies beside it.
- Real-app confirmation in Notion is recorded in this ADR: activation plus
  buffered foreground delivery landed probe text in the Notion editor.

## Consequences

- Dictation reaches Electron editors on first use without manual setup.
- Session start in non-Electron apps is unchanged; the activation path runs
  only after an empty first query.
- A user who starts speaking into Notion may wait up to two seconds before
  capture resolves; subsequent sessions hit the already-built tree.
- Refined output now survives normal sessions; providers that exceed forty-five
  seconds still fall back to raw text by design.

## Addendum (same day): Notion drops synthesized keystrokes; route it to pasteboard paste

Physical verification of the installed build against live Local Dictation
showed capture, focus revalidation, caret-anchor revalidation, and event
posting all succeeding while Notion received nothing: its Chromium build
silently discarded synthesized keycode-0 Unicode foreground events. Manual
Command-V pastes inserted text in the same session, and the morning probe that
landed text had run while Chromium's freshly activated accessibility pipeline
was still warm, masking the drop.

| Delivery for allowlisted Electron editors | Buffered foreground Unicode events | Pasteboard paste |
| --- | --- | --- |
| Reaches Notion (measured) | No. | Yes. |
| Needs no Accessibility element at delivery | n/a. | Yes. |
| Preserves browser web-content routing | Yes. | Yes; browsers are not allowlisted. |
| Clipboard churn | None. | Brief, with snapshot restore per 0028. |

Decision: add a conservative bundle allowlist of physically verified Electron
editors starting with `notion.id`; capture routes those targets to
`pasteboardPaste` before any other capability, and marks them multiline-capable
so Nearby context keeps working. The list grows only with physical evidence,
matching the terminal allowlist precedent.
