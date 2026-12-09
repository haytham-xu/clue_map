import AppKit
import ClueMapCore
import SwiftUI
import Testing
@testable import ClueMap

@Suite(.serialized) @MainActor struct CardInspectorTests {
    @Test func pastedCardMatchesNativeShellAndExpandedDetailsDimensions() async throws {
        try await fixture { store, host, window, board, surface in
            var card = board.cards[0]
            card.width = 257; card.height = 320; card.automaticallySizesWidth = false
            card.details = [ContentBlock(kind: .text, text: "Expanded details")]; card.isDetailsExpanded = true
            store.saveCard(card)
            store.resizeCard(card.id, width: 257, height: 320, final: true)
            store.toggleDetails(card.id); store.selectCard(card.id)
            try await settle(host)
            let shell = try #require(surface.canvas.cardBounds[card.id])
            let full = try #require(surface.canvas.fullCardBounds[card.id])
            let clipboard = NSPasteboard.withUniqueName(); defer { clipboard.releaseGlobally() }
            store.copySelection(to: clipboard)
            store.paste(at: MapPoint(x: -500, y: 180), from: clipboard)
            try await settle(host)
            let pastedID = try #require(store.selectedCardID)
            #expect(pastedID != card.id)
            #expect(surface.canvas.cardBounds[pastedID]?.size == shell.size)
            #expect(surface.canvas.fullCardBounds[pastedID]?.size == full.size)
        }
    }
    @Test func allCanvasEditorsUseOneWidthAndKeepTheCameraCenter() async throws {
        try await fixture { store, host, window, board, surface in
            let originalWidth = surface.bounds.width
            let center = surface.visibleWorldCenter
            let card = board.cards[0]
            try click(CGPoint(x: card.position.x + 80, y: card.position.y + 22), surface: surface, window: window)
            try await settle(host)
            #expect(store.editor == nil && !store.isCardInspectorVisible)
            store.inspectCard(card.id)
            try await settle(host)
            let width = surface.bounds.width
            #expect(abs(originalWidth - width - MainView.inspectorWidth - 1) < 1)
            #expect(surface.visibleWorldCenter == center)
            #expect(!NSApp.windows.contains { $0 !== window && $0.isVisible && $0.accessibilityLabel() == "Card editor" })
            #expect(views(NSButton.self, in: host).allSatisfy { $0.identifier?.rawValue != "clue-map-editor-done" && $0.identifier?.rawValue != "clue-map-editor-cancel" })
            #expect(views(NSButton.self, in: host).allSatisfy { $0.title != "Fit" && $0.title != "100%" })

            for frame in board.frames {
                let point = frame.shape == .text
                    ? CGPoint(x: frame.position.x + 30, y: frame.position.y + 20)
                    : CGPoint(x: frame.position.x + 40, y: frame.position.y)
                try click(point, surface: surface, window: window)
                store.editFrame(frame.id)
                try await settle(host)
                #expect(store.selectedFrameID == frame.id && store.isFrameInspectorVisible && store.editor == nil)
                #expect(surface.canvas.textFrameEditor == nil)
                #expect(surface.bounds.width == width && surface.visibleWorldCenter == center)
            }
            store.selectConnection(board.connections[0].id)
            try await settle(host)
            #expect(surface.bounds.width == width && surface.visibleWorldCenter == center)
            store.toggleReferencesInspector()
            try await settle(host)
            #expect(surface.bounds.width == width && surface.visibleWorldCenter == center)
            store.inspectCard(card.id)
            try await settle(host)
            #expect(!store.isReferencesInspectorVisible && surface.bounds.width == width)
            try #require(views(NSButton.self, in: host).first { $0.identifier?.rawValue == "clue-map-inspector-toggle" }).performClick(nil)
            try await settle(host)
            #expect(store.isInspectorPinned)
            store.clearSelection()
            try await settle(host)
            #expect(surface.bounds.width == width, "Pinned properties stay open without a selection")
            try #require(views(NSButton.self, in: host).first { $0.identifier?.rawValue == "clue-map-inspector-toggle" }).performClick(nil)
            try await settle(host)
            #expect(store.editor == nil && surface.bounds.width == originalWidth)
        }
    }

