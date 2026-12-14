import SwiftUI
import AVFoundation
import LegbreakCore

/// A filmstrip of the video with a yellow trim frame, like QuickTime and Photos.
/// Drag the handles to trim; click or drag anywhere else to move the playhead.
/// Removed parts show in red: click one to select it, then drag its edges or click × to bring it back.
struct TrimTimeline: View {
    let url: URL
    let duration: Double
    @Binding var start: Double
    @Binding var end: Double
    @Binding var cuts: [Cut]
    @Binding var selectedCut: Cut.ID?
    let current: Double
    var clock = FrameClock(fps: 30)
    var onSeek: (Double) -> Void

    @Environment(\.isEnabled) private var isEnabled
    /// While dragging, a bubble over the playhead shows the exact time and frame.
    @State private var dragging = false
    private let handle: CGFloat = 13
    private let border: CGFloat = 3
    private let height: CGFloat = 48
    private let minLength = 0.1

    var body: some View {
        GeometryReader { geo in
            let usable = max(1, geo.size.width - handle * 2)
            let x = { (t: Double) -> CGFloat in handle + CGFloat(min(max(t / duration, 0), 1)) * usable }
            let time = { (px: CGFloat) -> Double in Double(min(max((px - handle) / usable, 0), 1)) * duration }
            let xs = x(start), xe = x(end)
            let tint = isEnabled ? Color.yellow : Color.secondary

            ZStack(alignment: .topLeading) {
                // Filmstrip, dimmed outside the kept part. Click or drag to scrub.
                Filmstrip(url: url, duration: duration)
                    .frame(width: usable, height: height - border * 2)
                    .overlay(alignment: .leading) {
                        HStack(spacing: 0) {
                            Rectangle().fill(.black.opacity(0.55)).frame(width: max(0, xs - handle))
                            Spacer(minLength: 0)
                            Rectangle().fill(.black.opacity(0.55)).frame(width: max(0, handle + usable - xe))
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .offset(x: handle, y: border)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("timeline"))
                        .onChanged { scrub(time($0.location.x)) }
                        .onEnded { value in
                            dragging = false
                            // A click on a removed part selects it; a click elsewhere clears the selection
                            guard abs(value.translation.width) < 3 else { return }
                            let hit = Timeline.cut(at: time(value.location.x), in: cuts)
                            selectedCut = hit?.id == selectedCut ? nil : hit?.id
                        })

                // Only the part inside the trim matters
                ForEach(cuts.filter { $0.end > start && $0.start < end }) { cut in
                    removedPart(cut, x: x, time: time)
                }

                // Trim frame: top and bottom edges
                Rectangle().fill(tint)
                    .frame(width: max(0, xe - xs), height: border)
                    .offset(x: xs)
                    .allowsHitTesting(false)
                Rectangle().fill(tint)
                    .frame(width: max(0, xe - xs), height: border)
                    .offset(x: xs, y: height - border)
                    .allowsHitTesting(false)

                // Playhead
                Capsule()
                    .fill(.white)
                    .shadow(color: .black.opacity(0.5), radius: 1.5)
                    .frame(width: 3, height: height + 8)
                    .offset(x: x(current) - 1.5, y: -4)
                    .allowsHitTesting(false)

                if dragging {
                    Text("\(TimeFormat.precise(current))  ·  frame \(clock.frame(at: current))")
                        .font(.caption.monospacedDigit().weight(.medium))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.regularMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(.separator))
                        .fixedSize()
                        .frame(width: 170)
                        .offset(x: min(max(0, x(current) - 85), geo.size.width - 170), y: -32)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }

                trimHandle(leading: true, tint: tint)
                    .offset(x: xs - handle)
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("timeline")).onChanged {
                        start = min(time($0.location.x + handle / 2), end - minLength)
                        scrub(start)
                    }.onEnded { _ in dragging = false })
                    .accessibilityElement()
                    .accessibilityLabel("Trim start")
                    .accessibilityValue(TimeFormat.string(start))
                    .accessibilityAdjustableAction { direction in
                        start = min(max(0, start + (direction == .increment ? 0.1 : -0.1)), end - minLength)
                    }

