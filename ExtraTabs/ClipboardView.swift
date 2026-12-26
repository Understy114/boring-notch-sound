import SwiftUI

struct ClipboardView: View {
    @ObservedObject private var clipboard = ClipboardManager.shared

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                Text(clipboard.canPaste ? "Click to paste" : "Click to copy").foregroundStyle(.white)
                QuestionMark("Your last \(ClipboardStore.most) copies. They're only kept until the app closes, and passwords from password managers are skipped.")
                if !clipboard.canPaste {
                    Button("Allow one-click paste") { XPCHelperClient.shared.requestAccessibilityAuthorization() }.foregroundStyle(.blue)
                    QuestionMark("Pasting for you needs Accessibility permission in System Settings. Without it, a click copies and you press Command-V.")
                }
                Spacer(minLength: 0)
                if !clipboard.store.items.isEmpty { Button("Clear all") { withAnimation(.smooth(duration: 0.2)) { clipboard.clear() } }.foregroundStyle(.gray) }
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .medium))
            .frame(height: 16)
            if clipboard.store.items.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "doc.on.clipboard").font(.system(size: 18))
                    Text(clipboard.blocked ? "macOS is blocking clipboard access. Allow it in System Settings, under Privacy & Security." : "Things you copy will show up here").font(.system(size: 11))
                }
                .foregroundStyle(.gray)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                FadingScroll {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 6) {
                        ForEach(clipboard.store.items) { ClipboardRow(item: $0, clipboard: clipboard) }
                    }
                }
            }
        }
        .padding(.top, 8)
        .explanationBubbles()
        .task { await clipboard.checkAccess() }
    }
}

private struct ClipboardRow: View {
    let item: ClipboardItem
    @ObservedObject var clipboard: ClipboardManager
    @State private var hovering = false

    var body: some View {
        let used = clipboard.used == item.id
        Button { clipboard.use(item) } label: {
            HStack(spacing: 7) {
                preview.frame(width: 20, height: 20)
                Text(used ? (clipboard.canPaste ? "Pasted" : "Copied, press ⌘V") : item.title)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(item.kind == .files ? .middle : .tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if used {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.green)
                } else if !hovering, let icon = clipboard.icon(item.app) {
                    Image(nsImage: icon).resizable().frame(width: 14, height: 14)
                } else {
                    Color.clear.frame(width: 14, height: 14)
                }
            }
            .font(.system(size: 11))
            .padding(.horizontal, 7)
            .frame(height: 29)
            .background(.white.opacity(hovering ? 0.14 : 0.07), in: RoundedRectangle(cornerRadius: 8))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            if hovering, !used {
                Button { withAnimation(.smooth(duration: 0.2)) { clipboard.remove(item) } } label: {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.gray).frame(width: 26, height: 29).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove")
            }
        }
        .onHover { hovering = $0 }
        .accessibilityLabel(item.title)
    }

    @ViewBuilder private var preview: some View {
        if let image = clipboard.thumbnail(item) {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill).frame(width: 20, height: 20).clipShape(RoundedRectangle(cornerRadius: 4))
        } else {
            Image(systemName: ["text": "text.alignleft", "link": "link", "image": "photo", "files": "doc.fill"]["\(item.kind)"] ?? "doc")
                .font(.system(size: 11)).foregroundStyle(.gray)
        }
    }
}
