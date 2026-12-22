# IPA Modifier

<img src="App/Resources/Assets.xcassets/AppIcon.appiconset/icon.png" width="128" alt="IPA Modifier icon">

An on-device iOS toolkit for inspecting, editing, patching, re-signing and repacking IPA files. Requires iOS 16 or later.

## Features
- Import IPAs, browse, rename, replace, add and delete files, export a new IPA
- Edit name, bundle ID, version, build, minimum iOS and any property list (tree or XML)
- Replace the app icon and bundled PNG/JPEG images
- Inject dylibs and frameworks; rename, weaken or remove load commands
- Patch by byte pattern (with `??` wildcards), file offset or disassembler address; JSON patch files; restore
- Hex viewer, search and in-place editor
- View and edit entitlements
- Store `.p12` certificates and provisioning profiles; re-sign with them or ad-hoc

Everything runs on the device. No server is used.

## Limits
- App Store copies are FairPlay encrypted and cannot be patched or re-signed. This app does not decrypt.
- Images compiled into `Assets.car` cannot be edited. Icon replacement bypasses it.
- One provisioning profile per signing run, so extensions are removed by default.
- iOS does not let an app install IPAs itself. Share the export to SideStore, AltStore, TrollStore or a similar installer.
- Only modify apps you have the right to modify.

## Building
GitHub Actions builds `IPAModifier-unsigned.ipa` on every push (Actions → run → Artifacts). Sign it with your sideloading tool.

On a Mac:

```sh
brew install xcodegen
xcodegen generate
open IPAModifier.xcodeproj
```

Core tests: `cd Core && swift test`

## Third-party code
- [zsign](https://github.com/zhlynn/zsign) (MIT), iOS fork by xtool-org, in `Core/Sources/ZSignBridge/zsign`, with a small change to capture error messages
- [ZIPFoundation](https://github.com/weichsel/ZIPFoundation) (MIT)
- OpenSSL, through [xtool-core](https://github.com/xtool-org/xtool-core)
