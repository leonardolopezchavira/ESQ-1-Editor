import SwiftUI

/// The ESQ-1's vacuum fluorescent display: 2 rows of 40 sixteen-segment characters,
/// slanted, with the unlit segments faintly visible.
enum Seg: Int, CaseIterable {
    case tl, tr, ul, ur, ml, mr, ll, lr, bl, br, uc, lc, dul, dur, dll, dlr
}

enum VFDFont {
    private static func s(_ list: String) -> Set<Seg> {
        Set(list.split(separator: " ").compactMap { name in Seg.allCases.first { "\($0)" == name } })
    }

    static let glyphs: [Character: Set<Seg>] = {
        var g: [Character: Set<Seg>] = [:]
        let O = "tl tr ul ur ll lr bl br"
        let table: [(Character, String)] = [
            ("A", "tl tr ul ur ml mr ll lr"), ("B", "tl tr ur lr bl br uc lc mr"), ("C", "tl tr ul ll bl br"),
            ("D", "tl tr ur lr bl br uc lc"), ("E", "tl tr ul ll bl br ml"), ("F", "tl tr ul ll ml"),
            ("G", "tl tr ul ll bl br lr mr"), ("H", "ul ll ur lr ml mr"), ("I", "tl tr bl br uc lc"),
            ("J", "ur lr br bl ll"), ("K", "ul ll ml dur dlr"), ("L", "ul ll bl br"),
            ("M", "ul ll ur lr dul dur"), ("N", "ul ll ur lr dul dlr"), ("O", O),
            ("P", "tl tr ul ur ml mr ll"), ("Q", O + " dlr"), ("R", "tl tr ul ur ml mr ll dlr"),
            ("S", "tl tr ul ml mr lr bl br"), ("T", "tl tr uc lc"), ("U", "ul ll bl br lr ur"),
            ("V", "ul ll dll dur"), ("W", "ul ll ur lr dll dlr"), ("X", "dul dur dll dlr"),
            ("Y", "dul dur lc"), ("Z", "tl tr dur dll bl br"),
            ("0", O + " dur dll"), ("1", "ur lr dur"), ("2", "tl tr ur ml mr ll bl br"),
            ("3", "tl tr ur mr lr br bl"), ("4", "ul ml mr ur lr"), ("5", "tl tr ul ml mr lr bl br"),
            ("6", "tl tr ul ll bl br lr ml mr"), ("7", "tl tr ur lr"), ("8", O + " ml mr"),
            ("9", "tl tr ul ur ml mr lr bl br"),
            ("-", "ml mr"), ("=", "ml mr bl br"), ("+", "ml mr uc lc"), ("*", "dul dur dll dlr uc lc ml mr"),
            ("/", "dur dll"), ("\\", "dul dlr"), ("<", "dur dlr"), (">", "dul dll"), ("(", "dur dlr"), (")", "dul dll"),
            ("_", "bl br"), ("?", "tl tr ur mr lc"), ("!", "uc"), ("'", "uc"), ("\"", "uc ur"), (":", "uc lc"),
            ("#", "uc lc ml mr ur lr bl br"), ("$", "tl tr ul ml mr lr bl br uc lc"), ("%", "dur dll ul tl lr br"),
            ("&", "tl dul ml ll bl br dlr uc"), ("^", "dll dlr"), ("|", "uc lc"), (",", "dll"), ("[", "tr uc lc br"), ("]", "tl uc lc bl"),
        ]
        for (c, segs) in table { g[c] = s(segs) }
        return g
    }()

    static func segments(_ c: Character) -> Set<Seg> { glyphs[Character(c.uppercased())] ?? [] }

    /// The two end points of a segment in a cell of size w × h (before slant).
    static func line(_ seg: Seg, w: CGFloat, h: CGFloat) -> (CGPoint, CGPoint) {
        let x0 = w * 0.14, x1 = w * 0.86, xm = w * 0.5
        let y0 = h * 0.08, y1 = h * 0.86, ym = (y0 + y1) / 2
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        switch seg {
        case .tl: return (p(x0, y0), p(xm, y0))
        case .tr: return (p(xm, y0), p(x1, y0))
        case .ul: return (p(x0, y0), p(x0, ym))
        case .ur: return (p(x1, y0), p(x1, ym))
        case .ml: return (p(x0, ym), p(xm, ym))
        case .mr: return (p(xm, ym), p(x1, ym))
        case .ll: return (p(x0, ym), p(x0, y1))
        case .lr: return (p(x1, ym), p(x1, y1))
        case .bl: return (p(x0, y1), p(xm, y1))
        case .br: return (p(xm, y1), p(x1, y1))
        case .uc: return (p(xm, y0), p(xm, ym))
        case .lc: return (p(xm, ym), p(xm, y1))
        case .dul: return (p(x0, y0), p(xm, ym))
        case .dur: return (p(x1, y0), p(xm, ym))
        case .dll: return (p(x0, y1), p(xm, ym))
        case .dlr: return (p(x1, y1), p(xm, ym))
        }
    }
}

