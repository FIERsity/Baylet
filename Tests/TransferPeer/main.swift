import AppKit

// AppKit issues a one-use file extension to a different process for each URL.
// Exercise the same boundary as Finder without touching the general pasteboard.
let args = Array(CommandLine.arguments.dropFirst())
guard args.count >= 3, let nonce = UUID(uuidString: args[1]) else { exit(2) }
let board = NSPasteboard(name: NSPasteboard.Name("BayletTests-" + nonce.uuidString))
let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path + "/"
let expected = args.dropFirst(2).map { URL(fileURLWithPath: $0).resolvingSymlinksInPath() }
guard expected.allSatisfy({ $0.path.hasPrefix(root) }) else { exit(3) }
switch args[0] {
case "offer":
    board.clearContents()
    guard board.writeObjects(expected.map { $0 as NSURL }) else { exit(4) }
case "verify":
    let received = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
    guard let received,
          received.map({ $0.resolvingSymlinksInPath().path }) == expected.map(\.path) else { exit(5) }
    for url in received where !url.hasDirectoryPath {
        guard (try? Data(contentsOf: url)) == Data("test".utf8) else { exit(6) }
    }
default:
    exit(7)
}
