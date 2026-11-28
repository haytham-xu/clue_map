import ClueMapCore
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Deterministic page metadata for the explicitly requested isolated UI checks.
actor PreviewSmokeFetcher: LinkPreviewFetching {
    static let articleURL = URL(string: "https://preview.example.test/project")!
    static let titleOnlyURL = URL(string: "https://preview.example.test/title-only")!
    static let unavailableURL = URL(string: "https://preview.example.test/unavailable")!
    private var requests: [URL: Int] = [:]

    func fetch(_ url: URL) async throws -> LinkPreviewMetadata {
        try await Task.sleep(for: .milliseconds(70))
        if url.path == "/unavailable" { throw URLError(.cannotConnectToHost) }
        requests[url, default: 0] += 1
        let refreshed = requests[url, default: 0] > 1
        return LinkPreviewMetadata(originalURL: url, resolvedURL: url,
            title: url.path == "/title-only" ? "A useful page title" : refreshed ? "Project context, updated" : "A clearer view of your project",
            summary: url.path == "/title-only" ? nil : refreshed
                ? "The latest page description is saved locally. Your clues remain readable when you return to the board."
                : "Bring the important context into view. A short page description helps connect ideas without leaving your clue board.",
            siteName: "Project Journal",
            imageURL: url.path == "/title-only" ? nil : URL(string: "https://preview.example.test/cover.png"))
    }

    func fetchImage(_ url: URL) async throws -> Data {
        guard let data = Self.imageData() else { throw URLError(.cannotDecodeContentData) }
        return data
    }

    private static func imageData() -> Data? {
        let width = 480, height = 300
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(CGColor(red: 0.91, green: 0.94, blue: 0.96, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setStrokeColor(CGColor(red: 0.72, green: 0.31, blue: 0.29, alpha: 0.6))
        context.setLineWidth(4)
        context.move(to: CGPoint(x: 90, y: 100)); context.addLine(to: CGPoint(x: 240, y: 215))
        context.addLine(to: CGPoint(x: 390, y: 115)); context.strokePath()
        for rect in [CGRect(x: 35, y: 65, width: 110, height: 70), CGRect(x: 180, y: 180, width: 120, height: 70),
                     CGRect(x: 335, y: 80, width: 110, height: 70)] {
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1)); context.fill(rect)
            context.setFillColor(CGColor(red: 0.72, green: 0.31, blue: 0.29, alpha: 0.9))
            context.fill(CGRect(x: rect.minX + 12, y: rect.maxY - 20, width: 45, height: 5))
            context.setFillColor(CGColor(red: 0.61, green: 0.66, blue: 0.70, alpha: 0.7))
            context.fill(CGRect(x: rect.minX + 12, y: rect.maxY - 35, width: rect.width - 24, height: 4))
            context.fill(CGRect(x: rect.minX + 12, y: rect.maxY - 47, width: rect.width - 38, height: 4))
        }
        guard let image = context.makeImage(), let output = CFDataCreateMutable(nil, 0),
              let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
