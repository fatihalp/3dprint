import AppKit
import SceneKit

enum PreviewAngle: String, CaseIterable {
    case front, back, left, right, top, bottom

    static let target = SCNVector3(0, 20, 0)

    private var camera: SCNVector3 {
        switch self {
        case .front: return SCNVector3(0, 350, 520)
        case .back: return SCNVector3(0, 350, -520)
        case .left: return SCNVector3(-520, 350, 0)
        case .right: return SCNVector3(520, 350, 0)
        case .top: return SCNVector3(0, 600, 1)
        case .bottom: return SCNVector3(0, -600, 1)
        }
    }

    var hidesBed: Bool { self == .bottom }

    @MainActor
    func aim(_ node: SCNNode) {
        node.position = camera
        node.look(at: Self.target, up: SCNVector3(0, 1, 0), localFront: SCNVector3(0, 0, -1))
    }
}

@MainActor
enum PreviewSnapshot {
    private static let size = CGSize(width: 1200, height: 900)

    static func jpeg(model: Model?, layers: [PathLayer], angle: PreviewAngle) async throws -> Data {
        let box = layers.isEmpty ? nil : await Task.detached(priority: .userInitiated) { PreviewGeometry.paths(layers) }.value
        let scene = BedScene(angle: angle, fieldOfView: 27)
        if let model { scene.show(model, color: .systemOrange) }
        scene.show(paths: box)
        scene.showLayers(layers.count)
        scene.showBed(!angle.hidesBed)
        SCNTransaction.flush()
        let renderer = SCNRenderer(device: nil)
        renderer.scene = scene.scene
        renderer.pointOfView = scene.camera
        let image = renderer.snapshot(atTime: 0, with: size, antialiasingMode: .multisampling4X)
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let data = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.85]) else {
            throw OperationError(message: "The preview could not be drawn.")
        }
        return data
    }
}
