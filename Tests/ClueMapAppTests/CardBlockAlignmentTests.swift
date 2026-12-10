import AppKit
import ClueMapCore
import SwiftUI
import Testing
@testable import ClueMap

@Suite(.serialized) @MainActor struct CardBlockAlignmentTests {
    @Test func blockHorizontalAndVerticalAlignmentChangeRenderedCanvasPixels() throws {
        _ = NSApplication.shared
        let assets = AssetRepository(directoryURL: FileManager.default.temporaryDirectory)
        func render(_ horizontal: FrameTextHorizontalAlignment,
                    _ vertical: FrameTextVerticalAlignment) throws -> Data {
            let block = ContentBlock(kind: .text, text: "Aligned block",
                textHorizontalAlignment: horizontal, textVerticalAlignment: vertical, height: 150)
            let card = ClueCard(header: "Block placement", content: [block],
                position: MapPoint(x: 0, y: 0), width: 280, height: 230, automaticallySizesWidth: false)
            let host = NSHostingView(rootView: ClueCardView(card: card, selected: false, assets: assets,
                edit: {}, toggleDetails: {}, openLink: { _ in }, openImage: { _ in }))
            host.frame = CGRect(x: 0, y: 0, width: 280, height: 230)
            let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: 280, height: 230),
                styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { window.close() }
            host.layoutSubtreeIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            return try #require(bitmap.representation(using: .png, properties: [:]))
        }

        func renderNotes(_ horizontal: FrameTextHorizontalAlignment,
                         _ vertical: FrameTextVerticalAlignment) throws -> Data {
            let block = ContentBlock(kind: .text, text: "Aligned block",
                textHorizontalAlignment: horizontal, textVerticalAlignment: vertical, height: 150)
            let card = ClueCard(header: "Block placement", content: [block],
                position: MapPoint(x: 0, y: 0), width: 280, height: 230, automaticallySizesWidth: false)
            let host = NSHostingView(rootView: NotesContentPreview(card: card, assets: assets))
            host.frame = CGRect(x: 0, y: 0, width: 420, height: 560)
            let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: 420, height: 560),
                styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            defer { window.close() }
            host.layoutSubtreeIfNeeded()
            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            return try #require(bitmap.representation(using: .png, properties: [:]))
        }

        let leftTop = try render(.left, .top)
        let rightTop = try render(.right, .top)
        let leftBottom = try render(.left, .bottom)
        #expect(leftTop != rightTop)
        #expect(leftTop != leftBottom)
        #expect(try renderNotes(.left, .top) != renderNotes(.right, .top))
        #expect(try renderNotes(.left, .top) != renderNotes(.left, .bottom))
    }
}