    @Test func fontControlsAutosaveAndChangeTheRenderedCanvasBeforeClosing() async throws {
        try await fixture { store, host, window, board, surface in
            let card = board.cards[0], reference = NoteID(boardID: board.id, cardID: board.cards[0].id)
            store.editCard(card.id)
            try await settle(host)
            let popup = try #require(NSApp.windows.first { $0.isVisible && $0.accessibilityLabel() == "Card editor" })
            let popupRoot = try #require(popup.contentView)
            let originalBounds = try #require(surface.canvas.cardBounds[card.id])
            let pixelBounds = CGRect(origin: surface.worldToView(originalBounds.origin), size: originalBounds.size)
            let originalPixels = try pixels(surface.canvas, in: pixelBounds)
            let sizeID = "clue-map-header-font-" + card.id.uuidString + "-size"
            #expect(!views(NSTextField.self, in: popupRoot).contains { $0.identifier?.rawValue == sizeID })
            #expect(pressAccessibleButton(in: popupRoot, label: "Font"))
            try await settle(host)
            let size = try #require(views(NSTextField.self, in: popupRoot).first { $0.identifier?.rawValue == sizeID })
            #expect(popup.makeFirstResponder(size))
            size.stringValue = "48"
            size.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: size))
            try await settle(host)
            #expect(store.editor?.id == card.id && store.card(for: reference)?.headerTextStyle?.size == 48)
            let enlarged = try #require(surface.canvas.cardBounds[card.id])
            #expect(enlarged.height > originalBounds.height + 20)
            #expect(try pixels(surface.canvas, in: pixelBounds) != originalPixels)
            #expect(views(NSTextField.self, in: popupRoot).first { $0.identifier?.rawValue == sizeID } === size)
            #expect(store.card(for: reference)?.position == card.position && store.card(for: reference)?.width == card.width)
            #expect(store.card(for: reference)?.isDetailsExpanded == card.isDetailsExpanded)

