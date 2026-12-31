import AppKit
import QuartzCore
import SnapCore

/// Owns one transparent, click-through overlay window per screen and paints
/// the latest overlay scene into them.
final class OverlayController {
    private var panels: [OverlayPanel] = []
    private var views: [OverlayView] = []
    private var screenObserver: NSObjectProtocol?
    private var currentScene: OverlayScene = .empty

    init() {
        rebuild()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.rebuild()
        }
    }

    deinit {
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
        }
        for panel in panels {
            panel.orderOut(nil)
            panel.close()
        }
    }

    private func rebuild() {
        for panel in panels {
            panel.orderOut(nil)
            panel.close()
        }
        panels = []
        views = []

        for screen in NSScreen.screens {
            let frame = screen.frame
            let panel = OverlayPanel(
                contentRect: frame,
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.setFrame(frame, display: false)
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)))
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.isMovable = false
            panel.isMovableByWindowBackground = false
            panel.isFloatingPanel = true
            panel.becomesKeyOnlyIfNeeded = true
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            panel.animationBehavior = .none

            let view = OverlayView(frame: CGRect(origin: .zero, size: frame.size))
            view.autoresizingMask = [.width, .height]
            panel.contentView = view
            panels.append(panel)
            views.append(view)
        }
        apply(currentScene)
    }

    func apply(_ scene: OverlayScene) {
        currentScene = scene
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        for (panel, view) in zip(panels, views) {
            view.apply(scene: scene, screenFrame: panel.frame, primaryHeight: primaryHeight)
            if scene.isEmpty {
                if panel.isVisible {
                    panel.orderOut(nil)
                }
            } else if !panel.isVisible {
                panel.orderFrontRegardless()
            }
        }
    }
}

final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class OverlayView: NSView {
    private let slotCount: Int
    private var underlayLayers: [CAShapeLayer] = []
    private var highlightLayers: [CAShapeLayer] = []
    private var curveLayers: [CAShapeLayer] = []
    private let anchorLayer = CAShapeLayer()

    init(frame: CGRect, slotCount: Int = 5) {
        self.slotCount = slotCount
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = CGColor.clear
        layer?.masksToBounds = false

        for _ in 0..<slotCount {
            let underlay = CAShapeLayer()
            underlay.fillColor = nil
            underlay.lineCap = .round
            underlay.lineJoin = .round
            underlay.opacity = 0
            layer?.addSublayer(underlay)
            underlayLayers.append(underlay)
        }
        for _ in 0..<slotCount {
            let box = CAShapeLayer()
            box.fillColor = nil
            box.shadowColor = OverlayStyle.shadow.cgColor
            box.shadowOpacity = 1
            box.shadowRadius = OverlayStyle.shadowBlur
            box.shadowOffset = .zero
            box.opacity = 0
            layer?.addSublayer(box)
            highlightLayers.append(box)
        }
        for _ in 0..<slotCount {
            let curve = CAShapeLayer()
            curve.fillColor = nil
            curve.lineCap = .round
            curve.lineJoin = .round
            curve.shadowColor = OverlayStyle.shadow.cgColor
            curve.shadowOpacity = 1
            curve.shadowRadius = OverlayStyle.shadowBlur
            curve.shadowOffset = .zero
            curve.opacity = 0
            layer?.addSublayer(curve)
            curveLayers.append(curve)
        }
        anchorLayer.fillColor = nil
        anchorLayer.strokeColor = nil
        anchorLayer.shadowColor = OverlayStyle.shadow.cgColor
        anchorLayer.shadowOpacity = 1
        anchorLayer.shadowRadius = OverlayStyle.shadowBlur
        anchorLayer.shadowOffset = .zero
        anchorLayer.opacity = 0
        layer?.addSublayer(anchorLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in underlayLayers + highlightLayers + curveLayers + [anchorLayer] {
            layer.frame = bounds
        }
        CATransaction.commit()
    }

    func apply(scene: OverlayScene, screenFrame: CGRect, primaryHeight: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let opacity = CGFloat(scene.opacity)
        let mode = Mode(screenFrame: screenFrame, primaryHeight: primaryHeight)
        for index in 0..<slotCount {
            let underlay = underlayLayers[index]
            let box = highlightLayers[index]
            let curve = curveLayers[index]
            underlay.frame = bounds
            box.frame = bounds
            curve.frame = bounds

            if index < scene.entries.count {
                let entry = scene.entries[index]
                let isPrimary = entry.isPrimary
                let entryOpacity = opacity * CGFloat(isPrimary ? 1.0 : OverlayStyle.secondaryOpacity)

                let c = entry.curve
                let path = CGMutablePath()
                path.move(to: mode.local(c.start))
                path.addCurve(to: mode.local(c.end), control1: mode.local(c.control1), control2: mode.local(c.control2))
                if isPrimary {
                    underlay.path = nil
                    underlay.opacity = 0
                } else {
                    underlay.path = path
                    underlay.strokeColor = OverlayStyle.secondaryUnderlay.cgColor
                    underlay.lineWidth = OverlayStyle.secondaryUnderlayWidth
                    underlay.opacity = Float(entryOpacity)
                }
                curve.path = path
                curve.strokeColor = (isPrimary ? OverlayStyle.primary : OverlayStyle.secondary).cgColor
                curve.lineWidth = isPrimary ? OverlayStyle.primaryLineWidth : OverlayStyle.secondaryLineWidth
                curve.opacity = Float(entryOpacity)

                let outset = isPrimary ? OverlayStyle.highlightOutsetPrimary : OverlayStyle.highlightOutsetSecondary
                let rect = mode.local(entry.target.rect.insetBy(dx: -outset, dy: -outset))
                let radius = min(OverlayStyle.highlightCornerRadius, rect.height / 2)
                box.path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
                box.fillColor = (isPrimary ? OverlayStyle.primaryFill : OverlayStyle.secondaryFill).cgColor
                box.strokeColor = (isPrimary ? OverlayStyle.primary : OverlayStyle.secondary).cgColor
                box.lineWidth = isPrimary ? OverlayStyle.primaryBorderWidth : OverlayStyle.secondaryBorderWidth
                box.opacity = Float(entryOpacity)
            } else {
                underlay.path = nil
                underlay.opacity = 0
                curve.path = nil
                curve.opacity = 0
                box.path = nil
                box.opacity = 0
            }
        }

        anchorLayer.frame = bounds
        if let primary = scene.entries.first {
            let center = mode.local(primary.target.center)
            let radius = OverlayStyle.primaryAnchorDotRadius
            anchorLayer.path = CGPath(
                ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2),
                transform: nil
            )
            anchorLayer.fillColor = OverlayStyle.anchorDot.cgColor
            anchorLayer.strokeColor = nil
            anchorLayer.lineWidth = 0
            anchorLayer.opacity = Float(opacity)
        } else {
            anchorLayer.path = nil
            anchorLayer.opacity = 0
        }
    }

    /// Converts Quartz global points (top-left origin, y down) into this
    /// flipped view's local coordinates.
    private struct Mode {
        let screenFrame: CGRect
        let primaryHeight: CGFloat

        func local(_ point: CGPoint) -> CGPoint {
            CGPoint(
                x: point.x - screenFrame.minX,
                y: screenFrame.maxY - primaryHeight + point.y
            )
        }

        func local(_ rect: CGRect) -> CGRect {
            CGRect(
                x: rect.minX - screenFrame.minX,
                y: screenFrame.maxY - primaryHeight + rect.minY,
                width: rect.width,
                height: rect.height
            )
        }
    }
}
