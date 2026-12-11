import SwiftUI
import AVFoundation
import LegbreakCore

/// A filmstrip with a yellow trim frame, like Photos. Drag the handles to trim; tap or drag the strip to scrub.
struct TrimTimeline: View {
    let asset: AVAsset
    let duration: Double
    @Binding var start: Double
    @Binding var end: Double
    let current: Double
    var onSeek: (Double) -> Void

    private let handle: CGFloat = 18
    private let border: CGFloat = 3
    private let height: CGFloat = 54
    private let minLength = 0.2

    var body: some View {
        GeometryReader { geo in
            let usable = max(1, geo.size.width - handle * 2)
            let x = { (t: Double) -> CGFloat in handle + CGFloat(min(max(t / duration, 0), 1)) * usable }
            let time = { (px: CGFloat) -> Double in Double(min(max((px - handle) / usable, 0), 1)) * duration }
            let xs = x(start), xe = x(end)

            ZStack(alignment: .topLeading) {
                Filmstrip(asset: asset, duration: duration)
                    .frame(width: usable, height: height - border * 2)
                    .overlay(alignment: .leading) {
                        HStack(spacing: 0) {
                            Rectangle().fill(.black.opacity(0.55)).frame(width: max(0, xs - handle))
                            Spacer(minLength: 0)
                            Rectangle().fill(.black.opacity(0.55)).frame(width: max(0, handle + usable - xe))
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .offset(x: handle, y: border)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("timeline"))
                        .onChanged { onSeek(time($0.location.x)) })

                Rectangle().fill(.yellow)
                    .frame(width: max(0, xe - xs), height: border)
                    .offset(x: xs)
                    .allowsHitTesting(false)
                Rectangle().fill(.yellow)
                    .frame(width: max(0, xe - xs), height: border)
                    .offset(x: xs, y: height - border)
                    .allowsHitTesting(false)

                Capsule()
                    .fill(.white)
                    .shadow(color: .black.opacity(0.5), radius: 1.5)
                    .frame(width: 3, height: height + 10)
                    .offset(x: x(current) - 1.5, y: -5)
                    .allowsHitTesting(false)

                trimHandle(leading: true)
                    .offset(x: xs - handle)
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("timeline")).onChanged {
                        start = min(time($0.location.x + handle / 2), end - minLength)
                        onSeek(start)
                    })
                    .accessibilityElement()
                    .accessibilityLabel("Trim start")
                    .accessibilityValue(TimeFormat.string(start))
                    .accessibilityAdjustableAction { direction in
                        start = min(max(0, start + (direction == .increment ? 0.1 : -0.1)), end - minLength)
                    }

                trimHandle(leading: false)
                    .offset(x: xe)
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("timeline")).onChanged {
                        end = max(time($0.location.x - handle / 2), start + minLength)
                        onSeek(end)
                    })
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
        .sensoryFeedback(.selection, trigger: start == 0)
        .sensoryFeedback(.selection, trigger: end >= duration - 0.01)
    }

    private func trimHandle(leading: Bool) -> some View {
        UnevenRoundedRectangle(cornerRadii: leading
                               ? .init(topLeading: 7, bottomLeading: 7)
                               : .init(bottomTrailing: 7, topTrailing: 7),
                               style: .continuous)
            .fill(.yellow)
            .overlay {
                Image(systemName: leading ? "chevron.compact.left" : "chevron.compact.right")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.black.opacity(0.65))
            }
            .frame(width: handle, height: height)
            .contentShape(Rectangle().inset(by: -10))
    }
}

/// Evenly spaced frames from the video, filling the width.
struct Filmstrip: View {
    let asset: AVAsset
    let duration: Double
    @State private var frames: [Int: CGImage] = [:]
    private let count = 10

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(0..<count, id: \.self) { i in
                    ZStack {
                        Rectangle().fill(Color(uiColor: .tertiarySystemFill))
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
        .task(id: duration) { await load() }
    }

    private func load() async {
        guard duration > 0 else { return }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 240, height: 240)
        generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        let times = (0..<count).map { CMTime(seconds: (Double($0) + 0.5) / Double(count) * duration, preferredTimescale: 600) }
        var index = 0
        for await result in generator.images(for: times) {
            if Task.isCancelled { return }
            if let image = try? result.image {
                let i = index
                withAnimation(.easeOut(duration: 0.2)) { frames[i] = image }
            }
            index += 1
        }
    }
}