            let blockDisclosure = try #require(views(NSButton.self, in: popupRoot).first {
                $0.identifier?.rawValue == "clue-map-block-font-disclosure-" + card.content[0].id.uuidString
            })
            NSApp.sendAction(blockDisclosure.action!, to: blockDisclosure.target, from: blockDisclosure)
            try await settle(host)
            let bodySize = try #require(views(NSTextField.self, in: popupRoot).first {
                $0.identifier?.rawValue == "clue-map-block-font-" + card.content[0].id.uuidString + "-size"
            })
            bodySize.stringValue = "28"
            bodySize.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: bodySize))
            try await settle(host)
            #expect(store.card(for: reference)?.content[0].textStyle?.size == 28)
            #expect((surface.canvas.cardBounds[card.id]?.height ?? 0) > enlarged.height)
            store.closeCardInspector()
            try await settle(host)
            #expect(store.card(for: reference)?.headerTextStyle?.size == 48 && store.card(for: reference)?.content[0].textStyle?.size == 28)
            await store.flush()
            let saved = try #require(await store.repository.load())
            #expect(saved.boards[0].cards[0].headerTextStyle?.size == 48 && saved.boards[0].cards[0].content[0].textStyle?.size == 28)
            store.undo()
            try await settle(host)
            #expect(store.card(for: reference)?.headerTextStyle == nil && store.card(for: reference)?.content == card.content)
        }
    }

    @Test func directEditingAndContextMenusIgnoreLegacyClickSettings() async throws {
        try await fixture { store, host, window, board, surface in
            let card = board.cards[0], text = board.frames[1]
            for trigger in [CardEditTrigger.singleClick, .doubleClick, .rightClick] {
                store.cardEditTrigger = trigger
                for (id, point, isCard) in [
                    (card.id, CGPoint(x: card.position.x + 80, y: card.position.y + 22), true),
                    (text.id, CGPoint(x: text.position.x + 30, y: text.position.y + 20), false),
                    (board.frames[0].id, CGPoint(x: board.frames[0].position.x + 40, y: board.frames[0].position.y), false)
                ] {
                    store.clearSelection()
                    try await settle(host)
                    try click(point, surface: surface, window: window)
                    try await settle(host)
                    #expect(store.editor == nil && !store.isFrameInspectorVisible)
                    let event = try #require(NSEvent.mouseEvent(with: .rightMouseDown,
                        location: surface.canvas.convert(surface.worldToView(point), to: nil), modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
                    let menu = try #require(surface.canvas.menu(for: event))
                    #expect(menu.items.contains { $0.title == "Open properties" })
                    #expect(menu.items.contains { $0.title == "Bring to Front" })
                    #expect(store.editor == nil && !store.isFrameInspectorVisible)
                    try click(point, surface: surface, window: window, clicks: 2)
                    try await settle(host)
                    if isCard { #expect(store.editor?.id == id) }
                    else if id == text.id {
                        #expect(surface.canvas.editingTextFrameID == id && !store.isFrameInspectorVisible)
                        surface.canvas.finishEditingTextFrame(save: true)
                    } else { #expect(store.selectedFrameID == id && store.isFrameInspectorVisible) }
                }
                store.clearSelection()
                try await settle(host)
                let edge = board.connections[0]
                let path = try #require(surface.canvas.connectionPath(for: edge.id))
                let samples = path.sampledPoints(stepsPerCurve: 60)
                let candidates = zip(samples, samples.dropFirst()).flatMap { a, b in
                    (1..<10).map { index in
                        let fraction = CGFloat(index) / 10
                        return CGPoint(x: a.x + (b.x - a.x) * fraction, y: a.y + (b.y - a.y) * fraction)
                    }
                }
                let point = try #require(candidates.first { point in
                    !surface.canvas.nodeBounds.values.contains { $0.insetBy(dx: -20, dy: -20).contains(point) }
                })
                try click(point, surface: surface, window: window)
                try await settle(host)
                #expect(store.selectedConnectionID == edge.id && !store.isConnectionInspectorVisible)
                let event = try #require(NSEvent.mouseEvent(with: .rightMouseDown,
                    location: surface.canvas.convert(surface.worldToView(point), to: nil), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
                let menu = try #require(surface.canvas.menu(for: event))
                let properties = try #require(menu.items.first { $0.title == "Open properties" })
                #expect(!store.isConnectionInspectorVisible)
                NSApp.sendAction(try #require(properties.action), to: properties.target, from: properties)
                try await settle(host)
                #expect(store.selectedConnectionID == edge.id && store.isConnectionInspectorVisible)
            }
        }
    }

    @Test func standaloneTextHasOnlyTextPropertiesAndUpdatesCanvasLive() async throws {
        try await fixture { store, host, window, board, surface in
            let text = board.frames[1]
            store.editFrame(text.id)
            try await settle(host)
            #expect(views(NSButton.self, in: host).contains { $0.identifier?.rawValue == "clue-map-text-close" })
            #expect(!views(NSButton.self, in: host).contains { $0.identifier?.rawValue == "clue-map-frame-close" })
            #expect(!views(NSTextField.self, in: host).contains {
                $0.identifier?.rawValue == "clue-map-frame-title" || $0.identifier?.rawValue.hasPrefix("clue-map-frame-name-font") == true
            })
            #expect(!views(NSPopUpButton.self, in: host).contains {
                $0.itemTitles.contains("Rectangle") || $0.itemTitles.contains("Diamond")
            })
            #expect(surface.canvas.frameTitleBounds(for: text.id) == nil)
            let content = try #require(views(GrowingNoteTextEditor.GrowingTextView.self, in: host).first {
                $0.identifier?.rawValue == "clue-map-text-content-" + text.id.uuidString
            })
            #expect(content.font?.pointSize == 16 && content.accessibilityLabel() == "Text content")
            let before = try pixels(surface.canvas, in: CGRect(origin: surface.worldToView(CGPoint(x: text.position.x, y: text.position.y)),
                size: CGSize(width: text.width, height: text.height)))
            #expect(window.makeFirstResponder(content))
            content.insertText(" updated", replacementRange: NSRange(location: (content.string as NSString).length, length: 0))
            let selection = content.selectedRange()
            try await settle(host)
            let size = try #require(views(NSTextField.self, in: host).first { $0.identifier?.rawValue == "clue-map-text-font-size" })
            size.stringValue = "30"
            size.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: size))
            try await settle(host)
            #expect(store.currentFrame?.text == "Standalone text updated" && store.currentFrame?.textStyle?.size == 30)
            #expect(content.font?.pointSize == 30 && content.selectedRange() == selection)
            #expect(content === views(GrowingNoteTextEditor.GrowingTextView.self, in: host).first {
                $0.identifier?.rawValue == "clue-map-text-content-" + text.id.uuidString
            })
            #expect(try pixels(surface.canvas, in: CGRect(origin: surface.worldToView(CGPoint(x: text.position.x, y: text.position.y)),
                size: CGSize(width: text.width, height: text.height))) != before)
            #expect(store.currentFrame?.position == text.position && store.currentFrame?.width == text.width)
            #expect(store.currentFrame?.title == text.title && store.currentFrame?.shape == .text)
            store.closeFrameInspector()
            try await settle(host)
            await store.flush()
            let saved = try #require(await store.repository.load())
            #expect(saved.boards[0].frames[1].text == "Standalone text updated" && saved.boards[0].frames[1].textStyle?.size == 30)
        }
    }

    @Test func siblingGhostCreationKeepsTheOriginalParentAndCanvasCamera() async throws {
        try await fixture { store, host, window, board, surface in
            let parentID = try #require(store.createPresetFrame(at: MapPoint(x: -80, y: 0)))
            try await settle(host)
            for inspectorOpen in [true, false] {
                if !inspectorOpen { store.closeFrameInspector(); try await settle(host) }
                surface.setZoom(0.8); surface.focus(center: MapPoint(x: 25, y: 40))
                try await settle(host)
                let viewport = surface.cameraViewport
                let parent = try #require(surface.canvas.frameBounds[parentID])
                let pixel = surface.worldToView(parent.origin)
                surface.canvas.mouseMoved(with: try #require(NSEvent.mouseEvent(with: .mouseMoved,
                    location: surface.canvas.convert(surface.worldToView(CGPoint(x: parent.midX, y: parent.midY)), to: nil),
                    modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 1, clickCount: 0, pressure: 0)))
                let first = try #require(surface.canvas.linkedFrameGhostRects(for: parentID).first { $0.side == .right })
                try click(CGPoint(x: first.rectangle.midX, y: first.rectangle.midY), surface: surface, window: window)
                try await settle(host)
                #expect(surface.cameraViewport == viewport)
                #expect(surface.worldToView(parent.origin) == pixel)
                #expect(surface.canvas.hoveredNodeID == parentID)
                surface.canvas.mouseMoved(with: try #require(NSEvent.mouseEvent(with: .mouseMoved,
                    location: surface.canvas.convert(surface.worldToView(CGPoint(x: first.rectangle.midX, y: first.rectangle.midY)), to: nil),
                    modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 1, clickCount: 0, pressure: 0)))
                #expect(surface.canvas.hoveredNodeID == parentID, "Moving over the new sibling must not change its origin")
                let siblings = surface.canvas.linkedFrameGhostRects(for: parentID).filter { $0.side == .right }
                #expect(siblings.count == 2 && siblings.allSatisfy { !$0.rectangle.intersects(first.rectangle) })
                let next = try #require(siblings.first)
                try click(CGPoint(x: next.rectangle.midX, y: next.rectangle.midY), surface: surface, window: window)
                try await settle(host)
                #expect(surface.cameraViewport == viewport && surface.worldToView(parent.origin) == pixel)
                let edges = try #require(store.currentBoard?.connections.suffix(2))
                #expect(edges.allSatisfy { $0.a == parentID && $0.type == .free })
                #expect(surface.canvas.hoveredNodeID == parentID)
                store.undo(); store.undo()
                try await settle(host)
            }
        }
    }

    @Test(arguments: ConnectionPort.allCases)
    func cardGhostsCreateLinkedSiblingsWithoutChangingCamera(side: ConnectionPort) async throws {
        try await fixture { store, host, window, board, surface in
            let parent = board.cards[1]
            for inspectorOpen in [false, true] {
                if inspectorOpen { store.inspectCard(parent.id) } else { store.closeProperties() }
                try await settle(host)
                surface.setZoom(0.65)
                let viewport = surface.cameraViewport
                let bounds = try #require(surface.canvas.cardBounds[parent.id])
                let pixel = surface.worldToView(bounds.origin)
                surface.canvas.mouseMoved(with: try #require(NSEvent.mouseEvent(with: .mouseMoved,
                    location: surface.canvas.convert(surface.worldToView(CGPoint(x: bounds.midX, y: bounds.midY)), to: nil),
                    modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 1, clickCount: 0, pressure: 0)))
                let ghost = try #require(surface.canvas.linkedCardGhostRects(for: parent.id).first { $0.side == side })
                try click(CGPoint(x: ghost.rectangle.midX, y: ghost.rectangle.midY), surface: surface, window: window)
                try await settle(host)
                #expect(store.currentBoard?.cards.count == board.cards.count + 1)
                let child = try #require(store.currentBoard?.cards.last)
                #expect(child.position == MapPoint(x: ghost.rectangle.minX, y: ghost.rectangle.minY))
                #expect(child.header.isEmpty && child.width == ghost.rectangle.width && child.height == ghost.rectangle.height && !child.automaticallySizesWidth)
                #expect(!child.isNote && child.content.isEmpty && child.details.isEmpty)
                #expect(store.editor?.id == child.id && store.isCardInspectorVisible == inspectorOpen)
                #expect(surface.cameraViewport == viewport && surface.worldToView(bounds.origin) == pixel)
                #expect(surface.canvas.hoveredNodeID == parent.id)
                store.closeCardPopup()
                try await settle(host)
                let siblings = surface.canvas.linkedCardGhostRects(for: parent.id).filter { $0.side == side }
                #expect(siblings.count == 2)
                let childBounds = try #require(surface.canvas.cardBounds[child.id])
                #expect(siblings.allSatisfy { !$0.rectangle.intersects(childBounds) })
                let next = try #require(siblings.first)
                try click(CGPoint(x: next.rectangle.midX, y: next.rectangle.midY), surface: surface, window: window)
                try await settle(host)
                #expect(store.currentBoard?.connections.suffix(2).allSatisfy { $0.a == parent.id && $0.type == .free } == true)
                #expect(surface.cameraViewport == viewport && surface.worldToView(bounds.origin) == pixel)
                store.closeCardPopup()
                try await settle(host)
                store.undo(); store.undo()
                try await settle(host)
                #expect(store.currentBoard?.cards == board.cards && store.currentBoard?.connections == board.connections)
            }
        }
    }

    @Test func filledFramesEditInlineAndTemporaryPropertiesDismissOutside() async throws {
        try await fixture { store, host, window, board, surface in
            let id = try #require(store.createPresetFrame(at: MapPoint(x: -80, y: 180)))
            store.updateFrame(id) { $0.title = "Legacy name retained but hidden" }
            store.closeProperties()
            try await settle(host)
            let frame = try #require(store.currentFrame)
            let point = CGPoint(x: frame.position.x + frame.width / 2, y: frame.position.y + frame.height / 2)
            try click(point, surface: surface, window: window)
            try await settle(host)
            let bounds = try #require(surface.canvas.frameBounds[id])
            let outline = CGRect(origin: surface.worldToView(bounds.origin),
                size: CGSize(width: 12, height: bounds.height))
            let outlineBeforeEditing = try pixels(surface.canvas, in: outline)
            try click(point, surface: surface, window: window, clicks: 2)
            try await settle(host)
            #expect(surface.canvas.editingTextFrameID == id && !store.isFrameInspectorVisible)
            let editor = try #require(surface.canvas.textFrameEditor)
            #expect(!editor.drawsBackground && !editor.contentView.drawsBackground && !editor.textView.drawsBackground)
            #expect((editor.layer?.borderWidth ?? 0) == 0)
            #expect(try pixels(surface.canvas, in: outline) == outlineBeforeEditing,
                "Inline editing must preserve the filled Frame's visible border and rounded corners")
            editor.textView.string = "Inline filled frame"
            surface.canvas.finishEditingTextFrame(save: true)
            #expect(store.currentFrame?.text == "Inline filled frame")
            #expect(surface.canvas.frameTitleBounds(for: id) == nil)
            let event = try #require(NSEvent.mouseEvent(with: .rightMouseDown,
                location: surface.canvas.convert(surface.worldToView(point), to: nil), modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            let menu = try #require(surface.canvas.menu(for: event))
            #expect(!store.isFrameInspectorVisible)
            let properties = try #require(menu.items.first { $0.title == "Open properties" })
            NSApp.sendAction(try #require(properties.action), to: properties.target, from: properties)
            try await settle(host)
            #expect(store.isFrameInspectorVisible && !store.isInspectorPinned)
            #expect(!views(NSTextField.self, in: host).contains { $0.identifier?.rawValue == "clue-map-frame-title" })
            try click(CGPoint(x: -450, y: 320), surface: surface, window: window)
            try await settle(host)
            #expect(!store.isFrameInspectorVisible && !store.isInspectorPinned)
            #expect(store.currentBoard?.frames.first { $0.id == id }?.title == "Legacy name retained but hidden")
        }
    }

    @Test func popupAndLayoutShareDraftWithoutLosingEditsWhenEitherCloses() async throws {
        try await fixture { store, host, window, board, surface in
            let card = board.cards[0], reference = NoteID(boardID: board.id, cardID: board.cards[0].id)
            store.inspectCard(card.id)
            store.editCard(card.id)
            try await settle(host)
            let popup = try #require(NSApp.windows.first { $0.isVisible && $0.accessibilityLabel() == "Card editor" })
            let root = try #require(popup.contentView)
            #expect(views(NSTextField.self, in: root).allSatisfy { $0.identifier?.rawValue != "clue-map-editor-width" })
            #expect(views(NSButton.self, in: root).allSatisfy {
                $0.identifier?.rawValue != "clue-map-editor-done" && $0.identifier?.rawValue != "clue-map-editor-cancel"
            })
            let session = CardDraftSession.reusable(card: card, namespace: store.noteNamespace(for: reference),
                reportError: { _ in }, location: reference,
                editorSave: { store.saveEditorDraft($0, draft: $1, destinationBoardID: $2, final: $3, geometryEdits: $4) },
                save: { store.saveCard($0, in: board.id) })
            session.draft.header = "Popup autosave"
            try await settle(host)
            #expect(store.card(for: reference)?.header == "Popup autosave")
            store.closeCardPopup()
            try await settle(host)
            #expect(store.isCardInspectorVisible)
            #expect(session.updateGeometry(.width, value: 310))
            try await settle(host)
            #expect(store.card(for: reference)?.width == 310)
            #expect(store.card(for: reference)?.header == "Popup autosave")
            store.closeProperties()
            try await settle(host)
            await store.flush()
            let saved = try #require(await store.repository.load())
            #expect(saved.boards[0].cards[0].header == "Popup autosave" && saved.boards[0].cards[0].width == 310)
        }
    }

    private func fixture(_ work: @MainActor (AppStore, NSHostingView<MainView>, NSWindow, ClueBoard, ClueCanvasScrollView) async throws -> Void) async throws {
        _ = NSApplication.shared
        let base = ProcessInfo.processInfo.environment["CLUE_MAP_TEST_ROOT"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory
        let directory = base.appendingPathComponent(UUID().uuidString)
        let card = ClueCard(header: "Live title", content: [ContentBlock(kind: .text, text: String(repeating: "Readable evidence. ", count: 10))],
            position: MapPoint(x: -340, y: -180), width: 240, automaticallySizesWidth: false)
        let peer = ClueCard(header: "Peer", position: MapPoint(x: 170, y: 180), width: 180, automaticallySizesWidth: false)
        let frames = [ClueFrame(position: MapPoint(x: 50, y: -220), width: 220, height: 150),
                      ClueFrame(position: MapPoint(x: 50, y: 20), width: 220, height: 60, shape: .text, text: "Standalone text")]
        let board = ClueBoard(name: "Inspector", cards: [card, peer],
            connections: [Connection(a: card.id, b: peer.id, type: .free)], frames: frames)
        try await WorkspaceRepository(directoryURL: directory).save(WorkspaceDocument(selectedBoardID: board.id, boards: [board]))
        let store = AppStore(directoryURL: directory, preferences: nil)
        await store.load()
        let host = NSHostingView(rootView: MainView(store: store))
        let window = NSWindow(contentRect: CGRect(x: -10_000, y: -10_000, width: 1400, height: 900),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        defer { store.clearSelection(); window.close() }
        try await settle(host)
        let surface = try #require(views(ClueCanvasScrollView.self, in: host).first)
        try await work(store, host, window, board, surface)
        await store.flush()
        try FileManager.default.removeItem(at: directory)
    }

    private func click(_ point: CGPoint, surface: ClueCanvasScrollView, window: NSWindow, clicks: Int = 1) throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(with: type, location: surface.canvas.convert(surface.worldToView(point), to: nil),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: clicks, pressure: 1))
            if type == .leftMouseDown { surface.canvas.mouseDown(with: event) }
            else { surface.canvas.mouseUp(with: event) }
        }
    }
    private func settle(_ view: NSView) async throws {
        view.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(100)); view.layoutSubtreeIfNeeded()
    }
    private func views<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        ((view as? T).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) }
    }
    private func pixels(_ view: NSView, in rectangle: CGRect) throws -> Data {
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: rectangle))
        view.cacheDisplay(in: rectangle, to: bitmap)
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }

    private func pressAccessibleButton(in view: NSView, label: String) -> Bool {
        if let button = views(NSButton.self, in: view).first(where: { $0.title == label || $0.accessibilityLabel() == label }) {
            // Avoid NSButton's tracking loop inside Swift Testing's async main
            // queue drain. The app smoke exercises the actual native click.
            guard let action = button.action else { return false }
            return NSApp.sendAction(action, to: button.target, from: button)
        }
        let labelSelector = NSSelectorFromString("accessibilityLabel")
        let childrenSelector = NSSelectorFromString("accessibilityChildren")
        let pressSelector = NSSelectorFromString("accessibilityPerformPress")
        func visit(_ object: NSObject, depth: Int) -> Bool {
            guard depth < 24 else { return false }
            if object.responds(to: labelSelector), object.perform(labelSelector)?.takeUnretainedValue() as? String == label,
               object.responds(to: pressSelector) {
                _ = object.perform(pressSelector); return true
            }
            if object.responds(to: childrenSelector), let children = object.perform(childrenSelector)?.takeUnretainedValue() as? [NSObject] {
                for child in children { if visit(child, depth: depth + 1) { return true } }
            }
            return false
        }
        return visit(view, depth: 0)
    }
}
