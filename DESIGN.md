# Super Notch Design System & UX/UI Consistency Spec

> Single Source of Truth implementation: [`Sources/DesignSystem.swift`](Sources/DesignSystem.swift).
> Every interactive control, menu, card, sub-tab, chip, row, and dialog in Super Notch MUST follow this specification so the entire application feels cohesive across every tab, window, and future phase.

---

## 1. The Two Surfaces

Super Notch renders on two distinct macOS surfaces. Never mix visual tokens or interaction styles across surfaces without explicit intent:

1. **Notch Dark Glass Surface** (Expanded Notch, Compact Notch, Transient Banner, Floating Pinned Panels, Big Board Library)
   - High-contrast dark backdrop (`Color.black` / ultra-thin dark material).
   - White-alpha layers (`Color.white.opacity(...)`) + semantic tab `tint` accents.
   - Responsive spring hover & press physics (`HoverAnim.interactive`) with subtle rim highlights and soft glow.
   - Floating `HoverTag` pill tooltips on Notch chrome instead of delayed native `.help()` where sibling buttons already use `HoverTag`.

2. **Native macOS Window Surface** (Unified Settings, Screenshot Annotation Editor, Menu Bar Power Popover, Battery History Window, Cleaner Detail Window, Updates)
   - Adapts cleanly to Light & Dark mode via `.primary`, `.secondary`, `Color(nsColor: .windowBackgroundColor)`, `Color(nsColor: .controlBackgroundColor)`, and `Color.accentColor`.
   - Crisp, non-bouncy `HoverAnim.micro` (`easeOut(duration: 0.14)`) feedback without bouncy scale distortion on dense toolbars and form rows.
   - Native `.help(...)` tooltips for compact icon controls.

---

## 2. The 5-Tier Button & Control Hierarchy

Never hand-roll ad-hoc `Capsule().fill(...)` + `.buttonStyle(HoverPlain())` buttons. Choose the exact tier that matches the control's semantic weight:

| Tier | Intent | Notch Surface | Native Window Surface | Rules |
| :--- | :--- | :--- | :--- | :--- |
| **1. Primary CTA** | Main action in a card, banner, or bar (max **1** per group) | `NotchButtonStyle(.primary, tint:)` / `PillButton(prominent: true)` / `NotchPillMenu(prominent: true)` | `.glassButton(prominent: true)` | Solid accent fill, bright rim, soft colored glow on hover, white label. |
| **2. Tinted (Soft Accent)** | Secondary important action tied to tab/feature color (`Edit Latest`, `Expand Chart`, `Top Up`) | `NotchButtonStyle(.tinted, tint:)` / `NotchPillMenu(tier: .tinted, tint:)` | `WindowChipStyle(selected: true, tint:)` | Translucent `tint.opacity(0.18 → 0.28)` fill, `tint` border & text. |
| **3. Secondary (Neutral Glass)** | Standard neutral action (`Reset`, `Cancel`, `Open`, `Copy`) | `NotchButtonStyle(.secondary)` / `PillButton()` / `NotchPillMenu()` | `.glassButton()` | Translucent white/primary glass, subtle hairline border, no loud color. |
| **4. Destructive** | Irreversible / stop / delete actions (`Delete`, `Stop Recording`, `Clear`) | `NotchButtonStyle(.destructive)` (soft red) or `.destructivePrimary` (solid red, e.g. Stop) | `.glassButton(prominent: ..., destructive: true)` / `WindowIconButtonStyle(destructive: true)` | Soft red glass by default; solid red only for active Stop/Confirm alerts. |
| **5. Subtle (Chips, Icons, Rows)** | **5a** Toggle/filter/preset chips<br>**5b** Notch header chrome<br>**5c** Mini icon buttons (incl. floating overlays)<br>**5d** Selectable list rows | **5a** `NotchChipStyle(selected:tint:size:fixedWidth:)`<br>**5b** `NotchIconButton` / `NotchIconMenu`<br>**5c** `NotchMiniIconButton(tint:prominent:overlay:)`<br>**5d** `NotchRowButtonStyle(selected:tint:)` | **5a** `WindowChipStyle(selected:tint:compact:)`<br>**5c** `WindowIconButtonStyle` / `WindowSelectableIconStyle`<br>**5d** `WindowRowButtonStyle` | Always preserve `.onDisappear { hovered = false }` and `.contentShape(...)`. |

### 3-Step Sizing Scale (`NotchControlSize`)
- **`.regular`**: `11.5pt` `.semibold`, padding `11 × 5.5` — primary bar actions, Library & Banner CTAs.
- **`.compact`**: `10.5pt` `.semibold`, padding `9 × 4.5` — inside 2-column Notch cards, sub-tabs, filter chips, compact menus.
- **`.micro`**: `10pt` `.semibold`, padding `7.5 × 3.5` — dense inline presets (`60Hz`, `90°`, Warm Tint presets, `Top Up`).

