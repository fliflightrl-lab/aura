import AuraCore
import CoreImage
import MetalKit
import SwiftUI

/// Vue Metal qui dessine la dernière frame rendue.
///
/// Elle ne possède ni la session caméra ni la chaîne de rendu : elle reçoit
/// une `Frame` déjà traitée et la blitte à l'écran. Le dessin est piloté par
/// SwiftUI (`isPaused = true`, `enableSetNeedsDisplay = true`), pas par un
/// timer : on ne dessine que quand une nouvelle frame arrive.
struct MetalPreviewView: UIViewRepresentable {
    let frame: Frame?

    func makeCoordinator() -> Renderer { Renderer() }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: context.coordinator.device)
        view.delegate = context.coordinator
        view.framebufferOnly = false          // Core Image écrit dans la texture
        view.colorPixelFormat = .bgra8Unorm
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.contentMode = .scaleAspectFill
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        context.coordinator.frame = frame
        view.setNeedsDisplay()
    }

    @MainActor
    final class Renderer: NSObject, MTKViewDelegate {
        let device: MTLDevice? = MTLCreateSystemDefaultDevice()
        var frame: Frame?

        private lazy var queue = device?.makeCommandQueue()
        private lazy var ciContext: CIContext? = device.map {
            CIContext(mtlDevice: $0, options: [
                .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any,
            ])
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let frame,
                  let queue,
                  let ciContext,
                  let drawable = view.currentDrawable,
                  let commandBuffer = queue.makeCommandBuffer()
            else { return }

            let image = CIImage(cvPixelBuffer: frame.pixelBuffer)
            let target = view.drawableSize

            // Remplissage du cadre sans déformer l'image (aspect fill).
            let scale = max(target.width / image.extent.width,
                            target.height / image.extent.height)
            let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let dx = (target.width - scaled.extent.width) / 2
            let dy = (target.height - scaled.extent.height) / 2
            let centered = scaled.transformed(by: CGAffineTransform(translationX: dx, y: dy))

            ciContext.render(
                centered,
                to: drawable.texture,
                commandBuffer: commandBuffer,
                bounds: CGRect(origin: .zero, size: target),
                colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!
            )
            commandBuffer.present(drawable)
            commandBuffer.commit()
        }
    }
}