import SwiftUI

struct SoundView: View {
    @ObservedObject private var mixer = SoundMixer.shared
    private let columns = [GridItem(.flexible(), spacing: 24), GridItem(.flexible())]

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 16) {
                MacVolumeRow()
                SyncButton(mixer: mixer)
            }
            .frame(height: 28)

            Rectangle().fill(.white.opacity(0.08)).frame(height: 1)

            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.top, 6)
        .onAppear { mixer.setVisible(true) }
        .onDisappear { mixer.setVisible(false) }
    }

    @ViewBuilder private var content: some View {
        if mixer.access == .denied {
            VStack(spacing: 8) {
                Text("Allow audio recording to change app volumes. Nothing is recorded.")
                    .font(.callout)
                    .foregroundStyle(.gray)
                Button("Open Settings") { mixer.openPrivacySettings() }
                    .buttonStyle(PillButtonStyle())
            }
        } else if mixer.apps.isEmpty {
            Label("No apps are playing sound", systemImage: "speaker.zzz")
                .font(.callout)
                .foregroundStyle(.gray)
        } else {
            VStack(spacing: 2) {
                ScrollView(.vertical) {
                    LazyVGrid(columns: columns, spacing: 6) {
                        ForEach(mixer.apps, id: \.id) { AppVolumeRow(app: $0, mixer: mixer) }
                    }
                    .padding(.top, 2)
                    .padding(.bottom, 12)
                }
                .scrollIndicators(.never)
                .mask {
                    VStack(spacing: 0) {
                        Color.black
                        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 14)
                    }
                }
                .animation(.smooth(duration: 0.25), value: mixer.visibleIDs)
                if let problem = mixer.problem {
                    Text(problem).font(.caption2).foregroundStyle(.orange)
                }
            }
        }
    }
}

private struct MacVolumeRow: View {
    @ObservedObject private var volume = VolumeManager.shared

    private var icon: String {
        if volume.isMuted || volume.rawVolume == 0 { return "speaker.slash.fill" }
        return volume.rawVolume < 0.5 ? "speaker.wave.1.fill" : "speaker.wave.3.fill"
    }

    var body: some View {
        HStack(spacing: 10) {
            Button { volume.toggleMuteAction() } label: {
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(volume.isMuted ? "Unmute Mac" : "Mute Mac")
            LevelSlider(label: "Mac volume", level: Double(volume.rawVolume), color: .white,
                        onChange: { volume.setAbsolute(Float32($0)) })
        }
    }
}

private struct SyncButton: View {
    @ObservedObject var mixer: SoundMixer

    var body: some View {
        Button {
            withAnimation(.smooth(duration: 0.3)) { mixer.model.canUndo ? mixer.undoSync() : mixer.syncAll() }
        } label: {
            Text(title).monospacedDigit().contentTransition(.numericText()).frame(width: 90)
        }
        .buttonStyle(PillButtonStyle())
        .disabled(mixer.apps.isEmpty || mixer.access == .denied)
        .opacity(mixer.apps.isEmpty || mixer.access == .denied ? 0.4 : 1)
    }

    private var title: String {
        if mixer.model.canUndo { return "Undo" }
        guard let level = mixer.syncLevel else { return "Sync all" }
        return "Sync all to \(percent(level))"
    }
}

private struct AppVolumeRow: View {
    let app: AudioApp
    @ObservedObject var mixer: SoundMixer
    @State private var hovering = false

    var body: some View {
        let setting = mixer.model.setting(for: app.id)
        HStack(spacing: 10) {
            Button { withAnimation(.smooth(duration: 0.2)) { mixer.toggleMute(app.id) } } label: {
                icon
                    .frame(width: 26, height: 26)
                    .overlay {
                        if setting.muted || hovering {
                            Image(systemName: setting.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 26, height: 26)
                                .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .accessibilityLabel(setting.muted ? "Unmute \(app.name)" : "Mute \(app.name)")

            VStack(alignment: .leading, spacing: 1) {
                Text(app.name)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                LevelSlider(label: "\(app.name) volume", level: setting.level, color: .effectiveAccent,
                            onChange: { mixer.setLevel($0, for: app.id) },
                            onDrag: { mixer.setDragging($0 ? app.id : nil) })
            }
        }
        .frame(height: 32)
        .opacity(setting.muted ? 0.5 : 1)
    }

    @ViewBuilder private var icon: some View {
        if let image = app.icon {
            Image(nsImage: image).resizable()
        } else {
            Image(systemName: "app.fill").foregroundStyle(.gray)
        }
    }
}

/// Boring Notch's own slider with a percentage beside it.
private struct LevelSlider: View {
    let label: String
    let level: Double
    let color: Color
    let onChange: (Double) -> Void
    var onDrag: (Bool) -> Void = { _ in }

    @State private var dragging = false
    @State private var lastDragged = Date.distantPast

    var body: some View {
        HStack(spacing: 8) {
            CustomSlider(value: Binding(get: { level }, set: onChange), range: 0...1, color: color,
                         dragging: $dragging, lastDragged: $lastDragged)
                .frame(height: 10)
            Text(percent(level))
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(.gray)
                .frame(width: 34, alignment: .trailing)
        }
        .onChange(of: dragging) { _, isDragging in hold(isDragging) }
        .onDisappear { if dragging { hold(false) } }
        .accessibilityRepresentation {
            Slider(value: Binding(get: { level }, set: onChange), in: 0...1) { Text(label) }
        }
    }

    /// Keeps the notch open if the pointer slips off it during a drag.
    private func hold(_ active: Bool) {
        if active { SharingStateManager.shared.beginInteraction() } else { SharingStateManager.shared.endInteraction() }
        onDrag(active)
    }
}

private struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(height: 24)
            .background(Color(nsColor: .secondarySystemFill), in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private func percent(_ level: Double) -> String { "\(Int((level * 100).rounded()))%" }
