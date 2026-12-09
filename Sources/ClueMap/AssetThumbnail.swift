import AppKit
import ClueMapCore
import SwiftUI

@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, NSImage>()
    private var pending: [String: Task<Data?, Never>] = [:]

    init() { cache.totalCostLimit = 64 * 1024 * 1024 }

    func image(assetID: String, assets: AssetRepository, maxPixelSize: Int = 960) async -> NSImage? {
        let key = assets.directoryURL.absoluteString + assetID + "@\(maxPixelSize)"
        if let value = cache.object(forKey: key as NSString) { return value }
        let task: Task<Data?, Never>
        if let existing = pending[key] { task = existing }
        else {
            task = Task.detached(priority: .userInitiated) {
                try? assets.thumbnailData(assetID: assetID, maxPixelSize: maxPixelSize)
            }
            pending[key] = task
        }
        let data = await task.value
        pending[key] = nil
        if let existing = cache.object(forKey: key as NSString) { return existing }
        guard let data, let image = NSImage(data: data) else { return nil }
        let cost = image.representations.map { $0.pixelsWide * $0.pixelsHigh * 4 }.max() ?? data.count * 4
        cache.setObject(image, forKey: key as NSString, cost: cost)
        return image
    }
}

struct AssetThumbnail: View {
    @ObservedObject private var localization = AppLocalization.shared
    let assetID: String
    let assets: AssetRepository
    var height: CGFloat = MapTheme.imageHeight
    var contentInset: CGFloat = 3
    @Environment(\.displayScale) private var displayScale
    @Environment(\.clueMapRenderScale) private var renderScale
    @State private var image: NSImage?
    @State private var failed = false
    @State private var requestedPixelSize = 512
    @State private var renderedWidth: CGFloat = 0

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8 * renderScale).fill(Color.primary.opacity(0.035))
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).padding(contentInset * renderScale)
            } else if failed {
                Label(L10n.text("Image unavailable"), systemImage: "photo").font(.system(size: 11 * renderScale)).foregroundStyle(.secondary)
            } else { ProgressView().controlSize(.small) }
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 8 * renderScale))
        .background {
            GeometryReader { proxy in
                Color.clear.onChange(of: proxy.size.width, initial: true) { _, width in
                    renderedWidth = width
                    updateResolution(for: width)
                }
            }
        }
        .onChange(of: displayScale) { _, _ in updateResolution(for: renderedWidth) }
        .onChange(of: height) { _, _ in updateResolution(for: renderedWidth) }
        .task(id: "\(assetID)@\(requestedPixelSize)") {
            let loaded = await ThumbnailCache.shared.image(assetID: assetID, assets: assets, maxPixelSize: requestedPixelSize)
            guard !Task.isCancelled else { return }
            if let loaded { image = loaded; failed = false }
            else if image == nil { failed = true }
        }
    }

    private func updateResolution(for width: CGFloat) {
        guard width.isFinite, width > 1 else { return }
        let required = min(4096, max(256, Int((max(width, height) * displayScale).rounded(.up))))
        var bucket = 256
        while bucket < required { bucket *= 2 }
        requestedPixelSize = bucket
    }
}
