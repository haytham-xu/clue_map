import CoreFoundation
import Foundation

public protocol LinkPreviewFetching: Sendable {
    func fetch(_ url: URL) async throws -> LinkPreviewMetadata
    func fetchImage(_ url: URL) async throws -> Data
}

public enum LinkPreviewFetchError: LocalizedError, Equatable, Sendable {
    case invalidURL
    case invalidResponse
    case httpStatus(Int)
    case unsupportedContent
    case responseTooLarge
    case noMetadata
    case timedOut
    case unavailable

    public var errorDescription: String? {
        switch self {
        case .invalidURL: "Enter an HTTP or HTTPS URL."
        case .invalidResponse: "The website did not return a readable response."
        case .httpStatus: "The website could not be loaded."
        case .unsupportedContent: "A webpage preview is not available for this content."
        case .responseTooLarge: "The preview image is too large to load."
        case .noMetadata: "This webpage does not provide preview information."
        case .timedOut: "The website took too long to respond."
        case .unavailable: "The preview could not be loaded."
        }
    }
}

public struct LinkPreviewFetchConfiguration: Sendable {
    public var maximumHTMLBytes: Int
    public var maximumImageBytes: Int
    public var requestTimeout: TimeInterval
    public var resourceTimeout: TimeInterval

    public init(maximumHTMLBytes: Int = 1_048_576, maximumImageBytes: Int = 4_194_304,
                requestTimeout: TimeInterval = 12, resourceTimeout: TimeInterval = 20) {
        self.maximumHTMLBytes = max(1, maximumHTMLBytes)
        self.maximumImageBytes = max(1, maximumImageBytes)
        self.requestTimeout = max(1, requestTimeout)
        self.resourceTimeout = max(1, resourceTimeout)
    }
}

/// Fetches only a bounded HTML prefix and an optional bounded image. Network
/// streaming and parsing run on the caller's asynchronous executor, never a UI
/// actor. App-owned cache storage decides whether and when to refresh.
public struct LinkPreviewFetcher: LinkPreviewFetching {
    private let session: URLSession
    private let configuration: LinkPreviewFetchConfiguration

    public init(session: URLSession? = nil, configuration: LinkPreviewFetchConfiguration = .init()) {
        self.configuration = configuration
        if let session { self.session = session }
        else {
            let settings = URLSessionConfiguration.ephemeral
            settings.timeoutIntervalForRequest = configuration.requestTimeout
            settings.timeoutIntervalForResource = configuration.resourceTimeout
            settings.requestCachePolicy = .reloadIgnoringLocalCacheData
            self.session = URLSession(configuration: settings)
        }
    }

    public func fetch(_ url: URL) async throws -> LinkPreviewMetadata {
        guard let original = LinkPreviewURL.normalized(url.absoluteString) else { throw LinkPreviewFetchError.invalidURL }
        let (data, response) = try await download(original, image: false)
        let resolved = response.url.flatMap { LinkPreviewURL.normalized($0.absoluteString) } ?? original
        let html = decodeHTML(data, encodingName: response.textEncodingName)
        let metadata = LinkPreviewMetadataParser.parse(html: html, originalURL: original, resolvedURL: resolved)
        guard metadata.title != nil || metadata.summary != nil || metadata.imageURL != nil || metadata.siteName != nil else {
            throw LinkPreviewFetchError.noMetadata
        }
        return metadata
    }

    public func fetchImage(_ url: URL) async throws -> Data {
        guard let normalized = LinkPreviewURL.normalized(url.absoluteString) else { throw LinkPreviewFetchError.invalidURL }
        return try await download(normalized, image: true).0
    }

