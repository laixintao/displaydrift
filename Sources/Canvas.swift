import AppKit
import Metal
import QuartzCore
import CoreVideo

struct Scene {
    var size: SIMD2<Float>
    var shift: SIMD2<Float>
    var time: Float
    var mode: UInt32
    var dock: SIMD4<Float>
    var top: Float
    var systemWallpaper: UInt32 = 0

    static func offset(at seconds: Double, idleFor: Double = .infinity) -> SIMD2<Float> {
        let ramp = min(1, max(0, (idleFor - 20) / 35))
        let amplitude = Float(ramp * ramp * (3 - 2 * ramp))
        return amplitude * SIMD2(Float(5 * sin(seconds * 2 * .pi / 227)),
                                 Float(4 * sin(seconds * 2 * .pi / 283)))
    }
}

struct GraphicsError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

final class Painter {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let empty: MTLTexture
    private let cache: CVMetalTextureCache

    init(shader: URL) throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw GraphicsError(message: "Metal 图形设备不可用")
        }
        self.device = device
        self.queue = queue
        let library = try device.makeLibrary(source: String(contentsOf: shader, encoding: .utf8), options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "fullscreen")
        descriptor.fragmentFunction = library.makeFunction(name: "protect")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        let pixel = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        var textureCache: CVMetalTextureCache?
        guard let empty = device.makeTexture(descriptor: pixel),
              CVMetalTextureCacheCreate(nil, nil, device, nil, &textureCache) == kCVReturnSuccess,
              let textureCache else { throw GraphicsError(message: "无法创建显示缓冲区") }
        self.empty = empty
        cache = textureCache
    }

    func wrap(_ pixels: CVPixelBuffer) -> CVMetalTexture? {
        var output: CVMetalTexture?
        let result = CVMetalTextureCacheCreateTextureFromImage(nil, cache, pixels, nil, .bgra8Unorm,
            CVPixelBufferGetWidth(pixels), CVPixelBufferGetHeight(pixels), 0, &output)
        return result == kCVReturnSuccess ? output : nil
    }

    @discardableResult
    func render(_ scene: Scene, to target: MTLTexture, source: MTLTexture?,
                drawable: CAMetalDrawable? = nil, retainedFrame: CVMetalTexture? = nil) -> MTLCommandBuffer? {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        var uniforms = scene
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Scene>.stride, index: 0)
        encoder.setFragmentTexture(source ?? empty, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        if let drawable { buffer.present(drawable) }
        if let retainedFrame { buffer.addCompletedHandler { _ in withExtendedLifetime(retainedFrame) {} } }
        buffer.commit()
        return buffer
    }
}

@MainActor
final class Canvas: NSView {
    let surface = CAMetalLayer()
    let painter: Painter
    init(size: NSSize, scale: CGFloat, painter: Painter, opaque: Bool) {
        self.painter = painter
        super.init(frame: NSRect(origin: .zero, size: size))
        surface.device = painter.device
        surface.pixelFormat = .bgra8Unorm
        surface.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        surface.isOpaque = opaque
        surface.contentsScale = scale
        surface.drawableSize = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        self.layer = surface
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }

    @discardableResult
    func draw(_ scene: Scene, frame: CVMetalTexture? = nil) -> Bool {
        guard let drawable = surface.nextDrawable() else { return false }
        return painter.render(scene, to: drawable.texture, source: frame.flatMap(CVMetalTextureGetTexture),
                              drawable: drawable, retainedFrame: frame) != nil
    }
}
