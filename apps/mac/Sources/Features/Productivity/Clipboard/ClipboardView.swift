import AppKit
import ApplicationServices
import SwiftUI
import UniformTypeIdentifiers

enum ClipboardFilter: Hashable {
    case all
    case pinned
    case kind(ClipboardItemKind)

    var label: String {
        switch self {
        case .all:            return tr("Tout")
        case .pinned:         return tr("Épinglés")
        case .kind(let kind): return kind.label
        }
    }
}

/// Ultra-compact structured Clipboard History inside the Notch:
/// single-row toolbar (Search + Filter Menu + Clear + Hub), dense 1-line scannable items, 1-click Coller, and secondary actions Menu.
struct ClipboardView: View {
    @ObservedObject private var clipManager = ClipboardManager.shared
    @ObservedObject var state: AppState = AppState.shared
    var isActiveHost: Bool = true

    @State private var searchText: String = ""
    @State private var filter: ClipboardFilter = .all
    @State private var selectedId: UUID? = nil
    @State private var previewItem: ClipboardItem? = nil
    @State private var showAccessibilityBanner: Bool = false
    @State private var sentToNotesId: UUID? = nil
    @State private var keyMonitor: Any? = nil
    @FocusState private var searchFocused: Bool
    @Environment(\.notchSize) private var notchSize
    private var narrow: Bool { notchSize != .large }

    private static let filterChoices: [ClipboardFilter] = [
        .all, .pinned, .kind(.text), .kind(.image), .kind(.link), .kind(.file), .kind(.color)
    ]

    private static let quickDigitKeyCodes: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
    private static let azertyTopRowChars: [String] = ["&", "é", "\"", "'", "(", "-", "è", "_", "ç"]

