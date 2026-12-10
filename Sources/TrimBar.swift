import SwiftUI

/// Timeline with two handles for the trim range. Click or drag the track to move the playhead.
struct TrimBar: View {
    let duration: Double
    @Binding var start: Double
    @Binding var end: Double
    let current: Double
    var onSeek: (Double) -> Void

    @Environment(\.isEnabled) private var isEnabled
    private let handleWidth: CGFloat = 12
    private let height: CGFloat = 30

    var body: some View {
        GeometryReader { geo in
            let usable = max(1, geo.size.width - handleWidth)
            let x = { (t: Double) -> CGFloat in handleWidth / 2 + CGFloat(min(max(t / duration, 0), 1)) * usable }
            let time = { (px: CGFloat) -> Double in Double(min(max((px - handleWidth / 2) / usable, 0), 1)) * duration }

            ZStack(alignment: .leading) {
                // Track: click or drag to scrub
                RoundedRectangle(cornerRadius: 4)
                    .fill(.quaternary)
                    .frame(height: 10)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { onSeek(time($0.location.x)) })

                // Kept range
                Rectangle()
                    .fill(Color.accentColor.opacity(isEnabled ? 0.45 : 0.2))
                    .frame(width: max(0, x(end) - x(start)), height: 10)
                    .offset(x: x(start))
                    .allowsHitTesting(false)

                // Playhead
                Capsule()
                    .fill(.primary)
                    .frame(width: 2, height: height)
                    .offset(x: x(current) - 1)
                    .allowsHitTesting(false)

                handle(at: x(start), help: "Drag to set where the video starts") { px in
                    start = min(time(px), end - 0.1)
                    onSeek(start)
                }
                handle(at: x(end), help: "Drag to set where the video ends") { px in
                    end = max(time(px), start + 0.1)
                    onSeek(end)
                }
            }
            .coordinateSpace(name: "trim")
        }
        .frame(height: height)
    }

    private func handle(at px: CGFloat, help: String, onDrag: @escaping (CGFloat) -> Void) -> some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(isEnabled ? Color.accentColor : Color.secondary)
            .overlay(Capsule().fill(.white.opacity(0.85)).frame(width: 2, height: 12))
            .frame(width: handleWidth, height: height)
            .offset(x: px - handleWidth / 2)
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("trim")).onChanged { onDrag($0.location.x) })
            .help(help)
    }
}
