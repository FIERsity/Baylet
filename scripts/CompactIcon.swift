// Keep iconutil's small Finder artwork lossless. Encode the high-resolution
// representations as compact JPEG 2000 with alpha, using macOS ImageIO.
import AppKit
import ImageIO

enum IconError: Error { case invalid, missingRepresentation }

func uint32(_ value: Int) -> Data {
    var word = UInt32(value).bigEndian
    return Data(bytes: &word, count: 4)
}

func compact(_ original: Data) -> Data {
    guard let input = CGImageSourceCreateWithData(original as CFData, nil),
          let image = CGImageSourceCreateImageAtIndex(input, 0, nil), image.width >= 256 else { return original }
    let quality = image.width >= 1024 ? 0.25 : image.width >= 512 ? 0.38 : 0.55
    let result = NSMutableData()
    guard let output = CGImageDestinationCreateWithData(result, "public.jpeg-2000" as CFString, 1, nil) else {
        return original
    }
    CGImageDestinationAddImage(output, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    guard CGImageDestinationFinalize(output), result.length < original.count,
          let decoded = CGImageSourceCreateWithData(result, nil),
          let check = CGImageSourceCreateImageAtIndex(decoded, 0, nil),
          check.width == image.width, check.height == image.height, check.alphaInfo != .none else { return original }
    return result as Data
}

let url = URL(fileURLWithPath: CommandLine.arguments[1])
let source = try Data(contentsOf: url)
// The disk image needs a small volume icon, not a second copy of every
// large application icon. Read the existing bundle and write a separate file.
let volume = CommandLine.arguments.count == 3
let destination = volume ? URL(fileURLWithPath: CommandLine.arguments[2]) : url
guard source.count >= 8, source.prefix(4) == Data("icns".utf8) else { throw IconError.invalid }
var body = Data()
var offset = 8
while offset + 8 <= source.count {
    let kind = source[offset..<(offset+4)]
    let length = source[(offset+4)..<(offset+8)].reduce(0) { ($0 << 8) | Int($1) }
    guard length >= 8, length <= source.count - offset else { throw IconError.invalid }
    var payload = Data(source[(offset+8)..<(offset+length)])
    let tag = String(decoding: kind, as: UTF8.self)
    if volume, ["ic08", "ic09", "ic10", "ic14"].contains(tag) {
        offset += length
        continue
    }
    if !volume, ["ic08", "ic09", "ic10", "ic13", "ic14"].contains(tag) {
        payload = compact(payload)
    }
    body.append(kind)
    body.append(uint32(payload.count + 8))
    body.append(payload)
    offset += length
}

let file = Data("icns".utf8) + uint32(body.count + 8) + body
guard offset == source.count, let before = NSImage(data: source), let after = NSImage(data: file),
      (volume ? [16, 32, 32, 64, 128, 256] : before.representations.map(\.pixelsWide).sorted())
        == after.representations.map(\.pixelsWide).sorted(),
      after.representations.contains(where: { $0.pixelsWide == (volume ? 256 : 1024) }) else {
    throw IconError.missingRepresentation
}
try file.write(to: destination, options: .atomic)
print("Icon \(source.count) → \(file.count) bytes, \(after.representations.count) representations")