---

## 3. Unified 3-Curve Motion System (`HoverAnim`)

Never write ad-hoc `.spring(...)` or `.easeInOut(duration: ...)` inline on controls. Always use one of the three curves in `Sources/DesignSystem.swift`:

1. **`HoverAnim.micro`** (`Animation.easeOut(duration: 0.14)`)
   - Native macOS window hover/press states, Notch list rows (`NotchRowButtonStyle`), floating overlay toolbar reveal (`PinnedScreenshotWindow`, `DisplayPiPWindow`, `RecordingOverlays`).
2. **`HoverAnim.interactive`** (`Animation.spring(response: 0.22, dampingFraction: 0.84)`)
   - Every Notch button (`NotchButtonStyle`, `NotchChipStyle`, `NotchMiniIconButton`, `NotchIconButton`, `NotchIconMenu`, `HoverCard`, `HoverPop`, `HoverPlain`).
   - Alias compatibility: `HoverAnim.bounce` and `HoverAnim.chrome` point to `HoverAnim.interactive`.
3. **`HoverAnim.layout`** (`Animation.spring(response: 0.30, dampingFraction: 0.86)`)
   - Structural transitions: `NotchSubTabBar`, `ClipChips`, `ShelfChips`, `LibraryView` tab switches.

---

## 4. Core Tokens (`NotchTokens`)

Defined in `Sources/DesignSystem.swift`:
- **Top-right Icon Buttons & Menus** (`⚙`, `?`, `⋯`):
  - Hit target & visual diameter: `iconButtonSize = 30`, SF Symbol `13pt` (`.bold`)
  - Fill opacity: `iconIdleFill = 0.06`, `iconHoverFill = 0.14`, `iconPressedFill = 0.22`
  - Hover border: `Color.white.opacity(iconHoverStroke = 0.22)`, `lineWidth: 1`
  - Scale: `iconHoverScale = 1.06`, `iconPressedScale = 0.94`, `HoverTag` offset `30pt`
- **Pill Buttons & Chips**:
  - Scale: `NotchButtonStyle` `1.025×` (`1.02×` micro) hover / `0.96×` press; `NotchChipStyle` `1.02×` hover / `0.96×` press; disabled opacity `0.42` (hover/press suppressed)
- **Cards**:
  - Corner radius: `cardCornerRadius = 14`, hover scale `cardHoverScale = 1.01`
- **Typography**:
  - Section/Card headers: `12.5–13pt`, `.semibold`
  - Sub-tab pills / banner / pill buttons: `10–11.5pt`, `.semibold`
  - Secondary hints & details: `10–11.5pt`, `.white.opacity(0.5–0.65)` (Notch) or `.secondary` (Windows)
  - Numeric readouts, counters, pixel sizes, timers, Hz, percentages: **ALWAYS** apply `.monospacedDigit()`.

---

## 5. Mandatory Component & Interaction Matrix

