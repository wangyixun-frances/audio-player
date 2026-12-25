import SwiftUI

struct PlayerPanel: View {
    @EnvironmentObject private var player: PlayerController
    @State private var isScrubbing = false
    @State private var scrubTime: TimeInterval = 0

    private var shownTime: TimeInterval { isScrubbing ? scrubTime : player.currentTime }

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 2) {
                Text(player.currentTrack?.title ?? "")
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                if let author = player.currentTrack?.author {
                    Text(author)
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                        .lineLimit(1)
                }
            }

            scrubber
            controls
            speedMenu
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 8)
        .background(
            UnevenRoundedRectangle(topLeadingRadius: 20, topTrailingRadius: 20)
                .fill(Theme.surface)
                .ignoresSafeArea(edges: .bottom)
        )
    }

    private var scrubber: some View {
        VStack(spacing: 4) {
            Slider(
                value: Binding(
                    get: { shownTime },
                    set: { scrubTime = $0; isScrubbing = true }
                ),
                in: 0...max(player.duration, 0.1)
            ) { editing in
                if !editing && isScrubbing {
                    player.seek(to: scrubTime)
                    isScrubbing = false
                }
            }
            .tint(Theme.accent)

            HStack {
                Text(formatTime(shownTime))
                Spacer()
                Text("-" + formatTime(max(player.duration - shownTime, 0)))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(Theme.secondaryText)
        }
    }

    private var controls: some View {
        HStack(spacing: 0) {
            controlButton("backward.end.fill", size: 20, label: "Previous track") { player.previousTrack() }
            Spacer()
            controlButton("gobackward.10", size: 34, label: "Back 10 seconds") { player.skip(by: -PlayerController.skipInterval) }
            Spacer()
            Button { player.togglePlayPause() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 32, weight: .bold))
                    .foregroundStyle(Theme.background)
                    .frame(width: 76, height: 76)
                    .background(Theme.accent, in: Circle())
            }
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            Spacer()
            controlButton("goforward.10", size: 34, label: "Forward 10 seconds") { player.skip(by: PlayerController.skipInterval) }
            Spacer()
            controlButton("forward.end.fill", size: 20, label: "Next track") { player.nextTrack() }
        }
        .buttonStyle(.plain)
    }

    private func controlButton(_ symbol: String, size: CGFloat, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(Theme.text)
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    private var speedMenu: some View {
        Menu {
            Picker("Speed", selection: Binding(get: { player.rate }, set: { player.setRate($0) })) {
                ForEach(PlayerController.speeds, id: \.self) { speed in
                    Text(speedLabel(speed)).tag(speed)
                }
            }
        } label: {
            Text(speedLabel(player.rate))
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(Theme.accent)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .overlay(Capsule().stroke(Theme.accent, lineWidth: 1))
        }
        .accessibilityLabel("Playback speed \(speedLabel(player.rate))")
    }

    private func speedLabel(_ speed: Float) -> String {
        String(format: "%gx", Double(speed))
    }
}