    private var filteredItems: [ClipboardItem] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return clipManager.history.filter { item in
            switch filter {
            case .all:
                break
            case .pinned:
                if !item.isPinned { return false }
            case .kind(let k):
                if item.kind != k { return false }
            }

            if !q.isEmpty {
                let hay = [
                    item.displaySummary,
                    item.text ?? "",
                    item.sourceAppName ?? "",
                    (item.filePaths ?? []).joined(separator: " ")
                ].joined(separator: " ").lowercased()
                if !hay.contains(q) { return false }
            }
            return true
        }
    }

    private var selectedIndex: Int {
        guard let selectedId,
              let idx = filteredItems.firstIndex(where: { $0.id == selectedId }) else {
            return 0
        }
        return idx
    }

    var body: some View {
        ZStack {
            if clipManager.isLocked {
                lockedView
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 6) {
                    compactToolbar

                    if showAccessibilityBanner {
                        accessibilityBanner
                    }

                    itemsList
                }
                .padding(.horizontal, 10)
                .padding(.top, 4)
                .padding(.bottom, 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if let item = previewItem {
                    previewOverlay(item)
                }
            }
        }
        .onAppear {
            if clipManager.isLocked {
                clipManager.refreshAuthAvailability()
                searchFocused = false
            } else {
                clipManager.markActivity()
                syncInitialSelection()
            }
            installKeyMonitorIfNeeded()
            if isActiveHost && !clipManager.isLocked {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    if !clipManager.isLocked,
                       (state.view == .clipboard || NSApp.keyWindow?.title == "Nook — Presse-papier") {
                        searchFocused = true
                    }
                }
            }
        }
        .onDisappear {
            searchFocused = false
            removeKeyMonitor()
        }
        .onChange(of: clipManager.isLocked) { _, locked in
            if locked {
                searchFocused = false
                previewItem = nil
                selectedId = nil
            } else {
                clipManager.markActivity()
                syncInitialSelection()
                if isActiveHost {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        if !clipManager.isLocked,
                           (state.view == .clipboard || NSApp.keyWindow?.title == "Nook — Presse-papier") {
                            searchFocused = true
                        }
                    }
                }
            }
        }
        .onChange(of: searchText) { _, _ in
            clipManager.markActivity()
        }
        .onChange(of: filter) { _, _ in
            clipManager.markActivity()
        }
        .onChange(of: isActiveHost) { _, active in
            if active {
                if !clipManager.isLocked {
                    clipManager.markActivity()
                    syncInitialSelection()
                }
                installKeyMonitorIfNeeded()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    if !clipManager.isLocked,
                       (state.view == .clipboard || NSApp.keyWindow?.title == "Nook — Presse-papier") {
                        searchFocused = true
                    }
                }
            } else {
                searchFocused = false
                removeKeyMonitor()
                previewItem = nil
            }
        }
        .onChange(of: filteredItems.map(\.id)) { _, ids in
            guard !clipManager.isLocked else { return }
            if let current = selectedId, ids.contains(current) { return }
            selectedId = ids.first
        }
    }

    private var lockedView: some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 12) {
                Spacer(minLength: 0)

                ZStack {
                    Circle()
                        .fill(Color.black)
                        .frame(width: 42, height: 42)
                    Circle()
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.8)
                        .frame(width: 42, height: 42)
                    Image(systemName: clipManager.biometricAvailable ? "touchid" : "lock.fill")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundColor(MarkTheme.textPrimary)
                }

                VStack(spacing: 3) {
                    Text(tr("Presse-papier protégé"))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(MarkTheme.textPrimary)

                    HStack(spacing: 5) {
                        Text(tr("Touch ID ou mot de passe"))
                        Text("·")
                        Text(clipManager.autoLockLabel)
                    }
                    .font(.system(size: 10.5))
                    .foregroundColor(MarkTheme.textMuted)
                }

                if let err = clipManager.authError, !err.isEmpty {
                    Text(err)
                        .font(.system(size: 10))
                        .foregroundColor(Color(hex: "#D1D5DB"))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                }

                #if !APPSTORE
                if FaceUnlockManager.shared.isReady {
                    Button(tr("Avec mon visage")) { clipManager.unlockWithFace() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(Color(hex: "#F5F6F8"))
                }
                #endif
                
                Button {
                    clipManager.unlockWithSystemAuth()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: clipManager.biometricAvailable ? "touchid" : "lock.open.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(clipManager.isAuthenticating ? tr("Vérification…") : tr("Déverrouiller"))
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .padding(.horizontal, 20)
                    .frame(height: 30)
                    .background(Color(hex: "#F5F6F8"))
                    .foregroundColor(Color(hex: "#0A0B0E"))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(clipManager.isAuthenticating)

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            #if !APPSTORE
            Button {
                NotificationCenter.default.post(name: .islandCollapse, object: nil)
                FlowHubController.shared.show(.markClipboard)
            } label: {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(MarkTheme.textMuted)
                    .frame(width: 24, height: 24)
                    .background(Color.black)
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75))
                    .clipShape(Circle())
            }
            .buttonStyle(.plain)
            .help(tr("Ouvrir dans Nook Hub"))
            #endif
        }
    }

    // MARK: - Single Unified Top Toolbar

    private var compactToolbar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(MarkTheme.textSecondary)
                TextField(String(localized: "nook.clip.search"), text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundColor(MarkTheme.textPrimary)
                    .focused($searchFocused)
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10.5))
                            .foregroundColor(MarkTheme.textMuted)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: 27)
            .background(Color.black)
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
            )
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

            Menu {
                ForEach(Self.filterChoices, id: \.self) { choice in
                    Button {
                        filter = choice
                    } label: {
                        if filter == choice {
                            Label(choice.label, systemImage: "checkmark")
                        } else {
                            Text(choice.label)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(filter.label)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(MarkTheme.textPrimary)
                    Text("\(filteredItems.count)")
                        .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                        .foregroundColor(MarkTheme.textMuted)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(MarkTheme.textMuted)
                }
                .padding(.horizontal, 9)
                .frame(height: 27)
                .background(filter == .all ? Color.black : Color(hex: "#141416"))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(filter == .all ? Color.white.opacity(0.10) : Color.white.opacity(0.24), lineWidth: 0.75)
                )
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Button {
                clipManager.clear(includePinned: false)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 10.5))
                    .foregroundColor(MarkTheme.textSecondary)
                    .frame(width: 27, height: 27)
                    .background(Color.black)
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(tr("Vider les éléments non épinglés"))

            if clipManager.lockEnabled {
                Button {
                    previewItem = nil
                    clipManager.lock()
                } label: {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 10.5))
                        .foregroundColor(MarkTheme.textSecondary)
                        .frame(width: 27, height: 27)
                        .background(Color.black)
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75))
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .help(tr("Verrouiller le presse-papier"))
            }

            #if !APPSTORE
            if !narrow {
            Button {
                NotificationCenter.default.post(name: .islandCollapse, object: nil)
                FlowHubController.shared.show(.markClipboard)
            } label: {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(MarkTheme.textSecondary)
                    .frame(width: 27, height: 27)
                    .background(Color.black)
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(tr("Ouvrir dans Nook Hub"))
            }
            #endif
        }
    }

    private var accessibilityBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 10.5))
                .foregroundColor(Color(hex: "#F5F6F8"))
            Text(tr("Autorisez Accessibilité pour le collage auto (⌘V)."))
                .font(.system(size: 10))
                .foregroundColor(.white.opacity(0.9))
                .lineLimit(1)
            Spacer()
            Button(tr("Autoriser")) {
                let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
                _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
                showAccessibilityBanner = false
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Color.white.opacity(0.09))
        .cornerRadius(7)
    }

    private var itemsList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 4) {
                    if filteredItems.isEmpty {
                        VStack(spacing: 6) {
                            Image(systemName: "doc.on.clipboard")
                                .font(.system(size: 18))
                                .foregroundColor(MarkTheme.textMuted)
                            Text(clipManager.history.isEmpty ? tr("Copiez un texte, un lien ou une image (⌘C).") : tr("Aucun résultat pour ce filtre."))
                                .font(.system(size: 11))
                                .foregroundColor(MarkTheme.textSecondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 26)
                    } else {
                        ForEach(Array(filteredItems.enumerated()), id: \.element.id) { index, item in
                            ClipboardRowView(
                                item: item,
                                index: index,
                                isSelected: (selectedId ?? filteredItems.first?.id) == item.id,
                                justSentToNotes: sentToNotesId == item.id,
                                onSelect: { selectedId = item.id },
                                onPaste: { triggerPaste(item, plainText: false) },
                                onPastePlain: { triggerPaste(item, plainText: true) },
                                onCopy: { clipManager.copyToPasteboard(item) },
                                onPin: { clipManager.togglePin(id: item.id) },
                                onPreview: { previewItem = item },
                                onSendToNotes: { sendToNotes(item) },
                                onDelete: { clipManager.remove(id: item.id) }
                            )
                            .id(item.id)
                            .onDrag { makeDragProvider(for: item) }
                        }
                    }
                }
                .padding(.vertical, 1)
            }
            .onChange(of: selectedId) { _, newId in
                if let newId {
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo(newId, anchor: .center)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func previewOverlay(_ item: ClipboardItem) -> some View {
        VStack(spacing: 8) {
            HStack {
                Image(systemName: item.kind.icon)
                    .font(.system(size: 11))
                Text(item.displaySummary)
                    .font(.system(size: 11.5, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                Button(String(localized: "nook.clip.paste")) {
                    previewItem = nil
                    triggerPaste(item, plainText: false)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)

                Button(action: { previewItem = nil }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13.5))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }

            if item.kind == .image, let img = clipManager.image(for: item) {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .cornerRadius(8)
            } else {
                ScrollView {
                    Text(item.plainTextRepresentation ?? item.displaySummary)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .cornerRadius(10)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.14), lineWidth: 1))
        .padding(4)
    }

    // MARK: - Actions

    private func syncInitialSelection() {
        if selectedId == nil || !filteredItems.contains(where: { $0.id == selectedId }) {
            selectedId = filteredItems.first?.id
        }
    }

    private func triggerPaste(_ item: ClipboardItem, plainText: Bool) {
        guard !clipManager.isLocked else { return }
        if !AXIsProcessTrusted() {
            showAccessibilityBanner = true
        }
        clipManager.pasteDirectly(item, plainText: plainText)
    }

    private func sendToNotes(_ item: ClipboardItem) {
        guard !clipManager.isLocked else { return }
        clipManager.markActivity()
        let snippet: String
        switch item.kind {
        case .text, .link, .color:
            snippet = item.text ?? ""
        case .file:
            snippet = (item.filePaths ?? []).joined(separator: "\n")
        case .image:
            if let url = clipManager.imageURL(for: item) {
                snippet = "![\(item.displaySummary)](\(url.path))"
            } else {
                snippet = item.displaySummary
            }
        }
        NotesManager.shared.appendSnippet(snippet)
        sentToNotesId = item.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            if sentToNotesId == item.id {
                sentToNotesId = nil
            }
        }
    }

    private func makeDragProvider(for item: ClipboardItem) -> NSItemProvider {
        switch item.kind {
        case .image:
            if let url = clipManager.imageURL(for: item) {
                return NSItemProvider(object: url as NSURL)
            }
            if let img = clipManager.image(for: item) {
                return NSItemProvider(object: img)
            }
        case .file:
            if let first = item.filePaths?.first {
                return NSItemProvider(object: URL(fileURLWithPath: first) as NSURL)
            }
        case .text, .link, .color:
            break
        }
        return NSItemProvider(object: (item.plainTextRepresentation ?? item.displaySummary) as NSString)
    }

    // MARK: - Keyboard handling

    private func isContextFocusedForShortcuts() -> Bool {
        guard isActiveHost else { return false }
        if NSApp.keyWindow?.title == "Nook — Presse-papier" { return true }
        if state.mode == .expanded && !state.isSplitMode && state.view == .clipboard { return true }
        if state.mode == .expanded && state.isSplitMode && searchFocused { return true }
        return false
    }

    private func installKeyMonitorIfNeeded() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            var consumed = false
            MainActor.assumeIsolated {
                consumed = self.handleLocalKey(event)
            }
            return consumed ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let m = keyMonitor {
            NSEvent.removeMonitor(m)
            keyMonitor = nil
        }
    }

    private func handleLocalKey(_ event: NSEvent) -> Bool {
        guard isContextFocusedForShortcuts() else { return false }
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])

        if clipManager.isLocked {
            if event.keyCode == 36 && mods.isEmpty {
                clipManager.unlockWithSystemAuth()
                return true
            }
            return false
        }

        clipManager.markActivity()
        let items = filteredItems

        if event.keyCode == 53, previewItem != nil {
            previewItem = nil
            return true
        }

        if mods.contains(.command) && !mods.contains(.option) && !mods.contains(.control) {
            if let digitIdx = Self.quickDigitKeyCodes.firstIndex(of: event.keyCode) {
                if items.indices.contains(digitIdx) {
                    triggerPaste(items[digitIdx], plainText: false)
                    return true
                }
            }
            if let ch = event.charactersIgnoringModifiers?.lowercased(),
               let idx = Self.azertyTopRowChars.firstIndex(of: ch) ?? ["1","2","3","4","5","6","7","8","9"].firstIndex(of: ch) {
                if items.indices.contains(idx) {
                    triggerPaste(items[idx], plainText: false)
                    return true
                }
            }
        }

        if mods == .command && event.keyCode == 35 {
            if items.indices.contains(selectedIndex) {
                clipManager.togglePin(id: items[selectedIndex].id)
                return true
            }
        }

        if mods == .command && event.keyCode == 51 {
            if items.indices.contains(selectedIndex) {
                let nextIdx = min(selectedIndex, max(0, items.count - 2))
                let targetId = items[selectedIndex].id
                clipManager.remove(id: targetId)
                let remaining = filteredItems
                selectedId = remaining.indices.contains(nextIdx) ? remaining[nextIdx].id : remaining.first?.id
                return true
            }
        }

        if mods == .command && event.keyCode == 16 {
            if items.indices.contains(selectedIndex) {
                previewItem = (previewItem?.id == items[selectedIndex].id) ? nil : items[selectedIndex]
                return true
            }
        }

        guard !items.isEmpty else { return false }

        if event.keyCode == 125 && mods.isEmpty {
            let next = min(items.count - 1, selectedIndex + 1)
            selectedId = items[next].id
            return true
        }

        if event.keyCode == 126 && mods.isEmpty {
            let prev = max(0, selectedIndex - 1)
            selectedId = items[prev].id
            return true
        }

        if event.keyCode == 36 && (mods.isEmpty || mods == .shift) {
            triggerPaste(items[selectedIndex], plainText: mods == .shift)
            return true
        }

        return false
    }
}

