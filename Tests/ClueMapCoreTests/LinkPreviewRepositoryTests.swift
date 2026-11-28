import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ClueMapCore

private enum PreviewRepositoryFixtureError: Error { case unavailable }
private actor PreviewRepositoryFetcher: LinkPreviewFetching {
    private(set) var fetchCount = 0
    private(set) var imageCount = 0
    var title = "A useful clue"
    var delay: Duration = .zero
    var fails = false
    var imageURL: URL?
    var imageData: Data?

    init(delay: Duration = .zero, imageURL: URL? = nil, imageData: Data? = nil) {
        self.delay = delay; self.imageURL = imageURL; self.imageData = imageData
    }
    func setFailure(_ value: Bool) { fails = value }
    func setDelay(_ value: Duration) { delay = value }
    func setTitle(_ value: String) { title = value }
    func fetch(_ url: URL) async throws -> LinkPreviewMetadata {
        fetchCount += 1
        if delay != .zero { try await Task.sleep(for: delay) }
        if fails { throw PreviewRepositoryFixtureError.unavailable }
        return LinkPreviewMetadata(originalURL: url, resolvedURL: url, title: title,
            summary: "Enough context to recognize this source.", siteName: "Clue sources", imageURL: imageURL)
    }
    func fetchImage(_ url: URL) async throws -> Data {
        imageCount += 1
        guard let imageData else { throw PreviewRepositoryFixtureError.unavailable }
        return imageData
    }
}

