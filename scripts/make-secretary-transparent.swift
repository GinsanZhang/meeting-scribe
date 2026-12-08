import AppKit
import Foundation

guard CommandLine.arguments.count == 3 else {
    fputs("usage: make-secretary-transparent.swift input.png output.png\n", stderr)
    exit(2)
}

let input = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2])
guard let image = NSImage(contentsOf: input),
      let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fputs("could not load input image\n", stderr)
    exit(1)
}

let width = source.width
let height = source.height
let bytesPerPixel = 4
let bytesPerRow = width * bytesPerPixel
var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let context = CGContext(
    data: &pixels,
    width: width,
    height: height,
    bitsPerComponent: 8,
    bytesPerRow: bytesPerRow,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fputs("could not create bitmap context\n", stderr)
    exit(1)
}
context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))

func isBackground(_ offset: Int) -> Bool {
    let red = Int(pixels[offset])
    let green = Int(pixels[offset + 1])
    let blue = Int(pixels[offset + 2])
    let alpha = Int(pixels[offset + 3])
    guard alpha > 0 else { return true }
    return max(red, max(green, blue)) < 110
}

// Remove only dark pixels connected to the canvas edge. This keeps the mascot's
// enclosed brown eyes while removing the black studio background and vignette.
var background = [Bool](repeating: false, count: width * height)
var queue = [(Int, Int)]()
for x in 0..<width {
    queue.append((x, 0))
    queue.append((x, height - 1))
}
for y in 0..<height {
    queue.append((0, y))
    queue.append((width - 1, y))
}
var cursor = 0
while cursor < queue.count {
    let (x, y) = queue[cursor]
    cursor += 1
    guard x >= 0, x < width, y >= 0, y < height else { continue }
    let index = y * width + x
    guard !background[index], isBackground(index * bytesPerPixel) else { continue }
    background[index] = true
    queue.append((x - 1, y))
    queue.append((x + 1, y))
    queue.append((x, y - 1))
    queue.append((x, y + 1))
}

for index in background.indices where background[index] {
    pixels[index * bytesPerPixel + 3] = 0
}

guard let result = context.makeImage() else {
    fputs("could not create output image\n", stderr)
    exit(1)
}
let representation = NSBitmapImageRep(cgImage: result)
guard let data = representation.representation(using: .png, properties: [:]) else {
    fputs("could not encode output image\n", stderr)
    exit(1)
}
try data.write(to: output)
