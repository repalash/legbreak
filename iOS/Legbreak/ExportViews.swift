import SwiftUI
import LegbreakCore

/// Over the editor while exporting: a progress ring, then the result with Share and Delete Original.
struct ExportOverlay: View {
    let job: ExportJob
    var close: () -> Void
    var finish: () -> Void
    @Environment(Library.self) private var library

    var body: some View {
        ZStack {
            Rectangle()
                .fill(.black.opacity(0.55))
                .background(.ultraThinMaterial)
                .ignoresSafeArea()
            Group {
                if job.isRunning { progress } else { result }
            }
            .transition(.scale(scale: 0.92).combined(with: .opacity))
        }
        .animation(.spring(duration: 0.4), value: job.isRunning)
        .transition(.opacity)
    }

    private var progress: some View {
        VStack(spacing: 22) {
            ProgressRing(progress: job.progress, size: 120, lineWidth: 9, tint: .yellow)
                .overlay {
                    Text("\(Int(job.progress * 100))%")
                        .font(.title2.weight(.semibold).monospacedDigit())
                        .contentTransition(.numericText())
                        .animation(.default, value: Int(job.progress * 100))
                }
            Text(job.state == .saving ? "Saving to Photos" : "Exporting")
                .font(.headline)
            Button("Cancel") { library.cancel(job) }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white.opacity(0.8))
                .padding(.horizontal, 22)
                .frame(height: 38)
                .background(.white.opacity(0.14), in: Capsule())
        }
        .foregroundStyle(.white)
    }

    @ViewBuilder
    private var result: some View {
        switch job.state {
        case .done:
            ResultCard(job: job, finish: finish)
        case .failed(let message):
            message_("exclamationmark.triangle.fill", .orange, "Export Failed", message)
        default:
            message_("xmark.circle.fill", .white.opacity(0.6), "Cancelled", nil)
        }
    }

    private func message_(_ symbol: String, _ color: Color, _ title: String, _ detail: String?) -> some View {
        VStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 52))
                .foregroundStyle(color)
            Text(title).font(.title3.weight(.semibold))
            if let detail {
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center)
            }
            Button("Back to Editing", action: close)
                .font(.headline)
                .foregroundStyle(.black)
                .padding(.horizontal, 24)
                .frame(height: 44)
                .background(.white, in: Capsule())
                .padding(.top, 6)
        }
        .foregroundStyle(.white)
        .padding(32)
    }
}

private struct ResultCard: View {
    let job: ExportJob
    var finish: () -> Void
    @Environment(Library.self) private var library

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 60))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.black, .yellow)
                .symbolEffect(.bounce, value: job.state)
            VStack(spacing: 6) {
                Text(job.savedToPhotos ? "Saved to Photos" : "Ready to Share")
                    .font(.title2.weight(.bold))
                Text(details)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.65))
                if let note = job.note {
                    Label(note, systemImage: job.originalDeleted ? "trash" : "info.circle")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.65))
                }
            }
            VStack(spacing: 10) {
                if let output = job.output {
                    ShareLink(item: output) {
                        Label("Share", systemImage: "square.and.arrow.up")
                            .font(.headline)
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(.yellow, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
                if job.clip.asset != nil && !job.originalDeleted {
                    Button { Task { await library.deleteOriginal(of: job) } } label: {
                        Label("Delete Original", systemImage: "trash")
                            .font(.headline)
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity)
                            .frame(height: 52)
                            .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
                Button("Done", action: finish)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
            }
        }
        .foregroundStyle(.white)
        .padding(24)
        .frame(maxWidth: 400)
        .padding(.horizontal, 20)
    }

    private var details: String {
        var parts: [String] = [job.settings.format.label]
        if let output = job.output,
           let size = (try? output.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
            parts.append(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
        }
        if job.settings.speed != 1 { parts.append(FFmpegCommand.num(job.settings.speed) + "×") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Home

/// A floating pill on the home screen for the latest export.
struct ExportPill: View {
    let job: ExportJob
    let count: Int
    var showAll: () -> Void
    @Environment(Library.self) private var library

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if job.isRunning {
                    ProgressRing(progress: job.progress, size: 26, lineWidth: 3.5)
                } else if job.state == .done {
                    Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(.green)
                } else {
                    Image(systemName: "exclamationmark.circle.fill").font(.title2).foregroundStyle(.orange)
                }
            }
            .frame(width: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if job.isRunning {
                Button { library.cancel(job) } label: { Image(systemName: "xmark") }
                    .accessibilityLabel("Cancel")
            } else if job.state == .done, let output = job.output {
                ShareLink(item: output) {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Share")
            }
        }
        .font(.body.weight(.semibold))
        .padding(.horizontal, 16)
        .frame(height: 60)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        .contentShape(Capsule())
        .onTapGesture(perform: showAll)
    }

    private var title: String {
        switch job.state {
        case .exporting: return "Exporting… \(Int(job.progress * 100))%"
        case .saving: return "Saving to Photos…"
        case .done: return job.savedToPhotos ? "Saved to Photos" : "Ready to Share"
        case .failed: return "Export Failed"
        case .cancelled: return "Cancelled"
        }
    }

    private var subtitle: String {
        let more = count > 1 ? " · \(count - 1) more" : ""
        return job.name + more
    }
}

/// Every export this session.
struct ExportsList: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(library.jobs) { job in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(job.name).font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.middle)
                            switch job.state {
                            case .exporting: ProgressView(value: job.progress)
                            case .saving: Text("Saving to Photos…").font(.caption).foregroundStyle(.secondary)
                            case .done:
                                Text([job.savedToPhotos ? "Saved to Photos" : "Ready", job.note].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                            case .failed(let message): Text(message).font(.caption).foregroundStyle(.red)
                            case .cancelled: Text("Cancelled").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if job.isRunning {
                            Button("Cancel") { library.cancel(job) }.font(.subheadline)
                        } else if job.state == .done, let output = job.output {
                            ShareLink(item: output) { Image(systemName: "square.and.arrow.up") }
                        }
                    }
                    .swipeActions {
                        if job.clip.asset != nil && !job.originalDeleted && job.state == .done {
                            Button("Delete Original", role: .destructive) { Task { await library.deleteOriginal(of: job) } }
                        }
                    }
                }
            }
            .navigationTitle("Exports")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Clear") { library.clearFinished(); if library.jobs.isEmpty { dismiss() } }
                        .disabled(!library.jobs.contains { !$0.isRunning })
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

/// A determinate progress ring.
struct ProgressRing: View {
    let progress: Double
    var size: CGFloat = 20
    var lineWidth: CGFloat = 3
    var tint: Color = .accentColor

    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.2), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.01, progress))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.2), value: progress)
        }
        .frame(width: size, height: size)
    }
}
