import CoreGraphics
import Foundation

/// A camera in an unbounded logical plane. No document rectangle is magnified.
struct CanvasCamera: Equatable, Sendable {
    static let minimumZoom: CGFloat = 0.2
    static let maximumZoom: CGFloat = 4
    var center = CGPoint.zero
    var zoom: CGFloat = 1

    func worldToView(_ point: CGPoint, size: CGSize) -> CGPoint {
        CGPoint(x: (point.x - center.x) * zoom + size.width / 2,
                y: (point.y - center.y) * zoom + size.height / 2)
    }

    func viewToWorld(_ point: CGPoint, size: CGSize) -> CGPoint {
        CGPoint(x: center.x + (point.x - size.width / 2) / zoom,
                y: center.y + (point.y - size.height / 2) / zoom)
    }

    mutating func setZoom(_ value: CGFloat, anchor: CGPoint?, size: CGSize) {
        guard value.isFinite else { return }
        let point = anchor ?? CGPoint(x: size.width / 2, y: size.height / 2)
        let worldAnchor = viewToWorld(point, size: size)
        zoom = min(Self.maximumZoom, max(Self.minimumZoom, value))
        center = CGPoint(x: worldAnchor.x - (point.x - size.width / 2) / zoom,
                         y: worldAnchor.y - (point.y - size.height / 2) / zoom)
    }

    mutating func pan(viewDelta: CGPoint) {
        guard viewDelta.x.isFinite, viewDelta.y.isFinite else { return }
        center.x -= viewDelta.x / zoom
        center.y -= viewDelta.y / zoom
    }
}