                trimHandle(leading: false, tint: tint)
                    .offset(x: xe)
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("timeline")).onChanged {
                        end = max(time($0.location.x - handle / 2), start + minLength)
                        scrub(end)
                    }.onEnded { _ in dragging = false })
                    .accessibilityElement()
                    .accessibilityLabel("Trim end")
                    .accessibilityValue(TimeFormat.string(end))
                    .accessibilityAdjustableAction { direction in
                        end = max(min(duration, end + (direction == .increment ? 0.1 : -0.1)), start + minLength)
                    }
            }
            .coordinateSpace(name: "timeline")
        }
        .frame(height: height)
    }

    @ViewBuilder
    private func removedPart(_ cut: Cut, x: (Double) -> CGFloat, time: @escaping (CGFloat) -> Double) -> some View {
        let selected = cut.id == selectedCut
        let left = x(max(cut.start, start)), width = max(3, x(min(cut.end, end)) - left)
        ZStack {
            Rectangle().fill(Color.red.opacity(selected ? 0.6 : 0.45))
            Rectangle().strokeBorder(Color.red, lineWidth: selected ? 2 : 1)
            if width > 18 {
                Image(systemName: selected ? "xmark" : "scissors")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(Color.red, in: Circle())
                    .contentShape(Circle())
                    .onTapGesture { if selected { remove(cut) } else { selectedCut = cut.id } }
                    .help(selected ? "Bring this part back" : "Select this removed part")
            }
        }
        .frame(width: width, height: height - border * 2)
        .offset(x: left, y: border)
        .allowsHitTesting(width > 18)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Removed part, \(TimeFormat.string(cut.start)) to \(TimeFormat.string(cut.end))")

        if selected {
            cutHandle(at: left, help: "Drag to change where the removed part starts") { px in
                let t = min(max(start, time(px)), cut.end - 0.1)
                update(cut) { $0.start = t }
                scrub(t)
            }
            cutHandle(at: left + width, help: "Drag to change where the removed part ends") { px in
                let t = max(min(end, time(px)), cut.start + 0.1)
                update(cut) { $0.end = t }
                scrub(t)
            }
        }
    }

    private func cutHandle(at px: CGFloat, help: String, onDrag: @escaping (CGFloat) -> Void) -> some View {
        Capsule()
            .fill(.white)
            .overlay(Capsule().strokeBorder(Color.red, lineWidth: 1.5))
            .frame(width: 7, height: height + 4)
            .contentShape(Rectangle().inset(by: -5))
            .offset(x: px - 3.5, y: -2)
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("timeline"))
                .onChanged { onDrag($0.location.x) }
                .onEnded { _ in dragging = false })
            .help(help)
    }

    private func scrub(_ t: Double) {
        if !dragging { dragging = true }
        onSeek(t)
    }

    private func update(_ cut: Cut, _ change: (inout Cut) -> Void) {
        guard let i = cuts.firstIndex(where: { $0.id == cut.id }) else { return }
        change(&cuts[i])
    }

    private func remove(_ cut: Cut) {
        cuts.removeAll { $0.id == cut.id }
        selectedCut = nil
    }

    private func trimHandle(leading: Bool, tint: Color) -> some View {
        UnevenRoundedRectangle(cornerRadii: leading
                               ? .init(topLeading: 6, bottomLeading: 6)
                               : .init(bottomTrailing: 6, topTrailing: 6),
                               style: .continuous)
            .fill(tint)
            .overlay {
                Image(systemName: leading ? "chevron.compact.left" : "chevron.compact.right")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.black.opacity(0.65))
            }
            .frame(width: handle, height: height)
            .contentShape(Rectangle().inset(by: -4))
            .onHover { inside in
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .help(leading ? "Drag to set where the video starts (I)" : "Drag to set where the video ends (O)")
    }
}

/// Evenly spaced frames from the video, filling the width.
struct Filmstrip: View {
    let url: URL
    let duration: Double
    @State private var frames: [Int: CGImage] = [:]
    private let count = 16

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(0..<count, id: \.self) { i in
                    ZStack {
                        Rectangle().fill(Color(nsColor: .quaternaryLabelColor))
                        if let image = frames[i] {
                            Image(decorative: image, scale: 1)
                                .resizable()
                                .scaledToFill()
                                .transition(.opacity)
                        }
                    }
                    .frame(width: geo.size.width / CGFloat(count), height: geo.size.height)
                    .clipped()
                }
            }
        }
        .task(id: url) { await load() }
    }

    private func load() async {
        guard duration > 0 else { return }
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 200, height: 200)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        let times = (0..<count).map { CMTime(seconds: (Double($0) + 0.5) / Double(count) * duration, preferredTimescale: 600) }
        var index: [CMTimeValue: Int] = [:]
        for (i, t) in times.enumerated() { index[t.convertScale(600, method: .default).value] = i }
        for await result in generator.images(for: times) {
            if Task.isCancelled { return }
            guard let image = try? result.image,
                  let i = index[result.requestedTime.convertScale(600, method: .default).value] else { continue }
            withAnimation(.easeOut(duration: 0.2)) { frames[i] = image }
        }
    }
}
