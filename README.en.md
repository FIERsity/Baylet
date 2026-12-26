<p align="center"><img src="docs/design/icon.png" width="96" alt=""></p>
<h1 align="center">Baylet · 小泊</h1>
<p align="center">Keep files at the edge of your screen while you switch windows.</p>

[简体中文](README.md) · [Download for Mac](https://github.com/FIERsity/Baylet/releases/latest) · [MIT license](LICENSE)

Baylet is an open-source macOS menu bar app built with Swift, AppKit, Liquid Glass and Quick Look. The app currently uses Simplified Chinese. It runs on Apple silicon and Intel Macs that support macOS 26 or later.

![The resting edge, an active drop and the open shelf](docs/design/native.png)

## Install

Download **Baylet-0.3.1-universal.dmg** or the universal ZIP from [Releases](https://github.com/FIERsity/Baylet/releases/tag/v0.3.1). Quit any running copy of Baylet. Open the disk image, drag Baylet to Applications, eject the image and open the app. With the ZIP, extract the application first. You do not need Xcode, command line developer tools or Python.

On Apple silicon the universal app runs natively. Leave “Open using Rosetta” unchecked if that option is shown in Finder. See [Apple’s Rosetta support timeline](https://support.apple.com/en-us/102527).

**First launch.** This build is ad hoc signed. It has no Apple Developer ID signature or notarization and did not pass the default Gatekeeper distribution assessment. GitHub verifies the commit containing the [SHA-256 checksums](releases/v0.3.1/SHA256SUMS). That verification does not confer Apple developer trust.

Compare the download to the checksum in the verified commit linked from the release notes. In Terminal, enter <code>shasum -a 256 </code> followed by a space, drag the download into the window and press Return. If the digest matches and you trust the source, follow [Apple's instructions](https://support.apple.com/en-us/102445) for the **Open Anyway** option in System Settings → Privacy &amp; Security after the first launch attempt. Stop if the file is damaged, the checksum differs or macOS identifies malware.

## Use the shelf

1. Drag files or folders from Finder to the right edge of the display, away from the corners. Release when the glass bubble appears.
2. Click the small arc that stays at the edge to open the shelf. Point at the arc to see the count. Switch between the list and the grid using the toolbar.
3. Drag the selected files to another window. Drag the shelf title to send everything, or click the title to select all. Baylet requests a copy and keeps references by default.

| Task | Control |
| --- | --- |
| Find by filename or enclosing folder | ⌘F, then ↓ or Return to select the first result |
| Grid or list | ⌘1 or ⌘2 |
| Select multiple | ⌘-click or ⇧-click |
| Preview or open | Space or Return |
| Show in Finder | ⌘R |
| Remove references | Delete |
| Undo the most recent removal or clear | ⌘Z |
| Exit search or dismiss the shelf | Esc |
| Toggle the shelf globally | Enable ⌃⌥B in the menu |

Right-click the menu bar icon for options, including the left edge, launch at login and removing transferred references when a recipient reports a successful copy. A copy receipt cannot confirm that an online upload has finished.

## Files and privacy

- The shelf uses local file bookmarks. Moving or deleting an original, losing access or disconnecting a drive can leave a reference unavailable. Right-click an unavailable entry and choose **重新定位原件…** to reconnect it.
- To preserve a particular version, right-click a single regular file, choose **保留独立副本…** and select a folder. The shelf switches to the new file when copying succeeds. The original remains untouched. Existing names are never overwritten. Keep the originals of files that require special permissions or executable bits.
- Removing or clearing references never deletes originals or copies. The local index at <code>~/Library/Application Support/Baylet/shelf-v1.json</code> contains private file paths. Do not share this file.
- Baylet does not read the general clipboard or make its own network requests. macOS may download cloud-backed files for previews or access. Web URLs, plain text and promised files are outside this release's scope.

## Develop

For contributors, use macOS 26+, Xcode 26+ and Swift 6.2+. The app has no third-party runtime dependencies.

~~~sh
swift test
./scripts/package.sh
./scripts/check-runtime.sh "$PWD/dist/Baylet.app"
~~~

The tests need a graphical login session. The runtime check runs against the packaged app with access to development tools restricted. The default build is universal. Set <code>BAYLET_ARCHS=native</code> for a local-only build. See the [contribution guide](CONTRIBUTING.md) for disk images, checksums and manual testing.

## License

The source code and build scripts are distributed under the [MIT License](LICENSE). Screenshots show native controls, file icons supplied by macOS and installed apps, and sample data. The respective owners retain rights to their names and icons.
