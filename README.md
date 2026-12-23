# BubbleRead

A menu bar app for reading English comics on Apple Silicon Macs with macOS 15 or later. Capture a speech bubble, check a Korean translation and save useful phrases as Markdown for Obsidian.

## Install

Download the **BubbleRead-Install** ZIP from [Releases](https://github.com/soopeach/BubbleRead/releases/latest), unzip and open BubbleRead-Install. Save any unfinished translations before replacing an older version. The 0.5.1 release app and installer are signed with Developer ID and notarized by Apple. macOS may ask for screen recording permission again. Local development builds use ad hoc signatures.

## Read and review

- Press ⇧⌘7 to select a region. For clipboard OCR, copy an image with ⌃⇧⌘4 and use ⇧⌘V in BubbleRead.
- Edit recognition errors and press ⌘Return. Select text and choose **선택 번역** for a phrase. Use **전체 대사** to return.
- Choose an Obsidian vault and enter the series and issue. Press ⌘S to save. Issue notes and Daily Review live under Marvel Comics. Images and on-device AI explanations are optional.
- Use ⇧⌘M for compact mode. The menu bar controls always-on-top mode.
- The app uses local Tesseract when installed, otherwise Vision. Apple Translation can require a language model download. Optional Foundation Models features require a compatible Mac with Apple Intelligence on macOS 26 or later.

## Updates and privacy

Starting with 0.5.0, Sparkle checks GitHub Releases periodically while the app is running. Use **업데이트 확인…** for a manual check or toggle **자동으로 업데이트 확인**. Confirm installation in the update dialog. The signing public key is in Info.plist. The app verifies the archive signature before extraction. Update requests contact GitHub. Captures and notes are not uploaded to GitHub. Files in synced folders may be synced by your storage provider.

## Build

Use Xcode 26 or compatible Swift tools on macOS. Run `bash build.sh` to download the pinned Sparkle release, verify its checksum, build and run local tests. Run `bash installer.sh` for the optional installer. Sparkle's license is bundled with the app.

Maintainers increment both version fields, rebuild, sign nested components and the app with Developer ID, notarize and staple the app, then run `BR_SIGNING_KEY=/absolute/private/path bash package.sh`. Rebuild the installer using the stapled app, sign and notarize the installer, staple it and repackage it with ditto. Publish the app ZIP, installer ZIP and appcast.xml from .build together as a stable GitHub release tagged v followed by the short version. Never commit a signing key. Forks must supply their own update URL and public key before distributing builds.
