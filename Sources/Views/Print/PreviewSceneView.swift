import SceneKit

/// Lets the buttons over the preview move its camera.
@MainActor
final class PreviewCamera: ObservableObject {
    weak var view: PreviewSceneView?

    func zoomIn() { view?.zoom(by: 0.7) }
    func zoomOut() { view?.zoom(by: 1 / 0.7) }
    func fit() { view?.fit() }
}

/// Drag turns, right-drag moves, wheel, two fingers and pinch zoom to the pointer, double-click fits the part.
final class PreviewSceneView: SCNView {
    private static let depthRange: ClosedRange<Float> = 15...1800
    private static let wheelStep = 0.12
    private static let largestStep = 0.35
    private static let trackpadStep = 0.006
    private static let usedShare: Float = 0.8

    var contentBounds: @MainActor () -> [simd_float3] = { [] }

    override var mouseDownCanMoveWindow: Bool { false }

    private struct Eye {
        let node: SCNNode
        let target: simd_float3
        let depth: Float
        /// Half the height of the picture at a distance of one.
        let slope: Float
    }

    private var eye: Eye? {
        guard let node = pointOfView, let camera = node.camera, bounds.height > 0 else { return nil }
        let target = simd_float3(defaultCameraController.target)
        let depth = max(1, simd_dot(target - node.simdWorldPosition, node.simdWorldFront))
        return Eye(node: node, target: target, depth: depth, slope: Float(tan(camera.fieldOfView * .pi / 360)))
    }

    private static func allowed(_ depth: Float) -> Float { min(max(depth, depthRange.lowerBound), depthRange.upperBound) }

    private func place(_ node: SCNNode, at position: simd_float3, target: simd_float3, animated: Bool) {
        defaultCameraController.stopInertia()
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? 0.25 : 0
        node.simdWorldPosition = position
        SCNTransaction.commit()
        defaultCameraController.target = SCNVector3(target)
    }

    /// Shrinks everything around the point under the pointer, so that point stays where it is.
    func zoom(by factor: Float, at location: CGPoint? = nil, animated: Bool = true) {
        guard let eye else { return }
        let factor = Self.allowed(eye.depth * factor) / eye.depth
        let point = location ?? CGPoint(x: bounds.midX, y: bounds.midY)
        let perPoint = 2 * eye.depth * eye.slope / Float(bounds.height)
        let anchor = eye.node.simdWorldPosition + eye.node.simdWorldFront * eye.depth
            + eye.node.simdWorldRight * Float(point.x - bounds.midX) * perPoint
            + eye.node.simdWorldUp * Float(point.y - bounds.midY) * perPoint
        place(
            eye.node, at: anchor + (eye.node.simdWorldPosition - anchor) * factor,
            target: anchor + (eye.target - anchor) * factor, animated: animated
        )
    }

    /// Fills the window with the part and keeps the viewing direction.
    func fit(animated: Bool = true) {
        let corners = contentBounds()
        guard let eye, let first = corners.first else { return }
        let low = corners.reduce(first, simd_min), high = corners.reduce(first, simd_max)
        let centre = (low + high) / 2
        let up = eye.slope * Self.usedShare, side = up * Float(bounds.width / bounds.height)
        let depth = corners.map { corner -> Float in
            let offset = corner - centre
            let across = max(abs(simd_dot(offset, eye.node.simdWorldRight)) / side, abs(simd_dot(offset, eye.node.simdWorldUp)) / up)
            return across - simd_dot(offset, eye.node.simdWorldFront)
        }.max() ?? eye.depth
        place(eye.node, at: centre - eye.node.simdWorldFront * Self.allowed(depth), target: centre, animated: animated)
    }

    override func scrollWheel(with event: NSEvent) {
        let forward = event.isDirectionInvertedFromDevice ? -event.scrollingDeltaY : event.scrollingDeltaY
        guard forward != 0 else { return }
        let amount = event.hasPreciseScrollingDeltas ? forward * Self.trackpadStep : forward * Self.wheelStep
        zoom(by: Float(exp(-min(max(amount, -Self.largestStep), Self.largestStep))), at: convert(event.locationInWindow, from: nil), animated: false)
    }

    override func magnify(with event: NSEvent) {
        zoom(by: Float(exp(-event.magnification)), at: convert(event.locationInWindow, from: nil), animated: false)
    }

    override func rightMouseDragged(with event: NSEvent) {
        guard let eye else { return }
        let perPoint = 2 * eye.depth * eye.slope / Float(bounds.height)
        let shift = (eye.node.simdWorldUp * Float(event.deltaY) - eye.node.simdWorldRight * Float(event.deltaX)) * perPoint
        place(eye.node, at: eye.node.simdWorldPosition + shift, target: eye.target + shift, animated: false)
    }

    override func rightMouseDown(with event: NSEvent) {}
    override func rightMouseUp(with event: NSEvent) {}

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { fit() } else { super.mouseDown(with: event) }
    }
}
