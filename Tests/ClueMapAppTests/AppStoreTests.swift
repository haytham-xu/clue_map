import AppKit
import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import ClueMap
import ClueMapCore

@Suite(.serialized)
@MainActor
struct AppStoreTests {
    @Test func mixedContentAndIndependentBoardsSurviveFlushAndReload() async throws {
        try await withStore { store, directory in
            let projectA = try #require(store.currentBoard?.id)
            store.renameBoard(projectA, name: "Project A")
            let asset = try store.assets.importImage(data: pngData())
            let cardID = try #require(store.createCard(blocks: [
                ContentBlock(kind: .text, text: "Original excerpt"),
                ContentBlock(kind: .link, text: "Source", url: "https://example.com"),
                ContentBlock(kind: .image, assetID: asset)
            ], header: "Mixed clue"))
            var card = try #require(store.currentBoard?.cards.first(where: { $0.id == cardID }))
            card.details = [ContentBlock(kind: .text, text: "Folded notes"),
                            ContentBlock(kind: .image, assetID: asset),
                            ContentBlock(kind: .link, url: "https://example.com/details")]
            store.saveCard(card)
            store.toggleDetails(cardID)
            store.updateViewport(CanvasViewport(origin: MapPoint(x: 72, y: 94), magnification: 0.85))
            store.createBoard(name: "Project B")
            let projectB = try #require(store.currentBoard?.id)
            _ = store.createCard(blocks: [ContentBlock(kind: .text, text: "Independent note")])
            store.selectBoard(projectA)
            await store.flush()

            let reopened = AppStore(directoryURL: directory)
            await reopened.load()
            #expect(reopened.isReady)
            #expect(reopened.workspace == store.workspace)
            #expect(reopened.currentBoard?.id == projectA)
            #expect(reopened.workspace.boards.first(where: { $0.id == projectB })?.cards.count == 1)
            #expect(reopened.currentBoard?.cards.first?.content.map(\.kind) == [.text, .link, .image])
            #expect(reopened.currentBoard?.cards.first?.details.map(\.kind) == [.text, .image, .link])
            #expect(reopened.currentBoard?.cards.first?.isDetailsExpanded == true)
            #expect(reopened.currentBoard?.viewport.magnification == 0.85)
            #expect(try Data(contentsOf: reopened.assets.url(for: asset)) == pngData())
            await reopened.flush()
        }
    }

    @Test func undoInProjectADoesNotRevertLaterProjectBChanges() async throws {
        try await withStore { store, _ in
            let projectA = try #require(store.currentBoard?.id)
            let cardID = try #require(store.createCard(header: "A"))
            let original = try #require(store.currentBoard?.cards.first?.position)
            store.undoManager.removeAllActions()
            let moved = MapPoint(x: original.x + 80, y: original.y + 35)
            store.moveCard(cardID, to: moved, final: false)
            store.moveCard(cardID, to: moved, final: true)
            store.createBoard(name: "Project B")
            let projectB = try #require(store.currentBoard?.id)
            _ = store.createCard(blocks: [ContentBlock(kind: .text, text: "Keep this edit")], header: "B")
            store.updateViewport(CanvasViewport(origin: MapPoint(x: 200, y: 100), magnification: 1.2))
            let untouchedB = try #require(store.currentBoard)

            store.selectBoard(projectA)
            store.undo()
            #expect(store.currentBoard?.cards.first?.position == original)
            #expect(store.workspace.boards.first(where: { $0.id == projectB }) == untouchedB)
            store.redo()
            #expect(store.currentBoard?.cards.first?.position == moved)
            #expect(store.workspace.boards.first(where: { $0.id == projectB }) == untouchedB)
        }
    }

    @Test func deletingAClueRemovesAndRestoresAllItsConnections() async throws {
        try await withStore { store, _ in
            let a = try #require(store.createCard(header: "A"))
            let b = try #require(store.createCard(header: "B"))
            let c = try #require(store.createCard(header: "C"))
            store.connect(a, from: .right, b, to: .left)
            store.connect(b, from: .bottom, c, to: .top)
            store.connect(a, from: .right, c, to: .left)
            let before = try #require(store.currentBoard)
            store.undoManager.removeAllActions()

            store.selectCard(b)
            store.deleteSelection()
            #expect(store.currentBoard?.cards.contains(where: { $0.id == b }) == false)
            #expect(store.currentBoard?.connections.count == 1)
            #expect(store.currentBoard?.connections.first?.connects(a, c) == true)
            store.undo()
            #expect(store.currentBoard == before)
            store.redo()
            #expect(store.currentBoard?.cards.contains(where: { $0.id == b }) == false)
            #expect(store.currentBoard?.connections.count == 1)
        }
    }

    @Test func oneDragGestureHasOneUndoStepAndKeepsCurrentViewport() async throws {
        try await withStore { store, _ in
            let id = try #require(store.createCard())
            let original = try #require(store.currentBoard?.cards.first?.position)
            store.undoManager.removeAllActions()
            store.moveCard(id, to: MapPoint(x: 300, y: 200), final: false)
            store.moveCard(id, to: MapPoint(x: 340, y: 230), final: false)
            store.moveCard(id, to: MapPoint(x: 380, y: 260), final: true)
            let viewport = CanvasViewport(origin: MapPoint(x: 144, y: 88), magnification: 0.75)
            store.updateViewport(viewport)

            store.undo()
            #expect(store.currentBoard?.cards.first?.position == original)
            #expect(store.currentBoard?.viewport == viewport)
            #expect(!store.undoManager.canUndo)
            #expect(store.undoManager.canRedo)
            store.redo()
            #expect(store.currentBoard?.cards.first?.position == MapPoint(x: 380, y: 260))
            #expect(store.currentBoard?.viewport == viewport)
        }
    }

    @Test func centeredBoardSupportsNegativeWorldPositions() async throws {
        try await withStore { store, directory in
            #expect(store.currentBoard?.viewport.origin == MapPoint(x: 0, y: 0))
            #expect(store.currentBoard?.viewport.isCentered == true)
            store.updateVisibleCenter(MapPoint(x: 0, y: 0))
            let id = try #require(store.createCard())
            let created = try #require(store.currentBoard?.cards.first)
            #expect(created.position.x < 0 && created.position.y < 0)
            let farAway = MapPoint(x: -12_000, y: -9_000)
            store.moveCard(id, to: farAway, final: true)
            await store.flush()
            let loaded = try #require(try await WorkspaceRepository(directoryURL: directory).load())
            #expect(loaded.boards.first?.cards.first?.position == farAway)
        }
    }

    @Test func connectionStylesPersistAndUndoWithoutAddingSemantics() async throws {
        try await withStore { store, directory in
            let a = try #require(store.createCard())
            let b = try #require(store.createCard())
            store.connect(a, from: .right, b, to: .left)
            let edge = try #require(store.currentBoard?.connections.first)
            store.setConnectionStyle(edge.id, style: .curve)
            #expect(store.currentBoard?.connections.first?.style == .curve)
            store.undo()
            #expect(store.currentBoard?.connections.first?.style == .polyline)
            store.redo()
            #expect(store.currentBoard?.connections.first?.style == .curve)
            await store.flush()
            let loaded = try #require(try await WorkspaceRepository(directoryURL: directory).load())
            #expect(loaded.boards.first?.connections.first?.style == .curve)
            #expect(loaded.boards.first?.connections.first?.connects(a, b) == true)
            #expect(loaded.boards.first?.connections.first?.aPort == .right)
            #expect(loaded.boards.first?.connections.first?.bPort == .left)
        }
    }

    @Test func userChosenPortsSurviveConnectionUndoRedoAndReload() async throws {
        try await withStore { store, directory in
            let a = try #require(store.createCard(header: "A"))
            let b = try #require(store.createCard(header: "B"))
            store.undoManager.removeAllActions()
            store.connect(a, from: .top, b, to: .bottom)
            let edge = try #require(store.currentBoard?.connections.first)
            #expect(edge.aPort == .top && edge.bPort == .bottom)
            #expect(store.selectedConnectionID == edge.id)

            store.undo()
            #expect(store.currentBoard?.connections.isEmpty == true)
            #expect(!store.undoManager.canUndo)
            store.redo()
            #expect(store.currentBoard?.connections.first == edge)
            await store.flush()

            let reopened = AppStore(directoryURL: directory)
            await reopened.load()
            #expect(reopened.currentBoard?.connections.first == edge)
            #expect(reopened.currentBoard?.connections.first?.hasBoundPorts == true)
            await reopened.flush()
        }
    }

    @Test func duplicateConnectionCannotReplaceEitherChosenPort() async throws {
        try await withStore { store, _ in
            let a = try #require(store.createCard())
            let b = try #require(store.createCard())
            store.connect(a, from: .right, b, to: .left)
            let edge = try #require(store.currentBoard?.connections.first)
            store.undoManager.removeAllActions()

            store.connect(a, from: .bottom, b, to: .top)
            store.connect(b, from: .bottom, a, to: .top)
            #expect(store.currentBoard?.connections == [edge])
            #expect(store.selectedConnectionID == edge.id)
            #expect(!store.undoManager.canUndo)
        }
    }

    @Test func addingConnectionsMovingCardsAndTogglingDetailsKeepsAllPortChoices() async throws {
        try await withStore { store, directory in
            let source = try #require(store.createCard(header: "Source"))
            let targets = try (0..<4).map { index in
                try #require(store.createCard(header: "Target \(index)"))
            }
            store.connect(source, from: .right, targets[0], to: .left)
            let first = try #require(store.currentBoard?.connections.first)
            for target in targets.dropFirst() {
                store.connect(source, from: .right, target, to: .left)
                #expect(store.currentBoard?.connections.first == first)
            }
            let before = try #require(store.currentBoard?.connections)
            store.moveCard(source, to: MapPoint(x: -800, y: 600), final: true)
            store.moveCard(targets[0], to: MapPoint(x: 200, y: -400), final: true)
            for id in [source, targets[0]] {
                store.toggleDetails(id)
                #expect(store.currentBoard?.connections == before)
                store.toggleDetails(id)
                #expect(store.currentBoard?.connections == before)
            }
            for edge in before {
                store.setConnectionStyle(edge.id, style: .curve)
            }
            let changed = try #require(store.currentBoard?.connections)
            #expect(changed.count == 4)
            #expect(changed.allSatisfy { $0.aPort == .right && $0.bPort == .left && $0.style == .curve })
            #expect(changed.map(\.id) == before.map(\.id))
            await store.flush()
            let loaded = try #require(try await WorkspaceRepository(directoryURL: directory).load())
            #expect(loaded.boards.first?.connections == changed)
        }
    }

    @Test func legacyConnectionUsesFreeAndCanSwitchToEditableAnchors() async throws {
        _ = NSApplication.shared
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let a = ClueCard(header: "A")
        let b = ClueCard(header: "B")
        let legacy = Connection(a: a.id, b: b.id, style: .straight)
        let board = ClueBoard(name: "Legacy", cards: [a, b], connections: [legacy])
        let document = WorkspaceDocument(schemaVersion: 2, selectedBoardID: board.id, boards: [board])
        let bytes = try JSONEncoder().encode(document)
        let documentURL = directory.appendingPathComponent(WorkspaceRepository.documentFileName)
        try bytes.write(to: documentURL)
        let store = AppStore(directoryURL: directory)
        await store.load()
        #expect(store.isReady)
        #expect(store.currentBoard?.connections.first == legacy)
        #expect(try Data(contentsOf: documentURL) == bytes)
        store.connect(a.id, from: .right, b.id, to: .left)
        #expect(store.currentBoard?.connections.first == legacy, "A duplicate gesture cannot silently bind a legacy relationship")
        #expect(!store.undoManager.canUndo)

        store.bindConnectionPorts(legacy.id, aPort: .bottom, bPort: .top)
        let bound = try #require(store.currentBoard?.connections.first)
        #expect(bound.id == legacy.id && bound.style == legacy.style)
        #expect(bound.aPort == .bottom && bound.bPort == .top)
        store.undo()
        #expect(store.currentBoard?.connections.first == legacy)
        store.redo()
        #expect(store.currentBoard?.connections.first == bound)
        store.undoManager.removeAllActions()
        store.bindConnectionPorts(legacy.id, aPort: .left, bPort: .right)
        let rebound = try #require(store.currentBoard?.connections.first)
        #expect(rebound.aPort == .left && rebound.bPort == .right && rebound.type == .anchored)
        #expect(store.undoManager.canUndo)
        await store.flush()
        let reopened = AppStore(directoryURL: directory)
        await reopened.load()
        #expect(reopened.currentBoard?.connections.first == rebound)
        await reopened.flush()
    }

    @Test func imageDataImportStaysInOriginatingBoardAfterImmediateSwitch() async throws {
        try await withStore { store, _ in
            let projectA = try #require(store.currentBoard?.id)
            store.createBoard(name: "Project B")
            let projectB = try #require(store.currentBoard?.id)
            store.selectBoard(projectA)
            store.updateVisibleCenter(MapPoint(x: 400, y: 300))
            store.importImageData(try pngData())
            // The main actor cannot start the import task until this test yields.
            // Switching immediately makes the destination race deterministic.
            store.selectBoard(projectB)
            store.updateVisibleCenter(MapPoint(x: 3_200, y: 1_800))
            try await waitUntil {
                store.workspace.boards.first(where: { $0.id == projectA })?.cards.first?.content.first?.assetID != nil
            }
            #expect(store.currentBoard?.id == projectB)
            #expect(store.currentBoard?.cards.isEmpty == true)
            #expect(store.selectedCardID == nil)
            #expect(store.errorMessage == nil)
            let imageCard = try #require(store.workspace.boards.first(where: { $0.id == projectA })?.cards.first)
            #expect(imageCard.header.isEmpty)
            #expect(imageCard.content.count == 1 && imageCard.content.first?.kind == .image)
            #expect(imageCard.content.first?.text.isEmpty == true)
            #expect(imageCard.details.isEmpty && !imageCard.isDetailsExpanded)
            #expect(imageCard.position.x < 900 && imageCard.position.y < 600, "Image placement must use the originating viewport, not Project B's new center")
        }
    }

    @Test func imageFileCreationHasNoGeneratedTitleOrCaptionAndAcceptsOptionalSections() async throws {
        try await withStore { store, directory in
            let file = directory.appendingPathComponent("source-image.png")
            try pngData().write(to: file)
            store.importImages([file])
            try await waitUntil { store.currentBoard?.cards.first?.content.first?.assetID != nil }
            var card = try #require(store.currentBoard?.cards.first)
            #expect(card.header.isEmpty && card.details.isEmpty)
            #expect(card.content.count == 1 && card.content[0].text.isEmpty)
            let content = card.content
            store.toggleDetails(card.id)
            #expect(store.currentBoard?.cards.first?.isDetailsExpanded == false)

            card.header = "Evidence"
            card.details = [ContentBlock(kind: .text, text: "An optional source")]
            store.saveCard(card)
            store.toggleDetails(card.id)
            #expect(store.currentBoard?.cards.first?.isDetailsExpanded == true)
            card.header = ""
            card.details = []
            store.saveCard(card)
            #expect(store.currentBoard?.cards.first?.isDetailsExpanded == false)
            await store.flush()
            let reopened = AppStore(directoryURL: directory)
            await reopened.load()
            let saved = try #require(reopened.currentBoard?.cards.first)
            #expect(saved.header.isEmpty && saved.details.isEmpty)
            #expect(saved.content == content)
            await reopened.flush()
        }
    }

    @Test func freeCreationAndFixedCreationPreferenceNeverInventOrReplacePins() async throws {
        try await withStore { store, directory in
            let a = try #require(store.createCard(header: "A"))
            let b = try #require(store.createCard(header: "B"))
            let c = try #require(store.createCard(header: "C"))
            store.newConnectionType = .free
            store.connect(a, from: .right, b, to: .bottom)
            let free = try #require(store.currentBoard?.connections.first)
            #expect(free.type == .free && free.aPort == nil && free.bPort == nil)
            #expect(free.appearance == .freeDefault && free.type == .free)
            store.undoManager.removeAllActions()
            store.newConnectionType = .anchored
            store.newConnectionStyle = .curve
            store.connect(b, from: .left, a, to: .top)
            #expect(store.currentBoard?.connections == [free])
            #expect(!store.undoManager.canUndo)
            store.connect(a, from: .top, c, to: .bottom)
            let fixed = try #require(store.currentBoard?.connections.last)
            #expect(fixed.style == .curve && fixed.aPort == .top && fixed.bPort == .bottom)
            #expect(fixed.appearance == .standard)
            await store.flush()
            let reopened = AppStore(directoryURL: directory)
            await reopened.load()
            #expect(reopened.currentBoard?.connections == [free, fixed])
            #expect(reopened.newConnectionStyle == .polyline)
            await reopened.flush()
        }
    }

    @Test func editorAppearanceAndTypeHaveOneUndoStepAndPreserveFixedPins() async throws {
        try await withStore { store, directory in
            let a = try #require(store.createCard(header: "A"))
            let b = try #require(store.createCard(header: "B"))
            store.connect(a, from: .top, b, to: .bottom)
            let original = try #require(store.currentBoard?.connections.first)
            store.undoManager.removeAllActions()
            var draft = original
            draft.type = .free
            draft.appearance = ConnectionAppearance(width: 4.5,
                color: ConnectionColor(red: 0.15, green: 0.4, blue: 0.8), opacity: 0.45, pattern: .longDashed)
            #expect(store.saveConnection(draft))
            #expect(store.currentBoard?.connections.first == draft)
            #expect(store.currentBoard?.connections.first?.aPort == .top)
            #expect(store.currentBoard?.connections.first?.bPort == .bottom)
            store.undo()
            #expect(store.currentBoard?.connections.first == original)
            #expect(!store.undoManager.canUndo)
            store.redo()
            #expect(store.currentBoard?.connections.first == draft)
            draft.type = .anchored
            draft.style = .curve
            #expect(store.saveConnection(draft))
            #expect(store.currentBoard?.connections.first?.appearance == draft.appearance)
            #expect(store.currentBoard?.connections.first?.aPort == .top)
            #expect(store.currentBoard?.connections.first?.bPort == .bottom)
            await store.flush()
            let reopened = AppStore(directoryURL: directory)
            await reopened.load()
            #expect(reopened.currentBoard?.connections.first == draft)
            await reopened.flush()
        }
    }

    @Test func freeCanSwitchToAnchoredAndBothExistingPortsCanBeEdited() async throws {
        try await withStore { store, directory in
            let a = try #require(store.createCard(header: "A"))
            let b = try #require(store.createCard(header: "B"))
            store.connectFreely(a, b)
            let original = try #require(store.currentBoard?.connections.first)
            store.undoManager.removeAllActions()
            #expect(store.updateConnection(original.id) { $0.type = .anchored })
            #expect(store.currentConnection?.aPort == .right && store.currentConnection?.bPort == .left)
            #expect(store.updateConnection(original.id) { $0.aPort = .bottom; $0.bPort = .top })
            let changed = try #require(store.currentConnection)
            #expect(changed.type == .anchored && changed.aPort == .bottom && changed.bPort == .top)
            store.undo()
            #expect(store.currentConnection?.aPort == .right && store.currentConnection?.bPort == .left)
            store.redo()
            #expect(store.currentConnection == changed)
            await store.flush()
            let loaded = try #require(try await WorkspaceRepository(directoryURL: directory).load())
            #expect(loaded.boards.first?.connections.first == changed)
        }
    }

    @Test func liveSliderChangesImmediatelyAndCollapsesIntoOneUndoStep() async throws {
        try await withStore { store, _ in
            let a = try #require(store.createCard(header: "A"))
            let b = try #require(store.createCard(header: "B"))
            store.connectFreely(a, b)
            let original = try #require(store.currentConnection)
            store.undoManager.removeAllActions()
            store.beginConnectionEdit(original.id, field: .width)
            for value in [2.0, 3.0, 4.0, 6.0] {
                #expect(store.updateConnection(original.id, field: .width) { $0.appearance.width = value })
                #expect(store.currentConnection?.appearance.width == value)
            }
            #expect(!store.undoManager.canUndo)
            store.closeConnectionInspector()
            #expect(!store.isConnectionInspectorVisible && store.selectedConnectionID == original.id)
            #expect(store.undoManager.canUndo)
            store.undo()
            #expect(store.currentConnection == original)
            #expect(!store.undoManager.canUndo)
            store.redo()
            #expect(store.currentConnection?.appearance.width == 6)
        }
    }

    @Test func switchingBoardsFinishesLiveEditAndPreservesOtherBoardEdits() async throws {
        try await withStore { store, _ in
            let projectA = try #require(store.currentBoard?.id)
            let a = try #require(store.createCard()), b = try #require(store.createCard())
            store.connectFreely(a, b)
            let edge = try #require(store.currentConnection)
            store.undoManager.removeAllActions()
            #expect(store.updateConnection(edge.id, field: .color) { $0.appearance.color = ConnectionColor(red: 0.1, green: 0.2, blue: 0.3) })
            store.createBoard(name: "Project B")
            _ = store.createCard(header: "Keep B")
            let projectB = try #require(store.currentBoard)
            store.selectBoard(projectA)
            store.undo()
            #expect(store.currentBoard?.connections.first == edge)
            #expect(store.workspace.boards.first { $0.id == projectB.id } == projectB)
        }
    }

    @Test func editorSavesToOwningBoardAndLeavesCurrentBoardIndependent() async throws {
        try await withStore { store, _ in
            let projectA = try #require(store.currentBoard?.id)
            let a = try #require(store.createCard(header: "A"))
            let b = try #require(store.createCard(header: "B"))
            store.connectFreely(a, b)
            var draft = try #require(store.currentBoard?.connections.first)
            draft.appearance.pattern = .dotted
            store.createBoard(name: "Project B")
            let projectB = try #require(store.currentBoard)
            #expect(store.saveConnection(draft))
            #expect(store.currentBoard == projectB)
            #expect(store.selectedConnectionID == nil)
            #expect(store.workspace.boards.first { $0.id == projectA }?.connections.first == draft)
        }
    }

    @Test func editorRejectsInvalidAppearanceAndChangedConnectionIdentity() async throws {
        try await withStore { store, _ in
            let a = try #require(store.createCard(header: "A"))
            let b = try #require(store.createCard(header: "B"))
            store.connectFreely(a, b)
            let original = try #require(store.currentBoard?.connections.first)
            store.undoManager.removeAllActions()
            var invalid = original
            invalid.appearance.opacity = 2
            #expect(!store.saveConnection(invalid))
            invalid = original
            invalid.appearance.width = .nan
            #expect(!store.saveConnection(invalid))
            invalid = original
            invalid.b = a
            #expect(!store.saveConnection(invalid))
            invalid = original
            invalid.id = UUID()
            #expect(!store.saveConnection(invalid))
            #expect(store.currentBoard?.connections.first == original)
            #expect(!store.undoManager.canUndo)
        }
    }

    @Test func imageFileImportTargetsOriginalCardAndKeepsManagedCopy() async throws {
        try await withStore { store, directory in
            let projectA = try #require(store.currentBoard?.id)
            let clue = try #require(store.createCard(blocks: [ContentBlock(kind: .text, text: "Keep text")]))
            let original = directory.appendingPathComponent("source.png")
            let bytes = try pngData()
            try bytes.write(to: original)
            store.createBoard(name: "Project B")
            let projectB = try #require(store.currentBoard?.id)
            store.selectBoard(projectA)
            store.importImages([original], at: MapPoint(x: 350, y: 250), into: clue)
            store.selectBoard(projectB)
            try await waitUntil {
                store.workspace.boards.first(where: { $0.id == projectA })?.cards.first?.content.contains(where: { $0.kind == .image }) == true
            }
            let a = try #require(store.workspace.boards.first(where: { $0.id == projectA }))
            #expect(a.cards.count == 1)
            #expect(a.cards[0].content.first?.text == "Keep text")
            let asset = try #require(a.cards[0].content.first(where: { $0.kind == .image })?.assetID)
            try FileManager.default.removeItem(at: original)
            #expect(try Data(contentsOf: store.assets.url(for: asset)) == bytes)
            #expect(store.currentBoard?.id == projectB)
            #expect(store.currentBoard?.cards.isEmpty == true)
            #expect(store.errorMessage == nil)
        }
    }

    @Test func editingCardUsesItsOwnerRatherThanCurrentBoard() async throws {
        try await withStore { store, _ in
            let projectA = try #require(store.currentBoard?.id)
            let id = try #require(store.createCard(header: "Original"))
            var draft = try #require(store.currentBoard?.cards.first(where: { $0.id == id }))
            draft.header = "Edited"
            draft.details = [ContentBlock(kind: .text, text: "Additional source")]
            store.createBoard(name: "Project B")
            let projectB = try #require(store.currentBoard?.id)
            store.saveCard(draft)

            let a = try #require(store.workspace.boards.first(where: { $0.id == projectA }))
            #expect(a.cards.first?.header == "Edited")
            #expect(a.cards.first?.details.first?.text == "Additional source")
            #expect(store.currentBoard?.id == projectB)
            #expect(store.currentBoard?.cards.isEmpty == true)
        }
    }

    @Test func failedLoadDoesNotStartAReplacementSaveLoop() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = WorkspaceRepository(directoryURL: directory)
        let corrupt = Data("{ invalid workspace".utf8)
        try corrupt.write(to: repository.documentURL)
        let store = AppStore(directoryURL: directory)
        await store.load()
        #expect(!store.isReady)
        #expect(store.errorMessage != nil)
        store.createBoard(name: "Must not replace existing data")
        await store.flush()
        #expect(store.workspace.boards.isEmpty)
        #expect(try Data(contentsOf: repository.documentURL) == corrupt)
    }

    private func withStore(_ operation: @MainActor (AppStore, URL) async throws -> Void) async throws {
        _ = NSApplication.shared
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppStore(directoryURL: directory)
        await store.load()
        store.newConnectionType = .anchored
        #expect(store.isReady)
        do {
            try await operation(store, directory)
            await store.flush()
        } catch {
            await store.flush()
            throw error
        }
    }

    private func temporaryDirectory() throws -> URL {
        let root = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.temporaryDirectory.appendingPathComponent("ClueMapAppTests", isDirectory: true)
        let directory = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func waitUntil(_ predicate: @MainActor () -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while !predicate(), clock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(predicate(), "The background image import should complete")
    }

    private func pngData() throws -> Data {
        let context = try #require(CGContext(data: nil, width: 80, height: 60, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.3, green: 0.6, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 80, height: 60))
        let image = try #require(context.makeImage())
        let output = try #require(CFDataCreateMutable(nil, 0))
        let destination = try #require(CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return output as Data
    }
}
