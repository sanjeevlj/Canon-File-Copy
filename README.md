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

## Build and run

### Build the command-line executable

From this directory:

```sh
swift build
```

The executable is written under `.build/debug/CanonTether`. `swift run CanonTether` builds and launches that executable, but it does not create a macOS `.app` bundle or apply the app icon.

### Build the macOS app

Open `CanonTether.xcodeproj`, select the `CanonTether` scheme, then choose **Product → Build** or press **⌘B**. The app bundle is written to:

```text
build/Debug/Canon Copy.app
```

Launch it from Finder or with:

```sh
open "build/Debug/Canon Copy.app"
```

The Xcode target is configured with bundle identifier `in.linkport.canoncopy`, the Canon Copy app icon, and Linkport.in copyright metadata.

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
