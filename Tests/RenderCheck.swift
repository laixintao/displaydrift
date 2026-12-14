import Foundation
import Metal
import AppKit

@main
struct RenderCheck {
    static func main() throws {
        let portrait = CGRect(x: -1440, y: -600, width: 1440, height: 2560)
        precondition(!CaptureScope.intersects(CGRect(x: 0, y: 10, width: 500, height: 300), display: portrait))
        precondition(CaptureScope.intersects(CGRect(x: -1, y: 10, width: 500, height: 300), display: portrait))
        precondition(!CaptureScope.intersects(CGRect(x: -500, y: -700, width: 300, height: 99), display: portrait))
        precondition(!CaptureScope.includes(owner: "com.apple.Dock") && CaptureScope.includes(owner: "com.apple.finder"))
        if CommandLine.arguments.contains("--allow-headless") && MTLCreateSystemDefaultDevice() == nil {
            precondition(Scene.offset(at: 57, idleFor: 0) == .zero)
            precondition(Scene.offset(at: 57, idleFor: 55).x > 4)
            print("Window selection and motion checks passed. GPU rendering requires a Metal device.")
            return
        }
        let width = 64, height = 48
        let painter = try Painter(shader: URL(fileURLWithPath: "Resources/Protection.metal"))
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm,
                                                             width: width, height: height, mipmapped: false)
        desc.storageMode = .shared
        desc.usage = [.renderTarget, .shaderRead]
        guard let target = painter.device.makeTexture(descriptor: desc),
              let source = painter.device.makeTexture(descriptor: desc) else { fatalError("No textures") }
        let region = MTLRegionMake2D(0, 0, width, height)
        // Transparent desktop with white, black, and gray flat windows.
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 4..<44 {
            for x in 5..<59 {
                pixels[(y * width + x) * 4 + 3] = 255
            }
        }
        for y in 10..<38 {
            for x in 12..<52 {
                let i = (y * width + x) * 4
                let value: UInt8 = x < 25 ? 250 : (x < 39 ? 0 : 127)
                for channel in 0..<3 { pixels[i + channel] = value }
                pixels[i + 3] = 255
            }
        }
        pixels.withUnsafeBytes { source.replace(region: region, mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: width * 4) }
        var scene = Scene(size: SIMD2(Float(width), Float(height)), shift: .zero,
                          time: 0, mode: 0, dock: SIMD4(20, 44, 44, 48), top: 4)
        func render() -> [UInt8] {
            guard let buffer = painter.render(scene, to: target, source: source) else { fatalError("Render failed") }
            buffer.waitUntilCompleted()
            precondition(buffer.status == .completed, "GPU command failed")
            var output = [UInt8](repeating: 0, count: pixels.count)
            output.withUnsafeMutableBytes {
                target.getBytes($0.baseAddress!, bytesPerRow: width * 4, from: region, mipmapLevel: 0)
            }
            return output
        }
        let startup = render()
        let middle = (24 * width + 32) * 4
        precondition(startup[middle] > 60 && startup[middle + 3] == 255, "Tide starts dark or transparent")
        scene.systemWallpaper = 1
        let native = render()
        precondition(native[middle] > 0 && native[middle + 3] < 64, "Native wallpaper hidden")
        scene.systemWallpaper = 0
        for mode: UInt32 in [0, 2] {
            scene.mode = mode
            scene.time = 0
            scene.shift = .zero
            let initial = render()
            var changed = [Bool](repeating: false, count: width * height)
            for second in stride(from: 5, through: 300, by: 5) {
                scene.time = Float(second)
                scene.shift = Scene.offset(at: Double(second))
                let next = render()
                for i in changed.indices where !changed[i] {
                    changed[i] = initial[i*4] != next[i*4] || initial[i*4+1] != next[i*4+1] || initial[i*4+2] != next[i*4+2]
                }
            }
            precondition(changed.allSatisfy { $0 }, "Static pixels in mode \(mode)")
        }
        scene.mode = 2
        scene.time = 0
        scene.shift = .zero
        let start = render()
        scene.shift = SIMD2(4, -3)
        let shifted = render()
        func blue(_ frame: [UInt8], _ x: Int, _ y: Int) -> UInt8 { frame[(y * width + x) * 4] }
        precondition(blue(start, 13, 16) > 220 && blue(shifted, 13, 16) < 60, "Window did not move right")
        precondition(blue(start, 19, 8) < 60 && blue(shifted, 19, 8) > 220, "Window did not move up")
        // The entire bright rectangle must translate identically, including all four edges.
        for y in 0..<height {
            for x in 0..<width {
                let wasBright = x >= 4 && y + 3 < height && blue(start, x - 4, y + 3) > 220
                precondition((blue(shifted, x, y) > 220) == wasBright, "Local deformation at \(x), \(y)")
            }
        }
        for idle in [0.0, 0.5, 10, 20] {
            precondition(Scene.offset(at: 57, idleFor: idle) == .zero, "Movement during interaction")
        }
        precondition(Scene.offset(at: 57, idleFor: 55) == Scene.offset(at: 57))
        scene.mode = 1
        let overlay = render()
        func alpha(_ x: Int, _ y: Int) -> UInt8 { overlay[(y * width + x) * 4 + 3] }
        precondition(alpha(0, 0) == 255 && alpha(31, 46) == 255 && alpha(31, 24) < 20)
        if CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--preview" {
            let w = 450, h = 800
            desc.width = w
            desc.height = h
            guard let preview = painter.device.makeTexture(descriptor: desc) else { fatalError("Preview texture") }
            scene.size = SIMD2(Float(w), Float(h))
            scene.time = 0
            scene.mode = 0
            let buffer = painter.render(scene, to: preview, source: nil)!
            buffer.waitUntilCompleted()
            var bytes = [UInt8](repeating: 0, count: w*h*4)
            bytes.withUnsafeMutableBytes {
                preview.getBytes($0.baseAddress!, bytesPerRow: w*4,
                    from: MTLRegionMake2D(0,0,w,h), mipmapLevel: 0)
            }
            let provider = CGDataProvider(data: Data(bytes) as CFData)!
            let bitmap = CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue))
            let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w*4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: bitmap, provider: provider,
                decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!
                .write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
        }
        print("Passed GPU checks for pixel variation, rigid window motion, interaction alignment, menu and Dock coverage.")
    }
}
