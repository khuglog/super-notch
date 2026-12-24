# Super Notch Design System & UX/UI Consistency Spec

> Single Source of Truth implementation: [`Sources/DesignSystem.swift`](Sources/DesignSystem.swift).
> Every interactive control, menu, card, sub-tab, chip, row, and dialog in Super Notch MUST follow this specification so the entire application feels cohesive across every tab, window, and future phase.

---

## 1. The Two Surfaces

Super Notch renders on two distinct macOS surfaces. Never mix visual tokens or interaction styles across surfaces without explicit intent:

1. **Notch Dark Glass Surface** (Expanded Notch, Compact Notch, Transient Banner, Floating Pinned Panels, Floating Clipboard Panel, Floating Music Player, Selection Assist Pill, Window Snap Drop Tray, Big Board Library)
   - High-contrast dark backdrop (`Color.black` / ultra-thin dark material).
   - Minimalist monochrome white-alpha layers (`Color.white.opacity(...)`) + strict 5-role `NotchPalette` semantics.
   - Responsive spring hover & press physics (`HoverAnim.interactive`) with subtle rim highlights and soft glow.
   - Floating `HoverTag` pill tooltips on Notch chrome instead of delayed native `.help()` where sibling buttons already use `HoverTag`.

2. **Native macOS Window Surface** (Unified Settings, Screenshot Annotation Editor, Menu Bar Power Popover, Battery History Window, Cleaner Detail Window, Updates)
   - Adapts cleanly to Light & Dark mode via `.primary`, `.secondary`, `Color(nsColor: .windowBackgroundColor)`, `Color(nsColor: .controlBackgroundColor)`, and `Color.accentColor`.
   - Crisp, non-bouncy `HoverAnim.micro` (`easeOut(duration: 0.14)`) feedback without bouncy scale distortion on dense toolbars and form rows.
   - Native `.help(...)` tooltips for compact icon controls.

---

## 1.5. Semantic Color System (`NotchPalette`)

Color across Super Notch follows **Apple HIG (macOS Color, Dark Mode & App Accent Color)**, the **60-30-10 Proportion Rule**, and **WCAG AA/AAA dark-surface contrast**:

| Proportion / Role | Notch Token | Window Token | Exact Permitted Meaning |
| :--- | :--- | :--- | :--- |
| **60% Base Canvas** | `#000000` hardware glass | `NSColor.windowBackgroundColor` | Primary notch/window backdrop for maximum focus. |
| **30% Structural Chrome** | `NotchPalette.neutral` (`.white` + alpha) | `.primary`, `.secondary`, `.tertiary` | Card fills (`0.07`), inactive tabs/chips/rows, secondary glass pills, card header icons, labels, and calm toasts (`⌘X` Cut, Unplugged `> 20%`, Display OSD, Copy body text). |
| **10% Interactive Accent** | `NotchPalette.accent` (`Color.accentColor`) | `Color.accentColor` | **One unified accent** across the whole app (adapts to macOS System Settings Accent Color): active tab pill, active sub-tabs, active chips, active list rows, Primary/Tinted CTAs, sliders, Window target slots, Download bar, Handoff/Continuity, Updates, Disk bar (`<= 88%`), CPU/RAM live load (`< 70%`). |
| **Semantic Positive** | `NotchPalette.positive` (`#30D158`) | `NotchPalette.positive` | Active charging / plugged in / full battery, Battery Level & Plugged charts, Online network, Connected dot, Granted permission, Thermal Normal, Live PiP dot, confirmation checkmarks. |
| **Semantic Warning** | `NotchPalette.warning` (`#FF9F0A`) | `NotchPalette.warning` | Low battery (`11–20%`), Paused charge limit, Thermal Warm/Hot, CPU/RAM `70–89%`, App energy `1.5–4.9 W`, Disk `> 88%`, Battery Temp chart, Old/Orphaned/System items, Active holds (Timer, Keep Awake, LPM, Keyboard Lock, Paste Stack, Recording Paused, Private Vault, Missing Permission, Hotkey conflict). |
| **Semantic Destructive / Live** | `NotchPalette.destructive` (`#FF453A`) | `NotchPalette.destructive` | Live screen recording & Mic waveform, Critical battery (`<= 10%`), Thermal Critical, CPU/RAM `>= 90%`, App energy `>= 5 W`, Offline network, Destructive actions (Delete, Clear, Uninstall, Stop, Quit). |

