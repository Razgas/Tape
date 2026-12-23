import AppKit
import SwiftUI

/// A small glass star that floats above everything while recording. Click it to mark the moment, drag it anywhere,
/// right-click to hide it. It never takes the keyboard away from the meeting.
@MainActor final class Star {
    private var panel: NSPanel?
    private let view = StarView(frame: NSRect(x: 0, y: 0, width: 76, height: 76))
    var marked: () -> Void = {}, hide: () -> Void = {}

    func show(count: Int) {
        if view.look.count != count { view.look.count = count }
        let p = panel ?? make()
        if !p.isVisible { p.setFrameOrigin(Self.place(for: p.frame.size)); p.orderFrontRegardless() }
    }
    func close() { panel?.orderOut(nil) }

    /// Where you left it, unless that is no longer on any screen.
    static func place(for size: NSSize, saved: String? = UserDefaults.standard.string(forKey: "star"), screens: [NSRect] = NSScreen.screens.map(\.visibleFrame)) -> NSPoint {
        if let saved { let o = NSPointFromString(saved); if screens.contains(where: { $0.contains(NSRect(origin: o, size: size)) }) { return o } }
        guard let f = screens.first else { return .zero }
        return NSPoint(x: f.maxX - size.width - 12, y: f.midY - size.height / 2)
    }
    private func make() -> NSPanel {
        let p = NSPanel(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.contentView = view; p.level = .statusBar; p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
        p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        view.clicked = { [weak self] in self?.marked() }
        view.moved = { [weak p] in if let o = p?.frame.origin { UserDefaults.standard.set(NSStringFromPoint(o), forKey: "star") } }
        view.hideMe = { [weak self] in self?.hide() }
        panel = p; return p
    }
}

@MainActor final class StarLook: ObservableObject {
    @Published var count = 0
    @Published var done = false         // just clicked
    @Published var near = false         // pointer over it
    @Published var pressed = false
    @Published var wave = 0
}

/// How it looks: clear glass that stays quiet until you come near, a gold star, and a tick with a soft ring when you mark.
struct StarFace: View {
    @ObservedObject var look: StarLook
    private let gold = LinearGradient(colors: [Color(red: 1, green: 0.88, blue: 0.45), Color(red: 1, green: 0.62, blue: 0.13)], startPoint: .top, endPoint: .bottom)
    var body: some View {
        ZStack {
            Circle().stroke(gold, lineWidth: 2).frame(width: 46, height: 46)
                .keyframeAnimator(initialValue: (1.0, 0.0), trigger: look.wave) { v, k in v.scaleEffect(k.0).opacity(k.1) } keyframes: { _ in
                    KeyframeTrack(\.0) { MoveKeyframe(1); CubicKeyframe(1.55, duration: 0.6) }
                    KeyframeTrack(\.1) { MoveKeyframe(0.9); LinearKeyframe(0, duration: 0.6) }
                }
            Image(systemName: look.done ? "checkmark" : "star.fill")
                .font(.system(size: look.done ? 18 : 19, weight: .bold)).foregroundStyle(look.done ? AnyShapeStyle(.white) : AnyShapeStyle(gold))
                .contentTransition(.symbolEffect(.replace.downUp))
                .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                .frame(width: 46, height: 46)
                .background { Circle().fill(Color.black.opacity(0.42)); Circle().fill(gold).opacity(look.done ? 1 : 0); Circle().strokeBorder(.white.opacity(0.22), lineWidth: 0.8) }
                .glassEffect(.regular, in: .circle)
                .overlay(alignment: .bottomTrailing) {
                    if look.count > 0 {
                        Text("\(look.count)").font(.system(size: 10, weight: .bold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                            .foregroundStyle(.white).padding(.horizontal, 5).frame(minWidth: 17, minHeight: 17).background(Color.black.opacity(0.72), in: Capsule()).offset(x: 4, y: 3)
                    }
                }
                .scaleEffect(look.pressed ? 0.9 : look.near ? 1.08 : 1)
        }
        .opacity(look.near || look.done ? 1 : 0.8)
        .frame(width: 76, height: 76)
        .animation(.spring(response: 0.3, dampingFraction: 0.65), value: look.near).animation(.spring(response: 0.25, dampingFraction: 0.6), value: look.pressed)
        .animation(.easeOut(duration: 0.2), value: look.done).animation(.snappy, value: look.count)
    }
}

/// Handles clicking, dragging and right-clicking; StarFace does the drawing.
final class StarView: NSView {
    let look = StarLook()
    var clicked: () -> Void = {}, moved: () -> Void = {}, hideMe: () -> Void = {}
    private var from: NSPoint?, origin = NSPoint.zero, dragging = false, presses = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        let h = NSHostingView(rootView: StarFace(look: look)); h.frame = bounds; h.autoresizingMask = [.width, .height]; addSubview(h)
        addTrackingArea(NSTrackingArea(rect: bounds.insetBy(dx: 14, dy: 14), options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }
    required init?(coder: NSCoder) { nil }
    /// Only the round part reacts.
    override func hitTest(_ p: NSPoint) -> NSView? { let q = convert(p, from: superview); return hypot(q.x - bounds.midX, q.y - bounds.midY) <= 27 ? self : nil }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }       // the first click counts, whatever app is in front
    override func mouseEntered(with e: NSEvent) { look.near = true }
    override func mouseExited(with e: NSEvent) { look.near = false }
    override func mouseDown(with e: NSEvent) { from = NSEvent.mouseLocation; origin = window?.frame.origin ?? .zero; dragging = false; look.pressed = true }
    override func mouseDragged(with e: NSEvent) {
        guard let from else { return }
        let m = NSEvent.mouseLocation
        if hypot(m.x - from.x, m.y - from.y) > 4 { dragging = true }
        if dragging { window?.setFrameOrigin(NSPoint(x: origin.x + m.x - from.x, y: origin.y + m.y - from.y)) }
    }
    override func mouseUp(with e: NSEvent) { look.pressed = false; if dragging { moved() } else if from != nil { press() }; from = nil }
    func press() {
        clicked(); look.done = true; look.wave += 1; presses += 1
        let mine = presses
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in if let self, self.presses == mine { self.look.done = false } }
    }
    override func rightMouseDown(with e: NSEvent) {
        let m = NSMenu(); let i = NSMenuItem(title: "Hide the Star", action: #selector(hideNow), keyEquivalent: ""); i.target = self; m.addItem(i)
        NSMenu.popUpContextMenu(m, with: e, for: self)
    }
    @objc private func hideNow() { hideMe() }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { "Mark this moment as important" }
    override func accessibilityPerformPress() -> Bool { press(); return true }
}
