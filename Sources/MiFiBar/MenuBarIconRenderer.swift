import AppKit
import SwiftUI

enum MenuBarIconRenderer {
    /// Renders an iPhone-style 4-bar stepped monochrome template image for NSStatusBarButton.
    static func makeStatusBarImage(activeBars: Int, isOnline: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 14)
        let clampedBars = max(0, min(4, activeBars))
        let image = NSImage(size: size, flipped: false) { _ in
            let specs: [(x: CGFloat, height: CGFloat)] = [
                (1.5, 3.5),
                (5.6, 6.2),
                (9.7, 9.0),
                (13.8, 12.0),
            ]
            let bottomY: CGFloat = 1.0
            let barWidth: CGFloat = 2.7

            for (index, spec) in specs.enumerated() {
                let rect = NSRect(x: spec.x, y: bottomY, width: barWidth, height: spec.height)
                let path = NSBezierPath(roundedRect: rect, xRadius: 1.0, yRadius: 1.0)
                let alpha: CGFloat
                if !isOnline {
                    alpha = index < 2 ? 0.45 : 0.22
                } else {
                    alpha = index < clampedBars ? 1.0 : 0.28
                }
                NSColor.black.withAlphaComponent(alpha).setFill()
                path.fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = isOnline ? "MiFiBar 信号 \(clampedBars) 格" : "MiFiBar 未连接"
        return image
    }
}

/// SwiftUI stepped 4-bar cellular signal icon.
struct SteppedSignalBarsIcon: View {
    var activeBars: Int = 4
    var isOffline: Bool = false
    var color: Color

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let scaleX = w / 18.0
            let scaleY = h / 14.0
            let specs: [(x: CGFloat, yTop: CGFloat, height: CGFloat)] = [
                (1.5, 9.5, 3.5),
                (5.6, 6.8, 6.2),
                (9.7, 4.0, 9.0),
                (13.8, 1.0, 12.0),
            ]

            ZStack(alignment: .topLeading) {
                ForEach(0..<4, id: \.self) { idx in
                    let s = specs[idx]
                    let opacity: Double = {
                        if isOffline {
                            return idx < 2 ? 1.0 : 0.28
                        }
                        return idx < max(0, min(4, activeBars)) ? 1.0 : 0.28
                    }()

                    RoundedRectangle(cornerRadius: max(0.8, 1.0 * min(scaleX, scaleY)), style: .continuous)
                        .fill(color.opacity(opacity))
                        .frame(width: 2.7 * scaleX, height: s.height * scaleY)
                        .offset(x: s.x * scaleX, y: s.yTop * scaleY)
                }
            }
        }
    }
}
