# Super Notch Workspace Instructions

## UX/UI Consistency (Mandatory)
- Before building or modifying ANY UI component, view, button, menu, toolbar, or card, read [`DESIGN.md`](DESIGN.md) and reuse the centralized primitives in [`Sources/DesignSystem.swift`](Sources/DesignSystem.swift).
- **Notch & Library controls**: Follow the 5-tier button hierarchy & motion curves (`HoverAnim.micro`, `HoverAnim.interactive`, `HoverAnim.layout`; `HoverAnim.drop` only for the tab title dropping from its notch wing icon into the heading row and the chosen icon's ring pop): use `NotchButtonStyle` (`.primary`, `.tinted`, `.secondary`, `.destructive`, `.destructivePrimary`) / `PillButton`, `NotchChipStyle`, `NotchRowButtonStyle`, `NotchMiniIconButton(tint:prominent:overlay:)`, `NotchIconButton`, `NotchIconMenu`, `NotchPillMenu`, `.hoverCard(tint:)`, and `.hoverOutline()`. Never hand-roll `Capsule().fill(...)` / `Circle().fill(...)` + `HoverPlain()` for buttons or chips, and never place a raw `Menu` or unstyled `.buttonStyle(.plain)` button without unified hover/press states and `HoverTag` parity among sibling chrome.
- **Native Windows (Settings, Screenshot Editor, Menu Bar Popover)**: Use `.glassButton(prominent:fullWidth:destructive:)`, `WindowChipStyle`, `WindowIconButtonStyle`, `WindowSelectableIconStyle`, `WindowRowButtonStyle`, or `HoverPlain` (for color swatches / bare icons only).
- Never store `@State` inside a `ButtonStyle` struct directly — always forward to a child `View`, and reset `@State hovered = false` in `.onDisappear`.
- Never let pill/chip/window button text wrap or clip: enforce `.lineLimit(1).fixedSize()` (or `.glassButton(fullWidth: true)`), never cram 2+ action buttons beside a title in half-width Notch grid cards (use a 2-row card layout), and derive banner visual + hit-test widths from `IslandView.bannerWidth`.
- Before finishing any UI edit, run `grep -rnE "\.buttonStyle\(\.(plain|borderless)\)|Menu\s*[\{\(]" Sources/` to confirm no interactive control lacks synchronized hover/press feedback.

## Coding, Bilingual Copy & Build Workflow
- All user-visible strings must be bilingual via `L("Tiếng Việt", "English")` and all numeric counters/readouts must use `.monospacedDigit()`.
- Target macOS 14.0+ (`-swift-version 5`), Apple Swift 6.4+ compiler: keep new/edited files warning-free (`#NoUsage`, `#SendableClosureCaptures`, etc.).
- Test every change by running `./build.sh` (builds universal `arm64` + `x86_64`), installing `build/SuperNotch.app` over `/Applications/SuperNotch.app`, verifying `codesign --verify --strict /Applications/SuperNotch.app`, and launching `open /Applications/SuperNotch.app` so the user can test immediately without manual commands.
- Do NOT use shell `sleep` when waiting for process shutdown — poll briefly (`for _ in 1 2 3 4 5; do pgrep -x SuperNotch >/dev/null || break; done`) or use the schedule tool.
