import AppKit
import Foundation
import Testing

@Test func secretaryAssetHasTransparentCanvasForDarkSurfaces() throws {
    let testFile = URL(fileURLWithPath: #filePath)
    let root = testFile
        .deletingLastPathComponent() // MeetingScribeAppTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // repository root
    let assetURL = root.appendingPathComponent("Sources/MeetingScribe/Resources/secretary.png")
    let image = try #require(NSImage(contentsOf: assetURL))
    let cgImage = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
    let data = try #require(cgImage.dataProvider?.data as Data?)
    let bytes = [UInt8](data)
    let bytesPerPixel = 4
    func alpha(atX x: Int, y: Int) -> UInt8 {
        bytes[(y * cgImage.width + x) * bytesPerPixel + 3]
    }

    #expect(alpha(atX: 0, y: 0) == 0)
    #expect(alpha(atX: cgImage.width - 1, y: cgImage.height - 1) == 0)
    #expect(alpha(atX: cgImage.width / 2, y: cgImage.height / 2) > 0)
}

@Test func packagedInfoDeclaresAnExplicitAppIconFile() throws {
    let testFile = URL(fileURLWithPath: #filePath)
    let root = testFile
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let plistURL = root.appendingPathComponent("Sources/MeetingScribe/Resources/Info.plist")
    let plist = try #require(NSDictionary(contentsOf: plistURL) as? [String: Any])
    #expect(plist["CFBundleIconFile"] as? String == "AppIcon.icns")
    #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("Sources/MeetingScribe/Resources/AppIcon.icns").path))
}

@Test func appIconContainsVisiblePixelsForDarkAndLightSurfaces() throws {
    let testFile = URL(fileURLWithPath: #filePath)
    let root = testFile
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let iconURL = root.appendingPathComponent("Sources/MeetingScribe/Resources/AppIcon.icns")
    let image = try #require(NSImage(contentsOf: iconURL))
    let cgImage = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
    let data = try #require(cgImage.dataProvider?.data as Data?)
    let bytes = [UInt8](data)
    let alphaValues = stride(from: 3, to: bytes.count, by: 4).map { bytes[$0] }
    #expect(alphaValues.contains(where: { $0 > 0 }))

    // A dark desktop must still reveal the light secretary mark; alpha alone
    // would allow an all-black/transparent icon to regress unnoticed.
    let brightPixelCount = stride(from: 0, to: bytes.count - 3, by: 4).reduce(into: 0) { count, index in
        let red = bytes[index]
        let green = bytes[index + 1]
        let blue = bytes[index + 2]
        let alpha = bytes[index + 3]
        if alpha > 0 && max(red, green, blue) >= 180 { count += 1 }
    }
    #expect(brightPixelCount > 128)
}

@Test func secretaryMarkRemainsVisibleWhenCompositedOnGraphite() throws {
    let testFile = URL(fileURLWithPath: #filePath)
    let root = testFile
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    let assetURL = root.appendingPathComponent("Sources/MeetingScribe/Resources/secretary.png")
    let mark = try #require(NSImage(contentsOf: assetURL))

    let canvas = NSImage(size: NSSize(width: 192, height: 128))
    canvas.lockFocus()
    NSColor(red: 0.12, green: 0.16, blue: 0.18, alpha: 1).setFill()
    NSRect(origin: .zero, size: canvas.size).fill()
    mark.draw(in: NSRect(x: 24, y: 16, width: 144, height: 96),
              from: .zero,
              operation: .sourceOver,
              fraction: 1)
    canvas.unlockFocus()

    let cgImage = try #require(canvas.cgImage(forProposedRect: nil, context: nil, hints: nil))
    let data = try #require(cgImage.dataProvider?.data as Data?)
    let bytes = [UInt8](data)
    let brightPixelCount = stride(from: 0, to: bytes.count - 3, by: 4).reduce(into: 0) { count, index in
        let red = bytes[index]
        let green = bytes[index + 1]
        let blue = bytes[index + 2]
        if max(red, green, blue) >= 180 { count += 1 }
    }
    #expect(brightPixelCount > 128)
}

@Test func historicalModelProbeScriptsCannotReintroduceLocalRuntimePaths() throws {
    let testFile = URL(fileURLWithPath: #filePath)
    let root = testFile
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    for name in ["check-speakers.sh", "run-speech-benchmark.sh"] {
        let url = root.appendingPathComponent("scripts").appendingPathComponent(name)
        let source = try String(contentsOf: url, encoding: .utf8)
        #expect(source.contains("online services only"))
        #expect(!source.contains("WhisperKit"))
        #expect(!source.contains("SpeakerKit"))
        #expect(!source.contains("LocalModelFiles.swift"))
        #expect(!source.contains("TranscriptionEngine.swift"))
    }
}
