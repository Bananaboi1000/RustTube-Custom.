"""Apply the horizontal-system-bar preference to PinchyPlay's SwiftUI window."""
from pathlib import Path
import sys

root = Path(sys.argv[1] if len(sys.argv) > 1 else ".")
file = root / "app/Sources/RustTubeApp.swift"
source = file.read_text()
needle = "Main().modifier(Themed(isWindow: true))"
assert source.count(needle) == 2, "Unexpected upstream entry point; check patch before building."
source = source.replace(needle, needle + ".modifier(DuoHorizontalBars())")
anchor = "final class AppDelegate: NSObject, UIApplicationDelegate {"
assert source.count(anchor) == 1, "Unexpected upstream app structure."
source = source.replace(anchor, """// PinchyPlay uses a horizontal custom dock and a wide video page.
// Opt out at window scope so iOS lays out the genuine system status bar horizontally
// and reports the corresponding top safe area; do not fake the clock or Dynamic Island.
private struct DuoHorizontalBars: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 27.1, *) {
            content.toolbarVerticalBehavior(.disabled)
        } else {
            content
        }
    }
}

""" + anchor)
file.write_text(source)
print(f"Applied horizontal system bars to {file}")
