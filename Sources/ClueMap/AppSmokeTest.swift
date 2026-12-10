import AppKit
import AVFoundation
import AVKit
import Carbon
import ClueMapCore
import Darwin
import Foundation

/// Opt-in integration verification with an explicit, isolated data directory.
@MainActor
enum AppSmokeTest {
    static func run(store: AppStore, reportURL: URL) async {
        if ProcessInfo.processInfo.arguments.contains("--smoke-test-details-layer") {
            await runDetailsLayerChecks(store: store, reportURL: reportURL)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--smoke-test-workspace-interface") {
            await runWorkspaceInterfaceChecks(store: store, reportURL: reportURL)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--smoke-test-search-height") {
            await runSearchAndHeightChecks(store: store, reportURL: reportURL)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--smoke-test-native-input") {
            await runNativeInputChecks(store: store, reportURL: reportURL)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--smoke-test-settings-layout") {
            await runSettingsLayoutChecks(store: store, reportURL: reportURL)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--smoke-test-canvas-productivity") {
            await runCanvasProductivityChecks(store: store, reportURL: reportURL)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--smoke-test-exchange") {
            await runExchangeChecks(store: store, reportURL: reportURL)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--smoke-test-card-ghosts") {
            await runCardGhostChecks(store: store, reportURL: reportURL)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--smoke-test-showcase") {
            await runShowcaseCapture(store: store, reportURL: reportURL)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--smoke-test-direct-editing") {
            await runDirectEditingChecks(store: store, reportURL: reportURL)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--smoke-test-frame-preset") {
            await runFramePresetChecks(store: store, reportURL: reportURL)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--smoke-test-typography") {
            await runTypographyChecks(store: store, reportURL: reportURL)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--smoke-test-templates") {
            await runTemplateChecks(store: store, reportURL: reportURL)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--smoke-test-interactions") {
            await runInteractionChecks(store: store, reportURL: reportURL)
            return
        }
        store.cardEditTrigger = .doubleClick
        if ProcessInfo.processInfo.arguments.contains("--smoke-test-workspace") {
            await runWorkspaceChecks(store: store, reportURL: reportURL)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--smoke-test-folders") {
            await runFolderChecks(store: store, reportURL: reportURL)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--smoke-test-notes") {
            await runNotesChecks(store: store, reportURL: reportURL)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--smoke-test-previews") {
            await runPreviewChecks(store: store, reportURL: reportURL)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("--smoke-test-editor") {
            await runEditorChecks(store: store, reportURL: reportURL)
            return
        }
        var checks: [String: Bool] = [:]
        var messages: [String] = []
        var metrics: [String: Double] = [:]
        do {
            try FileManager.default.createDirectory(at: reportURL, withIntermediateDirectories: true)
            guard store.isReady, let first = store.currentBoard, let card = first.cards.first else {
                throw SmokeError("Demo workspace did not load")
            }
            store.newConnectionType = .anchored
            await settle()
            try screenshot(to: reportURL.appendingPathComponent("clue-map-board.png"))
            checks["rendered_main_window"] = NSApp.windows.contains { $0.isVisible && $0.contentView != nil }
            let originalPoint = card.position
            guard let window = NSApp.windows.first(where: { $0.isVisible }), let root = window.contentView,
                  let canvasView = findCanvas(in: root), let initialBounds = canvasView.canvas.cardBounds[card.id] else {
                throw SmokeError("Native canvas did not contain the rendered card")
            }
            let canvas = canvasView.canvas
            let start = CGPoint(x: initialBounds.minX + 90, y: initialBounds.minY + 22)
            let end = CGPoint(x: start.x + 48, y: start.y + 32)
            guard let handle = canvas.hitTest(canvasView.worldToView(start)) else { throw SmokeError("No native header hit target") }
            checks["header_drag_hit_target"] = NSStringFromClass(type(of: handle)).contains("CardDragHandleView")
            handle.mouseDown(with: try mouse(.leftMouseDown, at: start, viewport: canvasView, window: window))
            handle.mouseDragged(with: try mouse(.leftMouseDragged, at: end, viewport: canvasView, window: window))
            handle.mouseUp(with: try mouse(.leftMouseUp, at: end, viewport: canvasView, window: window))
            checks["card_move"] = store.currentBoard?.cards.first?.position != originalPoint
            store.undo()
            checks["move_undo"] = store.currentBoard?.cards.first?.position == originalPoint
            await settle()
            let initialPorts = ConnectionPort.allCases.compactMap { canvas.portPoint(for: card.id, port: $0) }
            let initialEndpoints = canvas.routedLines.mapValues { [$0.first, $0.last] }
            let disclosureID = "clue-map-disclosure-" + card.id.uuidString
            guard let disclosure = findButton(in: canvas, identifier: disclosureID) else { throw SmokeError("No native details button") }
            let clickPoint = disclosure.convert(CGPoint(x: disclosure.bounds.midX, y: disclosure.bounds.midY), to: canvas)
            checks["details_click_hit_target"] = canvas.hitTest(clickPoint) is NSButton
            disclosure.performClick(nil)
            checks["details_expanded"] = store.currentBoard?.cards.first?.isDetailsExpanded == true
            await settle()
            checks["details_resize_native_view"] = (canvas.fullCardBounds[card.id]?.height ?? 0) > initialBounds.height
            checks["details_keep_shell_bounds"] = canvas.cardBounds[card.id] == initialBounds
            checks["details_keep_all_four_ports"] = ConnectionPort.allCases.compactMap { canvas.portPoint(for: card.id, port: $0) } == initialPorts
            checks["details_keep_line_endpoints"] = canvas.routedLines.mapValues { [$0.first, $0.last] } == initialEndpoints
            checks["details_bottom_port_clear_gap"] = (canvas.detailsBounds[card.id]?.minY ?? 0) > initialBounds.maxY + 12
            checks["native_routed_lines"] = canvas.routedLines.count == first.connections.count
            checks["native_endpoints_match_chosen_ports"] = endpointsMatch(canvas: canvas, board: first)
            try screenshot(to: reportURL.appendingPathComponent("clue-map-details.png"))
            findButton(in: canvas, identifier: disclosureID)?.performClick(nil)
            await settle()
            checks["details_clicked_closed"] = store.currentBoard?.cards.first?.isDetailsExpanded == false
            if first.cards.count >= 3 {
                let source = first.cards[1].id, target = first.cards[2].id
                store.selectCard(source)
                await settle()
                if let from = canvas.portPoint(for: source, port: .right),
                   let to = canvas.portPoint(for: target, port: .left), let targetRect = canvas.cardBounds[target] {
                    if !canvas.bounds.contains(canvasView.worldToView(from)) || !canvas.bounds.contains(canvasView.worldToView(to)) {
                        canvasView.setZoom(0.7)
                        canvasView.focus(center: MapPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2))
                        await settle()
                    }
                    let endpointsBeforeConnect = canvas.routedLines.mapValues { [$0.first, $0.last] }
                    let bodyPoint = CGPoint(x: targetRect.midX, y: targetRect.minY + 24)
                    checks["source_dot_native_hit_target"] = canvas.hitTest(canvasView.worldToView(from)) === canvas
                    canvas.mouseDown(with: try mouse(.leftMouseDown, at: from, viewport: canvasView, window: window))
                    canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: bodyPoint, viewport: canvasView, window: window))
                    canvas.mouseUp(with: try mouse(.leftMouseUp, at: bodyPoint, viewport: canvasView, window: window))
                    checks["body_drop_does_not_choose_target_port"] = store.currentBoard?.connections.contains { $0.connects(source, target) } == false
                    canvas.mouseDown(with: try mouse(.leftMouseDown, at: to, viewport: canvasView, window: window))
                    canvas.mouseUp(with: try mouse(.leftMouseUp, at: to, viewport: canvasView, window: window))
                    checks["native_connect_gesture"] = store.currentBoard?.connections.contains { $0.connects(source, target) } == true
                    let created = store.currentBoard?.connections.first { $0.connects(source, target) }
                    checks["native_gesture_binds_both_chosen_ports"] = created?.a == source && created?.aPort == .right && created?.bPort == .left
                    await settle()
                    checks["new_connection_keeps_existing_endpoints"] = first.connections.allSatisfy { canvas.routedLines[$0.id].map { [$0.first, $0.last] } == endpointsBeforeConnect[$0.id] }
                    store.undo()
                }
            }
            await settle()
            let center = CGPoint(x: canvasView.bounds.midX + 70, y: canvasView.bounds.midY - 30)
            let anchoredWorld = canvasView.viewToWorld(center)
            canvasView.setZoom(1.2, anchoredAtViewPoint: center)
            await settle()
            checks["native_magnification"] = abs((store.currentBoard?.viewport.magnification ?? 0) - 1.2) < 0.01
            let afterZoom = canvasView.viewToWorld(center)
            checks["zoom_anchor_stable"] = hypot(afterZoom.x - anchoredWorld.x, afterZoom.y - anchoredWorld.y) < 0.1
            canvasView.setZoom(2)
            if let rect = canvas.cardBounds[card.id] { canvasView.focus(center: MapPoint(x: rect.midX, y: rect.midY)) }
            await settle()
            try screenshot(to: reportURL.appendingPathComponent("clue-map-zoom-2x.png"))
            checks["zoom_two_x_layout"] = abs(canvasView.cameraViewport.magnification - 2) < 0.01
            canvasView.setZoom(1)
            canvasView.focus(center: first.viewport.origin)
            await settle()
            if let second = store.workspace.boards.first(where: { $0.id != first.id }) {
                store.selectBoard(second.id)
                await settle()
                checks["native_board_switch"] = canvas.board?.id == second.id
                    && Set(canvas.cardBounds.keys) == Set(second.cards.map(\.id))
                let before = store.currentBoard?.cards.count ?? 0
                if let newID = store.createCard(blocks: [ContentBlock(kind: .text, text: "integration check")]) {
                    store.selectCard(newID)
                    store.deleteSelection()
                    store.undo()
                    checks["delete_undo"] = store.currentBoard?.cards.contains(where: { $0.id == newID }) == true
                    store.undo()
                }
                checks["board_independence"] = store.workspace.boards.first(where: { $0.id == first.id })?.cards.count == first.cards.count
                    && store.currentBoard?.cards.count == before
                store.selectBoard(first.id)
            }
            if let edge = first.connections.first {
                store.selectConnection(edge.id)
                for style in ConnectionStyle.allCases {
                    store.setConnectionStyle(edge.id, style: style)
                    await settle()
                    checks["style_" + style.rawValue] = store.currentBoard?.connections.first(where: { $0.id == edge.id })?.style == style
                    checks["style_ports_" + style.rawValue] = store.currentBoard.map { endpointsMatch(canvas: canvas, board: $0) } ?? false
                    try screenshot(to: reportURL.appendingPathComponent("clue-map-style-" + style.rawValue + ".png"))
                }
                store.setConnectionStyle(edge.id, style: .polyline)
                store.clearSelection()
            }
            store.createBoard(name: "Camera check")
            await settle()
            checks["new_board_camera_center"] = hypot(canvasView.visibleWorldCenter.x, canvasView.visibleWorldCenter.y) < 0.1
            if let id = store.createCard(header: "Centered card") {
                await settle()
                if let rect = canvas.cardBounds[id] {
                    let shown = canvasView.worldToView(CGPoint(x: rect.midX, y: rect.midY))
                    checks["new_card_centered"] = abs(shown.x - canvasView.bounds.midX) < 1 && abs(shown.y - canvasView.bounds.midY) < 60
                }
            }
            canvasView.focus(center: MapPoint(x: -20_000, y: -12_000))
            await settle()
            checks["unbounded_negative_camera"] = canvasView.visibleWorldCenter.x < -19_000 && canvasView.visibleWorldCenter.y < -11_000
            if let id = store.createCard(header: "Negative coordinates") {
                await settle()
                checks["negative_card_visible"] = (canvas.cardBounds[id]?.minX ?? 0) < -19_000
            }
            canvasView.panBy(viewDelta: CGPoint(x: 100_000, y: 80_000))
            await settle()
            checks["camera_has_no_scroll_boundary"] = abs(canvasView.visibleWorldCenter.x) > 30_000
            store.selectBoard(first.id)
            await settle()
            await store.flush()
            let reloaded = try await WorkspaceRepository(directoryURL: store.repository.directoryURL).load()
            checks["persisted_workspace"] = reloaded == store.workspace
            let imageIDs = store.workspace.boards.flatMap(\.cards).flatMap { $0.content + $0.details }.compactMap(\.assetID)
            checks["managed_images"] = !imageIDs.isEmpty && imageIDs.allSatisfy { id in
                guard let url = try? store.assets.url(for: id) else { return false }
                return FileManager.default.fileExists(atPath: url.path)
            }
            let a = UUID(), b = UUID(), obstacle = UUID()
            let nodes = [RoutingNode(id: a, rect: CGRect(x: 30, y: 30, width: 150, height: 130)),
                         RoutingNode(id: b, rect: CGRect(x: 650, y: 30, width: 150, height: 130)),
                         RoutingNode(id: obstacle, rect: CGRect(x: 300, y: 0, width: 200, height: 250))]
            let path = ObstacleRouter.route(from: a, to: b, nodes: nodes)
            checks["route_detours"] = path.count > 2
            let expanded = [nodes[0], nodes[1], RoutingNode(id: obstacle, rect: CGRect(x: 300, y: 0, width: 200, height: 420))]
            let updated = ObstacleRouter.route(from: a, to: b, nodes: expanded)
            checks["route_updates_bounds"] = updated.count > 2
            await settle()
            try screenshot(to: reportURL.appendingPathComponent("clue-map-final.png"))
            if let imageCard = store.currentBoard?.cards.first(where: { $0.content.contains { $0.kind == .image } }) {
                store.editCard(imageCard.id)
                await settle()
                if let sheet = cardEditorWindow(in: window) {
                    checks["native_mixed_content_editor"] = true
                    checks["editor_has_no_type_dropdown"] = sheet.contentView.map { view in
                        !nativeViews(NSPopUpButton.self, in: view).contains { popup in
                            popup.itemTitles.contains("Text") && popup.itemTitles.contains("Image")
                        }
                    } ?? false
                    try screenshot(to: reportURL.appendingPathComponent("clue-map-editor.png"), window: sheet)
                } else { checks["native_mixed_content_editor"] = false }
                store.editor = nil
                await settle()
            }
            // Exercise the actual hosting-view canvas at the user's expected scale.
            let imageID = imageIDs.first
            while (store.currentBoard?.cards.count ?? 0) < 15 {
                let index = store.currentBoard?.cards.count ?? 0
                var blocks = [ContentBlock(kind: .text, text: "Card \(index + 1)\nContent and dynamic sizing check.")]
                if index.isMultiple(of: 3), let imageID { blocks.append(ContentBlock(kind: .image, assetID: imageID)) }
                if let id = store.createCard(blocks: blocks, header: "Card \(index + 1)") {
                    store.connect(card.id, from: .right, id, to: .left)
                }
            }
            let stressCards = store.currentBoard?.cards ?? []
            for (index, item) in stressCards.enumerated() {
                let position = MapPoint(x: 40 + Double(index % 5) * 360, y: 40 + Double(index / 5) * 360)
                store.moveCard(item.id, to: position, final: false)
                store.moveCard(item.id, to: position, final: true)
            }
            canvasView.focus(center: first.viewport.origin)
            store.selectCard(card.id)
            await settle()
            checks["fifteen_native_containers"] = canvas.cardBounds.count == 15
            if let rect = canvas.cardBounds[card.id] {
                let start = CGPoint(x: rect.minX + 90, y: rect.minY + 22)
                if let dragHandle = canvas.hitTest(canvasView.worldToView(start)) {
                    dragHandle.mouseDown(with: try mouse(.leftMouseDown, at: start, viewport: canvasView, window: window))
                    var samples: [Double] = []
                    var end = start
                    for step in 1...14 {
                        end = CGPoint(x: start.x + CGFloat(step) * 2, y: start.y + CGFloat(step))
                        let began = ProcessInfo.processInfo.systemUptime
                        dragHandle.mouseDragged(with: try mouse(.leftMouseDragged, at: end, viewport: canvasView, window: window))
                        canvas.displayIfNeeded()
                        samples.append((ProcessInfo.processInfo.systemUptime - began) * 1_000)
                        try? await Task.sleep(for: .milliseconds(17))
                    }
                    dragHandle.mouseUp(with: try mouse(.leftMouseUp, at: end, viewport: canvasView, window: window))
                    metrics["native_drag_handling_average_ms"] = samples.reduce(0, +) / Double(samples.count)
                    metrics["native_drag_handling_max_ms"] = samples.max() ?? 0
                    checks["fifteen_card_native_drag"] = abs((store.currentBoard?.cards.first?.position.x ?? 0) - rect.minX - 28) < 1
                }
            }
            await settle()
            checks["fifteen_card_native_routes"] = canvas.routedLines.count == store.currentBoard?.connections.count
            checks["fifteen_card_ports_still_fixed"] = store.currentBoard.map { endpointsMatch(canvas: canvas, board: $0) } ?? false
            canvasView.setZoom(0.6)
            canvasView.focus(center: MapPoint(x: 900, y: 550))
            await settle()
            try screenshot(to: reportURL.appendingPathComponent("clue-map-fifteen.png"))
            try await checkFreeConnections(store: store, canvasView: canvasView, window: window,
                                           reportURL: reportURL, checks: &checks)
            try await checkMinimalCards(store: store, canvasView: canvasView, window: window,
                                        imageID: imageID, reportURL: reportURL, checks: &checks)
            try await checkEditingResizeAndVideo(store: store, canvasView: canvasView, window: window,
                                                 reportURL: reportURL, checks: &checks)
            try await checkLinkPreviews(store: store, canvasView: canvasView, window: window,
                                        reportURL: reportURL, checks: &checks)
            await store.flush()
        } catch { messages.append(error.localizedDescription) }
        let success = !checks.isEmpty && checks.values.allSatisfy { $0 } && messages.isEmpty
        let result: [String: Any] = ["success": success, "checks": checks, "messages": messages, "metrics": metrics]
        if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: reportURL.appendingPathComponent("smoke-test.json"), options: .atomic)
        }
        if success { NSApp.terminate(nil) } else { Darwin.exit(1) }
    }

    private static func runNativeInputChecks(store: AppStore, reportURL: URL) async {
        var checks: [String: Bool] = [:]
        var messages: [String] = []
        var inputSamples: [String: String] = [:]
        let previousInput = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        var changedInput = false
        do {
            try FileManager.default.createDirectory(at: reportURL, withIntermediateDirectories: true)
            for card in store.currentBoard?.cards ?? [] { store.selectCard(card.id); store.deleteSelection() }
            store.maximumEditorBlockHeight = 240
            let id = try require(store.createCard(blocks: [ContentBlock(kind: .text, text: "Content: "),
                ContentBlock(kind: .code, text: "let answer = 42\nprint(answer)")], header: "Native input"), "No Card")
            let boardID = try require(store.currentBoard?.id, "No Board")
            var card = try require(store.currentBoard?.cards.first { $0.id == id }, "No Card data")
            card.details = [ContentBlock(kind: .markdown, text: "Details: ")]
            store.saveCard(card, in: boardID)
            store.resizeCard(id, width: 340, height: 240, final: true)
            store.moveCard(id, to: MapPoint(x: -420, y: -150), final: true)
            await settle()
            let window = try require(NSApp.windows.first { $0.isVisible && $0.title == "Clue Map" }, "No main window")
            let root = try require(window.contentView, "No main root")
            let viewport = try require(findCanvas(in: root), "No Canvas")
            viewport.setZoom(1); viewport.focus(center: MapPoint())
            let shell = try require(viewport.canvas.cardBounds[id], "No Card shell")
            checks["ghost_size_matches_parent"] = viewport.canvas.linkedCardGhostRects(for: id).allSatisfy { $0.rectangle.size == shell.size }
            store.editCard(id); await settle()
            let panel = try require(NSApp.windows.first { $0.isVisible && $0.identifier?.rawValue == "clue-map-card-editor-window" }, "No editor")
            let form = try require(panel.contentView, "No editor form")
            checks["title_and_block_fonts_start_collapsed"] = !nativeViews(NSTextField.self, in: form).contains {
                $0.identifier?.rawValue.hasSuffix("-size") == true && $0.identifier?.rawValue.contains("-font-") == true
            }
            let titleToggle = try require(findButton(in: form, identifier: "clue-map-header-font-disclosure"), "No Title font toggle")
            let blockToggle = try require(findButton(in: form, identifier: "clue-map-block-font-disclosure-" + card.content[0].id.uuidString), "No block font toggle")
            checks["font_toggles_are_at_right_of_form_rows"] = titleToggle.convert(titleToggle.bounds, to: form).minX > 200
                && blockToggle.convert(blockToggle.bounds, to: form).minX > 200
            try screenshot(to: reportURL.appendingPathComponent("compact-card-editor.png"), window: panel)
            let identifiers = ["clue-map-editor-text-" + card.content[0].id.uuidString,
                "clue-map-editor-markdown-" + card.details[0].id.uuidString, "clue-map-editor-references"]
            for (index, identifier) in identifiers.enumerated() {
                let text = try require(nativeViews(NSTextView.self, in: form).first { $0.identifier?.rawValue == identifier }, "No stable input")
                panel.makeFirstResponder(text)
                text.setSelectedRange(NSRange(location: text.string.utf16.count, length: 0))
                let prefix = text.string
                text.setMarkedText("xialai", selectedRange: NSRange(location: 6, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
                text.delegate?.textDidChange?(Notification(name: NSText.didChangeNotification, object: text))
                await settle()
                checks["marked_text_and_focus_survive_save_" + String(index)] = text.hasMarkedText() && text.string == prefix + "xialai"
                    && panel.firstResponder === text && panel.isVisible && store.editor?.id == id
                text.insertText("下来", replacementRange: text.markedRange())
                text.delegate?.textDidChange?(Notification(name: NSText.didChangeNotification, object: text))
                await settle()
                checks["candidate_commit_keeps_native_input_" + String(index)] = text.string == prefix + "下来"
                    && nativeViews(NSTextView.self, in: form).contains { $0 === text }
            }
            // Exercise the installed Apple Pinyin input method using real key
            // events when macOS already grants event-posting access.
            if CGPreflightPostEventAccess(),
               let sources = TISCreateInputSourceList([kTISPropertyInputSourceID: "com.apple.inputmethod.SCIM.ITABC"] as CFDictionary, false)?.takeRetainedValue() as? [TISInputSource],
               let pinyin = sources.first, TISSelectInputSource(pinyin) == noErr {
                changedInput = true
                let text = try require(nativeViews(NSTextView.self, in: form).first { $0.identifier?.rawValue == identifiers[0] }, "No Pinyin field")
                panel.makeKeyAndOrderFront(nil); panel.makeFirstResponder(text)
                text.setSelectedRange(NSRange(location: text.string.utf16.count, length: 0))
                await settle()
                for code in [CGKeyCode(6), 4, 34] {
                    CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)?.postToPid(getpid())
                    CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false)?.postToPid(getpid())
                    try? await Task.sleep(for: .milliseconds(100))
                }
                await settle()
                checks["real_pinyin_composition_survives_delay"] = text.hasMarkedText() && panel.firstResponder === text && store.editor?.id == id
                try screenshot(to: reportURL.appendingPathComponent("pinyin-composition.png"), window: panel)
                CGEvent(keyboardEventSource: nil, virtualKey: 19, keyDown: true)?.postToPid(getpid())
                CGEvent(keyboardEventSource: nil, virtualKey: 19, keyDown: false)?.postToPid(getpid())
                await settle()
                checks["real_pinyin_second_candidate_commits"] = !text.hasMarkedText() && !text.string.hasSuffix("2") && !text.string.hasSuffix("zhi")
                for code in [CGKeyCode(7), 34, 0, 37, 0, 34] {
                    CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)?.postToPid(getpid())
                    CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false)?.postToPid(getpid())
                    try? await Task.sleep(for: .milliseconds(100))
                }
                await settle()
                let marked = text.hasMarkedText() ? (text.string as NSString).substring(with: text.markedRange()) : ""
                inputSamples["xialai_marked_text"] = marked
                // Apple Pinyin inserts syllable separators (xia'lai).
                let phonetic = marked.filter { $0.isASCII && $0.isLetter }
                checks["real_pinyin_keeps_initial_x_and_complete_xialai"] = phonetic == "xialai"
                    && panel.firstResponder === text && store.editor?.id == id
                try screenshot(to: reportURL.appendingPathComponent("xialai-composition.png"), window: panel)
                CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: true)?.postToPid(getpid())
                CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: false)?.postToPid(getpid())
                await settle()
                checks["real_pinyin_xialai_commits"] = !text.hasMarkedText() && text.string.hasSuffix("下来")
                TISSelectInputSource(previousInput); changedInput = false
            } else { messages.append("Real Pinyin key events unavailable; marked-text native input-client checks completed.") }
            let reference = NoteID(boardID: boardID, cardID: id)
            var long = try require(store.card(for: reference), "No edited Card")
            long.content[0].text = Array(repeating: "The editing block grows to its maximum height before scrolling.", count: 35).joined(separator: "\n")
            // Close and reopen on an external fixture change; ordinary typing
            // itself was verified above to retain the native instance.
            store.closeCardPopup(); await settle(); store.saveCard(long, in: boardID); store.editCard(id); await settle()
            let longPanel = try require(NSApp.windows.first { $0.isVisible && $0.identifier?.rawValue == "clue-map-card-editor-window" }, "No long editor")
            let longForm = try require(longPanel.contentView, "No long form")
            let input = try require(nativeViews(NSTextView.self, in: longForm).first { $0.identifier?.rawValue == identifiers[0] }, "No long input")
            checks["long_editor_caps_height_and_scrolls"] = abs((input.enclosingScrollView?.bounds.height ?? 0) - 240) < 1 && input.bounds.height > 240
            checks["code_uses_native_monospace"] = nativeViews(NSTextView.self, in: longForm).contains {
                $0.identifier?.rawValue == "clue-map-editor-code-" + card.content[1].id.uuidString && $0.font?.isFixedPitch == true
            }
            try screenshot(to: reportURL.appendingPathComponent("growing-block-and-code.png"), window: longPanel)
            store.closeCardPopup(); await settle()
            let frameID = try require(store.createPresetFrame(at: MapPoint(x: 180, y: -130)), "No filled frame")
            store.updateFrame(frameID) { $0.width = 260; $0.height = 180; $0.text = "One\nTwo\nThree\n" }
            await settle()
            window.makeKeyAndOrderFront(nil)
            viewport.canvas.beginEditingTextFrame(frameID); await settle()
            let inline = try require(viewport.canvas.textFrameEditor, "No inline editor")
            inline.textView.setSelectedRange(NSRange(location: inline.textView.string.utf16.count, length: 0))
            let caret = inline.textView.firstRect(forCharacterRange: inline.textView.selectedRange(), actualRange: nil)
            for _ in 0..<4 { inline.configure(scale: 1); inline.layoutSubtreeIfNeeded() }
            viewport.canvas.finishEditingTextFrame(save: true)
            viewport.canvas.beginEditingTextFrame(frameID)
            let refocused = try require(viewport.canvas.textFrameEditor, "No refocused editor")
            refocused.textView.setSelectedRange(NSRange(location: refocused.textView.string.utf16.count, length: 0))
            refocused.layoutSubtreeIfNeeded()
            checks["inline_caret_is_stable_after_refocus"] = caret == refocused.textView.firstRect(forCharacterRange: refocused.textView.selectedRange(), actualRange: nil)
            try screenshot(to: reportURL.appendingPathComponent("filled-frame-text-caret.png"), window: window)
            CanvasInlineTextEditor.commitAll()
            await store.flush()
            let reopened = try await store.repository.load()
            checks["code_and_geometry_survive_reopening"] = reopened?.schemaVersion == WorkspaceDocument.currentSchemaVersion
                && reopened?.boards.first { $0.id == boardID }?.cards.first { $0.id == id }?.content[1].kind == .code
        } catch { messages.append(error.localizedDescription) }
        if changedInput { TISSelectInputSource(previousInput) }
        store.closeCardPopup(); await store.flush()
        let success = !checks.isEmpty && checks.values.allSatisfy { $0 } && messages.allSatisfy { $0.hasPrefix("Real Pinyin") }
        if let data = try? JSONSerialization.data(withJSONObject: ["success": success, "checks": checks, "messages": messages, "inputSamples": inputSamples], options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: reportURL.appendingPathComponent("smoke-test.json"), options: .atomic)
        }
        if success { NSApp.terminate(nil) } else { Darwin.exit(1) }
    }

    private static func settle() async { try? await Task.sleep(for: .milliseconds(900)) }

    private static func runTypographyChecks(store: AppStore, reportURL: URL) async {
        var checks: [String: Bool] = [:]
        var messages: [String] = []
        do {
            try FileManager.default.createDirectory(at: reportURL, withIntermediateDirectories: true)
            await settle()
            let window = try require(NSApp.windows.first { $0.isVisible && $0.contentView != nil }, "No typography window")
            let root = try require(window.contentView, "No typography root")
            window.setContentSize(NSSize(width: 1360, height: 980)); window.makeKeyAndOrderFront(nil)
            store.createBoard(name: "Fonts and colors"); await settle()
            let viewport = try require(findCanvas(in: root), "No typography canvas")
            viewport.setZoom(1); viewport.focus(center: MapPoint())
            let shape = try require(store.createFrame(shape: .rectangle), "No font Frame")
            store.updateFrame(shape) { $0.title = "Typography preview"; $0.text = "Readable center text" }
            await settle()
            let before = try require(viewport.canvas.frameTitleBounds(for: shape), "No default title bounds")
            let inspectorCanvasWidth = viewport.bounds.width
            func setSize(_ prefix: String, value: Double) throws {
                let field = try require(nativeViews(NSTextField.self, in: root).first { $0.identifier?.rawValue == prefix + "-size" }, "No font size field")
                field.stringValue = String(value)
                field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
            }
            func setWeight(_ prefix: String, weight: TextFontWeight) throws {
                let picker = try require(nativeViews(NSPopUpButton.self, in: root).first { $0.identifier?.rawValue == prefix + "-weight" }, "No font weight picker")
                picker.selectItem(at: TextFontWeight.allCases.firstIndex(of: weight) ?? 0)
                picker.sendAction(picker.action, to: picker.target)
            }
            let family = TextStyleResolver.families.first { $0.caseInsensitiveCompare("Helvetica") == .orderedSame } ?? TextStyleResolver.families.first
            let fontFamily = try require(nativeViews(NSComboBox.self, in: root).first { $0.identifier?.rawValue == "clue-map-frame-name-font-family" }, "No native font family choice")
            if let family, let index = (["System"] + TextStyleResolver.families).firstIndex(of: family) {
                fontFamily.selectItem(at: index)
                fontFamily.delegate?.comboBoxSelectionDidChange?(Notification(name: NSComboBox.selectionDidChangeNotification, object: fontFamily))
            }
            try setSize("clue-map-frame-name-font", value: 36)
            try setWeight("clue-map-frame-name-font", weight: .bold)
            try setSize("clue-map-frame-text-font", value: 28)
            try setWeight("clue-map-frame-text-font", weight: .medium)
            try require(findButton(in: root, identifier: "clue-map-frame-name-font-color-blue"), "No font color palette")
                .performClick(nil)
            try require(findButton(in: root, identifier: "clue-map-frame-text-font-color-red"), "No text color palette")
                .performClick(nil)
            await settle()
            let styled = try require(store.currentFrame, "No styled Frame")
            let blueTextColor = try require(TextStyleResolver.connectionColor(ColorPreset.common.first { $0.id == "blue" }?.color ?? .blue),
                                            "No blue font color")
            let redTextColor = try require(TextStyleResolver.connectionColor(ColorPreset.common.first { $0.id == "red" }?.color ?? .red),
                                           "No red font color")
            let after = try require(viewport.canvas.frameTitleBounds(for: shape), "No styled title bounds")
            checks["typography_frame_controls_update_family_size_weight_live"] = styled.titleTextStyle?.size == 36 && styled.titleTextStyle?.weight == .bold && styled.titleTextStyle?.family == family
                && styled.textStyle?.size == 28 && styled.textStyle?.weight == .medium && after.height > before.height && after.width > before.width
            checks["typography_frame_font_colors_update_live"] = styled.titleTextStyle?.color == blueTextColor
                && styled.textStyle?.color == redTextColor
            checks["typography_fonts_keep_frame_geometry_and_ports"] = styled.width == ClueFrame.defaultWidth && styled.height == ClueFrame.defaultHeight
                && viewport.canvas.portPoint(for: shape, port: .right)?.x == styled.position.x + styled.width
            try screenshot(to: reportURL.appendingPathComponent("clue-map-frame-fonts.png"), window: window)
            store.updateFrame(shape) { $0.fillColor = .accent }
            await settle()
            let fillPreset = try require(findButton(in: root, identifier: "clue-map-frame-fill-color-blue"), "No common fill color")
            fillPreset.performClick(nil); await settle()
            checks["typography_frame_common_colors_update_live"] = ColorPreset.common.first { $0.id == "blue" }?.matches(store.currentFrame?.fillColor?.nativeColor ?? .clear) == true
            checks["typography_advanced_color_hidden_by_default"] = !containsColorWell(in: root)
            try require(findButton(in: root, identifier: "clue-map-frame-fill-color-advanced"), "No advanced color option").performClick(nil); await settle()
            checks["typography_advanced_color_picker_available"] = containsColorWell(in: root)
            fillPreset.scrollToVisible(fillPreset.bounds.insetBy(dx: 0, dy: -60)); await settle()
            checks["typography_common_colors_are_visible_after_scrolling"] = fillPreset.visibleRect.height > 10
            try screenshot(to: reportURL.appendingPathComponent("clue-map-color-palette.png"), window: window)
            store.closeFrameInspector()
            let textID = try require(store.createFrame(at: MapPoint(x: -250, y: 160), shape: .text), "No formatted standalone Text")
            store.updateFrame(textID) { $0.text = "Inline font editing"; $0.textStyle = TextStyle(family: family, size: 24, weight: .bold) }
            await settle()
            viewport.canvas.beginEditingTextFrame(textID)
            let text = try require(viewport.canvas.textFrameEditor?.textView, "No formatted inline editor")
            checks["typography_inline_text_uses_saved_font"] = abs((text.font?.pointSize ?? 0) - 24) < 0.01 && text.isEditable
            let identity = text
            text.insertText("Text remains editable", replacementRange: NSRange(location: NSNotFound, length: 0))
            viewport.setZoom(1.5); await settle()
            checks["typography_zoom_preserves_inline_field_and_text"] = viewport.canvas.textFrameEditor?.textView === identity && text.string == "Text remains editable"
                && abs((text.font?.pointSize ?? 0) - 36) < 0.01
            viewport.canvas.finishEditingTextFrame(save: true); viewport.setZoom(1)
            store.editFrame(textID); await settle()
            checks["text_has_independent_inspector"] = findButton(in: root, identifier: "clue-map-text-close") != nil
                && findButton(in: root, identifier: "clue-map-frame-close") == nil
            checks["text_has_no_frame_name_or_shape_controls"] = !nativeViews(NSTextField.self, in: root).contains {
                $0.identifier?.rawValue == "clue-map-frame-title"
            } && !nativeViews(NSPopUpButton.self, in: root).contains {
                $0.itemTitles.contains("Rectangle") || $0.itemTitles.contains("Diamond")
            }
            try setSize("clue-map-text-font", value: 30); await settle()
            checks["text_independent_font_control_updates_canvas_model"] = store.currentFrame?.textStyle?.size == 30
            try screenshot(to: reportURL.appendingPathComponent("clue-map-text-inspector.png"), window: window)
            store.closeFrameInspector(); await settle()
            let block = ContentBlock(kind: .text, text: String(repeating: "Formatted evidence stays complete. ", count: 14), textStyle: TextStyle(family: family, size: 22, weight: .medium))
            let cardID = try require(store.createCard(blocks: [block], header: "A styled title"), "No styled Card")
            var card = try require(store.currentBoard?.cards.first { $0.id == cardID }, "No styled Card data")
            card.headerTextStyle = TextStyle(family: family, size: 28, weight: .bold)
            card.details = [ContentBlock(kind: .markdown, text: "## Supporting details\nStyled Markdown", textStyle: TextStyle(size: 20, weight: .regular))]
            card.references = "Source notes"; card.referencesTextStyle = TextStyle(size: 18, weight: .medium); card.isNote = true
            store.saveCard(card); await settle()
            store.moveCard(cardID, to: MapPoint(x: -300, y: -350), final: true); await settle()
            checks["typography_card_header_and_full_content_grow_naturally"] = ClueCardGeometry.headerHeight(card) > MapTheme.cardHeaderHeight
                && (viewport.canvas.cardBounds[cardID]?.height ?? 0) > 200
            store.editCard(cardID); await settle()
            let panel = try require(NSApp.windows.first {
                $0.isVisible && $0.identifier?.rawValue == "clue-map-card-editor-window"
            }, "No styled Card editor window")
            checks["typography_card_opens_in_sized_popup"] = panel.frame.width >= 720 && panel.frame.height >= 500
                && viewport.bounds.width != inspectorCanvasWidth
            let form = try require(panel.contentView, "No styled Card form")
            checks["typography_title_font_starts_collapsed"] = !nativeViews(NSTextField.self, in: form).contains {
                $0.identifier?.rawValue == "clue-map-header-font-" + cardID.uuidString + "-size"
            }
            guard pressAccessibleButton(in: form, label: "Font") else { throw SmokeError("No Title font disclosure") }
            await settle()
            checks["typography_card_editor_has_title_font_controls"] = nativeViews(NSTextField.self, in: form).contains {
                $0.identifier?.rawValue == "clue-map-header-font-" + cardID.uuidString + "-size"
            }
            await settle()
            let titleSize = try require(nativeViews(NSTextField.self, in: form).first { $0.identifier?.rawValue == "clue-map-header-font-" + cardID.uuidString + "-size" }, "No Card title size")
            checks["typography_card_editor_displays_saved_style"] = titleSize.doubleValue == 28
            let beforeFontPixels = try previewPixels(viewport.canvas, fraction: 1)
            titleSize.stringValue = "32"; titleSize.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: titleSize))
            await settle()
            checks["typography_card_size_autosaves_before_close"] = store.editor?.id == cardID
                && store.currentBoard?.cards.first { $0.id == cardID }?.headerTextStyle?.size == 32
            checks["typography_card_size_changes_rendered_canvas_live"] = try previewPixels(viewport.canvas, fraction: 1) != beforeFontPixels
            let blockID = try require(store.currentBoard?.cards.first { $0.id == cardID }?.content.first?.id, "No editable text block")
            let blockTextView = try require(nativeViews(NSTextView.self, in: form).first {
                $0.identifier?.rawValue == "clue-map-editor-text-" + blockID.uuidString
            }, "No native Card text editor")
            try require(findButton(in: form, identifier: "clue-map-block-font-disclosure-" + blockID.uuidString),
                "No block font disclosure").performClick(nil)
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(blockTextView)
            blockTextView.setSelectedRange(NSRange(location: 0, length: 5))
            await settle()
            try require(findButton(in: form, identifier: "clue-map-block-selection-color-" + blockID.uuidString + "-blue"),
                "No selected text color palette").performClick(nil)
            await settle()
            checks["typography_selected_text_color_updates_utf16_range"] = store.currentBoard?.cards.first { $0.id == cardID }?.content.first?.textColorRanges
                == [TextColorRange(location: 0, length: 5, color: blueTextColor)]
            checks["typography_card_has_no_done_cancel_or_separate_preview"] = findButton(in: form, identifier: "clue-map-editor-done") == nil
                && findButton(in: form, identifier: "clue-map-editor-cancel") == nil
            try screenshot(to: reportURL.appendingPathComponent("clue-map-card-font-editor.png"), window: panel)
            store.closeCardPopup(); await settle()
            checks["typography_card_editor_saves_formatting_without_losing_blocks"] = store.currentBoard?.cards.first { $0.id == cardID }?.headerTextStyle?.size == 32
                && store.currentBoard?.cards.first { $0.id == cardID }?.content.first?.text == block.text
                && store.currentBoard?.cards.first { $0.id == cardID }?.content.first?.textColorRanges.count == 1
            store.setMode(.notes); store.selectNote(NoteID(boardID: try require(store.currentBoard?.id, "No owning Board"), cardID: cardID)); await settle()
            try screenshot(to: reportURL.appendingPathComponent("clue-map-notes-font-preview.png"), window: window)
            checks["typography_notes_share_card_formatting"] = store.selectedNoteCard?.headerTextStyle?.size == 32 && store.selectedNoteCard?.content.first?.textStyle?.size == 22
            await store.flush()
            let reopened = try require(try await store.repository.load(), "No typography persistence")
            checks["typography_saved_styles_survive_reopening"] = reopened.schemaVersion == WorkspaceDocument.currentSchemaVersion
                && reopened.boards.flatMap(\.frames).first { $0.id == shape }?.titleTextStyle?.size == 36
                && reopened.boards.flatMap(\.cards).first { $0.id == cardID }?.referencesTextStyle?.size == 18
                && reopened.boards.flatMap(\.cards).first { $0.id == cardID }?.content.first?.textColorRanges.count == 1
        } catch { messages.append(error.localizedDescription) }
        let success = !checks.isEmpty && checks.values.allSatisfy { $0 } && messages.isEmpty
        let data = try? JSONSerialization.data(withJSONObject: ["success": success, "checks": checks, "messages": messages], options: [.prettyPrinted, .sortedKeys])
        try? data?.write(to: reportURL.appendingPathComponent("smoke-test.json"), options: .atomic)
        if success { NSApp.terminate(nil) } else { Darwin.exit(1) }
    }

    private static func runExchangeChecks(store: AppStore, reportURL: URL) async {
        do {
            try FileManager.default.createDirectory(at: reportURL, withIntermediateDirectories: true)
            let arguments = ProcessInfo.processInfo.arguments
            let index = try require(arguments.firstIndex(of: "--exchange-file"), "Provide --exchange-file for import checks")
            guard arguments.indices.contains(index + 1) else { throw SmokeError("No exchange fixture path") }
            let file = URL(fileURLWithPath: arguments[index + 1])
            let manualPicker = arguments.contains("--exchange-manual-picker")
            guard manualPicker || arguments.contains("--exchange-skip-picker") else {
                throw SmokeError("Use --exchange-manual-picker for manual file selection, or --exchange-skip-picker to report that step as unverified.")
            }
            let input = try await Task.detached { try BoardImportFile.read(file) }.value
            let clipboard = NSPasteboard.general
            let savedItems = (clipboard.pasteboardItems ?? []).map { item in
                item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
            }
            defer {
                clipboard.clearContents()
                let items = savedItems.map { values in
                    let item = NSPasteboardItem()
                    for (type, data) in values { item.setData(data, forType: type) }
                    return item
                }
                clipboard.writeObjects(items)
            }
            await settle()
            let window = try require(NSApp.windows.first { $0.isVisible && $0.title == "Clue Map" }, "No main window")
            window.setContentSize(NSSize(width: 1440, height: 940))
            NSApp.appearance = NSAppearance(named: .aqua)
            let root = try require(window.contentView, "No main view")
            let viewport = try require(findCanvas(in: root), "No native canvas")
            store.createBoard(name: "AI import verification")
            _ = store.createCard(at: MapPoint(x: -340, y: -80),
                blocks: [ContentBlock(kind: .text, text: "Existing evidence stays exactly where it was.")], header: "Existing Card")
            store.clearSelection()
            await settle()
            let original = try require(store.currentBoard, "No destination Board")
            let importButton = try require(findButton(in: root, identifier: "clue-map-import-board"), "No toolbar import entry")
            importButton.performClick(nil)
            await settle()
            let sheet = try require(window.attachedSheet, "No native import dialog")
            let form = try require(sheet.contentView, "No import dialog content")
            func press(_ label: String, in view: NSView) throws {
                guard pressAccessibleButton(in: view, label: label) else { throw SmokeError("No accessible " + label) }
            }
            clipboard.clearContents()
            clipboard.setString("not valid json", forType: .string)
            try press("Paste Clipboard", in: form)
            await settle()
            try press("Import into Board", in: form)
            await settle()
            guard store.currentBoard?.cards == original.cards, store.boardImportRequest != nil,
                  nativeViews(NSTextView.self, in: form).contains(where: { $0.string == "not valid json" }) else {
                throw SmokeError("Invalid input changed the Board or discarded the input")
            }
            try screenshot(to: reportURL.appendingPathComponent("import-validation.png"), window: sheet)
            let fileButton = try require(findButton(in: form, identifier: "clue-map-import-file"), "No native file selection button")
            fileButton.performClick(nil)
            await settle()
            let picker = try require(NSApp.windows.compactMap { $0 as? NSOpenPanel }.first { $0.isVisible }, "No native file picker")
            picker.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            if manualPicker {
                print("Select the Exchange fixture in the native file picker: \(file.path)")
                for _ in 0..<240 {
                    if nativeViews(NSTextView.self, in: form).contains(where: { $0.string == input }) { break }
                    try await Task.sleep(for: .milliseconds(500))
                }
            } else {
                picker.cancel(nil)
                await settle()
                guard store.boardImportRequest != nil,
                      nativeViews(NSTextView.self, in: form).contains(where: { $0.string == "not valid json" }) else {
                    throw SmokeError("Cancelling the file picker discarded the import dialog or its input")
                }
                clipboard.clearContents()
                clipboard.setString(input, forType: .string)
                try press("Paste Clipboard", in: form)
                await settle()
            }
            guard nativeViews(NSTextView.self, in: form).contains(where: { $0.string == input }) else {
                try screenshot(to: reportURL.appendingPathComponent("import-file-picker.png"), window: picker)
                throw SmokeError("The Exchange JSON was not loaded into the import dialog")
            }
            try screenshot(to: reportURL.appendingPathComponent("import-dialog.png"), window: sheet)
            try press("Import into Board", in: form)
            await settle()
            guard store.boardImportRequest == nil, let imported = store.currentBoard,
                  imported.cards.count == 4, imported.frames.count == 2, imported.connections.count == 4,
                  imported.cards[0] == original.cards[0] else { throw SmokeError("Import failed to add native elements") }
            let bounds = Array(viewport.canvas.fullCardBounds.values) + Array(viewport.canvas.frameBounds.values)
            for (index, rect) in bounds.enumerated() {
                guard bounds.dropFirst(index + 1).allSatisfy({ !rect.intersects($0) }) else {
                    throw SmokeError("Rendered import overlaps another element")
                }
            }
            guard viewport.canvas.routedLines.count == 4 else { throw SmokeError("Imported routes did not render") }
            let union = bounds.reduce(CGRect.null) { $0.union($1) }
            viewport.setZoom(0.65)
            viewport.focus(center: MapPoint(x: union.midX, y: union.midY))
            await settle()
            try screenshot(to: reportURL.appendingPathComponent("imported-board.png"), window: window)
            window.makeFirstResponder(viewport.canvas)
            store.undo()
            await settle()
            guard store.currentBoard?.cards == original.cards, store.currentBoard?.frames.isEmpty == true,
                  store.currentBoard?.connections.isEmpty == true else { throw SmokeError("Import Undo was not atomic") }
            store.redo()
            await settle()
            guard store.currentBoard?.cards == imported.cards, store.currentBoard?.frames == imported.frames else {
                throw SmokeError("Import Redo changed identities or content")
            }
            importButton.performClick(nil)
            await settle()
            let pasteForm = try require(window.attachedSheet?.contentView, "No second import dialog")
            clipboard.clearContents()
            clipboard.setString("```json\n" + input + "\n```", forType: .string)
            try press("Paste Clipboard", in: pasteForm)
            await settle()
            try press("Import into Board", in: pasteForm)
            await settle()
            guard store.currentBoard?.cards.count == 7, store.currentBoard?.frames.count == 4,
                  store.currentBoard?.connections.count == 8 else { throw SmokeError("Clipboard import failed") }
            store.inspectCard(original.cards[0].id)
            window.setContentSize(NSSize(width: 960, height: 720))
            await settle()
            let ids = ["clue-map-shape-filledRoundedRectangle", "clue-map-shape-roundedRectangle",
                "clue-map-shape-ellipse", "clue-map-shape-text", "clue-map-import-board",
                "clue-map-add-media", "clue-map-new-card", "clue-map-references-toggle", "clue-map-inspector-toggle"]
            let buttons = try ids.map { try require(findButton(in: root, identifier: $0), "Missing compact control: " + $0) }
            let controlBounds = buttons.map { $0.convert($0.bounds, to: root) }
            try screenshot(to: reportURL.appendingPathComponent("compact-import-toolbar.png"), window: window)
            for (index, rect) in controlBounds.enumerated() {
                guard root.bounds.contains(rect), controlBounds.dropFirst(index + 1).allSatisfy({ !rect.intersects($0) }) else {
                    let inventory = zip(ids, controlBounds).map { "\($0): \(NSStringFromRect($1))" }.joined(separator: "\n")
                    throw SmokeError("Compact toolbar controls overlap:\n" + inventory)
                }
            }
            await store.flush()
            guard store.saveStatus != .failed else { throw SmokeError("Imported Board save failed") }
            try JSONSerialization.data(withJSONObject: ["success": true, "clipboard": true,
                "nativeFileSelection": manualPicker, "nativePickerPresented": true, "fileRead": true,
                "invalidInputPreserved": true, "nativeElementsAvoidOverlap": true, "atomicUndoRedo": true,
                "compactToolbar": true], options: [.prettyPrinted]).write(to: reportURL.appendingPathComponent("smoke-test.json"))
            NSApp.terminate(nil)
        } catch {
            FileHandle.standardError.write(Data("Exchange checks failed: \(error.localizedDescription)\n".utf8))
            Darwin.exit(1)
        }
    }

    private static func runDetailsLayerChecks(store: AppStore, reportURL: URL) async {
        var checks: [String: Bool] = [:]
        var messages: [String] = []
        do {
            try FileManager.default.createDirectory(at: reportURL, withIntermediateDirectories: true)
            store.createBoard(name: "Independent Details layer")
            let id = try require(store.createCard(header: "Back Card - layer unchanged"), "No parent")
            var parent = try require(store.currentBoard?.cards.first, "No parent data")
            parent.position = MapPoint(x: -160, y: -210)
            parent.details = [ContentBlock(kind: .text, text: String(repeating: "Details remain above Cards and Shapes. ", count: 15))]
            parent.isDetailsExpanded = true
            store.saveCard(parent)
            store.toggleDetails(id)
            store.moveCard(id, to: parent.position, final: true)
            let peerID = try require(store.createCard(header: "Foreground Card"), "No foreground Card")
            store.moveCard(peerID, to: MapPoint(x: -150, y: -70), final: true)
            store.resizeCard(peerID, width: 260, height: 100, final: true)
            let frameID = try require(store.createFrame(), "No covering Shape")
            store.updateFrame(frameID) {
                $0.position = MapPoint(x: -195, y: -235); $0.width = 390; $0.height = 480
                $0.fillColor = ConnectionColor(red: 0.95, green: 0.45, blue: 0.15)
                $0.fillOpacity = 1; $0.title = ""
            }
            store.clearSelection(); await settle()
            let window = try require(NSApp.windows.first { $0.isVisible && $0.title == "Clue Map" }, "No main window")
            window.setContentSize(NSSize(width: 1440, height: 940))
            window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
            let root = try require(window.contentView, "No main view")
            let viewport = try require(findCanvas(in: root), "No Canvas")
            viewport.setZoom(1); viewport.focus(center: MapPoint())
            await settle()
            let canvas = viewport.canvas
            let details = try require(canvas.detailsBounds[id], "No Details")
            let shell = try require(canvas.cardBounds[id], "No parent shell")
            let layerOrder = store.currentBoard?.layerOrder
            let ordered = store.currentBoard?.orderedElementIDs
            let detailsHost = try require(canvas.subviews.first {
                $0.accessibilityIdentifier() == "clue-card-details-" + id.uuidString
            }, "No Details host")
            let point = CGPoint(x: details.midX, y: details.minY + 45)
            let hit = try require(canvas.hitTest(viewport.worldToView(point)), "No Details hit")
            checks["details_hit_is_above_foreground_shape"] = hit === detailsHost || hit.isDescendant(of: detailsHost)
            let shellHit = canvas.hitTest(viewport.worldToView(CGPoint(x: shell.midX, y: shell.minY + 20)))
            checks["owner_shell_stays_below_foreground_shape"] = shellHit === canvas
            checks["owner_remains_backmost"] = ordered?.first == id
            try screenshot(to: reportURL.appendingPathComponent("expanded-details-over-shape.png"), window: window)
            let peerShell = try require(canvas.cardBounds[peerID], "No foreground Card shell")
            let corner = CGPoint(x: peerShell.maxX, y: peerShell.maxY)
            checks["details_cover_foreground_card_resize"] = details.contains(corner)
            let peerBefore = store.currentBoard?.cards.first { $0.id == peerID }
            canvas.mouseDown(with: try mouse(.leftMouseDown, at: corner, viewport: viewport, window: window))
            canvas.mouseUp(with: try mouse(.leftMouseUp, at: corner, viewport: viewport, window: window))
            await settle()
            checks["covered_resize_selects_details_owner"] = store.selectedCardID == id
                && store.currentBoard?.cards.first { $0.id == peerID } == peerBefore
            store.toggleDetails(id); await settle()
            checks["collapse_reveals_original_layers"] = canvas.detailsBounds[id] == nil
                && canvas.hitTest(viewport.worldToView(point)) === canvas
                && store.currentBoard?.layerOrder == layerOrder
            try screenshot(to: reportURL.appendingPathComponent("collapsed-original-layers.png"), window: window)
            store.toggleDetails(id); await settle()
            store.selectFrame(frameID); store.changeLayer(.sendToBack); store.clearSelection()
            await settle()
            let newHit = try require(canvas.hitTest(viewport.worldToView(point)), "No reopened Details hit")
            let reopenedHost = try require(canvas.subviews.first {
                $0.accessibilityIdentifier() == "clue-card-details-" + id.uuidString
            }, "No reopened Details host")
            checks["details_stay_above_cards_after_shape_layer_change"] = newHit === reopenedHost || newHit.isDescendant(of: reopenedHost)
            checks["parent_shell_geometry_is_unchanged"] = canvas.cardBounds[id] == shell
            try screenshot(to: reportURL.appendingPathComponent("expanded-details-over-card.png"), window: window)
            await store.flush()
        } catch { messages.append(error.localizedDescription) }
        let success = !checks.isEmpty && checks.values.allSatisfy { $0 } && messages.isEmpty
        do {
            try JSONSerialization.data(withJSONObject: ["success": success, "checks": checks, "messages": messages],
                options: [.prettyPrinted, .sortedKeys]).write(to: reportURL.appendingPathComponent("smoke-test.json"))
        } catch {
            FileHandle.standardError.write(Data("Could not save Details layer report: \(error.localizedDescription)\n".utf8))
            Darwin.exit(1)
        }
        Darwin.exit(success ? 0 : 1)
    }

    private static func runWorkspaceInterfaceChecks(store: AppStore, reportURL: URL) async {
        var checks: [String: Bool] = [:]
        var messages: [String] = []
        do {
            try FileManager.default.createDirectory(at: reportURL, withIntermediateDirectories: true)
            store.createBoard(name: "Workspace interface")
            let id = try require(store.createCard(header: "Persistent draft"), "No Card")
            await settle()
            let window = try require(NSApp.windows.first { $0.isVisible && $0.title == "Clue Map" }, "No main window")
            window.setContentSize(NSSize(width: 1440, height: 940))
            window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
            let root = try require(window.contentView, "No main view")
            await settle()
            func searchField(_ placeholder: String) throws -> NSTextField {
                try require(nativeViews(NSTextField.self, in: root).first { $0.placeholderString == placeholder }, "No " + placeholder)
            }
            let global = try searchField("Search all Boards")
            let local = try searchField("Search Board")
            let importButton = try require(findButton(in: root, identifier: "clue-map-import-board"), "No Import button")
            let canvasMode = try require(findButton(in: root, identifier: "clue-map-mode-whiteboard"), "No Canvas mode")
            let globalRect = global.convert(global.bounds, to: root)
            let localRect = local.convert(local.bounds, to: root)
            let modeRect = canvasMode.convert(canvasMode.bounds, to: root)
            let importRect = importButton.convert(importButton.bounds, to: root)
            checks["global_search_above_modes"] = root.isFlipped ? globalRect.maxY < modeRect.minY : globalRect.minY > modeRect.maxY
            checks["board_search_compact_before_import"] = localRect.maxX < importRect.minX && localRect.width <= 150
            try screenshot(to: reportURL.appendingPathComponent("search-positions.png"), window: window)
            store.setMode(.notes); await settle()
            checks["global_search_available_in_notes"] = nativeViews(NSTextField.self, in: root).contains { $0 === global }
            store.setMode(.whiteboard)
            checks["settings_action_available"] = pressAccessibleButton(in: root, label: "Settings")
            await settle()
            checks["settings_is_main_window_page"] = store.isSettingsVisible
                && !NSApp.windows.contains { $0.isVisible && $0 !== window && $0.title == "Settings" }
            try screenshot(to: reportURL.appendingPathComponent("settings-page-initial.png"), window: window)
            let width = try require(nativeViews(NSTextField.self, in: root).first {
                $0.accessibilityIdentifier() == "clue-map-dev-editor-width"
                    || ($0.isEditable && $0.stringValue.filter(\.isNumber) == "1000")
            }, "No Dev width field")
            width.scrollToVisible(width.bounds)
            window.makeFirstResponder(width)
            let input = try require(width.currentEditor() as? NSTextView, "No Dev width editor")
            input.insertText("1080", replacementRange: NSRange(location: 0, length: input.string.utf16.count))
            window.makeFirstResponder(nil); await settle()
            checks["native_dev_dimension_edit_updates_settings"] = store.cardEditorWindowSettings.width.value == 1080
            try screenshot(to: reportURL.appendingPathComponent("settings-page-en.png"), window: window)
            store.language = .chinese; await settle()
            try screenshot(to: reportURL.appendingPathComponent("settings-page-zh.png"), window: window)
            checks["dev_settings_localizes"] = L10n.text("Dev Settings") == "开发设置"
            store.language = .english
            store.setMode(.whiteboard); await settle()
            store.editCard(id); await settle()
            let popup = try require(NSApp.windows.first { $0.isVisible && $0.identifier?.rawValue == "clue-map-card-editor-window" } as? NSPanel, "No editor")
            checks["absolute_editor_width_applies"] = popup.contentView?.bounds.width == 1080
            checks["editor_does_not_hide_on_deactivation"] = !popup.hidesOnDeactivate
            let popupRoot = try require(popup.contentView, "No editor content")
            let title = try require(nativeViews(NSTextField.self, in: popupRoot).first { $0.stringValue == "Persistent draft" }, "No title field")
            popup.makeFirstResponder(title)
            let titleEditor = try require(title.currentEditor() as? NSTextView, "No title editor")
            titleEditor.insertText("Draft survives app switch", replacementRange: NSRange(location: 0, length: titleEditor.string.utf16.count))
            NSApp.deactivate()
            await settle()
            checks["app_deactivation_retains_editor_and_draft"] = popup.isVisible && store.editor?.id == id
                && store.currentBoard?.cards.first { $0.id == id }?.header == "Draft survives app switch"
            NSApp.activate(ignoringOtherApps: true)
            popup.makeKeyAndOrderFront(nil)
            await settle()
            checks["reactivation_reuses_same_editor"] = popup.contentView === popupRoot && store.editor?.id == id
            store.updateCardEditorWindowSettings {
                $0.width = .init(value: 80, unit: .percent)
                $0.height = .init(value: 75, unit: .percent)
            }
            await settle()
            let expected = store.cardEditorWindowSettings.size(relativeTo: window.contentLayoutRect.size)
            checks["percentage_editor_size_uses_main_content_area"] = popup.contentView?.bounds.size == expected
            try screenshot(to: reportURL.appendingPathComponent("percentage-card-editor.png"), window: popup)
            let outside = NSEvent.mouseEvent(with: .leftMouseDown, location: CGPoint(x: 500, y: 120),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
            NSApp.postEvent(try require(outside, "No outside click"), atStart: false)
            await settle()
            checks["main_window_click_saves_and_closes_editor"] = !popup.isVisible && store.editor == nil
                && store.currentBoard?.cards.first { $0.id == id }?.header == "Draft survives app switch"
            window.setContentSize(NSSize(width: 960, height: 700)); await settle()
            try screenshot(to: reportURL.appendingPathComponent("compact-toolbar.png"), window: window)
            store.inspectCard(id); await settle()
            let shapeToolbar = try require(nativeViews(NSStackView.self, in: root).first {
                $0.identifier?.rawValue == "clue-map-shape-toolbar"
            }, "No shape toolbar")
            let shapeRect = shapeToolbar.convert(shapeToolbar.bounds, to: root)
            let searchRect = local.convert(local.bounds, to: root)
            checks["inspector_toolbar_keeps_search_clear_of_shapes"] = !shapeRect.intersects(searchRect)
            let viewport = try require(findCanvas(in: root), "No Canvas viewport")
            let canvasRect = viewport.convert(viewport.bounds, to: root)
            checks["inspector_toolbar_keeps_all_actions_accessible"] = [
                "clue-map-import-board", "clue-map-add-media", "clue-map-new-card",
                "clue-map-references-toggle", "clue-map-inspector-toggle"
            ].allSatisfy { identifier in
                guard let button = findButton(in: root, identifier: identifier) else { return false }
                let rectangle = button.convert(button.bounds, to: root)
                return rectangle.minX >= canvasRect.minX && rectangle.maxX <= canvasRect.maxX
            }
            try screenshot(to: reportURL.appendingPathComponent("compact-inspector-toolbar.png"), window: window)
            await store.flush()
        } catch { messages.append(error.localizedDescription) }
        let success = !checks.isEmpty && checks.values.allSatisfy { $0 } && messages.isEmpty
        do {
            try JSONSerialization.data(withJSONObject: ["success": success, "checks": checks, "messages": messages],
                options: [.prettyPrinted, .sortedKeys]).write(to: reportURL.appendingPathComponent("smoke-test.json"))
        } catch {
            FileHandle.standardError.write(Data("Could not save interface report: \(error.localizedDescription)\n".utf8))
            Darwin.exit(1)
        }
        Darwin.exit(success ? 0 : 1)
    }

    private static func runSearchAndHeightChecks(store: AppStore, reportURL: URL) async {
        var checks: [String: Bool] = [:]
        var messages: [String] = []
        do {
            try FileManager.default.createDirectory(at: reportURL, withIntermediateDirectories: true)
            store.createBoard(name: "Search Alpha")
            let firstBoard = try require(store.currentBoard?.id, "No first Board")
            let first = try require(store.createCard(blocks: [ContentBlock(kind: .text, text: "Shared token with complete body content.")],
                header: "Café Alpha"), "No first Card")
            store.resizeCard(first, width: 260, height: 420, final: true)
            store.moveCard(first, to: MapPoint(x: -130, y: -160), final: true)
            store.createBoard(name: "Search Beta")
            let secondBoard = try require(store.currentBoard?.id, "No second Board")
            let second = try require(store.createCard(header: "Café Beta"), "No second Card")
            var other = try require(store.currentBoard?.cards.first, "No second Card data")
            other.details = [ContentBlock(kind: .text, text: "Shared token hidden in Details.")]
            store.saveCard(other)
            store.selectBoard(firstBoard)
            store.clearSelection()
            await settle()
            let window = try require(NSApp.windows.first { $0.isVisible && $0.title == "Clue Map" }, "No main window")
            window.setContentSize(NSSize(width: 1440, height: 940))
            window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
            let root = try require(window.contentView, "No main view")
            let viewport = try require(findCanvas(in: root), "No Canvas")
            viewport.setZoom(1); viewport.focus(center: MapPoint()); await settle()
            func search(_ identifier: String, _ query: String) throws {
                let placeholder = identifier == "clue-map-search-board" ? "Search Board" : "Search all Boards"
                let field = try require(nativeViews(NSTextField.self, in: root).first {
                    $0.identifier?.rawValue == identifier || $0.accessibilityIdentifier() == identifier
                        || $0.placeholderString == placeholder
                }, "No search field " + identifier)
                window.makeFirstResponder(field)
                field.stringValue = query
                field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
            }
            try search("clue-map-search-board", "shared token")
            await settle()
            checks["current_board_search_only_matches_its_cards"] = CardSearch.results(workspace: store.workspace,
                boardID: firstBoard, query: "shared token").map(\.reference) == [NoteID(boardID: firstBoard, cardID: first)]
            try screenshot(to: reportURL.appendingPathComponent("current-board-search.png"), window: window)
            checks["current_board_result_is_clickable"] = pressAccessibleButton(in: root, label: "Café Alpha")
            await settle()
            checks["current_result_focuses_card"] = store.selectedCardID == first && store.canvasFocusNote?.boardID == firstBoard
            try search("clue-map-search-all", "CAFE")
            await settle()
            checks["all_board_search_includes_both_boards"] = CardSearch.results(workspace: store.workspace, query: "CAFE").count == 2
            try screenshot(to: reportURL.appendingPathComponent("all-boards-search.png"), window: window)
            checks["global_result_is_clickable"] = pressAccessibleButton(in: root, label: "Café Beta")
            await settle()
            checks["global_result_switches_board_and_focuses_card"] = store.currentBoard?.id == secondBoard
                && store.selectedCardID == second && store.mode == .whiteboard
            let revision = store.canvasFocusRevision
            viewport.focus(center: MapPoint(x: -2000, y: -2000))
            store.showCardInWhiteboard(NoteID(boardID: secondBoard, cardID: second))
            await settle()
            let shell = try require(viewport.canvas.cardBounds[second], "No searched shell")
            checks["same_result_refocuses_after_panning"] = store.canvasFocusRevision > revision
                && abs(viewport.visibleWorldCenter.x - shell.midX) < 1
                && abs(viewport.visibleWorldCenter.y - shell.midY) < 1
            store.showCardInWhiteboard(NoteID(boardID: firstBoard, cardID: first))
            await settle()
            let before = try require(viewport.canvas.cardBounds[first], "No tall Card")
            checks["fixture_has_manual_body_height"] = before.height == 420
            try screenshot(to: reportURL.appendingPathComponent("card-before-content-removal.png"), window: window)
            store.editCard(first)
            await settle()
            let popup = try require(NSApp.windows.first { $0.isVisible && $0.identifier?.rawValue == "clue-map-card-editor-window" }, "No Card editor")
            let form = try require(popup.contentView, "No Card form")
            let blockID = try require(store.currentBoard?.cards.first { $0.id == first }?.content.first?.id, "No Content block")
            let input = try require(nativeViews(NSTextView.self, in: form).first {
                $0.identifier?.rawValue == "clue-map-editor-text-" + blockID.uuidString
            }, "No Content text input")
            popup.makeFirstResponder(input)
            input.setSelectedRange(NSRange(location: 0, length: input.string.utf16.count))
            input.insertText("", replacementRange: input.selectedRange())
            input.delegate?.textDidChange?(Notification(name: NSText.didChangeNotification, object: input))
            await settle()
            checks["removing_content_resets_height_live"] = store.card(for: NoteID(boardID: firstBoard, cardID: first))?.height == nil
                && viewport.canvas.cardBounds[first]?.height == MapTheme.cardHeaderHeight
            try screenshot(to: reportURL.appendingPathComponent("title-only-live-preview.png"), window: popup)
            store.closeCardPopup()
            await settle()
            checks["closing_retains_compact_shell"] = viewport.canvas.cardBounds[first]?.height == MapTheme.cardHeaderHeight
            try screenshot(to: reportURL.appendingPathComponent("card-after-content-removal.png"), window: window)
            store.undo(); await settle()
            checks["undo_restores_content_and_height"] = store.currentBoard?.cards.first { $0.id == first }?.height == 420
                && store.currentBoard?.cards.first { $0.id == first }?.content.first?.text == "Shared token with complete body content."
            store.redo(); await settle()
            checks["redo_restores_compact_header"] = viewport.canvas.cardBounds[first]?.height == MapTheme.cardHeaderHeight
            await store.flush()
            let reopened = try require(await store.repository.load(), "No persisted workspace")
            checks["compact_height_persists"] = reopened.boards.first { $0.id == firstBoard }?.cards.first { $0.id == first }?.height == nil
            store.language = .chinese
            await settle()
            checks["search_fields_switch_language"] = nativeViews(NSTextField.self, in: root).contains {
                $0.placeholderString == "搜索白板"
            }
            try screenshot(to: reportURL.appendingPathComponent("search-chinese.png"), window: window)
        } catch { messages.append(error.localizedDescription) }
        let success = !checks.isEmpty && checks.values.allSatisfy { $0 } && messages.isEmpty
        do {
            try JSONSerialization.data(withJSONObject: ["success": success, "checks": checks, "messages": messages],
                options: [.prettyPrinted, .sortedKeys]).write(to: reportURL.appendingPathComponent("smoke-test.json"))
        } catch {
            FileHandle.standardError.write(Data("Could not save search/height report: \(error.localizedDescription)\n".utf8))
            Darwin.exit(1)
        }
        Darwin.exit(success ? 0 : 1)
    }

    private static func runCardGhostChecks(store: AppStore, reportURL: URL) async {
        do {
            try FileManager.default.createDirectory(at: reportURL, withIntermediateDirectories: true)
            await settle()
            let window = try require(NSApp.windows.first { $0.isVisible && $0.title == "Clue Map" }, "No main window")
            window.setContentSize(NSSize(width: 1440, height: 940))
            window.setFrameOrigin(NSPoint(x: -10_000, y: -10_000))
            let viewport = try require(window.contentView.flatMap(findCanvas), "No canvas")
            let canvas = viewport.canvas
            store.createBoard(name: "Narrow Card regression")
            var narrowIDs: [UUID] = []
            for (index, title) in ["First", "Second", "Third", "Parent"].enumerated() {
                let id = try require(store.createCard(at: MapPoint(x: -310 + Double(index) * 200, y: -70),
                    blocks: [], header: title), "No narrow Card")
                store.resizeCard(id, width: 142.13137367083075, height: 46, final: true)
                store.moveCard(id, to: MapPoint(x: -310 + Double(index) * 200, y: -70), final: true)
                narrowIDs.append(id)
            }
            store.clearSelection()
            await settle()
            viewport.setZoom(1); viewport.focus(center: MapPoint(x: 60, y: 80)); await settle()
            let parentID = try require(narrowIDs.last, "No narrow parent")
            let parentBounds = try require(canvas.cardBounds[parentID], "No narrow parent bounds")
            canvas.mouseMoved(with: try mouse(.mouseMoved, at: CGPoint(x: parentBounds.midX, y: parentBounds.midY),
                viewport: viewport, window: window))
            let bottom = try require(canvas.linkedCardGhostRects(for: parentID).first { $0.side == .bottom }, "No bottom ghost")
            let point = CGPoint(x: bottom.rectangle.midX, y: bottom.rectangle.midY)
            for _ in 0..<2 {
                canvas.mouseDown(with: try mouse(.leftMouseDown, at: point, viewport: viewport, window: window))
                canvas.mouseUp(with: try mouse(.leftMouseUp, at: point, viewport: viewport, window: window))
            }
            await settle()
            guard store.currentBoard?.cards.count == 5, store.currentBoard?.connections.count == 1,
                  let childID = store.editor?.id else {
                throw SmokeError("Repeated narrow ghost click created overlapping Cards or duplicate edges")
            }
            let popup = try require(NSApp.windows.first { $0.isVisible && $0.identifier?.rawValue == "clue-map-card-editor-window" }, "No narrow Card editor")
            try screenshot(to: reportURL.appendingPathComponent("card-editor-without-hints.png"), window: popup)
            store.closeCardPopup(); await settle()
            canvas.mouseMoved(with: try mouse(.mouseMoved, at: CGPoint(x: -500, y: 350), viewport: viewport, window: window))
            try screenshot(to: reportURL.appendingPathComponent("narrow-card-single-connection.png"), window: window)
            store.selectElements(Set(narrowIDs + [childID])); await settle()
            guard canvas.selectionOutlineBounds == canvas.selectionResizeBounds,
                  canvas.selectionResizeHandle != nil else {
                throw SmokeError("Multi-selection lost its shared outline or resize control")
            }
            try screenshot(to: reportURL.appendingPathComponent("single-multi-selection-outline.png"), window: window)
            for side in ConnectionPort.allCases {
                store.closeProperties()
                store.createBoard(name: "Card ghosts - " + side.rawValue)
                let id = try require(store.createCard(at: MapPoint(x: -160, y: -70), blocks: [], header: "Explore this idea"), "No parent Card")
                if side == .left || side == .right { store.inspectCard(id) }
                await settle()
                viewport.setZoom(0.75)
                viewport.focus(center: MapPoint())
                await settle()
                let bounds = try require(canvas.cardBounds[id], "No Card shell")
                let camera = viewport.cameraViewport
                let pixel = viewport.worldToView(bounds.origin)
                let inspectorOpen = store.isCardInspectorVisible
                canvas.mouseMoved(with: try mouse(.mouseMoved, at: CGPoint(x: bounds.midX, y: bounds.midY), viewport: viewport, window: window))
                let ghosts = canvas.linkedCardGhostRects(for: id)
                guard ghosts.count == 4, Set(ghosts.map(\.side)) == Set(ConnectionPort.allCases) else {
                    throw SmokeError("Expected four Card ghost directions")
                }
                if side == .top { try screenshot(to: reportURL.appendingPathComponent("card-four-ghosts.png"), window: window) }
                let ghost = try require(ghosts.first { $0.side == side }, "No directional ghost")
                let point = CGPoint(x: ghost.rectangle.midX, y: ghost.rectangle.midY)
                canvas.mouseDown(with: try mouse(.leftMouseDown, at: point, viewport: viewport, window: window))
                canvas.mouseUp(with: try mouse(.leftMouseUp, at: point, viewport: viewport, window: window))
                await settle()
                let child = try require(store.currentBoard?.cards.last, "No linked Card")
                guard store.currentBoard?.cards.count == 2, store.editor?.id == child.id,
                      child.position == MapPoint(x: ghost.rectangle.minX, y: ghost.rectangle.minY),
                      child.width == ghost.rectangle.width, child.height == ghost.rectangle.height, !child.isNote,
                      store.currentBoard?.connections.count == 1,
                      store.currentBoard?.connections.first?.type == .free,
                      viewport.cameraViewport == camera, viewport.worldToView(bounds.origin) == pixel,
                      store.isCardInspectorVisible == inspectorOpen else {
                    throw SmokeError("Directional Card creation changed camera, template or properties visibility")
                }
                store.closeCardPopup()
                await settle()
                let childBounds = try require(canvas.cardBounds[child.id], "No linked Card shell")
                canvas.mouseMoved(with: try mouse(.mouseMoved, at: CGPoint(x: childBounds.midX, y: childBounds.midY), viewport: viewport, window: window))
                let siblings = canvas.linkedCardGhostRects(for: id).filter { $0.side == side }
                guard canvas.hoveredNodeID == id, siblings.count == 2,
                      siblings.allSatisfy({ !$0.rectangle.intersects(childBounds) }) else {
                    try screenshot(to: reportURL.appendingPathComponent("card-ghost-failure.png"), window: window)
                    throw SmokeError("Card siblings failed for \(side.rawValue): hovered=\(String(describing: canvas.hoveredNodeID)), parent=\(id), child=\(childBounds), siblings=\(siblings)")
                }
                if side == .right { try screenshot(to: reportURL.appendingPathComponent("card-sibling-ghosts.png"), window: window) }
            }
            await store.flush()
            guard store.saveStatus != .failed else { throw SmokeError("Card ghost save failed") }
            try JSONSerialization.data(withJSONObject: ["success": true, "directions": 4,
                "cameraAndPropertiesPreserved": true, "siblingsAvoidExistingCards": true,
                "narrowGhostRepeatClickCreatesOneCardAndEdge": true, "sharedSelectionOutline": true], options: [.prettyPrinted])
                .write(to: reportURL.appendingPathComponent("smoke-test.json"))
            NSApp.terminate(nil)
        } catch {
            FileHandle.standardError.write(Data("Card ghost checks failed: \(error.localizedDescription)\n".utf8))
            Darwin.exit(1)
        }
    }

    private static func runShowcaseCapture(store: AppStore, reportURL: URL) async {
        do {
            try FileManager.default.createDirectory(at: reportURL, withIntermediateDirectories: true)
            let boards = store.workspace.boards
            guard boards.map(\.name) == ["Research studio", "Visual workflow", "Field notebook"],
                  let researchCard = boards[0].cards.first, let note = boards[2].cards.first else {
                throw SmokeError("Showcase capture requires the generated example workspace")
            }
            await settle()
            let window = try require(NSApp.windows.first { $0.isVisible && $0.title == "Clue Map" }, "No main window")
            window.setContentSize(NSSize(width: 1440, height: 940))
            NSApp.appearance = NSAppearance(named: .aqua)
            store.setMode(.whiteboard)
            store.selectBoard(boards[0].id)
            await settle()
            let canvas = try require(window.contentView.flatMap(findCanvas)?.canvas, "No showcase canvas")
            guard canvas.cardBounds.count == boards[0].cards.count,
                  canvas.routedLines.count == boards[0].connections.count else {
                throw SmokeError("Research Cards or routes have not rendered")
            }
            try screenshot(to: reportURL.appendingPathComponent("research-canvas.png"), window: window)
            store.editCard(researchCard.id)
            await settle()
            let popup = try require(NSApp.windows.first { $0.isVisible && $0.accessibilityLabel() == "Card editor" }, "No Card popup")
            try screenshot(to: reportURL.appendingPathComponent("card-editor.png"), window: popup)
            store.closeCardPopup()
            store.selectBoard(boards[1].id)
            await settle()
            guard canvas.routedLines.count == boards[1].connections.count else {
                throw SmokeError("Workflow routes have not rendered")
            }
            try screenshot(to: reportURL.appendingPathComponent("visual-workflow.png"), window: window)
            store.selectBoard(boards[2].id)
            store.setMode(.notes)
            store.selectNote(NoteID(boardID: boards[2].id, cardID: note.id))
            window.makeKeyAndOrderFront(nil)
            await settle()
            try screenshot(to: reportURL.appendingPathComponent("notes-workspace.png"), window: window)
            store.setMode(.whiteboard)
            store.selectBoard(boards[0].id)
            await store.flush()
            guard store.saveStatus != .failed else { throw SmokeError("Showcase save failed") }
            guard store.workspace.boards.map(\.cards) == boards.map(\.cards) else {
                throw SmokeError("Capturing the showcase changed Card content or geometry")
            }
            let data = try JSONSerialization.data(withJSONObject: ["success": true, "screenshots": 4], options: [.prettyPrinted])
            try data.write(to: reportURL.appendingPathComponent("smoke-test.json"))
            NSApp.terminate(nil)
        } catch {
            FileHandle.standardError.write(Data("Showcase capture failed: \(error.localizedDescription)\n".utf8))
            Darwin.exit(1)
        }
    }

    private static func runDirectEditingChecks(store: AppStore, reportURL: URL) async {
        var checks: [String: Bool] = [:]
        var messages: [String] = []
        do {
            try FileManager.default.createDirectory(at: reportURL, withIntermediateDirectories: true)
            await settle()
            let window = try require(NSApp.windows.first { $0.isVisible && $0.title == "Clue Map" }, "No main window")
            let root = try require(window.contentView, "No main content")
            window.setContentSize(NSSize(width: 1400, height: 900))
            store.createBoard(name: "Direct editing"); await settle()
            let viewport = try require(findCanvas(in: root), "No canvas")
            let canvas = viewport.canvas
            let frameID = try require(store.createPresetFrame(at: MapPoint(x: -100, y: -120)), "No filled Frame")
            let frame = try require(store.currentFrame, "No default Frame")
            checks["factory_defaults_140_60_radius_10"] = frame.width == 140 && frame.height == 60 && frame.cornerRadius == 10
            store.closeProperties(); await settle()
            let point = CGPoint(x: -100, y: -120)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try mouse(type, at: point, viewport: viewport, window: window)
                if type == .leftMouseDown { canvas.mouseDown(with: event) } else { canvas.mouseUp(with: event) }
            }
            checks["single_click_only_selects"] = store.selectedFrameID == frameID && !store.isFrameInspectorVisible
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try mouse(type, at: point, viewport: viewport, window: window, clickCount: 2)
                if type == .leftMouseDown { canvas.mouseDown(with: event) } else { canvas.mouseUp(with: event) }
            }
            await settle()
            let inline = try require(canvas.textFrameEditor, "No filled Frame inline editor")
            checks["inline_editor_preserves_frame_background_and_outline"] = !inline.drawsBackground
                && !inline.contentView.drawsBackground && !inline.textView.drawsBackground
                && (inline.layer?.borderWidth ?? 0) == 0
            inline.textView.insertText("A filled frame", replacementRange: NSRange(location: 0, length: inline.textView.string.utf16.count))
            try screenshot(to: reportURL.appendingPathComponent("clue-map-filled-frame-inline.png"), window: window)
            canvas.finishEditingTextFrame(save: true); await settle()
            checks["filled_frame_inline_commit"] = store.currentFrame?.text == "A filled frame" && !store.isFrameInspectorVisible
            let menu = try require(canvas.menu(for: try mouse(.rightMouseDown, at: point, viewport: viewport, window: window)), "No Frame menu")
            checks["right_click_preserves_actions_menu"] = ["Open properties", "Bring to Front", "Send to Back", "Bring Forward", "Send Backward"].allSatisfy { title in menu.items.contains { $0.title == title } }
                && !store.isFrameInspectorVisible
            let properties = try require(menu.items.first { $0.title == "Open properties" }, "No properties command")
            NSApp.sendAction(try require(properties.action, "No properties action"), to: properties.target, from: properties)
            await settle()
            checks["temporary_properties_hide_frame_name"] = store.isFrameInspectorVisible && !store.isInspectorPinned
                && !nativeViews(NSTextField.self, in: root).contains { $0.identifier?.rawValue == "clue-map-frame-title" }
            let outside = CGPoint(x: -400, y: 280)
            canvas.mouseDown(with: try mouse(.leftMouseDown, at: outside, viewport: viewport, window: window))
            canvas.mouseUp(with: try mouse(.leftMouseUp, at: outside, viewport: viewport, window: window)); await settle()
            checks["outside_closes_temporary_properties"] = !store.isFrameInspectorVisible && !store.isInspectorPinned
            try require(findButton(in: root, identifier: "clue-map-inspector-toggle"), "No pin button").performClick(nil)
            await settle()
            let pinnedWidth = viewport.bounds.width
            canvas.mouseDown(with: try mouse(.leftMouseDown, at: point, viewport: viewport, window: window))
            canvas.mouseUp(with: try mouse(.leftMouseUp, at: point, viewport: viewport, window: window)); await settle()
            checks["pinned_properties_follow_selection"] = store.isInspectorPinned && store.isFrameInspectorVisible
            canvas.mouseDown(with: try mouse(.leftMouseDown, at: outside, viewport: viewport, window: window))
            canvas.mouseUp(with: try mouse(.leftMouseUp, at: outside, viewport: viewport, window: window)); await settle()
            checks["pinned_properties_survive_outside"] = store.isInspectorPinned && viewport.bounds.width == pinnedWidth
            try require(findButton(in: root, identifier: "clue-map-inspector-toggle"), "No unpin button").performClick(nil)
            await settle()
            checks["toolbar_closes_pinned_properties"] = !store.isInspectorPinned && viewport.bounds.width > pinnedWidth
            let cardID = try require(store.createCard(at: MapPoint(x: 150, y: 100),
                blocks: [ContentBlock(kind: .text, text: "Live preview")], header: "Popup card"), "No popup Card")
            await settle()
            let cardBounds = try require(canvas.cardBounds[cardID], "No Card bounds")
            let cardPoint = CGPoint(x: cardBounds.minX + 80, y: cardBounds.minY + 22)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try mouse(type, at: cardPoint, viewport: viewport, window: window, clickCount: 2)
                if type == .leftMouseDown { canvas.mouseDown(with: event) } else { canvas.mouseUp(with: event) }
            }
            await settle()
            let popup = try require(NSApp.windows.first { $0.isVisible && $0.accessibilityLabel() == "Card editor" }, "No Card popup")
            let form = try require(popup.contentView, "No popup content")
            checks["popup_has_no_geometry_or_done_cancel"] = !nativeViews(NSTextField.self, in: form).contains { $0.identifier?.rawValue == "clue-map-editor-width" }
                && !nativeViews(NSButton.self, in: form).contains { ["clue-map-editor-done", "clue-map-editor-cancel"].contains($0.identifier?.rawValue ?? "") }
            try screenshot(to: reportURL.appendingPathComponent("clue-map-card-popup.png"), window: popup)
            let title = try require(nativeViews(NSTextField.self, in: form).first {
                $0.identifier?.rawValue == "clue-map-editor-title" || $0.accessibilityIdentifier() == "clue-map-editor-title"
                    || ($0.isEditable && $0.stringValue == "Popup card")
            }, "No popup title")
            popup.makeFirstResponder(title)
            let titleEditor = try require(title.currentEditor() as? NSTextView, "No popup native title editor")
            titleEditor.insertText("Autosaved popup title", replacementRange: NSRange(location: 0, length: titleEditor.string.utf16.count))
            await settle()
            checks["popup_saves_without_closing"] = store.currentBoard?.cards.first { $0.id == cardID }?.header == "Autosaved popup title"
            try screenshot(to: reportURL.appendingPathComponent("clue-map-card-popup.png"), window: popup)
            NSApp.postEvent(try mouse(.leftMouseDown, at: outside, viewport: viewport, window: window), atStart: false)
            NSApp.postEvent(try mouse(.leftMouseUp, at: outside, viewport: viewport, window: window), atStart: false)
            await settle()
            checks["outside_saves_and_closes_popup"] = store.editor == nil && !popup.isVisible
                && store.currentBoard?.cards.first { $0.id == cardID }?.header == "Autosaved popup title"
            window.makeKeyAndOrderFront(nil); await settle()
            checks["settings_opens"] = pressAccessibleButton(in: root, label: "Settings")
            await settle()
            guard store.isSettingsVisible else { throw SmokeError("No Settings page") }
            let settings = window
            let settingsRoot = try require(settings.contentView, "No Settings content")
            checks["settings_has_no_click_trigger_picker"] = !nativeViews(NSButton.self, in: settingsRoot).contains {
                ["Single click", "Double click", "Right click"].contains($0.title)
            }
            try screenshot(to: reportURL.appendingPathComponent("clue-map-direct-edit-settings.png"), window: settings)
            store.closeSettings()
            await store.flush()
            let saved = try require(try await store.repository.load(), "No persisted edits")
            checks["edits_persist"] = saved.boards.flatMap(\.frames).contains { $0.id == frameID && $0.text == "A filled frame" }
                && saved.boards.flatMap(\.cards).contains { $0.id == cardID && $0.header == "Autosaved popup title" }
        } catch { messages.append(error.localizedDescription) }
        let success = !checks.isEmpty && checks.values.allSatisfy { $0 } && messages.isEmpty
        let data = try? JSONSerialization.data(withJSONObject: ["success": success, "checks": checks, "messages": messages], options: [.prettyPrinted, .sortedKeys])
        try? data?.write(to: reportURL.appendingPathComponent("smoke-test.json"), options: .atomic)
        if success { NSApp.terminate(nil) } else { Darwin.exit(1) }
    }

    private static func runFramePresetChecks(store: AppStore, reportURL: URL) async {
        var checks: [String: Bool] = [:]
        var messages: [String] = []
        do {
            try FileManager.default.createDirectory(at: reportURL, withIntermediateDirectories: true)
            await settle()
            let window = try require(NSApp.windows.first { $0.isVisible && $0.contentView != nil }, "No preset window")
            let root = try require(window.contentView, "No preset root")
            window.setContentSize(NSSize(width: 1360, height: 880))
            store.createBoard(name: "Frame preset"); await settle()
            let viewport = try require(findCanvas(in: root), "No preset canvas")
            let toolbar = try require(nativeViews(NSStackView.self, in: root).first {
                $0.identifier?.rawValue == "clue-map-shape-toolbar"
            }, "No preset toolbar")
            let buttons = toolbar.arrangedSubviews.compactMap { $0 as? NSButton }
            checks["four_ordered_direct_icons"] = buttons.map { $0.identifier?.rawValue } == FrameToolbar.Item.allCases.map(\.identifier)
                && buttons.allSatisfy { $0.image != nil && $0.menu == nil && $0.title.isEmpty }
            checks["toolbar_centered"] = abs(toolbar.convert(toolbar.bounds, to: root).midX - viewport.convert(viewport.bounds, to: root).midX) < 1
            try require(buttons.first, "No preset button").performClick(nil); await settle()
            let first = try require(store.currentFrame, "Preset button did not create a Frame")
            viewport.setZoom(1); viewport.focus(center: MapPoint(x: first.position.x + 60, y: first.position.y + 30))
            await settle()
            checks["exact_default_geometry_and_style"] = first.width == 120 && first.height == 60
                && first.shape == .roundedRectangle && first.title.isEmpty && first.text.isEmpty
                && first.fillColor == ConnectionColor(red: 1, green: 1, blue: 1) && first.fillOpacity == 1
                && first.appearance == FramePresetSettings().appearance && store.isFrameInspectorVisible
            let bounds = try require(viewport.canvas.frameBounds[first.id], "Preset not laid out")
            let center = viewport.worldToView(CGPoint(x: bounds.midX, y: bounds.midY))
            let sample = CGRect(x: center.x - 2, y: center.y - 2, width: 4, height: 4)
            let bitmap = try require(viewport.canvas.bitmapImageRepForCachingDisplay(in: sample), "No preset pixels")
            viewport.canvas.cacheDisplay(in: sample, to: bitmap)
            let pixel = try require(bitmap.colorAt(x: 1, y: 1)?.usingColorSpace(.sRGB), "No preset center color")
            checks["rendered_fill_is_opaque_white"] = pixel.redComponent > 0.99 && pixel.greenComponent > 0.99 && pixel.blueComponent > 0.99
            try screenshot(to: reportURL.appendingPathComponent("clue-map-frame-preset.png"), window: window)
            checks["settings_opens"] = pressAccessibleButton(in: root, label: "Settings")
            await settle()
            guard store.isSettingsVisible else { throw SmokeError("No Settings page") }
            let settings = window
            let settingsRoot = try require(settings.contentView, "No preset Settings root")
            let widthField = try require(nativeViews(NSTextField.self, in: settingsRoot).first {
                $0.isEditable && $0.stringValue == "120"
            }, "No preset width field")
            settings.makeFirstResponder(widthField)
            let widthEditor = try require(widthField.currentEditor() as? NSTextView, "No preset width editor")
            widthEditor.insertText("180", replacementRange: NSRange(location: 0, length: widthEditor.string.utf16.count))
            settings.makeFirstResponder(nil); await settle()
            checks["native_width_edit_updates_defaults"] = store.framePreset.width == 180
            let radiusField = try require(nativeViews(NSTextField.self, in: settingsRoot).first {
                $0.isEditable && $0.stringValue == "18"
            }, "No default corner radius field")
            settings.makeFirstResponder(radiusField)
            let radiusEditor = try require(radiusField.currentEditor() as? NSTextView, "No default radius editor")
            radiusEditor.insertText("9", replacementRange: NSRange(location: 0, length: radiusEditor.string.utf16.count))
            settings.makeFirstResponder(nil); await settle()
            checks["native_radius_edit_updates_defaults"] = store.framePreset.cornerRadius == 9
            let blue = try require(findButton(in: settingsRoot, identifier: "clue-map-settings-frame-fill-color-blue"), "No Settings fill swatch")
            blue.scrollToVisible(blue.bounds)
            blue.performClick(nil); await settle()
            checks["settings_updates_future_defaults_only"] = store.framePreset.fillColor != first.fillColor
                && store.currentBoard?.frames.first { $0.id == first.id } == first
            try screenshot(to: reportURL.appendingPathComponent("clue-map-frame-preset-settings.png"), window: settings)
            store.closeSettings()
            buttons.first?.performClick(nil); await settle()
            checks["next_toolbar_creation_uses_settings"] = store.currentFrame?.fillColor == store.framePreset.fillColor
                && store.currentFrame?.width == 180 && store.currentFrame?.cornerRadius == 9 && store.currentFrame?.id != first.id
            store.undo(); await settle()
            checks["creation_undo_preserves_previous_frame"] = store.currentBoard?.frames == [first]
            store.selectFrame(first.id); await settle()
            let frameRadius = try require(nativeViews(NSTextField.self, in: root).first {
                $0.isEditable && ($0.placeholderString == "Corner radius" || $0.accessibilityLabel() == "Frame Corner radius")
            }, "No inspector corner radius field")
            frameRadius.scrollToVisible(frameRadius.bounds)
            window.makeFirstResponder(frameRadius)
            let frameRadiusEditor = try require(frameRadius.currentEditor() as? NSTextView, "No inspector radius editor")
            frameRadiusEditor.insertText("6", replacementRange: NSRange(location: 0, length: frameRadiusEditor.string.utf16.count))
            window.makeFirstResponder(nil); await settle()
            store.endFrameEdit()
            let parent = try require(store.currentFrame, "No radius-edited Frame")
            checks["inspector_radius_changes_live"] = parent.cornerRadius == 6
            try screenshot(to: reportURL.appendingPathComponent("clue-map-frame-corner-radius.png"), window: window)
            let canvas = viewport.canvas
            for port in ConnectionPort.allCases {
                store.selectFrame(parent.id); await settle()
                canvas.mouseMoved(with: try mouse(.mouseMoved, at: CGPoint(x: bounds.midX, y: bounds.midY),
                    viewport: viewport, window: window))
                let ghosts = canvas.linkedFrameGhostRects(for: first.id)
                checks["four_frame_ghosts_visible"] = ghosts.count == 4 && canvas.hoveredNodeID == first.id
                if port == .top {
                    try screenshot(to: reportURL.appendingPathComponent("clue-map-frame-four-ghosts.png"), window: window)
                }
                let ghost = try require(ghosts.first { $0.side == port }?.rectangle, "No directional Frame ghost")
                let point = CGPoint(x: ghost.midX, y: ghost.midY)
                canvas.mouseMoved(with: try mouse(.mouseMoved, at: point, viewport: viewport, window: window))
                canvas.mouseDown(with: try mouse(.leftMouseDown, at: point, viewport: viewport, window: window))
                canvas.mouseUp(with: try mouse(.leftMouseUp, at: point, viewport: viewport, window: window))
                await settle()
                let child = try require(store.currentFrame, "Ghost did not create its Frame")
                let edge = try require(store.currentBoard?.connections.last, "Ghost did not create its Free edge")
                checks["ghost_creates_linked_frame_" + port.rawValue] = child.id != parent.id
                    && child.position == MapPoint(x: ghost.minX, y: ghost.minY)
                    && child.width == parent.width && child.height == parent.height && child.cornerRadius == 6
                    && child.appearance == parent.appearance && child.fillColor == parent.fillColor
                    && child.title.isEmpty && child.text.isEmpty && store.isFrameInspectorVisible
                    && edge.a == parent.id && edge.b == child.id && edge.type == .free
                store.undo(); await settle()
                checks["ghost_creation_undo_" + port.rawValue] = store.currentBoard?.frames == [parent]
                    && store.currentBoard?.connections.isEmpty == true
                store.redo(); await settle()
                checks["ghost_creation_redo_" + port.rawValue] = store.currentBoard?.frames == [parent, child]
                    && store.currentBoard?.connections == [edge]
                store.undo(); await settle()
            }
            for inspectorOpen in [true, false] {
                store.selectFrame(parent.id, revealInspector: inspectorOpen); await settle()
                let camera = viewport.cameraViewport
                let screenOrigin = viewport.worldToView(bounds.origin)
                for index in 0..<3 {
                    if index == 0 {
                        canvas.mouseMoved(with: try mouse(.mouseMoved, at: CGPoint(x: bounds.midX, y: bounds.midY),
                            viewport: viewport, window: window))
                    }
                    let candidates = canvas.linkedFrameGhostRects(for: parent.id).filter { $0.side == .right }
                    checks["sibling_slot_count_\(inspectorOpen)_\(index)"] = candidates.count == (index == 0 ? 1 : 2)
                    let candidate = try require(index == 2 ? candidates.last : candidates.first, "No sibling continuation slot")
                    let point = CGPoint(x: candidate.rectangle.midX, y: candidate.rectangle.midY)
                    canvas.mouseMoved(with: try mouse(.mouseMoved, at: point, viewport: viewport, window: window))
                    canvas.mouseDown(with: try mouse(.leftMouseDown, at: point, viewport: viewport, window: window))
                    canvas.mouseUp(with: try mouse(.leftMouseUp, at: point, viewport: viewport, window: window))
                    await settle()
                    canvas.mouseMoved(with: try mouse(.mouseMoved, at: point, viewport: viewport, window: window))
                    checks["sibling_origin_and_camera_\(inspectorOpen)_\(index)"] =
                        canvas.hoveredNodeID == parent.id && viewport.cameraViewport == camera
                        && viewport.worldToView(bounds.origin) == screenOrigin
                        && store.isFrameInspectorVisible == inspectorOpen
                        && store.currentBoard?.connections.count == index + 1
                        && store.currentBoard?.connections.allSatisfy { $0.a == parent.id && $0.type == .free } == true
                    checks["sibling_hover_\(inspectorOpen)_\(index)"] = canvas.hoveredNodeID == parent.id
                    checks["sibling_camera_\(inspectorOpen)_\(index)"] = viewport.cameraViewport == camera
                    checks["sibling_pixels_\(inspectorOpen)_\(index)"] = viewport.worldToView(bounds.origin) == screenOrigin
                    checks["sibling_inspector_\(inspectorOpen)_\(index)"] = store.isFrameInspectorVisible == inspectorOpen
                    checks["sibling_edges_\(inspectorOpen)_\(index)"] = store.currentBoard?.connections.count == index + 1
                    if index == 0 {
                        try screenshot(to: reportURL.appendingPathComponent("clue-map-sibling-ghosts-\(inspectorOpen).png"), window: window)
                    }
                }
                for _ in 0..<3 { store.undo(); await settle() }
                checks["sibling_creation_undo_\(inspectorOpen)"] = store.currentBoard?.frames == [parent]
                    && store.currentBoard?.connections.isEmpty == true
            }
            await store.flush()
            let saved = try require(try await store.repository.load(), "No saved preset Board")
            checks["preset_and_corner_radius_persist"] = saved.boards.flatMap(\.frames).contains(parent)
        } catch { messages.append(error.localizedDescription) }
        let success = !checks.isEmpty && checks.values.allSatisfy { $0 } && messages.isEmpty
        let data = try? JSONSerialization.data(withJSONObject: ["success": success, "checks": checks, "messages": messages], options: [.prettyPrinted, .sortedKeys])
        try? data?.write(to: reportURL.appendingPathComponent("smoke-test.json"), options: .atomic)
        if success { NSApp.terminate(nil) } else { Darwin.exit(1) }
    }

    private static func runTemplateChecks(store: AppStore, reportURL: URL) async {
        var checks: [String: Bool] = [:]
        var messages: [String] = []
        do {
            try FileManager.default.createDirectory(at: reportURL, withIntermediateDirectories: true)
            await settle()
            let window = try require(NSApp.windows.first { $0.isVisible && $0.contentView != nil }, "No template window")
            let root = try require(window.contentView, "No template root")
            window.setContentSize(NSSize(width: 1360, height: 880)); window.makeKeyAndOrderFront(nil)
            store.createBoard(name: "Toolbar and text"); await settle()
            let viewport = try require(findCanvas(in: root), "No template canvas")
            let canvas = viewport.canvas
            let shapes = FrameToolbar.Item.allCases.compactMap { findButton(in: root, identifier: $0.identifier) }
            let toolbar = try require(nativeViews(NSStackView.self, in: root).first { $0.identifier?.rawValue == "clue-map-shape-toolbar" }, "No shape icon row")
            checks["template_toolbar_has_four_direct_shape_icons"] = shapes.count == 4 && shapes.allSatisfy { $0.image != nil && $0.menu == nil && $0.title.isEmpty }
            let toolbarRect = toolbar.convert(toolbar.bounds, to: root)
            let canvasRect = viewport.convert(viewport.bounds, to: root)
            checks["template_shape_icons_are_centered"] = abs(toolbarRect.midX - canvasRect.midX) < 1
            try screenshot(to: reportURL.appendingPathComponent("clue-map-centered-toolbar.png"), window: window)
            let inventory = nativeViews(NSButton.self, in: root).map { ["title": $0.title, "identifier": $0.identifier?.rawValue ?? "", "accessibilityIdentifier": $0.accessibilityIdentifier() ?? "", "label": $0.accessibilityLabel() ?? ""] }
            try JSONSerialization.data(withJSONObject: inventory, options: [.prettyPrinted, .sortedKeys]).write(to: reportURL.appendingPathComponent("native-toolbar-controls.json"))
            let mediaButton = try require(findButton(in: root, identifier: "clue-map-add-media"), "No direct Add Media button")
            let cardButton = try require(findButton(in: root, identifier: "clue-map-new-card"), "No direct Add Card button")
            let referenceButton = try require(findButton(in: root, identifier: "clue-map-references-toggle"), "No direct References button")
            let toggleButton = try require(findButton(in: root, identifier: "clue-map-inspector-toggle"), "No right inspector toggle")
            let rightButtons = [mediaButton, cardButton, referenceButton, toggleButton]
            let rightPositions = rightButtons.map { $0.convert($0.bounds, to: root).midX }
            checks["template_right_buttons_are_direct_and_ordered"] = rightButtons.allSatisfy { $0.menu == nil } && zip(rightPositions, rightPositions.dropFirst()).allSatisfy { pair in pair.0 < pair.1 }
            try screenshot(to: reportURL.appendingPathComponent("clue-map-centered-toolbar.png"), window: window)
            findButton(in: root, identifier: "clue-map-shape-roundedRectangle")?.performClick(nil); await settle()
            checks["template_shape_icon_creates_selected_frame_with_empty_name"] = store.currentFrame?.shape == .roundedRectangle && store.currentFrame?.title.isEmpty == true && store.isFrameInspectorVisible
            findButton(in: root, identifier: "clue-map-inspector-toggle")?.performClick(nil); await settle()
            checks["template_right_toggle_closes_current_frame_inspector"] = !store.isFrameInspectorVisible
            let newFrame = try require(store.currentFrame, "No new Frame")
            let frameClick = CGPoint(x: newFrame.position.x + 80, y: newFrame.position.y)
            canvas.mouseDown(with: try mouse(.leftMouseDown, at: frameClick, viewport: viewport, window: window))
            canvas.mouseUp(with: try mouse(.leftMouseUp, at: frameClick, viewport: viewport, window: window)); await settle()
            checks["template_frame_click_reopens_right_inspector"] = store.isFrameInspectorVisible && store.currentFrame?.id == newFrame.id
            store.updateFrame(newFrame.id) { $0.title = "Research group" }; await settle()
            let titlePositions = FrameTitlePosition.allCases.compactMap { findButton(in: root, identifier: "clue-map-frame-title-position-" + $0.rawValue) }
            checks["template_frame_inspector_has_six_title_positions"] = titlePositions.count == 6
            let placement = try require(nativeViews(NSSegmentedControl.self, in: root).first { $0.segmentCount == 2 && $0.label(forSegment: 0) == "Inside" && $0.label(forSegment: 1) == "Outside" }, "No Frame title placement control")
            titlePositions.last?.performClick(nil)
            placement.selectedSegment = 0; placement.sendAction(placement.action, to: placement.target); await settle()
            let insideTitle = try require(canvas.frameTitleBounds(for: newFrame.id), "No Frame title bounds")
            let insideFrame = try require(canvas.frameBounds[newFrame.id], "No Frame bounds")
            checks["template_frame_title_updates_bottom_right_inside_live"] = store.currentFrame?.titlePosition == .bottomRight && store.currentFrame?.titlePlacement == .inside
                && insideFrame.contains(insideTitle) && insideTitle.midX > insideFrame.midX && insideTitle.midY > insideFrame.midY
            try screenshot(to: reportURL.appendingPathComponent("clue-map-frame-title-inspector.png"), window: window)
            let frameName = try require(nativeViews(NSTextField.self, in: root).first { $0.identifier?.rawValue == "clue-map-frame-title" }, "No native Frame name field")
            frameName.stringValue = "Completed outside the Frame"
            frameName.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: frameName))
            let outsideFrame = CGPoint(x: insideFrame.maxX + 24, y: insideFrame.minY - 24)
            canvas.mouseDown(with: try mouse(.leftMouseDown, at: outsideFrame, viewport: viewport, window: window))
            canvas.mouseUp(with: try mouse(.leftMouseUp, at: outsideFrame, viewport: viewport, window: window)); await settle()
            checks["template_outside_frame_click_completes_properties_and_focus"] = store.selectedElementIDs.isEmpty && store.selectedFrameID == nil && !store.isFrameInspectorVisible
                && store.currentBoard?.frames.first { $0.id == newFrame.id }?.title == "Completed outside the Frame"
            checks["template_reference_action_opens_inspector"] = pressAccessibleButton(in: root, label: "References")
            await settle()
            findButton(in: root, identifier: "clue-map-inspector-toggle")?.performClick(nil); await settle()
            checks["template_right_toggle_closes_references"] = !store.isReferencesInspectorVisible
            let annotationID = try require(store.createFrame(at: MapPoint(x: 0, y: -180), shape: .text), "No standalone text")
            store.updateFrame(annotationID) { $0.text = "Click to edit this annotation" }
            viewport.setZoom(1); viewport.focus(center: MapPoint()); await settle()
            checks["template_text_selection_does_not_open_properties"] = !store.isFrameInspectorVisible
            let textBounds = try require(canvas.frameBounds[annotationID], "No annotation bounds")
            let textPoint = CGPoint(x: textBounds.midX, y: textBounds.midY)
            canvas.mouseDown(with: try mouse(.leftMouseDown, at: textPoint, viewport: viewport, window: window))
            canvas.mouseUp(with: try mouse(.leftMouseUp, at: textPoint, viewport: viewport, window: window)); await settle()
            let text = try require(nativeViews(NSTextView.self, in: canvas).first { $0.accessibilityIdentifier() == "clue-map-text-frame-editor-" + annotationID.uuidString }, "No direct Text editor")
            checks["template_single_click_opens_direct_text_editor"] = canvas.editingTextFrameID == annotationID && text.isEditable
            window.makeFirstResponder(text); text.selectAll(nil); text.insertText("Edited directly on the canvas", replacementRange: NSRange(location: NSNotFound, length: 0))
            try screenshot(to: reportURL.appendingPathComponent("clue-map-inline-text-edit.png"), window: window)
            let outside = CGPoint(x: -460, y: 250)
            canvas.mouseDown(with: try mouse(.leftMouseDown, at: outside, viewport: viewport, window: window))
            canvas.mouseUp(with: try mouse(.leftMouseUp, at: outside, viewport: viewport, window: window)); await settle()
            checks["template_outside_click_commits_inline_text"] = store.currentBoard?.frames.first { $0.id == annotationID }?.text == "Edited directly on the canvas"
                && canvas.editingTextFrameID == nil
            checks["template_outside_text_click_clears_selection"] = store.selectedElementIDs.isEmpty && store.selectedFrameID == nil
            let textBoardID = try require(store.currentBoard?.id, "No annotation Board")
            canvas.mouseDown(with: try mouse(.leftMouseDown, at: textPoint, viewport: viewport, window: window))
            canvas.mouseUp(with: try mouse(.leftMouseUp, at: textPoint, viewport: viewport, window: window)); await settle()
            let navigationText = try require(canvas.textFrameEditor?.textView, "No annotation editor before navigation")
            navigationText.insertText("Saved before Board navigation", replacementRange: NSRange(location: NSNotFound, length: 0))
            store.createBoard(name: "Linked card templates"); await settle()
            checks["template_board_navigation_saves_focused_text_to_owner"] = canvas.editingTextFrameID == nil
                && store.workspace.boards.first { $0.id == textBoardID }?.frames.first { $0.id == annotationID }?.text == "Saved before Board navigation"
            let parentID = try require(store.createCard(blocks: [ContentBlock(kind: .markdown, text: "# Source content")], header: "Source title"), "No source card")
            var parent = try require(store.currentBoard?.cards.first, "No source content")
            parent.details = [ContentBlock(kind: .text, text: "Source details")]; store.saveCard(parent)
            store.resizeCard(parentID, width: 520, height: 450, final: true); await settle()
            let shell = try require(canvas.cardBounds[parentID], "No source shell")
            viewport.focus(center: MapPoint(x: shell.midX + 160, y: shell.midY)); await settle()
            let disclosure = try require(findButton(in: canvas, identifier: "clue-map-disclosure-" + parentID.uuidString), "No source Details row")
            let disclosureRect = disclosure.convert(disclosure.bounds, to: canvas)
            let shellBottom = viewport.worldToView(CGPoint(x: shell.midX, y: shell.maxY)).y
            checks["template_manual_card_details_stays_at_bottom"] = abs(disclosureRect.maxY - shellBottom) < 1
            canvas.mouseMoved(with: try mouse(.mouseMoved, at: CGPoint(x: shell.midX, y: shell.minY + 20), viewport: viewport, window: window))
            let ghost = try require(canvas.linkedCardGhostRect(for: parentID), "No compact ghost")
            checks["template_ghost_matches_parent_shell"] = ghost.size == shell.size
            let ghostPoint = CGPoint(x: ghost.midX, y: ghost.midY)
            canvas.mouseDown(with: try mouse(.leftMouseDown, at: ghostPoint, viewport: viewport, window: window))
            canvas.mouseUp(with: try mouse(.leftMouseUp, at: ghostPoint, viewport: viewport, window: window)); await settle()
            let child = try require(store.currentBoard?.cards.first { $0.id != parentID }, "No template child")
            let panel = try require(cardEditorWindow(in: window), "No automatic child editor")
            let form = try require(panel.contentView, "No child form")
            checks["template_child_has_only_one_corresponding_block_per_section"] = child.content.count == 1 && child.content[0].kind == .markdown
                && child.details.count == 1 && child.details[0].kind == .text && child.content[0].text.isEmpty && child.details[0].text.isEmpty
            checks["template_child_matches_preview_dimensions"] = child.height == ghost.height && child.width == ghost.width && !child.automaticallySizesWidth
            let title = try require(nativeViews(NSTextField.self, in: form).first { ($0.placeholderString ?? $0.placeholderAttributedString?.string) == "Source title" }, "No inherited gray title hint")
            checks["template_parent_title_is_only_a_gray_prompt"] = title.stringValue.isEmpty && child.header.isEmpty
            try screenshot(to: reportURL.appendingPathComponent("clue-map-linked-template-editor.png"), window: panel)
            panel.makeFirstResponder(title); await settle()
            checks["template_title_hint_disappears_on_first_focus"] = (title.placeholderString ?? title.placeholderAttributedString?.string ?? "").isEmpty && title.stringValue.isEmpty
            let titleEditor = try require(title.currentEditor() as? NSTextView, "No title field editor")
            titleEditor.insertText("My own title", replacementRange: NSRange(location: NSNotFound, length: 0))
            findButton(in: form, identifier: "clue-map-card-inspector-close")?.performClick(nil); await settle()
            checks["template_saved_title_never_copies_parent_title"] = store.currentBoard?.cards.first { $0.id == child.id }?.header == "My own title"
                && store.currentBoard?.cards.first { $0.id == parentID }?.header == "Source title"
            window.setContentSize(NSSize(width: 960, height: 660)); store.toggleReferencesInspector(); await settle()
            let compactToolbar = try require(nativeViews(NSStackView.self, in: root).first { $0.identifier?.rawValue == "clue-map-shape-toolbar" }, "No compact shape row")
            let compactCanvas = viewport.convert(viewport.bounds, to: root)
            checks["template_compact_toolbar_retains_all_centered_shape_icons"] = abs(compactToolbar.convert(compactToolbar.bounds, to: root).midX - compactCanvas.midX) < 1
                && compactToolbar.arrangedSubviews.count == 4 && abs(root.bounds.width - 960) < 1
            try screenshot(to: reportURL.appendingPathComponent("clue-map-template-compact.png"), window: window)
            store.createBoard(name: "Selection resizing"); store.closeReferencesInspector(); await settle()
            window.setContentSize(NSSize(width: 1360, height: 880)); await settle()
            let first = try require(store.createCard(header: "One"), "No first resize Card")
            let second = try require(store.createCard(header: "Two"), "No second resize Card")
            store.moveCard(first, to: MapPoint(x: -350, y: -100), final: true)
            store.moveCard(second, to: MapPoint(x: -80, y: 50), final: true)
            for id in [first, second] { store.resizeCard(id, width: 180, height: 100, final: true) }
            let frame = try require(store.createFrame(at: MapPoint(), shape: .diamond), "No resize Frame")
            store.updateFrame(frame) { $0.position = MapPoint(x: 140, y: -80); $0.width = 160; $0.height = 200 }
            store.selectElements([first, second, frame]); viewport.setZoom(1); viewport.focus(center: MapPoint()); await settle()
            let originalCards = try require(store.currentBoard?.cards, "No original resize Cards")
            let originalFrame = try require(store.currentBoard?.frames.first, "No original resize Frame")
            let selectedBounds = try require(canvas.selectionResizeBounds, "No multi-selection resize bounds")
            let resizeStart = try require(canvas.selectionResizeHandle, "No lower-right selection handle")
            let resizeEnd = CGPoint(x: resizeStart.x + selectedBounds.width * 0.2, y: resizeStart.y + selectedBounds.height * 0.25)
            store.undoManager.removeAllActions()
            canvas.mouseDown(with: try mouse(.leftMouseDown, at: resizeStart, viewport: viewport, window: window))
            canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: resizeEnd, viewport: viewport, window: window)); await settle()
            let liveFirst = try require(store.currentBoard?.cards.first { $0.id == first }, "No live resized Card")
            let liveFrame = try require(store.currentBoard?.frames.first { $0.id == frame }, "No live resized Frame")
            checks["template_multi_selection_resizes_cards_and_frame_live"] = abs(liveFirst.width - 216) < 1 && abs((liveFirst.height ?? 0) - 125) < 1
                && abs(liveFrame.width - 192) < 1 && abs(liveFrame.height - 250) < 1 && store.editor == nil
            checks["template_multi_selection_resize_preserves_membership"] = store.selectedElementIDs == [first, second, frame]
            try screenshot(to: reportURL.appendingPathComponent("clue-map-multi-selection-resize.png"), window: window)
            canvas.mouseUp(with: try mouse(.leftMouseUp, at: resizeEnd, viewport: viewport, window: window)); await settle()
            store.undo(); await settle()
            checks["template_multi_selection_resize_has_one_geometry_undo"] = store.currentBoard?.cards == originalCards && store.currentBoard?.frames.first == originalFrame && !store.undoManager.canUndo
            store.redo(); await settle()
            checks["template_multi_selection_resize_redoes_together"] = abs((store.currentBoard?.cards.first?.width ?? 0) - 216) < 1
                && abs((store.currentBoard?.frames.first?.width ?? 0) - 192) < 1
            let gap = CGPoint(x: 80, y: 0)
            canvas.mouseDown(with: try mouse(.leftMouseDown, at: gap, viewport: viewport, window: window))
            canvas.mouseUp(with: try mouse(.leftMouseUp, at: gap, viewport: viewport, window: window)); await settle()
            checks["template_inside_multi_selection_gap_retains_focus"] = store.selectedElementIDs == [first, second, frame]
            let selected = try require(canvas.selectionResizeBounds, "No selected bounds after Redo")
            let outsideSelection = CGPoint(x: selected.maxX + 24, y: selected.minY - 24)
            canvas.mouseDown(with: try mouse(.leftMouseDown, at: outsideSelection, viewport: viewport, window: window))
            canvas.mouseUp(with: try mouse(.leftMouseUp, at: outsideSelection, viewport: viewport, window: window)); await settle()
            checks["template_outside_multi_selection_click_clears_focus"] = store.selectedElementIDs.isEmpty && canvas.selectionResizeHandle == nil
            store.selectFrame(frame); await settle()
            let frameBounds = try require(canvas.frameBounds[frame], "No hollow Frame")
            let interior = CGPoint(x: frameBounds.midX, y: frameBounds.midY)
            canvas.mouseDown(with: try mouse(.leftMouseDown, at: interior, viewport: viewport, window: window))
            canvas.mouseUp(with: try mouse(.leftMouseUp, at: interior, viewport: viewport, window: window)); await settle()
            checks["template_inside_hollow_frame_retains_focus"] = store.selectedFrameID == frame && store.isFrameInspectorVisible
            var cardWithDetails = try require(store.currentBoard?.cards.first { $0.id == first }, "No native-control Card")
            cardWithDetails.details = [ContentBlock(kind: .text, text: "More evidence")]
            store.saveCard(cardWithDetails); await settle()
            let detailsControl = try require(findButton(in: canvas, identifier: "clue-map-disclosure-" + first.uuidString), "No native Details control")
            let detailsCenter = canvas.viewToWorld(detailsControl.convert(CGPoint(x: detailsControl.bounds.midX, y: detailsControl.bounds.midY), to: canvas))
            NSApp.postEvent(try mouse(.leftMouseDown, at: detailsCenter, viewport: viewport, window: window), atStart: false)
            NSApp.postEvent(try mouse(.leftMouseUp, at: detailsCenter, viewport: viewport, window: window), atStart: false)
            await settle()
            checks["template_other_card_native_details_control_clears_old_focus"] = store.selectedElementIDs.isEmpty && !store.isFrameInspectorVisible
                && store.currentBoard?.cards.first { $0.id == first }?.isDetailsExpanded == true
            await store.flush()
        } catch { messages.append(error.localizedDescription) }
        let success = !checks.isEmpty && checks.values.allSatisfy { $0 } && messages.isEmpty
        let data = try? JSONSerialization.data(withJSONObject: ["success": success, "checks": checks, "messages": messages], options: [.prettyPrinted, .sortedKeys])
        try? data?.write(to: reportURL.appendingPathComponent("smoke-test.json"), options: .atomic)
        if success { NSApp.terminate(nil) } else { Darwin.exit(1) }
    }

    private static func runInteractionChecks(store: AppStore, reportURL: URL) async {
        var checks: [String: Bool] = [:]
        var messages: [String] = []
        do {
            try FileManager.default.createDirectory(at: reportURL, withIntermediateDirectories: true)
            await settle()
            let window = try require(NSApp.windows.first { $0.isVisible && $0.contentView != nil }, "No interaction window")
            let root = try require(window.contentView, "No interaction content")
            window.setContentSize(NSSize(width: 1360, height: 880))
            window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
            checks["interaction_default_edit_trigger_is_single_click"] = store.cardEditTrigger == .singleClick
            store.createBoard(name: "Canvas interactions"); await settle()
            let first = try require(store.createCard(header: "First clue"), "No first card")
            let second = try require(store.createCard(header: "Second clue"), "No second card")
            let third = try require(store.createCard(header: "Outside selection"), "No third card")
            for (id, point) in [(first, MapPoint(x: -400, y: -140)), (second, MapPoint(x: 20, y: -100)), (third, MapPoint(x: 340, y: -100))] {
                store.resizeCard(id, width: 160, height: 100, final: true); store.moveCard(id, to: point, final: true)
            }
            store.clearSelection(); await settle()
            let viewport = try require(findCanvas(in: root), "No interaction canvas")
            viewport.setZoom(1); viewport.focus(center: MapPoint())
            let canvas = viewport.canvas
            canvas.mouseMoved(with: try mouse(.mouseMoved, at: CGPoint(x: -320, y: -110), viewport: viewport, window: window))
            checks["interaction_hover_reveals_unselected_card_ports"] = canvas.hoveredNodeID == first && store.selectedElementIDs.isEmpty
                && ConnectionPort.allCases.allSatisfy { canvas.portPoint(for: first, port: $0) != nil }
            let ghost = try require(canvas.linkedCardGhostRect(for: first), "No linked ghost")
            checks["interaction_ghost_matches_parent_shell"] = ghost.size == canvas.cardBounds[first]?.size
            try screenshot(to: reportURL.appendingPathComponent("clue-map-hover-ghost.png"), window: window)
            let ghostPoint = CGPoint(x: ghost.midX, y: ghost.midY)
            canvas.mouseMoved(with: try mouse(.mouseMoved, at: ghostPoint, viewport: viewport, window: window))
            canvas.mouseDown(with: try mouse(.leftMouseDown, at: ghostPoint, viewport: viewport, window: window))
            canvas.mouseUp(with: try mouse(.leftMouseUp, at: ghostPoint, viewport: viewport, window: window)); await settle()
            let child = try require(store.currentBoard?.cards.first { ![first, second, third].contains($0.id) }, "Ghost did not create a card")
            checks["interaction_ghost_creates_blank_unmarked_linked_card"] = child.header.isEmpty && child.content.isEmpty && !child.isNote
                && child.width == ghost.width && child.height == ghost.height && store.currentBoard?.connections.contains { $0.connects(first, child.id) } == true
            checks["interaction_ghost_opens_card_editor"] = store.editor?.id == child.id && cardEditorWindow(in: window) != nil
            store.undo(); await settle()
            checks["interaction_linked_card_has_one_undo"] = store.currentBoard?.cards.count == 3 && store.currentBoard?.connections.isEmpty == true
            store.clearSelection()
            let start = CGPoint(x: -440, y: -180), end = CGPoint(x: 210, y: 40)
            canvas.mouseDown(with: try mouse(.leftMouseDown, at: start, viewport: viewport, window: window))
            canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: end, viewport: viewport, window: window))
            try screenshot(to: reportURL.appendingPathComponent("clue-map-marquee.png"), window: window)
            canvas.mouseUp(with: try mouse(.leftMouseUp, at: end, viewport: viewport, window: window)); await settle()
            checks["interaction_marquee_selects_multiple_cards"] = store.selectedElementIDs == [first, second]
            store.undoManager.removeAllActions()
            let dragStart = CGPoint(x: -370, y: -120), dragEnd = CGPoint(x: -310, y: -75)
            canvas.mouseDown(with: try mouse(.leftMouseDown, at: dragStart, viewport: viewport, window: window))
            canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: dragEnd, viewport: viewport, window: window))
            canvas.mouseUp(with: try mouse(.leftMouseUp, at: dragEnd, viewport: viewport, window: window)); await settle()
            checks["interaction_multi_drag_moves_both_without_editor"] = store.currentBoard?.cards.first { $0.id == first }?.position == MapPoint(x: -340, y: -95)
                && store.currentBoard?.cards.first { $0.id == second }?.position == MapPoint(x: 80, y: -55) && store.editor == nil
            store.undo(); await settle()
            checks["interaction_multi_drag_has_one_undo"] = store.currentBoard?.cards.first { $0.id == first }?.position == MapPoint(x: -400, y: -140)
                && store.currentBoard?.cards.first { $0.id == second }?.position == MapPoint(x: 20, y: -100) && !store.undoManager.canUndo
            store.selectElements([first, second]); await settle()
            let menu = canvas.contextMenu(cardID: first)
            let groupIndex = try require(menu.items.firstIndex { $0.title == "Group" }, "No Group menu")
            menu.performActionForItem(at: groupIndex); await settle()
            checks["interaction_context_menu_creates_group"] = Set(store.currentBoard?.groups.first?.memberIDs ?? []) == [first, second]
            store.selectCard(first)
            checks["interaction_group_selects_all_members"] = store.selectedElementIDs == [first, second]
            try screenshot(to: reportURL.appendingPathComponent("clue-map-group.png"), window: window)
            let ellipse = try require(store.createFrame(at: MapPoint(x: 60, y: 140), shape: .ellipse), "No ellipse")
            store.updateFrame(ellipse) { $0.title = "Cluster"; $0.text = "Center text"; $0.fillColor = .accent; $0.fillOpacity = 0.4 }
            store.changeLayer(.sendToBack); await settle()
            checks["interaction_filled_shape_supports_center_text_and_layers"] = store.currentFrame?.shape == .ellipse
                && store.currentFrame?.text == "Center text" && store.currentBoard?.orderedElementIDs.first == ellipse
            try screenshot(to: reportURL.appendingPathComponent("clue-map-shape-layers.png"), window: window)
            let annotation = try require(store.createFrame(at: MapPoint(x: -220, y: 200), shape: .text), "No text annotation")
            store.updateFrame(annotation) { $0.text = "A standalone annotation"; $0.width = 320; $0.height = 60 }
            await settle()
            checks["interaction_standalone_text_is_a_board_element"] = store.currentFrame?.shape == .text && store.currentFrame?.fillColor == nil
            try screenshot(to: reportURL.appendingPathComponent("clue-map-text-annotation.png"), window: window)
            store.createBoard(name: "Markdown notes"); await settle()
            let markdown = ContentBlock(kind: .markdown, text: "# Research findings\n\n**Key evidence** with a [source](https://example.com).\n\n- First observation\n- Second observation\n\n> Supporting context\n\n" + String(repeating: "A complete paragraph remains visible on the canvas. ", count: 30))
            let noteID = try require(store.createCard(blocks: [markdown], header: "Reading note"), "No Markdown card")
            await settle()
            let notesBoard = try require(store.currentBoard?.id, "No Markdown Board")
            let noteShell = try require(canvas.cardBounds[noteID], "No Markdown shell")
            checks["interaction_content_auto_grows_width_and_full_height"] = noteShell.width > ClueCard.defaultWidth && noteShell.height > 200
            viewport.focus(center: MapPoint(x: noteShell.midX, y: noteShell.midY)); await settle()
            try screenshot(to: reportURL.appendingPathComponent("clue-map-markdown-card.png"), window: window)
            let click = CGPoint(x: noteShell.minX + 70, y: noteShell.minY + 20)
            let hit = try require(canvas.hitTest(viewport.worldToView(click)), "No Markdown card target")
            hit.mouseDown(with: try mouse(.leftMouseDown, at: click, viewport: viewport, window: window))
            hit.mouseUp(with: try mouse(.leftMouseUp, at: click, viewport: viewport, window: window)); await settle()
            let editor = try require(cardEditorWindow(in: window), "Single click did not open editor")
            let editorRoot = try require(editor.contentView, "No Markdown editor")
            checks["interaction_single_click_editor_is_configurable"] = store.editor?.id == noteID
            checks["interaction_note_checkbox_is_available"] = pressAccessibleButton(in: editorRoot, label: "Show in Notes")
            await settle()
            checks["interaction_note_checkbox_is_staged"] = store.currentBoard?.cards.first?.isNote == false
            try screenshot(to: reportURL.appendingPathComponent("clue-map-markdown-editor.png"), window: editor)
            findButton(in: editorRoot, identifier: "clue-map-card-inspector-close")?.performClick(nil); await settle()
            store.setMode(.notes); await settle()
            checks["interaction_only_checked_card_appears_in_notes"] = NotesProjection.entries(workspace: store.workspace, boardID: notesBoard).map(\.reference.cardID) == [noteID]
            checks["interaction_markdown_uses_native_notes_editor"] = nativeViews(NSTextView.self, in: root).contains { $0.identifier?.rawValue == "clue-map-note-markdown-" + markdown.id.uuidString }
            try screenshot(to: reportURL.appendingPathComponent("clue-map-markdown-notes.png"), window: window)
            checks["interaction_notes_can_remove_note_status"] = pressAccessibleButton(in: root, label: "Show in Notes")
            await settle()
            checks["interaction_unchecked_note_retains_canvas_card"] = NotesProjection.entries(workspace: store.workspace, boardID: notesBoard).isEmpty
                && store.currentBoard?.cards.contains { $0.id == noteID && !$0.isNote } == true
            checks["interaction_settings_link_opens_page"] = pressAccessibleButton(in: root, label: "Settings")
            await settle()
            guard store.isSettingsVisible else { throw SmokeError("No Settings page") }
            let settings = window
            try screenshot(to: reportURL.appendingPathComponent("clue-map-settings.png"), window: settings)
            store.closeSettings()
            await store.flush()
            let reopened = try await WorkspaceRepository(directoryURL: store.repository.directoryURL).load()
            checks["interaction_models_persist_current_schema"] = reopened?.schemaVersion == WorkspaceDocument.currentSchemaVersion && reopened?.boards.contains { $0.cards.contains { $0.id == noteID && $0.content.first?.kind == .markdown && !$0.isNote } } == true
        } catch { messages.append(error.localizedDescription) }
        let success = !checks.isEmpty && checks.values.allSatisfy { $0 } && messages.isEmpty
        let data = try? JSONSerialization.data(withJSONObject: ["success": success, "checks": checks, "messages": messages], options: [.prettyPrinted, .sortedKeys])
        try? data?.write(to: reportURL.appendingPathComponent("smoke-test.json"), options: .atomic)
        if success { NSApp.terminate(nil) } else { Darwin.exit(1) }
    }

    private static func runWorkspaceChecks(store: AppStore, reportURL: URL) async {
        var checks: [String: Bool] = [:]
        var messages: [String] = []
        do {
            try FileManager.default.createDirectory(at: reportURL, withIntermediateDirectories: true)
            await settle()
            let window = try require(NSApp.windows.first { $0.isVisible && $0.contentView != nil }, "No workspace test window")
            let root = try require(window.contentView, "No workspace view")
            window.setContentSize(NSSize(width: 1360, height: 860))
            window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
            store.createBoard(name: "Research board"); await settle()
            let boardID = try require(store.currentBoard?.id, "No research board")
            let canvasView = try require(findCanvas(in: root), "No canvas")
            let canvas = canvasView.canvas
            canvasView.setZoom(1); canvasView.focus(center: MapPoint())
            let mode = try require(findButton(in: root, identifier: "clue-map-mode-whiteboard"), "No Canvas mode")
            checks["canvas_mode_short_and_centered"] = mode.title == "Canvas" && mode.alignment == .center
            checks["sidebar_board_click_selects_only"] = pressAccessibleButton(in: root, label: "Research board")
                && store.currentBoard?.id == boardID
            await settle()
            checks["sidebar_board_click_does_not_rename"] = nativeViews(NSTextField.self, in: root).allSatisfy { $0.accessibilityLabel() != "Board name" }
            let actions = try require(findButton(in: root, identifier: "clue-map-board-menu-" + boardID.uuidString)?.menu, "No Board actions menu")
            actions.performActionForItem(at: 0); await settle()
            try screenshot(to: reportURL.appendingPathComponent("clue-map-inline-rename.png"), window: window)
            let name = try require(nativeViews(NSTextField.self, in: root).first { $0.identifier?.rawValue == "clue-map-board-rename-" + boardID.uuidString
                || $0.accessibilityLabel() == "Board name" }, "No inline name field")
            checks["board_rename_uses_no_sheet"] = window.attachedSheet == nil && cardEditorWindow(in: window) == nil
            name.stringValue = "Research sources"
            name.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: name))
            window.makeFirstResponder(canvas); await settle()
            checks["inline_board_rename_saves_on_focus_leave"] = store.currentBoard?.name == "Research sources"
            let block = ContentBlock(kind: .text, text: "A clue with a citation.")
            let cardID = try require(store.createCard(blocks: [block], header: "Research note"), "No research card")
            await settle()
            let card = try require(store.currentBoard?.cards.first, "No stored card")
            let shell = try require(canvas.cardBounds[cardID], "No card shell")
            let point = CGPoint(x: shell.minX + 65, y: shell.minY + 20)
            let target = try require(canvas.hitTest(canvasView.worldToView(point)), "No card hit")
            target.mouseDown(with: try mouse(.leftMouseDown, at: point, viewport: canvasView, window: window))
            target.mouseUp(with: try mouse(.leftMouseUp, at: point, viewport: canvasView, window: window))
            await settle()
            checks["workspace_single_click_selects_only"] = store.selectedCardID == cardID && store.editor == nil
            target.mouseDown(with: try mouse(.leftMouseDown, at: point, viewport: canvasView, window: window, clickCount: 2))
            target.mouseUp(with: try mouse(.leftMouseUp, at: point, viewport: canvasView, window: window, clickCount: 2))
            await settle()
            let panel = try require(cardEditorWindow(in: window), "No Card inspector")
            let editorRoot = try require(panel.contentView, "No editor content")
            checks["workspace_double_click_edits"] = store.editor?.id == cardID
            let width = try require(nativeViews(NSTextField.self, in: editorRoot).first { $0.placeholderString == "Width" }, "No width field")
            panel.makeFirstResponder(width); await settle()
            let fieldEditor = try require(width.currentEditor() as? NSTextView, "No numeric field editor")
            fieldEditor.selectAll(nil); fieldEditor.insertText("24", replacementRange: NSRange(location: NSNotFound, length: 0))
            await settle()
            let reference = NoteID(boardID: boardID, cardID: cardID)
            let draft = CardDraftSession.reusable(card: card, namespace: store.noteNamespace(for: reference), reportError: { store.errorMessage = $0 }, location: reference,
                editorSave: { store.saveEditorDraft($0, draft: $1, destinationBoardID: $2, final: $3, geometryEdits: $4) }, save: { _ in })
            checks["native_geometry_field_autosaves_width"] = draft.draft.width == 24 && store.currentBoard?.cards.first?.width == 24
            let beforeReferences = try previewPixels(canvas, fraction: 1)
            draft.draft.references = "Paper A — supporting source"
            await settle()
            checks["references_do_not_render_on_canvas"] = try previewPixels(canvas, fraction: 1) == beforeReferences
            try screenshot(to: reportURL.appendingPathComponent("clue-map-metadata-editor.png"), window: panel)
            findButton(in: editorRoot, identifier: "clue-map-card-inspector-close")?.performClick(nil); await settle()
            checks["close_retains_references_and_geometry"] = store.currentBoard?.cards.first?.width == 24 && store.currentBoard?.cards.first?.references == "Paper A — supporting source"
            store.editCard(cardID); await settle()
            let savedRoot = try require(cardEditorWindow(in: window)?.contentView, "No reopened editor")
            let saving = CardDraftSession.reusable(card: card, namespace: store.noteNamespace(for: reference), reportError: { store.errorMessage = $0 }, location: reference,
                editorSave: { store.saveEditorDraft($0, draft: $1, destinationBoardID: $2, final: $3, geometryEdits: $4) }, save: { _ in })
            _ = saving.updateGeometry(.width, value: 64); _ = saving.updateGeometry(.x, value: -420)
            saving.draft.references = "Paper A — supporting source"
            findButton(in: savedRoot, identifier: "clue-map-card-inspector-close")?.performClick(nil); await settle()
            checks["saved_metadata_updates_canvas_size_and_position"] = canvas.cardBounds[cardID]?.width == 64 && canvas.cardBounds[cardID]?.minX == -420
            checks["saved_references_stay_off_canvas"] = store.currentBoard?.cards.first?.references == "Paper A — supporting source"
            checks["references_toolbar_opens_aggregate_inspector"] = pressAccessibleButton(in: root, label: "References")
            await settle()
            let boardRefs = try require(nativeViews(NSTextView.self, in: root).first { $0.identifier?.rawValue == "clue-map-board-references-" + boardID.uuidString }, "No board references area")
            boardRefs.string = "Board-level reading list"; boardRefs.didChangeText(); await settle()
            let cardRefs = try require(nativeViews(NSTextView.self, in: root).first { $0.identifier?.rawValue == "clue-map-card-references-" + cardID.uuidString }, "No card references area")
            checks["references_inspector_includes_card_sources"] = cardRefs.string == "Paper A — supporting source"
            cardRefs.string = "Updated card source"; cardRefs.didChangeText(); await settle()
            checks["references_inspector_edits_both_levels"] = store.currentBoard?.references == "Board-level reading list" && store.currentBoard?.cards.first?.references == "Updated card source"
            try screenshot(to: reportURL.appendingPathComponent("clue-map-references-inspector.png"), window: window)
            findButton(in: root, identifier: "clue-map-references-close")?.performClick(nil); await settle()
            checks["references_inspector_closes_completely"] = nativeViews(NSTextView.self, in: root).allSatisfy { $0.identifier?.rawValue != "clue-map-board-references-" + boardID.uuidString }
            let storedCard = try require(store.currentBoard?.cards.first, "No saved card")
            let frameID = try require(store.createFrame(at: MapPoint(x: storedCard.position.x + 200, y: storedCard.position.y + 100)), "No frame")
            await settle()
            let bounds = try require(canvas.frameBounds[frameID], "No native frame bounds")
            canvasView.focus(center: MapPoint(x: bounds.midX, y: bounds.midY)); await settle()
            checks["new_frame_has_inspector_and_four_ports"] = store.isFrameInspectorVisible && ConnectionPort.allCases.allSatisfy { canvas.portPoint(for: frameID, port: $0) != nil }
            let cardPoint = CGPoint(x: -420 + 30, y: canvas.cardBounds[cardID]!.minY + 18)
            let innerHit = try require(canvas.hitTest(canvasView.worldToView(cardPoint)), "No contained card hit")
            innerHit.mouseDown(with: try mouse(.leftMouseDown, at: cardPoint, viewport: canvasView, window: window))
            innerHit.mouseUp(with: try mouse(.leftMouseUp, at: cardPoint, viewport: canvasView, window: window))
            checks["frame_interior_does_not_block_card_selection"] = store.selectedCardID == cardID && store.editor == nil
            store.selectFrame(frameID); await settle()
            let borderPoint = CGPoint(x: bounds.minX + bounds.width * 0.25, y: bounds.minY)
            let movedPoint = CGPoint(x: borderPoint.x + 70, y: borderPoint.y + 40)
            canvas.mouseDown(with: try mouse(.leftMouseDown, at: borderPoint, viewport: canvasView, window: window))
            canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: movedPoint, viewport: canvasView, window: window))
            canvas.mouseUp(with: try mouse(.leftMouseUp, at: movedPoint, viewport: canvasView, window: window)); await settle()
            checks["native_frame_drag_moves_only_frame"] = canvas.frameBounds[frameID]?.minX == bounds.minX + 70 && store.currentBoard?.cards.first?.position == storedCard.position
            let frameNow = try require(canvas.frameBounds[frameID], "No dragged frame")
            canvasView.focus(center: MapPoint(x: frameNow.midX, y: frameNow.midY)); await settle()
            let grip = try require(canvas.frameResizeHandles(for: frameID).first { $0.axis == .both }, "No frame resize grip")
            let resizedPoint = CGPoint(x: grip.point.x + 80, y: grip.point.y + 50)
            canvas.mouseDown(with: try mouse(.leftMouseDown, at: grip.point, viewport: canvasView, window: window))
            canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: resizedPoint, viewport: canvasView, window: window))
            canvas.mouseUp(with: try mouse(.leftMouseUp, at: resizedPoint, viewport: canvasView, window: window)); await settle()
            checks["native_frame_resize_updates_geometry"] = canvas.frameBounds[frameID]?.width == frameNow.width + 80 && canvas.frameBounds[frameID]?.height == frameNow.height + 50
            store.updateFrame(frameID) { $0.title = "Research group"; $0.appearance.width = 3; $0.appearance.pattern = .longDashed }
            store.connect(frameID, from: .right, cardID, to: .left); await settle()
            let edge = try require(store.currentBoard?.connections.first, "No frame edge")
            checks["frame_can_connect_to_card"] = canvas.routedLines[edge.id] != nil
            store.updateConnection(edge.id) { $0.type = .anchored; $0.aPort = .right; $0.bPort = .left }; await settle()
            checks["anchored_frame_ports_remain_user_chosen"] = canvas.portPoint(for: frameID, port: .right) == canvas.routedLines[edge.id]?.first
            store.selectFrame(frameID); await settle()
            try screenshot(to: reportURL.appendingPathComponent("clue-map-frames.png"), window: window)
            window.setContentSize(NSSize(width: 960, height: 660)); await settle()
            checks["compact_canvas_keeps_requested_window_size"] = abs(root.bounds.width - 960) < 1
            try screenshot(to: reportURL.appendingPathComponent("clue-map-frames-compact.png"), window: window)
            checks["compact_canvas_references_button_opens_panel"] = pressAccessibleButton(in: root, label: "References")
            await settle()
            checks["compact_canvas_references_inspector_is_visible"] = store.isReferencesInspectorVisible
            try screenshot(to: reportURL.appendingPathComponent("clue-map-references-compact.png"), window: window)
            store.closeReferencesInspector(); await settle()
            await store.flush()
            let reopened = try await WorkspaceRepository(directoryURL: store.repository.directoryURL).load()
            checks["references_frames_and_geometry_persist"] = reopened?.boards.first { $0.id == boardID }?.frames.count == 1
                && reopened?.boards.first { $0.id == boardID }?.references == "Board-level reading list"
            checks["new_workspace_uses_current_schema"] = reopened?.schemaVersion == WorkspaceDocument.currentSchemaVersion
        } catch { messages.append(error.localizedDescription) }
        let success = !checks.isEmpty && checks.values.allSatisfy { $0 } && messages.isEmpty
        let data = try? JSONSerialization.data(withJSONObject: ["success": success, "checks": checks, "messages": messages], options: [.prettyPrinted, .sortedKeys])
        try? data?.write(to: reportURL.appendingPathComponent("smoke-test.json"), options: .atomic)
        if success { NSApp.terminate(nil) } else { Darwin.exit(1) }
    }

    private static func runFolderChecks(store: AppStore, reportURL: URL) async {
        var checks: [String: Bool] = [:]
        var messages: [String] = []
        do {
            try FileManager.default.createDirectory(at: reportURL, withIntermediateDirectories: true)
            await settle()
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let root = window.contentView else { throw SmokeError("No folder test window") }
            window.setContentSize(NSSize(width: 1320, height: 850))
            window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
            let whiteboard = try require(findButton(in: root, identifier: "clue-map-mode-whiteboard"), "No sidebar Whiteboard button")
            let notes = try require(findButton(in: root, identifier: "clue-map-mode-notes"), "No sidebar Notes button")
            let wbRect = whiteboard.convert(whiteboard.bounds, to: root)
            let notesRect = notes.convert(notes.bounds, to: root)
            checks["modes_are_in_left_drawer"] = wbRect.maxX < 220 && notesRect.maxX < 220
            checks["modes_share_one_horizontal_row"] = abs(wbRect.midY - notesRect.midY) < 1 && wbRect.maxX <= notesRect.minX
            checks["toolbar_mode_switch_removed"] = !nativeViews(NSSegmentedControl.self, in: root).contains { $0.label(forSegment: 0) == "Whiteboard" }
            store.isSidebarCollapsed = true; await settle()
            let railNotes = try require(findButton(in: root, identifier: "clue-map-mode-notes"), "No collapsed Notes button")
            let railWhiteboard = try require(findButton(in: root, identifier: "clue-map-mode-whiteboard"), "No collapsed Whiteboard button")
            checks["collapsed_modes_share_one_horizontal_row"] = abs(railNotes.convert(railNotes.bounds, to: root).midY
                - railWhiteboard.convert(railWhiteboard.bounds, to: root).midY) < 1 && railNotes.bounds.width >= 22
            checks["collapsed_modes_keep_icons_and_labels"] = railNotes.title.isEmpty && railNotes.image != nil && railNotes.accessibilityLabel() == "Notes"
            railNotes.performClick(nil); await settle()
            checks["collapsed_notes_mode_works"] = store.mode == .notes
            findButton(in: root, identifier: "clue-map-mode-whiteboard")?.performClick(nil); await settle()
            checks["collapsed_whiteboard_mode_works"] = store.mode == .whiteboard
            try screenshot(to: reportURL.appendingPathComponent("clue-map-mode-rail.png"), window: window)
            store.isSidebarCollapsed = false
            store.createBoard(name: "Source Folder")
            let sourceID = try require(store.currentBoard?.id, "No source folder")
            let textBlock = ContentBlock(kind: .text, text: "Evidence gathered from the project wiki.")
            let cardID = try require(store.createCard(blocks: [textBlock], header: "Original title", isNote: true), "No source card")
            var detailedCard = try require(store.currentBoard?.cards.first(where: { $0.id == cardID }), "No details fixture")
            detailedCard.details = [ContentBlock(kind: .text, text: "Extra context remains independently collapsible.")]
            store.saveCard(detailedCard)
            let peerID = try require(store.createCard(header: "Related clue"), "No peer")
            store.connect(cardID, from: .right, peerID, to: .left)
            let originalEdges = store.currentBoard?.connections ?? []
            store.createBoard(name: "Target Folder")
            let targetID = try require(store.currentBoard?.id, "No target folder")
            store.selectBoard(sourceID); store.editCard(cardID); await settle()
            let canvasView = try require(findCanvas(in: root), "No Folder transfer canvas")
            store.moveCard(cardID, to: MapPoint(x: -300, y: -160), final: true)
            store.moveCard(peerID, to: MapPoint(x: 160, y: 140), final: true)
            canvasView.focus(center: MapPoint()); await settle()
            let editor = try require(cardEditorWindow(in: window), "No Card inspector")
            let editorRoot = try require(editor.contentView, "No panel content")
            checks["whiteboard_editor_uses_right_inspector"] = findButton(in: editorRoot, identifier: "clue-map-card-inspector-close") != nil
                && findButton(in: editorRoot, identifier: "clue-map-editor-done") == nil
            let title = try require(nativeViews(NSTextField.self, in: editorRoot).first { ($0.placeholderString ?? $0.placeholderAttributedString?.string) == "Title (optional)" }, "No panel title field")
            let previewBefore = try previewPixels(canvasView.canvas, fraction: 1)
            title.stringValue = "Live preview title"
            title.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: title))
            await settle()
            checks["inspector_autosaves_live_canvas_title"] = try previewPixels(canvasView.canvas, fraction: 1) != previewBefore
                && store.currentBoard?.cards.first(where: { $0.id == cardID })?.header == "Live preview title"
            let detailsPreviewBefore = try previewPixels(canvasView.canvas, fraction: 1)
            findButton(in: editorRoot, identifier: "clue-map-disclosure-" + cardID.uuidString)?.performClick(nil)
            await settle()
            checks["details_control_changes_only_canvas_disclosure"] = try previewPixels(canvasView.canvas, fraction: 1) != detailsPreviewBefore
                && store.currentBoard?.cards.first(where: { $0.id == cardID })?.isDetailsExpanded == true
            checks["inspector_folder_picker_works"] = selectFolder("Target Folder", in: editorRoot)
            await settle()
            checks["inspector_folder_change_autosaves"] = store.currentBoard?.id == targetID
                && store.currentBoard?.cards.contains(where: { $0.id == cardID }) == true
            try screenshot(to: reportURL.appendingPathComponent("clue-map-split-editor.png"), window: editor)
            findButton(in: editorRoot, identifier: "clue-map-card-inspector-close")?.performClick(nil); await settle()
            checks["inspector_close_keeps_content_and_folder"] = store.currentBoard?.cards.first(where: { $0.id == cardID })?.header == "Live preview title"
            checks["inspector_move_keeps_same_card_and_follows"] = store.currentBoard?.id == targetID && store.selectedCardID == cardID
                && store.currentBoard?.cards.contains(where: { $0.id == cardID }) == true && store.editor == nil
            checks["transfer_detaches_source_edges"] = store.workspace.boards.first(where: { $0.id == sourceID })?.connections.isEmpty == true
            window.makeFirstResponder(nil); store.undo(); await settle()
            checks["transfer_undo_restores_source_edges"] = store.currentBoard?.id == sourceID
                && store.currentBoard?.connections == originalEdges && store.currentBoard?.cards.contains(where: { $0.id == cardID }) == true
            store.redo(); await settle()
            checks["transfer_redo_returns_to_destination"] = store.currentBoard?.id == targetID && store.currentBoard?.cards.contains(where: { $0.id == cardID }) == true
            store.setMode(.notes); await settle()
            let ref = NoteID(boardID: targetID, cardID: cardID)
            store.selectNote(ref); await settle()
            let noteCard = try require(store.selectedNoteCard, "No moved Note")
            let session = CardDraftSession.reusable(card: noteCard, namespace: store.noteNamespace(for: ref),
                reportError: { store.errorMessage = $0 }, location: ref,
                folderSave: { store.saveEditorDraft($0, draft: $1, destinationBoardID: $2, final: $3) },
                save: { store.saveNote(ref, draft: $0, final: true) })
            checks["pending_import_begins_before_move"] = session.beginImport()
            let noteText = try require(nativeViews(NSTextView.self, in: root).first { $0.identifier?.rawValue == "clue-map-note-text-" + textBlock.id.uuidString }, "No native Notes edit field")
            let notePreviewBefore = try previewPixels(root, fraction: 0.27)
            window.makeFirstResponder(noteText)
            noteText.setSelectedRange(NSRange(location: (noteText.string as NSString).length, length: 0))
            noteText.insertText(" Updated while editing.", replacementRange: NSRange(location: NSNotFound, length: 0))
            await settle()
            checks["notes_split_live_preview_and_autosave"] = try previewPixels(root, fraction: 0.27) != notePreviewBefore
                && store.selectedNoteCard?.content.first?.text.contains("Updated while editing.") == true
            guard selectFolder("Source Folder", in: root) else { throw SmokeError("No Notes folder picker") }
            await settle()
            let movedRef = NoteID(boardID: sourceID, cardID: cardID)
            checks["notes_folder_move_keeps_active_draft"] = store.selectedNote == movedRef && session.location == movedRef
                && session.importsInFlight == 1 && store.editor == nil
            session.completeImport([ContentBlock(kind: .text, text: "Media import arrived at the new folder.")],
                isDetails: false, anchor: .after(textBlock.id, in: session.draft.content))
            await settle()
            checks["late_import_saves_in_new_folder"] = store.selectedNoteCard?.content.contains { $0.text == "Media import arrived at the new folder." } == true
                && store.workspace.boards.first(where: { $0.id == targetID })?.cards.contains(where: { $0.id == cardID }) == false
            try screenshot(to: reportURL.appendingPathComponent("clue-map-notes-split.png"), window: window)
            window.setContentSize(NSSize(width: 960, height: 660)); await settle()
            checks["compact_notes_keeps_split_and_window_size"] = abs(root.bounds.width - 960) < 1
                && nativeViews(NSSplitView.self, in: root).filter { $0.isVertical && $0.subviews.count >= 2 }.count >= 2
            let compactText = nativeViews(GrowingNoteTextEditor.GrowingTextView.self, in: root)
            checks["compact_notes_text_wraps_at_visible_width"] = !compactText.isEmpty && compactText.allSatisfy { text in
                abs((text.textContainer?.containerSize.width ?? 0) - (text.bounds.width - text.textContainerInset.width * 2)) < 1
            }
            try JSONSerialization.data(withJSONObject: compactText.map { text in
                ["viewWidth": text.bounds.width, "containerWidth": text.textContainer?.containerSize.width ?? 0]
            }, options: [.prettyPrinted]).write(to: reportURL.appendingPathComponent("compact-layout.json"))
            try screenshot(to: reportURL.appendingPathComponent("clue-map-notes-compact.png"), window: window)
            CardDraftSession.checkpointAllOpenSessions(); await store.flush()
            let reopened = try await WorkspaceRepository(directoryURL: store.repository.directoryURL).load()
            checks["folder_move_content_persists"] = reopened?.boards.first(where: { $0.id == sourceID })?.cards.first(where: { $0.id == cardID })?.content.contains { $0.text == "Media import arrived at the new folder." } == true
            checks["notes_media_picker_can_open_in_split_editor"] = pressAccessibleButton(in: root, label: "Insert an image here")
            await settle()
            checks["notes_quit_has_pending_picker_to_drain"] = window.attachedSheet is NSOpenPanel && session.importsInFlight == 1
        } catch { messages.append(error.localizedDescription) }
        let success = !checks.isEmpty && checks.values.allSatisfy { $0 } && messages.isEmpty
        let data = try? JSONSerialization.data(withJSONObject: ["success": success, "checks": checks, "messages": messages], options: [.prettyPrinted, .sortedKeys])
        try? data?.write(to: reportURL.appendingPathComponent("smoke-test.json"), options: .atomic)
        if success { NSApp.terminate(nil) } else { Darwin.exit(1) }
    }

    private static func selectFolder(_ title: String, in root: NSView) -> Bool {
        guard let picker = nativeViews(NSPopUpButton.self, in: root).first(where: { $0.itemTitles.contains(title) }),
              let item = picker.item(withTitle: title), item.isEnabled else { return false }
        picker.selectItem(withTitle: title)
        if let action = item.action { return NSApp.sendAction(action, to: item.target, from: item) }
        if let action = picker.action { return NSApp.sendAction(action, to: picker.target, from: picker) }
        return false
    }

    private static func previewPixels(_ root: NSView, fraction: CGFloat = 0.4) throws -> Data {
        root.layoutSubtreeIfNeeded()
        let region = CGRect(x: root.bounds.width * (1 - fraction), y: 0, width: root.bounds.width * fraction, height: root.bounds.height)
        guard let bitmap = root.bitmapImageRepForCachingDisplay(in: region) else { throw SmokeError("Cannot capture live preview") }
        root.cacheDisplay(in: region, to: bitmap)
        guard let data = bitmap.representation(using: .png, properties: [:]) else { throw SmokeError("No preview pixels") }
        return data
    }

    private static func runNotesChecks(store: AppStore, reportURL: URL) async {
        var checks: [String: Bool] = [:]
        var messages: [String] = []
        do {
            try FileManager.default.createDirectory(at: reportURL, withIntermediateDirectories: true)
            await settle()
            guard let originalBoard = store.currentBoard, let source = originalBoard.cards.first,
                  let firstText = source.content.first(where: { $0.kind == .text }),
                  let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let root = window.contentView, let originalCanvas = findCanvas(in: root),
                  let mode = findButton(in: root, identifier: "clue-map-mode-notes") else { throw SmokeError("No Notes mode test shell") }
            let reference = NoteID(boardID: originalBoard.id, cardID: source.id)
            var peerNote = try require(originalBoard.cards.dropFirst().first, "Need a second checked Note fixture")
            peerNote.isNote = true; store.saveCard(peerNote)
            window.setContentSize(NSSize(width: 1320, height: 850))
            await settle()
            let cameraBefore = originalCanvas.cameraViewport
            mode.performClick(nil)
            await settle()
            checks["notes_is_a_peer_page"] = store.mode == .notes && findCanvas(in: root) == nil
            checks["notes_keeps_current_board_scope"] = !store.notesShowsAll && store.currentBoard?.id == originalBoard.id
            checks["notes_has_native_resizable_columns"] = nativeViews(NSSplitView.self, in: root).contains { $0.isVertical && $0.subviews.count >= 2 }
            checks["notes_has_native_list"] = !nativeViews(NSTableView.self, in: root).isEmpty
            store.selectNote(reference)
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            await settle()
            guard let text = nativeViews(NSTextView.self, in: root).first(where: { $0.identifier?.rawValue == "clue-map-note-text-" + firstText.id.uuidString }) else {
                throw SmokeError("No growing native Note text editor")
            }
            checks["notes_edits_inline_without_panel"] = store.editor == nil && cardEditorWindow(in: window) == nil
            checks["notes_preview_has_no_card_scale_or_disclosure"] = !nativeViews(NSSegmentedControl.self, in: root).contains { $0.label(forSegment: 0) == "Fit" }
                && findButton(in: root, identifier: "clue-map-disclosure-" + source.id.uuidString) == nil
            checks["notes_does_not_require_done_or_cancel"] = findButton(in: root, identifier: "clue-map-editor-done") == nil
                && findButton(in: root, identifier: "clue-map-editor-cancel") == nil
            let originalText = text.string
            let contentSizeBefore = root.bounds.size
            window.makeFirstResponder(text)
            text.setSelectedRange(NSRange(location: (text.string as NSString).length, length: 0))
            text.insertText("\nEdited in Notes.", replacementRange: NSRange(location: NSNotFound, length: 0))
            await settle()
            checks["notes_native_typing_autosaves"] = store.selectedNoteCard?.content.first?.text.contains("Edited in Notes.") == true
            checks["notes_save_preserves_canvas_geometry"] = store.selectedNoteCard?.position == source.position
                && store.selectedNoteCard?.width == source.width && store.selectedNoteCard?.height == source.height
                && store.selectedNoteCard?.isDetailsExpanded == source.isDetailsExpanded
            store.undo()
            await settle()
            checks["notes_native_text_undo"] = text.string == originalText && store.selectedNoteCard?.content.first?.text == originalText
            let longText = originalText + "\n" + (1...18).map { "A readable note line \($0)." }.joined(separator: "\n")
            text.string = longText
            text.didChangeText()
            await settle()
            checks["notes_long_text_grows_beyond_card_editor_cap"] = text.frame.height > 250
            checks["notes_long_text_scrolls_without_growing_window"] = abs(root.bounds.height - contentSizeBefore.height) < 1
            let editingWidth = text.frame.width
            store.resizeCard(source.id, width: 900, height: source.height, final: true)
            await settle()
            checks["notes_reading_width_is_independent_from_canvas_card"] = abs(text.frame.width - editingWidth) < 1 && text.frame.width > 100
            store.resizeCard(source.id, width: source.width, height: source.height, final: true)
            await settle()
            try screenshot(to: reportURL.appendingPathComponent("clue-map-notes-editor.png"), window: window)
            let other = try require(originalBoard.cards.dropFirst().first, "Need a second Note fixture")
            text.setSelectedRange(NSRange(location: (text.string as NSString).length, length: 0))
            text.insertText("\nSaved before switching.", replacementRange: NSRange(location: NSNotFound, length: 0))
            store.selectNote(NoteID(boardID: originalBoard.id, cardID: other.id))
            checks["notes_selection_flushes_latest_draft"] = store.workspace.boards.first(where: { $0.id == originalBoard.id })?.cards.first(where: { $0.id == source.id })?.content.first?.text.contains("Saved before switching.") == true
            await settle()
            store.setMode(.whiteboard)
            await settle()
            checks["notes_changes_are_shared_with_whiteboard"] = findCanvas(in: root)?.canvas.cardBounds[source.id] != nil
                && store.currentBoard?.cards.first?.content.first?.text.contains("Saved before switching.") == true
            let returnedCamera = findCanvas(in: root)?.cameraViewport
            checks["ordinary_mode_switch_preserves_camera"] = returnedCamera?.origin == cameraBefore.origin
                && returnedCamera?.magnification == cameraBefore.magnification
            store.setMode(.notes)
            await settle()
            store.selectNote(reference)
            await settle()
            checks["notes_show_in_whiteboard_action_is_visible"] = pressAccessibleButton(in: root, label: "Show in Canvas")
            await settle()
            guard let focused = findCanvas(in: root), let bounds = focused.canvas.cardBounds[source.id] else { throw SmokeError("No focused Whiteboard Card") }
            checks["notes_show_in_whiteboard_selects_and_focuses_same_card"] = store.mode == .whiteboard
                && store.selectedCardID == source.id && store.currentBoard?.id == originalBoard.id
                && store.selectedElementIDs == [source.id]
                && hypot(focused.visibleWorldCenter.x - bounds.midX, focused.visibleWorldCenter.y - bounds.midY) < 1
            store.setMode(.notes)
            store.createBoard(name: "Another notes project")
            let foreign = try require(store.createNote(), "Could not create a Note")
            await settle()
            let foreignTextBlock = try require(store.selectedNoteCard?.content.first, "No blank Note content")
            guard let foreignText = nativeViews(NSTextView.self, in: root).first(where: { $0.identifier?.rawValue == "clue-map-note-text-" + foreignTextBlock.id.uuidString }) else { throw SmokeError("No new Note editor") }
            checks["new_note_uses_inline_editor"] = store.editor == nil && store.mode == .notes && store.selectedNote == foreign
            window.makeFirstResponder(foreignText)
            foreignText.insertText("Foreign clue from Notes.", replacementRange: NSRange(location: 0, length: 0))
            await settle()
            store.selectBoard(originalBoard.id)
            store.showAllNotes()
            await settle()
            let all = NotesProjection.entries(workspace: store.workspace)
            checks["all_notes_spans_existing_boards"] = store.notesShowsAll && all.contains { $0.reference == reference }
                && all.contains { $0.reference == foreign }
            guard let table = nativeViews(NSTableView.self, in: root).first,
                  let row = all.firstIndex(where: { $0.reference == foreign }) else { throw SmokeError("No All Notes table") }
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            await settle()
            checks["native_note_list_selects_composite_owner"] = store.selectedNote == foreign
            try screenshot(to: reportURL.appendingPathComponent("clue-map-notes-all.png"), window: window)
            guard let search = nativeViews(NSTextField.self, in: root).first(where: { $0.placeholderString == "Search notes" }) else { throw SmokeError("No native Note search") }
            window.makeFirstResponder(search)
            if let fieldEditor = search.currentEditor() as? NSTextView {
                fieldEditor.selectAll(nil)
                fieldEditor.insertText("Foreign clue", replacementRange: NSRange(location: NSNotFound, length: 0))
            }
            await settle()
            checks["notes_native_search_filters_list"] = nativeViews(NSTableView.self, in: root).first?.numberOfRows == 1
                && store.selectedNote == foreign
            window.makeFirstResponder(nil)
            store.deleteNote(foreign)
            checks["note_delete_removes_same_card"] = store.workspace.boards.first(where: { $0.id == foreign.boardID })?.cards.contains(where: { $0.id == foreign.cardID }) == false
            store.undo()
            checks["notes_delete_undo_restores_owning_board"] = store.workspace.boards.first(where: { $0.id == foreign.boardID })?.cards.contains(where: { $0.id == foreign.cardID }) == true
            await settle()
            store.selectBoard(originalBoard.id)
            await settle()
            try screenshot(to: reportURL.appendingPathComponent("clue-map-notes-page.png"), window: window)
            CardDraftSession.checkpointAllOpenSessions()
            await store.flush()
            let reopened = try await WorkspaceRepository(directoryURL: store.repository.directoryURL).load()
            checks["notes_mode_and_content_persist"] = reopened?.mode == .notes
                && reopened?.boards.first(where: { $0.id == originalBoard.id })?.cards.first(where: { $0.id == source.id })?.content.first?.text.contains("Saved before switching.") == true
        } catch { messages.append(error.localizedDescription) }
        let success = !checks.isEmpty && checks.values.allSatisfy { $0 } && messages.isEmpty
        let result: [String: Any] = ["success": success, "checks": checks, "messages": messages]
        if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: reportURL.appendingPathComponent("smoke-test.json"), options: .atomic)
        }
        if success { NSApp.terminate(nil) } else { Darwin.exit(1) }
    }

    private static func runPreviewChecks(store: AppStore, reportURL: URL) async {
        var checks: [String: Bool] = [:]
        var messages: [String] = []
        do {
            try FileManager.default.createDirectory(at: reportURL, withIntermediateDirectories: true)
            await settle()
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let root = window.contentView, let canvas = findCanvas(in: root) else { throw SmokeError("No native preview test window") }
            try await checkLinkPreviews(store: store, canvasView: canvas, window: window, reportURL: reportURL, checks: &checks)
            await store.flush()
        } catch { messages.append(error.localizedDescription) }
        let success = !checks.isEmpty && checks.values.allSatisfy { $0 } && messages.isEmpty
        let result: [String: Any] = ["success": success, "checks": checks, "messages": messages]
        if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: reportURL.appendingPathComponent("smoke-test.json"), options: .atomic)
        }
        if success { NSApp.terminate(nil) } else { Darwin.exit(1) }
    }

    private static func checkLinkPreviews(store: AppStore, canvasView: ClueCanvasScrollView, window: NSWindow,
        reportURL: URL, checks: inout [String: Bool]) async throws {
        store.createBoard(name: "Link previews")
        canvasView.setZoom(1)
        canvasView.focus(center: MapPoint(x: 0, y: 50))
        let block = ContentBlock(kind: .link, text: "Project overview", url: PreviewSmokeFetcher.articleURL.absoluteString)
        guard let cardID = store.createCard(at: MapPoint(x: -230, y: 0), blocks: [block], header: "Website context") else {
            throw SmokeError("Could not create a link preview fixture")
        }
        await settle()
        let canvas = canvasView.canvas
        let initialBounds = try require(canvas.cardBounds[cardID], "No basic link card bounds")
        checks["plain_link_does_not_load_preview"] = store.linkPreviews.state(for: block.url).snapshot == nil
        store.editCard(cardID)
        await settle()
        guard let editor = cardEditorWindow(in: window), let editorRoot = editor.contentView,
              let mode = nativeViews(NSSegmentedControl.self, in: editorRoot).first(where: {
                  $0.segmentCount == 2 && $0.label(forSegment: 0) == "Link"
              }), let action = mode.action else { throw SmokeError("No Link / Preview mode control") }
        mode.selectedSegment = 1
        NSApp.sendAction(action, to: mode.target, from: mode)
        await settle()
        let loaded = store.linkPreviews.state(for: block.url)
        checks["preview_mode_loads_title_and_summary"] = loaded.snapshot?.metadata.title == "A clearer view of your project"
            && loaded.snapshot?.metadata.summary?.isEmpty == false
        checks["preview_cover_is_managed_locally"] = loaded.snapshot?.imageAssetID.flatMap { try? store.assets.url(for: $0) } != nil
        checks["preview_editor_has_native_refresh"] = findButton(in: editorRoot, identifier: "clue-map-link-refresh-" + block.id.uuidString) != nil
        try screenshot(to: reportURL.appendingPathComponent("clue-map-preview-editor.png"), window: editor)
        guard let done = findButton(in: editorRoot, identifier: "clue-map-card-inspector-close") else { throw SmokeError("No preview inspector close button") }
        done.performClick(nil)
        await settle()
        checks["preview_mode_saves_on_card"] = store.currentBoard?.cards.first?.content.first?.linkDisplayMode == .preview
        checks["preview_updates_natural_card_height"] = (canvas.cardBounds[cardID]?.height ?? 0) > initialBounds.height + 35
        let previewButton = findButton(in: canvas, identifier: "clue-map-link-preview-" + block.id.uuidString)
        checks["preview_card_has_browser_link_hit_target"] = previewButton.map { button in
            let point = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: canvas)
            return canvas.hitTest(point) === button && button.bounds.width > 150
        } ?? false
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        store.editCard(cardID)
        await settle()
        guard let refreshEditor = cardEditorWindow(in: window), let refreshRoot = refreshEditor.contentView,
              let refresh = findButton(in: refreshRoot, identifier: "clue-map-link-refresh-" + block.id.uuidString) else {
            if let panel = cardEditorWindow(in: window) {
                try? screenshot(to: reportURL.appendingPathComponent("clue-map-preview-reopen-failure.png"), window: panel)
            }
            throw SmokeError("No native preview refresh action (editor: \(store.editor != nil), active: \(NSApp.isActive), mode: \(store.currentBoard?.cards.first?.content.first?.linkDisplayMode.rawValue ?? "missing"))")
        }
        refresh.performClick(nil)
        await settle()
        checks["preview_refresh_replaces_cached_metadata"] = store.linkPreviews.state(for: block.url).snapshot?.metadata.title == "Project context, updated"
        findButton(in: refreshRoot, identifier: "clue-map-card-inspector-close")?.performClick(nil)
        await settle()
        let detailsBlock = ContentBlock(kind: .link, text: "Title only", url: PreviewSmokeFetcher.titleOnlyURL.absoluteString,
                                       linkDisplayMode: .preview)
        guard let detailsID = store.createCard(at: MapPoint(x: 230, y: 0), header: "Details preview"),
              var detailsCard = store.currentBoard?.cards.first(where: { $0.id == detailsID }) else {
            throw SmokeError("Could not create details preview")
        }
        detailsCard.content = [ContentBlock(kind: .text, text: "Page previews work in Content and Details.")]
        detailsCard.details = [detailsBlock]
        store.saveCard(detailsCard)
        await settle()
        let shellBefore = canvas.cardBounds[detailsID]
        let portsBefore = ConnectionPort.allCases.compactMap { canvas.portPoint(for: detailsID, port: $0) }
        store.toggleDetails(detailsID)
        await settle()
        let titleOnly = store.linkPreviews.state(for: detailsBlock.url).snapshot
        checks["preview_omits_missing_summary_and_cover"] = titleOnly?.metadata.title == "A useful page title"
            && titleOnly?.metadata.summary == nil && titleOnly?.imageAssetID == nil
        checks["details_preview_does_not_change_shell_or_ports"] = canvas.cardBounds[detailsID] == shellBefore
            && ConnectionPort.allCases.compactMap { canvas.portPoint(for: detailsID, port: $0) } == portsBefore
        let failedBlock = ContentBlock(kind: .link, text: "Original page", url: PreviewSmokeFetcher.unavailableURL.absoluteString,
                                      linkDisplayMode: .preview)
        _ = store.createCard(at: MapPoint(x: 230, y: 260), blocks: [failedBlock], header: "Available as a link")
        await settle()
        let failed = store.linkPreviews.state(for: failedBlock.url)
        checks["preview_failure_preserves_link_and_finishes_loading"] = failed.snapshot == nil && failed.error != nil && !failed.isLoading
        try screenshot(to: reportURL.appendingPathComponent("clue-map-preview-board.png"))
        canvasView.setZoom(1.65)
        canvasView.focus(center: MapPoint(x: -230, y: 0))
        await settle()
        checks["preview_zoom_keeps_loaded_metadata"] = store.linkPreviews.state(for: block.url).snapshot?.metadata.title == "Project context, updated"
        try screenshot(to: reportURL.appendingPathComponent("clue-map-preview-zoom.png"))
        let restored = LinkPreviewStore(repository: LinkPreviewRepository(
            directoryURL: store.repository.directoryURL.appendingPathComponent("LinkPreviews", isDirectory: true),
            assets: store.assets, fetcher: PreviewSmokeFetcher()))
        await restored.load(block.url)
        checks["preview_cache_survives_repository_reopen"] = restored.state(for: block.url).snapshot == store.linkPreviews.state(for: block.url).snapshot
    }

    private static func require<Value>(_ value: Value?, _ message: String) throws -> Value {
        guard let value else { throw SmokeError(message) }
        return value
    }

    private static func endpointsMatch(canvas: ClueCanvasDocumentView, board: ClueBoard) -> Bool {
        board.connections.filter { $0.type == .anchored && $0.hasBoundPorts }.allSatisfy { connection in
            guard let aPort = connection.aPort, let bPort = connection.bPort,
                  let start = canvas.portPoint(for: connection.a, port: aPort),
                  let end = canvas.portPoint(for: connection.b, port: bPort),
                  let points = canvas.routedLines[connection.id] else { return false }
            return points.first == start && points.last == end
        }
    }

    private static func checkFreeConnections(store: AppStore, canvasView: ClueCanvasScrollView,
        window: NSWindow, reportURL: URL, checks: inout [String: Bool]) async throws {
        store.createBoard(name: "Free connections")
        guard let source = store.createCard(blocks: [ContentBlock(kind: .text, text: "Free connections follow the card edge.")], header: "Card A"),
              let target = store.createCard(blocks: [ContentBlock(kind: .text, text: "Clear paths stay straight; obstacles get curved detours.")], header: "Card B"),
              let obstacle = store.createCard(blocks: [ContentBlock(kind: .text, text: "Connections should curve around this card.")], header: "Middle card") else {
            throw SmokeError("Could not create isolated free connection board")
        }
        for (id, position) in [(source, MapPoint(x: -470, y: -80)), (target, MapPoint(x: 330, y: -80)),
                               (obstacle, MapPoint(x: -30, y: -80))] {
            store.moveCard(id, to: position, final: true)
        }
        store.newConnectionType = .free
        store.selectCard(source)
        await settle()
        canvasView.setZoom(0.85); canvasView.focus(center: MapPoint(x: 100, y: 70))
        await settle()
        let canvas = canvasView.canvas
        guard let start = canvas.portPoint(for: source, port: .right), let rect = canvas.cardBounds[target] else {
            throw SmokeError("Missing free gesture geometry")
        }
        let end = CGPoint(x: rect.midX, y: rect.midY)
        canvas.mouseDown(with: try mouse(.leftMouseDown, at: start, viewport: canvasView, window: window))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: end, viewport: canvasView, window: window))
        canvas.mouseUp(with: try mouse(.leftMouseUp, at: end, viewport: canvasView, window: window))
        await settle()
        guard let edge = store.currentBoard?.connections.first, let path = canvas.connectionPath(for: edge.id) else {
            throw SmokeError("Native free body drop did not create a rendered path")
        }
        checks["free_native_body_drop"] = edge.type == .free && edge.aPort == nil && edge.bPort == nil
        checks["free_curved_obstacle_detour"] = path.segments.contains { if case .cubic = $0 { return true }; return false }
        checks["free_detour_curvature_spans_entire_connection"] = path.segments.count == 1
            && path.segments.contains { segment in
                if case .cubic(let from, _, _, let to) = segment { return from == path.points.first && to == path.points.last }
                return false
            }
        let samples = path.sampledPoints(stepsPerCurve: 100)
        checks["free_visible_geometry_avoids_cards"] = samples.allSatisfy { point in
            !canvas.cardBounds.values.contains { $0.insetBy(dx: 0.001, dy: 0.001).contains(point) }
        }
        store.clearSelection(); await settle()
        try screenshot(to: reportURL.appendingPathComponent("clue-map-free-detour.png"))
        var edited = edge
        edited.appearance = ConnectionAppearance(width: 4, color: ConnectionColor(red: 0.2, green: 0.42, blue: 0.82),
                                                opacity: 0.55, pattern: .longDashed)
        checks["connection_appearance_save"] = store.saveConnection(edited)
        store.undo()
        checks["connection_editor_one_undo"] = store.currentBoard?.connections.first == edge
        store.redo(); await settle()
        checks["appearance_keeps_routing_geometry"] = canvas.connectionPath(for: edge.id) == path
        checks["connection_appearance_redo"] = store.currentBoard?.connections.first == edited
        await store.flush()
        let reopened = try await WorkspaceRepository(directoryURL: store.repository.directoryURL).load()
        checks["connection_appearance_persists"] = reopened?.boards.flatMap(\.connections).contains(edited) == true
        try screenshot(to: reportURL.appendingPathComponent("clue-map-line-appearance.png"))
        let wideWidth = canvasView.bounds.width
        if let hitPoint = samples.first(where: { point in
            !canvas.cardBounds.values.contains { $0.insetBy(dx: -15, dy: -15).contains(point) }
        }) {
            canvas.mouseDown(with: try mouse(.leftMouseDown, at: hitPoint, viewport: canvasView, window: window, clickCount: 2))
            await settle()
            checks["connection_inspector_opens_without_sheet"] = store.isConnectionInspectorVisible && store.selectedConnectionID == edge.id && window.attachedSheet == nil
            checks["inspector_reserves_canvas_space"] = canvasView.bounds.width < wideWidth - 300
            if let root = window.contentView {
                let commonColors = ColorPreset.common.compactMap { findButton(in: root, identifier: "clue-map-connection-color-" + $0.id) }
                checks["native_connection_has_default_common_color_palette"] = commonColors.count == ColorPreset.common.count && !containsColorWell(in: root)
                try require(findButton(in: root, identifier: "clue-map-connection-color-advanced"), "No advanced connection color option").performClick(nil)
                await settle()
                checks["native_connection_advanced_color_picker"] = containsColorWell(in: root)
                try screenshot(to: reportURL.appendingPathComponent("clue-map-inspector-initial.png"))
                let sliders = nativeViews(NSSlider.self, in: root)
                let controlInfo = sliders.map { ["min": $0.minValue, "max": $0.maxValue, "value": $0.doubleValue] }
                try JSONSerialization.data(withJSONObject: controlInfo).write(to: reportURL.appendingPathComponent("native-sliders.json"))
                guard let widthSlider = sliders.first,
                      let action = widthSlider.action else { throw SmokeError("No native inspector width control") }
                let fraction = ConnectionWidthSelection.fraction(for: 6)
                widthSlider.doubleValue = widthSlider.maxValue <= 1 ? widthSlider.minValue + fraction * (widthSlider.maxValue - widthSlider.minValue) : 6
                NSApp.sendAction(action, to: widthSlider.target, from: widthSlider)
                checks["inspector_width_changes_immediately"] = abs((store.currentConnection?.appearance.width ?? 0) - 6) < 0.01
                await settle()
                widthSlider.doubleValue = ConnectionWidthSelection.fraction(for: 2) + 0.008
                NSApp.sendAction(action, to: widthSlider.target, from: widthSlider)
                checks["native_width_snaps_to_recommendation"] = store.currentConnection?.appearance.width == 2
                _ = store.updateConnection(edge.id, field: .width) { $0.appearance.width = 2.37 }
                checks["precise_width_is_not_snapped"] = store.currentConnection?.appearance.width == 2.37
                checks["free_shape_uses_automatic_routing"] = !nativeViews(NSSegmentedControl.self, in: root).contains { $0.label(forSegment: 0) == "Straight" }
                _ = store.updateConnection(edge.id) { $0.style = .curve }
                store.moveCard(obstacle, to: MapPoint(x: -30, y: 600), final: true)
                await settle()
                checks["free_curve_stays_straight_without_obstacle"] = canvas.connectionPath(for: edge.id)?.segments.count == 1
                    && canvas.connectionPath(for: edge.id)?.segments.contains { if case .line = $0 { return true }; return false } == true
                try screenshot(to: reportURL.appendingPathComponent("clue-map-free-curve.png"))
                store.moveCard(obstacle, to: MapPoint(x: -30, y: -80), final: true)
                await settle()
                let markerGeometry = canvas.connectionPath(for: edge.id)
                _ = store.updateConnection(edge.id) { $0.appearance.startMarker = .dot; $0.appearance.endMarker = .arrow }
                await settle()
                checks["endpoint_markers_keep_geometry"] = canvas.connectionPath(for: edge.id) == markerGeometry
                checks["endpoint_marker_choices_saved_live"] = store.currentConnection?.appearance.startMarker == .dot && store.currentConnection?.appearance.endMarker == .arrow
                try screenshot(to: reportURL.appendingPathComponent("clue-map-markers.png"))
                let typeControl = try requireControl(root, segments: 2)
                typeControl.selectedSegment = 1
                if let action = typeControl.action { NSApp.sendAction(action, to: typeControl.target, from: typeControl) }
                checks["inspector_type_changes_immediately"] = store.currentConnection?.type == .anchored
                await settle()
                let reset = findButton(in: root, identifier: "clue-map-reset-route")
                checks["anchored_reset_is_permanently_visible_and_wide"] = reset != nil && (reset?.bounds.width ?? 0) >= 250
                checks["anchored_reset_precedes_type_and_side_controls"] = reset.map {
                    $0.convert(CGPoint(x: $0.bounds.midX, y: $0.bounds.midY), to: nil).y
                        > typeControl.convert(CGPoint(x: typeControl.bounds.midX, y: typeControl.bounds.midY), to: nil).y
                } ?? false
                let ports = nativeViews(NSSegmentedControl.self, in: root).filter { $0.segmentCount == 4 }
                guard ports.count >= 2 else { throw SmokeError("No editable native endpoint controls") }
                ports[0].selectedSegment = 2
                if let action = ports[0].action { NSApp.sendAction(action, to: ports[0].target, from: ports[0]) }
                ports[1].selectedSegment = 0
                if let action = ports[1].action { NSApp.sendAction(action, to: ports[1].target, from: ports[1]) }
                checks["existing_anchors_can_change_live"] = store.currentConnection?.aPort == .bottom && store.currentConnection?.bPort == .top
                await settle()
                let points = canvas.connectionPath(for: edge.id)?.points
                checks["edited_anchors_match_rendered_endpoints"] = points?.first == canvas.portPoint(for: source, port: .bottom)
                    && points?.last == canvas.portPoint(for: target, port: .top)
                if let shape = nativeViews(NSSegmentedControl.self, in: root).first(where: { $0.segmentCount == 3 }) {
                    shape.selectedSegment = 2
                    if let action = shape.action { NSApp.sendAction(action, to: shape.target, from: shape) }
                }
                await settle()
                guard let beforeRoute = store.currentConnection, let route = canvas.connectionPath(for: edge.id)?.points,
                      let handle = canvas.polylineHandles(for: edge.id).filter({ abs(route[$0.index].y - route[$0.index + 1].y) < 0.001 }).max(by: { $0.point.y < $1.point.y }) else {
                    throw SmokeError("No native polyline drag handle")
                }
                store.undoManager.removeAllActions()
                let laneEnd = CGPoint(x: handle.point.x, y: handle.point.y + 60)
                canvas.mouseDown(with: try mouse(.leftMouseDown, at: handle.point, viewport: canvasView, window: window))
                canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: laneEnd, viewport: canvasView, window: window))
                checks["polyline_drag_updates_live"] = store.currentConnection?.waypoints.isEmpty == false
                canvas.mouseUp(with: try mouse(.leftMouseUp, at: laneEnd, viewport: canvasView, window: window))
                await settle()
                let manual = store.currentConnection
                checks["manual_route_preserves_ports"] = manual?.aPort == beforeRoute.aPort && manual?.bPort == beforeRoute.bPort
                checks["manual_lane_reaches_drag_position"] = canvas.connectionPath(for: edge.id)?.points.contains { $0.y >= laneEnd.y - 1 } == true
                if let drawn = canvas.connectionPath(for: edge.id)?.sampledPoints(stepsPerCurve: 100) {
                    checks["manual_route_avoids_containers"] = drawn.allSatisfy { point in !canvas.cardBounds.values.contains { $0.insetBy(dx: 0.001, dy: 0.001).contains(point) } }
                }
                store.undo()
                checks["manual_route_one_undo"] = store.currentConnection == beforeRoute && !store.undoManager.canUndo
                store.redo()
                checks["manual_route_redo"] = store.currentConnection == manual
                await settle()
                await store.flush()
                let persisted = try await WorkspaceRepository(directoryURL: store.repository.directoryURL).load()
                checks["manual_route_and_markers_persist"] = persisted?.boards.flatMap(\.connections).first { $0.id == edge.id } == manual
                canvasView.setZoom(0.65); canvasView.focus(center: MapPoint(x: 100, y: 70))
                await settle()
                try screenshot(to: reportURL.appendingPathComponent("clue-map-connection-inspector.png"))
                reset?.performClick(nil)
                await settle()
                checks["anchored_reset_restores_automatic_route_and_keeps_sides"] = store.currentConnection?.waypoints.isEmpty == true
                    && store.currentConnection?.aPort == beforeRoute.aPort && store.currentConnection?.bPort == beforeRoute.bPort
                let currentType = try requireControl(root, segments: 2)
                currentType.selectedSegment = 0
                if let action = currentType.action { NSApp.sendAction(action, to: currentType.target, from: currentType) }
                checks["free_restores_without_pending_state"] = store.currentConnection?.type == .free
                await settle()
                guard let close = findButton(in: root, identifier: "clue-map-inspector-close") else { throw SmokeError("No inspector close button") }
                close.performClick(nil)
                await settle()
                checks["inspector_collapses_completely"] = !store.isConnectionInspectorVisible && abs(canvasView.bounds.width - wideWidth) < 1
                checks["inspector_close_preserves_selection"] = store.selectedConnectionID == edge.id
                guard let collapse = findButton(in: root, identifier: "clue-map-sidebar-toggle") else { throw SmokeError("No native sidebar toggle") }
                let center = canvasView.visibleWorldCenter
                collapse.performClick(nil)
                await settle()
                checks["sidebar_collapses_to_rail"] = store.isSidebarCollapsed && canvasView.bounds.width > wideWidth + 145
                checks["rail_toggle_remains_visible"] = findButton(in: root, identifier: "clue-map-sidebar-toggle") != nil
                checks["panel_resize_keeps_camera_center"] = hypot(canvasView.visibleWorldCenter.x - center.x, canvasView.visibleWorldCenter.y - center.y) < 0.1
                try screenshot(to: reportURL.appendingPathComponent("clue-map-icon-rail.png"))
                findButton(in: root, identifier: "clue-map-sidebar-toggle")?.performClick(nil)
                await settle()
                checks["sidebar_expands_again"] = !store.isSidebarCollapsed && abs(canvasView.bounds.width - wideWidth) < 1
            }
        } else { checks["connection_inspector_opens_without_sheet"] = false }
        checks["english_window_title"] = window.title == "Clue Map"
        store.editConnection(edge.id); await settle()
        guard let initialHandle = canvas.freeHandles(for: edge.id).first,
              let initialShape = canvas.connectionPath(for: edge.id) else { throw SmokeError("No Free preview test path") }
        let liveDestination = CGPoint(x: initialHandle.point.x, y: initialHandle.point.y - 24)
        canvas.mouseDown(with: try mouse(.leftMouseDown, at: initialHandle.point, viewport: canvasView, window: window))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: liveDestination, viewport: canvasView, window: window))
        let liveShape = canvas.connectionPath(for: edge.id)
        checks["free_line_moves_before_mouse_release"] = liveShape != nil && liveShape != initialShape
        checks["free_live_preview_attaches_to_control"] = liveShape?.sampledPoints(stepsPerCurve: 100).contains {
            hypot($0.x - liveDestination.x, $0.y - liveDestination.y) < 0.01
        } == true
        checks["free_live_preview_avoids_card_shells"] = liveShape?.sampledPoints(stepsPerCurve: 100).allSatisfy {
            point in !canvas.cardBounds.values.contains { $0.insetBy(dx: 0.001, dy: 0.001).contains(point) }
        } == true
        try screenshot(to: reportURL.appendingPathComponent("clue-map-free-live-drag.png"))
        canvas.mouseUp(with: try mouse(.leftMouseUp, at: liveDestination, viewport: canvasView, window: window))
        checks["free_mouse_release_keeps_validated_preview"] = canvas.connectionPath(for: edge.id) == liveShape
        await settle()
        store.resetConnectionRoute(edge.id); await settle()
        guard let freeHandle = canvas.freeHandles(for: edge.id).first, let obstacleBounds = canvas.cardBounds[obstacle] else {
            throw SmokeError("No Free route control point")
        }
        let destination = CGPoint(x: obstacleBounds.midX, y: obstacleBounds.maxY + 38)
        canvas.mouseDown(with: try mouse(.leftMouseDown, at: freeHandle.point, viewport: canvasView, window: window))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: destination, viewport: canvasView, window: window))
        checks["free_control_drag_updates_live"] = store.currentConnection?.freeWaypoints.isEmpty == false
        canvas.mouseUp(with: try mouse(.leftMouseUp, at: destination, viewport: canvasView, window: window))
        await settle()
        checks["free_user_control_position_is_honored"] = canvas.connectionPath(for: edge.id)?.sampledPoints(stepsPerCurve: 100).contains {
            hypot($0.x - destination.x, $0.y - destination.y) < 0.01
        } == true
        try screenshot(to: reportURL.appendingPathComponent("clue-map-free-manual.png"))
        store.closeConnectionInspector()
    }

    private static func checkMinimalCards(store: AppStore, canvasView: ClueCanvasScrollView,
        window: NSWindow, imageID: String?, reportURL: URL, checks: inout [String: Bool]) async throws {
        guard let imageID else { throw SmokeError("No image for compact card verification") }
        store.createBoard(name: "Optional card sections")
        canvasView.setZoom(1); canvasView.focus(center: MapPoint(x: 0, y: 60))
        await settle()
        store.importImages([try store.assets.url(for: imageID)], at: MapPoint(x: 0, y: 60))
        await settle()
        guard let imageCard = store.currentBoard?.cards.first,
              let imageBounds = canvasView.canvas.cardBounds[imageCard.id] else {
            throw SmokeError("Standalone image card was not rendered")
        }
        let canvas = canvasView.canvas
        checks["image_import_has_no_title_or_details"] = imageCard.header.isEmpty && imageCard.details.isEmpty
            && imageCard.content.count == 1 && imageCard.content[0].kind == .image && imageCard.content[0].text.isEmpty
        checks["image_card_has_no_details_control_or_panel"] = findButton(in: canvas, identifier: "clue-map-disclosure-" + imageCard.id.uuidString) == nil
            && canvas.detailsBounds[imageCard.id] == nil
        checks["image_card_compact_height"] = imageBounds.height <= MapTheme.imageHeight + 14
        let menu = canvas.contextMenu(cardID: imageCard.id)
        checks["empty_details_have_no_context_action"] = !menu.items.contains { $0.title == "Expand / collapse details" }
        guard let edit = menu.items.first(where: { $0.title == "Edit card…" }), let editAction = edit.action else {
            throw SmokeError("Image card has no native edit action")
        }
        NSApp.sendAction(editAction, to: edit.target, from: edit)
        await settle()
        checks["titleless_image_card_can_open_editor"] = store.editor?.id == imageCard.id && cardEditorWindow(in: window) != nil
        store.editor = nil
        await settle()
        let start = CGPoint(x: imageBounds.minX + 60, y: imageBounds.minY + 5)
        let end = CGPoint(x: start.x + 40, y: start.y + 25)
        guard let handle = canvas.hitTest(canvasView.worldToView(start)) else { throw SmokeError("No titleless card drag target") }
        checks["titleless_top_edge_has_drag_target"] = NSStringFromClass(type(of: handle)).contains("CardDragHandleView")
        let imageCenter = canvasView.worldToView(CGPoint(x: imageBounds.midX, y: imageBounds.midY))
        checks["image_center_is_not_blocked_by_drag_target"] = canvas.hitTest(imageCenter).map { !NSStringFromClass(type(of: $0)).contains("CardDragHandleView") } ?? false
        handle.mouseDown(with: try mouse(.leftMouseDown, at: start, viewport: canvasView, window: window))
        handle.mouseDragged(with: try mouse(.leftMouseDragged, at: end, viewport: canvasView, window: window))
        handle.mouseUp(with: try mouse(.leftMouseUp, at: end, viewport: canvasView, window: window))
        checks["titleless_card_native_drag"] = store.currentBoard?.cards.first?.position == MapPoint(x: imageCard.position.x + 40, y: imageCard.position.y + 25)
        store.undo(); await settle()
        store.clearSelection(); await settle()
        try screenshot(to: reportURL.appendingPathComponent("clue-map-image-only.png"))

        var edited = imageCard
        edited.header = "Image with context"
        edited.details = [ContentBlock(kind: .text, text: "Supporting notes added after importing the image.")]
        store.saveCard(edited); await settle()
        checks["added_title_and_details_update_layout"] = (canvas.cardBounds[imageCard.id]?.height ?? 0) > imageBounds.height + 75
            && findButton(in: canvas, identifier: "clue-map-disclosure-" + imageCard.id.uuidString) != nil
        checks["new_details_start_collapsed"] = canvas.detailsBounds[imageCard.id] == nil
        findButton(in: canvas, identifier: "clue-map-disclosure-" + imageCard.id.uuidString)?.performClick(nil)
        await settle()
        checks["added_details_expand_natively"] = canvas.detailsBounds[imageCard.id] != nil
        try screenshot(to: reportURL.appendingPathComponent("clue-map-image-with-sections.png"))

        edited.header = ""; edited.details = []
        store.saveCard(edited); await settle()
        checks["removed_sections_disappear_and_shrink"] = canvas.cardBounds[imageCard.id]?.height == imageBounds.height
            && canvas.detailsBounds[imageCard.id] == nil
            && findButton(in: canvas, identifier: "clue-map-disclosure-" + imageCard.id.uuidString) == nil
        guard let titleOnly = store.createCard(at: MapPoint(x: -300, y: 250), header: "Title only"),
              let empty = store.createCard(at: MapPoint(x: 150, y: 250)) else { throw SmokeError("Could not create optional section cards") }
        await settle()
        checks["title_only_has_no_content_placeholder_space"] = (canvas.cardBounds[titleOnly]?.height ?? 0) <= 47
        checks["empty_card_uses_minimal_shell"] = canvas.cardBounds[empty]?.height == ClueCardGeometry.minimumShellHeight
        store.clearSelection(); await settle()
        try screenshot(to: reportURL.appendingPathComponent("clue-map-optional-sections.png"))
        await store.flush()
        let reloaded = try await WorkspaceRepository(directoryURL: store.repository.directoryURL).load()
        checks["optional_sections_persist"] = reloaded == store.workspace
        if let root = window.contentView {
            checks["toolbar_has_no_connection_type_menu"] = !nativeViews(NSButton.self, in: root).contains {
                $0.toolTip == "Type for new connections" || $0.title == "Free" || $0.title == "Anchored"
            }
        }
    }

    private static func checkEditingResizeAndVideo(store: AppStore, canvasView: ClueCanvasScrollView,
        window: NSWindow, reportURL: URL, checks: inout [String: Bool]) async throws {
        store.createBoard(name: "Resize and video")
        canvasView.setZoom(1); canvasView.focus(center: MapPoint())
        guard let id = store.createCard(header: "Click to edit") else { throw SmokeError("No editable card") }
        store.clearSelection(); await settle()
        let canvas = canvasView.canvas
        guard let shell = canvas.cardBounds[id], let handle = canvas.resizeHandles(for: id).first(where: { $0.axis == .both }) else {
            throw SmokeError("No native card resize handle")
        }
        store.undoManager.removeAllActions()
        let resizeEnd = CGPoint(x: handle.point.x + 100, y: handle.point.y + 120)
        canvas.mouseDown(with: try mouse(.leftMouseDown, at: handle.point, viewport: canvasView, window: window))
        canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: resizeEnd, viewport: canvasView, window: window))
        checks["card_resize_updates_live"] = store.currentBoard?.cards.first?.width == Double(shell.width + 100)
            && store.currentBoard?.cards.first?.height == Double(shell.height + 120)
        canvas.mouseUp(with: try mouse(.leftMouseUp, at: resizeEnd, viewport: canvasView, window: window))
        await settle()
        checks["card_resize_matches_native_shell"] = canvas.cardBounds[id]?.size == CGSize(width: shell.width + 100, height: shell.height + 120)
        store.undo()
        checks["card_resize_one_undo_restores_natural_height"] = store.currentBoard?.cards.first?.height == nil && !store.undoManager.canUndo
        await settle()
        guard let bounds = canvas.cardBounds[id] else { throw SmokeError("No card after undo") }
        let click = CGPoint(x: bounds.minX + 90, y: bounds.minY + 22)
        guard let clickTarget = canvas.hitTest(canvasView.worldToView(click)) else { throw SmokeError("No card click target") }
        clickTarget.mouseDown(with: try mouse(.leftMouseDown, at: click, viewport: canvasView, window: window))
        clickTarget.mouseUp(with: try mouse(.leftMouseUp, at: click, viewport: canvasView, window: window))
        await settle()
        checks["single_card_click_selects_without_editing"] = store.selectedCardID == id && store.editor == nil
        clickTarget.mouseDown(with: try mouse(.leftMouseDown, at: click, viewport: canvasView, window: window, clickCount: 2))
        clickTarget.mouseUp(with: try mouse(.leftMouseUp, at: click, viewport: canvasView, window: window, clickCount: 2))
        await settle()
        checks["double_card_click_opens_editor"] = store.editor?.id == id && window.attachedSheet == nil && cardEditorWindow(in: window) != nil
        guard let editor = cardEditorWindow(in: window), let content = editor.contentView,
              let title = nativeViews(NSTextField.self, in: content).first(where: { ($0.placeholderString ?? $0.placeholderAttributedString?.string) == "Title (optional)" }) else {
            throw SmokeError("No native title editor")
        }
        title.stringValue = "Saved by outside click"
        title.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: title))
        try screenshot(to: reportURL.appendingPathComponent("clue-map-editor-popover.png"), window: editor)
        let outside = canvasView.viewToWorld(CGPoint(x: 24, y: 24))
        NSApp.postEvent(try mouse(.leftMouseDown, at: outside, viewport: canvasView, window: window), atStart: false)
        NSApp.postEvent(try mouse(.leftMouseUp, at: outside, viewport: canvasView, window: window), atStart: false)
        await settle()
        checks["outside_click_closes_and_saves_card"] = store.editor == nil && store.currentBoard?.cards.first?.header == "Saved by outside click"
        checks["outside_click_completes_card_selection"] = store.selectedElementIDs.isEmpty && store.selectedCardID == nil
        try JSONSerialization.data(withJSONObject: ["closed": store.editor == nil,
            "savedTitle": store.currentBoard?.cards.first?.header ?? ""], options: [.prettyPrinted])
            .write(to: reportURL.appendingPathComponent("outside-click-state.json"))
        if store.editor != nil { store.editor = nil; await settle() }

        store.editCard(id); await settle()
        guard let cancelEditor = cardEditorWindow(in: window), let cancelContent = cancelEditor.contentView,
              let cancelTitle = nativeViews(NSTextField.self, in: cancelContent).first(where: { ($0.placeholderString ?? $0.placeholderAttributedString?.string) == "Title (optional)" }) else {
            throw SmokeError("No reopened card editor")
        }
        checks["native_media_picker_action_available"] = pressAccessibleButton(in: cancelContent, label: "Insert an image here")
        await settle()
        if let picker = NSApp.windows.compactMap({ $0 as? NSOpenPanel }).first(where: { $0.isVisible }) {
            checks["media_picker_keeps_editor_alive"] = store.editor?.id == id && cancelEditor.isVisible
            picker.cancel(nil)
            await settle()
            checks["cancelled_media_picker_preserves_editor"] = store.editor?.id == id && cancelEditor.isVisible
        } else { checks["media_picker_keeps_editor_alive"] = false }
        cancelTitle.stringValue = "Autosaved title"
        cancelTitle.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: cancelTitle))
        checks["card_inspector_has_no_done_or_cancel"] = findButton(in: cancelContent, identifier: "clue-map-editor-cancel") == nil
            && findButton(in: cancelContent, identifier: "clue-map-editor-done") == nil
        findButton(in: cancelContent, identifier: "clue-map-card-inspector-close")?.performClick(nil)
        await settle()
        checks["inspector_close_keeps_autosaved_changes"] = store.editor == nil && store.currentBoard?.cards.first?.header == "Autosaved title"
        if store.editor != nil { store.editor = nil; await settle() }

        let videoURL = reportURL.appendingPathComponent("fixture-video.mp4")
        try await makeVideoFixture(at: videoURL)
        store.importMedia([videoURL], at: MapPoint(x: 40, y: 130))
        await settle()
        guard let videoCard = store.currentBoard?.cards.first(where: { $0.content.first?.kind == .video }),
              let assetID = videoCard.content.first?.assetID else { throw SmokeError("Video import did not create a card") }
        checks["video_import_is_managed_untitled_content"] = videoCard.header.isEmpty && videoCard.details.isEmpty
            && (try? store.assets.url(for: assetID)) != videoURL
        store.resizeCard(videoCard.id, width: 480, height: 270, final: true)
        await settle()
        guard let playerView = nativeViews(AVPlayerView.self, in: canvas).first, let player = playerView.player else {
            throw SmokeError("Video card has no native player")
        }
        let deadline = ProcessInfo.processInfo.systemUptime + 4
        while player.currentItem?.status != .readyToPlay && ProcessInfo.processInfo.systemUptime < deadline {
            try? await Task.sleep(for: .milliseconds(30))
        }
        checks["video_native_player_prepares_without_autoplay"] = player.currentItem?.status == .readyToPlay && player.rate == 0
        player.play(); try? await Task.sleep(for: .milliseconds(180))
        checks["video_native_playback_works"] = player.rate > 0
        player.pause()
        checks["video_resized_shell_matches_dimensions"] = canvas.cardBounds[videoCard.id]?.size == CGSize(width: 480, height: 270)
        try screenshot(to: reportURL.appendingPathComponent("clue-map-video.png"))
        await store.flush()
        let reloaded = try await WorkspaceRepository(directoryURL: store.repository.directoryURL).load()
        checks["video_and_size_persist"] = reloaded == store.workspace
    }

    private static func runEditorChecks(store: AppStore, reportURL: URL) async {
        var checks: [String: Bool] = [:]
        var messages: [String] = []
        do {
            try FileManager.default.createDirectory(at: reportURL, withIntermediateDirectories: true)
            await settle()
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }),
                  let root = window.contentView, let canvas = findCanvas(in: root) else { throw SmokeError("No native editor test window") }
            try await checkEditingResizeAndVideo(store: store, canvasView: canvas, window: window, reportURL: reportURL, checks: &checks)
        } catch { messages.append(error.localizedDescription) }
        let success = !checks.isEmpty && checks.values.allSatisfy { $0 } && messages.isEmpty
        let data = try? JSONSerialization.data(withJSONObject: ["success": success, "checks": checks, "messages": messages], options: [.prettyPrinted, .sortedKeys])
        try? data?.write(to: reportURL.appendingPathComponent("smoke-test.json"), options: .atomic)
        if success { NSApp.terminate(nil) } else { Darwin.exit(1) }
    }

    static func makeVideoFixture(at url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 160, AVVideoHeightKey: 96])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
            sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 160, kCVPixelBufferHeightKey as String: 96])
        writer.add(input)
        guard writer.startWriting() else { throw SmokeError("Could not create video fixture") }
        writer.startSession(atSourceTime: .zero)
        var pixel: CVPixelBuffer?
        guard CVPixelBufferCreate(nil, 160, 96, kCVPixelFormatType_32BGRA,
            [kCVPixelBufferCGImageCompatibilityKey as String: true, kCVPixelBufferCGBitmapContextCompatibilityKey as String: true] as CFDictionary,
            &pixel) == kCVReturnSuccess, let pixel else { throw SmokeError("No video pixels") }
        CVPixelBufferLockBaseAddress(pixel, [])
        if let context = CGContext(data: CVPixelBufferGetBaseAddress(pixel), width: 160, height: 96,
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixel), space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            context.setFillColor(CGColor(red: 0.18, green: 0.45, blue: 0.68, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 160, height: 96))
            context.setFillColor(CGColor(red: 0.82, green: 0.9, blue: 0.96, alpha: 1))
            context.fill(CGRect(x: 40, y: 30, width: 80, height: 36))
        }
        CVPixelBufferUnlockBaseAddress(pixel, [])
        for time in [0, 15, 30] {
            let deadline = ProcessInfo.processInfo.systemUptime + 4
            while !input.isReadyForMoreMediaData && ProcessInfo.processInfo.systemUptime < deadline {
                try? await Task.sleep(for: .milliseconds(10))
            }
            guard input.isReadyForMoreMediaData, adaptor.append(pixel, withPresentationTime: CMTime(value: Int64(time), timescale: 30)) else {
                throw SmokeError("Could not encode video fixture")
            }
        }
        writer.endSession(atSourceTime: CMTime(value: 60, timescale: 30))
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw SmokeError("Video fixture did not finish") }
    }

    private static func cardEditorWindow(in main: NSWindow) -> NSWindow? {
        guard let root = main.contentView,
              findButton(in: root, identifier: "clue-map-card-inspector-close") != nil else { return nil }
        return main
    }

    private static func runSettingsLayoutChecks(store: AppStore, reportURL: URL) async {
        var checks: [String: Bool] = [:]
        var messages: [String] = []
        do {
            try FileManager.default.createDirectory(at: reportURL, withIntermediateDirectories: true)
            store.createBoard(name: "User-authored Board")
            let originalID = try require(store.createCard(header: "Settings"), "No original Card")
            let original = try require(store.currentBoard?.cards.first, "No original Card data")
            store.updateCardPreset { $0.width = 380; $0.height = 180; $0.automaticallySizesWidth = false }
            let newID = try require(store.createCard(at: MapPoint(x: 200, y: 100), header: "Custom size", staggered: false), "No custom Card")
            await settle()
            let window = try require(NSApp.windows.first { $0.isVisible && $0.title == "Clue Map" }, "No main window")
            let root = try require(window.contentView, "No main view")
            let viewport = try require(findCanvas(in: root), "No Canvas")
            viewport.setZoom(1)
            checks["new_card_uses_default_width_and_height"] = viewport.canvas.cardBounds[newID]?.size == CGSize(width: 380, height: 180)
            checks["old_card_geometry_and_content_preserved"] = store.currentBoard?.cards.first { $0.id == originalID } == original
            let ghost = viewport.canvas.linkedCardGhostRects(for: originalID).first
            checks["ghost_preview_matches_parent_shell"] = ghost?.rectangle.size == viewport.canvas.cardBounds[originalID]?.size
            let textID = try require(store.createFrame(at: MapPoint(x: -200, y: -100), shape: .text), "No Text")
            store.updateFrame(textID) { $0.text = "Position"; $0.width = 280; $0.height = 180 }
            let filledID = try require(store.createPresetFrame(at: MapPoint(x: 200, y: -100)), "No filled Frame")
            store.updateFrame(filledID) { $0.text = "Position"; $0.width = 280; $0.height = 180 }
            for id in [textID, filledID] {
                store.editFrame(id); await settle()
                let frame = try require(store.currentFrame, "No selected Frame")
                viewport.focus(center: MapPoint(x: frame.position.x + frame.width / 2, y: frame.position.y + frame.height / 2))
                await settle()
                let horizontal = try require(nativeViews(NSSegmentedControl.self, in: root).first {
                    $0.segmentCount == 3 && $0.label(forSegment: 0) == "Left"
                }, "No horizontal alignment control")
                let vertical = try require(nativeViews(NSSegmentedControl.self, in: root).first {
                    $0.segmentCount == 3 && $0.label(forSegment: 0) == "Top"
                }, "No vertical alignment control")
                for (x, h) in FrameTextHorizontalAlignment.allCases.enumerated() {
                    for (y, v) in FrameTextVerticalAlignment.allCases.enumerated() {
                        horizontal.selectedSegment = x
                        if let action = horizontal.action { NSApp.sendAction(action, to: horizontal.target, from: horizontal) }
                        vertical.selectedSegment = y
                        if let action = vertical.action { NSApp.sendAction(action, to: vertical.target, from: vertical) }
                        await settle()
                        let updated = try require(store.currentFrame, "No aligned Frame")
                        checks["\(id == textID ? "text" : "filled")_\(h.rawValue)_\(v.rawValue)"] = updated.textHorizontalAlignment == h
                            && updated.textVerticalAlignment == v && updated.width == frame.width && updated.height == frame.height
                            && updated.position == frame.position && updated.text == "Position"
                        if h != .center && v != .center {
                            try screenshot(to: reportURL.appendingPathComponent("\(id == textID ? "text" : "filled")-\(h.rawValue)-\(v.rawValue).png"), window: window)
                        }
                    }
                }
            }
            store.selectCard(originalID); store.changeLayer(.bringToFront)
            let newest = try require(store.createFrame(shape: .ellipse), "No newest element")
            checks["new_element_is_above_previous_frontmost_element"] = store.currentBoard?.orderedElementIDs.last == newest
            store.clearSelection(); await settle()
            func settingsItem(in menu: NSMenu) -> NSMenuItem? {
                for item in menu.items {
                    if ["Settings…", "Settings...", "Settings"].contains(item.title) { return item }
                    if let child = item.submenu, let found = settingsItem(in: child) { return found }
                }
                return nil
            }
            if let menu = NSApp.mainMenu, let item = settingsItem(in: menu), let action = item.action {
                NSApp.sendAction(action, to: item.target, from: item)
            } else { NSApp.sendAction(NSSelectorFromString("showSettingsWindow:"), to: nil, from: nil) }
            await settle()
            guard store.isSettingsVisible else { throw SmokeError("No Settings page") }
            let settings = window
            let settingsRoot = try require(settings.contentView, "No Settings content")
            try screenshot(to: reportURL.appendingPathComponent("settings-en.png"), window: settings)
            func chooseLanguage(_ label: String) throws {
                let picker = try require(nativeViews(NSSegmentedControl.self, in: settingsRoot).first {
                    $0.segmentCount == 2 && $0.label(forSegment: 0) == "English" && $0.label(forSegment: 1) == "中文"
                }, "No language picker")
                picker.selectedSegment = label == "English" ? 0 : 1
                guard let action = picker.action else { throw SmokeError("No language picker action") }
                NSApp.sendAction(action, to: picker.target, from: picker)
            }
            let before = store.workspace
            try chooseLanguage("中文"); await settle()
            AppLocalization.shared.refreshSystemUI()
            let titles = NSApp.mainMenu?.items.map(\.title) ?? []
            checks["language_picker_updates_language"] = store.language == .chinese
            checks["global_menus_are_chinese"] = ["文件", "编辑", "视图", "窗口"].allSatisfy { titles.contains($0) }
            checks["global_menus_remain_unique"] = Set(titles).count == titles.count
            checks["language_preserves_all_user_data"] = store.workspace == before
            try JSONSerialization.data(withJSONObject: titles, options: [.prettyPrinted]).write(to: reportURL.appendingPathComponent("menus-zh.json"))
            try screenshot(to: reportURL.appendingPathComponent("settings-zh.png"), window: settings)
            try screenshot(to: reportURL.appendingPathComponent("canvas-zh.png"), window: window)
            try chooseLanguage("English"); await settle()
            AppLocalization.shared.refreshSystemUI()
            let english = NSApp.mainMenu?.items.map(\.title) ?? []
            checks["language_switches_back_to_english"] = store.language == .english && english.contains("File") && english.contains("Edit")
            store.closeSettings()
            await store.flush()
            let saved = try require(try await store.repository.load(), "No saved workspace")
            checks["alignment_and_layers_persist"] = saved.boards.last?.frames.first { $0.id == filledID }?.textHorizontalAlignment == .right
                && saved.boards.last?.frames.first { $0.id == filledID }?.textVerticalAlignment == .bottom
                && saved.boards.last?.orderedElementIDs.last == newest
        } catch { messages.append(error.localizedDescription) }
        let success = !checks.isEmpty && checks.values.allSatisfy { $0 } && messages.isEmpty
        let report: [String: Any] = ["success": success, "checks": checks, "messages": messages]
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: reportURL.appendingPathComponent("smoke-test.json"))
        }
        Darwin.exit(success ? 0 : 1)
    }

    private static func runCanvasProductivityChecks(store: AppStore, reportURL: URL) async {
        var checks: [String: Bool] = [:]
        var messages: [String] = []
        let clipboard = NSPasteboard.general
        let previousItems = clipboard.pasteboardItems?.map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        } ?? []
        func restoreClipboard() {
            clipboard.clearContents()
            let items = previousItems.map { values in
                let item = NSPasteboardItem()
                for (type, data) in values { item.setData(data, forType: type) }
                return item
            }
            clipboard.writeObjects(items)
        }
        do {
            try FileManager.default.createDirectory(at: reportURL, withIntermediateDirectories: true)
            store.createBoard(name: "Canvas workflows")
            let source = try require(store.createCard(blocks: [ContentBlock(kind: .text, text: "A complete copy keeps its appearance and size.")],
                header: "Original Card"), "No source Card")
            var original = try require(store.currentBoard?.cards.first { $0.id == source }, "No source data")
            original.details = [ContentBlock(kind: .text, text: "Supporting details are copied too.")]
            original.references = "Separate source references"
            original.headerTextStyle = TextStyle(size: 20, weight: .bold)
            store.saveCard(original)
            store.resizeCard(source, width: 244, height: 270, final: true)
            store.moveCard(source, to: MapPoint(x: -320, y: -200), final: true)
            store.toggleDetails(source)
            let target = try require(store.createCard(header: "Align this Card"), "No alignment Card")
            store.resizeCard(target, width: 244, height: 270, final: true)
            store.moveCard(target, to: MapPoint(x: 220, y: 180), final: true)
            store.clearSelection()
            await settle()
            let window = try require(NSApp.windows.first { $0.isVisible && $0.title == "Clue Map" }, "No main window")
            let root = try require(window.contentView, "No main view")
            let viewport = try require(findCanvas(in: root), "No Canvas")
            viewport.setZoom(1); viewport.focus(center: MapPoint()); await settle()
            let canvas = viewport.canvas
            let start = CGPoint(x: 250, y: 200), end = CGPoint(x: -286, y: 200)
            canvas.mouseDown(with: try mouse(.leftMouseDown, at: start, viewport: viewport, window: window))
            canvas.mouseDragged(with: try mouse(.leftMouseDragged, at: end, viewport: viewport, window: window))
            checks["drag_snaps_left_edges"] = canvas.cardBounds[target]?.minX == canvas.cardBounds[source]?.minX
            checks["drag_displays_alignment_guide"] = !canvas.alignmentGuides.isEmpty
            try screenshot(to: reportURL.appendingPathComponent("alignment-guide.png"), window: window)
            canvas.mouseUp(with: try mouse(.leftMouseUp, at: end, viewport: viewport, window: window))
            checks["release_removes_alignment_guide"] = canvas.alignmentGuides.isEmpty
            store.selectCard(source); await settle()
            window.makeFirstResponder(canvas)
            func command(_ character: String, keyCode: UInt16) throws -> NSEvent {
                try require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: keyCode), "No command event")
            }
            let sourceShell = try require(canvas.cardBounds[source], "No source shell")
            let sourceFull = try require(canvas.fullCardBounds[source], "No source Details")
            checks["native_command_copy"] = canvas.performKeyEquivalent(with: try command("c", keyCode: 8))
                && clipboard.data(forType: AppStore.canvasClipboardType) != nil
            checks["native_command_paste"] = canvas.performKeyEquivalent(with: try command("v", keyCode: 9))
            await settle()
            let pasted = try require(store.selectedCardID, "No pasted Card")
            checks["copy_keeps_rendered_shell_and_details_size"] = pasted != source
                && canvas.cardBounds[pasted]?.size == sourceShell.size && canvas.fullCardBounds[pasted]?.size == sourceFull.size
            checks["copy_keeps_typography_and_references"] = store.currentBoard?.cards.first { $0.id == pasted }?.headerTextStyle == original.headerTextStyle
                && store.currentBoard?.cards.first { $0.id == pasted }?.references == original.references
            try screenshot(to: reportURL.appendingPathComponent("copied-cards.png"), window: window)
            let blank = CGPoint(x: 400, y: -240)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try mouse(type, at: blank, viewport: viewport, window: window, clickCount: 2)
                if type == .leftMouseDown { canvas.mouseDown(with: event) } else { canvas.mouseUp(with: event) }
            }
            await settle()
            checks["empty_double_click_defaults_to_card"] = store.currentBoard?.cards.count == 4 && store.editor != nil
            let popup = try require(NSApp.windows.first { $0.isVisible && $0.accessibilityLabel() == "Card editor" }, "No new Card popup")
            let form = try require(popup.contentView, "No popup form")
            let cardID = try require(store.editor?.id, "No new Card ID")
            let sizeID = "clue-map-header-font-" + cardID.uuidString + "-size"
            checks["title_font_initially_collapsed"] = !nativeViews(NSTextField.self, in: form).contains { $0.identifier?.rawValue == sizeID }
            try screenshot(to: reportURL.appendingPathComponent("title-font-collapsed.png"), window: popup)
            checks["title_font_disclosure_opens"] = pressAccessibleButton(in: form, label: "Font")
            await settle()
            checks["title_font_controls_appear_without_materializing_style"] = nativeViews(NSTextField.self, in: form).contains { $0.identifier?.rawValue == sizeID }
                && store.currentBoard?.cards.first { $0.id == cardID }?.headerTextStyle == nil
            try screenshot(to: reportURL.appendingPathComponent("title-font-expanded.png"), window: popup)
            store.closeCardPopup(); store.canvasCreationKind = .ellipse; await settle()
            let shapePoint = CGPoint(x: 400, y: 350)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try mouse(type, at: shapePoint, viewport: viewport, window: window, clickCount: 2)
                if type == .leftMouseDown { canvas.mouseDown(with: event) } else { canvas.mouseUp(with: event) }
            }
            await settle()
            checks["configured_empty_double_click_creates_ellipse"] = store.currentFrame?.shape == .ellipse
            store.closeFrameInspector()
            await store.flush()
            checks["workspace_persists"] = store.saveStatus != .failed
        } catch { messages.append(error.localizedDescription) }
        let success = !checks.isEmpty && checks.values.allSatisfy { $0 } && messages.isEmpty
        let report: [String: Any] = ["success": success, "checks": checks, "messages": messages]
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: reportURL.appendingPathComponent("smoke-test.json"))
        }
        restoreClipboard()
        Darwin.exit(success ? 0 : 1)
    }

    private static func pressAccessibleButton(in view: NSView, label: String) -> Bool {
        if let button = nativeViews(NSButton.self, in: view).first(where: { $0.title == label || $0.accessibilityLabel() == label || $0.toolTip == label }) {
            button.performClick(nil); return true
        }
        let labelSelector = NSSelectorFromString("accessibilityLabel")
        let childrenSelector = NSSelectorFromString("accessibilityChildren")
        let pressSelector = NSSelectorFromString("accessibilityPerformPress")
        func visit(_ object: NSObject, depth: Int) -> Bool {
            guard depth < 24 else { return false }
            if object.responds(to: labelSelector),
               object.perform(labelSelector)?.takeUnretainedValue() as? String == label,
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

    private static func nativeViews<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        var result = (view as? T).map { [$0] } ?? []
        for child in view.subviews { result.append(contentsOf: nativeViews(type, in: child)) }
        return result
    }

    private static func requireControl(_ root: NSView, segments: Int) throws -> NSSegmentedControl {
        let candidates = nativeViews(NSSegmentedControl.self, in: root).filter { $0.segmentCount == segments }
        let control = segments == 2 ? candidates.first(where: { $0.label(forSegment: 0) == "Free" }) ?? candidates.first : candidates.first
        guard let control else {
            throw SmokeError("Missing native segmented inspector control")
        }
        return control
    }

    private static func containsColorWell(in view: NSView) -> Bool {
        view is NSColorWell || view.subviews.contains { containsColorWell(in: $0) }
    }

    private static func findCanvas(in view: NSView) -> ClueCanvasScrollView? {
        if let canvas = view as? ClueCanvasScrollView { return canvas }
        for child in view.subviews { if let canvas = findCanvas(in: child) { return canvas } }
        return nil
    }

    private static func findButton(in view: NSView, identifier: String) -> NSButton? {
        func visit(_ view: NSView) -> NSButton? {
            if let button = view as? NSButton, button.identifier?.rawValue == identifier || button.accessibilityIdentifier() == identifier { return button }
            for child in view.subviews { if let found = visit(child) { return found } }
            return nil
        }
        return visit(view)
    }

    private static func containsPopup(in view: NSView) -> Bool {
        view is NSPopUpButton || view.subviews.contains(where: containsPopup)
    }

    private static func mouse(_ type: NSEvent.EventType, at point: CGPoint, viewport: ClueCanvasScrollView, window: NSWindow, clickCount: Int = 1) throws -> NSEvent {
        guard let event = NSEvent.mouseEvent(with: type, location: viewport.canvas.convert(viewport.worldToView(point), to: nil),
            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, clickCount: clickCount, pressure: type == .leftMouseUp ? 0 : 1) else {
            throw SmokeError("Unable to synthesize native mouse event")
        }
        return event
    }

    private static func screenshot(to url: URL, window requestedWindow: NSWindow? = nil) throws {
        guard let window = requestedWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.contentView != nil }), let view = window.contentView else {
            throw SmokeError("No rendered app window")
        }
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw SmokeError("Unable to capture app view") }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        // NSHostingView captures can contain transparent titlebar/material regions.
        // Composite onto the real window background for a faithful standalone PNG.
        guard let opaque = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: bitmap.pixelsWide, pixelsHigh: bitmap.pixelsHigh,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
            let context = NSGraphicsContext(bitmapImageRep: opaque) else { throw SmokeError("Unable to compose capture") }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        (window.backgroundColor.alphaComponent > 0.99 ? window.backgroundColor : NSColor.windowBackgroundColor).setFill()
        NSRect(x: 0, y: 0, width: opaque.pixelsWide, height: opaque.pixelsHigh).fill()
        if let cg = bitmap.cgImage { context.cgContext.draw(cg, in: CGRect(x: 0, y: 0, width: opaque.pixelsWide, height: opaque.pixelsHigh)) }
        NSGraphicsContext.restoreGraphicsState()
        guard let data = opaque.representation(using: .png, properties: [:]) else { throw SmokeError("No PNG representation") }
        try data.write(to: url)
    }

    private struct SmokeError: LocalizedError { let message: String; init(_ message: String) { self.message = message }; var errorDescription: String? { message } }
}
