import SwiftUI

struct NowPlayingView: View {
    @EnvironmentObject var player: AudioPlayer
    @Environment(\.dismiss) private var dismiss

    // Local scrub state so dragging doesn't fight the 0.5s ticker.
    @State private var scrubbing = false
    @State private var scrubValue: Double = 0

    private var displayTime: Double { scrubbing ? scrubValue : player.currentTime }

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(.secondary)
                .frame(width: 36, height: 5)
                .padding(.top, 10)

            Spacer(minLength: 0)

            Artwork(song: player.current, cornerRadius: 14)
                .frame(maxWidth: 340)
                .padding(.horizontal, 32)
                .shadow(color: .black.opacity(0.5), radius: 20, y: 10)
                .scaleEffect(player.isPlaying ? 1 : 0.86)
                .animation(.spring(response: 0.4, dampingFraction: 0.7), value: player.isPlaying)

            Spacer(minLength: 0)

            VStack(spacing: 24) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(player.current?.title ?? "")
                            .font(.title2.bold())
                            .lineLimit(1)
                        Text(player.current?.artist ?? "")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }

                // Scrubber
                VStack(spacing: 4) {
                    Slider(
                        value: Binding(
                            get: { displayTime },
                            set: { scrubValue = $0 }
                        ),
                        in: 0...max(player.duration, 1),
                        onEditingChanged: { editing in
                            if editing {
                                scrubbing = true
                            } else {
                                player.seek(to: scrubValue)
                                scrubbing = false
                            }
                        }
                    )
                    .tint(Theme.accent)

                    HStack {
                        Text(formatTime(displayTime))
                        Spacer()
                        Text("-" + formatTime(max(player.duration - displayTime, 0)))
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                // Transport
                HStack {
                    Spacer()
                    Button { player.previous() } label: {
                        Image(systemName: "backward.fill").font(.system(size: 32))
                    }
                    Spacer()
                    Button { player.toggle() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 52))
                    }
                    Spacer()
                    Button { player.next() } label: {
                        Image(systemName: "forward.fill").font(.system(size: 32))
                    }
                    Spacer()
                }
                .foregroundStyle(.primary)
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            ZStack {
                Artwork(song: player.current, cornerRadius: 0)
                    .scaledToFill()
                    .blur(radius: 60)
                    .opacity(0.5)
                LinearGradient(
                    colors: [.black.opacity(0.2), .black.opacity(0.75)],
                    startPoint: .top, endPoint: .bottom)
            }
            .ignoresSafeArea()
        )
    }
}
