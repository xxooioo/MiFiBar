import AppKit
import SwiftUI

/// Scroll container with a thin, Magpie-style right-edge overlay scrollbar that NEVER reserves layout width.
/// Content width stays locked at the full container width (`380 pt` -> `348 pt` cards with `16 pt` symmetric margins)
/// regardless of whether the page overflows or whether macOS `AppleShowScrollBars` / external mouse uses `.legacy`.
struct MagpieScrollView<Content: View>: View {
    @Environment(\.magpieTheme) private var theme
    @StateObject private var bridge = ScrollBridge()
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            content
                .background(
                    ScrollViewIntrospector(bridge: bridge)
                        .frame(width: 0, height: 0)
                )
        }
        .overlay(alignment: .trailing) {
            MagpieOverlayBarRepresentable(bridge: bridge, isDark: theme.isDark)
                .frame(width: 11)
                .frame(maxHeight: .infinity)
        }
    }
}

// MARK: - Bridge Between Underlying NSScrollView and Thin Overlay Bar

@MainActor
private final class ScrollBridge: ObservableObject {
    weak var scrollView: NSScrollView?
    weak var observedDocumentView: NSView?
    weak var barView: MagpieOverlayScrollBarView?
    private var scrollObservers: [NSObjectProtocol] = []
    private var docObserver: NSObjectProtocol?

    deinit {
        for token in scrollObservers {
            NotificationCenter.default.removeObserver(token)
        }
        if let docToken = docObserver {
            NotificationCenter.default.removeObserver(docToken)
        }
    }

    func attach(scrollView sv: NSScrollView) {
        guard scrollView !== sv else {
            observeDocumentViewIfNeeded(sv.documentView)
            refreshMetrics()
            return
        }
        detachObservers()
        scrollView = sv

        // Guarantee native AppKit scrollers stay off and reserve 0 pt even if system scroller preferences change.
        sv.hasVerticalScroller = false
        sv.hasHorizontalScroller = false
        sv.scrollerStyle = .overlay

        let clipView = sv.contentView
        clipView.postsBoundsChangedNotifications = true
        clipView.postsFrameChangedNotifications = true
        sv.postsFrameChangedNotifications = true

        let nc = NotificationCenter.default
        scrollObservers.append(
            nc.addObserver(forName: NSView.boundsDidChangeNotification, object: clipView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshMetrics() }
            }
        )
        scrollObservers.append(
            nc.addObserver(forName: NSView.frameDidChangeNotification, object: clipView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshMetrics() }
            }
        )
        scrollObservers.append(
            nc.addObserver(forName: NSView.frameDidChangeNotification, object: sv, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshMetrics() }
            }
        )
        observeDocumentViewIfNeeded(sv.documentView)

        barView?.scrollView = sv
        refreshMetrics()
    }

    private func observeDocumentViewIfNeeded(_ docView: NSView?) {
        guard observedDocumentView !== docView else { return }
        if let docToken = docObserver {
            NotificationCenter.default.removeObserver(docToken)
            docObserver = nil
        }
        observedDocumentView = docView
        guard let docView else { return }
        docView.postsFrameChangedNotifications = true
        docObserver = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification,
            object: docView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshMetrics() }
        }
    }

    func attach(bar: MagpieOverlayScrollBarView) {
        barView = bar
        bar.scrollView = scrollView
        refreshMetrics()
    }

    func refreshMetrics() {
        guard let sv = scrollView, let bar = barView else { return }
        if sv.hasVerticalScroller {
            sv.hasVerticalScroller = false
        }
        observeDocumentViewIfNeeded(sv.documentView)
        let clipBounds = sv.contentView.bounds
        let viewHeight = clipBounds.height
        let docHeight = sv.documentView?.frame.height ?? 0
        let rawOffsetY: CGFloat
        if sv.contentView.isFlipped {
            rawOffsetY = clipBounds.origin.y
        } else {
            rawOffsetY = max(0, docHeight - viewHeight - clipBounds.origin.y)
        }
        bar.updateMetrics(viewportHeight: viewHeight, documentHeight: docHeight, offsetY: rawOffsetY)
    }

    private func detachObservers() {
        for token in scrollObservers {
            NotificationCenter.default.removeObserver(token)
        }
        scrollObservers.removeAll()
        if let docToken = docObserver {
            NotificationCenter.default.removeObserver(docToken)
            docObserver = nil
        }
        observedDocumentView = nil
    }
}

