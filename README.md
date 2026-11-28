# SwiftKeyNav

Fast, native keyboard-first navigation primitives for macOS SwiftUI + AppKit apps (macOS 14+, Swift 6).

## Modules

- **`SwiftKeyNavCore`** *(Foundation-only, zero AppKit dependency)*:
  - `KeyChord`, `SpecialKey`, `KeyCode` — deterministic, `Sendable` key representations for pure, unit-testable key routers.
  - `ListMotion` — list navigation math (`↑`/`↓`, `j`/`k`, `Home`/`End`, `PageUp`/`PageDown`) that starts at the first visible row when unselected and skips non-selectable headers.
  - `RowDiff` — O(N) ID-order check returning a surgical `IndexSet` of changed rows (or `nil` on structural changes) for `NSTableView`.
  - `SectionJump` — left-hand `q w e r t y` and `⌘1…⌘9` section index mapping.
- **`SwiftKeyNav`** *(re-exports `SwiftKeyNavCore`; AppKit + SwiftUI + Carbon)*:
  - `KeyLayout` — physical-key translation via `Carbon.HIToolbox` (`UCKeyTranslate`) so shortcuts work identically on non-Latin keyboard layouts while leaving `NSText` fields untouched.
  - `LocalKeyMonitor` & `.onLocalKeyDown(...)` — zero-lag window-level `NSEvent` `.keyDown` monitor that runs before AppKit's menu bar flashes (~20 ms saved per keypress), skips attached sheets, and normalizes `⌘⌫`.
  - `TableList` — single-column `NSTableView` with recycled SwiftUI `NSHostingView` cells, `RowDiff` surgical reloads, `ListMotion` (`↑`/`↓`, `j`/`k`, `g`/`G`, `Home`/`End`, `Return`), dwell callbacks, pagination (`onReachEnd`), single-key row actions (`onKey`), and right-click `NSMenu` support.

## Installation

Add `SwiftKeyNav` to your `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/kirakirag/SwiftKeyNav.git", from: "0.1.0"),
]
```

Then depend on `"SwiftKeyNavCore"` in your core/model targets and `"SwiftKeyNav"` in your macOS app target.

## Quick Example

```swift
import SwiftUI
import SwiftKeyNav

struct PaperList: View {
    let items: [Paper]
    @Binding var selection: Paper.ID?
    @State private var focusList = 0

    var body: some View {
        TableList(
            items: items,
            selection: $selection,
            rowHeight: 68,
            focusRequest: focusList,
            activateOnSingleClick: true,
            onActivate: { open($0) },
            onKey: { item, ch in
                if ch == "c" { copyLink(item); return true }
                return false
            }
        ) { item in
            PaperRow(item: item)
        }
        .onLocalKeyDown { ctx, _ in
            if ctx.chord.isPlainCommand, ctx.chord.key == "l" {
                focusList += 1
                return true
            }
            return false
        }
    }
}
```

## License

MIT — see [LICENSE](LICENSE).