/// One row of display text with per-cell underline (the ESQ-1 cursor).
struct VFDLine: Equatable {
    var chars: [Character]
    var underline: [Bool]

    init(_ text: String = "", width: Int = 40) {
        chars = Array(text.uppercased().padding(toLength: width, withPad: " ", startingAt: 0).prefix(width))
        underline = Array(repeating: false, count: width)
    }

    mutating func put(_ col: Int, _ text: String, underline u: Bool = false) {
        for (i, c) in text.uppercased().enumerated() where col + i >= 0 && col + i < chars.count {
            chars[col + i] = c
            if u { underline[col + i] = true }
        }
    }
}

struct VFDDisplay: View {
    var top: VFDLine
    var bottom: VFDLine
    var color = Panel.vfd

    var body: some View {
        GeometryReader { g in
            let cols = CGFloat(top.chars.count)
            let cw = g.size.width / cols
            let ch = min(g.size.height / 2.3, cw * 1.9)
            let gapY = (g.size.height - 2 * ch) / 3
            ZStack {
                canvas(cw: cw, ch: ch, gapY: gapY, lit: false).opacity(1)
                canvas(cw: cw, ch: ch, gapY: gapY, lit: true)
                    .shadow(color: color.opacity(0.7), radius: 2.5)
            }
        }
        .drawingGroup()
    }

    func canvas(cw: CGFloat, ch: CGFloat, gapY: CGFloat, lit: Bool) -> some View {
        Canvas { ctx, _ in
            let lw = max(1.2, cw * 0.11)
            let slant: CGFloat = 0.16
            for (row, line) in [top, bottom].enumerated() {
                let oy = gapY + CGFloat(row) * (ch + gapY)
                for (i, c) in line.chars.enumerated() {
                    let on = VFDFont.segments(c)
                    let ox = CGFloat(i) * cw
                    var path = Path()
                    for seg in Seg.allCases where on.contains(seg) == lit {
                        var (a, b) = VFDFont.line(seg, w: cw, h: ch)
                        // shorten each segment a little: the gaps between VFD segments
                        let dx = b.x - a.x, dy = b.y - a.y, len = max(0.001, sqrt(dx * dx + dy * dy))
                        let gap = min(len * 0.2, cw * 0.07)
                        a = CGPoint(x: a.x + dx / len * gap, y: a.y + dy / len * gap)
                        b = CGPoint(x: b.x - dx / len * gap, y: b.y - dy / len * gap)
                        path.move(to: CGPoint(x: ox + a.x + (ch * 0.5 - a.y) * slant, y: oy + a.y))
                        path.addLine(to: CGPoint(x: ox + b.x + (ch * 0.5 - b.y) * slant, y: oy + b.y))
                    }
                    let style = StrokeStyle(lineWidth: lw, lineCap: .round)
                    ctx.stroke(path, with: .color(lit ? color : color.opacity(0.07)), style: style)
                    if line.underline[i] == lit || (lit == false) {
                        let uy = oy + ch * 1.02
                        var u = Path()
                        let us = -ch * 0.52 * slant
                        u.move(to: CGPoint(x: ox + cw * 0.12 + us, y: uy)); u.addLine(to: CGPoint(x: ox + cw * 0.84 + us, y: uy))
                        ctx.stroke(u, with: .color(lit ? color : color.opacity(0.07)), style: style)
                    }
                    // the small dot at the lower right of each cell
                    let d = CGRect(x: ox + cw * 0.9 - lw / 2, y: oy + ch * 0.86 - lw / 2, width: lw, height: lw)
                    if !lit { ctx.fill(Path(ellipseIn: d), with: .color(color.opacity(0.07))) }
                }
            }
        }
    }
}
