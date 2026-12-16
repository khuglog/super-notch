# Feature Toggles + New Welcome Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let users switch each of the 11 notch feature blocks on/off. A block that is off disappears from the notch and stops all of its background work. Also rebuild the first-run Welcome window as a polished 4-step flow that includes picking features.

**Architecture:** A new `FeatureCenter` (ObservableObject, UserDefaults-backed) is the single source of truth. Pure rules (`FeatureRules`, `NotchWingLayout.split`, `HotAction.feature`, `Transient.feature`) decide visibility, fallbacks and gating. Each background service gets `start()/stop()` (adding them where missing) and follows `FeatureCenter.$enabled` through Combine, so changes apply live without relaunching.

**Tech Stack:** Swift 5 mode, SwiftUI + AppKit, macOS 14+, Combine, built with `./build.sh` (raw `swiftc`, universal binary).

**Spec:** `docs/superpowers/specs/2026-12-17-feature-toggles-design.md` (Vietnamese). Read it first. Sections are referenced below as §n.

## Global Constraints

- Follow `AGENTS.md` and `DESIGN.md`. Reuse the `Sources/DesignSystem.swift` primitives: `NotchButtonStyle`, `.glassButton(prominent:fullWidth:destructive:)`, `WindowChipStyle`, `WindowRowButtonStyle`, `.hoverCard(tint:)`, `softCard`, `HoverAnim.micro/interactive/layout/drop`.
- No raw `.buttonStyle(.plain|.borderless)` and no raw `Menu`. Before finishing any UI task, run `grep -rnE "\.buttonStyle\(\.(plain|borderless)\)|Menu\s*[\{\(]" Sources/` and confirm no new hits.
- Every user-visible string is `L("Tiếng Việt", "English")`. Every counter or number uses `.monospacedDigit()`. Pill, chip and button text uses `.lineLimit(1).fixedSize()`.
- macOS 14.0+, `-swift-version 5`. New and edited code must compile warning-free.
- `HotAction` Carbon ids are `allCases` index + 1: never insert a case in the middle.
- Code comments are written in Vietnamese, matching the file around them.
- UserDefaults keys:
  - `feature.<rawValue>.enabled` (Bool, default true).
  - `handoffEnabled` (Bool, default true).
- Invariant: at least one non-media feature stays enabled. Media does not count.
- Turning a block off never deletes user data or that block's own prefs.
- Git:
  - Work on branch `feature-toggles`.
  - Commit with explicit paths only (`git add -- <paths>`), never `git add -A`. Some files in the working tree belong to other work.
  - Never push. Commit messages end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Test Harness (used by every task)

The repo has no test target. Pure logic is tested by compiling **all app sources** with a custom `@main` file, using a throw-away HOME:

```bash
T=/private/tmp/claude-501/s/255299539160/scratchpad
$T/tools/runmain.sh /Users/hunghobo/Developer/super-notch $T/tests/<Name>.swift
```

- The harness file defines `@main struct ZZ { @MainActor static func main() { … } }`.
- It prints `PASS`/`FAIL` lines and ends with `ALL PASS` or `<n> FAILED`.
- See `$T/tests/WingLayout.before.swift` for the established style; it is the previous wing-layout test.
- A failed harness build prints `HARNESS BUILD FAILED`.

App build check for each task, using arm64 only for speed (the final task runs the full `./build.sh`):

```bash
cd /Users/hunghobo/Developer/super-notch && ./build.sh 2>&1 | grep -E "error:|warning:" ; echo done
```

## Review Focus

1. **The block for the tab that is open gets turned off while the notch is expanded.** The notch switches at once to the fallback tab; it must not show an empty body. Test: Task 3, `turnOffOpenTabFallsBack`.
2. **Capture is turned off mid-recording, or Focus is turned off while a timer or Pomodoro runs.** The recording stops and is saved as if Stop were pressed. The timer and Pomodoro reset, with no "done" toast later. Test: Task 6 manual check M6.2.
3. **The saved default tab (`defaultTab`) or `lastPermanentTab` points to a block that is off.** Opening the notch goes to the first enabled tab. Test: Task 1, `fallbackSkipsDisabled`.
4. **Clipboard is turned off while Paste Stack is active or the Private vault is unlocked.** Paste Stack stops and the vault locks. Copying from Capture still reaches the system pasteboard. Test: Task 5 manual check M5.3.
5. **A block is re-enabled after being off.** Its services restart, its hotkeys re-register and its tab reappears, all without relaunching. Test: Task 4, `reenableRestoresHotkeys`; Task 5/6 manual re-enable checks.

---

### Task 0: Prepare branch (needs owner OK, done by controller)

