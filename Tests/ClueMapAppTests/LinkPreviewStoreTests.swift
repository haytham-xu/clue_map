import ClueMapCore
import Foundation
import Testing
@testable import ClueMap

private enum PreviewStoreFixtureError: Error { case unavailable }
private actor PreviewStoreFetcher: LinkPreviewFetching {
    private(set) var fetchCount = 0
    var delay: Duration
    var fails = false
    init(delay: Duration = .zero) { self.delay = delay }
    func setDelay(_ value: Duration) { delay = value }
    func setFailure(_ value: Bool) { fails = value }
    func fetch(_ url: URL) async throws -> LinkPreviewMetadata {
        fetchCount += 1
        let title = url.lastPathComponent
        if delay != .zero { try await Task.sleep(for: delay) }
        if fails { throw PreviewStoreFixtureError.unavailable }
        return LinkPreviewMetadata(originalURL: url, resolvedURL: url, title: title)
    }
    func fetchImage(_ url: URL) async throws -> Data { throw PreviewStoreFixtureError.unavailable }
}

private actor PreviewCoverGateFetcher: LinkPreviewFetching {
    private(set) var imageStarted = false
    private var continuation: CheckedContinuation<Void, Never>?
    func fetch(_ url: URL) async throws -> LinkPreviewMetadata {
        LinkPreviewMetadata(originalURL: url, resolvedURL: url, title: "Useful context", summary: "Text can be read immediately.",
                            imageURL: url.appendingPathComponent("cover.png"))
    }
    func fetchImage(_ url: URL) async throws -> Data {
        imageStarted = true
        await withCheckedContinuation { continuation = $0 }
        throw PreviewStoreFixtureError.unavailable
    }
    func releaseCover() { continuation?.resume(); continuation = nil }
}

@Suite(.serialized) struct LinkPreviewStoreTests {
    @Test @MainActor func titleAndSummaryAppearBeforeAnOptionalCoverFinishes() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fetcher = PreviewCoverGateFetcher()
        let store = makeStore(directory, fetcher: fetcher)
        let url = "https://preview.test/text-first"
        let load = Task { await store.load(url) }
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        while !(await fetcher.imageStarted), ProcessInfo.processInfo.systemUptime < deadline { await Task.yield() }
        let early = store.state(for: url)
        #expect(early.snapshot?.metadata.title == "Useful context")
        #expect(early.snapshot?.metadata.summary == "Text can be read immediately.")
        #expect(early.isLoading && early.snapshot?.imageAssetID == nil)
        await fetcher.releaseCover()
        await load.value
        #expect(store.state(for: url).snapshot?.metadata.title == "Useful context")
        #expect(!store.state(for: url).isLoading && store.state(for: url).error == nil)
    }

    @Test @MainActor func sharedStoreLoadPublishesAndReusesCanonicalURLWithoutRefetch() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fetcher = PreviewStoreFetcher(delay: .milliseconds(40))
        let store = makeStore(directory, fetcher: fetcher)
        let first = Task { await store.load("https://preview.test/shared#one") }
        let second = Task { await store.load("https://PREVIEW.test/shared#two") }
        await first.value; await second.value
        #expect(await fetcher.fetchCount == 1)
        #expect(store.state(for: "https://preview.test/shared").snapshot?.metadata.title == "shared")
        #expect(!store.state(for: "https://preview.test/shared").isLoading)
        await store.load("https://preview.test/shared")
        #expect(await fetcher.fetchCount == 1)
    }

    @Test @MainActor func failureDoesNotRefetchUntilExplicitRefreshAndKeepsSavedPreview() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fetcher = PreviewStoreFetcher()
        let store = makeStore(directory, fetcher: fetcher)
        let url = "https://preview.test/failed"
        await fetcher.setFailure(true)
        await store.load(url)
        #expect(store.state(for: url).error != nil && store.state(for: url).snapshot == nil)
        await store.load(url)
        #expect(await fetcher.fetchCount == 1)
        await fetcher.setFailure(false)
        await store.load(url, refresh: true)
        let saved = try #require(store.state(for: url).snapshot)
        await fetcher.setFailure(true)
        await store.load(url, refresh: true)
        #expect(store.state(for: url).snapshot == saved && store.state(for: url).error != nil)
        #expect(await fetcher.fetchCount == 3)
    }

    @Test @MainActor func reopenedStoreUsesDiskSnapshotWhenOffline() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fetcher = PreviewStoreFetcher()
        let original = makeStore(directory, fetcher: fetcher)
        let url = "https://preview.test/offline"
        await original.load(url)
        let saved = original.state(for: url).snapshot
        await fetcher.setFailure(true)
        let reopened = makeStore(directory, fetcher: fetcher)
        await reopened.load(url)
        #expect(reopened.state(for: url).snapshot == saved && saved != nil)
        #expect(reopened.state(for: url).error == nil)
        #expect(await fetcher.fetchCount == 1)
    }

    @Test @MainActor func cancellingPendingLoadsCanRestartAndOldURLDoesNotChangeNewURLState() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let fetcher = PreviewStoreFetcher(delay: .seconds(2))
        let store = makeStore(directory, fetcher: fetcher)
        let oldURL = "https://preview.test/old"
        let task = Task { await store.load(oldURL) }
        while await fetcher.fetchCount == 0 { await Task.yield() }
        store.cancelPendingLoads()
        #expect(!store.state(for: oldURL).isLoading)
        await fetcher.setDelay(.zero)
        let newURL = "https://preview.test/new"
        await store.load(newURL)
        await task.value
        #expect(store.state(for: newURL).snapshot?.metadata.title == "new")
        #expect(store.state(for: oldURL).snapshot == nil)
        await store.load(oldURL)
        #expect(store.state(for: oldURL).snapshot?.metadata.title == "old")
        #expect(store.state(for: newURL).snapshot?.metadata.title == "new")
        #expect(await fetcher.fetchCount == 3)
    }

    @MainActor private func makeStore(_ directory: URL, fetcher: any LinkPreviewFetching) -> LinkPreviewStore {
        LinkPreviewStore(repository: LinkPreviewRepository(directoryURL: directory.appendingPathComponent("Previews"),
            assets: AssetRepository(directoryURL: directory.appendingPathComponent("Assets")), fetcher: fetcher))
    }
    private func testDirectory() throws -> URL {
        let root = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("ClueMapPreviewStoreTests", isDirectory: true)
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
