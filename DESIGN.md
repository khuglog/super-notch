# Super Notch Design System & UX/UI Consistency Spec

> Single Source of Truth implementation: [`Sources/DesignSystem.swift`](Sources/DesignSystem.swift).
> Every interactive control, menu, card, sub-tab, and dialog in Super Notch MUST follow this specification so the entire application feels cohesive across every tab, window, and future phase.

---

## 1. The Two Surfaces

Super Notch renders on two distinct macOS surfaces. Never mix visual tokens or interaction styles across surfaces without explicit intent:

1. **Notch Dark Glass Surface** (Expanded Notch, Compact Notch, Transient Banner, Floating Pinned Panels, Big Board Library)
   - High-contrast dark backdrop (`Color.black` / ultra-thin dark material).
   - White-alpha layers (`Color.white.opacity(...)`) + semantic tab `tint` accents.
   - Bouncy spring hover & press physics (`HoverAnim.bounce` / `HoverAnim.chrome`).
   - Floating `HoverTag` pill tooltips on Notch chrome instead of delayed native `.help()` where sibling buttons already use `HoverTag`.

2. **Native macOS Window Surface** (Unified Settings, Screenshot Annotation Editor, Menu Bar Power Popover, Battery History Window)
   - Adapts cleanly to Light & Dark mode via `.primary`, `.secondary`, `Color(nsColor: .windowBackgroundColor)`, `Color(nsColor: .controlBackgroundColor)`, and `Color.accentColor`.
   - Crisp, responsive `HoverAnim.window` (`easeOut(duration: 0.14)`) feedback without bouncy scale distortion on dense toolbars and form rows.
   - Native `.help(...)` tooltips for compact icon controls.

---

## 2. Core Tokens (`NotchTokens` & `HoverAnim`)

Defined in `Sources/DesignSystem.swift`:

### Geometry & Alpha Tokens (`NotchTokens`)
- **Top-right Icon Buttons & Menus** (`⚙`, `?`, `⋯`):
  - Hit target & visual diameter: `iconButtonSize = 30`
  - SF Symbol size: `iconSymbolSize = 13` (`.semibold` / `.bold`)
  - Fill opacity: `iconIdleFill = 0.06`, `iconHoverFill = 0.14`, `iconPressedFill = 0.22`
  - Hover border: `Color.white.opacity(iconHoverStroke = 0.22)`, `lineWidth: 1`
  - Scale: `iconHoverScale = 1.06`, `iconPressedScale = 0.94`
  - `HoverTag` vertical offset: `hoverTagOffsetY = 30`
- **Pill Buttons & Pill Menus** (`AirDrop`, `Sao chép`, `Xử lý`, `Chụp vùng`, `0s/3s/5s`):
  - Fill opacity (secondary): `pillIdleFill = 0.12`, `pillHoverFill = 0.20`, `pillPressedFill = 0.26`
  - Prominent fill: `tint ?? Color.accentColor` (+ `0.08` brightness on hover)
  - Hover border: `Color.white.opacity(pillHoverStroke = 0.20)`, `lineWidth: 1`
  - Scale: `pillHoverScale = 1.03` (`pillCompactHoverScale = 1.025`), `pillPressedScale = 0.96`
  - Disabled opacity: `0.45` (hover/press effects suppressed)
- **Cards**:
  - Corner radius: `cardCornerRadius = 14`, hover scale `cardHoverScale = 1.01`

### Animations (`HoverAnim`)
- `HoverAnim.bounce` = `.spring(response: 0.24, dampingFraction: 0.84)` — gentle, overshoot-free pill/card/icon hover feedback so elements stay safely inside the Notch clip bounds.
- `HoverAnim.chrome` = `.spring(response: 0.24, dampingFraction: 0.84)` — Notch tab bar & top-right circular chrome (`NotchIconButton`, `NotchIconMenu`).
- `HoverAnim.window` = `.easeOut(duration: 0.14)` — Settings, Screenshot Editor, and Menu Bar Popover controls.

### Typography
- Section/Card headers: `12.5–13pt`, `.semibold`.
- Sub-tab pills / banner / pill buttons: `10.5–11.5pt`, `.semibold`.
- Secondary hints & details: `10–11.5pt`, `.white.opacity(0.5–0.65)` (Notch) or `.secondary` (Windows).
- Numeric readouts, counters, pixel sizes, timers, CPU/battery %: **ALWAYS** apply `.monospacedDigit()`.

---

## 3. Mandatory Component & Interaction Matrix

Never re-invent ad-hoc hover/press styling when one of these primitives fits:

