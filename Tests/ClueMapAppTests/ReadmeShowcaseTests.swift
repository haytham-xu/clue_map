import AppKit
import ClueMapCore
import Testing
@testable import ClueMap

@Suite(.serialized) @MainActor struct ReadmeShowcaseTests {
    @Test func checkedInShowcaseLoadsWithManagedAssets() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let directory = root.appendingPathComponent("examples/showcase")
        let document = try #require(try await WorkspaceRepository(directoryURL: directory).load())
        #expect(document.schemaVersion == WorkspaceDocument.currentSchemaVersion)
        #expect(document.mode == .whiteboard && document.selectedBoardID == document.boards.first?.id)
        #expect(document.boards.map(\.name) == ["Research studio", "Visual workflow", "Field notebook"])
        #expect(document.boards.flatMap(\.cards).count == 9)
        #expect(document.boards.flatMap(\.frames).count == 9)
        #expect(document.boards.flatMap(\.connections).count == 10)
        let cards = document.boards.flatMap(\.cards)
        #expect(cards.filter(\.isNote).count == 5)
        for board in document.boards {
            let ids = Set(board.cards.map(\.id) + board.frames.map(\.id))
            #expect(ids.count == board.cards.count + board.frames.count)
            #expect(board.frames.allSatisfy { $0.isValid })
            #expect(board.connections.allSatisfy { ids.contains($0.a) && ids.contains($0.b) && $0.appearance.isValid })
        }
        let assetIDs = Set(cards.flatMap { $0.content + $0.details }.compactMap(\.assetID))
        #expect(assetIDs.count == 1)
        for id in assetIDs {
            let data = try Data(contentsOf: directory.appendingPathComponent("Assets").appendingPathComponent(id))
            #expect(NSBitmapImageRep(data: data) != nil)
        }
        for name in ["research-canvas", "visual-workflow", "notes-workspace", "card-editor"] {
            let data = try Data(contentsOf: root.appendingPathComponent("docs/images/\(name).png"))
            let image = try #require(NSBitmapImageRep(data: data))
            #expect(image.pixelsWide >= 1000 && image.pixelsHigh >= 600)
        }
    }

    @Test func sampleBoardsRoundTripWithValidRelationships() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let document = try makeWorkspace(at: directory)
        let repository = WorkspaceRepository(directoryURL: directory)
        try await repository.save(document)
        #expect(try await repository.load() == document)
        #expect(document.boards.count == 3)
        for board in document.boards {
            let ids = Set(board.cards.map(\.id) + board.frames.map(\.id))
            #expect(board.frames.allSatisfy { $0.isValid })
            #expect(board.connections.allSatisfy { ids.contains($0.a) && ids.contains($0.b) })
        }
        #expect(document.boards[0].cards.filter(\.isNote).count == 2)
        #expect(document.boards[1].connections.contains { $0.type == .anchored })
        #expect(document.boards[2].cards.allSatisfy { $0.isNote })
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CLUE_MAP_SHOWCASE_OUTPUT"] != nil))
    func generateReadmeWorkspace() async throws {
        let path = try #require(ProcessInfo.processInfo.environment["CLUE_MAP_SHOWCASE_OUTPUT"])
        try #require(!path.isEmpty, "Set a new, nonempty output directory")
        let output = URL(fileURLWithPath: path, isDirectory: true)
        #expect(!FileManager.default.fileExists(atPath: output.path), "Use a fresh output directory")
        guard !FileManager.default.fileExists(atPath: output.path) else { return }
        let profile = output.appendingPathComponent("workspace", isDirectory: true)
        let document = try makeWorkspace(at: profile)
        let repository = WorkspaceRepository(directoryURL: profile)
        try await repository.save(document)
        #expect(try await repository.load() == document)
    }

    private func makeWorkspace(at directory: URL) throws -> WorkspaceDocument {
        let assets = AssetRepository(directoryURL: directory.appendingPathComponent("Assets"))
        let demo = try DemoWorkspace.make(assets: assets)
        let imageID = try #require(demo.boards[0].cards.flatMap(\.content).first { $0.kind == .image }?.assetID)
        let blue = ConnectionColor(red: 0.25, green: 0.46, blue: 0.66)
        let green = ConnectionColor(red: 0.27, green: 0.52, blue: 0.43)
        let graphite = ConnectionColor(red: 0.33, green: 0.33, blue: 0.33)
        let brief = ClueCard(header: "A calmer research workspace", content: [
            ContentBlock(kind: .markdown, text: "## The question\nHow can a small team turn scattered material into a clear decision?\n\n- Capture the source\n- Connect related evidence\n- Keep the reasoning close")
        ], details: [ContentBlock(kind: .text, text: "Success means a teammate can follow the decision without reading every source.")],
            position: MapPoint(x: 40, y: 90), width: 300,
            references: "Original fictional example created for the Clue Map gallery.", isNote: true,
            automaticallySizesWidth: false)
        let evidence = ClueCard(header: "What we observed", content: [
            ContentBlock(kind: .text, text: "Useful links get lost in chat.\n\nScreenshots lose their context.\n\nDecisions are hard to revisit.")
        ], details: [ContentBlock(kind: .markdown, text: "**Design implication:** keep sources and interpretation together.")],
            position: MapPoint(x: 430, y: 100), width: 270, automaticallySizesWidth: false)
        let source = ClueCard(header: "Source library", content: [
            ContentBlock(kind: .link, text: "Swift language guide", url: "https://www.swift.org/documentation/"),
            ContentBlock(kind: .link, text: "Apple accessibility resources", url: "https://developer.apple.com/accessibility/"),
            ContentBlock(kind: .text, text: "Named links stay compact.\nPrivate research notes live in References.")
        ], position: MapPoint(x: 800, y: 95), width: 280,
            references: "Public resource URLs; the example does not quote or fetch these pages.", automaticallySizesWidth: false)
        let sketch = ClueCard(header: "From collection to clarity", content: [
            ContentBlock(kind: .image, assetID: imageID),
            ContentBlock(kind: .text, text: "A locally managed image, kept beside the idea it explains.")
        ], position: MapPoint(x: 40, y: 420), width: 300, automaticallySizesWidth: false)
        let decision = ClueCard(header: "Working direction", content: [
            ContentBlock(kind: .markdown, text: "**One place for the whole story.**\n\nUse the canvas to connect evidence. Switch to Notes when the explanation needs room.")
        ], details: [ContentBlock(kind: .text, text: "Next: try the same structure on a real project, then remove anything that adds friction.")],
            position: MapPoint(x: 800, y: 420), width: 280, isNote: true, automaticallySizesWidth: false)
        let research = ClueBoard(name: "Research studio", cards: [brief, evidence, source, sketch, decision],
            connections: [
                Connection(a: brief.id, b: evidence.id, appearance: ConnectionAppearance(color: blue), type: .free),
                Connection(a: evidence.id, b: source.id, appearance: ConnectionAppearance(color: blue), type: .free),
                Connection(a: brief.id, b: sketch.id, appearance: ConnectionAppearance(color: blue), type: .free),
                Connection(a: sketch.id, b: decision.id, appearance: ConnectionAppearance(color: blue), type: .free),
                Connection(a: source.id, b: decision.id, appearance: ConnectionAppearance(color: blue), type: .free)
            ], viewport: CanvasViewport(origin: MapPoint(x: 560, y: 345)),
            references: "An original illustrative research board. Links are examples, not evidence for the fictional observations.",
            frames: [
                ClueFrame(title: "Evidence & sources", position: MapPoint(x: 405, y: 60), width: 700, height: 300,
                    appearance: ConnectionAppearance(color: blue, opacity: 0.6, pattern: .dashed),
                    shape: .roundedRectangle, titleTextStyle: TextStyle(size: 14, weight: .semibold)),
                ClueFrame(position: MapPoint(x: 415, y: 375), width: 290, height: 90, shape: .text,
                    text: "Collect widely.\nConnect deliberately.", textStyle: TextStyle(size: 23, weight: .medium))
            ])

        func step(_ text: String, _ x: Double, _ y: Double, _ color: ConnectionColor) -> ClueFrame {
            ClueFrame(position: MapPoint(x: x, y: y), width: 200, height: 70,
                appearance: ConnectionAppearance(width: 1.5, color: color, opacity: 1),
                shape: .roundedRectangle, text: text, fillColor: color, fillOpacity: 0.10,
                textStyle: TextStyle(size: 17, weight: .semibold), cornerRadius: 10)
        }
        let capture = step("Capture", 50, 170, blue)
        let connect = step("Connect", 440, 170, blue)
        let discover = step("Discover", 830, 170, green)
        let text = step("Text & Markdown", 50, 390, graphite)
        let media = step("Images & links", 440, 390, graphite)
        let notes = step("Write the decision", 830, 390, green)
        let workflowFrames = [capture, connect, discover, text, media, notes]
        let pairs = [(capture, connect), (connect, discover), (text, capture), (media, connect), (discover, notes)]
        let workflow = ClueBoard(name: "Visual workflow", cards: [
            ClueCard(header: "", content: [ContentBlock(kind: .markdown,
                text: "**A map, not a rigid tree.**\n\nPlace shapes where they make sense. Choose the connection ports; routing works around the content.")],
                position: MapPoint(x: 355, y: 570), width: 400, automaticallySizesWidth: false)
        ], connections: pairs.map { a, b in
            let horizontal = a.position.y == b.position.y
            return Connection(a: a.id, b: b.id, style: .polyline,
                aPort: horizontal ? .right : (a.position.y < b.position.y ? .bottom : .top),
                bPort: horizontal ? .left : (a.position.y < b.position.y ? .top : .bottom),
                appearance: ConnectionAppearance(width: 2, color: blue, opacity: 0.85, endMarker: .arrow),
                type: .anchored)
        }, viewport: CanvasViewport(origin: MapPoint(x: 550, y: 355)), frames: workflowFrames + [
            ClueFrame(position: MapPoint(x: 265, y: 30), width: 580, height: 80, shape: .text,
                text: "From scattered input to a shared decision", textStyle: TextStyle(size: 24, weight: .semibold))
        ])

        let reading = ClueCard(header: "From evidence to a decision", content: [
            ContentBlock(kind: .markdown, text: """
            ## Start with the question
            A useful research note explains **why the material matters**, not just where it came from.

            Keep the evidence on the canvas. Use this reading view to tell the story without moving or resizing the original Card.

            ## A lightweight practice
            1. Capture a source and its context.
            2. Connect it to an observation.
            3. Write down what changed your mind.

            > The map shows the relationships. The note explains the reasoning.
            """),
            ContentBlock(kind: .link, text: "Explore Swift documentation", url: "https://www.swift.org/documentation/")
        ], details: [ContentBlock(kind: .markdown, text: "### Questions to revisit\n- What evidence would change this decision?\n- Which assumptions still need a test?")],
            position: MapPoint(x: 60, y: 80), width: 320,
            references: "Original sample writing. The linked public documentation is included only to demonstrate a named link.",
            isNote: true, automaticallySizesWidth: false)
        let notebook = ClueBoard(name: "Field notebook", cards: [
            reading,
            ClueCard(header: "Keep the source close", content: [
                ContentBlock(kind: .text, text: "References belong to the Card, but stay out of its visual preview. Keep source notes separate from the explanation.")
            ], position: MapPoint(x: 500, y: 80), isNote: true),
            ClueCard(header: "Review checklist", content: [
                ContentBlock(kind: .markdown, text: "- Is the question clear?\n- Can someone follow the evidence?\n- Is the next step explicit?")
            ], position: MapPoint(x: 500, y: 350), isNote: true)
        ], viewport: CanvasViewport(origin: MapPoint(x: 500, y: 300)))
        return WorkspaceDocument(selectedBoardID: research.id, boards: [research, workflow, notebook])
    }

}
