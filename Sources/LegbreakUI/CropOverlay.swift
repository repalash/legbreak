import SwiftUI
import LegbreakCore

/// Drawn over the video: darkens what's cropped away, and while editing shows a frame to drag.
/// Drag a corner or an edge to resize, or inside to move. Used by both the Mac and the iPhone app.
public struct CropOverlay: View {
    @Binding var crop: CropRect
    /// Width ÷ height in pixels to keep, or nil for any shape.
    var aspect: Double?
    /// The upright picture's size in pixels, for keeping an aspect ratio.
    var pictureSize: CGSize
    var editing: Bool
    /// Bigger handles for fingers than for a mouse pointer.
    var handleSize: CGFloat

    @State private var start: CropRect?

    public init(crop: Binding<CropRect>, aspect: Double?, pictureSize: CGSize, editing: Bool, handleSize: CGFloat = 22) {
        _crop = crop
        self.aspect = aspect
        self.pictureSize = pictureSize
        self.editing = editing
        self.handleSize = handleSize
    }

    private enum Grip: CaseIterable {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left, move
        var movesLeft: Bool { [.topLeft, .left, .bottomLeft].contains(self) }
        var movesRight: Bool { [.topRight, .right, .bottomRight].contains(self) }
        var movesTop: Bool { [.topLeft, .top, .topRight].contains(self) }
        var movesBottom: Bool { [.bottomLeft, .bottom, .bottomRight].contains(self) }
        var isCorner: Bool { [.topLeft, .topRight, .bottomRight, .bottomLeft].contains(self) }
    }

