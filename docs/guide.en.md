# Using Baylet

[Installation](installation.en.md) · [简体中文](guide.md) · [Home](../README.en.md)

## Screen edges

Drag files or folders from Finder to the edge. The glass bubble follows the pointer along the edge. Release to add the files or drag away to cancel. An empty shelf hides its handle.

Hover over the arc to see the file count. Click the arc or the menu bar tray to open the shelf. Click the same spot again to close it. Moving the pointer away keeps the shelf open. Click outside or press Esc to dismiss it.

## Settings

<img src="design/settings.png" width="462" alt="Dock position, shelf preferences and general settings">

Right-click the tray or click the ellipsis in the shelf, then choose **设置**. The default is the lower right. Select **左侧** for left, **右侧** for right or **两侧** for both. Click the opposite handle to move the shelf there with your selection intact. With both enabled, the shortcut and menu bar prefer the nearest handle on the current display. Baylet avoids shared display boundaries, hot corners and a side Dock.

Choose a height and a list or grid view. Optionally enable launch at login, the global shortcut or removal after a successful transfer. The last option removes references only when a recipient reports a copy. The receipt cannot confirm completion of a later upload.

## Shortcuts

| Task | Control |
| --- | --- |
| Settings | ⌘, when the shelf is open |
| Find by filename or enclosing folder | ⌘F, then ↓ or Return to select the first result |
| Grid or list | ⌘1 or ⌘2 |
| Select multiple | ⌘-click or ⇧-click |
| Preview or open | Space or Return |
| Show in Finder | ⌘R |
| Remove references | Delete |
| Undo the most recent removal or clear | ⌘Z |
| Exit search or dismiss the shelf | Esc |
| Toggle the shelf globally | Enable ⌃⌥B in Settings |

## Files and privacy

- The shelf uses local file bookmarks. Moving or deleting an original, losing access or disconnecting a drive can leave a reference unavailable. Right-click an unavailable entry and choose **重新定位原件…** to reconnect it.
- To preserve a particular version, right-click a single regular file, choose **保留独立副本…** and select a folder. The shelf switches to the new file when copying succeeds. The original remains untouched. Existing names are never overwritten. Keep the originals of files that require special permissions or executable bits.
- Removing or clearing references never deletes originals or copies. The local index at <code>~/Library/Application Support/Baylet/shelf-v1.json</code> contains private file paths. Do not share this file.
- Baylet does not read the general clipboard or make its own network requests. macOS may download cloud-backed files for previews or access. Web URLs, plain text and promised files are outside this release's scope.