private struct ScrollViewIntrospector: NSViewRepresentable {
    let bridge: ScrollBridge

    func makeNSView(context: Context) -> IntrospectorProbeView {
        let view = IntrospectorProbeView()
        view.bridge = bridge
        return view
    }

    func updateNSView(_ nsView: IntrospectorProbeView, context: Context) {
        nsView.bridge = bridge
        if let sv = nsView.enclosingScrollView,
           (bridge.scrollView !== sv || bridge.observedDocumentView !== sv.documentView) {
            bridge.attach(scrollView: sv)
        }
    }

    final class IntrospectorProbeView: NSView {
        weak var bridge: ScrollBridge?

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            resolveScrollView()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            resolveScrollView()
            DispatchQueue.main.async { [weak self] in
                self?.resolveScrollView()
            }
        }

        func resolveScrollView() {
            if let sv = enclosingScrollView {
                bridge?.attach(scrollView: sv)
            }
        }
    }
}

private struct MagpieOverlayBarRepresentable: NSViewRepresentable {
    let bridge: ScrollBridge
    let isDark: Bool

    func makeNSView(context: Context) -> MagpieOverlayScrollBarView {
        let bar = MagpieOverlayScrollBarView()
        bar.isDark = isDark
        bridge.attach(bar: bar)
        return bar
    }

    func updateNSView(_ nsView: MagpieOverlayScrollBarView, context: Context) {
        if nsView.isDark != isDark {
            nsView.isDark = isDark
            nsView.needsDisplay = true
        }
        if bridge.barView !== nsView || nsView.scrollView !== bridge.scrollView {
            bridge.attach(bar: nsView)
        }
    }
}

// MARK: - AppKit Thin Overlay Scrollbar View (Zero Layout Impact, Wheel Pass-Through & Draggable)

@MainActor
final class MagpieOverlayScrollBarView: NSView {
    weak var scrollView: NSScrollView?
    var isDark: Bool = false

    private var viewportHeight: CGFloat = 0
    private var documentHeight: CGFloat = 0
    private var offsetY: CGFloat = 0

    private var isHovering: Bool = false
    private var isDragging: Bool = false
    private var dragGrabOffsetInThumb: CGFloat = 0
    private var trackingAreaRef: NSTrackingArea?

    private let topInset: CGFloat = 2.0
    private let bottomInset: CGFloat = 4.0
    private let trailingInset: CGFloat = 3.5

    override var isFlipped: Bool { true }

    private var isScrollable: Bool {
        viewportHeight > 16.0 && documentHeight > viewportHeight + 1.0
    }

    func updateMetrics(viewportHeight: CGFloat, documentHeight: CGFloat, offsetY: CGFloat) {
        if abs(self.viewportHeight - viewportHeight) < 0.25,
           abs(self.documentHeight - documentHeight) < 0.25,
           abs(self.offsetY - offsetY) < 0.25 {
            return
        }
        self.viewportHeight = viewportHeight
        self.documentHeight = documentHeight
        self.offsetY = offsetY
        needsDisplay = true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard isScrollable else { return nil }
        return super.hitTest(point)
    }