- **WCAG AAA Dark-Glass Legibility Rule**: On Notch dark-glass accent surfaces (`NotchChipStyle` selected, `NotchButtonStyle(.tinted)`), labels stay crisp `.white` while the capsule fill (`accent.opacity(0.20–0.26)`) and rim (`accent.opacity(0.45–0.68)`) carry the Accent color so text never sinks into `#000000`.
- **Unified Battery Color (`NotchPalette.batteryColor`)**: Paused Limit → `warning`, Charging/Plugged → `positive`, `<= 10%` → `destructive`, `<= 20%` → `warning`, `> 20%` discharging → neutral (`onNotch ? .white : .primary`).
- **Explicit Data-Color Exceptions**: Color Picker & clipboard swatches, code syntax highlighting tokens, `DisplayTintPreset.swatchColor` preview dots, user-configurable `AlertColorPreset` & `powerAlertRow` accent, screenshot editor drawing ink swatches, app icons, and album artwork.

---

## 2. The 5-Tier Button & Control Hierarchy

Never hand-roll ad-hoc `Capsule().fill(...)` + `.buttonStyle(HoverPlain())` buttons. Choose the exact tier that matches the control's semantic weight:

| Tier | Intent | Notch Surface | Native Window Surface | Rules |
| :--- | :--- | :--- | :--- | :--- |
| **1. Primary CTA** | Main action in a card, banner, or bar (max **1** per group) | `NotchButtonStyle(.primary, tint:)` / `PillButton(prominent: true)` / `NotchPillMenu(prominent: true)` | `.glassButton(prominent: true)` | Unified `NotchPalette.accent` fill (or explicit semantic `tint`), bright rim, hover glow, white label. |
| **2. Tinted (Soft Accent)** | Secondary important action (`Edit Latest`, `Expand Chart`, `Top Up`) | `NotchButtonStyle(.tinted, tint:)` / `NotchPillMenu(tier: .tinted, tint:)` | `WindowChipStyle(selected: true, tint:)` | Translucent `accent.opacity(0.20 → 0.34)` fill, `accent` border, crisp `.white` label on default/accent tint (or explicit semantic `tint` foreground). |
| **3. Secondary (Neutral Glass)** | Standard neutral action (`Reset`, `Cancel`, `Open`, `Copy`) | `NotchButtonStyle(.secondary)` / `PillButton()` / `NotchPillMenu()` | `.glassButton()` | Translucent white/primary glass, subtle hairline border, no loud color. |
| **4. Destructive** | Irreversible / stop / delete actions (`Delete`, `Stop Recording`, `Clear`) | `NotchButtonStyle(.destructive)` (soft red) or `.destructivePrimary` (solid red, e.g. Stop) | `.glassButton(prominent: ..., destructive: true)` / `WindowIconButtonStyle(destructive: true)` | Soft red glass by default; solid red only for active Stop/Confirm alerts. |
| **5. Subtle (Chips, Icons, Rows)** | **5a** Toggle/filter/preset chips<br>**5b** Notch header chrome<br>**5c** Mini icon buttons (incl. floating overlays)<br>**5d** Selectable list rows | **5a** `NotchChipStyle(selected:tint:size:fixedWidth:)`<br>**5b** `NotchIconButton` / `NotchIconMenu`<br>**5c** `NotchMiniIconButton(tint:prominent:overlay:)`<br>**5d** `NotchRowButtonStyle(selected:tint:)` | **5a** `WindowChipStyle(selected:tint:compact:)`<br>**5c** `WindowIconButtonStyle` / `WindowSelectableIconStyle`<br>**5d** `WindowRowButtonStyle` | Always preserve `.onDisappear { hovered = false }` and `.contentShape(...)`. |