| UI Pattern | Surface | Required Component / Style | Key Rules |
| :--- | :--- | :--- | :--- |
| Top-right circular action (`⚙`, `?`) | Notch | `NotchIconButton` | `30×30` circle, `NotchIconChrome`, `HoverTag` underneath (`tagAlignment: .bottom` or `.bottomTrailing` on rightmost). |
| Top-right circular `Menu` (`⋯`) | Notch | `NotchIconMenu` | Uses `.menuStyle(.button)` + `NotchIconPressStyle` + `.menuIndicator(.hidden)` with identical chrome, hover scale, border, badge & `HoverTag` as `NotchIconButton`. |
| Primary / Secondary pill action | Notch / Library | `.buttonStyle(PillButton(prominent:tint:))` | Capsule fill, hover glow + subtle `1.03×` (`1.025×` compact) lift, press `0.96×`. |
| Pill dropdown `Menu` (`Xử lý`, `0s`) | Notch / Library | `NotchPillMenu` | Uses `.menuStyle(.button)` + `.buttonStyle(PillButton(...))` + `.menuIndicator(.hidden)` so AppKit renders cleanly without double-drawing labels. |
| Sub-tab switchers (`Chụp ảnh`/`Quay hình`, etc.) | Notch | `.buttonStyle(HoverPlain())` + tinted `Capsule()` | Active tab uses `tint.opacity(0.24)` fill + `tint.opacity(0.45)` stroke + `tint` foreground. |
| Interactive cards | Notch | `.hoverCard(tint:)` | `14pt` continuous rounded rect, hover stroke, gentle `1.01×` lift, subtle shadow without overflowing container. |
| Circular close / floating mini buttons / swatches | Both | `.buttonStyle(HoverPlain(scale: ...))` + explicit `.contentShape(...)` | Gentle `1.04–1.06×` scale on tiny circular icons, `1.02–1.03×` on chips/badges. |
| Draggable non-button chip (`Kéo ảnh`) | Window / Notch | `.hoverOutline(cornerRadius: 8)` | Border highlight without shifting layout during drag initiation. |
| Text buttons in native windows / dialogs | Window | `.glassButton(prominent:fullWidth:)` (`AdaptiveButtonStyle`) | Uses inner `AdaptiveButtonBody` view for `@State` hover, `.lineLimit(1).fixedSize()` by default (`fullWidth: true` fills horizontally without wrapping). |
| Compact icon button (`Undo`, `Redo`, `Trash`, `Reset`, `Reorder`, `Copy`) | Window | `.buttonStyle(WindowIconButtonStyle(size:cornerRadius:destructive:))` | Consistent `22–26pt` hit box, hover fill, `0.95×` press, disabled dimming. |
| Selectable toolbar icon (drawing tool, stroke width) | Window | `.buttonStyle(WindowSelectableIconStyle(selected:size:cornerRadius:subtleSelected:))` | Accent/subtle selected fill + hover highlight + `0.95×` press. |
| Full-width row / accordion / popover action row | Window | `.buttonStyle(WindowRowButtonStyle(cornerRadius:))` | Edge-to-edge highlight; parent card uses `.clipShape(RoundedRectangle(...))`. |
| Popover/dropdown selector in Settings | Window | Standard `Menu(...)` or `Picker` | Rely on AppKit/SwiftUI native macOS chrome in Settings forms. |

---

## 4. Strict Anti-Patterns

1. **No raw `Menu` on the Notch or Big Board, and NEVER use `.menuStyle(.borderlessButton)` with `.overlay` labels.** On macOS, `.menuStyle(.borderlessButton)` delegates label rendering to `NSPopUpButtonCell` which ignores `.opacity(0.001)` (causing double-rendered text/images) or shrinks shape labels to `6×14`. Always use `NotchIconMenu` / `NotchPillMenu` backed by `.menuStyle(.button)` + custom `ButtonStyle` + `.menuIndicator(.hidden)`.
2. **No bare `.buttonStyle(.plain)` or `.buttonStyle(.borderless)` without explicit hover & press handling.** Only full custom-hover card views (`TabBar`, `DownloadCard`, `ClipCard`, `WindowGrid`) may use `.buttonStyle(.plain)` while implementing their own `.onHover` + `.contentShape(...)`.
3. **Never place `@State` directly inside a `ButtonStyle` struct.** Always delegate `makeBody(configuration:)` to a private child `View` (`PillButtonBody`, `AdaptiveButtonBody`, etc.) so SwiftUI preserves hover state reliably across re-renders.
4. **Never rely on macOS automatic `.help()` alone on sibling Notch header buttons.** If siblings show `HoverTag`, every sibling button/menu in that bar must also use `HoverTag` with matching animation and alignment (`.bottomTrailing` for the rightmost item so the tag is not clipped by the Notch edge).
5. **Clear hover state on teardown.** Attach `.onDisappear { hovered = false }` so collapsing the Notch or closing a sheet never leaves stale hover highlights on re-open.
6. **Never drop labels from non-`.plain` / icon-only controls.** Provide `.accessibilityLabel(...)` or `.help(...)` and bilingual `L("Tiếng Việt", "English")` copy everywhere.
7. **Never allow button, chip, or badge text to wrap or truncate.** Every pill, chip, banner action, and window button label must enforce `.lineLimit(1).fixedSize()` (or `.glassButton(fullWidth: true)`), and `.layoutPriority(1)` on action button groups when placed beside variable-width text.
8. **Never cram 2+ action buttons inline beside a title/subtitle in a half-width Notch grid card.** Inside `2`-column Notch cards (`~328pt` wide), stack controls in a 2-row card layout (`Top: icon + title/detail`, `Bottom: aligned action buttons/chips`) so neither titles nor button labels clip.
9. **Single source of truth for Notch banner widths.** Derive both `IslandView.size` and `NotchController.bannerRect` hit-test geometry from `IslandView.bannerWidth(...)`.
10. **Keep hover zoom gentle and non-overflowing.** Never apply hover scales above `1.06×` (circular mini icons), `1.03×` (pills/chips), or `1.015×` (cards), and keep spring `dampingFraction >= 0.84` so hovered items never bulge outside the Notch container or collide with neighbors.

---

## 5. Pre-Ship Verification Checklist

Before concluding any UI/feature task, run:

```bash
grep -rnE "\.buttonStyle\(\.(plain|borderless)\)|Menu\s*[\{\(]" Sources/
```

Verify that:
- Zero unstyled `.buttonStyle(.plain)` or `.buttonStyle(.borderless)` hits appear on clickable controls without custom `.onHover`.
- Zero raw `Menu` hits remain on Notch or Library surfaces.
- Universal build (`./build.sh`) succeeds with exit code `0` and zero compiler warnings in new or modified files.
