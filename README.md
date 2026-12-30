<img src="app/Assets.xcassets/Crab.imageset/crab.png" width="96" alt="A crab with a play button for a body">

# RustTube Mobile

A YouTube app of its own for iPhone, in Google's Material style. An Android app with the same core is in work. It is made to be quick, shows no ads, and works with your normal YouTube account. The part that does the thinking is written in Rust.

Unofficial. Not connected to YouTube or Google.

> **Early version.** Expect bugs, and please [report them](https://github.com/TrapNewz/RustTube-Mobile/issues).

<p>
  <img src="docs/pictures/home.jpg" width="32%" alt="Home with recommendations and videos to go on with">
  <img src="docs/pictures/subscriptions.jpg" width="32%" alt="New videos of the subscriptions">
  <img src="docs/pictures/you.jpg" width="32%" alt="The page with the account and the settings">
</p>

## What it does

- **Your YouTube:** recommendations, subscriptions, playlists, likes and history, or no account at all
- **No ads:** they are never asked for
- **Keeps playing** with the screen off, or above other apps (PiP)
- **SponsorBlock:** jumps over paid parts and more, off until you turn it on
- **Two themes:** Material or Liquid Glass
- **Colors:** eight colors, one of them taken from the video you watch, light, dark and black, six app icons, and movement you can calm down or switch off
- **Less tracking:** no usage reports, no ad tracking, no cookies. [What YouTube still sees](docs/DESIGN.md#privacy)
- Up to 4K where the phone can decode it, quality and speed, double tap to jump, Hide Shorts
- Comments: read, sort and write them
- Shows dislikes, plays a queue, stops by itself at night. [What else is planned](docs/FEATURES.md)
- Made for iPhone, also fills unfolded iPhones and iPads
- English, French and Chinese

There are no downloads or notifications yet.

## Install

Needs iOS 18 or newer. Apple does not allow apps like this in the App Store, so it has to be sideloaded:

### Feather

1. In Feather, open **Sources** and add this repo:

   ```
   https://raw.githubusercontent.com/TrapNewz/RustTube-Mobile/main/feather.json
   ```

2. Get RustTube from it, sign and install. New versions show up there by themselves.

You don't need a tweak. [RustTube Extra](https://github.com/TrapNewz/RustTube-Extra) is for YouTube's own app.

### Apple TV

There is an app for it: [RustTube TV](https://github.com/TrapNewz/RustTube-TV).

### Other tools

- **AltStore or SideStore:** add the same address as a source.
- **Anything else:** download `RustTube.ipa` from the [releases](https://github.com/TrapNewz/RustTube-Mobile/releases). It is not signed, your tool does that.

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
