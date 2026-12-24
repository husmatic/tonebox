import SwiftUI
import MediaPlayer
import AVKit

struct NowPlayingView: View {
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var library: MusicLibrary
    @Environment(\.dismiss) private var dismiss

    // Presented from here (not from the root view, which can't present while this sheet is up).
    @State private var playlistBatch: SongBatch?
    @State private var deleteBatch: SongBatch?

    @State private var scrubbing = false
    @State private var scrubValue: Double = 0
    @State private var background = Color(white: 0.2)
    @State private var backdrop: UIImage?          // album art, shown blurred behind everything
    @State private var showQueue = false
    @State private var dragOffset: CGFloat = 0     // swipe-down-to-close

    private var displayTime: Double { scrubbing ? scrubValue : player.currentTime }

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(.white.opacity(0.35))
                .frame(width: 38, height: 5)
                .padding(.top, 10)
                .padding(.bottom, 6)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .gesture(closeDrag)                // the grab bar always drags, even over the queue

            if showQueue {
                QueueView()
                    .transition(.opacity)
            } else {
                Spacer(minLength: 12)
                Artwork(song: player.current, cornerRadius: 12)
                    .frame(maxWidth: 360)
                    .padding(.horizontal, player.isPlaying ? 28 : 64)
                    .shadow(color: .black.opacity(player.isPlaying ? 0.45 : 0.25), radius: player.isPlaying ? 24 : 12, y: 12)
                    .animation(.spring(response: 0.45, dampingFraction: 0.72), value: player.isPlaying)
                    .transition(.opacity)
                Spacer(minLength: 12)
            }

            controls
                .padding(.horizontal, 28)
                .padding(.bottom, 24)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(backdropView)                  // no clipShape here: it would cut the backdrop at the safe area
        .offset(y: dragOffset)
        // Drag down anywhere to close; over the queue only the grab bar does, so the list still scrolls.
        .gesture(closeDrag, including: showQueue ? .subviews : .all)
        .preferredColorScheme(.dark)
        .task(id: player.current?.id) {
            guard let song = player.current else { return }
            let art = await ArtworkLoader.shared.image(for: song)
            let c = await ArtworkLoader.shared.backgroundColor(for: song)
            withAnimation(.easeInOut(duration: 0.6)) {
                backdrop = art
                background = c.map { Color(uiColor: $0) } ?? Color(white: 0.22)
            }
        }
        .onChange(of: player.current == nil) { gone in
            if gone { dismiss() }
        }
        .sheet(item: $playlistBatch) { batch in
            AddToPlaylistSheet(batch: batch)
        }
        .confirmationDialog(
            deleteBatch.map { "Delete \($0.title) from your iPhone?" } ?? "",
            isPresented: Binding(get: { deleteBatch != nil }, set: { if !$0 { deleteBatch = nil } }),
            titleVisibility: .visible,
            presenting: deleteBatch
        ) { batch in
            Button("Delete from Library", role: .destructive) {
                player.forget(Set(batch.songs.map { $0.id }))
                library.delete(batch.songs)
            }
        }
    }

    /// Full-bleed background: the album art scaled up and heavily blurred, reaching under the status bar,
    /// darkened toward the bottom so the controls stay readable. Falls back to the art's average colour.
    private var backdropView: some View {
        ZStack {
            background
            if let backdrop {
                GeometryReader { geo in
                    Image(uiImage: backdrop)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .scaleEffect(1.6)
                        .blur(radius: 60, opaque: true)
                        .clipped()
                }
                .transition(.opacity)
            }
            LinearGradient(colors: [.black.opacity(0.12), .black.opacity(0.32), .black.opacity(0.78)],
                           startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
    }

    /// Drag down to close, following the finger; a short or slow drag springs back.
    private var closeDrag: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .onChanged { g in dragOffset = max(0, g.translation.height) }
            .onEnded { g in
                if g.translation.height > 140 || g.predictedEndTranslation.height > 400 {
                    dismiss()
                } else {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { dragOffset = 0 }
                }
            }
    }

    private var controls: some View {
        VStack(spacing: 22) {
            // Title row
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(player.current?.title ?? "")
                        .font(.system(size: 21, weight: .bold))
                        .lineLimit(1)
                    Text(player.current?.artist ?? "")
                        .font(.system(size: 19))
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                }
                Spacer()
                if let song = player.current, !song.isRemote {
                    Menu {
                        Button { playlistBatch = SongBatch(songs: [song]) } label: {
                            Label("Add to a Playlist…", systemImage: "text.badge.plus")
                        }
                        Button(role: .destructive) { deleteBatch = SongBatch(songs: [song]) } label: {
                            Label("Delete from Library", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 16, weight: .bold))
                            .frame(width: 30, height: 30)
                            .background(.white.opacity(0.15), in: Circle())
                    }
                }
            }

            // Scrubber
            VStack(spacing: 6) {
                ScrubBar(current: displayTime, total: player.duration, scrubbing: $scrubbing, value: $scrubValue) { t in
                    player.seek(to: t)
                }
                HStack {
                    Text(formatTime(displayTime))
                    Spacer()
                    Text("-" + formatTime(max(player.duration - displayTime, 0)))
                }
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.55))
            }

            // Transport
            HStack {
                Button { player.skip(by: -15) } label: {
                    Image(systemName: "gobackward.15").font(.system(size: 26, weight: .medium))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Back 15 seconds")
                Spacer()
                Button { player.previous() } label: {
                    Image(systemName: "backward.fill").font(.system(size: 34))
                }
                Spacer()
                Button { player.toggle() } label: {
                    ZStack {
                        if player.isBuffering {
                            ProgressView().controlSize(.large).tint(.white) // a streamed song is loading
                        } else {
                            Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                                .font(.system(size: 48))
                        }
                    }
                    .frame(width: 64, height: 64)
                    .contentShape(Rectangle())
                }
                Spacer()
                Button { player.next() } label: {
                    Image(systemName: "forward.fill").font(.system(size: 34))
                }
                Spacer()
                Button { player.skip(by: 15) } label: {
                    Image(systemName: "goforward.15").font(.system(size: 26, weight: .medium))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Forward 15 seconds")
            }
            .buttonStyle(.plain)

            // Volume
            HStack(spacing: 10) {
                Image(systemName: "speaker.fill").font(.system(size: 12))
                SystemVolumeSlider().frame(height: 34)
                Image(systemName: "speaker.wave.3.fill").font(.system(size: 12))
            }
            .foregroundStyle(.white.opacity(0.55))

            // Bottom row
            HStack {
                Button { player.toggleShuffle() } label: {
                    Image(systemName: "shuffle")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(player.shuffle ? Color.black : Color.white.opacity(0.75))
                        .frame(width: 36, height: 30)
                        .background(player.shuffle ? Color.white.opacity(0.85) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 7))
                }
                Spacer()
                AirPlayButton().frame(width: 36, height: 36)
                Spacer()
                Button { player.cycleRepeat() } label: {
                    Image(systemName: player.repeatMode.symbol)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(player.repeatMode != .off ? Color.black : Color.white.opacity(0.75))
                        .frame(width: 36, height: 30)
                        .background(player.repeatMode != .off ? Color.white.opacity(0.85) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 7))
                }
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) { showQueue.toggle() }
                } label: {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(showQueue ? Color.black : Color.white.opacity(0.75))
                        .frame(width: 36, height: 30)
                        .background(showQueue ? Color.white.opacity(0.85) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 7))
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
        }
    }
}

