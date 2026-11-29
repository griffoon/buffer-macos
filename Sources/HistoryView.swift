import AppKit
import Combine
import SwiftUI

private enum Filter: Hashable {
    case history, pinned, kind(ClipKind)

    var label: String {
        switch self {
        case .history: L10n.text("All")
        case .pinned: L10n.text("Pinned")
        case .kind(let kind): kind.label
        }
    }

    var icon: String {
        switch self {
        case .history: "square.grid.2x2"
        case .pinned: "pin"
        case .kind(let kind): kind.icon
        }
    }

    func includes(_ clip: Clip) -> Bool {
        switch self {
        case .history: true
        case .pinned: clip.pinned
        case .kind(let kind): clip.kind == kind
        }
    }
}

struct HistoryView: View {
    @ObservedObject var store: ClipboardStore
    let keys: PassthroughSubject<HistoryKey, Never>
    let initialMode: PanelMode
    let resize: (PanelMode) -> Void
    let preview: (Clip, Int, Bool) -> Void
    let perform: (Clip, Bool) -> Void
    let close: () -> Void
    let grantCaretAccess: (() -> Void)?
    let destination: String?
    let destinationIcon: NSImage?
    let hotkeyLabel: String?
    @State private var filter = Filter.history
    @State private var query = ""
    @State private var selection: UUID?
    @State private var showSettings = false
    @State private var confirmingClear = false
    @State private var clearAfterDismissal = false
    @State private var currentMode: PanelMode?
    @State private var hovered: UUID?
    @FocusState private var focus: FocusTarget?

    private enum FocusTarget: Hashable { case cards, search }
    private var hasTarget: Bool { destination != nil }
    private var mode: PanelMode { currentMode ?? initialMode }

    private var results: [Clip] {
        if mode == .compact { return Array(store.entries.prefix(CompactMenuMetrics.maxRows)) }
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        if words.isEmpty {
            return filter == .history ? store.entries : store.entries.filter(filter.includes)
        }
        return store.entries.filter { clip in
            guard filter.includes(clip) else { return false }
            let fields = [clip.title, clip.body, clip.source, clip.kind.label]
            return words.allSatisfy { word in fields.contains { $0.localizedStandardContains(word) } }
        }
    }

    private var selected: Clip? { selected(in: results) }

    private func selected(in clips: [Clip]) -> Clip? {
        guard let selection else { return clips.first }
        return clips.first { $0.id == selection } ?? clips.first
    }