### 3-Step Sizing Scale (`NotchControlSize`)
- **`.regular`**: `11.5pt` `.semibold`, padding `11 × 5.5` — primary bar actions, Library & Banner CTAs.
- **`.compact`**: `10.5pt` `.semibold`, padding `9 × 4.5` — inside 2-column Notch cards, sub-tabs, filter chips, compact menus.
- **`.micro`**: `10pt` `.semibold`, padding `7.5 × 3.5` — dense inline presets (`60Hz`, `90°`, Warm Tint presets, `Top Up`).

---

## 3. Unified 4-Curve Motion System (`HoverAnim`)

Never write ad-hoc `.spring(...)` or `.easeInOut(duration: ...)` inline on controls. Always use one of the four curves in `Sources/DesignSystem.swift` (three for controls, one for the header drop):

1. **`HoverAnim.micro`** (`Animation.easeOut(duration: 0.14)`)
   - Native macOS window hover/press states, Notch list rows (`NotchRowButtonStyle`), floating overlay toolbar reveal (`PinnedScreenshotWindow`, `DisplayPiPWindow`, `RecordingOverlays`).
2. **`HoverAnim.interactive`** (`Animation.spring(response: 0.22, dampingFraction: 0.84)`)
   - Every Notch button (`NotchButtonStyle`, `NotchChipStyle`, `NotchMiniIconButton`, `NotchIconButton`, `NotchIconMenu`, `HoverCard`, `HoverPop`, `HoverPlain`).
   - Alias compatibility: `HoverAnim.bounce` and `HoverAnim.chrome` point to `HoverAnim.interactive`.
3. **`HoverAnim.layout`** (`Animation.spring(response: 0.30, dampingFraction: 0.86)`)
   - Structural transitions: `NotchSubTabBar`, `ClipChips`, `ShelfChips`, `LibraryView` tab switches, the header's accessory swap, and the horizontal travel of the flying tab icon.
4. **`HoverAnim.drop`** (`Animation.spring(response: 0.36, dampingFraction: 0.62)`)
   - **A short, closed list of uses**: the vertical drop of the chosen tab's title from its wing icon into the heading on row 2 (the previous title shrinks back into its icon), the pop of the accent ring behind the chosen wing icon, and, as the one allowed exception outside the header, the pop of the checkmark on the last step of the Welcome window (section 4.7). The small overshoot is the point of the curve; never use it for hover, press, layout or fades. Horizontal travel uses `layout` so a long flight from the far right wing cannot overshoot past the content edge.

---

## 4. Core Tokens (`NotchTokens`)

Defined in `Sources/DesignSystem.swift`:
- **Round Icon Buttons & Menus** (`NotchIconButton`, `NotchIconMenu`; `⚙`, `⋯` in the header wing):
  - Default hit target & visual diameter: `iconButtonSize = 30`, SF Symbol `13pt` (`.bold`). `size:` sets the visible diameter (the wing strip uses `26`, same as the tab circles) and `hitSize:` the hit area (the wing strip uses 30 wide × full strip height).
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

## 4.5. The Notch Header: Wings, Spotlight Row, Accessory Contract

The expanded notch header is two rows (`Sources/NotchHeader.swift`). Row 1 uses the black band beside the physical notch; row 2 gives the chosen tab the spotlight.

**Row 1, the wings.** Height = `notchHeight` (30 without a physical notch, starting at the old top inset 8/10), flush with the top of the screen. Laid out like the macOS menu bar and balanced 6 | 6: the left wing starts at the left edge (leading aligned) with permanent tabs 1–6, and the dynamic Music tab appears right after tab 6, on the notch side, so nothing else moves. The right wing is flush with the right edge (trailing aligned): tabs 7–0, a thin divider (white `0.14`, in a 9 pt gap), then `⚙` and `⋯` (keep the update / permission badge on `⋯`). Any free space ends up next to the notch, never less than 8 pt. Tips for the current tab are the first item of the `⋯` menu, not a button. The gear and the menu's Settings… item open the Settings page of the current tab (`Tab.settingsCard`).
- Slot width is one computed value for every tab: `min(36, wing / 7, (wing − 71) / 4)` with `wing = (expandedWidth − notchWidth) / 2 − 16 − 8`. It lives in the pure `NotchWingLayout` struct (tested for notch widths 126…230 pt at body 700, and 700 / 480 without a notch; every slot ≥ 28 pt). Never hard-code a wing icon position.
- Visible circle `26 pt`, symbol `13 pt`; the hit area is the whole slot × the full strip height, so a pointer pushed against the screen edge still hits.
- No physical notch (floating pill, attached): same two rows and alignment with no notch gap, strip height 30, also valid at `expandedWidth` 480.
- Each wing icon keeps a `HoverTag` (name + shortcut) below it, aligned leading / trailing at the outer ends so it is never cut, above the content (`zIndex`), plus accessibility labels and the `.isSelected` trait.

