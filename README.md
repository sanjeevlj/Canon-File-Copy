# Canon Copy

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-111111?logo=apple)
![Swift](https://img.shields.io/badge/Swift-5-orange?logo=swift)
![ImageCaptureCore](https://img.shields.io/badge/API-ImageCaptureCore-blue)
![Camera target](https://img.shields.io/badge/target-EOS%20R6%20Mark%20II-red)

**Canon Copy** is a macOS photo importer by **Linkport.in**, created by **Sanjeev Kumar**. It browses a USB camera, organizes files by capture date, and syncs selected photos to folders on your Mac using Apple’s ImageCaptureCore framework. It does not use or require Canon EDSDK.

> **Camera compatibility:** Canon EOS R6 Mark II is the target model. Hardware compatibility has not yet been verified with this app. Other ImageCaptureCore cameras may work but are currently untested. Please report the camera model and macOS version when sharing compatibility results.

## Features

- Two-pane view of camera files and a chosen Mac destination.
- Date folders named `yyyy_MM_dd`.
- Select individual photos, a complete date folder, all files, none, or invert the current selection.
- Expand or collapse all camera date folders.
- Sync missing photos across all date folders under the selected destination.
- Choose whether an existing photo matches by filename alone or by filename and size.
- Download through a hidden staging folder while preserving the original camera filename. This prevents transfer-generated names such as `IMG_1234_1.JPG`.
- Show per-file transfer progress and current copy speed.
- Review numbered photo copies such as `IMG_1234_1.JPG` before deleting them. Duplicate checks can use the suffix and filename, filename plus size, or filename plus SHA-256.

## How Canon Copy differs from EOS Utility

EOS Utility already provides image downloads, remote shooting, and camera settings. Canon Copy is focused on reconciling existing files on your Mac: it compares camera files with a destination library, lets you queue selected images from multiple dates, and offers a review flow for numbered duplicate copies. Its filename and filename-plus-size sync checks help identify files to copy again after a local copy is removed. [Canon EOS Utility image transfer guide](https://cam.start.canon/en/S003/manual/html/UG-01_Import_0010.html) · [Remote Live View guide](https://cam.start.canon/en/S003/manual/html/UG-03_RemoteCamera_0020.html)

Canon Copy is not a replacement for EOS Utility’s remote camera control or settings tools. Its camera compatibility is still being verified, and no transfer-speed advantage over EOS Utility is claimed.

## Build and run the macOS app

### Recommended: Xcode

Open `CanonTether.xcodeproj`, choose the `CanonTether` scheme, and select **Product → Build** (⌘B). Xcode creates the app bundle, including its icon, here:

```text
build/Debug/Canon Copy.app
```

Launch the built app from Finder, or from this project directory with:

```sh
open "build/Debug/Canon Copy.app"
```

### Build from Terminal

From this project directory, run:

```sh
xcodebuild -project CanonTether.xcodeproj -scheme CanonTether -configuration Debug build
open "build/Debug/Canon Copy.app"
```

The Xcode target is configured with bundle identifier `in.linkport.canoncopy`, the Canon Copy app icon, and Linkport.in copyright metadata.

### SwiftPM development executable

`swift build` and `swift run CanonTether` use `Package.swift`. They build or launch the executable under `.build/debug/CanonTether`; they do **not** create or launch `Canon Copy.app` and do not apply the app icon. Use the Xcode project or the `xcodebuild` commands above for the macOS app bundle.

## Connect a camera

1. Connect the camera to the Mac by USB and turn it on.
2. On the EOS R6 Mark II, set **Choose USB connection app** to **Photo Import/Remote Control**.
3. Turn off Wi-Fi on the camera while using USB.
4. Quit EOS Utility, Photos, or Image Capture if one of them has claimed the camera.
5. Approve macOS camera access when prompted.

ImageCaptureCore is an Apple system framework. The project targets macOS 14 or newer. If App Sandbox is enabled for a later distribution build, configure the USB device entitlement and access to the user-selected destination folder.

## Sync and duplicate behavior

Camera capture dates come from ImageCaptureCore’s creation date, falling back to modification date. A destination file is matched inside the same `yyyy_MM_dd` folder.

Duplicate cleanup only considers photo files whose unsuffixed filename is in the connected camera’s catalog for that date. **Filename suffix** is the default and does no hashing. **Filename + size** also checks byte size. **Filename + hash** streams SHA-256 in 1 MiB chunks. Candidates are shown for review and require confirmation; the unsuffixed original is kept.

## GitHub repository topics

Suggested repository topics:

`canon-camera` · `eos-r6-mark-ii` · `macos` · `swift` · `imagecapturecore` · `photo-import` · `camera-tethering` · `usb-camera`

Set these in the repository’s **About → Topics** section on GitHub so people can find the project and its camera target.

## Project details

- **App:** Canon Copy
- **Company:** Linkport.in
- **Creator:** Sanjeev Kumar
- **Bundle ID:** `in.linkport.canoncopy`
- **Camera target:** Canon EOS R6 Mark II; hardware support pending verification
- **Framework:** Apple ImageCaptureCore
- **License:** MIT; see [`LICENSE`](LICENSE)

The MIT license applies to this repository’s code and assets. Apple frameworks and Canon trademarks remain subject to their respective owners’ terms. Canon Copy is an independent project and is not affiliated with or endorsed by Canon.
