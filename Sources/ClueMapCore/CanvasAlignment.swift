import Foundation
import CoreGraphics

public struct CanvasAlignmentGuide: Equatable, Sendable {
    public let start: CGPoint
    public let end: CGPoint
}

public struct CanvasAlignmentResult: Sendable {
    public let delta: CGPoint
    public let guides: [CanvasAlignmentGuide]
}

public enum CanvasAlignment {
    /// Threshold is in world units; the canvas converts a fixed screen distance
    /// using its zoom. Only captured shells participate, never expanded Details.
    public static func snap(moving: [CGRect], stationary: [CGRect], delta: CGPoint,
                            threshold: CGFloat) -> CanvasAlignmentResult {
        struct Match {
            let correction: CGFloat
            let guide: CanvasAlignmentGuide
        }
        var horizontal: Match?
        var vertical: Match?
        for original in moving {
            let rect = original.offsetBy(dx: delta.x, dy: delta.y)
            for target in stationary {
                for (from, to) in zip([rect.minX, rect.midX, rect.maxX], [target.minX, target.midX, target.maxX]) {
                    let difference = to - from
                    if abs(difference) <= threshold, horizontal.map({ abs(difference) < abs($0.correction) }) ?? true {
                        horizontal = Match(correction: difference, guide: CanvasAlignmentGuide(
                            start: CGPoint(x: to, y: min(rect.minY, target.minY)),
                            end: CGPoint(x: to, y: max(rect.maxY, target.maxY))))
                    }
                }
                for (from, to) in zip([rect.minY, rect.midY, rect.maxY], [target.minY, target.midY, target.maxY]) {
                    let difference = to - from
                    if abs(difference) <= threshold, vertical.map({ abs(difference) < abs($0.correction) }) ?? true {
                        vertical = Match(correction: difference, guide: CanvasAlignmentGuide(
                            start: CGPoint(x: min(rect.minX, target.minX), y: to),
                            end: CGPoint(x: max(rect.maxX, target.maxX), y: to)))
                    }
                }
            }
        }
        return CanvasAlignmentResult(delta: CGPoint(x: delta.x + (horizontal?.correction ?? 0),
                                                    y: delta.y + (vertical?.correction ?? 0)),
                                     guides: [horizontal?.guide, vertical?.guide].compactMap { $0 })
    }
}

public struct CanvasResizeAlignmentResult: Equatable, Sendable {
    public let size: CGSize
    public let guides: [CanvasAlignmentGuide]
}

extension CanvasAlignment {
    /// Only dragged edges change; the captured top-left origin stays fixed.
    public static func resize(rect: CGRect, stationary: [CGRect], width: Bool, height: Bool,
                              threshold: CGFloat = 6) -> CanvasResizeAlignmentResult {
        guard threshold > 0 else { return CanvasResizeAlignmentResult(size: rect.size, guides: []) }
        var x: (CGFloat, CGRect)?
        var y: (CGFloat, CGRect)?
        for target in stationary {
            if width {
                for edge in [target.minX, target.midX, target.maxX] where edge > rect.minX {
                    if abs(edge - rect.maxX) <= threshold,
                       x.map({ abs(edge - rect.maxX) < abs($0.0 - rect.maxX) }) ?? true { x = (edge, target) }
                }
            }
            if height {
                for edge in [target.minY, target.midY, target.maxY] where edge > rect.minY {
                    if abs(edge - rect.maxY) <= threshold,
                       y.map({ abs(edge - rect.maxY) < abs($0.0 - rect.maxY) }) ?? true { y = (edge, target) }
                }
            }
        }
        let size = CGSize(width: x.map { $0.0 - rect.minX } ?? rect.width,
                          height: y.map { $0.0 - rect.minY } ?? rect.height)
        var guides: [CanvasAlignmentGuide] = []
        if let x { guides.append(CanvasAlignmentGuide(start: CGPoint(x: x.0, y: min(rect.minY, x.1.minY)),
                                                     end: CGPoint(x: x.0, y: max(rect.minY + size.height, x.1.maxY)))) }
        if let y { guides.append(CanvasAlignmentGuide(start: CGPoint(x: min(rect.minX, y.1.minX), y: y.0),
                                                     end: CGPoint(x: max(rect.minX + size.width, y.1.maxX), y: y.0))) }
        return CanvasResizeAlignmentResult(size: size, guides: guides)
    }
}