**Chosen tab in the wing.** Its icon never leaves the slot: the icon turns white and an accent glass ring (`accent 0.30` fill, `0.70` rim, soft accent glow) pops in behind it with `HoverAnim.drop`. Clicking the chosen slot does nothing.

**Row 2, the heading row.** `[tab title] │ [that tab's header accessory]`. Only the title drops here, out of the chosen wing icon. The heading is a title, not a control: white 14 pt bold rounded text, no icon, no fill and no rim, then a 1 pt divider (white `0.18`, 16 pt tall) before the accessory. It must never look like a chip, because the accessory's selected sub-tab chip (accent glass) sits right next to it. VoiceOver reads it as a header. While `m.recording != nil` the heading is hidden to make room (the lit wing icon still shows the tab, and its hover tag shows the name), the `RecordingBadge` sits at the trailing end and, if the microphone is denied, a `NotchMiniIconButton("mic.slash.fill")` requests it.

**Accessory contract.** *A hub never draws its own sub-tab row; it supplies a header accessory.* Each hub exposes a small `…HeaderAccessory` view (sub-tab bar via `NotchSubTabBar`, then its chips, status, buttons) that row 2 renders for the current tab; the hub body starts directly with its content. Rules:
- Sub-tab state shared between the accessory and the hub lives in the model or `@AppStorage`, never in the hub's local `@State`.
- Everything in row 2 must fit in 668 pt in Vietnamese. Shorten accessories (display name max 12 characters, drop the shortcut hint or the free-space badge with `ViewThatFits`), **never sub-tab labels**. Row 2 is a fixed 28 pt tall so switching tabs never changes its height.
- Embedded surfaces without the header (the Big Board) render the accessory themselves above the hub (`TranslateView(showsSubTabs: true)`).

**Motion.** Changing `m.tab` (click, number keys, `⌃⇧` shortcuts, file drag) animates in the header, not in the button: the chosen wing icon lights up in place, its title grows out of the icon and drops into the heading (vertical `HoverAnim.drop`, horizontal `HoverAnim.layout`, from 35 % scale and transparent), the previous title shrinks back into its own icon and fades with `HoverAnim.micro`, and the tab's accessory fades / slides in with `HoverAnim.layout`. Titles are one flying layer positioned from `NotchWingLayout.titleOrigin`, so a title can never be clipped mid-flight and nothing flashes when the notch opens or the panel changes height. With *Reduce Motion* titles do not travel and the ring does not bounce: a plain cross-fade with `HoverAnim.micro`.

---

## 4.6. Feature Toggles (`FeatureCenter`)

Each of the 11 notch blocks (`Feature`, raw values equal to `Tab`) can be switched off in Settings → Features. Source of truth: `FeatureCenter.shared` (`@Published enabled`, UserDefaults `feature.<raw>.enabled`, default on). Pure rules live in `FeatureRules`; background work starts and stops in `FeatureLifecycle`. UI rules:
- **Observe, never copy.** Any view that shows or links to a block holds `@ObservedObject FeatureCenter.shared` and reads `isEnabled(_:)` / `enabled`, so it updates live. Never cache the enabled set in `@State`.
- **Turn on only through `FeatureCenter.shared.set(_:enabled:)`**. In Settings and Tips the view that changes animates itself (`.animation(HoverAnim.micro, value:)` on the card, the Tips topic header, and the Settings page content keyed on `features.enabled`), so the call is not wrapped in `withAnimation`, which would push the curve onto every other view observing `FeatureCenter`. Entry points with no view of their own to animate (notch ⋯ menu) may still wrap it in `withAnimation(HoverAnim.micro)`. The set refuses to turn off the last permanent (non-Music) block: lock that toggle (`.disabled`) and give it the `.help` text "Cần giữ ít nhất một chức năng". Pin & Power is core and has no switch.
- **Never hard-code the tab count or order.** The wings are built from `NotchWingLayout.split` over `FeatureRules.visibleTabs`; keys, tips, menus and pickers filter by `FeatureCenter` too.
- **Every entry point to an off block shows the off state.** It is either hidden, or it stays visible with "Đang tắt" / "Off" plus a **Bật / Turn on** button, and it must never start the block's work. Where the off state shows up:

| Where | Component | Rules |
| :--- | :--- | :--- |
| Settings → Features (card grid) | `FeatureToggleGrid` / `FeatureToggleCard` | 2 columns of `softCard(cornerRadius: 12)` buttons with `WindowRowButtonStyle(cornerRadius: 12)` and an overlaid `Toggle(.switch, .small)`. Icon tile `34 pt`, accent `0.16` fill when on. An off card is `opacity(0.55)`. The whole card toggles. VoiceOver sees one control per card (the card button with its On / Off value); the overlaid toggle is `accessibilityHidden`. Each card has the scroll id `FeatureToggleGrid.cardID(_:)` and a 2 pt accent rim while highlighted. |
| Settings → Features (background group) | `BackgroundFeaturesCard` | Inside `sectionCard(.backgroundFeatures)`, the standard Settings card with its 12.5 pt semibold title (no separate uppercase label). Rows are an icon tile plus the shared file-level `settingToggleRow(_:subtitle:note:isOn:)`, separated by `Divider().padding(.leading, 50)`, and bind straight to the existing preference keys. |
| Top of a block's own Settings page | `FeatureOffBanner` | Warning-tinted strip (`NotchPalette.warning` at `0.07` fill, `0.28` rim, `pause.circle` icon) with `.glassButton(prominent: true)` **Bật** at the trailing end, `.layoutPriority(1)`. A card owned by another block than its page (Pomodoro & Eye Break on the Notes & Calendar page) gets its own `FeatureOffBanner(feature:scoped: true)` right above it, titled "<Block> đang tắt". |
| Settings search results | `FeatureOffTag` + `WindowChipStyle(selected: true, compact: true)` | Static grey "Đang tắt" capsule, then a compact accent **Bật** chip. The result stays openable. A result whose card is hidden while its block is off (`SettingsCard.hidesWhenOff`: Keep Awake) opens Settings → Features and highlights that block's card instead. |
| Tips window | `TipsView.topicHeader` | Header of the topic card: icon and title, then "· Đang tắt" / "· Off" in `.secondary`, with a plain `.glassButton()` **Bật** at the trailing end (`.lineLimit(1).fixedSize()`, `.help` "Bật lại …"). The topic chip in the picker dims to `0.4` and reads "Đang tắt" to VoiceOver. Driven by the pure `TipTopic.offFeature(enabled:)`. |
| Notch ⋯ menu | `blockLabel(_:_:on:)` | Menu item label gets the suffix " · Đang tắt" / " · Off"; choosing it turns the block on, then opens it. |
- Counters ("Đang bật 9/11" in Settings, "Đã chọn 9/11" in the Welcome) always use `.monospacedDigit()`. The Settings one is `FeatureCountBadge`, a `Capsule` with `.contentTransition(.numericText())`.
- Turning a block off never deletes data or the block's own preferences; copy must say the settings are kept.

---

## 4.7. The Welcome Window