    override func scrollWheel(with event: NSEvent) {
        if let sv = scrollView {
            sv.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovering = true
        if isScrollable { needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) {
        isHovering = false
        if !isDragging { needsDisplay = true }
    }

    override func mouseDown(with event: NSEvent) {
        guard isScrollable, let geo = computeThumbGeometry() else { return }
        let loc = convert(event.locationInWindow, from: nil)
        isDragging = true
        if loc.y >= geo.thumbTop && loc.y <= geo.thumbTop + geo.thumbHeight {
            dragGrabOffsetInThumb = loc.y - geo.thumbTop
        } else {
            // Clicking empty track centers thumb around clicked point and scrolls immediately
            dragGrabOffsetInThumb = geo.thumbHeight * 0.5
            scrollToThumbTop(loc.y - dragGrabOffsetInThumb, geometry: geo)
        }
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging, isScrollable, let geo = computeThumbGeometry() else { return }
        let loc = convert(event.locationInWindow, from: nil)
        scrollToThumbTop(loc.y - dragGrabOffsetInThumb, geometry: geo)
    }

    override func mouseUp(with event: NSEvent) {
        if isDragging {
            isDragging = false
            needsDisplay = true
        }
    }

    private func scrollToThumbTop(_ proposedTop: CGFloat, geometry geo: ThumbGeometry) {
        guard let sv = scrollView, geo.maxThumbTravel > 0.5 else { return }
        let clampedTravel = min(geo.maxThumbTravel, max(0, proposedTop - topInset))
        let fraction = clampedTravel / geo.maxThumbTravel
        let maxContentOffset = max(0, documentHeight - viewportHeight)
        let targetY: CGFloat
        if sv.contentView.isFlipped {
            targetY = fraction * maxContentOffset
        } else {
            targetY = (1.0 - fraction) * maxContentOffset
        }
        sv.contentView.scroll(to: NSPoint(x: 0, y: targetY))
        sv.reflectScrolledClipView(sv.contentView)
    }

    private struct ThumbGeometry {
        var thumbTop: CGFloat
        var thumbHeight: CGFloat
        var maxThumbTravel: CGFloat
    }

    private func computeThumbGeometry() -> ThumbGeometry? {
        guard isScrollable else { return nil }
        let trackHeight = max(0, bounds.height - topInset - bottomInset)
        guard trackHeight > 12 else { return nil }

        let maxOffset = max(1, documentHeight - viewportHeight)
        let overscroll: CGFloat
        if offsetY < 0 {
            overscroll = -offsetY
        } else if offsetY > maxOffset {
            overscroll = offsetY - maxOffset
        } else {
            overscroll = 0
        }

        let baseThumb = max(28.0, min(trackHeight, trackHeight * (viewportHeight / documentHeight)))
        let shrunkThumb = max(18.0, min(trackHeight, baseThumb - overscroll * 0.45))
        let travel = max(0, trackHeight - shrunkThumb)
        let clampedFraction = min(1.0, max(0.0, offsetY / maxOffset))
        let top = topInset + travel * clampedFraction
        return ThumbGeometry(thumbTop: top, thumbHeight: shrunkThumb, maxThumbTravel: travel)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let geo = computeThumbGeometry() else { return }
        let active = isHovering || isDragging
        let thumbWidth: CGFloat = active ? 4.5 : 3.5
        let x = max(0, bounds.width - trailingInset - thumbWidth)
        let rect = NSRect(x: x, y: geo.thumbTop, width: thumbWidth, height: geo.thumbHeight)

        let alpha: CGFloat = active ? 0.68 : (isDark ? 0.40 : 0.45)
        let baseColor = isDark
            ? NSColor(srgbRed: 0.61, green: 0.64, blue: 0.69, alpha: alpha)
            : NSColor(srgbRed: 0.42, green: 0.45, blue: 0.50, alpha: alpha)

        baseColor.setFill()
        let path = NSBezierPath(roundedRect: rect, xRadius: thumbWidth * 0.5, yRadius: thumbWidth * 0.5)
        path.fill()
    }
}

// MARK: - Thin Overlay NSScroller for Embedded AppKit NSTextView (SMS Editor)

final class MagpieThinOverlayScroller: NSScroller {
    var isDark: Bool = false

    override class var isCompatibleWithOverlayScrollers: Bool { true }

    override class func scrollerWidth(
        for controlSize: NSControl.ControlSize,
        scrollerStyle: NSScroller.Style
    ) -> CGFloat {
        8
    }

    override var scrollerStyle: NSScroller.Style {
        get { .overlay }
        set { super.scrollerStyle = .overlay }
    }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {
        // Transparent slot: never draw legacy track background.
    }

    override func drawKnob() {
        let knobRect = rect(for: .knob)
        guard knobRect.height > 4 else { return }
        let width: CGFloat = 3.0
        let drawRect = NSRect(
            x: knobRect.maxX - width - 2.0,
            y: knobRect.minY + 1.0,
            width: width,
            height: max(4, knobRect.height - 2.0)
        )
        let color = isDark
            ? NSColor(srgbRed: 0.61, green: 0.64, blue: 0.69, alpha: 0.42)
            : NSColor(srgbRed: 0.42, green: 0.45, blue: 0.50, alpha: 0.45)
        color.setFill()
        NSBezierPath(roundedRect: drawRect, xRadius: width * 0.5, yRadius: width * 0.5).fill()
    }
}
