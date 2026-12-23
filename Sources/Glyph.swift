import AppKit

/// The app's mark: a reel of tape with its loose end.
enum Glyph {
    static func draw(center c: NSPoint, size s: CGFloat, color: NSColor) {
        color.setStroke(); color.setFill()
        let r = s * 0.42, m = NSPoint(x: c.x - s * 0.02, y: c.y + s * 0.02)
        let reel = NSBezierPath(ovalIn: NSRect(x: m.x - r, y: m.y - r, width: 2 * r, height: 2 * r))
        func hole(_ x: CGFloat, _ y: CGFloat, _ h: CGFloat) { reel.append(NSBezierPath(ovalIn: NSRect(x: x - h, y: y - h, width: 2 * h, height: 2 * h)).reversed) }
        for a in [90.0, 210, 330] { let w = a * .pi / 180; hole(m.x + r * 0.52 * cos(w), m.y + r * 0.52 * sin(w), r * 0.27) }
        hole(m.x, m.y, r * 0.09)
        reel.fill()
        let end = NSBezierPath()
        end.move(to: NSPoint(x: m.x, y: m.y - r + s * 0.04)); end.line(to: NSPoint(x: c.x + s * 0.46, y: m.y - r + s * 0.04))
        end.lineWidth = s * 0.08; end.lineCapStyle = .round; end.stroke()
    }
    static func image(size: CGFloat) -> NSImage {
        let i = NSImage(size: NSSize(width: size, height: size), flipped: false) { r in draw(center: NSPoint(x: r.midX, y: r.midY), size: size * 0.96, color: .black); return true }
        i.isTemplate = true; return i
    }
}