First-run window (`Sources/WelcomeWindow.swift`), also reopened from Tips → "Xem lại màn chào" at step 1. A native-window surface (section 1, surface 2): fixed **720 × 540** `Panel` (never resizable, centred on first open), `Color(nsColor: .windowBackgroundColor)` base, content padding `36` horizontal, `40` top (clears the traffic lights), `24` bottom.
- **Flow (4 steps)**: Chào mừng → Chức năng → Quyền → Sẵn sàng. State lives in `WelcomeModel` (`step`, `draft`, `baseline`). The feature choice is a draft and is written to `FeatureCenter.apply(_:)` only on **Next** at step 2 (closing early keeps the current state). Only the user's own changes are applied: `baseline` is the state the draft started from, and Next applies `(center.enabled − turned off) ∪ turned on`, so a block switched in Settings while the window is open is not overwritten. After the commit `draft` and `baseline` are reset to the real `center.enabled`, and step 4 reads the model's `center`, so steps 3 and 4 always show what is really on. `WelcomeFlow.claimFirstRun` decides whether a launch shows it; upgraders never see it.
- **Progress bar**: four numbered labels joined by 1 pt rules (current = solid accent circle with white number, passed = accent check on a tinted circle, upcoming = hairline circle, dimmed). One `accessibilityLabel` ("Step n of 4: …"); numbers use `.monospacedDigit()`.
- **Footer**: **Quay lại / Back** `.glassButton()` at the leading edge (hidden, not removed, on step 1 so nothing shifts), then the primary at the trailing edge: `.glassButton(prominent: true)` with `.keyboardShortcut(.defaultAction)` (Enter). The last step adds a secondary "Mở thử tai thỏ". One primary per step.
- **Step 2 (features)**: preset chips `WindowChipStyle(selected:)` ("Đầy đủ" = all 11, "Gọn nhẹ" = `Feature.lightPreset`; no chip lit when custom, from the pure `WelcomePreset.detect`), a 4-column grid of `WelcomeFeatureCard` (`WindowRowButtonStyle(cornerRadius: 12)`, icon tile, title, one-line `welcomeBlurb`, check or empty circle in the corner; deselected = `opacity(0.5)`). Deselecting the last permanent block is blocked: the card nudges `6 pt` (`HoverAnim.micro`, skipped under Reduce Motion) and the counter is swapped for a warning hint for two seconds.
- **Step 3 (permissions)**: lists only `FeatureRules.requiredPermissions(draft)`; nothing needed shows the empty state "Không cần cấp quyền nào cho lựa chọn của bạn." Permission polling runs only while this step is on screen (`WelcomeModel.setMonitoring`), balanced on close.
- **Step 4 (ready)**: `WelcomeReadyCheck` (`NotchPalette.positive` tick over a soft radial glow) and `WelcomeCenteredFlow`, a wrapping `Layout` of centred `WelcomeFeatureTag` chips for the enabled blocks.
- **Motion**: steps cross-slide `18 pt` in the travel direction with `HoverAnim.layout`; with *Reduce Motion* a plain fade. Chips and cards use `HoverAnim.micro`. The tick's pop is the only `HoverAnim.drop` use outside the notch header (see the note in section 3); it appears instantly with Reduce Motion.
- **Testability**: the view takes `liveMonitoring:` and `animates:` so snapshots are deterministic. Pure rules (`WelcomePreset`, `WelcomeFlow`, `FeatureRules`) are small enough to check by compiling all sources with a throw-away `@main` (a local-only procedure; the repo has no test target).
- Same rules as everywhere: `L("Việt","English")` for every string, `.lineLimit(1).fixedSize()` on every button label, `.monospacedDigit()` on every counter, no raw `.buttonStyle(.plain)` or `Menu`.

---

## 4.8. Big Board Roomy Layout (Translate / Dictionary / Currency)

