<img src="app/Assets.xcassets/Crab.imageset/crab.png" width="96" alt="A crab with a play button for a body">

# RustTube for iPhone

A YouTube app of its own, in Google's Material style. It is made to be quick, shows no ads, and works with your normal YouTube account. The part that does the thinking is written in Rust.

Unofficial. Not connected to YouTube or Google.

> **Early version.** Expect bugs, and please [report them](https://github.com/TrapNewz/RustTube-iOS/issues).

## What it does

- **Your YouTube:** recommendations, subscriptions, likes and history, or no account at all
- **No ads:** they are never asked for
- **Keeps playing** with the screen off, or in a small window over other apps
- **Material look:** eight colors, one of them taken from the video you watch, light and dark, and movement you can calm down or switch off
- **Less tracking:** no usage reports, no ad tracking, no cookies. [What YouTube still sees](docs/DESIGN.md#privacy)
- Up to 4K where the phone can decode it, quality and speed, double tap to jump, Hide Shorts

- Skips sponsors, shows dislikes, plays a queue, stops by itself at night. [What else is planned](docs/FEATURES.md)

There are no comments, downloads or notifications yet.

## Install

Needs iOS 18 or newer. Apple does not allow apps like this in the App Store, so it has to be sideloaded:

- **Feather, AltStore or SideStore:** add this source, and new versions show up by themselves:
  `https://github.com/TrapNewz/RustTube-iOS/releases/download/feather/feather.json`
- **Anything else:** download `RustTube.ipa` from the [releases](https://github.com/TrapNewz/RustTube-iOS/releases). It is not signed, your tool does that.

## Build it yourself

Needs a Mac with Xcode 26, [Rust](https://rustup.rs) and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
cargo build --release --target aarch64-apple-ios --target aarch64-apple-ios-sim
xcodegen
open RustTube.xcodeproj
```

The core alone builds and tests on any computer: `cargo test`.

How it works and why it is made this way: [docs/DESIGN.md](docs/DESIGN.md).

## Thanks

To [Opaline](https://github.com/verback2308/Opaline), [YTKACE](https://github.com/itzzace/ytkace) and [YouTube-X](https://github.com/PoomSmart/YouTube-X), which showed how YouTube works from the inside. Font: Google Sans Flex, [SIL Open Font License](app/Resources/GoogleSansFlex-OFL.txt).

[GPL-3.0](LICENSE): use it, change it, share it, and keep it open.
