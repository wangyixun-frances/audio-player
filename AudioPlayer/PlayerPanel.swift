import SwiftUI

struct PlayerPanel: View {
    @EnvironmentObject private var player: PlayerController
    @State private var isScrubbing = false
    @State private var scrubTime: TimeInterval = 0
    @State private var showAddSpeed = false
    @State private var speedInput = ""
    @State private var showManageSpeeds = false

    private var shownTime: TimeInterval { isScrubbing ? scrubTime : player.currentTime }

    var body: some View {
        VStack(spacing: 14) {
            header
            scrubber
            controls
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 8)
        .background(
            UnevenRoundedRectangle(topLeadingRadius: 20, topTrailingRadius: 20)
                .fill(Theme.surface)
                // Two stacked shadows cast upward onto the tracks: a wide, soft one
                // for depth and a tight one that darkens the edge itself.
                .shadow(color: .black.opacity(0.9), radius: 5, y: 0)
                .shadow(color: .black.opacity(0.7), radius: 3, y: 0)
                .ignoresSafeArea(edges: .bottom)
        )
        .alert("Add Speed", isPresented: $showAddSpeed) {
            TextField("e.g. 1.3", text: $speedInput)
                .keyboardType(.decimalPad)
            Button("Add") {
                if let speed = parsedSpeed { player.addSpeed(speed) }
            }
            .disabled(parsedSpeed == nil)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Enter a speed between 0.1x and 3x.")
        }
        .sheet(isPresented: $showManageSpeeds) {
            ManageSpeedsView()
        }
    }

    /// Title and author, centered, with the ⋯ menu in the top-right corner.
    private var header: some View {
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
        // Keeps long titles clear of the ⋯ button on the right (and balanced on the left).
        .padding(.horizontal, 44)
        .frame(maxWidth: .infinity, minHeight: 36)
        .overlay(alignment: .topTrailing) { moreMenu }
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

    /// The ⋯ menu: Apple's native menu with a "Playback Speed" section listing the
    /// speeds inline. No submenu, so nothing opens on top of the menu.
    private var moreMenu: some View {
        Menu {
            Section("Playback Speed") {
                Picker("Playback Speed", selection: Binding(get: { player.rate }, set: { player.setRate($0) })) {
                    ForEach(player.speedOptions, id: \.self) { speed in
                        Text(speedLabel(speed)).tag(speed)
                    }
                }
                .pickerStyle(.inline)

                Button {
                    speedInput = ""
                    showAddSpeed = true
                } label: {
                    Label("Add Speed…", systemImage: "plus")
                }
                if !player.customSpeeds.isEmpty {
                    Button {
                        showManageSpeeds = true
                    } label: {
                        Label("Manage…", systemImage: "slider.horizontal.3")
                    }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.text)
                .frame(width: 36, height: 36)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("More options")
    }

    /// The typed speed, if it's a number from 0.1 to 3. Accepts "1,3" and "1.3x".
    private var parsedSpeed: Float? {
        let text = speedInput
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: CharacterSet(charactersIn: "xX "))
        guard let value = Float(text) else { return nil }
        let rounded = (value * 100).rounded() / 100
        return PlayerController.speedRange.contains(rounded) ? rounded : nil
    }
}

func speedLabel(_ speed: Float) -> String {
    String(format: "%gx", Double(speed))
}

/// Lists the user's added speeds so they can be removed. 1x is always kept.
struct ManageSpeedsView: View {
    @EnvironmentObject private var player: PlayerController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Text(speedLabel(PlayerController.defaultSpeed))
                        Spacer()
                        Text("Default").foregroundStyle(Theme.secondaryText)
                    }
                    ForEach(player.customSpeeds, id: \.self) { speed in
                        Text(speedLabel(speed))
                    }
                    .onDelete { offsets in
                        player.removeSpeeds(offsets.map { player.customSpeeds[$0] })
                    }
                } footer: {
                    Text("Swipe left on a speed to remove it.")
                }
            }
            .navigationTitle("Manage Speeds")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onChange(of: player.customSpeeds) { _, speeds in
                if speeds.isEmpty { dismiss() }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
