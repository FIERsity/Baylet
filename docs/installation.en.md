# Installing Baylet

[简体中文](installation.md) · [User guide](guide.en.md) · [Home](../README.en.md)

Download the universal DMG or ZIP from [Releases](https://github.com/FIERsity/Baylet/releases/latest). Baylet runs on macOS 26 or later and requires no Xcode, command line developer tools or Python.

Quit any running copy. Open the DMG, drag Baylet into Applications and eject the image. With a ZIP, extract the app first. Launch Baylet from Applications. Upgrading preserves existing references and edge preferences.

## First launch

This build is ad hoc signed, without a Developer ID signature or Apple notarization. It fails the default Gatekeeper distribution assessment. The GitHub-verified commit identifies the checksums for each release. Apple distribution signing is a separate process.

Open the checksum manifest linked from the release. In Terminal, type <code>shasum -a 256 </code> followed by a space, drag the downloaded archive into the window, press Return, and compare the complete SHA-256 digest for that file.

If macOS cannot verify the developer, first confirm the source and checksum. If you trust the download, follow [Apple’s instructions](https://support.apple.com/en-us/102445) for **Open Anyway** under System Settings → Privacy &amp; Security after trying to open the app. Stop if the file is damaged, the checksum differs or macOS identifies malware.

## Apple silicon

The universal build runs natively on Apple silicon. If you previously ran it in Intel mode, check Get Info in Finder and leave “Open using Rosetta” unchecked if shown. See [Apple’s Rosetta guide](https://support.apple.com/en-us/102527).