    public var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let r = CGRect(x: crop.x * size.width, y: crop.y * size.height,
                           width: crop.width * size.width, height: crop.height * size.height)
            ZStack(alignment: .topLeading) {
                // What gets cut away
                Path { p in
                    p.addRect(CGRect(origin: .zero, size: size))
                    p.addRect(r)
                }
                .fill(Color.black.opacity(editing ? 0.55 : 0.7), style: FillStyle(eoFill: true))
                .allowsHitTesting(false)

                if editing {
                    frame(r)
                    ForEach(Array(Grip.allCases.enumerated()), id: \.offset) { _, grip in
                        handle(grip, in: r, size: size)
                    }
                }
            }
        }
        .animation(.snappy(duration: 0.15), value: editing)
    }

    // MARK: Drawing

    private func frame(_ r: CGRect) -> some View {
        ZStack(alignment: .topLeading) {
            Rectangle()
                .strokeBorder(.white, lineWidth: 1.5)
                .frame(width: r.width, height: r.height)
            // Rule-of-thirds guides
            Path { p in
                for i in 1...2 {
                    let x = r.width * CGFloat(i) / 3, y = r.height * CGFloat(i) / 3
                    p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: r.height))
                    p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: r.width, y: y))
                }
            }
            .stroke(.white.opacity(0.4), lineWidth: 0.75)
            .frame(width: r.width, height: r.height)
            // Corner brackets
            ForEach(0..<4, id: \.self) { i in
                CornerBracket()
                    .stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .frame(width: 18, height: 18)
                    .rotationEffect(.degrees(Double(i) * 90))
                    .offset(x: (i == 1 || i == 2) ? r.width - 18 + 2 : -2,
                            y: (i == 2 || i == 3) ? r.height - 18 + 2 : -2)
            }
        }
        .offset(x: r.minX, y: r.minY)
        .allowsHitTesting(false)
        .shadow(color: .black.opacity(0.4), radius: 1)
    }

    private func handle(_ grip: Grip, in r: CGRect, size: CGSize) -> some View {
        let s = handleSize
        let frame: CGRect
        switch grip {
        case .move: frame = r.insetBy(dx: s / 2, dy: s / 2)
        case .top: frame = CGRect(x: r.minX + s / 2, y: r.minY - s / 2, width: max(0, r.width - s), height: s)
        case .bottom: frame = CGRect(x: r.minX + s / 2, y: r.maxY - s / 2, width: max(0, r.width - s), height: s)
        case .left: frame = CGRect(x: r.minX - s / 2, y: r.minY + s / 2, width: s, height: max(0, r.height - s))
        case .right: frame = CGRect(x: r.maxX - s / 2, y: r.minY + s / 2, width: s, height: max(0, r.height - s))
        case .topLeft: frame = CGRect(x: r.minX - s / 2, y: r.minY - s / 2, width: s, height: s)
        case .topRight: frame = CGRect(x: r.maxX - s / 2, y: r.minY - s / 2, width: s, height: s)
        case .bottomRight: frame = CGRect(x: r.maxX - s / 2, y: r.maxY - s / 2, width: s, height: s)
        case .bottomLeft: frame = CGRect(x: r.minX - s / 2, y: r.maxY - s / 2, width: s, height: s)
        }
        return Color.clear
            .frame(width: max(1, frame.width), height: max(1, frame.height))
            .contentShape(Rectangle())
            .offset(x: frame.minX, y: frame.minY)
            .gesture(DragGesture(minimumDistance: 1)
                .onChanged { value in
                    let base = start ?? crop
                    if start == nil { start = crop }
                    crop = resized(base, grip: grip,
                                   dx: value.translation.width / max(1, size.width),
                                   dy: value.translation.height / max(1, size.height))
                }
                .onEnded { _ in start = nil })
            #if os(macOS)
            .onHover { inside in
                guard inside else { NSCursor.pop(); return }
                switch grip {
                case .move: NSCursor.openHand.push()
                case .left, .right: NSCursor.resizeLeftRight.push()
                case .top, .bottom: NSCursor.resizeUpDown.push()
                default: NSCursor.crosshair.push()
                }
            }
            #endif
    }

    // MARK: Geometry

    /// The crop after dragging `grip` by a fraction of the picture, kept inside it, at least the minimum size,
    /// and at the chosen aspect ratio.
    private func resized(_ base: CropRect, grip: Grip, dx: Double, dy: Double) -> CropRect {
        let minimum = CropRect.minimumSize
        if grip == .move {
            return CropRect(x: min(max(0, base.x + dx), 1 - base.width), y: min(max(0, base.y + dy), 1 - base.height),
                            width: base.width, height: base.height)
        }
        var left = base.x, right = base.x + base.width, top = base.y, bottom = base.y + base.height
        if grip.movesLeft { left = min(max(0, left + dx), right - minimum) }
        if grip.movesRight { right = max(min(1, right + dx), left + minimum) }
        if grip.movesTop { top = min(max(0, top + dy), bottom - minimum) }
        if grip.movesBottom { bottom = max(min(1, bottom + dy), top + minimum) }
        var r = CropRect(x: left, y: top, width: right - left, height: bottom - top)

        // Keep the aspect ratio: the dragged side leads, the other follows, anchored opposite the grip
        if let aspect, pictureSize.width > 0, pictureSize.height > 0 {
            let ratio = aspect * pictureSize.height / pictureSize.width   // width ÷ height in fractions
            let widthLeads = grip.isCorner ? abs(dx) >= abs(dy) : (grip == .left || grip == .right)
            var w = r.width, h = r.height
            if widthLeads { h = w / ratio } else { w = h * ratio }
            // Too big for the picture: shrink both
            let maxW = grip.movesLeft ? right : (grip.movesRight ? 1 - left : 1)
            let maxH = grip.movesTop ? bottom : (grip.movesBottom ? 1 - top : 1)
            if w > maxW { w = maxW; h = w / ratio }
            if h > maxH { h = maxH; w = h * ratio }
            let x = grip.movesLeft ? right - w : (grip.movesRight ? left : base.x + (base.width - w) / 2)
            let y = grip.movesTop ? bottom - h : (grip.movesBottom ? top : base.y + (base.height - h) / 2)
            r = CropRect(x: x, y: y, width: w, height: h)
        }
        return r.clamped
    }
}

/// An L shape, for the frame's corners.
private struct CornerBracket: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return p
    }
}

/// Aspect ratios offered when cropping.
public enum CropAspect: String, CaseIterable, Identifiable, Sendable {
    case free = "Free", square = "1:1", wide = "16:9", tall = "9:16", classic = "4:3", portrait = "3:4"
    public var id: String { rawValue }

    /// Width ÷ height, or nil for any shape.
    public var ratio: Double? {
        switch self {
        case .free: return nil
        case .square: return 1
        case .wide: return 16.0 / 9
        case .tall: return 9.0 / 16
        case .classic: return 4.0 / 3
        case .portrait: return 3.0 / 4
        }
    }
}
