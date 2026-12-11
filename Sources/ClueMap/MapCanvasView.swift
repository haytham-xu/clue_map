import AppKit
import AVKit
import SwiftUI
import ClueMapCore

@MainActor
struct CanvasActions {
    var selectCard: (UUID?) -> Void
    var selectConnection: (UUID?) -> Void
    var moveCard: (UUID, MapPoint, Bool) -> Void
    var connect: (UUID, ConnectionPort, UUID, ConnectionPort) -> Void
    var editCard: (UUID) -> Void
    var toggleDetails: (UUID) -> Void
    var deleteSelection: () -> Void
    var paste: (MapPoint) -> Void
    var dropFiles: ([URL], MapPoint, UUID?) -> Void
    var viewportChanged: (CanvasViewport) -> Void
    var visibleCenterChanged: (MapPoint) -> Void
    var newCard: (MapPoint) -> Void
    var connectFreely: (UUID, UUID) -> Void = { _, _ in }
    var editConnection: (UUID) -> Void = { _ in }
    var routeChanged: (UUID, [MapPoint], Bool) -> Void = { _, _, _ in }
    var freeRouteChanged: (UUID, [MapPoint], Bool) -> Void = { _, _, _ in }
    var resizeCard: (UUID, Double, Double?, Bool) -> Void = { _, _, _, _ in }
    var cancelCardResize: ((UUID) -> Void)? = nil
    var selectFrame: (UUID?) -> Void = { _ in }
    var moveFrame: (UUID, MapPoint, Bool) -> Void = { _, _, _ in }
    var resizeFrame: (UUID, Double, Double, Bool) -> Void = { _, _, _, _ in }
    var editFrame: (UUID) -> Void = { _ in }
    var newFrame: (MapPoint) -> Void = { _ in }
    var selectElements: ((Set<UUID>) -> Void)? = nil
    var moveElements: (([UUID: MapPoint], Bool) -> Void)? = nil
    var createLinkedCard: ((UUID, MapPoint) -> Void)? = nil
    var createLinkedCardSized: ((UUID, MapPoint, CGSize) -> Void)? = nil
    var groupSelection: (() -> Void)? = nil
    var ungroupSelection: (() -> Void)? = nil
    var changeLayer: ((CanvasLayerAction) -> Void)? = nil
    var updateTextFrame: ((UUID, String, [TextColorRange]) -> Void)? = nil
    var convertFrameToCard: ((UUID) -> Void)? = nil
    var resizeElements: (([UUID: CanvasElementGeometry], Bool) -> Void)? = nil
    var cancelElementResize: (() -> Void)? = nil
    var createLinkedFrame: ((UUID, MapPoint) -> Void)? = nil
    var inspectCard: ((UUID) -> Void)? = nil
    var copySelection: (() -> Void)? = nil
    var createResource: ((MapPoint) -> Void)? = nil
}

@MainActor
struct MapCanvasView: NSViewRepresentable {
    @ObservedObject private var localization = AppLocalization.shared
    var board: ClueBoard
    var selectedCardID: UUID?
    var selectedConnectionID: UUID?
    var actions: CanvasActions
    var cardContent: (ClueCard, Bool) -> AnyView
    var newConnectionType: ConnectionType = .anchored
    var requestedFocusCardID: UUID? = nil
    var requestedFocusRevision = 0
    var selectedFrameID: UUID? = nil
    var selectedElementIDs: Set<UUID> = []
    var editTrigger: CardEditTrigger = .singleClick
    var usesInspectorEditing = false
    var usesDirectEditing = false
    var cardPreset = CardPresetSettings()
    var detailsDisplayMode: CardDetailsDisplayMode = .perCard

    func makeNSView(context: Context) -> ClueCanvasScrollView {
        let view = ClueCanvasScrollView()
        view.apply(self)
        return view
    }

    func updateNSView(_ nsView: ClueCanvasScrollView, context: Context) { nsView.apply(self) }
}

private enum CanvasMetrics {
    static let gridSpacing: CGFloat = 32
    static let headerDragHeight: CGFloat = MapTheme.cardHeaderHeight
    static let titlelessDragHeight: CGFloat = 12
    static let handleRadius: CGFloat = 5
    static let minimumDraggedExtent: CGFloat = 0.01
    static let frameTitleHeight: CGFloat = 24
    static let linkedCardGap: CGFloat = 48
    static let dragThreshold: CGFloat = 3
    static let alignmentThreshold: CGFloat = 6
    static let accent = NSColor(red: 0.72, green: 0.31, blue: 0.29, alpha: 1)
}

/// A viewport-sized surface over an unbounded world; the historical name is kept
/// for callers, but there is no scroll-document edge or magnified backing bitmap.
@MainActor
final class ClueCanvasScrollView: NSView {
    let canvas = ClueCanvasDocumentView()
    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        canvas.wantsLayer = true
        canvas.layer?.masksToBounds = true
        addSubview(canvas)
        canvas.frame = bounds
        canvas.autoresizingMask = [.width, .height]
    }
    required init?(coder: NSCoder) { nil }
    func apply(_ configuration: MapCanvasView) { canvas.apply(configuration) }
    override func layout() {
        super.layout()
        canvas.frame = bounds
        canvas.viewportSizeChanged()
    }
    var cameraViewport: CanvasViewport { canvas.cameraViewport }
    var visibleWorldCenter: MapPoint { canvas.visibleWorldCenter }
    func worldToView(_ point: CGPoint) -> CGPoint { canvas.worldToView(point) }
    func viewToWorld(_ point: CGPoint) -> CGPoint { canvas.viewToWorld(point) }
    func setZoom(_ scale: CGFloat, anchoredAtViewPoint point: CGPoint? = nil) { canvas.setZoom(scale, anchoredAt: point) }
    func panBy(viewDelta: CGPoint) { canvas.panBy(viewDelta: viewDelta) }
    func focus(center: MapPoint) { canvas.focus(center: center) }
}

@MainActor
final class ClueCanvasDocumentView: NSView {
    var actions: CanvasActions?
    private(set) var board: ClueBoard?
    private(set) var cardBounds: [UUID: CGRect] = [:] // Stable shell/anchor world rectangles.
    private(set) var frameBounds: [UUID: CGRect] = [:]
    var nodeBounds: [UUID: CGRect] { cardBounds.merging(frameBounds) { card, _ in card } }
    private var selectedNodeID: UUID? { selectedCardID ?? selectedFrameID }
    private var nodeIDs: [UUID] { (board?.cards.map(\.id) ?? []) + (board?.frames.map(\.id) ?? []) }
    private var frameBoundaryShapes: [UUID: FrameShape] {
        Dictionary(uniqueKeysWithValues: (board?.frames ?? []).map { ($0.id, $0.shape) })
    }
    private var frameCornerRadii: [UUID: Double] {
        Dictionary(uniqueKeysWithValues: (board?.frames ?? []).map { ($0.id, $0.cornerRadius) })
    }
    private var routingNodes: [RoutingNode] {
        cardBounds.map { RoutingNode(id: $0.key, rect: $0.value) }
            + frameBounds.map { RoutingNode(id: $0.key, rect: $0.value, isObstacle: false,
                                          boundaryShape: frameBoundaryShapes[$0.key] ?? .rectangle,
                                          cornerRadius: frameCornerRadius($0.key)) }
    }
    private func frameCornerRadius(_ id: UUID) -> CGFloat {
        CGFloat(board?.frames.first(where: { $0.id == id })?.cornerRadius ?? 18)
    }
    private(set) var detailsBounds: [UUID: CGRect] = [:]
    private var detailsOrder: [UUID] = []
    private(set) var fullCardBounds: [UUID: CGRect] = [:]
    private(set) var routedLines: [UUID: [CGPoint]] = [:]
    private var renderedPaths: [UUID: ConnectionPath] = [:]
    private var routedConnections: [UUID: Connection] = [:]
    private var routedBounds: [UUID: CGRect] = [:]
    private var hosts: [UUID: ClueCardHostView] = [:]
    private var detailHosts: [UUID: ClueCardHostView] = [:]
    private var dragHandles: [UUID: CardDragHandleView] = [:]
    private var frameHosts: [UUID: CanvasFrameView] = [:]
    private let portOverlay = CanvasPortOverlayView()
    private var selectedCardID: UUID?
    private var selectedFrameID: UUID?
    private var selectedConnectionID: UUID?
    private(set) var selectedElementIDs: Set<UUID> = []
    private var editTrigger: CardEditTrigger = .singleClick
    private var usesInspectorEditing = false
    private var usesDirectEditing = false
    private var detailsDisplayMode: CardDetailsDisplayMode = .perCard
    private var renderedDetailsDisplayMode: CardDetailsDisplayMode = .perCard
    private(set) var hoveredNodeID: UUID?
    private var linkedGhostOriginID: UUID?
    private var trackingArea: NSTrackingArea?
    private struct InlineTextSession {
        let id: UUID
        let boardID: UUID
        let originalText: String
        let originalColorRanges: [TextColorRange]
        let commit: (UUID, String, [TextColorRange]) -> Void
    }
    private var inlineTextSession: InlineTextSession?
    private(set) var textFrameEditor: CanvasInlineTextEditor?
    var editingTextFrameID: UUID? { inlineTextSession?.id }
    private var inlineTextMonitor: Any?
    private var inlineTextFocusMonitor: NSObjectProtocol?
    private var selectionFocusMonitor: Any?
    private struct ElementDrag {
        let boardID: UUID
        let pointer: CGPoint
        let positions: [UUID: MapPoint]
        let cards: [CGRect]
        let stationaryCards: [CGRect]
        let clickedID: UUID
        let clickCount: Int
        let allowsEditing: Bool
        var didMove = false
    }
    private var elementDrag: ElementDrag?
    private(set) var alignmentGuides: [CanvasAlignmentGuide] = []
    private struct CardGeometrySnapshot: Equatable {
        let position: MapPoint
        let width: Double
        let height: Double?
        let automaticallySizesWidth: Bool
        init(_ card: ClueCard) {
            position = card.position; width = card.width; height = card.height
            automaticallySizesWidth = card.automaticallySizesWidth
        }
    }
    private struct SelectionResizeDrag {
        let boardID: UUID
        let pointer: CGPoint
        let bounds: CGRect
        let rectangles: [UUID: CGRect]
        let cards: [UUID: CardGeometrySnapshot]
        let frames: [UUID: CanvasElementGeometry]
        let resize: ([UUID: CanvasElementGeometry], Bool) -> Void
        let cancel: (() -> Void)?
        var didMove = false
    }
    private var selectionResizeDrag: SelectionResizeDrag?
    private struct MarqueeDrag {
        let boardID: UUID?
        let createsResource: Bool
        let origin: CGPoint
        let initialSelection: Set<UUID>
        let previousSelection: Set<UUID>
        var current: CGPoint
        var didMove = false
    }
    private var marqueeDrag: MarqueeDrag?
    private struct GhostClick {
        let boardID: UUID
        let pointer: CGPoint
        let create: () -> Void
        var didMove = false
    }
    private var ghostClick: GhostClick?
    private var ghostCreationPending = false
    private var connectionClick: (id: UUID, pointer: CGPoint, clickCount: Int, didMove: Bool)?
    private var routeTask: Task<Void, Never>?
    private var routeGeneration = 0
    private var routeSignature: RouteSignature?
    private var renderedRouteSignature: RouteSignature?
    private var newConnectionType: ConnectionType = .anchored
    private var camera = CanvasCamera()
    private var lastConfiguredViewport: CanvasViewport?
    private var lastReportedViewport: CanvasViewport?
    private var lastConfiguredFocusCardID: UUID?
    private var lastConfiguredFocusRevision = 0
    private var pendingFocusCardID: UUID?
    private var pendingLegacyViewport: CanvasViewport?
    private var viewportGeneration = 0
    private var sourceCardID: UUID?
    private var sourcePort: ConnectionPort?
    private var previewPoint: CGPoint?
    private var targetCardID: UUID?
    private var targetPort: ConnectionPort?
    private var spacePressed = false
    private var panStartPoint: CGPoint?
    private var panStartCenter: CGPoint?
    private var contextPoint = CGPoint.zero
    private var measuringHosts = false
    private struct RouteDrag {
        let token = UUID()
        let id: UUID
        let type: ConnectionType
        let index: Int
        let origin: CGPoint
        let points: [CGPoint]
        let path: ConnectionPath
        let bounds: [UUID: CGRect]
        let aPort: ConnectionPort?
        let bPort: ConnectionPort?
        let originalWaypoints: [MapPoint]
        let seedWaypoints: [MapPoint]
    }
    private var routeDrag: RouteDrag?
    private var routeDragWaypoints: [MapPoint] = []
    private var routeDragPreview: [CGPoint]?
    private var routeDragRenderedPreview: ConnectionPath?
    private var routeDragPreviewBounds: [UUID: CGRect]?
    private var routeDragPreviewFreeGuides: [MapPoint]?
    private struct FreeDragRouteRequest: Sendable {
        let token: UUID
        let connection: Connection
        let nodes: [RoutingNode]
        let bounds: [UUID: CGRect]
    }
    private struct CommittedFreePreview {
        let path: ConnectionPath
        // This snapshot expires the release bridge when the committed model changes.
        // The path may still represent an earlier safe pointer position; guides
        // always describe that visible path rather than the pending final route.
        let geometry: ConnectionGeometry
        var priorGeometry: ConnectionGeometry?
        let bounds: [UUID: CGRect]
        let guides: [MapPoint]
    }
    private var committedFreePreview: CommittedFreePreview?
    private var freeDragRouteTask: Task<Void, Never>?
    private var pendingFreeDragRoute: FreeDragRouteRequest?
    private var freeDragNeedsRouting = false
    private var freeDragRouteGeneration = 0
    enum CardResizeAxis: Equatable { case width, height, both }
    private struct CardResizeDrag {
        let id: UUID
        let axis: CardResizeAxis
        let origin: CGPoint
        let size: CGSize
        let originalWidth: Double
        let originalHeight: Double?
        let originalAutomaticallySizesWidth: Bool
        var didMove = false
    }
    private var resizeDrag: CardResizeDrag?
    private struct FrameDrag {
        let id: UUID
        let pointer: CGPoint
        let original: CGRect
        let axis: CardResizeAxis?
        var didMove = false
    }
    private var frameDrag: FrameDrag?

