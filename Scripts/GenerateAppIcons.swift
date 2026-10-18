import AppKit

/// Run from the repository root; see README for the compile command.
@main struct GenerateAppIcons {
    static func png(_ image: NSImage, pixels: Int) throws -> Data {
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { throw CocoaError(.fileWriteUnknown) }
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.cgContext.clear(CGRect(x: 0, y: 0, width: pixels, height: pixels))
        image.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels), from: .zero, operation: .sourceOver, fraction: 1)
        guard let data = rep.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        return data
    }
    @MainActor static func main() throws {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let iconset = root.appendingPathComponent(".build/AppIcon.iconset")
        try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
        let image = ToolboxIconArtwork.image(.original)
        for size in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let data = try png(image, pixels: size * scale)
                let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
                try data.write(to: iconset.appendingPathComponent(name))
                if size * scale == 1024 { try data.write(to: root.appendingPathComponent("AppIcon-1024.png")) }
            }
        }
        let process = Process(); process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
        process.arguments = ["-c", "icns", iconset.path, "-o", root.appendingPathComponent("MacToolboxBar.app/Contents/Resources/AppIcon.icns").path]
        try process.run(); process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }

        let preview = NSImage(size: NSSize(width: 768, height: 768), flipped: false) { _ in
            NSColor(srgbRed: 0.94, green: 0.96, blue: 0.98, alpha: 1).setFill()
            NSRect(x: 0, y: 0, width: 768, height: 768).fill()
            for (index, style) in ToolboxIconStyle.allCases.enumerated() {
                let x = CGFloat(index) * 256
                let artwork = ToolboxIconArtwork.image(style)
                let name = style == .original ? "Mac Toolbox" : style.rawValue
                (name as NSString).draw(at: NSPoint(x: x + 36, y: 676), withAttributes: [.font: NSFont.systemFont(ofSize: 19, weight: .semibold), .foregroundColor: NSColor.labelColor])
                artwork.draw(in: NSRect(x: x + 24, y: 430, width: 208, height: 208))
                for (offset, size) in [64, 32, 16].enumerated() {
                    let column = x + 26 + CGFloat(offset) * 78
                    artwork.draw(in: NSRect(x: column, y: 312, width: CGFloat(size), height: CGFloat(size)))
                    ("\(size) px" as NSString).draw(at: NSPoint(x: column, y: 282), withAttributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor])
                }
                NSColor(srgbRed: 0.07, green: 0.10, blue: 0.15, alpha: 1).setFill()
                NSRect(x: x, y: 0, width: 256, height: 230).fill()
                artwork.draw(in: NSRect(x: x + 64, y: 52, width: 128, height: 128))
            }
            return true
        }
        let design = root.appendingPathComponent("Design")
        try FileManager.default.createDirectory(at: design, withIntermediateDirectories: true)
        try png(image, pixels: 256).write(to: design.appendingPathComponent("AppIcon-256.png"))
        try png(preview, pixels: 768).write(to: design.appendingPathComponent("AppIcon-Preview.png"))
        print("Generated 10 icon representations, AppIcon.icns, 1024px source and size previews.")
    }
}
