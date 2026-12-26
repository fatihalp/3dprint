import SceneKit
import SwiftUI

struct BedSceneView: NSViewRepresentable {
    let model: Model?
    let color: NSColor
    let layers: [PathLayer]
    let layersID: UUID?
    let visibleLayer: Int
    let hiddenKinds: Set<PathKind>
    let hidesBed: Bool
    let camera: PreviewCamera

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> SCNView {
        let view = PreviewSceneView()
        view.scene = context.coordinator.scene.scene
        view.pointOfView = context.coordinator.scene.camera
        view.allowsCameraControl = true
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.target = PreviewAngle.target
        view.antialiasingMode = .multisampling4X
        view.contentBounds = { [scene = context.coordinator.scene] in scene.contentBounds }
        camera.view = view
        return view
    }

    func updateNSView(_ view: SCNView, context: Context) {
        context.coordinator.update(self)
    }

    @MainActor
    final class Coordinator {
        let scene = BedScene()
        private var shownModel: UUID?
        private var shownColor: NSColor?
        private var shownLayers: UUID?
        private var shownHidesBed: Bool?
        private var visibleLayer = 0
        private var hiddenKinds: Set<PathKind> = []
        private var task: Task<Void, Never>?

        func update(_ view: BedSceneView) {
            if view.model?.id != shownModel {
                shownModel = view.model?.id
                scene.show(view.model, color: view.color)
            }
            if view.color != shownColor {
                shownColor = view.color
                scene.paint(view.color)
            }
            if view.hidesBed != shownHidesBed {
                shownHidesBed = view.hidesBed
                scene.showBed(!view.hidesBed)
            }

            let layerFilterChanged = view.visibleLayer != visibleLayer || view.hiddenKinds != hiddenKinds
            visibleLayer = view.visibleLayer
            hiddenKinds = view.hiddenKinds

            if view.layersID != shownLayers {
                shownLayers = view.layersID
                task?.cancel()
                scene.show(paths: nil)
                let layers = view.layers
                if !layers.isEmpty {
                    task = Task { [weak self] in
                        let box = await Task.detached(priority: .userInitiated) { PreviewGeometry.paths(layers) }.value
                        guard let self, !Task.isCancelled else { return }
                        scene.show(paths: box)
                        scene.showLayers(visibleLayer, hiding: hiddenKinds)
                    }
                } else {
                    scene.showLayers(visibleLayer, hiding: hiddenKinds)
                }
            } else if layerFilterChanged {
                scene.showLayers(visibleLayer, hiding: hiddenKinds)
            }
        }
    }
}

@MainActor
final class BedScene {
    let scene = SCNScene()
    let camera = SCNNode()
    private let bed = SCNNode()
    private let part = SCNNode()
    private let paths = SCNNode()

    init(angle: PreviewAngle = .front, fieldOfView: CGFloat = 38) {
        let half = CGFloat(PrinterBed.size / 2)
        let printer = SCNNode()
        printer.eulerAngles.x = -.pi / 2
        printer.position = SCNVector3(-half, 0, half)
        [bed, part, paths].forEach(printer.addChildNode)
        scene.background.contents = NSColor(white: 0.085, alpha: 1)
        scene.rootNode.addChildNode(printer)
        buildBed()

        camera.camera = SCNCamera()
        camera.camera?.zFar = 3000
        camera.camera?.fieldOfView = fieldOfView
        angle.aim(camera)
        scene.rootNode.addChildNode(camera)
        addLight(.ambient, intensity: 300, at: SCNVector3Zero)
        addLight(.directional, intensity: 650, at: SCNVector3(-200, 400, 250))
        addLight(.directional, intensity: 650, at: SCNVector3(-60, -400, 60))
    }

    func show(_ model: Model?, color: NSColor) {
        part.geometry = model.map(PreviewGeometry.mesh)
        paint(color)
    }

    func paint(_ color: NSColor) {
        let material = SCNMaterial()
        material.diffuse.contents = color
        material.isDoubleSided = true
        part.geometry?.materials = [material]
    }

    func show(paths geometry: PathGeometry?) {
        paths.childNodes.forEach { $0.removeFromParentNode() }
        for lines in geometry?.layers ?? [] {
            let layer = SCNNode()
            for line in lines {
                let node = SCNNode(geometry: line.geometry)
                node.name = line.kind.colorName
                layer.addChildNode(node)
            }
            paths.addChildNode(layer)
        }
    }

    func showLayers(_ count: Int, hiding kinds: Set<PathKind> = []) {
        let hidden = Set(kinds.map(\.colorName))
        part.isHidden = !paths.childNodes.isEmpty
        for (index, layer) in paths.childNodes.enumerated() {
            layer.isHidden = index >= count
            guard !layer.isHidden else { continue }
            layer.childNodes.forEach { $0.isHidden = hidden.contains($0.name ?? "") }
        }
    }

    func showBed(_ isVisible: Bool) { bed.isHidden = !isVisible }

    var contentBounds: [simd_float3] {
        let lines = paths.childNodes.flatMap(\.childNodes)
        let nodes = lines.isEmpty ? (part.geometry == nil ? bed.childNodes : [part]) : lines
        return nodes.flatMap { node -> [simd_float3] in
            let (low, high) = node.boundingBox
            return [low.x, high.x].flatMap { x in
                [low.y, high.y].flatMap { y in
                    [low.z, high.z].map { simd_float3(node.convertPosition(SCNVector3(x, y, $0), to: nil)) }
                }
            }
        }
    }

    private func buildBed() {
        let size = CGFloat(PrinterBed.size)
        bed.addChildNode(plane(width: size, height: size, x: size / 2, y: size / 2, z: -0.6, color: NSColor(white: 0.16, alpha: 1)))
        for step in 0...8 {
            let offset = CGFloat(step) * size / 8
            let line = NSColor(white: 0.25, alpha: 1)
            bed.addChildNode(plane(width: 0.6, height: size, x: offset, y: size / 2, z: -0.4, color: line))
            bed.addChildNode(plane(width: size, height: 0.6, x: size / 2, y: offset, z: -0.4, color: line))
        }
        let x = PrinterBed.reservedX, y = PrinterBed.reservedY
        bed.addChildNode(plane(
            width: CGFloat(x.upperBound - x.lowerBound), height: CGFloat(y.upperBound - y.lowerBound),
            x: CGFloat(x.lowerBound + x.upperBound) / 2, y: CGFloat(y.lowerBound + y.upperBound) / 2, z: -0.2,
            color: NSColor(red: 0.55, green: 0.24, blue: 0.22, alpha: 1)
        ))
    }

    private func plane(width: CGFloat, height: CGFloat, x: CGFloat, y: CGFloat, z: CGFloat, color: NSColor) -> SCNNode {
        let plane = SCNPlane(width: width, height: height)
        plane.firstMaterial?.diffuse.contents = color
        plane.firstMaterial?.lightingModel = .constant
        plane.firstMaterial?.isDoubleSided = true
        let node = SCNNode(geometry: plane)
        node.position = SCNVector3(x, y, z)
        return node
    }

    private func addLight(_ type: SCNLight.LightType, intensity: CGFloat, at position: SCNVector3) {
        let node = SCNNode()
        node.light = SCNLight()
        node.light?.type = type
        node.light?.intensity = intensity
        node.position = position
        if type == .directional { node.look(at: SCNVector3Zero) }
        scene.rootNode.addChildNode(node)
    }
}
