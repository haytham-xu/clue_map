import Foundation
import ImageIO
import UniformTypeIdentifiers
import AVFoundation

public enum AssetRepositoryError: LocalizedError, Equatable, Sendable {
    case invalidImage
    case invalidIdentifier
    case missingAsset
    case invalidThumbnailSize
    case thumbnailFailed
    case nonLocalSource
    case invalidVideo

    public var errorDescription: String? {
        switch self {
        case .invalidImage: return "The selected content is not a readable image."
        case .invalidIdentifier: return "The media reference is invalid."
        case .missingAsset: return "The saved media could not be found."
        case .invalidThumbnailSize: return "The requested image preview size is invalid."
        case .thumbnailFailed: return "The image preview could not be created."
        case .nonLocalSource: return "Import a media file from this Mac."
        case .invalidVideo: return "This video cannot be played by macOS. Try an MP4 or MOV file with a supported codec."
        }
    }
}

/// Managed originals are referenced by portable IDs, never by their source file paths.
public struct AssetRepository: Sendable {
    public let directoryURL: URL

    public init(directoryURL: URL) {
        self.directoryURL = directoryURL
    }

    public func importImage(data: Data) throws -> String {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0,
              let sourceType = CGImageSourceGetType(source),
              let type = UTType(sourceType as String), type.conforms(to: .image),
              CGImageSourceCreateImageAtIndex(source, 0, [
                kCGImageSourceShouldCache: false
              ] as CFDictionary) != nil else {
            throw AssetRepositoryError.invalidImage
        }
        let fileExtension = type.preferredFilenameExtension?.lowercased() ?? "image"
        let assetID = UUID().uuidString.lowercased() + "." + fileExtension
        guard Self.isValidIdentifier(assetID) else {
            throw AssetRepositoryError.invalidImage
        }
        try FileManager.default.createDirectory(
            at: directoryURL, withIntermediateDirectories: true
        )
        try data.write(to: directoryURL.appendingPathComponent(assetID), options: .atomic)
        return assetID
    }

    public func importImage(at url: URL) throws -> String {
        guard url.isFileURL else { throw AssetRepositoryError.nonLocalSource }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try importImage(data: Data(contentsOf: url, options: .mappedIfSafe))
    }

    /// Native video validation is asynchronous; copying originals never blocks
    /// the UI actor. Stored references contain only managed asset identifiers.
    public func importVideo(at url: URL) async throws -> String {
        guard url.isFileURL else { throw AssetRepositoryError.nonLocalSource }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let asset = AVURLAsset(url: url)
        let valid: Bool
        do {
            let playable = try await asset.load(.isPlayable)
            let tracks = try await asset.loadTracks(withMediaType: .video)
            valid = playable && !tracks.isEmpty
        } catch { throw AssetRepositoryError.invalidVideo }
        guard valid else {
            throw AssetRepositoryError.invalidVideo
        }
        let fileExtension = url.pathExtension.lowercased()
        let assetID = UUID().uuidString.lowercased() + "." + fileExtension
        guard Self.isValidIdentifier(assetID) else { throw AssetRepositoryError.invalidVideo }
        let target = directoryURL.appendingPathComponent(assetID)
        try await Task.detached(priority: .userInitiated) {
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: target)
        }.value
        return assetID
    }

    public func importMedia(at url: URL) async throws -> ContentBlock {
        guard url.isFileURL else { throw AssetRepositoryError.nonLocalSource }
        if let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .movie) {
            return ContentBlock(kind: .video, assetID: try await importVideo(at: url))
        }
        let assetID = try await Task.detached(priority: .userInitiated) {
            try importImage(at: url)
        }.value
        return ContentBlock(kind: .image, assetID: assetID)
    }

    public func url(for assetID: String) throws -> URL {
        guard Self.isValidIdentifier(assetID) else {
            throw AssetRepositoryError.invalidIdentifier
        }
        let fileURL = directoryURL.appendingPathComponent(assetID)
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            throw AssetRepositoryError.missingAsset
        }
        let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              fileURL.resolvingSymlinksInPath().deletingLastPathComponent()
                .path == directoryURL.resolvingSymlinksInPath().path else {
            throw AssetRepositoryError.invalidIdentifier
        }
        return fileURL
    }

    /// CPU/image decoding work; callers should execute this away from the UI actor.
    public func thumbnailData(assetID: String, maxPixelSize: Int) throws -> Data {
        guard maxPixelSize > 0, maxPixelSize <= Int(Int32.max) else {
            throw AssetRepositoryError.invalidThumbnailSize
        }
        let fileURL = try url(for: assetID)
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary),
              let output = CFDataCreateMutable(nil, 0),
              let destination = CGImageDestinationCreateWithData(
                output, UTType.png.identifier as CFString, 1, nil
              ) else {
            throw AssetRepositoryError.thumbnailFailed
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw AssetRepositoryError.thumbnailFailed
        }
        return output as Data
    }

    static func isValidIdentifier(_ identifier: String) -> Bool {
        let parts = identifier.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let uuid = UUID(uuidString: String(parts[0])),
              uuid.uuidString.lowercased() == parts[0].lowercased(),
              !parts[1].isEmpty, parts[1].count <= 12 else { return false }
        return parts[1].utf8.allSatisfy {
            (Character("a").asciiValue!...Character("z").asciiValue!).contains($0)
                || (Character("0").asciiValue!...Character("9").asciiValue!).contains($0)
        }
    }
}
