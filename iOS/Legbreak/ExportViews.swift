import SwiftUI
import LegbreakCore

/// Shown while an export runs, then offers Share and Delete Original.
struct ExportSheet: View {
    let job: ExportJob
    var onDone: () -> Void
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 0)
            switch job.state {
            case .exporting, .saving:
                ProgressRing(progress: job.progress, size: 72, lineWidth: 7)
                    .overlay {
                        Text("\(Int(job.progress * 100))%")
                            .font(.headline.monospacedDigit())
                    }
                Text(job.state == .saving ? "Saving to Photos…" : "Exporting…")
                    .font(.headline)
                Button("Cancel", role: .cancel) { library.cancel(job) }
                    .buttonStyle(.bordered)
            case .done:
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(.green)
                    .symbolEffect(.bounce, value: job.state)
                VStack(spacing: 4) {
                    Text(job.savedToPhotos ? "Saved to Photos" : "Ready to Share")
                        .font(.headline)
                    if let note = job.note {
                        Text(note).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                VStack(spacing: 10) {
                    if let output = job.output {
                        ShareLink(item: output) {
                            Label("Share", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    if job.clip.asset != nil && !job.originalDeleted {
                        Button(role: .destructive) {
                            Task { await library.deleteOriginal(of: job) }
                        } label: {
                            Label("Delete Original", systemImage: "trash")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .controlSize(.large)
                Button("Done") {
                    dismiss()
                    onDone()
                }
            case .failed(let message):
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(.orange)
                Text("Export Failed").font(.headline)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Close") { dismiss() }
                    .buttonStyle(.bordered)
            case .cancelled:
                Image(systemName: "xmark.circle")
                    .font(.system(size: 56))
                    .foregroundStyle(.secondary)
                Text("Cancelled").font(.headline)
                Button("Close") { dismiss() }
                    .buttonStyle(.bordered)
            }
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .animation(.default, value: job.state)
    }
}

/// Exports on the home screen: running ones with progress, finished ones with Share.
struct ExportsSection: View {
    @Environment(Library.self) private var library

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Exports").font(.title3.weight(.semibold))
                Spacer()
                if library.jobs.contains(where: { !$0.isRunning }) {
                    Button("Clear") { withAnimation { library.clearFinished() } }
                        .font(.subheadline)
                }
            }
            VStack(spacing: 0) {
                ForEach(library.jobs) { job in
                    ExportRow(job: job)
                    if job.id != library.jobs.last?.id { Divider().padding(.leading, 16) }
                }
            }
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(.horizontal)
    }
}

struct ExportRow: View {
    let job: ExportJob
    @Environment(Library.self) private var library

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(job.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                status
            }
            Spacer(minLength: 8)
            accessory
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var status: some View {
        switch job.state {
        case .exporting:
            ProgressView(value: job.progress)
        case .saving:
            Text("Saving to Photos…").font(.caption).foregroundStyle(.secondary)
        case .done:
            Text([job.savedToPhotos ? "Saved to Photos" : "Ready", job.note].compactMap { $0 }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary)
        case .failed(let message):
            Text(message).font(.caption).foregroundStyle(.red).lineLimit(2)
        case .cancelled:
            Text("Cancelled").font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var accessory: some View {
        if job.isRunning {
            Button { library.cancel(job) } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .accessibilityLabel("Cancel")
        } else if job.state == .done, let output = job.output {
            ShareLink(item: output) { Image(systemName: "square.and.arrow.up") }
                .accessibilityLabel("Share")
        }
    }
}

/// A determinate progress ring.
struct ProgressRing: View {
    let progress: Double
    var size: CGFloat = 20
    var lineWidth: CGFloat = 3

    var body: some View {
        ZStack {
            Circle().stroke(Color(uiColor: .tertiarySystemFill), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.01, progress))
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.2), value: progress)
        }
        .frame(width: size, height: size)
    }
}