    var body: some View {
        let clips = results
        let current = selected(in: clips)
        Group {
            if mode == .compact {
                compactPanel(clips, selected: current)
            } else {
                expandedPanel(clips, selected: current)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(PanelSurface(compact: mode == .compact))
        .foregroundStyle(.primary)
        .environment(\.locale, AppLanguage.current.locale)
        .defaultFocus($focus, .cards, priority: .userInitiated)
        .task {
            await Task.yield()
            if !Task.isCancelled { focus = .cards }
        }
        .onChange(of: query) { selection = nil }
        .onChange(of: min(store.entries.count, CompactMenuMetrics.maxRows)) {
            if mode == .compact { resize(.compact) }
        }
        .onReceive(keys, perform: handleKey)
        .onExitCommand(perform: close)
        .sheet(isPresented: $showSettings, onDismiss: {
            focus = .cards
            if clearAfterDismissal {
                clearAfterDismissal = false
                confirmingClear = true
            }
        }) { settings }
        .alert(L10n.text("Clear history?"), isPresented: $confirmingClear) {
            Button(L10n.text("Cancel"), role: .cancel) {}
            Button(L10n.text("Clear"), role: .destructive) { store.removeUnpinned() }
        } message: {
            Text(L10n.text("Pinned items will be kept."))
        }
        .alert(L10n.text("Buffer"), isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("OK") { store.error = nil }
        } message: {
            Text(store.error ?? "")
        }
    }

    private func compactPanel(_ clips: [Clip], selected: Clip?) -> some View {
        VStack(spacing: CompactMenuMetrics.footerSpacing) {
            VStack(spacing: CompactMenuMetrics.rowSpacing) {
                if clips.isEmpty {
                    Text(emptyMessage)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: CompactMenuMetrics.rowHeight)
                } else {
                    ForEach(Array(clips.enumerated()), id: \.element.id) { index, clip in
                        compactRow(clip, index: index, active: selected?.id == clip.id)
                    }
                }
            }
            .focusable(interactions: .edit)
            .focused($focus, equals: .cards)
            .focusEffectDisabled()

            Divider().padding(.horizontal, 4)

            HStack {
                Button {
                    switchMode(to: .history)
                } label: {
                    Label(L10n.text("History"), systemImage: "arrow.up.left.and.arrow.down.right")
                        .labelStyle(CompactLabel())
                        .font(.system(size: 12, weight: .medium))
                        .padding(.horizontal, 7)
                        .frame(height: CompactMenuMetrics.footerHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .help(L10n.text("Expand history"))
                Spacer(minLength: 0)
                if let grantCaretAccess {
                    Button(action: grantCaretAccess) {
                        Image(systemName: "location.slash")
                            .foregroundStyle(.secondary)
                            .frame(width: 30, height: CompactMenuMetrics.footerHeight)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .help(L10n.text("Enable Accessibility to position Buffer at the caret"))
                    .accessibilityLabel(L10n.text("Enable caret positioning"))
                }
                if let selected {
                    Button {
                        perform(selected, hasTarget)
                    } label: {
                        Image(systemName: hasTarget ? "return" : "doc.on.doc")
                            .font(.system(size: 13, weight: .medium))
                            .frame(width: 33, height: CompactMenuMetrics.footerHeight)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .help(hasTarget ? L10n.text("Paste") : L10n.text("Copy"))
                    .accessibilityLabel(hasTarget ? L10n.text("Paste") : L10n.text("Copy"))
                }
            }
            .frame(height: CompactMenuMetrics.footerHeight)
        }
        .padding(CompactMenuMetrics.padding)
    }

    private func expandedPanel(_ clips: [Clip], selected: Clip?) -> some View {
        VStack(spacing: 8) {
            toolbar
            Group {
                if clips.isEmpty { emptyState } else { resultList(clips, selectedID: selected?.id) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .focusable(interactions: .edit)
            .focused($focus, equals: .cards)
            .focusEffectDisabled()
            footer(selected: selected)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Label(L10n.text("History"), systemImage: "clock")
                .font(.system(size: 14, weight: .semibold))
                .labelStyle(CompactLabel())
                .padding(.horizontal, 8)
                .frame(height: 34)

            ScrollView(.horizontal) {
                HStack(spacing: 1) {
                    navButton(.history)
                    navButton(.pinned)
                    ForEach(ClipKind.allCases, id: \.self) { navButton(.kind($0)) }
                }
                .padding(3)
            }
            .scrollIndicators(.hidden)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 565)
            .modifier(GlassPill())

            Spacer(minLength: 0)
            searchBar
                .frame(minWidth: 120, idealWidth: 240, maxWidth: 300)
                .layoutPriority(1)

            HStack(spacing: 0) {
                iconButton(L10n.text("Show quick picker"), symbol: "arrow.down.right.and.arrow.up.left") { switchMode(to: .compact) }
                iconButton(L10n.text("Settings"), symbol: "gearshape") { showSettings = true }
                iconButton(L10n.text("Close"), symbol: "xmark", action: close)
            }
            .modifier(GlassPill())
        }
        .padding(.horizontal, 6)
    }

    private func navButton(_ destination: Filter) -> some View {
        let active = filter == destination
        return Button {
            filter = destination
            selection = nil
            focus = .cards
        } label: {
            Label(destination.label, systemImage: destination.icon)
                .font(.system(size: 12, weight: active ? .semibold : .medium))
                .labelStyle(CompactLabel())
                .padding(.horizontal, 10)
                .frame(height: 28)
                .foregroundStyle(active ? .primary : .secondary)
                .background(active ? Color.primary.opacity(0.095) : .clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            TextField(L10n.text("Search"), text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($focus, equals: .search)
                .accessibilityLabel(L10n.text("Search history"))
                .onSubmit { if let selected { perform(selected, hasTarget) } }
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.text("Clear search"))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .modifier(GlassPill())
        .overlay {
            if focus == .search {
                Capsule().strokeBorder(Color.accentColor.opacity(0.65), lineWidth: 1.5)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func iconButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 33, height: 34)
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .help(title)
        .accessibilityLabel(title)
    }

    private func resultList(_ clips: [Clip], selectedID: UUID?) -> some View {
        ScrollViewReader { scroller in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 11) {
                    ForEach(clips) { clip in
                        resultCard(clip, active: selectedID == clip.id).id(clip.id)
                    }
                }
                .padding(.horizontal, 3)
                .padding(.vertical, 3)
            }
            .scrollIndicators(.never)
            .defaultScrollAnchor(.leading)
            .onChange(of: selection) {
                if let selection { scroller.scrollTo(selection) }
            }
            .onChange(of: clips.first?.id) {
                if selection == nil, let id = clips.first?.id { scroller.scrollTo(id, anchor: .leading) }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func compactRow(_ clip: Clip, index: Int, active: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8)
        return Button {
            perform(clip, hasTarget)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: clip.kind.icon)
                    .font(.system(size: 13, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                if clip.kind == .image {
                    ImagePreview(file: store.payloadURL(for: clip.id), pixels: 72)
                        .frame(width: 34, height: 23)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                    Spacer(minLength: 0)
                } else {
                    Text(verbatim: clip.title)
                        .font(.system(size: 13, weight: active ? .semibold : .regular))
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if clip.pinned {
                    Image(systemName: "pin.fill").font(.system(size: 10)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 9)
            .frame(height: CompactMenuMetrics.rowHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(active ? 0.13 : hovered == clip.id ? 0.055 : 0), in: shape)
            .contentShape(shape)
        }
        .buttonStyle(PressStyle())
        .onHover { inside in
            if inside { hovered = clip.id }
            else if hovered == clip.id { hovered = nil }
            preview(clip, index, inside)
        }
        .contextMenu { clipActions(clip) }
        .accessibilityLabel("\(clip.kind.cardLabel), \(clip.title)")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func resultCard(_ clip: Clip, active: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 17)
        return Button {
            perform(clip, hasTarget)
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 6) {
                    Image(systemName: clip.kind.icon)
                        .symbolRenderingMode(.hierarchical)
                        .frame(width: 15)
                    Spacer(minLength: 0)
                    if clip.pinned { Image(systemName: "pin.fill") }
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)

                cardContent(clip)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .clipped()

                HStack(spacing: 5) {
                    if let bundleID = clip.bundleID, let icon = AppIcons.image(for: bundleID) {
                        Image(nsImage: icon).resizable().frame(width: 15, height: 15)
                            .accessibilityHidden(true)
                    }
                    Text(clip.source).lineLimit(1)
                    Spacer(minLength: 2)
                    Text(clip.date.formatted(.relative(presentation: .named, unitsStyle: .abbreviated).locale(AppLanguage.current.locale)))
                        .lineLimit(1)
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(height: 16)
            }
            .padding(12)
            .frame(width: 182, height: 162)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.93), in: shape)
            .overlay {
                shape.strokeBorder(active ? Color.accentColor : Color.primary.opacity(0.12),
                                   lineWidth: active ? 2 : 1)
            }
            .shadow(color: .black.opacity(0.20), radius: 6, y: 3)
            .contentShape(shape)
        }
        .buttonStyle(PressStyle(hover: true))
        .contextMenu { clipActions(clip) }
        .accessibilityLabel("\(clip.kind.cardLabel), \(clip.title), \(clip.source)")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    @ViewBuilder
    private func cardContent(_ clip: Clip) -> some View {
        switch clip.kind {
        case .image:
            ImagePreview(file: store.payloadURL(for: clip.id), pixels: 384)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                .clipShape(RoundedRectangle(cornerRadius: 8))
        case .link:
            VStack(alignment: .leading, spacing: 5) {
                Text(clip.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text(clip.body).font(.system(size: 12)).foregroundStyle(.primary.opacity(0.75)).lineLimit(3)
            }
        case .file:
            VStack(alignment: .leading, spacing: 5) {
                Text(clip.title).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                if clip.body.contains("\n") {
                    Text(clip.body).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(3)
                }
            }
        case .text:
            Text(clip.body.isEmpty ? clip.title : String(clip.body.prefix(450)))
                .font(.system(size: 13))
                .lineSpacing(2)
                .lineLimit(4)
        }
    }

    @ViewBuilder
    private func clipActions(_ clip: Clip) -> some View {
        Button(L10n.text("Copy")) { perform(clip, false) }
        Button(clip.pinned ? L10n.text("Unpin") : L10n.text("Pin")) { store.togglePin(clip) }
        if let id = clip.bundleID, store.excludedApps[id] == nil {
            Button(L10n.format("Exclude “%@”", clip.source)) { store.exclude(clip) }
        }
        Divider()
        Button(L10n.text("Delete"), role: .destructive) { store.remove(clip) }
    }

    private var emptyState: some View {
        HStack(spacing: 8) {
            Image(systemName: query.isEmpty ? (filter == .history ? "clipboard" : filter.icon) : "magnifyingglass")
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.secondary)
            Text(emptyMessage)
                .fontWeight(.medium)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 15)
        .frame(height: 36)
        .modifier(GlassPill())
    }

    private var emptyMessage: String {
        if !query.isEmpty { return L10n.text("No matches") }
        if filter != .history { return L10n.text("Nothing here yet") }
        if store.paused { return L10n.text("History capture is paused") }
        return L10n.text("Copy something to get started")
    }

    private func footer(selected: Clip?) -> some View {
        HStack(spacing: 8) {
            if let destination {
                HStack(spacing: 7) {
                    if let destinationIcon {
                        Image(nsImage: destinationIcon)
                            .resizable()
                            .frame(width: 17, height: 17)
                            .accessibilityHidden(true)
                    }
                    Text(L10n.format("Paste into “%@”", destination))
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                }
                .padding(.horizontal, 11)
                .frame(height: 33)
                .modifier(GlassPill())
            }
            if store.paused {
                Label(L10n.text("Paused"), systemImage: "pause.circle")
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 11)
                    .frame(height: 33)
                    .modifier(GlassPill())
                    .fixedSize()
            }
            Spacer(minLength: 8)
            if let selected {
                HStack(spacing: 6) {
                    Text("←  →")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .help(L10n.text("Choose an item"))
                        .padding(.leading, 11)
                    iconButton(selected.pinned ? L10n.text("Unpin") : L10n.text("Pin"),
                               symbol: selected.pinned ? "pin.fill" : "pin") {
                        store.togglePin(selected)
                    }
                }
                .modifier(GlassPill())
                iconButton(hasTarget ? L10n.text("Paste") : L10n.text("Copy"),
                           symbol: hasTarget ? "return" : "doc.on.doc") {
                    perform(selected, hasTarget)
                }
                .modifier(GlassPill())
            } else if let hotkeyLabel {
                Text(hotkeyLabel)
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 11)
                    .frame(height: 33)
                    .modifier(GlassPill())
                    .help(L10n.text("Open history"))
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 34)
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(L10n.text("Settings")).font(.title2.bold())
                Spacer()
                Button(L10n.text("Done")) { showSettings = false }.keyboardShortcut(.cancelAction)
            }
            Picker(L10n.text("Keep history"), selection: Binding(get: { store.retention }, set: store.setRetention)) {
                ForEach(Retention.allCases) { Text($0.label).tag($0) }
            }
            Text(L10n.text("The new limit applies immediately. Pinned items are kept indefinitely."))
                .font(.caption)
                .foregroundStyle(.secondary)
            Toggle(L10n.text("Pause history capture"), isOn: Binding(get: { store.paused }, set: store.setPaused))
            Divider()
            Text(L10n.text("Excluded apps")).font(.headline)
            if store.excludedApps.isEmpty {
                Text(L10n.text("Exclude an app from a saved item’s context menu."))
                    .foregroundStyle(.secondary)
            } else {
                ScrollView {
                    ForEach(store.excludedApps.keys.sorted(), id: \.self) { id in
                        HStack {
                            Text(store.excludedApps[id] ?? id)
                            Spacer()
                            Button(L10n.text("Restore")) { store.include(id) }
                        }
                        .padding(.vertical, 3)
                    }
                }
                .frame(maxHeight: 160)
            }
            Divider()
            Button(L10n.text("Clear unpinned history…"), role: .destructive) {
                clearAfterDismissal = true
                showSettings = false
            }
        }
        .padding(22)
        .frame(width: 420)
    }

    private func handleKey(_ key: HistoryKey) {
        switch key {
        case .move(let step):
            move(by: step)
        case .tab(let step):
            if focus == .search {
                focus = .cards
            } else {
                move(by: step, wraps: true)
            }
        case .paste:
            if let selected { perform(selected, hasTarget) }
        case .copy:
            if let selected { perform(selected, false) }
        case .search:
            if mode == .history {
                focus = .search
            } else {
                switchMode(to: .history)
                Task { @MainActor in
                    await Task.yield()
                    focus = .search
                }
            }
        case .settings:
            showSettings = true
        case .showHistory:
            switchMode(to: .history)
        case .dismiss:
            if focus == .search { focus = .cards } else { close() }
        }
    }

    private func switchMode(to next: PanelMode) {
        guard mode != next else { return }
        currentMode = next
        resize(next)
        focus = .cards
    }

    private func move(by step: Int, wraps: Bool = false) {
        let clips = results
        guard let selected = selected(in: clips), let index = clips.firstIndex(where: { $0.id == selected.id }) else { return }
        let next = wraps ? (index + step + clips.count) % clips.count
                         : min(clips.count - 1, max(0, index + step))
        selection = clips[next].id
    }
}

private struct CompactLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.symbolRenderingMode(.hierarchical)
            configuration.title
        }
        .fixedSize()
    }
}

private struct GlassPill: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(Color(nsColor: .windowBackgroundColor), in: Capsule())
        } else if #available(macOS 26.0, *) {
            content.glassEffect(.clear.tint(Color(nsColor: .windowBackgroundColor).opacity(0.36)), in: .capsule)
        } else {
            content.background(.regularMaterial, in: Capsule())
        }
    }
}

