"""Rebrand the pinned PinchyPlay 0.3.9 source for the MeTube horizontal build."""
from pathlib import Path
import shutil
import sys

root = Path(sys.argv[1]).resolve()
assets = Path(__file__).resolve().parent / "metube-assets"
src = root / "app/Sources"
catalog = root / "app/Assets.xcassets"

def replace_once(path, before, after):
    text = path.read_text()
    assert text.count(before) == 1, f"Unexpected source in {path}: {before!r}"
    path.write_text(text.replace(before, after, 1))

project = root / "project.yml"
replace_once(project, "CFBundleDisplayName: PinchyPlay", "CFBundleDisplayName: MeTube")
replace_once(project, "CURRENT_PROJECT_VERSION: 13", "CURRENT_PROJECT_VERSION: 14")

# Keep the bundle ID, executable, account storage and playback behavior unchanged.
for filename in ("light.png", "dark.png", "tinted.png"):
    shutil.copyfile(assets / "app-icon.png", catalog / "AppIcon.appiconset" / filename)
for filename in ("icon.png", "dark.png"):
    shutil.copyfile(assets / "app-icon.png", catalog / "Icon-Pinchy.imageset" / filename)
shutil.copyfile(assets / "mark.png", catalog / "Crab.imageset/crab.png")

# Reuse the existing transparent image asset everywhere the static mascot appears.
# Keep the original animation preference as a tap-to-bounce logo rather than a crab.
(src / "Crab.swift").write_text("""import SwiftUI

struct DancingCrab: View {
    var size: CGFloat = 40
    var isSeen = true
    @AppStorage("crabDances") private var dances = true
    @State private var isPressed = false

    var body: some View {
        Image("Crab")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .scaleEffect(isPressed ? 1.13 : 1)
            .contentShape(Rectangle())
            .onTapGesture {
                guard dances, !Motion.isOff, isSeen, !isPressed else { return }
                withAnimation(.spring(response: 0.22, dampingFraction: 0.55)) { isPressed = true }
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(160))
                    withAnimation(.spring(response: 0.27, dampingFraction: 0.55)) { isPressed = false }
                }
            }
            .accessibilityHidden(true)
    }
}
""")
watch = src / "WatchScreen.swift"
replace_once(watch,
    "Color.black.frame(width: size.width, height: insets.top).opacity(isWide ? 0 : openness)",
    """Color.black
                .frame(width: size.width, height: insets.top)
                .overlay(alignment: .bottomLeading) {
                    // Stay in the unused left edge of the horizontal status area.
                    // Never replace or cover the system clock or Dynamic Island.
                    if insets.top >= 36 && size.width >= 320 && !isWide {
                        HStack(spacing: 5) {
                            Image("Crab")
                                .resizable()
                                .scaledToFit()
                                .frame(width: 25, height: 18)
                            Text("MeTube")
                                .font(.system(size: 17, weight: .bold, design: .default))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                        .frame(width: min(108, size.width * 0.30), alignment: .leading)
                        .frame(height: 24)
                        .padding(.leading, max(12, insets.leading))
                        .padding(.bottom, 8)
                        .accessibilityHidden(true)
                    }
                }
                .opacity(isWide ? 0 : openness)
                .allowsHitTesting(false)""")

for path in src.glob("*.swift"):
    text = path.read_text()
    # The upstream URL and update source remain clearly identified.
    if path.name == "Updates.swift":
        text = text.replace('Text("PinchyPlay ', 'Text("Upstream PinchyPlay ')
        path.write_text(text)
        continue
    text = text.replace("TrapNewz/PinchyPlay", "__PINCHY_UPSTREAM__")
    text = text.replace("PinchyPlay", "MeTube")
    text = text.replace("__PINCHY_UPSTREAM__", "TrapNewz/PinchyPlay")
    if path.name == "YouScreen.swift":
        text = text.replace('(nil, "Pinchy")', '(nil, "MeTube")')
        text = text.replace('name: "Dancing crab", words: "Next to the search on Home. Tap it and it jumps."', 'name: "Animated logo", words: "Next to the search on Home. Tap it and it bounces."')
        text = text.replace('link("MeTube", "This app. Open source, GPL-3.0", "https://github.com/TrapNewz/PinchyPlay")', 'link("PinchyPlay", "Original upstream app. Open source, GPL-3.0", "https://github.com/TrapNewz/PinchyPlay")')
    path.write_text(text)

print("Applied MeTube icon, app name, home logo and playback wordmark.")
