# UI simplification — structural DRY pass

Status: done

## Visual declutter pass (2026-08-22)

The deferred "cut what isn't needed" pass, run after the DRY pass. Removals:

- Two decorative radial background gradients → plain `windowBackgroundColor`.
- `AppMark` gradient logo badge (struct deleted).
- Header eyebrow "HARDWARE CONTROLLER" + tagline → plain "Hardware Controller"
  `.title2` title.
- `StudioCard` drop shadow removed; cards now flat panels with the existing
  thin border.
- Footer trimmed from "Local only • No accounts • No cloud inference" to just
  "Local only" + latency.

Kept: notices, status pill/cards, control stage, binding editors — the actual
work surface. Verified: `swift build` clean, `swift test --parallel` 320/320,
dark demo render confirmed.

## Card consolidation pass (2026-08-22)

Chosen direction: keep the live stage hero, compact the settings.

- `DeviceBindingEditor`: was a `LazyVGrid` of three tall (`minHeight 330`)
  per-control cards; now one `studioCard` holding three compact rows separated
  by dividers. Three cards → one.
- `ControlEditorView`: was a full-height card; now a single-line row — action
  icon, position + name, Action picker, inline Hold/Toggle (dictation) or
  shortcut recorder + test (keyboard shortcut). The keyboard fallback and
  dictation shortcut moved behind a per-row disclosure chevron (`showsAdvanced`,
  tinted warning when a fallback registration failure exists). Dropped the
  always-on helper lines ("Begins on press…", "Runs once per press", "Test with
  the control below"). Routing helpers and the `ActionKind` extension unchanged.
- Applies to both the Controller view and the Profiles editor (both route
  through `DeviceBindingEditor`).
- Controller screen card count: 5 → 3 (stage + status + one controls card).
- Verified: `swift build` clean, `swift test --parallel` 320/320, dark demo
  render confirmed.

## Completion (2026-08-22)

- Primitives added to `design_system.swift`: `IconBadge`, `.studioCardTitle()`,
  `.studioCardDetail(tint:)`, `NoticeCard<Trailing>`, `DictationPhasePresenting`,
  `StatusCard<Phase, RowTrailing, Footer>`.
- `controller_view.swift`: 6 notice structs deleted → `NoticeCard` call sites;
  shared `PermissionActionButton` for the two permission notices; both status
  views render through `StatusCard`; header `if/else` collapsed into the
  `headerStatus` triple feeding one `StatusPill`; both phase enums conform to
  `DictationPhasePresenting`.
- One intentional incidental normalization: `LegacyShortcutCard` icon was
  21pt/`.semibold`; now the notice default 22pt/`.medium` like every other
  notice. All copy, geometry constants, colors, and behavior otherwise verbatim.
- Line delta: `controller_view.swift` 1121 → 779 (−342); `design_system.swift`
  127 → 297 (+170 single-source). Net −172; all removed lines were duplication.
- Verified: `swift build` clean; `swift test --parallel` 320/320 green; demo app
  launched in light and dark rendering `NoticeCard`, `PermissionActionButton`,
  and `StatusCard` (idle-failed and active-listening states) identically.

## Shared understanding

Pure structural DRY pass on `controller_view.swift` + `design_system.swift`.
Zero user-visible change: same layout, copy, behavior, and pixels. Repeated
assemblies collapse into single semantic primitives. The visual "cut what isn't
needed" work is a **separate later pass**, not this one.

Settled decisions (from grilling):

- Structural collapse first, pixel-identical; visual pass deferred.
- Scope: `controller_view.swift` + `design_system.swift` first; other views a
  fast follow only if the same primitives apply.
- New primitives live in `design_system.swift` alongside `StudioCard`/`StatusPill`.
- `NoticeCard`: tintable (default warning), `@ViewBuilder` trailing action slot.
- Extract `IconBadge`; reuse it in notices and status cards.
- Prefer semantic components over loose numeric constants.
- Extract `DictationPhasePresenting`; keep the two enums distinct.
- Status cards: share primitives, keep two thin call sites (no full unify).
- Collapse the header status `if/else` into one data-driven `StatusPill`.
- Normalize incidental styling; preserve every card's behavior and copy verbatim.

## 1. New primitives in `design_system.swift`

| Primitive | Replaces | Signature |
| --- | --- | --- |
| `IconBadge` | the 42x42 icon block in 6 notices + 2 status cards | `IconBadge(systemImage:tint:weight:)` — 42x42, radius 11, `tint.opacity(0.12)`; `weight` param keeps notice `.medium` / status `.semibold` identical |
| `.studioCardTitle()` / `.studioCardDetail(tint:)` | the `subheadline-semibold` + `caption-secondary-fixedSize` font pair inlined everywhere | two `ViewModifier`s |
| `NoticeCard<Trailing>` | `ActionDispatchCard`, `InstallationCard`, `HardwareInputCard`, `AccessibilityCard`, `TranscriptionPermissionCard`, `LegacyShortcutCard` | `NoticeCard(systemImage:tint: = .warning, title:detail:){ trailing }`; chrome = `padding(15)` + `tint.opacity(0.07)` fill + `tint.opacity(0.20)` stroke at `compactCornerRadius` |
| `DictationPhasePresenting` | the contract behind the two phase enums' switches | protocol: `displayTitle` / `systemImage` / `color` / `isActive` |
| `StatusCard<Trailing>` | the shared body of the 2 status views | generic over `DictationPhasePresenting`; badge + title + `-> target` + detail + `studioCard(highlighted:)`, with a `@ViewBuilder` trailing slot |

## 2. Rewrites in `controller_view.swift`

- Delete the 6 notice structs (~240 lines); at each call site emit
  `NoticeCard(...) { ...its exact button... }`. The status-dependent
  (`TranscriptionPermissionCard`) and two-call (`AccessibilityCard`) button
  logic moves verbatim into the trailing slot — copy unchanged.
- Two status views keep their distinct trailing content (Copy Text + the
  dictation test field; Copy Raw / Copy Refined + fallback text) but render
  through `StatusCard` + `IconBadge`.
- Conform `TranscriptionPhase` and `LocalAIDictationPhase` to
  `DictationPhasePresenting` (members already exist; per-enum switch bodies stay
  because the cases genuinely differ).
- Collapse the 8-branch header status `if/else` (`controller_view.swift:223-267`)
  into a `headerStatus: (title, systemImage, color)` computed property (same
  precedence order) feeding one `StatusPill`.
- Untouched: `UnconfiguredDeviceCard` (uses `studioCard`, not warning chrome —
  out of scope), `StudioCard`, `StatusPill`.

## 3. Verification

- `swift build` + full parallel `swift test` (confirm still 320 green).
- Launch the debug app; confirm light + dark (and increased contrast via the
  existing `demoIncreasedContrast` hook) render identically.
- Report the line-count delta (expect ~300 lines removed).

## Test-coverage note

New primitives are declarative view/style code (no branching logic) →
test-exempt per the "styles / thin wrappers" rule. The one bit of logic,
`headerStatus`, is a trivial state->triple mapping; add a small colocated test
for it if desired, otherwise it is covered by the visual check.

## Expected outcome

~300 lines removed; the scattered `42 / 11 / 0.12 / 15 / 0.07 / 0.20` and font
values live once each; adding a future notice or status card becomes a one-liner.