// MARK: - Up Next

private struct QueueView: View {
    @EnvironmentObject var player: AudioPlayer

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let song = player.current {
                HStack(spacing: 12) {
                    Artwork(song: song, cornerRadius: 6).frame(width: 60, height: 60)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title).font(.headline).lineLimit(1)
                        Text(song.artist).font(.subheadline).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                    }
                    Spacer()
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 8)
            }

            HStack {
                Text("Playing Next").font(.headline)
                Spacer()
                if player.shuffle { Text("Shuffle").font(.caption).foregroundStyle(.white.opacity(0.6)) }
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)

            let upcoming = Array(player.upNext)
            if upcoming.isEmpty {
                Text(player.repeatMode == .off ? "Nothing queued. Playback stops after this song."
                                               : "Repeat is on — the queue starts over.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.6))
                    .padding(24)
                Spacer()
            } else {
                List {
                    ForEach(Array(upcoming.enumerated()), id: \.offset) { offset, song in
                        Button { player.jump(to: player.index + 1 + offset) } label: {
                            HStack(spacing: 12) {
                                Artwork(song: song, cornerRadius: 4).frame(width: 44, height: 44)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(song.title).lineLimit(1)
                                    Text(song.artist).font(.footnote).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                                }
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(Color.clear)
                        .listRowSeparatorTint(.white.opacity(0.15))
                    }
                    .onMove { player.moveUpcoming(fromOffsets: $0, toOffset: $1) }
                    .onDelete { player.removeUpcoming(atOffsets: $0) }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Scrubber (Apple Music style: thin bar that thickens while dragging)

private struct ScrubBar: View {
    let current: Double
    let total: Double
    @Binding var scrubbing: Bool
    @Binding var value: Double
    let onCommit: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            let shown = scrubbing ? value : current
            let frac = total > 0 ? min(max(shown / total, 0), 1) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.22))
                Capsule().fill(.white.opacity(scrubbing ? 0.95 : 0.7))
                    .frame(width: geo.size.width * frac)
            }
            .frame(height: scrubbing ? 12 : 7)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        guard total > 0, geo.size.width > 0 else { return }
                        scrubbing = true
                        value = min(max(g.location.x / geo.size.width, 0), 1) * total
                    }
                    .onEnded { _ in
                        if scrubbing { onCommit(value) }
                        scrubbing = false
                    }
            )
            .animation(.easeOut(duration: 0.15), value: scrubbing)
        }
        .frame(height: 24)
    }
}

// MARK: - System controls

/// The real system volume slider (also follows the hardware buttons).
private struct SystemVolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: .zero)
        view.tintColor = .white
        view.showsRouteButton = false // AirPlay has its own button below
        view.setVolumeThumbImage(Self.thumb, for: .normal)
        return view
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {}

    private static let thumb: UIImage = {
        let size = CGSize(width: 14, height: 14)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor.white.setFill()
            ctx.cgContext.fillEllipse(in: CGRect(origin: .zero, size: size))
        }
    }()
}

private struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = UIColor.white.withAlphaComponent(0.75)
        v.activeTintColor = .white
        v.prioritizesVideoDevices = false
        return v
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
