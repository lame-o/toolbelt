import AppKit
import Carbon
import SwiftUI

/// What the pie view draws. Only `highlighted` changes while it's open.
@MainActor
final class PieModel: ObservableObject {
    @Published var slices: [PieSlice] = []
    @Published var highlighted: Int?
    @Published var shown = false
}

/// The radial launcher. Hold the shortcut, flick toward a slice and let go to run it. A quick tap leaves the
/// pie open instead: then click a slice, press its number, or use the arrow keys and Return. Esc closes it.
@MainActor
final class PieController {
    static let diameter: CGFloat = 340
    /// Inside this radius nothing is picked, so a tap doesn't fire whatever the pointer drifted toward.
    static let deadZone: CGFloat = 34

    private let model = PieModel()
    private let panel: PiePanel
    private var center = NSPoint.zero
    private var monitors: [Any] = []
    private var holding = false
    private var sticky = false
    private var openedAt = Date()

    var isVisible: Bool { panel.isVisible }
    var frame: NSRect { panel.frame }

    init() {
        panel = PiePanel(contentRect: NSRect(x: 0, y: 0, width: Self.diameter, height: Self.diameter),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        let host = NSHostingView(rootView: PieView(model: model, onPick: { [weak self] index in self?.fire(index) }))
        host.sizingOptions = []
        panel.contentView = host
    }

    // MARK: Shortcut

    func hotKeyPressed() {
        if holding { return } // key repeat
        holding = true
        if panel.isVisible {
            close()
        } else {
            open()
        }
    }

    func hotKeyReleased() {
        holding = false
        guard panel.isVisible, !sticky else { return }
        if let index = model.highlighted {
            fire(index)
        } else {
            // Released without choosing: stay open for a click or a key.
            sticky = true
        }
    }

    // MARK: Open and close

    /// For screenshots: opens the pie at `point` with a slice highlighted, in click mode.
    func openForTesting(at point: NSPoint, highlight: Int?) {
        open(at: point)
        sticky = true
        model.highlighted = highlight
    }

    private func open(at point: NSPoint? = nil) {
        let slices = PieStore.shared.slices
        guard !slices.isEmpty else { AppDelegate.shared.showSettings(tab: .pie); return }
        AppDelegate.shared.closePopups(except: self)
        model.slices = slices
        model.highlighted = nil
        sticky = false
        openedAt = Date()

        let mouse = point ?? NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let r = Self.diameter / 2
        var origin = NSPoint(x: mouse.x - r, y: mouse.y - r)
        if let frame = screen?.visibleFrame {
            origin.x = min(max(origin.x, frame.minX), frame.maxX - Self.diameter)
            origin.y = min(max(origin.y, frame.minY), frame.maxY - Self.diameter)
        }
        center = NSPoint(x: origin.x + r, y: origin.y + r)
        panel.setFrameOrigin(origin)
        panel.makeKeyAndOrderFront(nil)
        model.shown = true
        startMonitoring()
    }

    func close() {
        stopMonitoring()
        model.shown = false
        model.highlighted = nil
        sticky = false
        panel.orderOut(nil)
    }

    private func fire(_ index: Int) {
        guard model.slices.indices.contains(index) else { return }
        let slice = model.slices[index]
        close()
        SliceRunner.run(slice)
    }

    // MARK: Tracking (event monitors exist only while the pie is open)

    private func startMonitoring() {
        stopMonitoring()
        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: moves, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.pointerMoved() }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: moves, handler: { [weak self] event in
            self?.pointerMoved()
            return event
        }) { monitors.append(local) }
        // Clicking anywhere else closes it, like a menu.
        if let outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.clicked() }
        }) { monitors.append(outside) }
        if let inside = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] event in
            self?.clicked()
            return nil
        }) { monitors.append(inside) }
        if let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard let self else { return event }
            return self.handleKey(event) ? nil : event
        }) { monitors.append(keys) }
    }

    private func stopMonitoring() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
    }

    private func pointerMoved() {
        let index = Self.sliceIndex(at: NSEvent.mouseLocation, center: center, count: model.slices.count)
        if index != model.highlighted { model.highlighted = index }
    }

    private func clicked() {
        pointerMoved()
        if let index = model.highlighted { fire(index) } else { close() }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let count = model.slices.count
        switch Int(event.keyCode) {
        case kVK_Escape:
            close()
        case kVK_Return, kVK_ANSI_KeypadEnter, kVK_Space:
            if let index = model.highlighted { fire(index) }
        case kVK_RightArrow, kVK_DownArrow, kVK_Tab:
            sticky = true
            model.highlighted = ((model.highlighted ?? -1) + 1) % count
        case kVK_LeftArrow, kVK_UpArrow:
            sticky = true
            model.highlighted = ((model.highlighted ?? count) - 1 + count) % count
        default:
            // 1–9 and 0 (for the tenth) pick directly.
            guard let digit = event.charactersIgnoringModifiers.flatMap(Int.init) else { return false }
            let index = digit == 0 ? 9 : digit - 1
            if index < count { fire(index) }
        }
        return true
    }

    /// Slice 0 sits at 12 o'clock and the rest follow clockwise.
    static func sliceIndex(at point: NSPoint, center: NSPoint, count: Int) -> Int? {
        let dx = point.x - center.x
        let dy = point.y - center.y
        guard count > 0, hypot(dx, dy) > deadZone else { return nil }
        let step = 2 * Double.pi / Double(count)
        // Clockwise angle from 12 o'clock (screen y points up).
        var angle = atan2(Double(dx), Double(dy))
        if angle < 0 { angle += 2 * .pi }
        return Int((angle / step).rounded()) % count
    }

    /// Unit offset of slice `index` from the center, in SwiftUI coordinates (y points down).
    static func direction(of index: Int, count: Int) -> CGVector {
        let angle = 2 * Double.pi * Double(index) / Double(max(count, 1))
        return CGVector(dx: sin(angle), dy: -cos(angle))
    }
}