    private func invalidateCanvas() {
        needsDisplay = true
        portOverlay.needsDisplay = true
        for host in frameHosts.values { host.needsDisplay = true }
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
        setAccessibilityIdentifier("clue-map-canvas")
        setAccessibilityLabel(L10n.text("Clue board"))
        portOverlay.canvas = self
        portOverlay.frame = bounds
        portOverlay.autoresizingMask = [.width, .height]
        addSubview(portOverlay)
    }
    required init?(coder: NSCoder) { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.acceptsMouseMovedEvents = true
        if window == nil {
            if let monitor = selectionFocusMonitor { NSEvent.removeMonitor(monitor) }
            selectionFocusMonitor = nil
            finishEditingTextFrame(save: true)
            finishSelectionResize(save: false)
        } else if selectionFocusMonitor == nil {
            selectionFocusMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                self?.handleNativeControlMouseDown(event)
                return event
            }
        }
    }
    override func updateTrackingAreas() {
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        trackingArea = area; addTrackingArea(area)
        super.updateTrackingAreas()
    }
    override func mouseMoved(with event: NSEvent) {
        updateHover(at: viewToWorld(convert(event.locationInWindow, from: nil)))
    }
    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) {
        if hoveredNodeID != nil { hoveredNodeID = nil; invalidateCanvas() }
    }

    var cameraViewport: CanvasViewport {
        CanvasViewport(origin: MapPoint(x: camera.center.x, y: camera.center.y),
                       magnification: Double(camera.zoom), isCentered: true)
    }
    var visibleWorldCenter: MapPoint { MapPoint(x: camera.center.x, y: camera.center.y) }
    func worldToView(_ point: CGPoint) -> CGPoint { camera.worldToView(point, size: bounds.size) }
    func viewToWorld(_ point: CGPoint) -> CGPoint { camera.viewToWorld(point, size: bounds.size) }
    func portPoint(for cardID: UUID, port: ConnectionPort) -> CGPoint? {
        nodeBounds[cardID].map { ClueCardGeometry.portPoint(port, in: $0) }
    }
    func portPoint(cardID: UUID, port: ConnectionPort) -> CGPoint? { portPoint(for: cardID, port: port) }
    private func viewRect(for world: CGRect) -> CGRect {
        CGRect(origin: worldToView(world.origin), size: CGSize(width: world.width * camera.zoom, height: world.height * camera.zoom))
    }

    func apply(_ configuration: MapCanvasView) {
        let changedBoard = board?.id != configuration.board.id
        if let drag = selectionResizeDrag {
            let selected = configuration.selectedElementIDs.isEmpty
                ? Set([configuration.selectedCardID, configuration.selectedFrameID].compactMap { $0 })
                : configuration.selectedElementIDs
            let activeIDs = Set(drag.rectangles.keys)
            let available = Set(configuration.board.cards.map(\.id) + configuration.board.frames.map(\.id))
            if changedBoard || selected != activeIDs || !activeIDs.isSubset(of: available) {
                finishSelectionResize(save: false, restoreLocal: false)
            } else if !selectionGeometryMatches(configuration.board, ids: activeIDs) {
                // External Undo or an explicit geometry change wins over a
                // stale pointer gesture. Store owns its captured cancellation.
                finishSelectionResize(save: false, restoreLocal: false)
            }
        }
        if let session = inlineTextSession {
            if changedBoard { finishEditingTextFrame(save: true) }
            else if !configuration.board.frames.contains(where: {
                $0.id == session.id && ($0.shape == .text || $0.fillColor != nil)
                    && $0.text == session.originalText && $0.textColorRanges == session.originalColorRanges
            }) {
                // Deleted/replaced or externally edited annotations must not
                // be recreated or overwritten by a stale temporary field.
                finishEditingTextFrame(save: false)
            }
        }
        let priorFrameShapes = frameBoundaryShapes
        let priorFrameCornerRadii = frameCornerRadii
        contentFactory = configuration.cardContent
        actions = configuration.actions
        board = configuration.board
        detailsDisplayMode = configuration.detailsDisplayMode
        ghostCreationPending = false
        if priorFrameShapes != frameBoundaryShapes || priorFrameCornerRadii != frameCornerRadii {
            cancelFreeDragRouting(); committedFreePreview = nil
            routeDrag = nil; routeDragPreview = nil; clearRoutePreview(); routeDragWaypoints = []
        }
        if var preview = committedFreePreview {
            if let connection = board?.connections.first(where: { $0.id == preview.geometry.id }),
               ConnectionGeometry(connection) == preview.geometry {
                preview.priorGeometry = nil
                committedFreePreview = preview
            } else { committedFreePreview = nil }
        }
        if let drag = routeDrag, !configuration.board.connections.contains(where: { $0.id == drag.id && $0.type == drag.type }) {
            cancelFreeDragRouting()
            routeDrag = nil; routeDragPreview = nil; clearRoutePreview(); routeDragWaypoints = []
        }
        if let drag = frameDrag, !configuration.board.frames.contains(where: { $0.id == drag.id }) { frameDrag = nil }
        if newConnectionType != configuration.newConnectionType { cancelConnection() }
        newConnectionType = configuration.newConnectionType
        selectedCardID = configuration.selectedCardID
        selectedFrameID = configuration.selectedFrameID
        selectedConnectionID = configuration.selectedConnectionID
        selectedElementIDs = configuration.selectedElementIDs
        if selectedElementIDs.isEmpty { selectedElementIDs = Set([selectedCardID, selectedFrameID].compactMap { $0 }) }
        selectedElementIDs.formIntersection(Set(nodeIDs))
        editTrigger = configuration.editTrigger
        usesInspectorEditing = configuration.usesInspectorEditing
        usesDirectEditing = configuration.usesDirectEditing
        if changedBoard {
            connectionClick = nil
            ghostClick = nil
            linkedGhostOriginID = nil
            hoveredNodeID = nil; elementDrag = nil; marqueeDrag = nil; alignmentGuides = []
            cancelFreeDragRouting(); committedFreePreview = nil
            routeDrag = nil; routeDragPreview = nil; clearRoutePreview(); routeDragWaypoints = []; resizeDrag = nil; frameDrag = nil
            routeTask?.cancel(); routeGeneration += 1; viewportGeneration += 1
            routeSignature = nil; routedLines = [:]; renderedPaths = [:]; routedBounds = [:]; routedConnections = [:]
            renderedRouteSignature = nil
            cancelConnection()
            hosts.values.forEach { $0.removeFromSuperview() }
            detailHosts.values.forEach { $0.removeFromSuperview() }
            dragHandles.values.forEach { $0.removeFromSuperview() }
            hosts = [:]; detailHosts = [:]; dragHandles = [:]; cardBounds = [:]
            frameBounds = [:]
            detailsBounds = [:]; fullCardBounds = [:]; detailsOrder = []
            lastConfiguredViewport = nil; lastReportedViewport = nil
        }
        let viewport = configuration.board.viewport
        let isNewConfiguration = lastConfiguredViewport != viewport
        if changedBoard || (isNewConfiguration && viewport != lastReportedViewport) {
            camera.zoom = min(CanvasCamera.maximumZoom, max(CanvasCamera.minimumZoom, CGFloat(viewport.magnification)))
            if viewport.isCentered {
                camera.center = CGPoint(x: viewport.origin.x, y: viewport.origin.y)
                pendingLegacyViewport = nil
            } else {
                pendingLegacyViewport = viewport
                camera.center = CGPoint(x: viewport.origin.x, y: viewport.origin.y)
                convertLegacyViewportIfPossible()
            }
        }
        lastConfiguredViewport = viewport
        synchronizeFrameBounds()
        synchronizeHosts(configuration)
        repositionInlineTextEditor()
        if changedBoard || lastConfiguredFocusCardID != configuration.requestedFocusCardID
            || lastConfiguredFocusRevision != configuration.requestedFocusRevision {
            lastConfiguredFocusCardID = configuration.requestedFocusCardID
            lastConfiguredFocusRevision = configuration.requestedFocusRevision
            pendingFocusCardID = configuration.requestedFocusCardID
        }
        performRequestedCardFocus()
        scheduleRoutes()
        reportViewport()
        invalidateCanvas()
    }

    private func convertLegacyViewportIfPossible() {
        guard let legacy = pendingLegacyViewport, bounds.width > 1, bounds.height > 1 else { return }
        camera.center = CGPoint(x: legacy.origin.x + bounds.width / (2 * camera.zoom),
                                y: legacy.origin.y + bounds.height / (2 * camera.zoom))
        pendingLegacyViewport = nil
    }

    func viewportSizeChanged() {
        convertLegacyViewportIfPossible()
        performRequestedCardFocus()
        repositionHosts()
        repositionInlineTextEditor()
        reportViewport()
        invalidateCanvas()
    }

    private func performRequestedCardFocus() {
        guard let id = pendingFocusCardID, bounds.width > 1, bounds.height > 1 else { return }
        guard let rect = cardBounds[id] else {
            if board?.cards.contains(where: { $0.id == id }) != true { pendingFocusCardID = nil }
            return
        }
        pendingFocusCardID = nil
        focus(center: MapPoint(x: rect.midX, y: rect.midY))
    }

    private func synchronizeHosts(_ configuration: MapCanvasView) {
        let detailsDisplayChanged = renderedDetailsDisplayMode != detailsDisplayMode
        renderedDetailsDisplayMode = detailsDisplayMode
        let currentIDs = Set(configuration.board.cards.map(\.id))
        for id in Set(hosts.keys).subtracting(currentIDs) {
            hosts.removeValue(forKey: id)?.removeFromSuperview()
            detailHosts.removeValue(forKey: id)?.removeFromSuperview()
            dragHandles.removeValue(forKey: id)?.removeFromSuperview()
            cardBounds.removeValue(forKey: id)
            detailsBounds.removeValue(forKey: id)
            fullCardBounds.removeValue(forKey: id)
        }
        measuringHosts = true
        for card in configuration.board.cards {
            let displayCard = ClueCardGeometry.displayCard(card)
            var visual = displayCard
            visual.position = MapPoint()
            visual.references = ""
            visual.isNote = false
            let host: ClueCardHostView
            let measurementNeeded: Bool
            if let existing = hosts[card.id] {
                host = existing
                measurementNeeded = host.visualCard != visual || detailsDisplayChanged || abs(host.renderScale - camera.zoom) > 0.0001
                if measurementNeeded {
                    host.visualCard = visual; host.renderScale = camera.zoom
                    // Selection decoration lives outside this hosting tree, so
                    // pressing a button does not replace it during mouse tracking.
                    host.rootView = hostedContent(configuration, card: displayCard, section: .shell)
                    host.needsLayout = true
                }
            } else {
                measurementNeeded = true
                host = ClueCardHostView(card: visual, renderScale: camera.zoom, section: .shell,
                    rootView: hostedContent(configuration, card: displayCard, section: .shell))
                host.canvas = self; hosts[card.id] = host; addSubview(host)
                let handle = CardDragHandleView(cardID: card.id)
                handle.canvas = self; dragHandles[card.id] = handle; addSubview(handle)
            }
            let includesDisclosure = detailsDisplayMode != .none
            let fixedHeight = ClueCardGeometry.fixedShellHeight(displayCard, includesDetailsDisclosure: includesDisclosure)
            let priorHeight = fixedHeight ?? max(ClueCardGeometry.minimumHeight(displayCard, includesDetailsDisclosure: includesDisclosure),
                CGFloat(card.height ?? 0), cardBounds[card.id]?.height ?? 200)
            var world = CGRect(x: card.position.x, y: card.position.y, width: displayCard.width, height: priorHeight)
            host.frame = viewRect(for: world)
            if measurementNeeded {
                host.layoutSubtreeIfNeeded()
                let proposed = host.fittingSize.height / camera.zoom
                if let fixedHeight { world.size.height = fixedHeight }
                else if proposed.isFinite && proposed > 1 {
                    world.size.height = max(ClueCardGeometry.minimumHeight(displayCard, includesDetailsDisclosure: includesDisclosure),
                        CGFloat(card.height ?? 0), (proposed * 2).rounded(.up) / 2)
                }
                host.frame = viewRect(for: world)
            }
            cardBounds[card.id] = world
            synchronizeDetailsHost(configuration, card: displayCard, visual: visual, shell: world,
                                   detailsDisplayChanged: detailsDisplayChanged)
            fullCardBounds[card.id] = detailsBounds[card.id].map { world.union($0) } ?? world
            updateDragHandle(cardID: card.id)
        }
        reorderElementHosts()
        measuringHosts = false
    }

    private func synchronizeDetailsHost(_ configuration: MapCanvasView, card: ClueCard, visual: ClueCard, shell: CGRect,
                                        detailsDisplayChanged: Bool) {
        let showDetails: Bool
        switch detailsDisplayMode {
        case .perCard: showDetails = ClueCardGeometry.showsDetailsPanel(card)
        case .none: showDetails = false
        }
        guard showDetails else {
            detailHosts.removeValue(forKey: card.id)?.removeFromSuperview()
            detailsBounds.removeValue(forKey: card.id)
            return
        }
        let host: ClueCardHostView
        let measurementNeeded: Bool
        if let existing = detailHosts[card.id] {
            host = existing
            measurementNeeded = host.visualCard != visual || detailsDisplayChanged || abs(host.renderScale - camera.zoom) > 0.0001
            if measurementNeeded {
                host.visualCard = visual; host.renderScale = camera.zoom
                host.rootView = hostedContent(configuration, card: card, section: .details)
                host.needsLayout = true
            }
        } else {
            measurementNeeded = true
            host = ClueCardHostView(card: visual, renderScale: camera.zoom, section: .details,
                rootView: hostedContent(configuration, card: card, section: .details))
            host.canvas = self; detailHosts[card.id] = host; addSubview(host)
        }
        var world = ClueCardGeometry.detailsRect(below: shell, height: detailsBounds[card.id]?.height ?? 70)
        host.frame = viewRect(for: world)
        if measurementNeeded {
            host.layoutSubtreeIfNeeded()
            let proposed = host.fittingSize.height / camera.zoom
            if proposed.isFinite && proposed > 1 { world.size.height = max(30, (proposed * 2).rounded(.up) / 2) }
            host.frame = viewRect(for: world)
        }
        detailsBounds[card.id] = world
    }

    private func hostedContent(_ configuration: MapCanvasView, card: ClueCard, section: ClueMapCardSection) -> AnyView {
        AnyView(configuration.cardContent(card, false)
            .environment(\.clueMapRenderScale, camera.zoom)
            .environment(\.clueMapCardSection, section)
            .frame(width: CGFloat(card.width) * camera.zoom)
            .fixedSize(horizontal: false, vertical: true))
    }

    private func repositionHosts() {
        for (id, world) in cardBounds {
            hosts[id]?.frame = viewRect(for: world)
            if let details = detailsBounds[id] { detailHosts[id]?.frame = viewRect(for: details) }
            updateDragHandle(cardID: id)
        }
        repositionInlineTextEditor()
    }

    private func updateDragHandle(cardID: UUID) {
        guard let world = cardBounds[cardID], let handle = dragHandles[cardID], let card = hosts[cardID]?.visualCard else { return }
        let rect = viewRect(for: world)
        let hasTitle = ClueCardGeometry.hasHeader(card)
        let dragHeight = hasTitle ? CanvasMetrics.headerDragHeight : CanvasMetrics.titlelessDragHeight
        handle.frame = CGRect(x: rect.minX, y: rect.minY,
                             width: rect.width,
                             height: min(rect.height, dragHeight * camera.zoom))
    }

    func hostSizeChanged(cardID: UUID, section: ClueMapCardSection) {
        let isDetails = section == .details
        guard !measuringHosts, let host = isDetails ? detailHosts[cardID] : hosts[cardID],
              var world = isDetails ? detailsBounds[cardID] : cardBounds[cardID] else { return }
        let measured = host.fittingSize.height / camera.zoom
        guard measured.isFinite, measured > 1 else { return }
        let height: CGFloat
        if !isDetails, let fixedHeight = ClueCardGeometry.fixedShellHeight(host.visualCard) { height = fixedHeight }
        else {
            height = max(isDetails ? 30 : ClueCardGeometry.minimumShellHeight,
                         isDetails ? 0 : CGFloat(host.visualCard.height ?? 0), (measured * 2).rounded(.up) / 2)
        }
        guard abs(height - world.height) > 0.25 else { return }
        measuringHosts = true
        world.size.height = height
        if isDetails { detailsBounds[cardID] = world } else {
            cardBounds[cardID] = world
            if let details = detailsBounds[cardID] {
                let movedDetails = ClueCardGeometry.detailsRect(below: world, height: details.height)
                detailsBounds[cardID] = movedDetails
                detailHosts[cardID]?.frame = viewRect(for: movedDetails)
            }
        }
        if let shell = cardBounds[cardID] {
            fullCardBounds[cardID] = detailsBounds[cardID].map { shell.union($0) } ?? shell
        }
        host.frame = viewRect(for: world); updateDragHandle(cardID: cardID)
        measuringHosts = false
        scheduleRoutes(); invalidateCanvas()
    }

    func setZoom(_ value: CGFloat, anchoredAt point: CGPoint? = nil) {
        let old = camera
        camera.setZoom(value, anchor: point, size: bounds.size)
        guard camera != old else { return }
        if let board, let actions {
            var liveBoard = board
            for index in liveBoard.cards.indices {
                if let world = cardBounds[liveBoard.cards[index].id] {
                    liveBoard.cards[index].position = MapPoint(x: world.minX, y: world.minY)
                }
            }
            synchronizeHosts(MapCanvasView(board: liveBoard, selectedCardID: selectedCardID,
                selectedConnectionID: selectedConnectionID, actions: actions, cardContent: contentFactory))
        }
        repositionInlineTextEditor()
        scheduleRoutes(); reportViewport(); invalidateCanvas()
    }

    private var contentFactory: (ClueCard, Bool) -> AnyView = { _, _ in AnyView(EmptyView()) }

    private func synchronizeFrameBounds() {
        frameBounds = Dictionary(uniqueKeysWithValues: (board?.frames ?? []).compactMap { frame in
            guard frame.position.x.isFinite, frame.position.y.isFinite, frame.width.isFinite, frame.height.isFinite,
                  frame.width > 0, frame.height > 0 else { return nil }
            return (frame.id, CGRect(x: frame.position.x, y: frame.position.y, width: frame.width, height: frame.height))
        })
        let currentIDs = Set(frameBounds.keys)
        for id in Set(frameHosts.keys).subtracting(currentIDs) { frameHosts.removeValue(forKey: id)?.removeFromSuperview() }
        for id in currentIDs where frameHosts[id] == nil {
            let host = CanvasFrameView(frameID: id)
            host.canvas = self; host.frame = bounds; host.autoresizingMask = [.width, .height]
            frameHosts[id] = host; addSubview(host)
        }
        reorderElementHosts()
    }

    private func reorderElementHosts() {
        detailsOrder.removeAll { detailHosts[$0] == nil }
        for card in board?.cards ?? [] where detailHosts[card.id] != nil && !detailsOrder.contains(card.id) {
            detailsOrder.append(card.id)
        }
        var order: [NSView] = []
        for id in board?.orderedElementIDs ?? nodeIDs {
            if let frame = frameHosts[id] { order.append(frame) }
            if let host = hosts[id] { order.append(host) }
            if let handle = dragHandles[id] { order.append(handle) }
        }
        order.append(portOverlay)
        order.append(contentsOf: detailsOrder.compactMap { detailHosts[$0] })
        guard !subviews.elementsEqual(order, by: { $0 === $1 }) else { return }
        for host in order { addSubview(host, positioned: .above, relativeTo: nil) }
    }

    func frameTitleBounds(for id: UUID) -> CGRect? {
        guard let frame = board?.frames.first(where: { $0.id == id }), let rectangle = frameBounds[id],
              frame.shape != .text,
              !usesDirectEditing || frame.fillColor == nil,
              !frame.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let titleFont = TextStyleResolver.nativeFont(frame.titleTextStyle, size: 12, weight: .medium)
        let textWidth = (frame.title as NSString).size(withAttributes: [.font: titleFont]).width
        let isTop: Bool
        switch frame.titlePosition {
        case .topLeft, .topCenter, .topRight: isTop = true
        case .bottomLeft, .bottomCenter, .bottomRight: isTop = false
        }
        var left = rectangle.minX, right = rectangle.maxX
        var height = max(CanvasMetrics.frameTitleHeight, ceil(titleFont.ascender - titleFont.descender + titleFont.leading) + 6)
        let y: CGFloat
        if frame.titlePlacement == .outside {
            y = isTop ? rectangle.minY - height : rectangle.maxY
        } else {
            let padding = min(8, rectangle.width / 4, rectangle.height / 4)
            let curved = frame.shape == .ellipse || frame.shape == .diamond
            let verticalInset = curved ? max(padding, rectangle.height * 0.18) : padding
            height = min(height, max(0, rectangle.height - verticalInset * 2))
            y = isTop ? rectangle.minY + verticalInset : rectangle.maxY - verticalInset - height
            let nearestEdgeY = isTop ? y : y + height
            let relativeY = min(1, abs((nearestEdgeY - rectangle.midY) / (rectangle.height / 2)))
            let halfWidth: CGFloat
            switch frame.shape {
            case .ellipse: halfWidth = rectangle.width / 2 * sqrt(max(0, 1 - relativeY * relativeY))
            case .diamond: halfWidth = rectangle.width / 2 * (1 - relativeY)
            default: halfWidth = rectangle.width / 2
            }
            left = rectangle.midX - halfWidth + padding; right = rectangle.midX + halfWidth - padding
        }
        let width = min(max(0, right - left), textWidth + 16)
        guard width > 0, height > 0 else { return nil }
        let x: CGFloat
        switch frame.titlePosition {
        case .topLeft, .bottomLeft: x = left
        case .topCenter, .bottomCenter: x = (left + right - width) / 2
        case .topRight, .bottomRight: x = right - width
        }
        return CGRect(x: x, y: y, width: width, height: height)
    }

    private func frame(at point: CGPoint) -> UUID? {
        guard let id = node(at: point), frameBounds[id] != nil else { return nil }
        return id
    }

    private func node(at point: CGPoint) -> UUID? {
        if let id = detailsNode(at: point) { return id }
        for id in (board?.orderedElementIDs ?? nodeIDs).reversed() {
            if cardBounds[id]?.contains(point) == true { return id }
            if frameContains(id, point: point) { return id }
        }
        return nil
    }

    private func detailsNode(at point: CGPoint) -> UUID? {
        detailsOrder.reversed().first { detailsBounds[$0]?.contains(point) == true }
    }

    /// Includes a control on the exact outer edge while respecting every layer
    /// above its owner; rectangle max edges need not count as interior hits.
    private func resizePointIsExposed(_ point: CGPoint, owner id: UUID) -> Bool {
        guard detailsNode(at: point) == nil else { return false }
        for candidate in (board?.orderedElementIDs ?? nodeIDs).reversed() {
            if candidate == id { return true }
            if cardBounds[candidate]?.contains(point) == true || detailsBounds[candidate]?.contains(point) == true
                || frameContains(candidate, point: point) { return false }
        }
        return false
    }

    private func frameContains(_ id: UUID, point: CGPoint) -> Bool {
        guard let frame = board?.frames.first(where: { $0.id == id }), let rectangle = frameBounds[id] else { return false }
        if frameTitleBounds(for: id)?.contains(point) == true { return true }
        if frame.shape == .text { return rectangle.contains(point) }
        let path = framePath(frame, rectangle: rectangle, renderScale: 1)
        if frame.fillColor != nil, frame.fillOpacity > 0, path.contains(point) { return true }
        let stroke = cgPath(path).copy(strokingWithWidth: max(14 / camera.zoom, CGFloat(frame.appearance.width)),
                                      lineCap: .round, lineJoin: .round, miterLimit: 10)
        return stroke.contains(point)
    }

    private func selectFrame(_ id: UUID) { selectNode(id) }

    private func selectNode(_ id: UUID, extending: Bool = false) {
        let peers = board?.expandedSelection([id]) ?? [id]
        var selection = extending ? selectedElementIDs : []
        if extending, peers.isSubset(of: selection) { selection.subtract(peers) }
        else { selection.formUnion(peers) }
        setSelection(selection, primary: selection.contains(id) ? id : nil)
    }

    private func setSelection(_ ids: Set<UUID>, primary: UUID? = nil) {
        selectedElementIDs = board?.expandedSelection(ids) ?? ids
        let ordered = board?.orderedElementIDs ?? nodeIDs
        let first = primary ?? ordered.last(where: { selectedElementIDs.contains($0) })
        selectedCardID = first.flatMap { cardBounds[$0] != nil ? $0 : nil }
        selectedFrameID = first.flatMap { frameBounds[$0] != nil ? $0 : nil }
        selectedConnectionID = nil
        if let selectElements = actions?.selectElements { selectElements(selectedElementIDs) }
        else {
            actions?.selectCard(selectedCardID); actions?.selectFrame(selectedFrameID); actions?.selectConnection(nil)
        }
        invalidateCanvas()
    }

    func selectionContains(_ point: CGPoint) -> Bool {
        if selectedElementIDs.count > 1 {
            let rectangles = selectedElementIDs.compactMap { id -> CGRect? in
                guard var rectangle = nodeBounds[id] else { return nil }
                if let details = detailsBounds[id] { rectangle = rectangle.union(details) }
                if let title = frameTitleBounds(for: id) { rectangle = rectangle.union(title) }
                return rectangle
            }
            if let first = rectangles.first, rectangles.dropFirst().reduce(first, { $0.union($1) }).contains(point) { return true }
        } else if let id = selectedElementIDs.first {
            if cardBounds[id]?.contains(point) == true || detailsBounds[id]?.contains(point) == true { return true }
            if let frame = board?.frames.first(where: { $0.id == id }), let rectangle = frameBounds[id] {
                if frameContains(id, point: point) || framePath(frame, rectangle: rectangle, renderScale: 1).contains(point) { return true }
            }
        }
        return selectedConnectionID.map { connection(at: point) == $0 } ?? false
    }

    private func finishSelectionFocus() {
        finishEditingTextFrame(save: true)
        hoveredNodeID = nil
        linkedGhostOriginID = nil
        cancelConnection()
        setSelection([])
    }

    /// Native Card controls can receive the click without canvas mouseDown.
    /// Complete the previous target before dispatching to another Card's control.
    func handleNativeControlMouseDown(_ event: NSEvent) {
        guard let window, event.window === window, !spacePressed, sourceCardID == nil,
              selectionResizeDrag == nil, elementDrag == nil, frameDrag == nil, resizeDrag == nil, routeDrag == nil,
              !selectedElementIDs.isEmpty || selectedConnectionID != nil else { return }
        let local = convert(event.locationInWindow, from: nil)
        guard bounds.contains(local) else { return }
        let point = viewToWorld(local)
        guard !selectionResizeHandle(at: point), resizeHandle(at: point) == nil,
              frameResizeHandle(at: point) == nil, routeHandle(at: point) == nil, port(at: point) == nil else { return }
        if linkedGhost(at: point) != nil { return }
        if let id = node(at: point), selectedElementIDs.contains(id) { return }
        if node(at: point) == nil, selectionContains(point) { return }
        var target = hitTest(convert(local, to: superview))
        while let view = target, view !== self {
            if view is NSControl || view is NSTextView || view is AVPlayerView { finishSelectionFocus(); return }
            target = view.superview
        }
    }

    func linkedCardGhostRect(for id: UUID) -> CGRect? {
        linkedCardGhostRects(for: id).first { $0.side == .right }?.rectangle
    }

    func linkedCardGhostRects(for id: UUID) -> [FrameGhost] {
        guard let shell = cardBounds[id] else { return [] }
        let occupied = nodeBounds.filter { $0.key != id }.map(\.value) + Array(detailsBounds.values)
        return FrameGhostGeometry.candidates(around: shell, occupied: occupied, gap: CanvasMetrics.linkedCardGap,
            ghostSize: shell.size)
    }

    func linkedFrameGhostRects(for id: UUID) -> [FrameGhost] {
        guard let frame = board?.frames.first(where: { $0.id == id }),
              frame.shape != .text, frame.fillColor != nil, frame.fillOpacity > 0,
              let shell = frameBounds[id] else { return [] }
        let occupied = nodeBounds.filter { $0.key != id }.map(\.value) + Array(detailsBounds.values)
        return FrameGhostGeometry.candidates(around: shell, occupied: occupied, gap: CanvasMetrics.linkedCardGap)
    }

    private func linkedGhostRects(for id: UUID) -> [FrameGhost] {
        if cardBounds[id] != nil, actions?.createLinkedCard != nil || actions?.createLinkedCardSized != nil {
            return linkedCardGhostRects(for: id)
        }
        return actions?.createLinkedFrame != nil ? linkedFrameGhostRects(for: id) : []
    }

    private func linkedGhost(at point: CGPoint) -> (id: UUID, rectangle: CGRect)? {
        guard sourceCardID == nil, let id = hoveredNodeID, node(at: point) == nil else { return nil }
        for ghost in linkedGhostRects(for: id) {
            if ghost.rectangle.contains(point) { return (id, ghost.rectangle) }
        }
        return nil
    }

    private func updateHover(at point: CGPoint) {
        guard inlineTextSession == nil, selectionResizeDrag == nil, sourceCardID == nil, elementDrag == nil, marqueeDrag == nil, frameDrag == nil,
              resizeDrag == nil, routeDrag == nil, panStartPoint == nil else { return }
        let prior = hoveredNodeID
        if let id = linkedGhostOriginID, let shell = nodeBounds[id],
           linkedGhostRects(for: id).contains(where: {
               shell.union($0.rectangle).insetBy(dx: -12 / camera.zoom, dy: -12 / camera.zoom).contains(point)
           }), node(at: point).map({ node in
               node == id || board?.connections.contains(where: { $0.a == id && $0.b == node }) == true
           }) ?? true {
            hoveredNodeID = id
        }
        else if let id = node(at: point) { linkedGhostOriginID = nil; hoveredNodeID = id }
        else if let id = hoveredNodeID, let shell = nodeBounds[id],
                linkedGhostRects(for: id).contains(where: {
                    shell.union($0.rectangle).insetBy(dx: -12 / camera.zoom, dy: -12 / camera.zoom).contains(point)
                }) {
            // Keep the origin alive while crossing the short bridge into its ghost.
        } else { linkedGhostOriginID = nil; hoveredNodeID = nil }
        if prior != hoveredNodeID { invalidateCanvas() }
    }

    private func beginElementDrag(_ id: UUID, event: NSEvent, allowsEditing: Bool = true) {
        guard let boardID = board?.id else { return }
        alignmentGuides = []
        linkedGhostOriginID = nil
        let extending = event.modifierFlags.contains(.shift)
        if extending || !selectedElementIDs.contains(id) { selectNode(id, extending: extending) }
        guard selectedElementIDs.contains(id) else { elementDrag = nil; return }
        let positions = Dictionary(uniqueKeysWithValues: selectedElementIDs.compactMap { id in
            nodeBounds[id].map { (id, MapPoint(x: $0.minX, y: $0.minY)) }
        })
        let order = board?.cards.map(\.id) ?? []
        elementDrag = ElementDrag(boardID: boardID, pointer: viewToWorld(convert(event.locationInWindow, from: nil)), positions: positions,
                                  cards: order.filter { positions[$0] != nil }.compactMap { cardBounds[$0] },
                                  stationaryCards: order.filter { positions[$0] == nil }.compactMap { cardBounds[$0] },
                                  clickedID: id, clickCount: event.clickCount, allowsEditing: allowsEditing && !extending)
    }

    func beginEditingTextFrame(_ id: UUID) {
        guard let board, let frame = board.frames.first(where: { $0.id == id && ($0.shape == .text || $0.fillColor != nil) }),
              let commit = actions?.updateTextFrame else { return }
        if inlineTextSession?.id == id { textFrameEditor?.focusAndSelectAll(); return }
        finishEditingTextFrame(save: true)
        cancelConnection(); hoveredNodeID = nil
        inlineTextSession = InlineTextSession(id: id, boardID: board.id, originalText: frame.text,
            originalColorRanges: frame.textColorRanges, commit: commit)
        let editor = CanvasInlineTextEditor(text: frame.text, colorRanges: frame.textColorRanges,
            textStyle: frame.textStyle, identifier: "clue-map-text-frame-editor-" + id.uuidString) { [weak self] save in
            self?.finishEditingTextFrame(save: save)
        }
        textFrameEditor = editor; addSubview(editor)
        repositionInlineTextEditor()
        installInlineTextMonitoring()
        editor.focusAndSelectAll(); invalidateCanvas()
    }

    func finishEditingTextFrame(save: Bool) {
        guard let session = inlineTextSession, let editor = textFrameEditor else { return }
        let text = editor.textView.string
        let colorRanges = editor.colorRanges
        // Clear the session before resigning focus/removing the view, since
        // native textDidEndEditing may synchronously call back again.
        inlineTextSession = nil; textFrameEditor = nil; editor.invalidate()
        if let monitor = inlineTextMonitor { NSEvent.removeMonitor(monitor) }
        inlineTextMonitor = nil
        if let monitor = inlineTextFocusMonitor { NotificationCenter.default.removeObserver(monitor) }
        inlineTextFocusMonitor = nil
        if window?.firstResponder === editor.textView { window?.makeFirstResponder(self) }
        editor.removeFromSuperview()
        if save, text != session.originalText || colorRanges != session.originalColorRanges {
            if board?.id == session.boardID, let index = board?.frames.firstIndex(where: { $0.id == session.id }) {
                board?.frames[index].text = text
                board?.frames[index].textColorRanges = colorRanges
            }
            // The captured callback retains the original Board destination even
            // when a mode/Board switch is what finishes editing.
            session.commit(session.id, text, colorRanges)
        }
        invalidateCanvas()
    }

    private func repositionInlineTextEditor() {
        guard let session = inlineTextSession, let editor = textFrameEditor, let rectangle = frameBounds[session.id] else { return }
        let editorFrame = viewRect(for: rectangle)
        if editor.frame != editorFrame { editor.frame = editorFrame }
        if let frame = board?.frames.first(where: { $0.id == session.id }) {
            editor.configure(scale: camera.zoom, textStyle: frame.textStyle,
                horizontal: frame.textHorizontalAlignment, vertical: frame.textVerticalAlignment)
        }
        if subviews.last !== editor { addSubview(editor, positioned: .above, relativeTo: nil) }
    }

    private func installInlineTextMonitoring() {
        inlineTextMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
            guard let self, let editor = self.textFrameEditor else { return event }
            if event.window === editor.window {
                if editor.bounds.contains(editor.convert(event.locationInWindow, from: nil)) { return event }
            } else {
                guard let window = event.window, CardPopupPresenter.Coordinator.isOutsideDocumentWindow(window) else { return event }
            }
            self.finishEditingTextFrame(save: true)
            return event
        }
        if let window {
            inlineTextFocusMonitor = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification,
                object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard self?.textFrameEditor?.textView.hasMarkedText() != true else { return }
                        self?.finishEditingTextFrame(save: true)
                    }
                }
        }
    }

    private func updateElementDrag(_ event: NSEvent) {
        guard var drag = elementDrag, board?.id == drag.boardID else { return }
        let point = viewToWorld(convert(event.locationInWindow, from: nil))
        let delta = CGPoint(x: point.x - drag.pointer.x, y: point.y - drag.pointer.y)
        guard drag.didMove || hypot(delta.x, delta.y) * camera.zoom > CanvasMetrics.dragThreshold else { return }
        drag.didMove = true; elementDrag = drag; hoveredNodeID = nil
        NSCursor.closedHand.set()
        let alignment = CanvasAlignment.snap(moving: drag.cards, stationary: drag.stationaryCards,
            delta: delta, threshold: event.modifierFlags.contains(.option) ? -1 : CanvasMetrics.alignmentThreshold / camera.zoom)
        alignmentGuides = alignment.guides
        let positions = drag.positions.mapValues { MapPoint(x: $0.x + alignment.delta.x, y: $0.y + alignment.delta.y) }
        moveHostedElements(positions, final: false)
    }

    private func finishElementDrag(_ event: NSEvent) {
        guard let drag = elementDrag else { return }
        elementDrag = nil
        alignmentGuides = []
        guard board?.id == drag.boardID else { invalidateCanvas(); return }
        if drag.didMove {
            let positions = Dictionary(uniqueKeysWithValues: drag.positions.keys.compactMap { id in
                nodeBounds[id].map { (id, MapPoint(x: $0.minX, y: $0.minY)) }
            })
            moveHostedElements(positions, final: true)
        } else if drag.allowsEditing {
            if usesDirectEditing {
                if drag.clickCount >= 2, selectedElementIDs.count == 1 {
                    if cardBounds[drag.clickedID] != nil { actions?.editCard(drag.clickedID) }
                    else if let frame = board?.frames.first(where: { $0.id == drag.clickedID }) {
                        if frame.shape == .text || frame.fillColor != nil { beginEditingTextFrame(frame.id) }
                        else { actions?.editFrame(frame.id) }
                    }
                }
                NSCursor.arrow.set(); invalidateCanvas()
                return
            }
            if let frame = board?.frames.first(where: { $0.id == drag.clickedID }), frame.shape != .text {
                if selectedElementIDs.count == 1 || board?.expandedSelection([frame.id]) == selectedElementIDs {
                    if !usesInspectorEditing || editTrigger.opensInspector(clickCount: drag.clickCount) {
                        actions?.editFrame(frame.id)
                    }
                }
            } else if selectedElementIDs.count == 1 || drag.clickCount >= 2 {
                let shouldEdit = editTrigger.opensInspector(clickCount: drag.clickCount)
                if shouldEdit, cardBounds[drag.clickedID] != nil { actions?.editCard(drag.clickedID) }
                else if shouldEdit, selectedElementIDs.count == 1,
                        board?.frames.first(where: { $0.id == drag.clickedID })?.shape == .text {
                    if usesInspectorEditing { actions?.editFrame(drag.clickedID) }
                    else { beginEditingTextFrame(drag.clickedID) }
                }
            }
        }
        NSCursor.arrow.set(); invalidateCanvas()
    }

    private func moveHostedElements(_ positions: [UUID: MapPoint], final: Bool) {
        for (id, point) in positions {
            guard point.x.isFinite, point.y.isFinite else { continue }
            if var shell = cardBounds[id] {
                let delta = CGPoint(x: point.x - shell.minX, y: point.y - shell.minY)
                shell.origin = CGPoint(x: point.x, y: point.y); cardBounds[id] = shell
                hosts[id]?.frame = viewRect(for: shell)
                if var details = detailsBounds[id] {
                    details.origin.x += delta.x; details.origin.y += delta.y
                    detailsBounds[id] = details; detailHosts[id]?.frame = viewRect(for: details)
                }
                fullCardBounds[id] = detailsBounds[id].map { shell.union($0) } ?? shell
                updateDragHandle(cardID: id)
                if let index = board?.cards.firstIndex(where: { $0.id == id }) { board?.cards[index].position = point }
            } else if let index = board?.frames.firstIndex(where: { $0.id == id }) { board?.frames[index].position = point }
        }
        synchronizeFrameBounds(); scheduleRoutes(); invalidateCanvas()
        if let moveElements = actions?.moveElements { moveElements(positions, final) }
        else {
            for (id, point) in positions {
                if cardBounds[id] != nil { actions?.moveCard(id, point, final) }
                else { actions?.moveFrame(id, point, final) }
            }
        }
    }

    func frameResizeHandles(for id: UUID) -> [(axis: CardResizeAxis, point: CGPoint)] {
        guard selectedFrameID == id, let rectangle = frameBounds[id] else { return [] }
        return [(.width, CGPoint(x: rectangle.maxX, y: rectangle.minY + rectangle.height * 0.75)),
                (.height, CGPoint(x: rectangle.minX + rectangle.width * 0.75, y: rectangle.maxY)),
                (.both, CGPoint(x: rectangle.maxX, y: rectangle.maxY))]
    }

    private func frameResizeHandle(at point: CGPoint) -> (id: UUID, axis: CardResizeAxis)? {
        guard selectedElementIDs.count <= 1, let id = selectedFrameID,
              let handle = frameResizeHandles(for: id).min(by: {
                  hypot($0.point.x - point.x, $0.point.y - point.y) < hypot($1.point.x - point.x, $1.point.y - point.y)
              }), resizePointIsExposed(handle.point, owner: id), resizePointIsExposed(point, owner: id),
              hypot(handle.point.x - point.x, handle.point.y - point.y) <= 8 / camera.zoom else { return nil }
        return (id, handle.axis)
    }

    func moveHostedFrame(_ id: UUID, to point: CGPoint, final: Bool) {
        guard point.x.isFinite, point.y.isFinite, let index = board?.frames.firstIndex(where: { $0.id == id }) else { return }
        board?.frames[index].position = MapPoint(x: point.x, y: point.y)
        synchronizeFrameBounds(); scheduleRoutes(); invalidateCanvas()
        actions?.moveFrame(id, MapPoint(x: point.x, y: point.y), final)
    }

    func resizeHostedFrame(_ id: UUID, width: CGFloat, height: CGFloat, final: Bool) {
        guard width.isFinite, height.isFinite, let index = board?.frames.firstIndex(where: { $0.id == id }) else { return }
        let width = max(CanvasMetrics.minimumDraggedExtent, width), height = max(CanvasMetrics.minimumDraggedExtent, height)
        board?.frames[index].width = Double(width); board?.frames[index].height = Double(height)
        synchronizeFrameBounds(); scheduleRoutes(); invalidateCanvas()
        actions?.resizeFrame(id, Double(width), Double(height), final)
    }

    fileprivate func drawFrame(_ id: UUID) {
        guard let frame = board?.frames.first(where: { $0.id == id }), let rectangle = frameBounds[id] else { return }
        if frame.shape != .text {
            let path = framePath(frame, rectangle: viewRect(for: rectangle))
            path.lineJoinStyle = .miter; path.lineCapStyle = .round
            if let fill = frame.fillColor {
                fill.nativeColor.withAlphaComponent(frame.fillOpacity).setFill(); path.fill()
            }
            if selectedElementIDs.count == 1, selectedElementIDs.contains(frame.id) {
                path.lineWidth = CGFloat(frame.appearance.width) * camera.zoom + 5
                CanvasMetrics.accent.withAlphaComponent(0.10).setStroke(); path.stroke()
            }
            path.lineWidth = CGFloat(frame.appearance.width) * camera.zoom
            let dash = frame.appearance.dashLengths.map { CGFloat($0) * camera.zoom }
            path.setLineDash(dash, count: dash.count, phase: 0)
            frame.appearance.color.nativeColor.withAlphaComponent(frame.appearance.opacity).setStroke(); path.stroke()
        }
        if let title = frameTitleBounds(for: frame.id) {
            let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingTail
            switch frame.titlePosition {
            case .topLeft, .bottomLeft: paragraph.alignment = .left
            case .topCenter, .bottomCenter: paragraph.alignment = .center
            case .topRight, .bottomRight: paragraph.alignment = .right
            }
            (frame.title as NSString).draw(in: viewRect(for: title).insetBy(dx: 3 * camera.zoom, dy: 3 * camera.zoom),
                withAttributes: [.font: TextStyleResolver.nativeFont(frame.titleTextStyle, size: 12, weight: .medium, scale: camera.zoom),
                                 .foregroundColor: frame.titleTextStyle?.color.map {
                                    NSColor(srgbRed: $0.red, green: $0.green, blue: $0.blue, alpha: 1)
                                 } ?? NSColor.secondaryLabelColor, .paragraphStyle: paragraph])
        }
        if !frame.text.isEmpty, inlineTextSession?.id != frame.id {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = FrameTextLayout.paragraphAlignment(frame.textHorizontalAlignment)
            paragraph.lineBreakMode = .byWordWrapping
            let font = TextStyleResolver.nativeFont(frame.textStyle, size: 16, scale: camera.zoom)
            let target = viewRect(for: rectangle).insetBy(dx: 16 * camera.zoom, dy: 12 * camera.zoom)
            guard target.width > 1, target.height > 1 else { return }
            let foreground = frame.textStyle?.color.map {
                NSColor(srgbRed: $0.red, green: $0.green, blue: $0.blue, alpha: 1)
            } ?? NSColor.labelColor
            let attributed = NSMutableAttributedString(string: frame.text,
                attributes: [.font: font, .foregroundColor: foreground, .paragraphStyle: paragraph])
            let textLength = attributed.length
            for range in frame.textColorRanges where range.fits(utf16Length: textLength) {
                attributed.addAttribute(.foregroundColor,
                    value: NSColor(srgbRed: range.color.red, green: range.color.green, blue: range.color.blue, alpha: 1),
                    range: NSRange(location: range.location, length: range.length))
            }
            let textStorage = NSTextStorage(attributedString: attributed)
            let layoutManager = NSLayoutManager()
            let textContainer = NSTextContainer(size: CGSize(width: max(1, target.width), height: .greatestFiniteMagnitude))
            textContainer.lineFragmentPadding = 0
            layoutManager.addTextContainer(textContainer)
            textStorage.addLayoutManager(layoutManager)
            layoutManager.ensureLayout(for: textContainer)
            let measured = max(layoutManager.usedRect(for: textContainer).maxY, layoutManager.extraLineFragmentRect.maxY)
            let inset = FrameTextLayout.verticalInset(frame.textVerticalAlignment,
                availableHeight: target.height, textHeight: measured, minimum: 0)
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: target).addClip()
            layoutManager.drawGlyphs(forGlyphRange: NSRange(location: 0, length: layoutManager.numberOfGlyphs),
                at: CGPoint(x: target.minX, y: target.minY + inset))
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    private func framePath(_ frame: ClueFrame, rectangle: CGRect, renderScale: CGFloat? = nil) -> NSBezierPath {
        let scale = renderScale ?? camera.zoom
        switch frame.shape {
        case .rectangle, .text: return NSBezierPath(rect: rectangle)
        case .roundedRectangle:
            let radius = min(CGFloat(frame.cornerRadius) * scale, min(rectangle.width, rectangle.height) / 2)
            return NSBezierPath(roundedRect: rectangle, xRadius: radius, yRadius: radius)
        case .ellipse: return NSBezierPath(ovalIn: rectangle)
        case .diamond:
            let path = NSBezierPath()
            path.move(to: CGPoint(x: rectangle.midX, y: rectangle.minY))
            path.line(to: CGPoint(x: rectangle.maxX, y: rectangle.midY))
            path.line(to: CGPoint(x: rectangle.midX, y: rectangle.maxY))
            path.line(to: CGPoint(x: rectangle.minX, y: rectangle.midY)); path.close()
            return path
        }
    }

    private func cgPath(_ path: NSBezierPath) -> CGPath {
        path.cgPath
    }

    func panBy(viewDelta: CGPoint) {
        camera.pan(viewDelta: viewDelta)
        repositionHosts(); reportViewport(); invalidateCanvas()
    }

    func focus(center: MapPoint) {
        guard center.x.isFinite, center.y.isFinite else { return }
        camera.center = CGPoint(x: center.x, y: center.y)
        repositionHosts(); reportViewport(); invalidateCanvas()
    }

    private func reportViewport() {
        guard bounds.width > 1, bounds.height > 1, pendingLegacyViewport == nil, let boardID = board?.id else { return }
        let viewport = cameraViewport
        let changed = viewport != lastReportedViewport
        guard changed else { return }
        lastReportedViewport = viewport
        viewportGeneration += 1
        let generation = viewportGeneration
        Task { @MainActor [weak self] in
            guard let self, self.board?.id == boardID, self.viewportGeneration == generation else { return }
            self.actions?.viewportChanged(viewport)
            self.actions?.visibleCenterChanged(viewport.origin)
        }
    }

    private struct ConnectionGeometry: Equatable, Sendable {
        let id: UUID
        let a: UUID
        let b: UUID
        let style: ConnectionStyle
        let type: ConnectionType
        let waypoints: [MapPoint]
        let freeWaypoints: [MapPoint]
        let aPort: ConnectionPort?
        let bPort: ConnectionPort?
        init(_ connection: Connection) {
            id = connection.id; a = connection.a; b = connection.b; style = connection.style; type = connection.type
            aPort = connection.aPort; bPort = connection.bPort
            waypoints = connection.waypoints
            freeWaypoints = connection.freeWaypoints
        }
    }

    private struct RouteSignature: Equatable {
        let connections: [ConnectionGeometry]
        let bounds: [UUID: CGRect]
        let frameBoundaryShapes: [UUID: FrameShape]
        let frameCornerRadii: [UUID: Double]
    }

    private func scheduleRoutes() {
        guard let board else { return }
        let signature = RouteSignature(connections: board.connections.map(ConnectionGeometry.init), bounds: nodeBounds,
                                       frameBoundaryShapes: frameBoundaryShapes,
                                       frameCornerRadii: frameCornerRadii)
        guard signature != routeSignature else { return }
        routeSignature = signature; routeGeneration += 1
        let generation = routeGeneration
        let nodes = routingNodes
        let connections = board.connections
        routeTask?.cancel()
        routeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(22))
            guard !Task.isCancelled else { return }
            let paths = await Task.detached(priority: .userInitiated) {
                ObstacleRouter.connectionPaths(connections: connections, nodes: nodes)
            }.value
            guard !Task.isCancelled, let self, self.routeGeneration == generation else { return }
            self.renderedPaths = paths
            self.routedConnections = Dictionary(uniqueKeysWithValues: connections.map { ($0.id, $0) })
            self.routedLines = paths.mapValues(\.points)
            self.routedBounds = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0.rect) })
            self.renderedRouteSignature = signature
            self.committedFreePreview = nil
            self.window?.invalidateCursorRects(for: self)
            self.invalidateCanvas()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill(); dirtyRect.fill()
        drawGrid(in: dirtyRect)
        drawLinkedGhost()
        for connection in board?.connections ?? [] {
            let path = bezierPath(for: connection)
            guard !path.isEmpty else { continue }
            let selected = selectedConnectionID == connection.id
            path.lineCapStyle = .round; path.lineJoinStyle = .round
            let appearance = connection.appearance
            if selected {
                path.lineWidth = appearance.width + 6
                NSColor.controlAccentColor.withAlphaComponent(0.12).setStroke(); path.stroke()
            }
            path.lineWidth = appearance.width
            let dash = appearance.dashLengths.map { CGFloat($0) }
            path.setLineDash(dash, count: dash.count, phase: 0)
            appearance.color.nativeColor.withAlphaComponent(appearance.opacity).setStroke(); path.stroke()
        }
        if let id = sourceCardID, let port = sourcePort, let start = portPoint(for: id, port: port), let end = previewPoint {
            let path = NSBezierPath(); path.move(to: worldToView(start)); path.line(to: worldToView(end))
            path.lineWidth = 1.8; path.setLineDash([5, 4], count: 2, phase: 0)
            CanvasMetrics.accent.withAlphaComponent(0.75).setStroke(); path.stroke()
        }
    }

    fileprivate func drawConnectionHandles() {
        for guide in alignmentGuides {
            let path = NSBezierPath()
            path.move(to: worldToView(guide.start)); path.line(to: worldToView(guide.end))
            path.lineWidth = 1; path.setLineDash([5, 4], count: 2, phase: 0)
            CanvasMetrics.accent.withAlphaComponent(0.85).setStroke(); path.stroke()
        }
        drawMarkers()
        if let bounds = selectionOutlineBounds {
            let rectangle = viewRect(for: bounds).insetBy(dx: -6, dy: -6)
            let outline = NSBezierPath(rect: rectangle)
            outline.setLineDash([4, 3], count: 2, phase: 0); outline.lineWidth = 1.2
            CanvasMetrics.accent.withAlphaComponent(0.65).setStroke(); outline.stroke()
        }
        if let handle = selectionResizeHandle, selectionResizeHandle(at: handle) {
            let point = worldToView(handle)
            let square = NSBezierPath(roundedRect: CGRect(x: point.x - 5, y: point.y - 5, width: 10, height: 10), xRadius: 2, yRadius: 2)
            NSColor.controlBackgroundColor.setFill(); square.fill()
            CanvasMetrics.accent.setStroke(); square.lineWidth = 1.4; square.stroke()
        }
        for id in selectedElementIDs where selectedElementIDs.count == 1 {
            guard let shell = cardBounds[id] else { continue }
            for world in [shell] + (detailsBounds[id].map { [$0] } ?? []) {
                let rectangle = viewRect(for: world).insetBy(dx: -1.5, dy: -1.5)
                let radius = ClueCardGeometry.cornerRadius(in: rectangle, scale: camera.zoom)
                let highlight = NSBezierPath(roundedRect: rectangle, xRadius: radius, yRadius: radius)
                highlight.lineWidth = 1.5; CanvasMetrics.accent.setStroke(); highlight.stroke()
            }
            for handle in resizeHandles(for: id) where selectedElementIDs.count == 1 && resizePointIsExposed(handle.point, owner: id) {
                let point = worldToView(handle.point)
                let square = NSBezierPath(roundedRect: CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8), xRadius: 1.5, yRadius: 1.5)
                NSColor.controlBackgroundColor.setFill(); square.fill()
                CanvasMetrics.accent.setStroke(); square.lineWidth = 1.2; square.stroke()
            }
        }
        for (id, shell) in cardBounds where !selectedElementIDs.contains(id) {
            let anchor = CGPoint(x: shell.maxX, y: shell.maxY)
            guard resizePointIsExposed(anchor, owner: id) else { continue }
            let corner = worldToView(anchor)
            let grip = NSBezierPath()
            grip.move(to: CGPoint(x: corner.x - 9, y: corner.y - 2)); grip.line(to: CGPoint(x: corner.x - 2, y: corner.y - 9))
            grip.move(to: CGPoint(x: corner.x - 5, y: corner.y - 2)); grip.line(to: CGPoint(x: corner.x - 2, y: corner.y - 5))
            NSColor.secondaryLabelColor.withAlphaComponent(0.35).setStroke(); grip.lineWidth = 1; grip.stroke()
        }
        if let id = selectedFrameID, selectedElementIDs.count == 1 {
            for handle in frameResizeHandles(for: id) where resizePointIsExposed(handle.point, owner: id) {
                let point = worldToView(handle.point)
                let square = NSBezierPath(roundedRect: CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8), xRadius: 1.5, yRadius: 1.5)
                NSColor.controlBackgroundColor.setFill(); square.fill()
                CanvasMetrics.accent.setStroke(); square.lineWidth = 1.2; square.stroke()
            }
        }
        let visibleIDs: [UUID]
        if sourceCardID != nil { visibleIDs = newConnectionType == .free ? sourceCardID.map { [$0] } ?? [] : nodeIDs }
        else {
            let selected = selectedElementIDs.count == 1 ? selectedElementIDs : []
            visibleIDs = Array(selected.union(hoveredNodeID.map { [$0] } ?? []))
        }
        for id in visibleIDs {
            guard let shell = nodeBounds[id] else { continue }
            for port in ConnectionPort.allCases {
                let anchor = ClueCardGeometry.portPoint(port, in: shell)
                if let top = node(at: anchor), top != id { continue }
                let point = worldToView(anchor)
                let circle = NSBezierPath(ovalIn: CGRect(x: point.x - CanvasMetrics.handleRadius, y: point.y - CanvasMetrics.handleRadius,
                    width: CanvasMetrics.handleRadius * 2, height: CanvasMetrics.handleRadius * 2))
                let active = (id == sourceCardID && port == sourcePort) || (id == targetCardID && port == targetPort)
                (active ? CanvasMetrics.accent : NSColor.controlBackgroundColor).setFill(); circle.fill()
                circle.lineWidth = 1.7; CanvasMetrics.accent.setStroke(); circle.stroke()
            }
        }
        if newConnectionType == .free, let targetCardID, let shell = nodeBounds[targetCardID] {
            let rectangle = viewRect(for: shell).insetBy(dx: -2, dy: -2)
            let radius = ClueCardGeometry.cornerRadius(in: rectangle, scale: camera.zoom)
            let outline = frameBounds[targetCardID] != nil ? NSBezierPath(rect: rectangle)
                : NSBezierPath(roundedRect: rectangle, xRadius: radius, yRadius: radius)
            outline.lineWidth = 1.5; CanvasMetrics.accent.withAlphaComponent(0.7).setStroke(); outline.stroke()
        }
        if let selectedConnectionID {
            for handle in connectionHandles(for: selectedConnectionID) {
                let point = worldToView(handle.point)
                let dot = NSBezierPath(roundedRect: CGRect(x: point.x - 4.5, y: point.y - 4.5, width: 9, height: 9), xRadius: 2, yRadius: 2)
                NSColor.controlBackgroundColor.setFill(); dot.fill()
                CanvasMetrics.accent.setStroke(); dot.lineWidth = 1.3; dot.stroke()
            }
        }
        if let drag = marqueeDrag, drag.didMove {
            let rectangle = viewRect(for: normalizedRect(drag.origin, drag.current))
            let path = NSBezierPath(rect: rectangle)
            CanvasMetrics.accent.withAlphaComponent(0.08).setFill(); path.fill()
            CanvasMetrics.accent.withAlphaComponent(0.8).setStroke(); path.lineWidth = 1; path.stroke()
        }
    }

    private func drawLinkedGhost() {
        guard let id = hoveredNodeID, sourceCardID == nil, elementDrag == nil, marqueeDrag == nil,
              let shell = nodeBounds[id] else { return }
        for ghost in linkedGhostRects(for: id) {
            drawLinkedGhost(id: id, shell: shell, ghost: ghost.rectangle, port: ghost.side)
        }
    }

    private func drawLinkedGhost(id: UUID, shell: CGRect, ghost: CGRect, port: ConnectionPort) {
        let frame = board?.frames.first { $0.id == id }
        let path = frame.map { framePath($0, rectangle: viewRect(for: ghost)) }
            ?? NSBezierPath(roundedRect: viewRect(for: ghost), xRadius: min(10, ghost.width / 2) * camera.zoom,
                            yRadius: min(10, ghost.height / 2) * camera.zoom)
        NSColor.controlBackgroundColor.withAlphaComponent(0.55).setFill(); path.fill()
        path.lineWidth = 1; path.setLineDash([5, 5], count: 2, phase: 0)
        CanvasMetrics.accent.withAlphaComponent(0.35).setStroke(); path.stroke()
        let line = NSBezierPath()
        line.move(to: worldToView(ClueCardGeometry.portPoint(port, in: shell)))
        let opposite: ConnectionPort
        switch port {
        case .top: opposite = .bottom
        case .right: opposite = .left
        case .bottom: opposite = .top
        case .left: opposite = .right
        }
        line.line(to: worldToView(ClueCardGeometry.portPoint(opposite, in: ghost)))
        line.lineWidth = 1.3; line.setLineDash([5, 4], count: 2, phase: 0)
        CanvasMetrics.accent.withAlphaComponent(0.35).setStroke(); line.stroke()
        if ghost.width * camera.zoom > 50, ghost.height * camera.zoom > 18 {
            let label = (frame == nil ? "+ New Card" : "+ New Frame") as NSString
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12 * camera.zoom),
                                                             .foregroundColor: NSColor.secondaryLabelColor.withAlphaComponent(0.65)]
            let size = label.size(withAttributes: attributes), center = worldToView(CGPoint(x: ghost.midX, y: ghost.midY))
            label.draw(at: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2), withAttributes: attributes)
        }
    }

    private func normalizedRect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    var selectionOutlineBounds: CGRect? {
        guard selectedElementIDs.count > 1 else { return nil }
        let rectangles = selectedElementIDs.compactMap { nodeBounds[$0] }
        guard rectangles.count == selectedElementIDs.count, let first = rectangles.first else { return nil }
        return rectangles.dropFirst().reduce(first) { $0.union($1) }
    }

    var selectionResizeBounds: CGRect? {
        actions?.resizeElements != nil ? selectionOutlineBounds : nil
    }

    var selectionResizeHandle: CGPoint? {
        guard let rectangle = selectionResizeBounds else { return nil }
        let padding: CGFloat = 6 / camera.zoom
        return CGPoint(x: rectangle.maxX + padding, y: rectangle.maxY + padding)
    }

    private func selectionResizeHandle(at point: CGPoint) -> Bool {
        guard let handle = selectionResizeHandle,
              hypot(handle.x - point.x, handle.y - point.y) <= 8 / camera.zoom,
              detailsNode(at: point) == nil, detailsNode(at: handle) == nil else { return false }
        if let covering = node(at: point), !selectedElementIDs.contains(covering) { return false }
        if let covering = node(at: handle), !selectedElementIDs.contains(covering) { return false }
        return true
    }

    private func beginSelectionResize(at point: CGPoint) {
        guard let board, let rectangle = selectionResizeBounds, let resize = actions?.resizeElements else { return }
        let rectangles = nodeBounds.filter { selectedElementIDs.contains($0.key) }
        let cards = Dictionary(uniqueKeysWithValues: board.cards.filter { rectangles[$0.id] != nil }.map { ($0.id, CardGeometrySnapshot($0)) })
        let frames = Dictionary(uniqueKeysWithValues: board.frames.filter { rectangles[$0.id] != nil }.map {
            ($0.id, CanvasElementGeometry(position: $0.position, width: $0.width, height: $0.height))
        })
        cancelConnection(); hoveredNodeID = nil; ghostClick = nil
        selectionResizeDrag = SelectionResizeDrag(boardID: board.id, pointer: point, bounds: rectangle, rectangles: rectangles,
            cards: cards, frames: frames, resize: resize, cancel: actions?.cancelElementResize)
        NSCursor.crosshair.set(); invalidateCanvas()
    }

    private func alignedResize(origin: CGPoint, size: CGSize, excluding ids: Set<UUID>,
                               width: Bool = true, height: Bool = true, event: NSEvent) -> CGSize {
        let result = CanvasAlignment.resize(rect: CGRect(origin: origin, size: size),
            stationary: nodeBounds.filter { !ids.contains($0.key) }.map(\.value), width: width, height: height,
            threshold: event.modifierFlags.contains(.option) ? 0 : 6 / camera.zoom)
        alignmentGuides = result.guides
        return result.size
    }

    private func updateSelectionResize(_ event: NSEvent) {
        guard var drag = selectionResizeDrag, board?.id == drag.boardID else { return }
        let point = viewToWorld(convert(event.locationInWindow, from: nil))
        let dx = point.x - drag.pointer.x, dy = point.y - drag.pointer.y
        guard drag.didMove || hypot(dx, dy) * camera.zoom > CanvasMetrics.dragThreshold else { return }
        let size = alignedResize(origin: drag.bounds.origin,
            size: CGSize(width: max(CanvasMetrics.minimumDraggedExtent, drag.bounds.width + dx),
                         height: max(CanvasMetrics.minimumDraggedExtent, drag.bounds.height + dy)),
            excluding: Set(drag.rectangles.keys), event: event)
        let scaleX = size.width / drag.bounds.width
        let scaleY = size.height / drag.bounds.height
        let geometries = drag.rectangles.mapValues { rectangle in
            CanvasElementGeometry(position: MapPoint(x: drag.bounds.minX + (rectangle.minX - drag.bounds.minX) * scaleX,
                                                      y: drag.bounds.minY + (rectangle.minY - drag.bounds.minY) * scaleY),
                                  width: rectangle.width * scaleX, height: rectangle.height * scaleY)
        }
        drag.didMove = true; selectionResizeDrag = drag
        let normalized = applySelectionGeometries(geometries)
        drag.resize(normalized, false)
    }

    @discardableResult private func applySelectionGeometries(_ geometries: [UUID: CanvasElementGeometry]) -> [UUID: CanvasElementGeometry] {
        guard var liveBoard = board, let actions else { return [:] }
        var normalized: [UUID: CanvasElementGeometry] = [:]
        for index in liveBoard.cards.indices {
            let card = liveBoard.cards[index]
            guard let geometry = geometries[card.id] else { continue }
            let width = min(ClueCard.widthRange.upperBound, max(ClueCard.widthRange.lowerBound, geometry.width))
            if abs(width - Double(ClueCardGeometry.displayWidth(for: card))) > 0.001 {
                liveBoard.cards[index].width = width; liveBoard.cards[index].automaticallySizesWidth = false
            }
            let height = min(ClueCard.heightRange.upperBound,
                max(Double(ClueCardGeometry.minimumHeight(liveBoard.cards[index])), geometry.height))
            liveBoard.cards[index].position = geometry.position; liveBoard.cards[index].height = height
            normalized[card.id] = CanvasElementGeometry(position: geometry.position, width: width, height: height)
        }
        for index in liveBoard.frames.indices {
            guard let geometry = geometries[liveBoard.frames[index].id] else { continue }
            liveBoard.frames[index].position = geometry.position
            liveBoard.frames[index].width = max(Double(CanvasMetrics.minimumDraggedExtent), geometry.width)
            liveBoard.frames[index].height = max(Double(CanvasMetrics.minimumDraggedExtent), geometry.height)
            normalized[liveBoard.frames[index].id] = CanvasElementGeometry(position: geometry.position,
                width: liveBoard.frames[index].width, height: liveBoard.frames[index].height)
        }
        board = liveBoard; synchronizeFrameBounds()
        synchronizeHosts(MapCanvasView(board: liveBoard, selectedCardID: selectedCardID, selectedConnectionID: selectedConnectionID,
            actions: actions, cardContent: contentFactory, newConnectionType: newConnectionType,
            selectedFrameID: selectedFrameID, selectedElementIDs: selectedElementIDs, editTrigger: editTrigger,
            usesInspectorEditing: usesInspectorEditing))
        repositionInlineTextEditor(); scheduleRoutes(); invalidateCanvas()
        return normalized
    }

    private func selectionGeometryMatches(_ incoming: ClueBoard, ids: Set<UUID>) -> Bool {
        guard let board else { return false }
        for id in ids {
            if let existing = board.cards.first(where: { $0.id == id }) {
                guard let next = incoming.cards.first(where: { $0.id == id }),
                      CardGeometrySnapshot(existing) == CardGeometrySnapshot(next) else { return false }
            } else if let existing = board.frames.first(where: { $0.id == id }) {
                guard let next = incoming.frames.first(where: { $0.id == id }), existing.position == next.position,
                      existing.width == next.width, existing.height == next.height else { return false }
            } else { return false }
        }
        return true
    }

    private func finishSelectionResize(save: Bool, restoreLocal: Bool = true, notifyCancel: Bool = true) {
        guard let drag = selectionResizeDrag else { return }
        selectionResizeDrag = nil
        alignmentGuides = []
        defer { NSCursor.arrow.set(); invalidateCanvas() }
        guard drag.didMove else { return }
        if save, board?.id == drag.boardID {
            let geometries = nodeBounds.filter { drag.rectangles[$0.key] != nil }.mapValues {
                CanvasElementGeometry(position: MapPoint(x: $0.minX, y: $0.minY), width: $0.width, height: $0.height)
            }
            drag.resize(applySelectionGeometries(geometries), true)
        } else {
            if restoreLocal, board?.id == drag.boardID, var liveBoard = board, let actions {
                for index in liveBoard.cards.indices {
                    guard let original = drag.cards[liveBoard.cards[index].id] else { continue }
                    liveBoard.cards[index].position = original.position; liveBoard.cards[index].width = original.width
                    liveBoard.cards[index].height = original.height; liveBoard.cards[index].automaticallySizesWidth = original.automaticallySizesWidth
                }
                for index in liveBoard.frames.indices {
                    guard let original = drag.frames[liveBoard.frames[index].id] else { continue }
                    liveBoard.frames[index].position = original.position; liveBoard.frames[index].width = original.width
                    liveBoard.frames[index].height = original.height
                }
                board = liveBoard; synchronizeFrameBounds()
                synchronizeHosts(MapCanvasView(board: liveBoard, selectedCardID: selectedCardID, selectedConnectionID: selectedConnectionID,
                    actions: actions, cardContent: contentFactory, newConnectionType: newConnectionType,
                    selectedFrameID: selectedFrameID, selectedElementIDs: selectedElementIDs, editTrigger: editTrigger,
                    usesInspectorEditing: usesInspectorEditing))
                scheduleRoutes()
            }
            if notifyCancel {
                if let cancel = drag.cancel { cancel() }
                else {
                    drag.resize(drag.rectangles.mapValues { CanvasElementGeometry(position: MapPoint(x: $0.minX, y: $0.minY),
                        width: $0.width, height: $0.height) }, true)
                }
            }
        }
    }

    func resizeHandles(for id: UUID) -> [(axis: CardResizeAxis, point: CGPoint)] {
        guard let shell = cardBounds[id] else { return [] }
        if !selectedElementIDs.contains(id) { return [(.both, CGPoint(x: shell.maxX, y: shell.maxY))] }
        return [(.width, CGPoint(x: shell.maxX, y: shell.minY + shell.height * 0.75)),
                (.height, CGPoint(x: shell.minX + shell.width * 0.75, y: shell.maxY)),
                (.both, CGPoint(x: shell.maxX, y: shell.maxY))]
    }

    private func resizeHandle(at point: CGPoint) -> (id: UUID, axis: CardResizeAxis, point: CGPoint)? {
        guard selectedElementIDs.count <= 1 else { return nil }
        for id in (board?.orderedElementIDs ?? nodeIDs).reversed() where cardBounds[id] != nil {
            if let handle = resizeHandles(for: id).filter({ resizePointIsExposed($0.point, owner: id) }).min(by: {
                hypot($0.point.x - point.x, $0.point.y - point.y) < hypot($1.point.x - point.x, $1.point.y - point.y)
            }), resizePointIsExposed(point, owner: id), hypot(handle.point.x - point.x, handle.point.y - point.y) <= 8 / camera.zoom {
                return (id, handle.axis, handle.point)
            }
        }
        return nil
    }

    func polylineHandles(for id: UUID) -> [(index: Int, point: CGPoint)] {
        guard let connection = board?.connections.first(where: { $0.id == id }), connection.type == .anchored,
              let shape = connectionPath(for: id), shape.points.count > 1 else { return [] }
        let points = shape.points
        func candidate(_ index: Int) -> (index: Int, point: CGPoint)? {
            let a = points[index], b = points[index + 1]
            guard hypot(b.x - a.x, b.y - a.y) * camera.zoom >= 16 else { return nil }
            let middle = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            let point = connection.style == .polyline ? middle : Self.nearestPoint(on: shape, to: middle)
            guard !cardBounds.values.contains(where: { $0.insetBy(dx: -5 / camera.zoom, dy: -5 / camera.zoom).contains(point) }) else { return nil }
            return (index, point)
        }
        return (0..<(points.count - 1)).compactMap(candidate)
    }

    func freeHandles(for id: UUID) -> [(index: Int, point: CGPoint)] {
        guard let connection = board?.connections.first(where: { $0.id == id }), connection.type == .free,
              let shape = connectionPath(for: id) else { return [] }
        let points: [CGPoint]
        points = visibleFreeGuides(for: connection, shape: shape).map { CGPoint(x: $0.x, y: $0.y) }
        return points.enumerated().compactMap { index, point in
            guard !cardBounds.values.contains(where: { $0.insetBy(dx: -5 / camera.zoom, dy: -5 / camera.zoom).contains(point) }) else { return nil }
            return (index, point)
        }
    }

    func connectionHandles(for id: UUID) -> [(index: Int, point: CGPoint)] {
        board?.connections.first(where: { $0.id == id })?.type == .free ? freeHandles(for: id) : polylineHandles(for: id)
    }

    private static func midpoint(_ segment: PathSegment) -> CGPoint {
        switch segment {
        case .line(let a, let b): CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        case .cubic(let a, let b, let c, let d):
            CGPoint(x: (a.x + 3 * b.x + 3 * c.x + d.x) / 8, y: (a.y + 3 * b.y + 3 * c.y + d.y) / 8)
        }
    }

    private static func nearestPoint(on shape: ConnectionPath, to point: CGPoint) -> CGPoint {
        var candidates: [CGPoint] = []
        for segment in shape.segments {
            switch segment {
            case .line(let a, let b):
                let dx = b.x - a.x, dy = b.y - a.y
                let denominator = dx * dx + dy * dy
                let fraction = denominator > 0 ? min(1, max(0, ((point.x - a.x) * dx + (point.y - a.y) * dy) / denominator)) : 0
                candidates.append(CGPoint(x: a.x + fraction * dx, y: a.y + fraction * dy))
            case .cubic:
                candidates.append(contentsOf: ConnectionPath(points: [], segments: [segment]).sampledPoints(stepsPerCurve: 60))
            }
        }
        return candidates.min { hypot($0.x - point.x, $0.y - point.y) < hypot($1.x - point.x, $1.y - point.y) } ?? point
    }

    private func routeHandle(at point: CGPoint) -> (index: Int, point: CGPoint)? {
        guard let selectedConnectionID, detailsNode(at: point) == nil else { return nil }
        return connectionHandles(for: selectedConnectionID).first { hypot($0.point.x - point.x, $0.point.y - point.y) <= 9 / camera.zoom }
    }

    private func drawMarkers() {
        for connection in board?.connections ?? [] {
            guard connection.appearance.startMarker != .none || connection.appearance.endMarker != .none,
                  let shape = visibleShape(for: connection) else { continue }
            let points = shape.sampledPoints(stepsPerCurve: 40)
            guard let first = points.first, let last = points.last,
                  let afterFirst = points.dropFirst().first(where: { hypot($0.x - first.x, $0.y - first.y) > 0.001 }),
                  let beforeLast = points.dropLast().reversed().first(where: { hypot($0.x - last.x, $0.y - last.y) > 0.001 }) else { continue }
            let color = connection.appearance.color.nativeColor.withAlphaComponent(connection.appearance.opacity)
            drawMarker(connection.appearance.startMarker, at: worldToView(first), toward: worldToView(afterFirst), width: connection.appearance.width, color: color, ownCard: connection.a)
            drawMarker(connection.appearance.endMarker, at: worldToView(last), toward: worldToView(beforeLast), width: connection.appearance.width, color: color, ownCard: connection.b)
        }
    }

    private func drawMarker(_ marker: ConnectionMarker, at point: CGPoint, toward body: CGPoint, width: CGFloat, color: NSColor, ownCard: UUID) {
        guard marker != .none else { return }
        let length = max(9, width * 2.5) * camera.zoom
        let distance = max(0.001, hypot(body.x - point.x, body.y - point.y))
        let dx = (body.x - point.x) / distance, dy = (body.y - point.y) / distance
        let path = NSBezierPath()
        switch marker {
        case .none: return
        case .arrow:
            path.move(to: point)
            path.line(to: CGPoint(x: point.x + dx * length - dy * length * 0.45, y: point.y + dy * length + dx * length * 0.45))
            path.line(to: CGPoint(x: point.x + dx * length + dy * length * 0.45, y: point.y + dy * length - dx * length * 0.45)); path.close()
        case .dot:
            path.appendOval(in: CGRect(x: point.x - length * 0.35, y: point.y - length * 0.35, width: length * 0.7, height: length * 0.7))
        case .diamond:
            for (index, offset) in [CGPoint(x: 0, y: -length * 0.45), CGPoint(x: length * 0.45, y: 0), CGPoint(x: 0, y: length * 0.45), CGPoint(x: -length * 0.45, y: 0)].enumerated() {
                let vertex = CGPoint(x: point.x + offset.x, y: point.y + offset.y)
                if index == 0 { path.move(to: vertex) } else { path.line(to: vertex) }
            }
            path.close()
        }
        NSGraphicsContext.saveGraphicsState()
        for rectangle in cardBounds.filter({ $0.key != ownCard }).map(\.value) {
            let other = viewRect(for: rectangle)
            if path.bounds.intersects(other) {
                let clip = NSBezierPath(rect: bounds)
                clip.appendRect(other); clip.windingRule = .evenOdd; clip.addClip()
            }
        }
        color.setFill(); path.fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    func connectionPath(for id: UUID) -> ConnectionPath? {
        if let preview = previewPath(for: id) { return preview }
        if let drag = routeDrag, drag.id == id, drag.type == .free, routedBounds != nodeBounds { return nil }
        guard renderedRouteSignature == routeSignature || routeDrag?.id == id else { return nil }
        return renderedPaths[id]
    }

    private func previewPath(for id: UUID) -> ConnectionPath? {
        if routeDrag?.id == id, routeDragPreviewBounds == nodeBounds, let preview = routeDragRenderedPreview { return preview }
        if let preview = committedFreePreview, preview.geometry.id == id, preview.bounds == nodeBounds,
           let connection = board?.connections.first(where: { $0.id == id }),
           ConnectionGeometry(connection) == preview.geometry || ConnectionGeometry(connection) == preview.priorGeometry {
            return preview.path
        }
        return nil
    }

    private func visibleFreeGuides(for connection: Connection, shape: ConnectionPath) -> [MapPoint] {
        if let drag = routeDrag, drag.id == connection.id, drag.type == .free {
            if routeDragPreviewBounds == nodeBounds, let guides = routeDragPreviewFreeGuides { return guides }
            if drag.bounds == nodeBounds { return drag.seedWaypoints }
            guard routedBounds == nodeBounds, geometryMatches(connection) else { return [] }
        }
        if let preview = committedFreePreview, preview.geometry.id == connection.id, preview.bounds == nodeBounds,
           ConnectionGeometry(connection) == preview.geometry || ConnectionGeometry(connection) == preview.priorGeometry { return preview.guides }
        return connection.freeWaypoints.isEmpty ? shape.segments.map(Self.midpoint).map { MapPoint(x: $0.x, y: $0.y) } : connection.freeWaypoints
    }

    private func clearRoutePreview() {
        routeDragRenderedPreview = nil; routeDragPreviewBounds = nil; routeDragPreviewFreeGuides = nil
    }

    private func cancelFreeDragRouting() {
        freeDragRouteGeneration += 1
        freeDragRouteTask?.cancel(); freeDragRouteTask = nil
        pendingFreeDragRoute = nil; freeDragNeedsRouting = false
    }

    private func requestFreeDragRoute(_ connection: Connection, drag: RouteDrag) {
        var edited = connection
        edited.freeWaypoints = routeDragWaypoints
        pendingFreeDragRoute = FreeDragRouteRequest(token: drag.token, connection: edited,
            nodes: routingNodes, bounds: nodeBounds)
        guard freeDragRouteTask == nil else { return }
        let generation = freeDragRouteGeneration
        freeDragRouteTask = Task { [weak self] in
            defer {
                if let self, self.freeDragRouteGeneration == generation { self.freeDragRouteTask = nil }
            }
            while !Task.isCancelled {
                guard let self, let request = self.pendingFreeDragRoute else { break }
                self.pendingFreeDragRoute = nil
                let path = await Task.detached(priority: .userInitiated) {
                    ObstacleRouter.connectionPaths(connections: [request.connection], nodes: request.nodes)[request.connection.id]
                }.value
                guard !Task.isCancelled, self.freeDragRouteGeneration == generation,
                      let current = self.routeDrag, current.token == request.token,
                      self.nodeBounds == request.bounds, self.window != nil, let path else { continue }
                guard self.freeDragNeedsRouting else { continue }
                if request.connection.freeWaypoints == self.routeDragWaypoints {
                    self.routeDragRenderedPreview = path
                    self.routeDragPreviewBounds = request.bounds
                    self.routeDragPreviewFreeGuides = request.connection.freeWaypoints
                } else if request.connection.freeWaypoints.indices.contains(current.index),
                          self.routeDragWaypoints.indices.contains(current.index) {
                    let prior = request.connection.freeWaypoints[current.index], latest = self.routeDragWaypoints[current.index]
                    if let adapted = ObstacleRouter.freePreviewPath(path: path,
                        from: CGPoint(x: prior.x, y: prior.y), to: CGPoint(x: latest.x, y: latest.y),
                        obstacles: Array(self.cardBounds.values), clearance: CGFloat(request.connection.appearance.width / 2)) {
                        self.routeDragRenderedPreview = adapted
                        self.routeDragPreviewBounds = request.bounds
                        self.routeDragPreviewFreeGuides = self.routeDragWaypoints
                    }
                }
                self.invalidateCanvas()
            }
        }
    }

    override func resetCursorRects() {
        if let handle = selectionResizeHandle, selectionResizeHandle(at: handle) {
            let point = worldToView(handle)
            addCursorRect(CGRect(x: point.x - 8, y: point.y - 8, width: 16, height: 16), cursor: .crosshair)
        }
        for id in cardBounds.keys {
            for handle in resizeHandles(for: id) where selectedElementIDs.count <= 1 && resizePointIsExposed(handle.point, owner: id) {
                let point = worldToView(handle.point)
                let cursor: NSCursor = handle.axis == .height ? .resizeUpDown : handle.axis == .width ? .resizeLeftRight : .crosshair
                addCursorRect(CGRect(x: point.x - 8, y: point.y - 8, width: 16, height: 16), cursor: cursor)
            }
        }
        if let id = selectedFrameID, selectedElementIDs.count <= 1 {
            for handle in frameResizeHandles(for: id) where !cardBounds.values.contains(where: { $0.contains(handle.point) }) {
                let point = worldToView(handle.point)
                let cursor: NSCursor = handle.axis == .height ? .resizeUpDown : handle.axis == .width ? .resizeLeftRight : .crosshair
                addCursorRect(CGRect(x: point.x - 8, y: point.y - 8, width: 16, height: 16), cursor: cursor)
            }
        }
        guard let id = selectedConnectionID, let connection = board?.connections.first(where: { $0.id == id }),
              let points = connectionPath(for: id)?.points else { return }
        for handle in connectionHandles(for: id) {
            let point = worldToView(handle.point)
            let horizontal = connection.type == .anchored && handle.index + 1 < points.count && abs(points[handle.index].y - points[handle.index + 1].y) < 0.001
            let cursor: NSCursor = connection.type == .free ? .openHand : horizontal ? .resizeUpDown : .resizeLeftRight
            addCursorRect(CGRect(x: point.x - 8, y: point.y - 8, width: 16, height: 16), cursor: cursor)
        }
    }

    private func previewIsClear(_ points: [CGPoint]) -> Bool {
        let obstacles = Array(cardBounds.values)
        for (a, b) in zip(points, points.dropFirst()) {
            for rectangle in obstacles {
                let r = rectangle.insetBy(dx: 0.001, dy: 0.001)
                var lower: CGFloat = 0, upper: CGFloat = 1
                var enters = true
                for (start, delta, minimum, maximum) in [(a.x, b.x - a.x, r.minX, r.maxX), (a.y, b.y - a.y, r.minY, r.maxY)] {
                    if abs(delta) < 0.000_01 {
                        if start < minimum || start > maximum { enters = false; break }
                    } else {
                        let u = (minimum - start) / delta, v = (maximum - start) / delta
                        lower = max(lower, min(u, v)); upper = min(upper, max(u, v))
                        if lower > upper { enters = false; break }
                    }
                }
                if enters && upper > 0.000_01 && lower < 0.999_99 { return false }
            }
        }
        return true
    }

    private func geometryMatches(_ connection: Connection) -> Bool {
        routedConnections[connection.id].map { ConnectionGeometry($0) == ConnectionGeometry(connection) } ?? false
    }

    private func visibleShape(for connection: Connection) -> ConnectionPath? {
        if let preview = previewPath(for: connection.id) { return preview }
        if let drag = routeDrag, drag.id == connection.id, drag.type == .free, routedBounds != nodeBounds { return nil }
        if let cached = renderedPaths[connection.id], (geometryMatches(connection) || routeDrag?.id == connection.id),
           renderedRouteSignature?.frameBoundaryShapes == frameBoundaryShapes,
           renderedRouteSignature?.frameCornerRadii == frameCornerRadii,
           routedBounds[connection.a] == nodeBounds[connection.a], routedBounds[connection.b] == nodeBounds[connection.b] { return cached }
        return nil
    }

    private func bezierPath(for connection: Connection) -> NSBezierPath {
        let path = NSBezierPath()
        if let shape = visibleShape(for: connection) {
            for (index, segment) in shape.segments.enumerated() {
                switch segment {
                case let .line(from, to):
                    if index == 0 { path.move(to: worldToView(from)) }
                    path.line(to: worldToView(to))
                case let .cubic(from, control1, control2, to):
                    if index == 0 { path.move(to: worldToView(from)) }
                    path.curve(to: worldToView(to), controlPoint1: worldToView(control1), controlPoint2: worldToView(control2))
                }
            }
        } else if routeDrag?.id != connection.id || routeDrag?.type != .free || routedBounds == nodeBounds {
            let points = displayPoints(connection)
            if let first = points.first { path.move(to: worldToView(first)) }
            for point in points.dropFirst() { path.line(to: worldToView(point)) }
        }
        return path
    }

    private func drawGrid(in dirtyRect: CGRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let spacing = CanvasMetrics.gridSpacing * camera.zoom * (camera.zoom < 0.45 ? 2 : 1)
        let origin = worldToView(.zero)
        let startX = origin.x + floor((dirtyRect.minX - origin.x) / spacing) * spacing
        let startY = origin.y + floor((dirtyRect.minY - origin.y) / spacing) * spacing
        context.setFillColor(NSColor.separatorColor.withAlphaComponent(0.30).cgColor)
        context.beginPath()
        for x in stride(from: startX, through: dirtyRect.maxX, by: spacing) {
            for y in stride(from: startY, through: dirtyRect.maxY, by: spacing) {
                context.addEllipse(in: CGRect(x: x - 0.65, y: y - 0.65, width: 1.3, height: 1.3))
            }
        }
        context.fillPath()
    }

    private func fallbackPoints(_ connection: Connection) -> [CGPoint] {
        guard let a = nodeBounds[connection.a], let b = nodeBounds[connection.b] else { return [] }
        if connection.type == .free {
            return ObstacleRouter.floatingBoundaryPoints(
                from: RoutingNode(id: connection.a, rect: a, isObstacle: cardBounds[connection.a] != nil,
                                  boundaryShape: frameBoundaryShapes[connection.a] ?? .rectangle,
                                  cornerRadius: frameCornerRadius(connection.a)),
                to: RoutingNode(id: connection.b, rect: b, isObstacle: cardBounds[connection.b] != nil,
                                boundaryShape: frameBoundaryShapes[connection.b] ?? .rectangle,
                                cornerRadius: frameCornerRadius(connection.b)))
        }
        guard let aPort = connection.aPort, let bPort = connection.bPort else {
            return [CGPoint(x: a.midX, y: a.midY), CGPoint(x: b.midX, y: b.midY)]
        }
        if !connection.waypoints.isEmpty {
            let points = [ClueCardGeometry.portPoint(aPort, in: a)] + connection.waypoints.map { CGPoint(x: $0.x, y: $0.y) } + [ClueCardGeometry.portPoint(bPort, in: b)]
            if previewIsClear(points) { return points }
            if let previous = routedLines[connection.id] { return previous }
        }
        return [ClueCardGeometry.portPoint(aPort, in: a), ClueCardGeometry.portPoint(bPort, in: b)]
    }
    private func displayPoints(_ connection: Connection) -> [CGPoint] {
        guard geometryMatches(connection), routedConnections[connection.id]?.aPort == connection.aPort,
              routedConnections[connection.id]?.bPort == connection.bPort,
              var points = routedLines[connection.id], points.count > 1,
              let oldA = routedBounds[connection.a], let oldB = routedBounds[connection.b],
              let a = nodeBounds[connection.a], let b = nodeBounds[connection.b] else { return fallbackPoints(connection) }
        guard a != oldA || b != oldB else { return points }
        if connection.type == .free { return fallbackPoints(connection) }
        guard points.count >= 4 else { return fallbackPoints(connection) }
        guard let aPort = connection.aPort, let bPort = connection.bPort else { return fallbackPoints(connection) }
        let start = ClueCardGeometry.portPoint(aPort, in: a), end = ClueCardGeometry.portPoint(bPort, in: b)
        let verticalStart = abs(points[0].x - points[1].x) < 0.1
        let verticalEnd = abs(points[points.count - 1].x - points[points.count - 2].x) < 0.1
        points[0] = start
        if verticalStart { points[1].x = start.x } else { points[1].y = start.y }
        points[points.count - 1] = end
        if verticalEnd { points[points.count - 2].x = end.x } else { points[points.count - 2].y = end.y }
        return points
    }

    private func port(at point: CGPoint, targetOnly: Bool = false) -> (UUID, ConnectionPort)? {
        guard detailsNode(at: point) == nil else { return nil }
        let orderedTargets = Array((board?.orderedElementIDs ?? nodeIDs).reversed())
        let candidates = targetOnly ? orderedTargets.filter { $0 != sourceCardID }
            : orderedTargets.filter { selectedElementIDs.contains($0) || hoveredNodeID == $0 }
        for id in candidates {
            guard let rect = nodeBounds[id] else { continue }
            if let top = node(at: point), top != id { continue }
            guard let port = ConnectionPort.allCases.min(by: {
                let a = ClueCardGeometry.portPoint($0, in: rect), b = ClueCardGeometry.portPoint($1, in: rect)
                return hypot(a.x - point.x, a.y - point.y) < hypot(b.x - point.x, b.y - point.y)
            }) else { continue }
            let anchor = ClueCardGeometry.portPoint(port, in: rect)
            if hypot(anchor.x - point.x, anchor.y - point.y) < 11 / camera.zoom { return (id, port) }
        }
        return nil
    }
    private func card(at point: CGPoint) -> UUID? {
        guard let id = node(at: point), cardBounds[id] != nil else { return nil }
        return id
    }
    private func connection(at point: CGPoint) -> UUID? {
        let physical = worldToView(point)
        for item in (board?.connections ?? []).reversed() {
            let hitPath = CGMutablePath()
            if let shape = visibleShape(for: item) {
                for (index, segment) in shape.segments.enumerated() {
                    switch segment {
                    case let .line(from, to):
                        if index == 0 { hitPath.move(to: worldToView(from)) }
                        hitPath.addLine(to: worldToView(to))
                    case let .cubic(from, control1, control2, to):
                        if index == 0 { hitPath.move(to: worldToView(from)) }
                        hitPath.addCurve(to: worldToView(to), control1: worldToView(control1), control2: worldToView(control2))
                    }
                }
            } else if routeDrag?.id != item.id || routeDrag?.type != .free || routedBounds == nodeBounds {
                let points = displayPoints(item)
                if let first = points.first { hitPath.move(to: worldToView(first)) }
                for next in points.dropFirst() { hitPath.addLine(to: worldToView(next)) }
            }
            if hitPath.copy(strokingWithWidth: max(14, item.appearance.width + 8), lineCap: .round, lineJoin: .round, miterLimit: 2).contains(physical) { return item.id }
        }
        return nil
    }
    private static func distance(_ p: CGPoint, to a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y, denominator = dx * dx + dy * dy
        if denominator == 0 { return hypot(p.x - a.x, p.y - a.y) }
        let t = min(1, max(0, ((p.x - a.x) * dx + (p.y - a.y) * dy) / denominator))
        return hypot(p.x - a.x - t * dx, p.y - a.y - t * dy)
    }

    override func mouseDown(with event: NSEvent) {
        connectionClick = nil
        if selectionResizeDrag != nil { finishSelectionResize(save: true) }
        if elementDrag?.didMove == true || frameDrag?.didMove == true || resizeDrag?.didMove == true || routeDrag != nil {
            mouseUp(with: event)
        }
        elementDrag = nil; frameDrag = nil; resizeDrag = nil
        if let editor = textFrameEditor {
            if editor.bounds.contains(editor.convert(event.locationInWindow, from: nil)) { editor.textView.mouseDown(with: event); return }
            finishEditingTextFrame(save: true)
        }
        window?.makeFirstResponder(self)
        let viewPoint = convert(event.locationInWindow, from: nil)
        let point = viewToWorld(viewPoint)
        if spacePressed || event.buttonNumber == 2 { beginPan(event); return }
        if event.clickCount == 1, selectionResizeHandle(at: point) { beginSelectionResize(at: point); return }
        if !event.modifierFlags.contains(.shift), let ghost = linkedGhost(at: point), let boardID = board?.id {
            guard !ghostCreationPending else { return }
            let position = MapPoint(x: ghost.rectangle.minX, y: ghost.rectangle.minY)
            let createElement: () -> Void
            if frameBounds[ghost.id] != nil, let action = actions?.createLinkedFrame {
                createElement = { action(ghost.id, position) }
            } else if let action = actions?.createLinkedCardSized {
                createElement = { action(ghost.id, position, ghost.rectangle.size) }
            } else if let action = actions?.createLinkedCard {
                createElement = { action(ghost.id, position) }
            } else { return }
            let create = { [weak self] in
                createElement()
                self?.linkedGhostOriginID = ghost.id
                self?.hoveredNodeID = ghost.id
            }
            ghostClick = GhostClick(boardID: boardID, pointer: event.locationInWindow, create: create)
            return
        }
        if sourceCardID == nil, event.clickCount == 1, let handle = resizeHandle(at: point),
           let card = board?.cards.first(where: { $0.id == handle.id }), let shell = cardBounds[handle.id] {
            selectNode(handle.id)
            resizeDrag = CardResizeDrag(id: handle.id, axis: handle.axis, origin: point, size: shell.size,
                originalWidth: card.width, originalHeight: card.height, originalAutomaticallySizesWidth: card.automaticallySizesWidth)
            NSCursor.crosshair.set(); return
        }
        if sourceCardID == nil, event.clickCount == 1, let handle = frameResizeHandle(at: point),
           let rectangle = frameBounds[handle.id] {
            selectFrame(handle.id)
            frameDrag = FrameDrag(id: handle.id, pointer: point, original: rectangle, axis: handle.axis)
            NSCursor.crosshair.set(); return
        }
        if event.clickCount == 1, let handle = routeHandle(at: point), let id = selectedConnectionID,
           let connection = board?.connections.first(where: { $0.id == id }),
           let shape = connectionPath(for: id) {
            let guides = connection.type == .free ? connection.freeWaypoints : connection.waypoints
            let seed = connection.type == .free ? visibleFreeGuides(for: connection, shape: shape) : guides
            cancelFreeDragRouting(); committedFreePreview = nil
            clearRoutePreview()
            routeDrag = RouteDrag(id: id, type: connection.type, index: handle.index, origin: point, points: shape.points, path: shape, bounds: nodeBounds,
                aPort: connection.aPort, bPort: connection.bPort, originalWaypoints: guides, seedWaypoints: seed)
            routeDragWaypoints = guides
            if connection.type == .free { NSCursor.closedHand.set() }
            else { (abs(shape.points[handle.index].y - shape.points[handle.index + 1].y) < 0.001 ? NSCursor.resizeUpDown : NSCursor.resizeLeftRight).set() }
            return
        }
        if let source = sourceCardID, let sourcePort {
            if finishFreeConnection(at: point) { return }
            if let (target, targetPort) = port(at: point, targetOnly: true) {
                actions?.connect(source, sourcePort, target, targetPort); cancelConnection(); return
            }
            // An arbitrary body click never chooses the target side.
            cancelConnection()
            if let id = node(at: point) { selectNode(id); return }
        } else if let (id, port) = port(at: point) {
            sourceCardID = id; sourcePort = port; previewPoint = portPoint(for: id, port: port); invalidateCanvas(); return
        }
        cancelConnection()
        if let id = node(at: point) {
            beginElementDrag(id, event: event)
        } else if let id = connection(at: point) {
            selectedElementIDs = []; actions?.selectElements?([])
            selectedFrameID = nil; selectedCardID = nil; selectedConnectionID = id; actions?.selectFrame(nil)
            actions?.selectCard(nil); actions?.selectConnection(id)
            if usesInspectorEditing {
                if !event.modifierFlags.contains(.shift) {
                    connectionClick = (id, event.locationInWindow, event.clickCount, false)
                }
            } else if event.clickCount == 2 { actions?.editConnection(id) }
        } else {
            let empty = !selectionContains(point) && !fullCardBounds.values.contains { $0.contains(point) }
                && !frameBounds.values.contains { $0.contains(point) }
                && !(board?.frames.contains { frameTitleBounds(for: $0.id)?.contains(point) == true } ?? false)
            marqueeDrag = MarqueeDrag(boardID: board?.id,
                                      createsResource: empty && event.clickCount == 2 && !event.modifierFlags.contains(.shift),
                                      origin: point, initialSelection: event.modifierFlags.contains(.shift) ? selectedElementIDs : [],
                                      previousSelection: selectedElementIDs, current: point)
        }
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        let local = convert(point, from: superview)
        let world = viewToWorld(local)
        if let editor = textFrameEditor, editor.frame.contains(local) { return hit }
        if hit != nil, selectionResizeDrag != nil || selectionResizeHandle(at: world) { return self }
        if hit != nil, spacePressed || sourceCardID != nil || frameDrag != nil || resizeHandle(at: world) != nil
            || frameResizeHandle(at: world) != nil || routeHandle(at: world) != nil || port(at: world) != nil { return self }
        if hit != nil, elementDrag != nil || marqueeDrag != nil || ghostClick != nil || frame(at: world) != nil { return self }
        if hit != nil, linkedGhost(at: world) != nil { return self }
        return hit
    }
    override func mouseDragged(with event: NSEvent) {
        if let ghost = ghostClick {
            let point = event.locationInWindow
            if hypot(point.x - ghost.pointer.x, point.y - ghost.pointer.y) >= CanvasMetrics.dragThreshold {
                ghostClick?.didMove = true
            }
            return
        }
        if let click = connectionClick {
            let point = event.locationInWindow
            if hypot(point.x - click.pointer.x, point.y - click.pointer.y) > CanvasMetrics.dragThreshold {
                connectionClick?.didMove = true
            }
            return
        }
        if panStartPoint != nil { continuePan(event); return }
        if selectionResizeDrag != nil { updateSelectionResize(event); return }
        if elementDrag != nil { updateElementDrag(event); return }
        if var drag = marqueeDrag {
            drag.current = viewToWorld(convert(event.locationInWindow, from: nil))
            guard drag.didMove || hypot(drag.current.x - drag.origin.x, drag.current.y - drag.origin.y) * camera.zoom > CanvasMetrics.dragThreshold else { return }
            drag.didMove = true; marqueeDrag = drag; hoveredNodeID = nil
            let rectangle = normalizedRect(drag.origin, drag.current)
            let hits = Set(nodeBounds.compactMap { rectangle.intersects($0.value) ? $0.key : nil })
            setSelection(drag.initialSelection.union(hits)); invalidateCanvas(); return
        }
        if let drag = frameDrag {
            let point = viewToWorld(convert(event.locationInWindow, from: nil))
            let dx = point.x - drag.pointer.x, dy = point.y - drag.pointer.y
            guard drag.didMove || hypot(dx, dy) * camera.zoom > 2 else { return }
            frameDrag?.didMove = true
            if let axis = drag.axis {
                let size = alignedResize(origin: drag.original.origin,
                    size: CGSize(width: max(CanvasMetrics.minimumDraggedExtent, drag.original.width + (axis == .height ? 0 : dx)),
                                 height: max(CanvasMetrics.minimumDraggedExtent, drag.original.height + (axis == .width ? 0 : dy))),
                    excluding: [drag.id], width: axis != .height, height: axis != .width, event: event)
                resizeHostedFrame(drag.id, width: size.width, height: size.height, final: false)
            } else {
                moveHostedFrame(drag.id, to: CGPoint(x: drag.original.minX + dx, y: drag.original.minY + dy), final: false)
            }
            return
        }
        if let drag = resizeDrag {
            let point = viewToWorld(convert(event.locationInWindow, from: nil))
            guard drag.didMove || hypot(point.x - drag.origin.x, point.y - drag.origin.y) > 1 else { return }
            resizeDrag?.didMove = true
            let width = drag.axis == .height ? drag.size.width : drag.size.width + point.x - drag.origin.x
            let height = drag.axis == .width ? drag.size.height : drag.size.height + point.y - drag.origin.y
            let minimumHeight = board?.cards.first(where: { $0.id == drag.id }).map { ClueCardGeometry.minimumHeight($0) } ?? 1
            let size = alignedResize(origin: cardBounds[drag.id]?.origin ?? .zero,
                size: CGSize(width: max(CanvasMetrics.minimumDraggedExtent, width), height: max(minimumHeight, height)),
                excluding: [drag.id], width: drag.axis != .height, height: drag.axis != .width, event: event)
            resizeHostedCard(drag.id, width: size.width,
                height: drag.axis == .width ? drag.originalHeight.map { CGFloat($0) } : size.height, final: false)
            return
        }
        if let drag = routeDrag {
            let point = viewToWorld(convert(event.locationInWindow, from: nil))
            if drag.type == .free {
                routeDragWaypoints = drag.seedWaypoints
                if routeDragWaypoints.indices.contains(drag.index) {
                    routeDragWaypoints[drag.index] = MapPoint(x: drag.seedWaypoints[drag.index].x + point.x - drag.origin.x,
                                                            y: drag.seedWaypoints[drag.index].y + point.y - drag.origin.y)
                }
                if let connection = board?.connections.first(where: { $0.id == drag.id }),
                   drag.seedWaypoints.indices.contains(drag.index), routeDragWaypoints.indices.contains(drag.index) {
                    let prior = drag.seedWaypoints[drag.index], latest = routeDragWaypoints[drag.index]
                    let preview = drag.bounds == nodeBounds ? ObstacleRouter.freePreviewPath(path: drag.path,
                        from: CGPoint(x: prior.x, y: prior.y), to: CGPoint(x: latest.x, y: latest.y),
                        obstacles: Array(cardBounds.values), clearance: CGFloat(connection.appearance.width / 2)) : nil
                    freeDragNeedsRouting = preview == nil
                    if let preview {
                        routeDragRenderedPreview = preview; routeDragPreviewBounds = nodeBounds
                        routeDragPreviewFreeGuides = routeDragWaypoints; pendingFreeDragRoute = nil
                    }
                    else { requestFreeDragRoute(connection, drag: drag) }
                }
                actions?.freeRouteChanged(drag.id, routeDragWaypoints, false)
            } else if let aPort = drag.aPort, let bPort = drag.bPort {
                routeDragWaypoints = PolylineEditing.movedWaypoints(points: drag.points, segmentIndex: drag.index,
                    delta: CGPoint(x: point.x - drag.origin.x, y: point.y - drag.origin.y), sourcePort: aPort, targetPort: bPort)
                routeDragPreview = [drag.points[0]] + routeDragWaypoints.map { CGPoint(x: $0.x, y: $0.y) } + [drag.points[drag.points.count - 1]]
                if let connection = board?.connections.first(where: { $0.id == drag.id }), let preview = routeDragPreview {
                    routeDragRenderedPreview = ObstacleRouter.anchoredPreviewPath(points: preview, style: connection.style,
                                                                                  obstacles: Array(cardBounds.values))
                    routeDragPreviewBounds = nodeBounds
                }
                actions?.routeChanged(drag.id, routeDragWaypoints, false)
            }
            invalidateCanvas()
            return
        }
        guard sourceCardID != nil else { return }
        let point = viewToWorld(convert(event.locationInWindow, from: nil))
        let hit = port(at: point, targetOnly: true)
        targetCardID = newConnectionType == .free ? hit?.0 ?? node(at: point) : hit?.0
        if targetCardID == sourceCardID { targetCardID = nil }
        targetPort = newConnectionType == .free ? nil : hit?.1
        previewPoint = hit.flatMap { portPoint(for: $0.0, port: $0.1) } ?? point
        invalidateCanvas()
    }
    override func mouseUp(with event: NSEvent) {
        alignmentGuides = []; invalidateCanvas()
        if let click = connectionClick {
            connectionClick = nil
            let point = event.locationInWindow
            if !click.didMove, hypot(point.x - click.pointer.x, point.y - click.pointer.y) <= CanvasMetrics.dragThreshold,
               selectedConnectionID == click.id, board?.connections.contains(where: { $0.id == click.id }) == true,
               !usesDirectEditing && editTrigger.opensInspector(clickCount: click.clickCount) {
                actions?.editConnection(click.id)
            }
            return
        }
        if panStartPoint != nil { endPan(); return }
        if selectionResizeDrag != nil { finishSelectionResize(save: true); return }
        if let ghost = ghostClick {
            ghostClick = nil
            let point = event.locationInWindow
            if !ghost.didMove, board?.id == ghost.boardID,
               hypot(point.x - ghost.pointer.x, point.y - ghost.pointer.y) < CanvasMetrics.dragThreshold {
                // Creation updates the store before SwiftUI applies the new
                // hit-test geometry. Do not activate that stale ghost again.
                ghostCreationPending = true
                hoveredNodeID = nil
                ghost.create()
                invalidateCanvas()
            }
            return
        }
        if elementDrag != nil { finishElementDrag(event); return }
        if let drag = marqueeDrag {
            marqueeDrag = nil
            let point = viewToWorld(convert(event.locationInWindow, from: nil))
            if !drag.didMove, !selectionContains(point) { finishSelectionFocus() }
            if !drag.didMove, drag.createsResource, drag.boardID == board?.id,
               hypot(point.x - drag.origin.x, point.y - drag.origin.y) * camera.zoom <= CanvasMetrics.dragThreshold {
                actions?.createResource?(MapPoint(x: point.x, y: point.y))
            }
            invalidateCanvas(); return
        }
        if let drag = frameDrag {
            if drag.didMove, let rectangle = frameBounds[drag.id] {
                if drag.axis != nil { actions?.resizeFrame(drag.id, Double(rectangle.width), Double(rectangle.height), true) }
                else { actions?.moveFrame(drag.id, MapPoint(x: rectangle.minX, y: rectangle.minY), true) }
            }
            frameDrag = nil; NSCursor.arrow.set(); invalidateCanvas(); return
        }
        if let drag = resizeDrag {
            if drag.didMove, let shell = cardBounds[drag.id] {
                actions?.resizeCard(drag.id, Double(shell.width),
                    drag.axis == .width ? drag.originalHeight : Double(shell.height), true)
            }
            resizeDrag = nil; invalidateCanvas(); return
        }
        if let drag = routeDrag {
            if drag.type == .free {
                let guides = PolylineEditing.normalizedFreeWaypoints(routeDragWaypoints)
                if routeDragPreviewBounds == nodeBounds, let preview = routeDragRenderedPreview,
                   let actualGuides = routeDragPreviewFreeGuides, var connection = board?.connections.first(where: { $0.id == drag.id }) {
                    connection.freeWaypoints = guides
                    let prior = board?.connections.first(where: { $0.id == drag.id }).map(ConnectionGeometry.init)
                    if renderedPaths[drag.id] != nil, routedBounds == nodeBounds, geometryMatches(connection) {
                        // A pause during the gesture may already have completed
                        // this exact route; the unchanged final callback will not
                        // schedule another solve to retire a newly created bridge.
                        committedFreePreview = nil
                    } else {
                        committedFreePreview = CommittedFreePreview(path: preview, geometry: ConnectionGeometry(connection), priorGeometry: prior, bounds: nodeBounds,
                            guides: PolylineEditing.normalizedFreeWaypoints(actualGuides))
                    }
                }
                actions?.freeRouteChanged(drag.id, guides, true)
            } else if let aPort = drag.aPort, let bPort = drag.bPort {
                let waypoints = routeDragPreview.map { PolylineEditing.normalizedWaypoints(points: $0, sourcePort: aPort, targetPort: bPort) } ?? drag.originalWaypoints
                actions?.routeChanged(drag.id, waypoints, true)
            }
            cancelFreeDragRouting()
            routeDrag = nil; routeDragWaypoints = []; routeDragPreview = nil; clearRoutePreview()
            invalidateCanvas(); return
        }
        let point = viewToWorld(convert(event.locationInWindow, from: nil))
        if finishFreeConnection(at: point) { return }
        if let source = sourceCardID, let sourcePort, let (target, targetPort) = port(at: point, targetOnly: true) {
            actions?.connect(source, sourcePort, target, targetPort); cancelConnection()
        } else if sourceCardID != nil { cancelConnection() }
    }
    override func otherMouseDown(with event: NSEvent) { finishSelectionResize(save: false); beginPan(event) }
    private func finishFreeConnection(at point: CGPoint) -> Bool {
        guard newConnectionType == .free, let sourceCardID,
              let target = port(at: point, targetOnly: true)?.0 ?? node(at: point), target != sourceCardID else { return false }
        actions?.connectFreely(sourceCardID, target)
        cancelConnection()
        return true
    }
    override func otherMouseDragged(with event: NSEvent) { continuePan(event) }
    override func otherMouseUp(with event: NSEvent) { endPan() }
    private func beginPan(_ event: NSEvent) {
        hoveredNodeID = nil
        panStartPoint = convert(event.locationInWindow, from: nil); panStartCenter = camera.center
        NSCursor.closedHand.push()
    }
    private func continuePan(_ event: NSEvent) {
        guard let start = panStartPoint, let original = panStartCenter else { return }
        let point = convert(event.locationInWindow, from: nil)
        camera.center = CGPoint(x: original.x - (point.x - start.x) / camera.zoom,
                                y: original.y - (point.y - start.y) / camera.zoom)
        repositionHosts(); reportViewport(); invalidateCanvas()
    }
    private func endPan() {
        if panStartPoint != nil { NSCursor.pop() }
        panStartPoint = nil; panStartCenter = nil
    }
    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            setZoom(camera.zoom * exp(event.scrollingDeltaY * 0.012), anchoredAt: convert(event.locationInWindow, from: nil))
        } else { panBy(viewDelta: CGPoint(x: event.scrollingDeltaX, y: event.scrollingDeltaY)) }
    }
    override func magnify(with event: NSEvent) {
        setZoom(camera.zoom * (1 + event.magnification), anchoredAt: convert(event.locationInWindow, from: nil))
    }

    func handleCardClick(_ id: UUID, event: NSEvent, allowsEditing: Bool = true) -> Bool {
        if sourceCardID != nil { return true }
        beginElementDrag(id, event: event, allowsEditing: allowsEditing)
        return false
    }
    func moveHostedCard(_ id: UUID, to point: CGPoint, final: Bool) {
        guard point.x.isFinite, point.y.isFinite else { return }
        if var world = cardBounds[id], let host = hosts[id] {
            let delta = CGPoint(x: point.x - world.minX, y: point.y - world.minY)
            world.origin = point; cardBounds[id] = world; host.frame = viewRect(for: world)
            if var details = detailsBounds[id] {
                details.origin.x += delta.x; details.origin.y += delta.y
                detailsBounds[id] = details; detailHosts[id]?.frame = viewRect(for: details)
            }
            fullCardBounds[id] = detailsBounds[id].map { world.union($0) } ?? world
            updateDragHandle(cardID: id); scheduleRoutes(); invalidateCanvas()
        }
        actions?.moveCard(id, MapPoint(x: point.x, y: point.y), final)
    }
    func resizeHostedCard(_ id: UUID, width: CGFloat, height: CGFloat?, final: Bool,
                          automaticallySizesWidth: Bool? = nil, notify: Bool = true) {
        guard width.isFinite, height?.isFinite != false, var liveBoard = board,
              let index = liveBoard.cards.firstIndex(where: { $0.id == id }), let actions else { return }
        let card = liveBoard.cards[index]
        let boundedWidth = min(CGFloat(ClueCard.widthRange.upperBound), max(CanvasMetrics.minimumDraggedExtent, width))
        let boundedHeight = height.map { min(CGFloat(ClueCard.heightRange.upperBound), max(ClueCardGeometry.minimumHeight(card), $0)) }
        if let automaticallySizesWidth {
            liveBoard.cards[index].width = Double(boundedWidth)
            liveBoard.cards[index].automaticallySizesWidth = automaticallySizesWidth
        } else if abs(boundedWidth - ClueCardGeometry.displayWidth(for: card)) > 0.001 {
            liveBoard.cards[index].width = Double(boundedWidth)
            liveBoard.cards[index].automaticallySizesWidth = false
        }
        liveBoard.cards[index].height = boundedHeight.map(Double.init)
        board = liveBoard
        synchronizeHosts(MapCanvasView(board: liveBoard, selectedCardID: selectedCardID,
            selectedConnectionID: selectedConnectionID, actions: actions, cardContent: contentFactory,
            newConnectionType: newConnectionType, selectedElementIDs: selectedElementIDs, editTrigger: editTrigger,
            usesInspectorEditing: usesInspectorEditing))
        scheduleRoutes(); invalidateCanvas()
        if notify { actions.resizeCard(id, Double(boundedWidth), boundedHeight.map(Double.init), final) }
    }
    private func cancelConnection() {
        sourceCardID = nil; sourcePort = nil; previewPoint = nil; targetCardID = nil; targetPort = nil; invalidateCanvas()
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, inlineTextSession != nil { finishEditingTextFrame(save: false); return }
        if event.keyCode == 49 { spacePressed = true; NSCursor.openHand.set(); return }
        if event.keyCode == 53 {
            alignmentGuides = []
            finishSelectionResize(save: false)
            ghostClick = nil
            linkedGhostOriginID = nil
            connectionClick = nil
            if let drag = elementDrag { elementDrag = nil; moveHostedElements(drag.positions, final: true) }
            if let drag = marqueeDrag { marqueeDrag = nil; setSelection(drag.previousSelection) }
            hoveredNodeID = nil
            cancelFreeDragRouting(); committedFreePreview = nil
            if let drag = frameDrag {
                if drag.axis != nil { resizeHostedFrame(drag.id, width: drag.original.width, height: drag.original.height, final: true) }
                else { moveHostedFrame(drag.id, to: drag.original.origin, final: true) }
            }
            frameDrag = nil
            if let drag = routeDrag {
                if drag.type == .free { actions?.freeRouteChanged(drag.id, drag.originalWaypoints, true) }
                else { actions?.routeChanged(drag.id, drag.originalWaypoints, true) }
            }
            if let drag = resizeDrag {
                let cancel = actions?.cancelCardResize
                resizeHostedCard(drag.id, width: CGFloat(drag.originalWidth), height: drag.originalHeight.map { CGFloat($0) }, final: true,
                                 automaticallySizesWidth: drag.originalAutomaticallySizesWidth, notify: cancel == nil)
                cancel?(drag.id)
            }
            resizeDrag = nil
            routeDrag = nil; routeDragPreview = nil; clearRoutePreview(); routeDragWaypoints = []
            cancelConnection(); return
        }
        if event.keyCode == 51 || event.keyCode == 117 { finishSelectionResize(save: false); actions?.deleteSelection(); return }
        super.keyDown(with: event)
    }
    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 { spacePressed = false; NSCursor.arrow.set(); return }
        super.keyUp(with: event)
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.command) else { return super.performKeyEquivalent(with: event) }
        if window?.firstResponder is NSTextView { return super.performKeyEquivalent(with: event) }
        if event.charactersIgnoringModifiers?.lowercased() == "z" { finishSelectionResize(save: false) }
        if event.charactersIgnoringModifiers?.lowercased() == "v" { paste(nil); return true }
        if event.charactersIgnoringModifiers?.lowercased() == "c", !selectedElementIDs.isEmpty {
            copy(nil); return true
        }
        return super.performKeyEquivalent(with: event)
    }
    @objc func paste(_ sender: Any?) { actions?.paste(visibleWorldCenter) }
    @objc func copy(_ sender: Any?) { actions?.copySelection?() }
    override func menu(for event: NSEvent) -> NSMenu? {
        contextPoint = viewToWorld(convert(event.locationInWindow, from: nil))
        if let id = node(at: contextPoint),
           board?.frames.first(where: { $0.id == id && (usesInspectorEditing || $0.shape == .text) }) != nil,
           editTrigger == .rightClick, !event.modifierFlags.contains(.option) {
            if usesDirectEditing { return frameContextMenu(frameID: id) }
            if !selectedElementIDs.contains(id) { selectNode(id) }
            if selectedElementIDs.count == 1 {
                if usesInspectorEditing { actions?.editFrame(id) }
                else { beginEditingTextFrame(id) }
                return nil
            }
        }
        if let id = card(at: contextPoint), !usesDirectEditing, editTrigger == .rightClick, !event.modifierFlags.contains(.option) {
            if !selectedElementIDs.contains(id) { selectNode(id) }
            if selectedElementIDs.count == 1 { actions?.editCard(id); return nil }
        }
        if let frameID = frame(at: contextPoint) { return frameContextMenu(frameID: frameID) }
        if card(at: contextPoint) == nil, let edge = connection(at: contextPoint) {
            selectedFrameID = nil; actions?.selectFrame(nil)
            selectedCardID = nil; selectedConnectionID = edge; selectedElementIDs = []
            actions?.selectConnection(edge)
            if !usesDirectEditing, usesInspectorEditing, editTrigger == .rightClick, !event.modifierFlags.contains(.option) {
                actions?.editConnection(edge)
                return nil
            }
            let menu = NSMenu()
            addMenuItem(usesDirectEditing ? "Open properties" : "Edit connection…", action: #selector(contextEditConnection), to: menu)
            addMenuItem("Delete connection", action: #selector(contextDelete), to: menu)
            return menu
        }
        return contextMenu(cardID: card(at: contextPoint))
    }
    func contextMenu(cardID: UUID?) -> NSMenu {
        let menu = NSMenu()
        if let cardID {
            if !selectedElementIDs.contains(cardID) { selectNode(cardID) }
            selectedCardID = cardID; selectedFrameID = nil
            addMenuItem("Edit card…", action: #selector(contextEdit), to: menu)
            if usesDirectEditing { addMenuItem("Open properties", action: #selector(contextInspectCard), to: menu) }
            if let card = board?.cards.first(where: { $0.id == cardID }), ClueCardGeometry.hasDetails(card) {
                addMenuItem("Expand / collapse details", action: #selector(contextToggleDetails), to: menu)
            }
            appendSelectionCommands(to: menu)
            menu.addItem(.separator()); addMenuItem(selectedElementIDs.count > 1 ? "Delete selection" : "Delete card", action: #selector(contextDelete), to: menu)
        } else {
            addMenuItem("New card here", action: #selector(contextNew), to: menu)
            addMenuItem("New frame here", action: #selector(contextNewFrame), to: menu)
            addMenuItem("Paste", action: #selector(contextPaste), to: menu)
            if selectedElementIDs.count > 1 { appendSelectionCommands(to: menu) }
        }
        return menu
    }
    private func frameContextMenu(frameID: UUID) -> NSMenu {
        if !selectedElementIDs.contains(frameID) { selectFrame(frameID) }
        selectedFrameID = frameID; selectedCardID = nil
        let menu = NSMenu()
        let frame = board?.frames.first(where: { $0.id == frameID })
        let isText = frame?.shape == .text
        addMenuItem(usesDirectEditing ? "Open properties" : isText ? "Edit text…" : "Edit frame…", action: #selector(contextEditFrame), to: menu)
        if frame?.shape == .roundedRectangle, frame?.fillColor != nil, actions?.convertFrameToCard != nil {
            addMenuItem("Convert to Card", action: #selector(contextConvertFrameToCard), to: menu)
        }
        appendSelectionCommands(to: menu)
        menu.addItem(.separator()); addMenuItem(selectedElementIDs.count > 1 ? "Delete selection" : isText ? "Delete text" : "Delete frame", action: #selector(contextDelete), to: menu)
        return menu
    }
    private func appendSelectionCommands(to menu: NSMenu) {
        addMenuItem("Copy", action: #selector(copy(_:)), to: menu)
        menu.addItem(.separator())
        if selectedElementIDs.count > 1, actions?.groupSelection != nil {
            addMenuItem("Group", action: #selector(contextGroup), to: menu)
        }
        if board?.groups.contains(where: { !Set($0.memberIDs).isDisjoint(with: selectedElementIDs) }) == true,
           actions?.ungroupSelection != nil { addMenuItem("Ungroup", action: #selector(contextUngroup), to: menu) }
        if actions?.changeLayer != nil {
            addMenuItem("Bring to Front", action: #selector(contextFront), to: menu)
            addMenuItem("Send to Back", action: #selector(contextBack), to: menu)
            addMenuItem("Bring Forward", action: #selector(contextForward), to: menu)
            addMenuItem("Send Backward", action: #selector(contextBackward), to: menu)
        }
    }
    @objc private func contextGroup() { actions?.groupSelection?() }
    @objc private func contextUngroup() { actions?.ungroupSelection?() }
    @objc private func contextFront() { actions?.changeLayer?(.bringToFront) }
    @objc private func contextBack() { actions?.changeLayer?(.sendToBack) }
    @objc private func contextForward() { actions?.changeLayer?(.bringForward) }
    @objc private func contextBackward() { actions?.changeLayer?(.sendBackward) }
    private func addMenuItem(_ title: String, action: Selector, to menu: NSMenu) {
        let item = NSMenuItem(title: L10n.text(title), action: action, keyEquivalent: ""); item.target = self; menu.addItem(item)
    }
    @objc private func contextNew() { actions?.newCard(MapPoint(x: contextPoint.x, y: contextPoint.y)) }
    @objc private func contextNewFrame() { actions?.newFrame(MapPoint(x: contextPoint.x, y: contextPoint.y)) }
    @objc private func contextEditFrame() {
        guard let selectedFrameID else { return }
        if !usesInspectorEditing, board?.frames.first(where: { $0.id == selectedFrameID })?.shape == .text { beginEditingTextFrame(selectedFrameID) }
        else { actions?.editFrame(selectedFrameID) }
    }
    @objc private func contextConvertFrameToCard() {
        guard let selectedFrameID else { return }
        actions?.convertFrameToCard?(selectedFrameID)
    }
    @objc private func contextPaste() { actions?.paste(MapPoint(x: contextPoint.x, y: contextPoint.y)) }
    @objc private func contextDelete() { actions?.deleteSelection() }
    @objc private func contextEdit() { if let selectedCardID { actions?.editCard(selectedCardID) } }
    @objc private func contextInspectCard() { if let selectedCardID { actions?.inspectCard?(selectedCardID) } }
    @objc private func contextEditConnection() { if let selectedConnectionID { actions?.editConnection(selectedConnectionID) } }
    @objc private func contextToggleDetails() { if let selectedCardID { actions?.toggleDetails(selectedCardID) } }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { imageURLs(from: sender).isEmpty ? [] : .copy }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { draggingEntered(sender) }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = imageURLs(from: sender); guard !urls.isEmpty else { return false }
        let point = viewToWorld(convert(sender.draggingLocation, from: nil))
        actions?.dropFiles(urls, MapPoint(x: point.x, y: point.y), card(at: point)); return true
    }
    private func imageURLs(from sender: NSDraggingInfo) -> [URL] {
        (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }
}

@MainActor
private final class ClueCardHostView: NSHostingView<AnyView> {
    weak var canvas: ClueCanvasDocumentView?
    var visualCard: ClueCard {
        didSet { layer?.masksToBounds = visualCard.width < Double(MapTheme.cardPadding * 2) }
    }
    var renderScale: CGFloat
    let section: ClueMapCardSection
    private var sizeUpdateScheduled = false
    init(card: ClueCard, renderScale: CGFloat, section: ClueMapCardSection, rootView: AnyView) {
        visualCard = card; self.renderScale = renderScale; self.section = section
        super.init(rootView: rootView); sizingOptions = [.intrinsicContentSize]
        wantsLayer = true; layer?.masksToBounds = card.width < Double(MapTheme.cardPadding * 2)
        setAccessibilityIdentifier(section == .details ? "clue-card-details-\(card.id.uuidString)" : "clue-card-\(card.id.uuidString)")
        registerForDraggedTypes([.fileURL])
    }
    required init(rootView: AnyView) {
        visualCard = ClueCard(header: ""); renderScale = 1; section = .shell; super.init(rootView: rootView)
    }
    @MainActor required dynamic init?(coder aDecoder: NSCoder) { nil }
    override func layout() {
        super.layout()
        guard !sizeUpdateScheduled else { return }
        sizeUpdateScheduled = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.sizeUpdateScheduled = false; self.canvas?.hostSizeChanged(cardID: self.visualCard.id, section: self.section)
        }
    }
    override func mouseDown(with event: NSEvent) {
        canvas?.mouseDown(with: event)
    }
    override func mouseDragged(with event: NSEvent) {
        canvas?.mouseDragged(with: event)
    }
    override func mouseUp(with event: NSEvent) {
        canvas?.mouseUp(with: event)
    }
    override func scrollWheel(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        var node = super.hitTest(convert(point, to: superview))
        while let view = node, view !== self {
            if let scroll = view as? NSScrollView, (scroll.documentView?.bounds.height ?? 0) > scroll.contentView.bounds.height + 1 {
                scroll.scrollWheel(with: event); return
            }
            node = view.superview
        }
        canvas?.scrollWheel(with: event)
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden else { return nil }
        let local = convert(point, from: superview)
        if bounds.contains(local), let button = disclosureButton(in: self) {
            let buttonPoint = button.convert(local, from: self)
            if button.bounds.contains(buttonPoint), !button.isHidden, button.isEnabled { return button }
        }
        let hit = super.hitTest(point)
        guard bounds.contains(local) else { return hit }
        var candidate = hit
        while let view = candidate, view !== self {
            if view is NSControl || view is AVPlayerView || view.accessibilityRole() == .button { return hit }
            candidate = view.superview
        }
        return self
    }
    private func disclosureButton(in view: NSView) -> NSButton? {
        if let button = view as? NSButton, button.identifier?.rawValue == "clue-map-disclosure-\(visualCard.id.uuidString)" { return button }
        for child in view.subviews { if let button = disclosureButton(in: child) { return button } }
        return nil
    }
    override func menu(for event: NSEvent) -> NSMenu? { canvas?.menu(for: event) }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let canvas else { return false }
        let urls = (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        guard !urls.isEmpty else { return false }
        let point = canvas.viewToWorld(canvas.convert(sender.draggingLocation, from: nil))
        canvas.actions?.dropFiles(urls, MapPoint(x: point.x, y: point.y), visualCard.id); return true
    }
}

/// Draws edge-centered dots above card hosts without blocking card controls.
/// The canvas owns hit testing, so the entire visible circle initiates a drag.
@MainActor
private final class CanvasPortOverlayView: NSView {
    weak var canvas: ClueCanvasDocumentView?
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { canvas?.drawConnectionHandles() }
}

/// Transparent native layers let shapes appear above or below hosted cards.
/// The canvas resolves hit order so hollow interiors remain pass-through.
@MainActor
private final class CanvasFrameView: NSView {
    let frameID: UUID
    weak var canvas: ClueCanvasDocumentView?
    init(frameID: UUID) {
        self.frameID = frameID; super.init(frame: .zero)
        setAccessibilityIdentifier("clue-frame-" + frameID.uuidString)
        setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { canvas?.drawFrame(frameID) }
}

@MainActor
private final class CardDragHandleView: NSView {
    weak var canvas: ClueCanvasDocumentView?
    let cardID: UUID
    init(cardID: UUID) {
        self.cardID = cardID; super.init(frame: .zero)
        setAccessibilityIdentifier("clue-card-drag-\(cardID.uuidString)")
        setAccessibilityLabel(L10n.text("Drag card")); setAccessibilityRole(.group)
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override func mouseDown(with event: NSEvent) {
        canvas?.mouseDown(with: event)
    }
    override func mouseDragged(with event: NSEvent) {
        canvas?.mouseDragged(with: event)
    }
    override func mouseUp(with event: NSEvent) {
        canvas?.mouseUp(with: event)
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func menu(for event: NSEvent) -> NSMenu? { canvas?.menu(for: event) }
}
