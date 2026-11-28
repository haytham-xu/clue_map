import AVFoundation
import ClueMapCore
import CoreGraphics
import CoreVideo
import Foundation
import Testing

@Suite(.serialized) struct MediaAssetTests {
    @Test @MainActor func nativeVideoImportsAsManagedPortableAsset() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("source.mov")
        try await writeVideo(to: source)
        let repository = AssetRepository(directoryURL: directory.appendingPathComponent("Assets"))
        let block = try await repository.importMedia(at: source)
        #expect(block.kind == .video && block.text.isEmpty && block.url.isEmpty)
        let id = try #require(block.assetID)
        #expect(UUID(uuidString: String(id.split(separator: ".")[0])) != nil)
        #expect(!id.contains(source.path) && id.hasSuffix(".mov"))
        let managed = try repository.url(for: id)
        #expect(managed.deletingLastPathComponent().standardizedFileURL.path == repository.directoryURL.standardizedFileURL.path)
        #expect(try Data(contentsOf: managed) == Data(contentsOf: source))
        try FileManager.default.removeItem(at: source)
        let asset = AVURLAsset(url: managed)
        #expect(try await asset.load(.isPlayable))
        #expect(!(try await asset.loadTracks(withMediaType: .video)).isEmpty)
        #expect(try JSONDecoder().decode(ContentBlock.self, from: JSONEncoder().encode(block)) == block)
    }

    @Test func unreadableVideoDoesNotCreateAManagedAsset() async throws {
        let directory = try testDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("bad.mp4")
        try Data("not a movie".utf8).write(to: source)
        let repository = AssetRepository(directoryURL: directory.appendingPathComponent("Assets"))
        do {
            _ = try await repository.importMedia(at: source)
            Issue.record("Unreadable video was imported")
        } catch { #expect(error as? AssetRepositoryError == .invalidVideo) }
        #expect(!FileManager.default.fileExists(atPath: repository.directoryURL.path))
    }

    private func testDirectory() throws -> URL {
        let root = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("ClueMapMediaTests", isDirectory: true)
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    @MainActor private func writeVideo(to url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64
        ])
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        #expect(CVPixelBufferCreate(kCFAllocatorDefault, 64, 64, kCVPixelFormatType_32ARGB, nil, &buffer) == kCVReturnSuccess)
        let pixels = try #require(buffer)
        CVPixelBufferLockBaseAddress(pixels, [])
        if let base = CVPixelBufferGetBaseAddress(pixels) {
            memset(base, 120, CVPixelBufferGetDataSize(pixels))
        }
        CVPixelBufferUnlockBaseAddress(pixels, [])
        for frame in 0..<2 {
            let deadline = ProcessInfo.processInfo.systemUptime + 3
            while !input.isReadyForMoreMediaData && writer.status == .writing && ProcessInfo.processInfo.systemUptime < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(adaptor.append(pixels, withPresentationTime: CMTime(value: Int64(frame), timescale: 1)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        #expect(writer.status == .completed)
    }
}
