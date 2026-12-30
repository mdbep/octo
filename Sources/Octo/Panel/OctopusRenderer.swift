import Metal
import QuartzCore
import simd

/// Dibuja una postura del pulpo en una capa de Metal o en una imagen.
final class OctopusRenderer {
    static let shared = OctopusRenderer()
    static let pixelFormat = MTLPixelFormat.bgra8Unorm

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLComputePipelineState

    private struct Scene {
        var view: SIMD4<Float>, skin: SIMD4<Float>, lit: SIMD4<Float>
        var head: SIMD4<Float>, eyes: SIMD4<Float>, mood: SIMD4<Float>
    }

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(maxCommandBufferCount: 3) else { return nil }
        do {
            let library = try device.makeLibrary(source: OctopusShader.source, options: nil)
            guard let kernel = library.makeFunction(name: "octopus_kernel") else { return nil }
            pipeline = try device.makeComputePipelineState(function: kernel)
        } catch {
            NSLog("Octo: no se pudo preparar el dibujo: \(error)")
            return nil
        }
        self.device = device
        self.queue = queue
    }

    func draw(_ pose: OctopusPose, dark: Bool, scale: CGFloat, to drawable: CAMetalDrawable) {
        guard let buffer = encode(pose, dark: dark, scale: scale, into: drawable.texture) else { return }
        buffer.present(drawable)
        buffer.commit()
    }

    func image(_ pose: OctopusPose, dark: Bool, scale: CGFloat) -> CGImage? {
        let width = Int(OctopusPose.size.width * scale), height = Int(OctopusPose.size.height * scale)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Self.pixelFormat, width: width, height: height, mipmapped: false)
        descriptor.usage = [.shaderWrite, .shaderRead]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor), let buffer = encode(pose, dark: dark, scale: scale, into: texture) else { return nil }
        buffer.commit()
        buffer.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: info),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private func encode(_ pose: OctopusPose, dark: Bool, scale: CGFloat, into texture: MTLTexture) -> MTLCommandBuffer? {
        guard let buffer = queue.makeCommandBuffer(), let encoder = buffer.makeComputeCommandEncoder() else { return nil }

        let center = pose.headCenter
        let lid = max(pose.lid.value, pose.blink)
        let breath = 1 + 0.012 * sin(pose.phase * 1.3)
        var scene = Scene(view: SIMD4(Float(OctopusPose.size.width), Float(OctopusPose.size.height), Float(scale), Float(pose.time)),
                          skin: Self.vector(Theme.skin(heat: pose.heat.value)),
                          lit: Self.vector(Theme.ivory),
                          head: SIMD4(Float(center.x), Float(center.y), Float(breath), Float(0.5 + 0.12 * sin(pose.phase * 0.6))),
                          eyes: SIMD4(Float(pose.lookX.value), Float(pose.lookY.value), Float(lid), Float(pose.frown.value)),
                          mood: SIMD4(Float(pose.heat.value), 1, dark ? 1 : 0, 0))
        var arms: [SIMD4<Float>] = [], points: [SIMD4<Float>] = []
        for (index, arm) in pose.arms.enumerated() {
            let shape = pose.shape(index)
            let flush = arm.flush.value
            var tint = Self.vector(flush > 0.75 ? Theme.sand.mixed(with: Theme.coral, (flush - 0.75) * 4) : Theme.sand)
            tint.w = Float(Scale.clamp(flush * 1.5))
            arms.append(shape.bounds)
            arms.append(tint)
            arms.append(SIMD4(Float(arm.level.value), Float(arm.highlight.value), arm.isAvailable ? 0 : 1, 0))
            arms.append(contentsOf: shape.suckers)
            points.append(contentsOf: shape.points)
        }
        let stride = MemoryLayout<SIMD4<Float>>.stride
        encoder.setComputePipelineState(pipeline)
        encoder.setTexture(texture, index: 0)
        encoder.setBytes(&scene, length: MemoryLayout<Scene>.stride, index: 0)
        encoder.setBytes(arms, length: arms.count * stride, index: 1)
        encoder.setBytes(points, length: points.count * stride, index: 2)
        let width = pipeline.threadExecutionWidth
        encoder.dispatchThreads(MTLSize(width: texture.width, height: texture.height, depth: 1),
                                threadsPerThreadgroup: MTLSize(width: width, height: pipeline.maxTotalThreadsPerThreadgroup / width, depth: 1))
        encoder.endEncoding()
        return buffer
    }

    private static func vector(_ color: Theme.RGB) -> SIMD4<Float> { SIMD4(Float(color.r), Float(color.g), Float(color.b), 1) }
}
