import Foundation
import Testing
@testable import ClueMapCore

struct LinkPreviewTests {
    private let original = URL(string: "https://source.test/page?topic=clues")!
    private let resolved = URL(string: "https://destination.test/articles/entry")!

    @Test func metadataPriorityEntitiesRelativeImagesAndRedirectBase() throws {
        let html = #"""
        <!doctype html><HEAD>
        <title>Document fallback</title>
        <base href="/media/">
        <META content='  Caf&eacute; &amp; clues &#x1F50E;  ' PROPERTY='OG:TITLE'>
        <meta name="twitter:title" content="Twitter fallback">
        <meta property="og:description" content="First&nbsp;line &#8212; second &quot;line&quot;">
        <meta name="description" content="Description fallback">
        <meta property="og:site_name" content="Research &amp; Co">
        <meta property="og:image" content="cover.png?width=small&amp;fit=cover">
        </HEAD><body>Full page content</body>
        """#
        let metadata = LinkPreviewMetadataParser.parse(html: html, originalURL: original, resolvedURL: resolved)
        #expect(metadata.title == "Café & clues 🔎")
        #expect(metadata.summary == "First line — second \"line\"")
        #expect(metadata.siteName == "Research & Co")
        #expect(metadata.imageURL == URL(string: "https://destination.test/media/cover.png?width=small&fit=cover"))
        #expect(metadata.originalURL == original && metadata.resolvedURL == resolved)
    }

    @Test func metadataIgnoresScriptsCommentsAndBodyWithoutInventingFields() {
        let html = #"""
        <html><head>
        <!-- <meta property="og:title" content="Comment forgery"> -->
        <script>let sample = '<meta property="og:title" content="Script forgery">';</script>
        <style>fake { content: '<meta name="description" content="Style forgery">' }</style>
        <title>Actual page</title>
        <meta name="description" content="   ">
        <meta property="og:image" content="javascript:alert(1)">
        </head><body><meta name="description" content="Body forgery"></body></html>
        """#
        let metadata = LinkPreviewMetadataParser.parse(html: html, originalURL: original, resolvedURL: resolved)
        #expect(metadata.title == "Actual page")
        #expect(metadata.summary == nil && metadata.siteName == nil && metadata.imageURL == nil)
        let missing = LinkPreviewMetadataParser.parse(html: "<html><head></head><body>Text</body></html>", originalURL: original, resolvedURL: resolved)
        #expect(missing.title == nil && missing.summary == nil && missing.imageURL == nil)
    }

    @Test func malformedAndUnquotedMetadataHasBoundedPlainTextFallbacks() {
        let html = #"""
        <head><meta NAME=DESCRIPTION content='A &unknown; token and &#xD800; invalid scalar'>
        <meta property=og:title content=' '><meta property=og:title content='Actual title > quoted delimiter'>
        <meta name=twitter:image content=//images.test/cover.png>
        <title>Fallback</title></head>
        """#
        let metadata = LinkPreviewMetadataParser.parse(html: html, originalURL: original, resolvedURL: resolved)
        #expect(metadata.title == "Actual title > quoted delimiter")
        #expect(metadata.summary == "A &unknown; token and &#xD800; invalid scalar")
        #expect(metadata.imageURL == URL(string: "https://images.test/cover.png"))
        let long = LinkPreviewMetadataParser.parse(html: "<meta name='description' content='" + String(repeating: "word ", count: 800) + "'>",
                                                   originalURL: original, resolvedURL: resolved)
        #expect(long.summary?.count == 1_500)
    }

    @Test func normalizedURLsKeepPageIdentityAndRejectUnsafeOrInvalidTargets() {
        #expect(LinkPreviewURL.normalized(" HTTPS://Source.TEST/page?topic=clues#section ") == original)
        #expect(LinkPreviewURL.normalized("source.test") == nil)
        #expect(LinkPreviewURL.normalized("//source.test/path") == nil)
        #expect(LinkPreviewURL.normalized("https://source.test/page?a=1") != LinkPreviewURL.normalized("https://source.test/page?a=2"))
        for invalid in ["", "not a url", "javascript:alert(1)", "file:///sample", "mailto:reader@example.test", "https://user:password@source.test/", "https://", "https://./", "https://source.test\\path"] {
            #expect(LinkPreviewURL.normalized(invalid) == nil)
        }
    }

    @Test func schemaSevenLinksStayBasicUntilSaveAndPreviewModesRoundTrip() async throws {
        let root = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("ClueMapTests", isDirectory: true)
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let link = ContentBlock(kind: .link, text: "Reference", url: original.absoluteString)
        let detail = ContentBlock(kind: .link, text: "More", url: resolved.absoluteString)
        let card = ClueCard(header: "Clue", content: [link], details: [detail])
        let board = ClueBoard(name: "Project", cards: [card])
        let document = WorkspaceDocument(schemaVersion: 7, selectedBoardID: board.id, boards: [board])
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(document)) as? [String: Any])
        var boards = try #require(json["boards"] as? [[String: Any]])
        var cards = try #require(boards[0]["cards"] as? [[String: Any]])
        for key in ["content", "details"] {
            var blocks = try #require(cards[0][key] as? [[String: Any]])
            for index in blocks.indices { blocks[index].removeValue(forKey: "linkDisplayMode") }
            cards[0][key] = blocks
        }
        boards[0]["cards"] = cards
        json["boards"] = boards
        let bytes = try JSONSerialization.data(withJSONObject: json)
        let repository = WorkspaceRepository(directoryURL: directory)
        try bytes.write(to: repository.documentURL)
        var loaded = try #require(try await repository.load())
        #expect(loaded.schemaVersion == WorkspaceDocument.currentSchemaVersion)
        #expect(loaded.boards == document.boards)
        #expect(try Data(contentsOf: repository.documentURL) == bytes)
        loaded.boards[0].cards[0].content[0].linkDisplayMode = .preview
        loaded.boards[0].cards[0].details[0].linkDisplayMode = .preview
        try await repository.save(loaded)
        let reopened = try await WorkspaceRepository(directoryURL: directory).load()
        #expect(reopened == loaded)
        #expect(reopened?.boards[0].cards[0].content[0].id == link.id)
    }

    @Test func unknownLinkModeFailsInsteadOfSilentlyLosingData() throws {
        let block = ContentBlock(kind: .link, url: original.absoluteString)
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(block)) as? [String: Any])
        json["linkDisplayMode"] = "future-mode"
        let data = try JSONSerialization.data(withJSONObject: json)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(ContentBlock.self, from: data) }
    }

    @Test func fetcherAcceptsBoundedHeadPrefixAndUsesResponseURLForImages() async throws {
        let finalURL = URL(string: "https://redirect.test/docs/page")!
        let body = "<html><head><title>Preview</title><meta property='og:image' content='cover.png'></head><body>" + String(repeating: "body ", count: 1_000)
        let fixture = fetcher(body: Data(body.utf8), resolvedURL: finalURL,
                              configuration: .init(maximumHTMLBytes: 256))
        defer { fixture.session.invalidateAndCancel() }
        let metadata = try await fixture.fetcher.fetch(fixture.url)
        #expect(metadata.title == "Preview")
        #expect(metadata.originalURL == fixture.url && metadata.resolvedURL == finalURL)
        #expect(metadata.imageURL == URL(string: "https://redirect.test/docs/cover.png"))
    }

    @Test func fetcherRejectsHTTPFailuresNonHTMLAndTimeouts() async throws {
        let cases: [(PreviewResponseFixture, LinkPreviewFetchError)] = [
            (.init(status: 403, headers: ["Content-Type": "text/html"], body: Data("<title>Denied</title>".utf8)), .httpStatus(403)),
            (.init(headers: ["Content-Type": "application/json"], body: Data("{}".utf8)), .unsupportedContent),
            (.init(headers: ["Content-Type": "text/html"], body: Data("<html><head></head></html>".utf8)), .noMetadata),
            (.init(error: .timedOut), .timedOut)
        ]
        for (response, expected) in cases {
            let fixture = fetcher(response: response)
            defer { fixture.session.invalidateAndCancel() }
            do { _ = try await fixture.fetcher.fetch(fixture.url); Issue.record("Expected a preview failure") }
            catch { #expect(error as? LinkPreviewFetchError == expected) }
        }
    }

    @Test func imageRequestsAreSizeBoundedAndRejectNonImageContent() async throws {
        let tooLarge = fetcher(body: Data(repeating: 1, count: 256), contentType: "image/png", configuration: .init(maximumImageBytes: 64))
        defer { tooLarge.session.invalidateAndCancel() }
        do { _ = try await tooLarge.fetcher.fetchImage(tooLarge.url); Issue.record("Expected bounded image rejection") }
        catch { #expect(error as? LinkPreviewFetchError == .responseTooLarge) }
        let wrongContent = fetcher(body: Data("<html>not an image</html>".utf8))
        defer { wrongContent.session.invalidateAndCancel() }
        do { _ = try await wrongContent.fetcher.fetchImage(wrongContent.url); Issue.record("Expected image content rejection") }
        catch { #expect(error as? LinkPreviewFetchError == .unsupportedContent) }
    }

    @Test func declaredLegacyCharacterEncodingIsRespected() async throws {
        let html = "<html><head><meta charset='iso-8859-1'><title>Café</title></head></html>"
        let data = try #require(html.data(using: .isoLatin1))
        for contentType in ["text/html; charset=iso-8859-1", "text/html"] {
            let fixture = fetcher(body: data, contentType: contentType)
            defer { fixture.session.invalidateAndCancel() }
            let metadata = try await fixture.fetcher.fetch(fixture.url)
            #expect(metadata.title == "Café")
        }
    }

    @Test func boundedHTMLPrefixPreservesUnicodeWhenItsTailCutsThroughAScalar() async throws {
        let head = "<html><head><title>中文线索标题 🔎</title><meta name='description' content='页面摘要'></head><body>"
        let body = head + String(repeating: "更多正文内容", count: 1_000)
        for partialLength in 1...2 {
            let fixture = fetcher(body: Data(body.utf8), configuration: .init(maximumHTMLBytes: head.utf8.count + partialLength))
            defer { fixture.session.invalidateAndCancel() }
            let metadata = try await fixture.fetcher.fetch(fixture.url)
            #expect(metadata.title == "中文线索标题 🔎")
            #expect(metadata.summary == "页面摘要")
        }
    }

    private func fetcher(body: Data, contentType: String = "text/html", resolvedURL: URL? = nil,
                         configuration: LinkPreviewFetchConfiguration = .init()) -> (fetcher: LinkPreviewFetcher, url: URL, session: URLSession) {
        fetcher(response: PreviewResponseFixture(headers: ["Content-Type": contentType], body: body, resolvedURL: resolvedURL), configuration: configuration)
    }
    private func fetcher(response: PreviewResponseFixture, configuration: LinkPreviewFetchConfiguration = .init()) -> (fetcher: LinkPreviewFetcher, url: URL, session: URLSession) {
        let url = URL(string: "https://" + UUID().uuidString.lowercased() + ".test/page")!
        PreviewURLProtocol.fixtures.set(response, for: url)
        let settings = URLSessionConfiguration.ephemeral
        settings.protocolClasses = [PreviewURLProtocol.self]
        let session = URLSession(configuration: settings)
        return (LinkPreviewFetcher(session: session, configuration: configuration), url, session)
    }
}

private struct PreviewResponseFixture: Sendable {
    var status = 200
    var headers: [String: String] = [:]
    var body = Data()
    var resolvedURL: URL?
    var error: URLError.Code?
}

private final class PreviewFixtureStore: @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [URL: PreviewResponseFixture] = [:]
    func set(_ fixture: PreviewResponseFixture, for url: URL) {
        lock.lock(); defer { lock.unlock() }
        responses[url] = fixture
    }
    func take(for url: URL) -> PreviewResponseFixture? {
        lock.lock(); defer { lock.unlock() }
        return responses.removeValue(forKey: url)
    }
}

private final class PreviewURLProtocol: URLProtocol, @unchecked Sendable {
    static let fixtures = PreviewFixtureStore()
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host?.hasSuffix(".test") == true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, let fixture = Self.fixtures.take(for: url) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse)); return
        }
        if let error = fixture.error { client?.urlProtocol(self, didFailWithError: URLError(error)); return }
        guard let response = HTTPURLResponse(url: fixture.resolvedURL ?? url, statusCode: fixture.status,
                                             httpVersion: "HTTP/1.1", headerFields: fixture.headers) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse)); return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: fixture.body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
