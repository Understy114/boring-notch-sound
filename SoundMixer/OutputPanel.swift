import CoreAudio
import SwiftUI

/// The button beside the player controls that opens the speaker and Bluetooth panel.
struct OutputButton: View {
    @EnvironmentObject private var vm: BoringViewModel
    @ObservedObject private var manager = OutputManager.shared
    @State private var isOpen = false

    var body: some View {
        HoverButton(icon: manager.currentIcon) { isOpen.toggle() }
            .help("Speakers and Bluetooth")
            .accessibilityLabel("Speakers and Bluetooth")
            .popover(isPresented: $isOpen, arrowEdge: .bottom) { OutputPanel() }
            // Boring Notch already uses this flag to stay open while a popover is showing.
            .onChange(of: isOpen) { vm.isBatteryPopoverActive = isOpen }
            .onDisappear { if isOpen { vm.isBatteryPopoverActive = false } }
    }
}

struct OutputPanel: View {
    @ObservedObject private var manager = OutputManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .vertical) {
                lists
                ScrollView { lists }
            }
            .frame(maxHeight: 340)

            if let message = manager.message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 8)
                    .padding(.top, 6)
            }
            Divider().padding(.vertical, 6)
            PanelRow(action: manager.openBluetoothSettings) { Text("Bluetooth Settings…") }
        }
        .font(.system(size: 13))
        .padding(8)
        .frame(width: 320)
        .onAppear { manager.panelOpened() }
        .onDisappear { manager.panelClosed() }
    }

    private var lists: some View {
        VStack(alignment: .leading, spacing: 0) {
            header("Play sound on")
            ForEach(manager.outputs) { output in
                let selected = output.uid == manager.currentUID
                PanelRow(action: { manager.select(output) }) {
                    symbol(output.icon, active: selected)
                    Text(output.name).lineLimit(1)
                    Spacer(minLength: 8)
                    if selected { Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)) }
                }
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            header("Bluetooth").padding(.top, 8)
            bluetooth
        }
    }

    @ViewBuilder private var bluetooth: some View {
        switch manager.bluetooth {
        case .waiting: note("Allow Bluetooth to see your headphones.")
        case .off: note("Bluetooth is off.")
        case .denied:
            PanelRow(action: manager.openPrivacySettings) { Text("Allow Bluetooth in Settings…") }
        case .ready where manager.devices.isEmpty: note("No paired headphones or speakers.")
        case .ready:
            ForEach(manager.devices) { device in
                let busy = manager.busy.contains(device.id)
                PanelRow(action: { manager.toggleConnection(device) }) {
                    symbol(OutputRules.icon(transport: kAudioDeviceTransportTypeBluetooth, name: device.name), active: device.isConnected)
                    Text(device.name).lineLimit(1)
                    Spacer(minLength: 8)
                    if let battery = device.battery {
                        Text("\(battery)%").font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    if busy {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(device.isConnected ? "Disconnect" : "Connect")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(device.isConnected ? Color.secondary : Color.effectiveAccent)
                    }
                }
                .disabled(busy)
            }
        }
    }

    private func header(_ text: String) -> some View {
        Text(text).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.vertical, 4)
    }

    private func note(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.vertical, 5)
    }

    private func symbol(_ name: String, active: Bool) -> some View {
        Image(systemName: name).foregroundStyle(active ? Color.effectiveAccent : Color.secondary).frame(width: 22)
    }
}

private struct PanelRow<Content: View>: View {
    let action: () -> Void
    @ViewBuilder let content: Content
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) { content }
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .padding(.horizontal, 8)
                .background(.primary.opacity(hovering ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
