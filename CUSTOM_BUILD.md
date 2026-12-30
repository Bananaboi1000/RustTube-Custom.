# RustTube Custom — source edition

Based on upstream RustTube Mobile commit 05d030353bbc009fa667686904e3f7f7fb3239cc
(https://github.com/TrapNewz/RustTube-Mobile). GPL-3.0; original license and notices retained.

## Changes
- Home video cards: visible recommendation menu with Not interested, and Don't recommend channel when a channel ID is available. Long-press menus also include the actions; these do not affect explicit searches, subscriptions, channel pages, or Continue watching.
- Hidden IDs persist locally in UserDefaults. At the top of Home, Undo restores the last choice in this session and Reset restores all.
- Search results: sort by Relevance, Most recent or Most viewed. Selecting a sort order sends a new query with that order to the existing search endpoint, rather than sorting only the first downloaded page. Continuations follow the selected query.
- Separate display name and bundle identifier, so the upstream app can remain installed. Automatic upstream update reminders default to off.
- Replaced upstream CI/publishing workflows with one manually triggered unsigned IPA build. No releases are published by it.

## Build in GitHub Actions
Create a new repository in your GitHub account, add the contents of this folder (including hidden .github/workflows/custom-ipa.yml), then open Actions > Build RustTube Custom IPA > Run workflow. When it succeeds, download the RustTube-Custom-IPA artifact, unzip it, then sign/sideload RustTube-Custom.ipa using your usual tool. Keep the original RustTube installed.

## Build using a Mac
Install Xcode 26, Rust and XcodeGen, then run:
```sh
cargo test
rustup target add aarch64-apple-ios
cargo build --release --target aarch64-apple-ios
xcodegen
xcodebuild -project RustTube.xcodeproj -scheme RustTube -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build/phone CODE_SIGNING_ALLOWED=NO build
mkdir -p build/ipa/Payload
cp -R build/phone/Build/Products/Release-iphoneos/RustTube.app build/ipa/Payload/
(cd build/ipa && zip -qry ../RustTube-Custom.ipa Payload)
```

## Verification status
Source changes have been inspected but not compiled or tested on iOS. The search order codes are passed to the existing service; their live behavior remains to be verified. Hidden recommendations are local only and do not train the YouTube account algorithm. Channel hiding uses only stable IDs to avoid accidentally hiding a similarly named creator. If the response does not provide a channel ID the option is unavailable for that card.

Test on the Duo: search Madden 27, select Most recent and compare dates (including additional pages); select Most viewed and compare counts; return to Relevance; hide a Home video, refresh and relaunch; undo a new hide; hide a channel with a known ID and reset; confirm original app and custom app can coexist and the layout, mini-player and playback stay intact.