final class PiePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

// MARK: View

struct PieView: View {
    @ObservedObject var model: PieModel
    let onPick: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let ringRadius: CGFloat = 116
    private let tile: CGFloat = 54

    var body: some View {
        let count = model.slices.count
        ZStack {
            Circle()
                .fill(.clear)
                .frame(width: (ringRadius + tile / 2 + 18) * 2, height: (ringRadius + tile / 2 + 18) * 2)
                .glassEffect(.regular, in: Circle())

            if let index = model.highlighted {
                Wedge(index: index, count: count)
                    .fill(Color.accentColor.opacity(0.28))
                    .frame(width: (ringRadius + tile / 2 + 18) * 2, height: (ringRadius + tile / 2 + 18) * 2)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: index)
            }

            ForEach(Array(model.slices.enumerated()), id: \.element.id) { index, slice in
                let d = PieController.direction(of: index, count: count)
                SliceTile(slice: slice, number: index + 1, highlighted: model.highlighted == index, size: tile)
                    .offset(x: d.dx * ringRadius, y: d.dy * ringRadius)
                    .onTapGesture { onPick(index) }
            }

            VStack(spacing: 2) {
                if let index = model.highlighted, model.slices.indices.contains(index) {
                    Text(model.slices[index].name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                } else {
                    Image(systemName: "circle.grid.cross")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 104)
        }
        .frame(width: PieController.diameter, height: PieController.diameter)
        .scaleEffect(model.shown || reduceMotion ? 1 : 0.86)
        .opacity(model.shown ? 1 : 0)
        .animation(reduceMotion ? .easeOut(duration: 0.08) : .spring(duration: 0.18, bounce: 0.18), value: model.shown)
    }
}

private struct SliceTile: View {
    let slice: PieSlice
    let number: Int
    let highlighted: Bool
    let size: CGFloat

    var body: some View {
        let image = SliceIcon.image(for: slice)
        ZStack(alignment: .bottomTrailing) {
            Group {
                if SliceIcon.isSymbol(slice) {
                    Image(nsImage: image)
                        .renderingMode(.template)
                        .foregroundStyle(highlighted ? Color.white : Color.primary)
                        .frame(width: size - 10, height: size - 10)
                        .background(Circle().fill(highlighted ? Color.accentColor : Color.primary.opacity(0.08)))
                } else {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: size, height: size)
                }
            }
            .scaleEffect(highlighted ? 1.12 : 1)
            .animation(.easeOut(duration: 0.1), value: highlighted)

            if number <= 10 {
                Text("\(number % 10)")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(3)
                    .background(Circle().fill(.regularMaterial))
                    .offset(x: 4, y: 4)
            }
        }
        .frame(width: size + 8, height: size + 8)
        .contentShape(Rectangle())
    }
}

/// The highlighted wedge, centered on its slice.
private struct Wedge: Shape {
    let index: Int
    let count: Int

    func path(in rect: CGRect) -> Path {
        guard count > 0 else { return Path() }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let step = 360.0 / Double(count)
        // SwiftUI angles start at 3 o'clock and run clockwise; slice 0 is at 12.
        let mid = -90 + step * Double(index)
        var path = Path()
        path.move(to: center)
        path.addArc(center: center, radius: rect.width / 2, startAngle: .degrees(mid - step / 2),
                    endAngle: .degrees(mid + step / 2), clockwise: false)
        path.closeSubpath()
        // Leave the middle clear for the label.
        return path.subtracting(Path(ellipseIn: rect.insetBy(dx: rect.width * 0.3, dy: rect.height * 0.3)))
    }
}
