# 参与 Baylet · Contributing

欢迎提交问题和小范围改进。请使用临时文件复现问题，隐去真实文件路径、用户名、屏幕上的个人内容和所有凭据。请勿上传本地暂存索引。

## Run locally

Use macOS 26 or later, Xcode 26 or later and Swift 6.2+. Open <code>Package.swift</code> in Xcode or use the commands below in a graphical login session.

~~~sh
swift test -Xswiftc -warnings-as-errors -Xswiftc -strict-concurrency=complete
./scripts/package.sh
./scripts/check-runtime.sh "$PWD/dist/Baylet.app"
~~~

The default package contains both arm64 and x86_64. Set <code>BAYLET_ARCHS=native</code> for a native-only local build. Set <code>BAYLET_SIGN_IDENTITY</code> only if you have a local Developer ID identity. The app requires no third-party runtime libraries.

If the checkout lives in a synced folder, Finder can add metadata to an unpacked app and invalidate its signature. Set <code>BAYLET_BUILD_DIR</code> and <code>BAYLET_DIST_DIR</code> to separate, local, unsynced directories before packaging. Use that distribution directory for the installation check and the release files as well.

The test helper uses a dedicated named pasteboard and temporary files. It is excluded from the app bundle. To try a build, quit an existing copy first. Regular launches share the same local shelf. The installation check uses temporary data and does not open the production shelf.

## Before a pull request

- Keep file operations explicit. A normal drop records references. Removing records must never delete files.
- Test file changes with disposable samples, including duplicates, renamed originals and interrupted transfers. Confirm the source and destination bytes when testing Finder.
- Check list and grid layouts in light and dark appearances. Respect Reduce Motion, avoid hot corners and keep normal clicks available at the edge.
- Describe what changed, which macOS version and chipset you used, and what remains untested. Report issues with redacted paths. Do not upload a real <code>shelf-v1.json</code>, credentials, signing identities or private screenshots.

## Distribution builds

Packaging the optional disk image requires Python 3.10+ on the build Mac. Users of the app do not need those tools.

~~~sh
python3 -m venv .build/dmg-venv
source .build/dmg-venv/bin/activate
python3 -m pip install -r scripts/dmg-requirements.txt
./scripts/distribute.sh
(cd dist/release && shasum -a 256 -c SHA256SUMS)
~~~

Verify both archives before publishing. Changes to an archive require a new checksum. The signed checksum commit establishes a digest for a specific release. Developer ID signing and Apple notarization are separate distribution steps.

## Verifying a release draft

The repository owner can start **Sign release checksums** manually on <code>main</code> after uploading the DMG, ZIP and SHA256SUMS to a draft that targets the current commit. Use the numeric release ID. The job downloads the three draft assets, checks GitHub's digests, recomputes both SHA-256 values and compares the full manifest. It never runs the downloads. The job uses GitHub's commit API to add just the matching manifest.

Before publication, verify the new commit's signature and its parent, confirm the release assets still match, and target the signed commit. The workflow does not publish releases or use Apple signing credentials. Only test the Intel slice on an Intel Mac. Forcing it on Apple silicon may trigger a Rosetta compatibility notification.

## Project layout

- <code>Sources/ShelfCore</code> manages bookmarks, persistence, independent copies and screen geometry.
- <code>Sources/Baylet</code> implements the menu bar app, settings, file views and drag sessions.
- <code>Tests</code> contains automated checks and the isolated pasteboard peer.

Source code and build scripts use the [MIT License](LICENSE). Screenshots use sample files and native controls. The respective owners retain rights to their app names and icons.