- [ ] **Step 1:** With the owner's approval, commit the current tested working-tree work to `main` with explicit paths. That work is the battery fixes and the Cascade window layout (`Sources/{Clipboard,FloatingPlayerWindow,Handoff,Hotkeys,Permissions,PowerManager,PowerMenuBarController,PowerNotchHubView,PowerServices,ScreenActivity,UnifiedSettingsView,Windows,main}.swift` and `docs/superpowers/`). Do not include `promo-video/`.
- [ ] **Step 2:** `git switch -c feature-toggles`.

---

### Task 1: Feature model, rules and FeatureCenter

**Files:**
- Create: `Sources/FeatureCenter.swift`
- Test: `$T/tests/Features.swift`

**Interfaces — Produces:**
```swift
enum Feature: String, CaseIterable, Identifiable {        // raw values == Tab raw values
    case media, shelf, clipboard, capture, notes, translate, timer, windows, display, system, cleaner
    init(tab: Tab); var tab: Tab
    var title: String { tab.title }; var symbol: String { tab.symbol }
    var blurb: String            // one line, what it does (L(...))
    var backgroundNote: String   // one line, what runs in background when on (L(...))
    static let lightPreset: Set<Feature>   // [.shelf, .clipboard, .capture, .timer]
    static var permanent: [Feature]        // allCases minus .media, in Tab.permanentTabs order
}
enum FeatureRules {
    static func canDisable(_ f: Feature, enabled: Set<Feature>) -> Bool
    static func normalized(_ s: Set<Feature>) -> Set<Feature>          // if no permanent feature left, adds .shelf
    static func visibleTabs(enabled: Set<Feature>, mediaShowing: Bool) -> [Tab]   // [.media]? + enabled permanent tabs in order
    static func fallbackTab(preferred: Tab?, last: Tab, enabled: Set<Feature>) -> Tab
    static func requiredPermissions(_ s: Set<Feature>) -> [PermissionKind]  // ordered: .accessibility, .screenRecording, .calendar
}
@MainActor final class FeatureCenter: ObservableObject {
    static let shared: FeatureCenter
    @Published private(set) var enabled: Set<Feature>
    func isEnabled(_ f: Feature) -> Bool
    func isEnabled(tab: Tab) -> Bool
    func set(_ f: Feature, enabled on: Bool)    // no-op when turning off and !canDisable
    func apply(_ s: Set<Feature>)               // writes normalized(s)
    var enabledCount: Int; var permanentEnabledCount: Int
}
extension Prefs { static var handoffEnabled: Bool }   // key "handoffEnabled", default true
```
- `requiredPermissions` mapping:
  - `.accessibility` if any of translate, windows, shelf or clipboard is on.
  - `.screenRecording` if capture is on.
  - `.calendar` if notes is on.
- `fallbackTab` order: `preferred` if enabled, else `last` if enabled, else the first enabled permanent tab. Media counts as enabled only when passed as preferred and enabled.

- [ ] **Step 1: Write the failing test** `$T/tests/Features.swift` with these checks:
  - `canDisableLastPermanent`: `canDisable(.shelf, enabled: [.shelf, .media]) == false`; `canDisable(.media, enabled: [.shelf, .media]) == true`; `canDisable(.shelf, enabled: [.shelf, .clipboard]) == true`.
  - `normalizedAddsShelf`: `normalized([.media]) == [.media, .shelf]`; `normalized([]) == [.shelf]`.
  - `visibleOrder`: `visibleTabs(enabled: [.cleaner, .shelf, .media], mediaShowing: true) == [.media, .shelf, .cleaner]`; with `mediaShowing: false` it is `[.shelf, .cleaner]`; with media disabled and `mediaShowing: true` it is `[.shelf, .cleaner]`.
  - `fallbackSkipsDisabled`: `fallbackTab(preferred: .capture, last: .notes, enabled: [.shelf, .notes]) == .notes`; `fallbackTab(preferred: .capture, last: .capture, enabled: [.timer, .windows]) == .timer`.
  - `permissionsForPreset`: `requiredPermissions(Feature.lightPreset) == [.accessibility, .screenRecording]`; `requiredPermissions([.timer]) == []`.
  - `centerPersists`: build a `FeatureCenter` with a fresh `UserDefaults(suiteName:)`, then `set(.capture, enabled: false)`; a new center on the same defaults has `!isEnabled(.capture)`, and the key `feature.capture.enabled` is `false`. To allow this, give FeatureCenter an internal `init(defaults: UserDefaults)`; `shared` uses `.standard`.
- [ ] **Step 2:** Run the harness. Expected: `HARNESS BUILD FAILED` (types missing).
- [ ] **Step 3:** Implement `Sources/FeatureCenter.swift` per Interfaces. Write `blurb` and `backgroundNote` copy for all 11 features (short, bilingual). The `backgroundNote` of each feature must reflect spec §6.1, e.g. Media: "Theo dõi bài đang phát" / "Watches what's playing". Add `Prefs.handoffEnabled` next to the other handoff prefs in `main.swift` (~5938).
- [ ] **Step 4:** Run the harness. Expected: `ALL PASS`.
- [ ] **Step 5:** Commit `Sources/FeatureCenter.swift Sources/main.swift` with message "Add FeatureCenter: per-block enable state and rules".