| UI Pattern | Surface | Required Component / Style | Key Rules |
| :--- | :--- | :--- | :--- |
| Top-right circular action (`⚙`, `?`) | Notch | `NotchIconButton` | `30×30` circle, `NotchIconChrome`, `HoverTag` underneath (`tagAlignment: .bottom` or `.bottomTrailing` on rightmost). |
| Top-right circular `Menu` (`⋯`) | Notch | `NotchIconMenu` | Uses `.menuStyle(.button)` + `NotchIconPressStyle` + `.menuIndicator(.hidden)` with identical chrome & `HoverTag`. |
| Pill action button (5 tiers) | Notch / Library | `.buttonStyle(NotchButtonStyle(tier:tint:size:))` or `PillButton(...)` | Capsule fill, hairline rim, hover glow + `1.025×` lift, press `0.96×`. |
| Pill dropdown `Menu` (`Xử lý`, `0s`) | Notch / Library | `NotchPillMenu` | Backed by `.menuStyle(.button)` + `PillButton(...)` + `.menuIndicator(.hidden)`. |
| Filter / Preset / Mode chip | Notch / Library | `.buttonStyle(NotchChipStyle(selected:tint:size:fixedWidth:))` | Unified selected/unselected fill, rim, and hover scale `1.02×`. |
| Sub-tab switchers (`Chụp ảnh`/`Quay hình`, etc.) | Notch | `NotchSubTabBar` | Backed by `NotchChipStyle` + `HoverAnim.layout`. |
| Selectable list row (Resolutions, Cleaner apps) | Notch | `.buttonStyle(NotchRowButtonStyle(selected:tint:cornerRadius:))` | Subtle `HoverAnim.micro` highlight, `0.985×` press, zero horizontal overflow. |
| Interactive cards | Notch | `.hoverCard(tint:)` | `14pt` continuous rounded rect, hover stroke, gentle `1.01×` lift. |
| Mini circular icon buttons & floating overlay buttons | Both | `NotchMiniIconButton(tint:prominent:overlay:)` | Single primitive for Notch inner icons and dark-scrim floating panels (Pinned, PiP, Webcam). |
| Color swatches / raw media icons | Both | `.buttonStyle(HoverPlain(scale: ...))` + explicit `.contentShape(...)` | Reserved ONLY for swatches/bare symbol controls with no pill/circle container. |
| Draggable non-button chip (`Kéo ảnh`) | Window / Notch | `.hoverOutline(cornerRadius: 8)` | Border highlight without shifting layout during drag initiation. |
| Text buttons in native windows / dialogs | Window | `.glassButton(prominent:fullWidth:destructive:)` (`AdaptiveButtonStyle`) | `.lineLimit(1).fixedSize()` by default (`fullWidth: true` fills horizontally). |
| Selectable chip in native windows | Window | `.buttonStyle(WindowChipStyle(selected:tint:compact:))` | Crisp `HoverAnim.micro` highlight, `0.96×` press, no bouncy hover zoom. |
| Compact icon button (`Undo`, `Redo`, `Trash`, `Reset`) | Window | `.buttonStyle(WindowIconButtonStyle(size:cornerRadius:destructive:))` | `22–26pt` hit box, hover fill, `0.95×` press, disabled dimming. |
| Selectable toolbar icon (drawing tool, stroke width) | Window | `.buttonStyle(WindowSelectableIconStyle(selected:size:cornerRadius:subtleSelected:))` | Accent/subtle selected fill + hover highlight + `0.95×` press. |
| Full-width row / accordion / popover action row | Window | `.buttonStyle(WindowRowButtonStyle(cornerRadius:))` | Edge-to-edge highlight; parent card uses `.clipShape(RoundedRectangle(...))`. |

---

## 6. Strict Anti-Patterns

1. **No raw `Menu` on the Notch or Big Board, and NEVER use `.menuStyle(.borderlessButton)` with `.overlay` labels.** Always use `NotchIconMenu` / `NotchPillMenu`.
2. **No bare `.buttonStyle(.plain)` or `.buttonStyle(.borderless)` without explicit hover & press handling.** Only custom-hover card views (`TabBar`, `DownloadCard`, `ClipCard`, `WindowGrid`) may use `.buttonStyle(.plain)` while implementing their own `.onHover` + `.contentShape(...)`.
3. **Never hand-roll `Capsule().fill(...)` or `Circle().fill(...)` + `.buttonStyle(HoverPlain())` for buttons/chips/rows.** Always use `NotchButtonStyle`, `NotchChipStyle`, `NotchMiniIconButton`, `NotchRowButtonStyle`, or `WindowChipStyle`.
4. **Never place `@State` directly inside a `ButtonStyle` struct.** Always delegate `makeBody(configuration:)` to a private child `View`.
5. **Never rely on macOS automatic `.help()` alone on sibling Notch header buttons.** Every sibling in that bar must use `HoverTag`.
6. **Clear hover state on teardown.** Attach `.onDisappear { hovered = false }`.
7. **Never allow button, chip, or badge text to wrap or truncate.** Enforce `.lineLimit(1).fixedSize()` (or `.glassButton(fullWidth: true)`), and `.layoutPriority(1)` on action groups beside variable-width text.
8. **Never cram 2+ action buttons inline beside a title/subtitle in a half-width Notch grid card.** Use a 2-row card layout.
9. **Single source of truth for Notch banner widths.** Derive both `IslandView.size` and `NotchController.bannerRect` from `IslandView.bannerWidth(...)`.
10. **Keep hover zoom gentle and non-overflowing.** Never apply hover scales above `1.06×` (circular mini icons), `1.025×` (pills/chips), or `1.015×` (cards), with `dampingFraction >= 0.84`.

---

## 7. Pre-Ship Verification Checklist

Before concluding any UI/feature task, run:

```bash
grep -rnE "\.buttonStyle\(\.(plain|borderless)\)|Menu\s*[\{\(]" Sources/
```

Verify that:
- Zero unstyled `.buttonStyle(.plain)` or `.buttonStyle(.borderless)` hits appear on clickable controls without custom `.onHover`.
- Zero raw `Menu` hits remain on Notch or Library surfaces.
- Universal build (`./build.sh`) succeeds with exit code `0` and zero compiler warnings in new or modified files.