The Big Board (`LibraryView`) reuses the notch's `TranslateView`, `DictionaryNotchView` and `CurrencyNotchView`. It sets `.environment(\.roomyLayout, true)` on them, and each view then switches to a layout that fills the resizable window (820 × 460 up to full screen). With `roomyLayout` false (the default) they render the exact notch layout, so never change the notch path when you edit the roomy one. Shared primitives live in `Sources/DesignSystem.swift`:
- **`BigBoardMetrics`**: `spacing 12` between every block (sub-tab row, input, card, action bar), `inputHeight 36`, `cardRadius 14`, `inset 14`, body text `15 pt` with `lineSpacing 4`, icon buttons `28 pt` (`NotchMiniIconButton`, symbol `12 pt`), readable text column `680 pt`.
- **`.bigBoardCard(tint:hover:)`**: the one card style. White `0.055` fill with a `0.09` rim, or accent `0.13` / `0.30` when tinted (translation output, currency result). `hover: true` adds `hoverOutline` for areas you type in or read from.
- **`.bigBoardField()`**: a full-width 36 pt glass capsule input. Its trailing controls sit inside it (clear `xmark`, **Tra từ** primary pill, the target-currency `NotchPillMenu`).
- **`BigBoardEmptyState(symbol:title:subtitle:extra:)`**: the one empty, not-found and hint pattern, centred in its card: an icon in a 48 pt soft circle, a 14 pt semibold title, a 12 pt muted subtitle, then optional chips or a button.
- **Translate**: the two panes fill the remaining height and the action bar is pinned at the bottom. The `→` sits in a 40 pt gutter, vertically centred. The target language is a `NotchPillMenu`. **Dịch** is the primary button unless **Thay chỗ chọn** is shown. The empty output shows `character.bubble` with "Bản dịch sẽ hiện ở đây".
- **Dictionary**: the headword is 22 pt bold with a 14 pt phonetic on the same baseline. Speak, copy and open in Dictionary.app are on the right of the headword row. The definition is 14 pt in a column capped at 680 pt, with the ORIGIN / PHRASES / DERIVATIVES sections split into paragraphs.
- **Currency**: the result is one centred block: source amount 15 pt, converted amount 40 pt rounded bold, the rate, then a 4-column grid of the same amount in the other quick currencies (`NotchRowButtonStyle`; a click makes that currency the target). The card's bottom bar has the rate status and refresh on the leading side and **Sao chép** (primary) at the trailing side. All numbers use `.monospacedDigit()`.

---

## 5. Mandatory Component & Interaction Matrix

| UI Pattern | Surface | Required Component / Style | Key Rules |
| :--- | :--- | :--- | :--- |
| Header wing circular action (`⚙`) | Notch | `NotchIconButton(size:hitSize:)` | `26` circle inside a `30 × strip height` hit area, `NotchIconChrome`, `HoverTag` underneath (`tagAlignment: .bottom`). |
| Header wing circular `Menu` (`⋯`, first item "Tips for this tab") | Notch | `NotchIconMenu(size:hitSize:)` | Uses `.menuStyle(.button)` + `NotchIconPressStyle` + `.menuIndicator(.hidden)` with identical chrome & `HoverTag` (`.bottomTrailing`, rightmost). |
| Tab slot in a wing | Notch | `NotchHeader` (`WingSlotStyle`) | See section 4.5. Never a `NotchChipStyle` or hand-rolled capsule. |
| Hub header accessory | Notch | `…HeaderAccessory` view | See section 4.5. A hub never draws its own sub-tab row. |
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
| Feature on / off card, off-state banner, "Đang tắt" tag | Window | `FeatureToggleCard`, `FeatureOffBanner`, `FeatureOffTag` | See section 4.6. Off entry points show "Đang tắt" + **Bật**, never start the block's work. |
| First-run step (progress, footer, feature cards) | Window | `WelcomeView` | See section 4.7. One primary `.glassButton(prominent: true)` per step, fixed 720 × 540. |

---

## 6. Strict Anti-Patterns

1. **No raw `Menu` on the Notch or Big Board, and NEVER use `.menuStyle(.borderlessButton)` with `.overlay` labels.** Always use `NotchIconMenu` / `NotchPillMenu`.
2. **No bare `.buttonStyle(.plain)` or `.buttonStyle(.borderless)` without explicit hover & press handling.** Only custom-hover card views (`DownloadCard`, `ClipCard`, `WindowGrid`) and the `NotchHeader` wing slots may use `.buttonStyle(.plain)` while implementing their own `.onHover` + `.contentShape(...)`.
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
- Anything that shows or opens a feature block handles the off state (section 4.6) and updates live from `FeatureCenter`.
- Universal build (`./build.sh`) succeeds with exit code `0` and zero compiler warnings in new or modified files.
