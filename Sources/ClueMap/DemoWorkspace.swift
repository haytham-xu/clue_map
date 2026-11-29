import AppKit
import ClueMapCore

@MainActor
enum DemoWorkspace {
    static func make(assets: AssetRepository) throws -> WorkspaceDocument {
        let imageID = try assets.importImage(data: illustration())
        let a = ClueCard(header: "The real need", content: [
            ContentBlock(kind: .text, text: "Bring scattered text, links and images together.\n\nSee the content and how it connects.")
        ], details: [ContentBlock(kind: .text, text: "From a planning discussion. Keep the main content concise and put supporting notes in details.")], position: MapPoint(x: 70, y: 75), isNote: true)
        let b = ClueCard(header: "Ideas and references", content: [
            ContentBlock(kind: .text, text: "Connect ideas with simple lines, like a clue wall."),
            ContentBlock(kind: .link, text: "Reference", url: "https://example.com")
        ], details: [ContentBlock(kind: .link, text: "More information", url: "https://example.com/notes")], position: MapPoint(x: 590, y: 90))
        let c = ClueCard(header: "A design sketch", content: [
            ContentBlock(kind: .image, text: "Collect → Connect → Discover", assetID: imageID),
            ContentBlock(kind: .text, text: "Keep content in focus and connections quiet.")
        ], details: [ContentBlock(kind: .text, text: "An image copy is saved locally. Add more text and links in the editor.")], position: MapPoint(x: 70, y: 390))
        let d = ClueCard(header: "A focused workspace", content: [
            ContentBlock(kind: .text, text: "✓ Mixed text, links and images\n✓ Separate boards and local saving\n✓ Undirected connections and obstacle routing")
        ], details: [ContentBlock(kind: .text, text: "Make dragging, zooming, editing and reading feel natural.")], position: MapPoint(x: 590, y: 420))
        let projectA = ClueBoard(name: "Project A", cards: [a, b, c, d], connections: [
            Connection(a: a.id, b: b.id, aPort: .right, bPort: .left),
            Connection(a: a.id, b: c.id, aPort: .bottom, bPort: .top),
            Connection(a: b.id, b: d.id, aPort: .bottom, bPort: .top),
            Connection(a: c.id, b: d.id, aPort: .right, bPort: .left),
            Connection(a: a.id, b: d.id, aPort: .right, bPort: .left)
        ], viewport: CanvasViewport(origin: MapPoint(x: 490, y: 365)))
        let note = ClueCard(header: "A different project", content: [ContentBlock(kind: .text, text: "This board is saved separately. Start another task here.")], position: MapPoint(x: 140, y: 140), isNote: true)
        let projectB = ClueBoard(name: "Project B", cards: [note], viewport: CanvasViewport(origin: MapPoint(x: 300, y: 220)))
        return WorkspaceDocument(selectedBoardID: projectA.id, boards: [projectA, projectB])
    }

    private static func illustration() -> Data {
        let size = NSSize(width: 660, height: 300)
        let image = NSImage(size: size)
        image.lockFocus()
        NSColor(srgbRed: 0.96, green: 0.945, blue: 0.915, alpha: 1).setFill()
        NSBezierPath(rect: NSRect(origin: .zero, size: size)).fill()
        let frames = [NSRect(x: 38, y: 95, width: 156, height: 110),
                      NSRect(x: 252, y: 95, width: 156, height: 110),
                      NSRect(x: 466, y: 95, width: 156, height: 110)]
        MapTheme.accentNS.withAlphaComponent(0.7).setStroke()
        let line = NSBezierPath()
        line.move(to: NSPoint(x: 194, y: 150)); line.line(to: NSPoint(x: 252, y: 150))
        line.move(to: NSPoint(x: 408, y: 150)); line.line(to: NSPoint(x: 466, y: 150))
        line.lineWidth = 2; line.stroke()
        for (index, frame) in frames.enumerated() {
            NSColor.white.setFill()
            let box = NSBezierPath(roundedRect: frame, xRadius: 12, yRadius: 12)
            box.fill(); NSColor.black.withAlphaComponent(0.10).setStroke(); box.lineWidth = 1; box.stroke()
            let labels = ["Capture", "Connect", "Discover"]
            let text = labels[index] as NSString
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 20, weight: .medium),
                                                          .foregroundColor: NSColor.darkGray]
            let measured = text.size(withAttributes: attributes)
            text.draw(at: NSPoint(x: frame.midX - measured.width / 2, y: frame.midY - measured.height / 2), withAttributes: attributes)
        }
        image.unlockFocus()
        guard let data = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: data),
              let png = bitmap.representation(using: .png, properties: [:]) else { return Data() }
        return png
    }
}