struct LinkPreviewRepositoryTests {
    @Test func savedSnapshotReopensWithoutNetworkAndUsesHashedURLIdentity() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let assets = AssetRepository(directoryURL: directory.appendingPathComponent("Assets"))
        let cache = directory.appendingPathComponent("Previews")
        let fetcher = PreviewRepositoryFetcher()
        let repository = LinkPreviewRepository(directoryURL: cache, assets: assets, fetcher: fetcher)
        let original = try #require(URL(string: "https://preview.test/article?topic=clues#first"))
        let loaded = try await repository.load(url: original)
        #expect(loaded.metadata.title == "A useful clue")
        #expect(await fetcher.fetchCount == 1)
        let offline = PreviewRepositoryFetcher()
        await offline.setFailure(true)
        let reopened = LinkPreviewRepository(directoryURL: cache, assets: assets, fetcher: offline)
        let same = try #require(URL(string: "https://PREVIEW.test/article?topic=clues#second"))
        #expect(try await reopened.load(url: same) == loaded)
        #expect(await offline.fetchCount == 0)
        let files = try FileManager.default.contentsOfDirectory(at: cache, includingPropertiesForKeys: nil)
        #expect(files.count == 1 && files[0].pathExtension == "json")
        #expect(files[0].deletingPathExtension().lastPathComponent.count == 64)
        #expect(!files[0].lastPathComponent.contains("topic"))
        let distinct = try #require(URL(string: "https://preview.test/article?topic=another"))
        #expect(await reopened.cached(for: distinct) == nil)
    }

    @Test func concurrentSameURLLoadsAndRefreshesShareOneFetch() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fetcher = PreviewRepositoryFetcher(delay: .milliseconds(40))
        let repository = makeRepository(directory, fetcher: fetcher)
        let url = try #require(URL(string: "https://preview.test/shared"))
        async let first = repository.load(url: url)
        async let second = repository.load(url: url)
        let results = try await (first, second)
        #expect(results.0 == results.1)
        #expect(await fetcher.fetchCount == 1)
        await fetcher.setTitle("Refreshed clue")
        async let refreshA = repository.load(url: url, forceRefresh: true)
        async let refreshB = repository.load(url: url, forceRefresh: true)
        let refreshed = try await (refreshA, refreshB)
        #expect(refreshed.0 == refreshed.1 && refreshed.0.metadata.title == "Refreshed clue")
        #expect(await fetcher.fetchCount == 2)
    }

    @Test func failedRefreshPreservesPreviousSnapshotOnDiskAndInMemory() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fetcher = PreviewRepositoryFetcher()
        let repository = makeRepository(directory, fetcher: fetcher)
        let url = try #require(URL(string: "https://preview.test/keep"))
        let previous = try await repository.load(url: url)
        let cache = directory.appendingPathComponent("Previews")
        let file = try #require(FileManager.default.contentsOfDirectory(at: cache, includingPropertiesForKeys: nil).first)
        let bytes = try Data(contentsOf: file)
        await fetcher.setFailure(true)
        do {
            _ = try await repository.load(url: url, forceRefresh: true)
            Issue.record("Failed refresh unexpectedly succeeded")
        } catch { #expect(error is PreviewRepositoryFixtureError) }
        #expect(await repository.cached(for: url) == previous)
        #expect(try Data(contentsOf: file) == bytes)
        #expect(await makeRepository(directory, fetcher: fetcher).cached(for: url) == previous)
    }

    @Test func unavailableCoverStillSavesUsefulTextPreview() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let imageURL = try #require(URL(string: "https://preview.test/cover.png"))
        let fetcher = PreviewRepositoryFetcher(imageURL: imageURL)
        let repository = makeRepository(directory, fetcher: fetcher)
        let url = try #require(URL(string: "https://preview.test/text-only"))
        let value = try await repository.load(url: url)
        #expect(value.metadata.title != nil && value.metadata.summary != nil)
        #expect(value.imageAssetID == nil)
        #expect(await fetcher.imageCount == 1)
        #expect(await makeRepository(directory, fetcher: fetcher).cached(for: url) == value)
    }

    @Test func managedCoverPersistsAndMissingCoverDoesNotDiscardText() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let assets = AssetRepository(directoryURL: directory.appendingPathComponent("Assets"))
        let imageURL = try #require(URL(string: "https://preview.test/cover.png"))
        let fetcher = PreviewRepositoryFetcher(imageURL: imageURL, imageData: try imageData())
        let repository = makeRepository(directory, fetcher: fetcher)
        let url = try #require(URL(string: "https://preview.test/illustrated"))
        let value = try await repository.load(url: url)
        let assetID = try #require(value.imageAssetID)
        let imageSource = try #require(CGImageSourceCreateWithURL(assets.url(for: assetID) as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(imageSource, 0, nil))
        #expect(image.width == 16 && image.height == 12)
        try FileManager.default.removeItem(at: assets.url(for: assetID))
        let withoutImage = try #require(await makeRepository(directory, fetcher: fetcher).cached(for: url))
        #expect(withoutImage.metadata == value.metadata && withoutImage.imageAssetID == nil)
        #expect(await fetcher.fetchCount == 1)
    }

    @Test func cancellingPendingFetchAllowsCleanRestartWithoutLateWrites() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fetcher = PreviewRepositoryFetcher(delay: .seconds(2))
        let repository = makeRepository(directory, fetcher: fetcher)
        let url = try #require(URL(string: "https://preview.test/cancel"))
        let task = Task { try await repository.load(url: url) }
        while await fetcher.fetchCount == 0 { await Task.yield() }
        task.cancel()
        do { _ = try await task.value; Issue.record("Cancelled request succeeded") }
        catch { #expect(error is CancellationError) }
        #expect(await repository.cached(for: url) == nil)
        await fetcher.setDelay(.zero)
        let result = try await repository.load(url: url)
        #expect(result.metadata.title == "A useful clue")
        #expect(await fetcher.fetchCount == 2)
    }

    @Test func largeRemoteCoverIsStoredAsABoundedThumbnail() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let imageURL = try #require(URL(string: "https://preview.test/large-cover.png"))
        let fetcher = PreviewRepositoryFetcher(imageURL: imageURL, imageData: try imageData(width: 2_400, height: 1_600))
        let snapshot = try await makeRepository(directory, fetcher: fetcher).load(
            url: try #require(URL(string: "https://preview.test/large-cover")))
        let assets = AssetRepository(directoryURL: directory.appendingPathComponent("Assets"))
        let assetID = try #require(snapshot.imageAssetID)
        let source = try #require(CGImageSourceCreateWithURL(assets.url(for: assetID) as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(image.width == 1_200 && image.height == 800)
    }

    @Test func cacheWithInvalidAssetReferenceIsIgnoredWithoutDeletingOriginalBytes() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fetcher = PreviewRepositoryFetcher()
        let repository = makeRepository(directory, fetcher: fetcher)
        let url = try #require(URL(string: "https://preview.test/invalid-cache"))
        _ = try await repository.load(url: url)
        let cache = directory.appendingPathComponent("Previews")
        let file = try #require(FileManager.default.contentsOfDirectory(at: cache, includingPropertiesForKeys: nil).first)
        var document = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        var snapshot = try #require(document["snapshot"] as? [String: Any])
        snapshot["imageAssetID"] = "../workspace.json"
        document["snapshot"] = snapshot
        let invalid = try JSONSerialization.data(withJSONObject: document)
        try invalid.write(to: file)
        #expect(await makeRepository(directory, fetcher: fetcher).cached(for: url) == nil)
        #expect(try Data(contentsOf: file) == invalid)
    }

    private func makeRepository(_ directory: URL, fetcher: any LinkPreviewFetching) -> LinkPreviewRepository {
        LinkPreviewRepository(directoryURL: directory.appendingPathComponent("Previews"),
            assets: AssetRepository(directoryURL: directory.appendingPathComponent("Assets")), fetcher: fetcher)
    }
    private func temporaryDirectory() throws -> URL {
        let root = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("ClueMapPreviewTests", isDirectory: true)
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
    private func imageData(width: Int = 16, height: Int = 12) throws -> Data {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.3, green: 0.5, blue: 0.7, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        let data = try #require(CFDataCreateMutable(nil, 0))
        let destination = try #require(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }
}
