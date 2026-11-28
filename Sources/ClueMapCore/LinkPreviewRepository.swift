import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

public struct LinkPreviewSnapshot: Codable, Equatable, Sendable {
    public var metadata: LinkPreviewMetadata
    public var imageAssetID: String?
    public var fetchedAt: Date

    public init(metadata: LinkPreviewMetadata, imageAssetID: String? = nil, fetchedAt: Date = Date()) {
        self.metadata = metadata
        self.imageAssetID = imageAssetID
        self.fetchedAt = fetchedAt
    }
}

public enum LinkPreviewRepositoryError: LocalizedError, Equatable, Sendable {
    case invalidURL
    case invalidMetadata

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "Enter an HTTP or HTTPS link to load a preview."
        case .invalidMetadata: return "This page did not provide a usable preview."
        }
    }
}

/// Preview snapshots are disposable caches, separate from the user's workspace.
/// A failed refresh never replaces a previous successfully saved snapshot.
public actor LinkPreviewRepository {
    public nonisolated let directoryURL: URL
    private let assets: AssetRepository
    private let fetcher: any LinkPreviewFetching
    private var snapshots: [String: LinkPreviewSnapshot] = [:]
    private struct Pending {
        let id: UUID
        let task: Task<LinkPreviewSnapshot, Error>
    }
    private var pending: [String: Pending] = [:]
    private struct CacheDocument: Codable {
        static let currentSchema = 1
        let schemaVersion: Int
        let url: URL
        let snapshot: LinkPreviewSnapshot
    }
    private static let maximumCacheBytes = 128 * 1024

    public init(directoryURL: URL, assets: AssetRepository,
                fetcher: any LinkPreviewFetching = LinkPreviewFetcher()) {
        self.directoryURL = directoryURL
        self.assets = assets
        self.fetcher = fetcher
    }

    public func cached(for url: URL) -> LinkPreviewSnapshot? {
        guard let normalized = LinkPreviewURL.normalized(url.absoluteString) else { return nil }
        let key = normalized.absoluteString
        if let value = snapshots[key] { return availableSnapshot(value) }
        let file = cacheURL(for: key)
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size <= Self.maximumCacheBytes,
              let bytes = try? Data(contentsOf: file), bytes.count <= Self.maximumCacheBytes,
              let document = try? JSONDecoder().decode(CacheDocument.self, from: bytes),
              document.schemaVersion == CacheDocument.currentSchema,
              LinkPreviewURL.normalized(document.url.absoluteString) == normalized,
              isValid(document.snapshot, for: normalized) else { return nil }
        let value = availableSnapshot(document.snapshot)
        snapshots[key] = value
        return value
    }

    public func load(url: URL, forceRefresh: Bool = false,
                     onMetadata: (@Sendable (LinkPreviewSnapshot) async -> Void)? = nil) async throws -> LinkPreviewSnapshot {
        guard let normalized = LinkPreviewURL.normalized(url.absoluteString) else {
            throw LinkPreviewRepositoryError.invalidURL
        }
        try Task.checkCancellation()
        let key = normalized.absoluteString
        if !forceRefresh, let value = cached(for: normalized) { return value }
        let request: Pending
        if let existing = pending[key], !existing.task.isCancelled {
            request = existing
        } else {
            let id = UUID()
            let task = Task.detached(priority: .utility) { [fetcher, assets] in
                let metadata = try await fetcher.fetch(normalized)
                try Task.checkCancellation()
                let textPreview = LinkPreviewSnapshot(metadata: metadata)
                guard self.isValid(textPreview, for: normalized) else { throw LinkPreviewRepositoryError.invalidMetadata }
                await onMetadata?(textPreview)
                try Task.checkCancellation()
                var imageAssetID: String?
                if let imageURL = metadata.imageURL, LinkPreviewURL.normalized(imageURL.absoluteString) != nil {
                    do {
                        let data = try await fetcher.fetchImage(imageURL)
                        try Task.checkCancellation()
                        imageAssetID = try assets.importImage(data: Self.coverThumbnail(data))
                    } catch {
                        // A broken or unsupported cover must not hide useful text.
                        try Task.checkCancellation()
                    }
                }
                try Task.checkCancellation()
                return LinkPreviewSnapshot(metadata: metadata, imageAssetID: imageAssetID)
            }
            request = Pending(id: id, task: task)
            pending[key] = request
        }
        return try await withTaskCancellationHandler {
            do {
                let value = try await request.task.value
                try Task.checkCancellation()
                guard pending[key]?.id == request.id else {
                    // Another waiter may already have committed this shared request.
                    if let accepted = snapshots[key], accepted == value { return accepted }
                    throw CancellationError()
                }
                guard isValid(value, for: normalized) else {
                    throw LinkPreviewRepositoryError.invalidMetadata
                }
                let document = CacheDocument(schemaVersion: CacheDocument.currentSchema, url: normalized, snapshot: value)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                let data = try encoder.encode(document)
                guard data.count <= Self.maximumCacheBytes else { throw LinkPreviewRepositoryError.invalidMetadata }
                try Task.checkCancellation()
                // Optional caching failures should not turn valid fetched text into
                // an unavailable preview. The prior disk cache stays untouched.
                do {
                    try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
                    try data.write(to: cacheURL(for: key), options: .atomic)
                } catch {}
                snapshots[key] = value
                pending[key] = nil
                return value
            } catch {
                if pending[key]?.id == request.id { pending[key] = nil }
                throw error
            }
        } onCancel: {
            Task { await self.cancel(key: key, requestID: request.id) }
        }
    }

    public func cancelPendingLoads() {
        let requests = Array(pending.values)
        pending.removeAll()
        for request in requests { request.task.cancel() }
    }

    private func cancel(key: String, requestID: UUID) {
        guard let request = pending[key], request.id == requestID else { return }
        pending[key] = nil
        request.task.cancel()
    }

    private func cacheURL(for key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return directoryURL.appendingPathComponent(digest + ".json")
    }

    private nonisolated func isValid(_ snapshot: LinkPreviewSnapshot, for url: URL) -> Bool {
        guard LinkPreviewURL.normalized(snapshot.metadata.originalURL.absoluteString) == url,
              LinkPreviewURL.normalized(snapshot.metadata.resolvedURL.absoluteString) != nil,
              snapshot.fetchedAt.timeIntervalSince1970.isFinite else { return false }
        if let imageURL = snapshot.metadata.imageURL, LinkPreviewURL.normalized(imageURL.absoluteString) == nil { return false }
        if let assetID = snapshot.imageAssetID, !AssetRepository.isValidIdentifier(assetID) { return false }
        return true
    }

    private func availableSnapshot(_ snapshot: LinkPreviewSnapshot) -> LinkPreviewSnapshot {
        var value = snapshot
        if let assetID = value.imageAssetID, (try? assets.url(for: assetID)) == nil { value.imageAssetID = nil }
        return value
    }

    /// Covers are small preview assets. Decode a bounded thumbnail rather than
    /// importing an arbitrarily large remote image at its original resolution.
    private nonisolated static func coverThumbnail(_ data: Data) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1_200,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary),
              let output = CFDataCreateMutable(nil, 0),
              let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
            throw AssetRepositoryError.invalidImage
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw AssetRepositoryError.thumbnailFailed }
        return output as Data
    }
}