// MARK: - Dense 1-line Row View

private struct ClipboardRowView: View {
    let item: ClipboardItem
    let index: Int
    let isSelected: Bool
    let justSentToNotes: Bool
    let onSelect: () -> Void
    let onPaste: () -> Void
    let onPastePlain: () -> Void
    let onCopy: () -> Void
    let onPin: () -> Void
    let onPreview: () -> Void
    let onSendToNotes: () -> Void
    let onDelete: () -> Void

    @State private var isHovered = false
    @Environment(\.notchSize) private var notchSize
    private var narrow: Bool { notchSize != .large }

    private var singleLineText: String {
        item.displaySummary
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        HStack(spacing: 8) {
            leadingThumbnail

            Text(singleLineText.isEmpty ? item.displaySummary : singleLineText)
                .font(.system(size: 11.5, weight: .medium, design: item.kind == .color ? .monospaced : .default))
                .foregroundColor(MarkTheme.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 4)

            if item.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 9))
                    .foregroundColor(Color(hex: "#F5F6F8"))
            }

            if !(isHovered || isSelected) {
                HStack(spacing: 4) {
                    if let app = item.sourceAppName, !app.isEmpty, !narrow {
                        Text(app)
                            .lineLimit(1)
                    }
                    Text((narrow ? "" : "· ") + relativeTime(item.timestamp)).lineLimit(1).fixedSize()
                }
                .font(.system(size: 9.5))
                .foregroundColor(.secondary.opacity(0.8))
            }

            if index < 9, !(narrow && (isHovered || isSelected)) {
                Text("⌘\(index + 1)")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundColor(.secondary.opacity(0.8))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.06))
                    .cornerRadius(4)
            }

            if isHovered || isSelected {
                HStack(spacing: 4) {
                    if !narrow { Button(action: onPin) {
                        Image(systemName: item.isPinned ? "pin.fill" : "pin")
                            .font(.system(size: 10))
                            .foregroundColor(item.isPinned ? Color(hex: "#F5F6F8") : .secondary)
                            .frame(width: 22, height: 22)
                            .background(Color.white.opacity(0.07))
                            .cornerRadius(5)
                    }
                    .buttonStyle(.plain)
                    .help(tr("Épingler (⌘P)")) }

                    Button(String(localized: "nook.clip.paste")) {
                        onPaste()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(Color(hex: "#0A0B0E"))
                    .padding(.horizontal, 10)
                    .frame(height: 22)
                    .background(Color(hex: "#F5F6F8"))
                    .clipShape(Capsule())

                    Menu {
                        if narrow { Button(item.isPinned ? tr("Désépingler (⌘P)") : tr("Épingler (⌘P)"), action: onPin) }
                        Button(tr("Coller sans formatage (⇧↩)"), action: onPastePlain)
                        Button(tr("Copier seulement"), action: onCopy)
                        Button(tr("Aperçu (⌘Y)"), action: onPreview)
                        Button(justSentToNotes ? tr("Envoyé ✓") : tr("Envoyer vers Bloc-notes"), action: onSendToNotes)
                        Divider()
                        Button(tr("Supprimer (⌘⌫)"), role: .destructive, action: onDelete)
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(MarkTheme.textSecondary)
                            .frame(width: 22, height: 22)
                            .background(Color.white.opacity(0.07))
                            .clipShape(Circle())
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            isSelected
                ? Color(hex: "#0A0A0C")
                : (isHovered ? Color(hex: "#060607") : Color.black)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(isSelected ? Color.white.opacity(0.18) : Color.white.opacity(0.05), lineWidth: 0.75)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(count: 2) { onPaste() }
        .onTapGesture(count: 1) { onSelect() }
        .contextMenu {
            Button(String(localized: "nook.clip.paste"), action: onPaste)
            Button(tr("Coller sans formatage"), action: onPastePlain)
            Button(tr("Copier seulement"), action: onCopy)
            Button(item.isPinned ? tr("Désépingler") : tr("Épingler"), action: onPin)
            Button(tr("Aperçu"), action: onPreview)
            Button(tr("Envoyer vers Bloc-notes"), action: onSendToNotes)
            Divider()
            Button(tr("Supprimer"), role: .destructive, action: onDelete)
        }
    }

    @ViewBuilder
    private var leadingThumbnail: some View {
        switch item.kind {
        case .image:
            if let img = ClipboardManager.shared.image(for: item) {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 24, height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .onTapGesture { onPreview() }
            } else {
                fallbackBadge("photo")
            }
        case .color:
            Circle()
                .fill(Color(hex: item.text ?? "#FFFFFF"))
                .frame(width: 18, height: 18)
                .overlay(Circle().stroke(Color.white.opacity(0.3), lineWidth: 1))
                .frame(width: 24, height: 24)
        case .link:
            fallbackBadge("link")
        case .file:
            if let path = item.filePaths?.first {
                Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                    .resizable()
                    .scaledToFit()
                    .frame(width: 22, height: 22)
                    .frame(width: 24, height: 24)
            } else {
                fallbackBadge("folder")
            }
        case .text:
            fallbackBadge("doc.text")
        }
    }

    private func fallbackBadge(_ symbol: String) -> some View {
        RoundedRectangle(cornerRadius: 5)
            .fill(Color.white.opacity(0.08))
            .frame(width: 24, height: 24)
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: 10.5))
                    .foregroundColor(Color(hex: "#D1D5DB"))
            )
    }

    private func relativeTime(_ date: Date) -> String {
        let diff = Int(Date().timeIntervalSince(date))
        if diff < 60 { return "instant" }
        if diff < 3600 { return "\(diff / 60)m" }
        if diff < 86400 { return "\(diff / 3600)h" }
        return tr("%1$@j", diff / 86400)
    }
}