---

### Task 2: Wing layout for any number of tabs

**Files:**
- Modify: `Sources/NotchHeader.swift` (`NotchWingLayout`, `NotchModel.wingLayout`, the header's uses of `m.visibleTabs`)
- Test: `$T/tests/WingLayout.swift` (start from `$T/tests/WingLayout.before.swift`)

**Interfaces:**
- Consumes: `FeatureRules.visibleTabs`, `FeatureCenter.shared`.
- Produces:
```swift
struct NotchWingLayout {
    init(expandedWidth: CGFloat, notchWidth: CGFloat, physical: Bool, stripHeight: CGFloat,
         tabs: [Tab] = Tab.permanentTabs, musicSlot: Bool = true)   // tabs = permanent tabs shown, in order
    static func split(_ tabs: [Tab], musicSlot: Bool) -> (left: [Tab], right: [Tab])
    var left: [Tab] { get }; var right: [Tab] { get }
    func slotLeft(_ t: Tab) -> CGFloat     // existing name kept
}
```
- `split` rule (spec §6.2):
  - Choose `k` (the number of left tabs) in `max(0, n−4)…min(6, n)`.
  - Minimise `|(k + (musicSlot ? 1 : 0)) − ((n − k) + 2)|`; on a tie pick the larger `k`.
  - Left = the first `k` tabs, right = the rest.
- `slot` width keeps today's formula and constants (`leftSlots = 7`, `rightTabs = 4`), so slots never grow when there are fewer tabs.
- Positions:
  - Left tab `i` sits at `i·slot`.
  - Media sits at `left.count·slot`.
  - The right cluster ends flush at `contentWidth − utilityBlock`.
- `musicSlot = FeatureCenter.shared.isEnabled(.media)`.

- [ ] **Step 1: Update and add tests.** Port every check from `WingLayout.before.swift` to the new init (defaults reproduce today's layout). Add:
  - `tenTabsUnchanged`: `split(Tab.permanentTabs, musicSlot: true)` gives left = first 6 and right = last 4; `slotLeft` for all 10 tabs equals the old values (copy the old formula into the test as the oracle).
  - `tenTabsNoMusic`: `split(Tab.permanentTabs, musicSlot: false)` gives a 6 | 4 split.
  - `fourTabs`: `split([.shelf, .clipboard, .capture, .timer], musicSlot: true)` gives left `[.shelf, .clipboard, .capture]` and right `[.timer]`.
  - `oneTab`: `split([.notes], musicSlot: false)` gives left `[.notes]` and right `[]`.
  - `fitsAllCounts`: for n = 1…10, the 7 width cases from the old test, and both `musicSlot` values, `fits == true` and no two slots overlap.
- [ ] **Step 2:** Run. Expected: `HARNESS BUILD FAILED` (new init / `split` missing).
- [ ] **Step 3:** Implement:
  - `split`, `left`/`right`, the new init and the new `slotLeft`.
  - Replace `isLeft`/`leftOrder`/`rightOrder` uses with `left`/`right`.
  - `NotchModel.wingLayout` passes `tabs: FeatureRules.visibleTabs(enabled: FeatureCenter.shared.enabled, mediaShowing: false)` and `musicSlot`.
  - `NotchHeader` observes `FeatureCenter.shared` so the wings re-lay out live.
- [ ] **Step 4:** Run. Expected: `ALL PASS`. Run the build check. Expected: no errors or warnings.
- [ ] **Step 5:** Commit `Sources/NotchHeader.swift` with message "Notch wings lay out any number of enabled tabs".

---

### Task 3: Notch behaviour follows enabled blocks

**Files:**
- Modify: `Sources/main.swift`, in these places:
  - `NotchModel.visibleTabs` (~530) and `showsMediaTab` (~529)
  - `IslandView.phase` (~982), `NotchController.compactShowing` (~5373)
  - `expand(tab:)` (~5669-5714), `collapse` (~5757)
  - number keys (~5477-5486)
  - drag-file-over-notch → shelf (~5612), drop into notch (~2951)
  - `Prefs.isNotificationAllowed` (~5912)
  - `MediaHub.recompute` media fallback (~4692)
- Modify: `Sources/NotchHeader.swift`:
  - `⋯` menu (~420-480): entries that open a disabled block (tab tips, Big Board when `featureAllows(.library)` is false, Cleaner window) stay listed with the suffix "· Đang tắt" / "· Off"; choosing one calls `FeatureCenter.shared.set(f, enabled: true)` and then opens it (spec §6.3, line 91).
- Test: `$T/tests/NotchGating.swift`

**Interfaces — Produces:**
```swift
extension Transient { var feature: Feature? }
// copied→.clipboard, fileCut→.shelf, screenshot/recording/colorPicked→.capture, appLeftovers→.cleaner,
// timerDone/eyeBreak→.timer, meetingAlert→.notes, displayOSD→.display; everything else → nil
extension NotchModel { func ensureVisibleTab() }   // if !FeatureCenter.isEnabled(tab: tab) → tab = FeatureRules.fallbackTab(...)
```
- The compact item for each condition needs its block on:

| Compact condition | Block |
|---|---|
| `musicCompact` | media |
| `m.downloads` | shelf |
| `m.stack` | clipboard |
| capture countdown, scroll capture, recording | capture |
| `timerCompact`, pomodoro, eye break, `keepAwakeCompact` | timer |
| `compactMeetingEvent` | notes |
| `keyboardLockUntil` | cleaner |

- The same predicate must be used in all three places: phase, `compactShowing` and the `expand()` priority list. Factor it into one function: `NotchModel.compactItem(features:) -> CompactItem?`, or an equivalent single source.
- `isNotificationAllowed`: when `t.feature` exists and is disabled, return false. Handoff cases also require `Prefs.handoffEnabled`.
- Subscribe to `FeatureCenter.shared.$enabled` in `NotchController`. On change, call `m.ensureVisibleTab()` and refresh the compact state.

- [ ] **Step 1: Write the failing tests**:
  - `transientMapping`: checks for each mapping above. Build sample values with the simplest available initialisers, e.g. `.eyeBreak`, `.timerDone(minutes: 5)`, `.offline`, `.displayOSD(symbol:"sun.max",title:"",valueText:"",fraction:0.5,tintHex:"")`.
  - `turnOffOpenTabFallsBack`: `let m = NotchModel(); m.tab = .capture`; using a FeatureCenter with test defaults where capture is off, `ensureVisibleTab()` gives `m.tab == FeatureRules.fallbackTab(preferred: nil, last: m.lastPermanentTab, enabled: …)` and never `.capture`. If `NotchModel` reads `FeatureCenter.shared`, add a test hook `FeatureCenter.useForTesting(_:)` (internal, harness-only).
  - `compactRespectsFeatures`: a model with `keepAwakeCompact` true and timer disabled has no compact item.
- [ ] **Step 2:** Run. Expected: fails to build.
- [ ] **Step 3:** Implement per the Interfaces.
- [ ] **Step 4:** Run. Expected: `ALL PASS`. Then the build check.
- [ ] **Step 5:** Commit `Sources/main.swift Sources/NotchHeader.swift` with message "Hide and skip disabled blocks in the notch".

---

### Task 4: Hotkeys follow enabled blocks

**Files:**
- Modify: `Sources/Hotkeys.swift` (`HotAction`, `HotkeyCenter.isEnabled`, `registerAll`)
- Modify: `Sources/main.swift` (`AppDelegate.perform` guard)
- Modify: `Sources/Library.swift` (Big Board shows only the `LibraryTab`s whose block is on)
- Modify: `Sources/WelcomeWindow.swift` (`openShortcuts` uses enabled tabs only)
- Test: `$T/tests/HotkeyGating.swift`

**Interfaces — Produces:**
```swift
extension HotAction { var feature: Feature? }
// tab actions → Feature(tab:); captureRegion/Scroll/Window/OCR/Measure, recordToggle → .capture;
// floatingClipboard → .clipboard; calendarSchedule → .notes; togglePomodoro, eyeBreakNow → .timer;
// toggleFloatingPlayer → .media; every isWindowAction → .windows;
// toggleHidden, togglePresentationMode, library, toggleMenuBarHider → nil
extension HotkeyCenter { static func featureAllows(_ a: HotAction, enabled: Set<Feature>) -> Bool }
// feature == nil → true, except .library: true iff enabled ∩ {shelf, clipboard, notes, translate} ≠ ∅
```
- `isEnabled(_:)` ANDs in `featureAllows(a, enabled: FeatureCenter.shared.enabled)`.
- `registerAll()` re-runs whenever `FeatureCenter.$enabled` changes. Subscribe once, in `HotkeyCenter` setup.
- `perform` re-checks `isEnabled` before acting.

- [ ] **Step 1: Write the failing tests**:
  - `mapping`: `HotAction.captureRegion.feature == .capture`, `.winMultiCascade.feature == .windows`, `.toggleHidden.feature == nil`, `.shelf.feature == .shelf`.
  - `libraryRule`: `featureAllows(.library, enabled: [.capture]) == false`; with `[.notes]` it is `true`.
  - `reenableRestoresHotkeys`: `featureAllows(.capture, enabled: [.shelf]) == false` and `featureAllows(.capture, enabled: [.shelf, .capture]) == true`.
  - Every `HotAction` with a non-nil `tab` has `feature == Feature(tab:)`.
- [ ] **Step 2:** Run. Expected: fails to build.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run. Expected: `ALL PASS`. Then the build check.
- [ ] **Step 5:** Commit the touched files with message "Hotkeys of disabled blocks are unregistered".

---

### Task 5: Services lifecycle — Media, Shelf, Clipboard, Handoff

**Files:** `Sources/main.swift` (MediaWatcher ~4481, MediaHub ~4641, AppMusicBridge ~4715, ClipboardWatcher wiring), `Sources/Clipboard.swift` (ClipboardWatcher ~650), `Sources/PasteStack.swift`, `Sources/ClipboardUpgrades.swift` (DirectPasteController ~317), `Sources/Private.swift`, `Sources/Downloads.swift`, `Sources/FileCutMove.swift`, `Sources/FloatingPlayerWindow.swift`, `Sources/FloatingClipboardPanel.swift`, `Sources/Handoff.swift`, `Sources/LyricsAndUpNext.swift`.

**Interfaces:**
- Consumes: `FeatureCenter.shared.$enabled`, `Prefs.handoffEnabled`.
- Produces:
  - `AppMusicBridge.start()/stop()`, which removes its observers and its 5 s/20 s timer.
  - `FileCutMove.stop()`, which removes both observers and the tap.
  - `ClipboardWatcher.setHistoryEnabled(_ on: Bool)`.
  - A single wiring helper, `FeatureLifecycle` (new file `Sources/FeatureLifecycle.swift`, `@MainActor enum` with `static func install()`, called once at the end of `applicationDidFinishLaunching`). It subscribes to `$enabled` and calls each service's start or stop. Task 6 extends the same file.

**Behaviour (spec §6.1, §6.4):**

Media:
- Off: `MediaWatcher.stop()`, `AppMusicBridge.stop()`, `FloatingPlayerController.shared.close()`, `m.nowPlaying = nil`, and no lyrics/up-next lookups (guard in `MediaExtrasService.onTrackChanged`).
- On: `MediaWatcher.start()`, `AppMusicBridge.start()`.

Shelf:
- Off: `DownloadWatcher` stop and `FileCutMove.stop()`.
- On: `DownloadWatcher.refresh()` and `FileCutMove.setup`/`refresh`.

Clipboard:
- Off: `setHistoryEnabled(false)`. Polling keeps running only when Capture is on and `CaptureSettings.syncWithSystemScreenshots` is on. In that mode only system-screenshot images are routed to Capture.
- Also on Off: `PasteStack.stop(.quit)`, `DirectPasteController.stop()`, `FloatingClipboardPanelController.shared.close()`, `PrivateVault.shared.lock()`.
- Off: `copyText`/`copyImage` from other blocks still write the pasteboard, but skip history and the `.copied` toast.

Handoff:
- `handoffEnabled` false: `HandoffCenter.stop()`, and `ClipboardWatcher` ignores remote copies.
- true: `HandoffCenter.start()`. Watch the pref through `UserDefaults` KVO or Combine.

- [ ] **Step 1: Write the failing test** `$T/tests/Lifecycle1.swift`. It checks state flags, not process internals; expose read-only `isRunning` properties where needed:
  - `clipboardHistoryOff`: with clipboard disabled, `ClipboardWatcher.copyText("x")` leaves `m.clips` unchanged and does put `"x"` on `NSPasteboard.general`. Run in the harness's throw-away HOME.
  - `mediaStops`: after disabling media, `MediaWatcher.shared?.isRunning == false`, and after re-enabling it is `true`.
- [ ] **Step 2:** Run. Expected: fails to build.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run. Expected: `ALL PASS`. Then the build check.
- [ ] **Step 5: Manual checks** (install the arm64 build, then `top -l 3 -pid $(pgrep -x SuperNotch) -stats cpu,idlew`):
  - **M5.1** Media off: `pgrep -f supermedia.pl` finds nothing. Media on: the process is back.
  - **M5.2** Clipboard off: copying text in TextEdit adds nothing to history and shows no toast.
  - **M5.3** With Paste Stack active, turn Clipboard off: the stack ends and the vault is locked.
  - **M5.4** Re-enable each block: it works again without relaunching.
- [ ] **Step 6:** Commit the touched files with message "Media, Shelf, Clipboard and Handoff stop when switched off".

---

### Task 6: Services lifecycle — Capture, Notes, Translate, Focus, Windows, Display, Cleaner + leaks

**Files:**
- `Sources/FeatureLifecycle.swift`
- `Sources/Capture/SystemScreenshotWatcher.swift`, `Sources/Capture/ScreenRecorderEngine.swift`, `Sources/Capture/CaptureEngine.swift` (OCR → translate guard)
- `Sources/NotesSync.swift`, `Sources/CalendarReminders.swift`
- `Sources/SelectionAssistPill.swift`
- `Sources/EyeBreakPomodoro.swift`
- `Sources/main.swift` (TimerEngine, RecordingWatcher)
- `Sources/PowerManager.swift`, `Sources/PowerMenuBarController.swift` (keep-awake card), `Sources/UnifiedSettingsView.swift` (keep-awake card hidden when Focus is off)
- `Sources/WindowSnapDrop.swift`
- `Sources/Display/DisplayController.swift`
- `Sources/Cleaner/CleanerEngine.swift`

**Behaviour (spec §6.1):**

Capture:
- Off: `SystemScreenshotWatcher.stop()`. A recording in progress is stopped exactly as the Stop button does, so it is saved.
- On: `start()`.

Notes:
- Off: `NotesSyncManager.stop()`, `CalendarReminderStore.stop()`.
- On: `setup` again, or a new `start()`.

Translate:
- Off: `SelectionAssistController.stop()`. Capture OCR copies the text but does not open Translate.
- On: re-apply `selectionAssistEnabled`.

Focus (timer):
- Off: `TimerEngine` reset with no done toast, `PomodoroEngine.stop()`, `EyeBreakEngine.stop()` (which must also remove the always-installed observers; add `teardownObservers`), and `PowerManager.shared.stopKeepAwake()`.
- Off also hides the keep-awake cards in the battery popover and in Settings Battery.
- On: `EyeBreakEngine.setup` again.

Windows:
- Off: `WindowDragSnapController` does nothing, and every global mouse-down skips `CGWindowListCopyWindowInfo`. Guard in its `isEnabled`.

Display:
- Off: `DisplayManager.shared.tearDown()`.
- On: `start()`.

Cleaner:
- Off: `AppTrashLeftoverWatcher.stop()`, and also when `cleaner.watchAppTrashLeftovers` is false (fix the leak).

RecordingWatcher (fix the leak):
- With `Prefs.showRecording` false, invalidate the timer and remove the CoreAudio listeners.
- When the pref turns back on, re-install them. Observe `UserDefaults` for `showRecording`.

- [ ] **Step 1: Write the failing test** `$T/tests/Lifecycle2.swift`:
  - `focusOffResets`: start a 5-minute countdown in `TimerEngine`, disable timer, then `m.timer.running == false`.
  - `cleanerPrefRespected`: with `watchAppTrashLeftovers = false`, `AppTrashLeftoverWatcher.shared.isRunning == false` after `start()`.
  - `recordingWatcherIdle`: with `showRecording` false, the watcher's `timer == nil` (expose `isTicking`).
- [ ] **Step 2:** Run. Expected: fails to build.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run. Expected: `ALL PASS`. Then the build check.
- [ ] **Step 5: Manual checks:**
  - **M6.1** Turn each block off, then use `sample $(pgrep -x SuperNotch) 5`: no stacks from that block's services remain.
  - **M6.2** Start a screen recording and turn Capture off: the recording is saved. Start a Pomodoro and turn Focus off: the Pomodoro stops and no toast appears later.
  - **M6.3** Display off: virtual displays and dimming are removed. Display on: brightness keys sync again.
- [ ] **Step 6:** Commit the touched files with message "Capture, Notes, Translate, Focus, Windows, Display and Cleaner stop when switched off".

---

### Task 7: Settings → "Chức năng" page

**Files:**
- Modify: `Sources/UnifiedSettingsView.swift`
  - `SettingsSection`: add `case features` as the **first** case of the General group. Title "Chức năng" / "Features", symbol `square.grid.2x2`.
  - Its page view.
  - The default-tab picker (~780) lists only enabled tabs.
- Modify: `Sources/SettingsSearch.swift`
  - Add `SettingsCard.features` and `SettingsCard.backgroundFeatures` (page `.features`).
  - Search results whose card's page maps to a disabled block show a trailing "Đang tắt" / "Off" chip and a `Button(L("Bật","Turn on"))` (`WindowChipStyle`) that enables the block; the result stays findable (spec line 91).
  - Add search entries: "tắt chức năng", "bật chức năng", "pin", "features", "modules", "handoff", "ghi âm", "mất mạng", "cuộn mượt", "thanh menu".
- Modify: `Sources/NotchHeader.swift` (`openSettings(for:)` keeps working)

**Layout (spec §7.1):**
- Header row: the title, and on the right "Đang bật \(n)/11" / "\(n)/11 on" in `.monospacedDigit()`. Below it the note "Tắt bớt những gì bạn không dùng: tai thỏ gọn hơn, Mac đỡ tốn pin." / "Turn off what you don't use: a tidier notch and better battery life."
- A 2-column `LazyVGrid` of `FeatureToggleCard`s:
  - Each card: a 34 pt icon tile tinted with the accent, the title, `blurb` in secondary, `backgroundNote` in tertiary 11 pt, and a trailing `Toggle` (`.switch`, `.controlSize(.small)`).
  - The whole card toggles on click (`WindowRowButtonStyle(cornerRadius: 12)`).
  - A card that is off draws at 0.55 opacity.
  - The last permanent card that is on gets a disabled toggle and the help text "Cần giữ ít nhất một chức năng" / "Keep at least one feature on".
- Section "TÍNH NĂNG CHẠY NỀN" / "BACKGROUND FEATURES": a `softCard` with 5 toggle rows bound to:
  - `Prefs.handoffEnabled`
  - `showRecording`
  - `showNetwork`
  - `smoothScroll.enabled` (through `SmoothScrollManager`'s existing setter)
  - `menuBarHiderEnabled` (through `MenuBarHiderController`'s existing setter)
- Per-block pages (clipboard, capture, planner, translate, music, display, cleaner):
  - When the block that owns the page is off, show a banner at the top: icon `pause.circle`, "Chức năng này đang tắt" / "This feature is off", and `Button(L("Bật","Turn on"))` styled `.glassButton(prominent: true)`.
  - Map `SettingsSection` → `Feature?`:

| Settings page | Block |
|---|---|
| clipboard | clipboard |
| capture | capture |
| planner | notes |
| translate | translate |
| music | media |
| display | display |
| cleaner | cleaner |
| others | none |

- [ ] **Step 1: Write the failing test** `$T/tests/SettingsFeatures.swift`:
  - `sectionFirst`: `SettingsSection.allCases.first == .features` and `.features.group == .general`.
  - `searchFinds`: the search for "tắt chức năng" returns a `.features` card, and so does the search for "Handoff". Use the existing search function in SettingsSearch.swift.
  - `sectionFeatureMap`: `.planner` maps to `.notes`, `.battery` maps to `nil`.
  - The existing SettingsSearch tests (if any exist under `$T/tests`) still pass.
- [ ] **Step 2:** Run. Expected: fails to build.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run. Expected: `ALL PASS`. Run the build check and the AGENTS grep.
- [ ] **Step 5: Visual check.** Open Settings → Chức năng in light and dark mode. Take screenshots with `screencapture -l <windowid>` into `$T/snaps/`. Toggle a block and see its notch tab disappear live.
- [ ] **Step 6:** Commit the touched files with message "Settings: Features page with per-block switches".

---

### Task 8: Welcome window redesign (4 steps)

**Files:**
- Modify: `Sources/WelcomeWindow.swift` (rewrite the views and keep `WelcomeFlow`, `WelcomeMacIllustration` and `KeyCap`)
- Modify: `Sources/main.swift` (`welcomePanel` size)
- Test: `$T/tests/Welcome.swift`

**Interfaces:**
- Consumes: `Feature`, `Feature.lightPreset`, `FeatureRules.requiredPermissions`, `FeatureCenter.apply`.
- Produces:
  - `WelcomeModel.stepCount = 4`.
  - `WelcomeModel.draft: Set<Feature>` (starts as `FeatureCenter.shared.enabled`).
  - `WelcomeModel.commitDraft()`, which calls `FeatureCenter.shared.apply(draft)` when leaving step 2 with Next.
  - `enum WelcomePreset { case full, light, custom }` with `static func detect(_ s: Set<Feature>) -> WelcomePreset`.

**Design (spec §7.2):**

Window:
- 720 × 540, not resizable, `.windowBackgroundColor`, padding 40/36/24.
- Step change: `.opacity` combined with `.offset(x: 18)` on `HoverAnim.layout`. With Reduce Motion: opacity only.

Top progress bar:
- 4 labels joined by 1 pt lines: "Chào mừng / Welcome", "Chức năng / Features", "Quyền / Permissions", "Sẵn sàng / Ready".
- Each label has a 20 pt circle: the number, or `checkmark` once passed. Current and passed steps are accent-tinted; future steps use `.secondary` at 0.5.

Footer:
- Back on the left, `.glassButton()`, hidden on step 1.
- Primary on the right, `.glassButton(prominent: true)` with `.keyboardShortcut(.defaultAction)`.
- Primary labels: step 1 "Bắt đầu / Get started", step 2 "Tiếp / Next", step 3 "Tiếp / Next", step 4 "Xong / Done".

Step 1, Welcome:
- 88 pt `AppIconView` over a blurred accent radial glow (opacity 0.35, radius 90).
- Title "Chào mừng đến với Super Notch" / "Welcome to Super Notch", 26 bold rounded.
- One-line tagline "Mọi công cụ bạn cần, ngay trên tai thỏ." / "Everything you need, right in the notch."
- `WelcomeMacIllustration` (keep its loop animation), the existing open-hint and shortcut line, and the "Thử ngay / Try it now" button.

Step 2, Features:
- Header "Chọn những gì bạn cần" / "Pick what you need", subtitle per spec.
- Preset chips (`WindowChipStyle`): "Đầy đủ / Everything" sets all 11, "Gọn nhẹ / Essentials" sets `lightPreset`. The chip matching `detect(draft)` is selected; `.custom` selects none.
- 4-column grid of 11 `WelcomeFeatureCard`s, about 150 × 96:
  - Accent icon tile, title, one-line blurb, and a top-right `checkmark.circle.fill`, or an empty `circle` when off.
  - Unselected cards dim to 0.5.
- Counter "Đã chọn \(n)/11" / "\(n) of 11 selected" in `.monospacedDigit()`.
- Deselecting the last permanent card is blocked: the card shakes once using `HoverAnim.micro`, or an equivalent tiny nudge.

Step 3, Permissions:
- The existing rows, filtered by `FeatureRules.requiredPermissions(draft)`.
- When the filter is empty: a `checkmark.seal` icon and "Không cần cấp quyền nào cho lựa chọn của bạn." / "Nothing to allow for what you picked."

Step 4, Ready:
- A 56 pt `checkmark.circle.fill` in `NotchPalette.positive`, popping with `HoverAnim.drop` (skipped with Reduce Motion).
- "Mọi thứ đã sẵn sàng" / "You're all set".
- A wrapping row of small chips for the enabled features (symbol + title).
- 3 tip rows (icon + text): "Rê chuột lên tai thỏ để mở", "Kéo file vào tai thỏ để cất lên Kệ" (only if shelf is on), "⌃⇧ + số để mở thẳng một mục".
- Buttons "Mở thử tai thỏ / Open the notch" (`.glassButton()`) and Done.

Other rules:
- Closing the window early keeps the current FeatureCenter state.
- "Xem lại màn chào" restarts at step 1 with draft = current state.

- [ ] **Step 1: Write the failing test** `$T/tests/Welcome.swift`:
  - `presetDetect`: `detect(Set(Feature.allCases)) == .full`, `detect(Feature.lightPreset) == .light`, `detect([.shelf]) == .custom`.
  - `stepCount`: `WelcomeModel.stepCount == 4`.
  - `commitDraftApplies`: with the test-hook FeatureCenter, set `draft = [.notes]`; after `commitDraft()`, `enabled == [.notes]`.
  - `snapshots`: render `WelcomeView(liveMonitoring: false, animates: false)` for steps 0–3 offscreen with an `NSHostingView` at 720 × 540, in light and dark mode, and write PNGs to `$T/snaps/welcome-<step>-<mode>.png`. Follow `$T/tools/Snap.swift` for the offscreen render pattern. The check is that a non-empty PNG is written; the controller reviews the images visually.
- [ ] **Step 2:** Run. Expected: fails to build.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run. Expected: `ALL PASS` and 8 PNGs. Open them and check:
  - no clipped or wrapped button text;
  - the 4-column grid fits without scrolling;
  - the Vietnamese strings fit, including with `-appLanguage en` (run the harness again with `-appLanguage en`).
- [ ] **Step 5:** Run the build check and the AGENTS grep.
- [ ] **Step 6:** Commit `Sources/WelcomeWindow.swift Sources/main.swift` with message "Redesign the Welcome window: 4 steps with feature picking".

---

### Task 9: Docs, full build, install, measure

**Files:** `README.md`, `DESIGN.md` (Feature toggles + Welcome sections), `AGENTS.md` (one line: new background work must register with `FeatureLifecycle`), `Sources/main.swift` (Tips text ~6258 mentions turning features off).

- [ ] **Step 1:** In the Tips window, each tab's tips section whose block is off gets the header suffix "· Đang tắt" / "· Off" and a `Button(L("Bật","Turn on"))` (`.glassButton()`). "Xem lại màn chào" stays in Tips and opens Welcome at step 1.
- [ ] **Step 2:** Update the docs. Tips text, bilingual: "Không dùng mục nào? Tắt nó ở Cài đặt → Chức năng để tai thỏ gọn hơn và đỡ tốn pin."
- [ ] **Step 3:** Run `./build.sh` (universal). Expected: `✓ Xong`, 0 warnings in changed files.
- [ ] **Step 4:** Install:
  - Quit the app and poll until it exits (no `sleep`).
  - Run `rm -rf /Applications/SuperNotch.app && cp -R build/SuperNotch.app /Applications/`.
  - Run `codesign --verify --strict /Applications/SuperNotch.app`, then `open /Applications/SuperNotch.app`.
- [ ] **Step 5:** Measure 30 s of idle (`top -l 7 -s 5 -pid … -stats cpu,idlew` and `ps -o time`) twice:
  - with all blocks on;
  - with Media, Clipboard, Notes, Cleaner and Display off.

  Record both in the final report.
- [ ] **Step 6:** Commit the Tips change and docs with message "Docs: feature toggles and the new Welcome".