    private func download(_ url: URL, image: Bool) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: configuration.requestTimeout)
        request.setValue(image ? "image/*" : "text/html, application/xhtml+xml", forHTTPHeaderField: "Accept")
        let maximum = image ? configuration.maximumImageBytes : configuration.maximumHTMLBytes
        do {
            let (bytes, rawResponse) = try await session.bytes(for: request)
            defer { bytes.task.cancel() }
            guard let response = rawResponse as? HTTPURLResponse else { throw LinkPreviewFetchError.invalidResponse }
            guard (200...299).contains(response.statusCode) else { throw LinkPreviewFetchError.httpStatus(response.statusCode) }
            let mime = response.mimeType?.lowercased()
            if image {
                guard mime == nil || mime?.hasPrefix("image/") == true else { throw LinkPreviewFetchError.unsupportedContent }
                if response.expectedContentLength > Int64(maximum) { throw LinkPreviewFetchError.responseTooLarge }
            } else {
                guard mime == nil || mime == "text/html" || mime == "application/xhtml+xml" else {
                    throw LinkPreviewFetchError.unsupportedContent
                }
            }
            var data = Data()
            data.reserveCapacity(min(maximum, 65_536))
            for try await byte in bytes {
                try Task.checkCancellation()
                if data.count == maximum {
                    if image { throw LinkPreviewFetchError.responseTooLarge }
                    break
                }
                data.append(byte)
            }
            guard !data.isEmpty else { throw LinkPreviewFetchError.noMetadata }
            return (data, response)
        } catch is CancellationError { throw CancellationError() }
        catch let error as LinkPreviewFetchError { throw error }
        catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            if error.code == .timedOut { throw LinkPreviewFetchError.timedOut }
            throw LinkPreviewFetchError.unavailable
        } catch { throw LinkPreviewFetchError.unavailable }
    }

    private func decodeHTML(_ data: Data, encodingName: String?) -> String {
        if data.starts(with: [0xEF, 0xBB, 0xBF]), let text = String(data: data.dropFirst(3), encoding: .utf8) { return text }
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]),
           let text = String(data: data, encoding: .utf16) { return text }
        if let name = encodingName, let text = decode(data, charset: name) { return text }
        if let text = String(data: data, encoding: .utf8) { return text }
        if let text = decodeUTF8WithIncompleteTail(data) { return text }
        // Legacy pages often declare their encoding in the head instead of the
        // response. Looking only in a short ASCII-compatible prefix is bounded.
        let prefix = String(decoding: data.prefix(8_192), as: UTF8.self)
        if let regex = try? NSRegularExpression(pattern: #"(?i)charset\s*=\s*["']?([a-z0-9_-]+)"#),
           let match = regex.firstMatch(in: prefix, range: NSRange(prefix.startIndex..., in: prefix)),
           let range = Range(match.range(at: 1), in: prefix),
           let text = decode(data, charset: String(prefix[range])) { return text }
        return String(data: data, encoding: .windowsCP1252) ?? String(decoding: data, as: UTF8.self)
    }

    /// The response prefix can stop between the bytes of its final scalar. Only
    /// remove a suffix that could be an unfinished valid UTF-8 sequence, rather
    /// than treating arbitrary malformed or legacy text as UTF-8.
    private func decodeUTF8WithIncompleteTail(_ data: Data) -> String? {
        let bytes = Array(data.suffix(3))
        for length in 1...min(3, bytes.count) {
            let start = bytes.count - length
            let lead = bytes[start]
            let required: Int
            switch lead {
            case 0xC2...0xDF: required = 2
            case 0xE0...0xEF: required = 3
            case 0xF0...0xF4: required = 4
            default: continue
            }
            guard length < required,
                  bytes[(start + 1)...].allSatisfy({ (0x80...0xBF).contains($0) }) else { continue }
            if length > 1 {
                let second = bytes[start + 1]
                if (lead == 0xE0 && second < 0xA0) || (lead == 0xED && second > 0x9F)
                    || (lead == 0xF0 && second < 0x90) || (lead == 0xF4 && second > 0x8F) { continue }
            }
            if let text = String(data: data.dropLast(length), encoding: .utf8) { return text }
        }
        return nil
    }

    private func decode(_ data: Data, charset: String) -> String? {
        let encoding = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
        guard encoding != kCFStringEncodingInvalidId else { return nil }
        return String(data: data, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding)))
    }
}