private struct PanelSurface: ViewModifier {
    let compact: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let radius = compact ? PanelCorners.compact : PanelCorners.history
        if compact, !reduceTransparency, #available(macOS 26.0, *) {
            content.glassEffect(.regular.tint(Color(nsColor: .windowBackgroundColor).opacity(0.48)),
                                in: .rect(cornerRadius: radius))
        } else {
            content.background {
                ShelfMaterial(radius: radius).allowsHitTesting(false).accessibilityHidden(true)
            }
            .overlay {
                RoundedRectangle(cornerRadius: radius)
                    .strokeBorder(Color.primary.opacity(0.12))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

private struct ShelfMaterial: NSViewRepresentable {
    let radius: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = radius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.layer?.cornerRadius = radius
    }
}

private struct PressStyle: ButtonStyle {
    var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.84 : 1)
            .modifier(CardHover(enabled: hover))
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

private struct CardHover: ViewModifier {
    let enabled: Bool
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: 17)
                    .strokeBorder(Color.primary.opacity(hovering ? 0.20 : 0))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .onHover { if enabled { hovering = $0 } }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovering)
    }
}

private enum AppIcons {
    static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 48
        return cache
    }()

    static func image(for bundleID: String) -> NSImage? {
        let key = bundleID as NSString
        if let icon = cache.object(forKey: key) { return icon }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        cache.setObject(icon, forKey: key)
        return icon
    }
}

private extension ClipKind {
    var cardLabel: String {
        switch self {
        case .text: L10n.text("Text")
        case .link: L10n.text("Link")
        case .image: L10n.text("Image")
        case .file: L10n.text("File")
        }
    }
}
