import AppKit
import SwiftUI

// The minutes files are read in ViewerParsing.swift (MinutesDocument, MinutesLine), searched in
// ViewerSearch.swift; viewer-side edits live in ViewerStore.swift (.prosa-viewer.json), copy and
// PDF/Word export in ViewerExport.swift, the unified tasks list in ViewerTasks.swift, the week in
// ViewerWeek.swift, the questions in ViewerAsk.swift, and kept audio in ViewerAudio.swift.

// MARK: - Loading the folder

extension MinutesDocument {
    /// Files already read, reused while they do not change (the window reloads every time it is focused).
    @MainActor private static var cache: [URL: MinutesDocument] = [:]

    /// Every minutes file, newest first.
    @MainActor static func loadAll() -> [MinutesDocument] {
        let files = (try? FileManager.default.contentsOfDirectory(at: Paths.minutesFolder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        var fresh: [URL: MinutesDocument] = [:]
        for url in files where url.pathExtension == "md" && url.lastPathComponent.contains("_Meeting") {
            let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            if let cached = cache[url], modified != nil, cached.modified == modified {
                fresh[url] = cached
            } else if let doc = load(url) {
                fresh[url] = doc
            }
        }
        cache = fresh
        return fresh.values.sorted { $0.date != $1.date ? $0.date > $1.date : $0.url.lastPathComponent > $1.url.lastPathComponent }
    }
}

// MARK: - The window

/// The minutes reader: list on the left, formatted minutes on the right (Papel & Caderno style),
/// unified tasks, the week's decisions and tasks, questions to the minutes, inline edits, and export.
/// The .md files stay plain Markdown in the minutes folder.
@MainActor
final class MinutesViewer {
    static let shared = MinutesViewer()
    private var window: NSWindow?
    private let model = MinutesViewerModel()

    /// Opens the window on the week: decisions and tasks of the last 7 days.
    func showWeek() {
        show()
        model.pane = .week
    }

    /// Opens the window (selecting `url`, if given) and brings it to the front.
    func show(selecting url: URL? = nil) {
        model.reload(selecting: url)
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1020, height: 680),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false
            )
            window.title = "Prosa"
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("ProsaMinutesViewer")
            window.contentMinSize = NSSize(width: 740, height: 460)
            window.contentViewController = NSHostingController(rootView: MinutesViewerView(model: model, store: ViewerStore.shared))
            if !window.setFrameUsingName("ProsaMinutesViewer") { window.center() }
            // Closing the window stops any meeting audio playing.
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
                MainActor.assumeIsolated {
                    MinutesAudioPlayer.shared.stop()
                    ViewerStore.shared.flush()
                }
            }
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// New minutes were saved: refresh the list if the window is open.
    func minutesChanged(selecting url: URL? = nil) {
        guard window?.isVisible == true else { return }
        model.reload(selecting: url)
    }
}

@MainActor
final class MinutesViewerModel: ObservableObject {
    @Published var documents: [MinutesDocument] = []
    @Published var pane: ViewerPane?
    @Published var query = ""
    @Published var showOnlyPending = false
    /// A moment of a meeting to show (set by the time links, the week, tasks, and the answers).
    @Published var jump: MinutesJump?
    /// How many weeks before the current one "Week" shows (0 = the 7 days ending today).
    @Published var weeksBack = 0
    let ask = MinutesAskModel()

    func filtered(store: ViewerStore) -> [MinutesDocument] {
        documents.filter { doc in
            guard doc.matches(query) else { return false }
            if showOnlyPending { return store.attention(for: doc).hasAttention }
            return true
        }
    }

    var selection: URL? {
        if case let .meeting(url) = pane { return url }
        return nil
    }

    var selected: MinutesDocument? {
        guard let selection else { return nil }
        return documents.first { $0.url == selection }
    }

    func reload(selecting url: URL? = nil) {
        ViewerStore.shared.load()
        let loaded = MinutesDocument.loadAll()
        if loaded != documents { documents = loaded }
        if let url {
            let path = url.standardizedFileURL.resolvingSymlinksInPath().path
            let match = documents.first { $0.url.standardizedFileURL.resolvingSymlinksInPath().path == path }
            pane = .meeting(match?.url ?? url)
        }
        switch pane {
        case .tasks, .week, .ask:
            break
        case let .meeting(current) where documents.contains(where: { $0.url == current }):
            break
        default:
            pane = documents.first.map { .meeting($0.url) }
        }
    }

    /// Shows a meeting at a transcript time (or at one of its lines), and plays it from there if asked.
    func open(_ url: URL, at time: String?, entry: Int? = nil, play: Bool = false) {
        pane = .meeting(url)
        jump = MinutesJump(document: url, time: time, entry: entry, play: play)
    }
}

struct MinutesViewerView: View {
    @ObservedObject var model: MinutesViewerModel
    @ObservedObject var store: ViewerStore
    @AppStorage("viewerAppearance") private var appearanceRaw = ViewerAppearance.system.rawValue
    private let t = ViewerText.t

    private var appearance: ViewerAppearance {
        ViewerAppearance(rawValue: appearanceRaw) ?? .system
    }

    var body: some View {
        let pendingTasks = store.pendingTaskCount(in: model.documents)
        let meetings = model.filtered(store: store)

        NavigationSplitView {
            List(selection: $model.pane) {
                Section {
                    HStack {
                        Label(t("Tarefas", "Tasks"), systemImage: "checklist")
                        Spacer()
                        if pendingTasks > 0 {
                            Text("\(pendingTasks)")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(ProsaTheme.selection, in: Capsule())
                        }
                    }
                    .tag(ViewerPane.tasks)

                    Label(t("Semana", "Week"), systemImage: "calendar")
                        .tag(ViewerPane.week)

                    Label(t("Pergunte às atas", "Ask the Minutes"), systemImage: "questionmark.bubble")
                        .tag(ViewerPane.ask)
                }

                Section {
                    if !model.documents.isEmpty {
                        Picker("", selection: $model.showOnlyPending) {
                            Text(t("Todas", "All")).tag(false)
                            Text(t("Pendências", "Pending")).tag(true)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .controlSize(.small)
                        .padding(.vertical, 2)
                        .selectionDisabled()
                    }

                    if model.documents.isEmpty {
                        Text(t("Nenhuma ata ainda. Use o atalho de gravação numa reunião: a ata aparece aqui.",
                               "No minutes yet. Press the recording shortcut in a meeting: the minutes show up here."))
                            .font(.callout).foregroundStyle(.secondary)
                            .selectionDisabled()
                    } else if meetings.isEmpty {
                        Text(model.showOnlyPending
                             ? t("Nenhuma ata com pendências.", "No minutes with pending items.")
                             : t("Nenhuma ata com “\(model.query)”.", "No minutes with “\(model.query)”."))
                            .font(.callout).foregroundStyle(.secondary)
                            .selectionDisabled()
                    }

                    ForEach(meetings) { doc in
                        // The selected meeting is drawn as one whole card in Prosa's colors, so the
                        // system highlight (which covers only part of the row) is turned off here.
                        MinutesRow(doc: doc,
                                   attention: store.attention(for: doc),
                                   selected: model.selection == doc.url)
                            .contentShape(Rectangle())
                            .onTapGesture { model.pane = .meeting(doc.url) }
                            .selectionDisabled()
                            .listRowInsets(EdgeInsets(top: 2, leading: 6, bottom: 2, trailing: 6))
                            .listRowBackground(Color.clear)
                            .accessibilityAddTraits(model.selection == doc.url ? [.isButton, .isSelected] : .isButton)
                    }
                } header: {
                    Text(t("Reuniões", "Meetings"))
                }
            }
            .scrollContentBackground(.hidden)
            .background(ProsaTheme.sidebar)
            .onMoveCommand { direction in
                // Up and down arrows move through the meetings, as the list did before.
                guard direction == .up || direction == .down, !meetings.isEmpty else { return }
                let current = meetings.firstIndex { $0.url == model.selection }
                let next: Int
                switch (current, direction) {
                case (nil, _): next = 0
                case let (i?, .up): next = max(0, i - 1)
                case let (i?, _): next = min(meetings.count - 1, i + 1)
                }
                model.pane = .meeting(meetings[next].url)
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                HStack {
                    ProsaLogo()
                    Spacer()
                }
                .padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 8)
                .background(ProsaTheme.sidebar)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    Divider()
                    HStack {
                        AppearanceButton(appearanceRaw: $appearanceRaw)
                        Spacer()
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                }
                .background(ProsaTheme.sidebar)
            }
            .navigationSplitViewColumnWidth(min: 250, ideal: 290, max: 380)
        } detail: {
            switch model.pane {
            case .tasks:
                MinutesTasksView(model: model, store: store)
            case .week:
                MinutesWeekView(model: model, store: store)
            case .ask:
                MinutesAskView(model: model, ask: model.ask, store: store)
            case .meeting:
                if let doc = model.selected {
                    MinutesDetail(doc: doc, query: model.query, model: model, store: store, appearanceRaw: $appearanceRaw)
                } else {
                    ContentUnavailableView(t("Escolha uma reunião", "Pick a meeting"), systemImage: "doc.text")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(ProsaTheme.canvas)
                }
            case nil:
                ContentUnavailableView(t("Escolha uma reunião", "Pick a meeting"), systemImage: "doc.text")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(ProsaTheme.canvas)
            }
        }
        .preferredColorScheme(appearance.colorScheme)
        .tint(ProsaTheme.accent)
        .environment(\.locale, MeetingLanguage.locale)
        .searchable(text: $model.query, placement: .sidebar, prompt: t("Buscar nas atas", "Search all minutes"))
        .background {
            // Hidden keyboard shortcuts to jump between top views (⌘1, ⌘2, ⌘3).
            Group {
                Button("") { model.pane = .tasks }.keyboardShortcut("1", modifiers: .command)
                Button("") { model.pane = .week }.keyboardShortcut("2", modifiers: .command)
                Button("") { model.pane = .ask }.keyboardShortcut("3", modifiers: .command)
            }
            .frame(width: 0, height: 0)
            .opacity(0)
            .accessibilityHidden(true)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            model.reload()
        }
    }
}

struct MinutesRow: View {
    let doc: MinutesDocument
    let attention: MeetingAttention
    var selected = false

    var body: some View {
        // Selected: the whole card in Prosa's ink (charcoal in light mode, cream in dark mode) with
        // the sidebar color for the text, so it reads like the app's icon.
        let primary: Color = selected ? ProsaTheme.sidebar : .primary
        let secondary: Color = selected ? ProsaTheme.sidebar.opacity(0.78) : .secondary
        let tertiary: Color = selected ? ProsaTheme.sidebar.opacity(0.6) : Color.secondary.opacity(0.7)
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .center, spacing: 6) {
                if attention.unreviewed {
                    Circle()
                        .fill(selected ? ProsaTheme.sidebar : ProsaTheme.accent)
                        .frame(width: 7, height: 7)
                }
                Text(doc.date, format: .dateTime.day().month(.abbreviated))
                    .font(.headline).foregroundStyle(primary)
                Text("·")
                    .foregroundStyle(tertiary)
                Text(doc.date, format: .dateTime.hour().minute())
                    .font(.subheadline).foregroundStyle(secondary).monospacedDigit()
                Spacer()
                if attention.badgeCount > 0 {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            if !doc.excerpt.isEmpty {
                Text(doc.excerpt).font(.callout).foregroundStyle(secondary).lineLimit(2)
            }
            if let duration = doc.duration {
                Text(duration)
                    .font(.caption).foregroundStyle(tertiary).monospacedDigit()
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9).fill(selected ? ProsaTheme.ink : Color.clear))
    }
}

// MARK: - One meeting (Direction 1: Papel & Caderno)

struct MinutesDetail: View {
    let doc: MinutesDocument
    let query: String
    @ObservedObject var model: MinutesViewerModel
    @ObservedObject var store: ViewerStore
    @Binding var appearanceRaw: String
    @ObservedObject private var player = MinutesAudioPlayer.shared
    @State private var copiedLabel: String?
    @State private var highlighted: Int?
    private let t = ViewerText.t

    /// Precomputed maps from entry index → task ordinal or transcript ordinal.
    /// Worked out once per file version (the detail view is rebuilt on every redraw).
    @MainActor private static var ordinalsCache: [URL: (modified: Date?, value: (tasks: [Int: Int], transcripts: [Int: Int]))] = [:]

    private var entryOrdinals: (tasks: [Int: Int], transcripts: [Int: Int]) {
        if let hit = Self.ordinalsCache[doc.url], hit.modified == doc.modified { return hit.value }
        let value = computeOrdinals()
        Self.ordinalsCache[doc.url] = (doc.modified, value)
        return value
    }

    private func computeOrdinals() -> (tasks: [Int: Int], transcripts: [Int: Int]) {
        var tasks: [Int: Int] = [:]
        var transcripts: [Int: Int] = [:]
        var taskIndex = 0
        var transcriptIndex = 0
        for (i, entry) in doc.entries.enumerated() {
            switch entry.line {
            case let .task(task) where !MinutesVocabulary.isPlaceholder(task.text):
                tasks[i] = taskIndex
                taskIndex += 1
            case .transcript:
                transcripts[i] = transcriptIndex
                transcriptIndex += 1
            default:
                break
            }
        }
        return (tasks, transcripts)
    }

    /// Section headings present in the document, for the editorial jump bar.
    private var sectionAnchors: [(section: MinutesSection, entryIndex: Int)] {
        let order: [MinutesSection] = [.summary, .topics, .agenda, .decisions, .tasks, .transcript]
        var found: [MinutesSection: Int] = [:]
        for (i, entry) in doc.entries.enumerated() {
            if case .heading = entry.line, found[entry.section] == nil {
                found[entry.section] = i
            }
        }
        return order.compactMap { s in found[s].map { (s, $0) } }
    }

    var body: some View {
        let canPlay = !MinutesAudioPlayer.tracks(for: doc.url).isEmpty
        let playing = player.playing?.document == doc.url ? player.playing : nil
        let attention = store.attention(for: doc)
        let reviewed = store.isReviewed(doc)
        let ordinals = entryOrdinals
        let suggestions = store.participantSuggestions(in: doc)
        let anchors = sectionAnchors

        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if attention.hasAttention {
                        AttentionBanner(
                            attention: attention,
                            onReview: { store.setReviewed(true, for: doc) },
                            onJumpVoice: {
                                if let voice = attention.unnamedVoices.first,
                                   let entry = store.firstTranscriptEntry(forSpeaker: voice, in: doc) {
                                    scroll(to: entry, proxy)
                                }
                            },
                            onJumpTask: {
                                if let ordinal = attention.ownerlessTaskOrdinals.first,
                                   let entry = ordinals.tasks.first(where: { $0.value == ordinal })?.key {
                                    scroll(to: entry, proxy)
                                }
                            }
                        )
                        .padding(.bottom, 4)
                    }

                    if anchors.count >= 2 {
                        HStack(spacing: 6) {
                            ForEach(Array(anchors.enumerated()), id: \.element.section) { idx, anchor in
                                if idx > 0 {
                                    Text("·").foregroundStyle(.tertiary)
                                }
                                Button(ViewerText.sectionName(anchor.section)) {
                                    withAnimation(.easeInOut(duration: 0.25)) {
                                        proxy.scrollTo(anchor.entryIndex, anchor: .top)
                                    }
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.secondary)
                                .font(.callout)
                            }
                        }
                        .padding(.bottom, 6)
                    }

                    ForEach(doc.entries.indices, id: \.self) { index in
                        let entry = doc.entries[index]
                        MinutesLineView(
                            doc: doc,
                            line: entry.line,
                            section: entry.section,
                            taskOrdinal: ordinals.tasks[index],
                            transcriptOrdinal: ordinals.transcripts[index],
                            query: query,
                            canPlay: canPlay,
                            isPlaying: playing?.entry == index,
                            suggestions: suggestions,
                            store: store,
                            onTime: { time in show(time: time, entry: nil, play: false, proxy) },
                            onPlayTime: { time in show(time: time, entry: nil, play: true, proxy) },
                            onPlayLine: { time in player.toggle(document: doc.url, entry: index, time: time) }
                        )
                        .padding(.horizontal, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(ProsaTheme.accent.opacity(highlighted == index ? 0.16 : 0))
                        )
                        .padding(.horizontal, -8)
                        .id(index)
                    }
                }
                .frame(maxWidth: 740, alignment: .leading)
                .padding(.horizontal, 36)
                .padding(.vertical, 24)
                .padding(.bottom, playing == nil ? 12 : 52)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
            .background(ProsaTheme.canvas)
            .overlay(alignment: .bottom) {
                if let playing {
                    NowPlayingBar(time: playing.time,
                                  onShow: { scroll(to: playing.entry, proxy) },
                                  onStop: { player.stop() })
                        .padding(.bottom, 14)
                }
            }
            .onAppear { consumeJump(proxy) }
            .onChange(of: model.jump) { consumeJump(proxy) }
            .onDisappear { if player.playing?.document == doc.url { player.stop() } }
        }
        .id(doc.url)
        .toolbar {
            ToolbarItemGroup {
                Button {
                    store.toggleReviewed(for: doc)
                } label: {
                    Label(t("Revisada", "Reviewed"),
                          systemImage: reviewed ? "checkmark.circle.fill" : "checkmark.circle")
                }
                .tint(reviewed ? .green : nil)
                .keyboardShortcut("r", modifiers: [.command, .option])
                .help(reviewed
                      ? t("Ata revisada (clique ou ⌥⌘R para desmarcar)", "Reviewed (click or ⌥⌘R to unmark)")
                      : t("Marcar ata como revisada (⌥⌘R)", "Mark minutes as reviewed (⌥⌘R)"))

                Menu {
                    Button {
                        copyFormat(.minutes, feedback: t("Ata copiada", "Copied"))
                    } label: {
                        Label(t("Ata formatada (sem transcrição)", "Formatted minutes (no transcript)"), systemImage: "doc.text")
                    }
                    .keyboardShortcut("c", modifiers: [.command, .shift])

                    Button {
                        copyFormat(.whatsapp, feedback: t("Copiado p/ WhatsApp", "Copied for WhatsApp"))
                    } label: {
                        Label(t("Resumo + tarefas (WhatsApp)", "Summary + tasks (WhatsApp)"), systemImage: "message")
                    }

                    Button {
                        copyFormat(.email, feedback: t("Copiado p/ e-mail", "Copied for email"))
                    } label: {
                        Label(t("Resumo + tarefas (E-mail)", "Summary + tasks (Email)"), systemImage: "envelope")
                    }

                    Divider()

                    Button {
                        copyFormat(.full, feedback: t("Ata completa copiada", "Full minutes copied"))
                    } label: {
                        Label(t("Ata completa (com transcrição)", "Full minutes (with transcript)"), systemImage: "doc.plaintext")
                    }
                } label: {
                    Label(copiedLabel ?? t("Copiar", "Copy"),
                          systemImage: copiedLabel != nil ? "checkmark" : "doc.on.doc")
                }
                .help(t("Escolher o formato para copiar", "Choose copy format"))

                Menu {
                    Button {
                        ViewerExport.presentExportPanel(format: .pdf, doc: doc, store: store)
                    } label: {
                        Label(t("Exportar PDF…", "Export PDF…"), systemImage: "doc.richtext")
                    }
                    Button {
                        ViewerExport.presentExportPanel(format: .docx, doc: doc, store: store)
                    } label: {
                        Label(t("Exportar Word (.docx)…", "Export Word (.docx)…"), systemImage: "doc.text.fill")
                    }
                } label: {
                    Label(t("Exportar", "Export"), systemImage: "square.and.arrow.up")
                }
                .help(t("Exportar ata em PDF ou Word", "Export minutes as PDF or Word"))

                Menu {
                    Button { NSWorkspace.shared.open(doc.url) } label: {
                        Label(t("Abrir arquivo .md", "Open .md File"), systemImage: "square.and.pencil")
                    }
                    Button { NSWorkspace.shared.activateFileViewerSelecting([doc.url]) } label: {
                        Label(t("Mostrar no Finder", "Show in Finder"), systemImage: "folder")
                    }
                    Divider()
                    Menu(t("Aparência", "Appearance")) {
                        ForEach(ViewerAppearance.allCases, id: \.self) { option in
                            Button {
                                appearanceRaw = option.rawValue
                            } label: {
                                if appearanceRaw == option.rawValue {
                                    Label(option.label, systemImage: "checkmark")
                                } else {
                                    Text(option.label)
                                }
                            }
                        }
                    }
                } label: {
                    Label(t("Mais", "More"), systemImage: "ellipsis.circle")
                }
                .help(t("Abrir arquivo, mostrar no Finder ou mudar aparência", "Open file, show in Finder, or change appearance"))
            }
        }
        .navigationTitle(doc.date.viewerText(.dateTime.day().month(.wide).year()))
    }

    private func copyFormat(_ format: ViewerExport.CopyFormat, feedback: String) {
        ViewerExport.copy(format, doc: doc, store: store)
        copiedLabel = feedback
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            if copiedLabel == feedback { copiedLabel = nil }
        }
    }

    /// A jump asked from elsewhere (the week, tasks, an answer) for this meeting.
    private func consumeJump(_ proxy: ScrollViewProxy) {
        guard let jump = model.jump, jump.document == doc.url else { return }
        model.jump = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            show(time: jump.time, entry: jump.entry, play: jump.play, proxy)
        }
    }

    /// Scrolls to the transcript line at or just before `time` (or to `entry`), highlights it briefly
    /// and, if asked, plays the meeting from there.
    private func show(time: String?, entry: Int?, play: Bool, _ proxy: ScrollViewProxy) {
        var target = entry.flatMap { doc.entries.indices.contains($0) ? $0 : nil }
        if let time, let seconds = MinutesTime.seconds(time), let line = doc.transcriptEntry(atOrBefore: seconds) {
            target = line
        }
        guard let target else {
            if time != nil { NSSound.beep() }
            return
        }
        scroll(to: target, proxy)
        if play, case let .transcript(lineTime, _, _) = doc.entries[target].line {
            player.play(.init(document: doc.url, entry: target, time: lineTime))
        }
    }

    private func scroll(to target: Int, _ proxy: ScrollViewProxy) {
        withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(target, anchor: .center) }
        withAnimation(.easeIn(duration: 0.15)) { highlighted = target }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            if highlighted == target { withAnimation(.easeOut(duration: 0.6)) { highlighted = nil } }
        }
    }
}

/// Compact warm amber alert strip shown at the top of an unreviewed or incomplete meeting.
private struct AttentionBanner: View {
    let attention: MeetingAttention
    let onReview: () -> Void
    let onJumpVoice: () -> Void
    let onJumpTask: () -> Void
    private let t = ViewerText.t

    private var summaryText: String {
        var parts: [String] = []
        if attention.unreviewed {
            parts.append(t("Ata não revisada", "Not reviewed yet"))
        }
        if !attention.unnamedVoices.isEmpty {
            let count = attention.unnamedVoices.count
            let sample = attention.unnamedVoices.prefix(2).joined(separator: ", ")
            parts.append(count == 1
                         ? t("1 voz sem nome (\(sample))", "1 unnamed voice (\(sample))")
                         : t("\(count) vozes sem nome (\(sample))", "\(count) unnamed voices (\(sample))"))
        }
        if !attention.ownerlessTaskOrdinals.isEmpty {
            let count = attention.ownerlessTaskOrdinals.count
            parts.append(count == 1
                         ? t("1 tarefa sem dono", "1 task without owner")
                         : t("\(count) tarefas sem dono", "\(count) tasks without owner"))
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(summaryText)
                .font(.callout)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) {
                if attention.unreviewed {
                    Button(t("Revisar", "Mark reviewed"), action: onReview)
                        .buttonStyle(.link)
                        .font(.callout.weight(.medium))
                }
                if !attention.unnamedVoices.isEmpty {
                    Button(t("Renomear", "Rename"), action: onJumpVoice)
                        .buttonStyle(.link)
                        .font(.callout.weight(.medium))
                }
                if !attention.ownerlessTaskOrdinals.isEmpty {
                    Button(t("Ver tarefa", "View task"), action: onJumpTask)
                        .buttonStyle(.link)
                        .font(.callout.weight(.medium))
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.11), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.orange.opacity(0.28), lineWidth: 1))
    }
}

/// Shown while the meeting audio plays: where it started, go back there, stop (Esc).
struct NowPlayingBar: View {
    let time: String
    let onShow: () -> Void
    let onStop: () -> Void
    private let t = ViewerText.t

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.wave.2.fill").foregroundStyle(ProsaTheme.accent)
            Button(action: onShow) {
                Text(t("Ouvindo desde \(time)", "Playing from \(time)")).monospacedDigit()
            }
            .buttonStyle(.plain)
            .help(t("Ir para a linha", "Go to the line"))
            Button(t("Parar", "Stop"), systemImage: "stop.fill", action: onStop)
                .labelStyle(.titleAndIcon)
                .keyboardShortcut(.cancelAction)
                .help(t("Parar (Esc)", "Stop (Esc)"))
        }
        .font(.callout)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color(nsColor: .separatorColor)))
        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
    }
}

struct MinutesLineView: View {
    let doc: MinutesDocument
    let line: MinutesLine
    let section: MinutesSection
    let taskOrdinal: Int?
    let transcriptOrdinal: Int?
    let query: String
    var canPlay = false
    var isPlaying = false
    let suggestions: [String]
    @ObservedObject var store: ViewerStore
    var onTime: (String) -> Void = { _ in }
    var onPlayTime: (String) -> Void = { _ in }
    var onPlayLine: (String) -> Void = { _ in }

    @State private var editingTask = false
    @State private var renamingSpeaker = false
    @State private var hoveringRow = false
    @State private var copiedLine = false

    private static let youLabels = MeetingLanguage.youLabels
    private let t = ViewerText.t

    var body: some View {
        switch line {
        case let .title(text):
            Text(text).font(.system(.title, design: .default, weight: .bold)).padding(.bottom, 4)
        case let .heading(text):
            Text(text).font(.title3.weight(.semibold)).padding(.top, 14)
        case let .warning(text):
            viewerInline(text)
                .font(.callout)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
        case let .task(original):
            taskView(original: original)
        case let .agenda(item):
            let style = ViewerText.status(item.status, label: item.label)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: style.icon).foregroundStyle(style.color)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(item.label).font(.caption.weight(.semibold)).foregroundStyle(style.color)
                        if let time = item.time { timeLink(time) }
                    }
                    viewerInline(item.text).fontWeight(.medium)
                    if let note = item.note {
                        viewerInline(note).font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
        case let .bullet(text, time):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if section == .decisions && !MinutesVocabulary.isPlaceholder(text) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.callout)
                        .foregroundStyle(.green.opacity(0.85))
                } else {
                    Text("•").foregroundStyle(.secondary)
                }
                viewerInline(text)
                if let time { timeLink(time) }
            }
        case let .transcript(time, speaker, text):
            transcriptView(time: time, originalSpeaker: speaker, text: text)
        case let .note(text):
            Text(text).italic().foregroundStyle(.secondary)
        case let .paragraph(text):
            viewerInline(text).lineSpacing(4)
        case .divider:
            Divider().padding(.vertical, 12)
        }
    }

    @ViewBuilder
    private func taskView(original: MinutesTask) -> some View {
        let ordinal = taskOrdinal
        let task = ordinal.map { store.resolvedTask(ordinal: $0, original: original, in: doc) } ?? original
        let ownerless = ViewerChecks.isOwnerless(task.owner)
        let overdue = MinutesDueDate.isOverdue(task.due, done: task.done, referenceDate: doc.date)

        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Button {
                if let ordinal { store.toggleTaskDone(ordinal: ordinal, original: original, in: doc) }
            } label: {
                Image(systemName: task.done ? "checkmark.square.fill" : "square")
                    .foregroundStyle(task.done ? ProsaTheme.accent : Color.secondary)
            }
            .buttonStyle(.plain)
            .disabled(ordinal == nil)
            .help(task.done ? t("Marcar como pendente", "Mark as pending") : t("Marcar como feita", "Mark as done"))

            VStack(alignment: .leading, spacing: 5) {
                viewerInline(task.text)
                    .strikethrough(task.done)
                    .foregroundStyle(task.done ? .secondary : .primary)

                HStack(spacing: 6) {
                    if let owner = task.owner, !ownerless {
                        ViewerChip(text: owner, systemImage: "person")
                            .help(t("Responsável", "Owner"))
                    } else if !MinutesVocabulary.isPlaceholder(task.text) {
                        ViewerChip(text: t("Sem dono", "No owner"), systemImage: "exclamationmark.triangle", tint: .orange)
                            .help(t("Clique no lápis para definir um responsável", "Click the pencil to assign an owner"))
                    }
                    if let due = task.due, !due.isEmpty {
                        ViewerChip(text: due, systemImage: "calendar", tint: overdue ? .red : .orange)
                            .help(overdue ? t("Prazo atrasado", "Overdue") : t("Prazo", "Due"))
                    }
                    if let time = task.time { timeLink(time) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let ordinal {
                Button { editingTask = true } label: {
                    Image(systemName: "pencil")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .opacity(hoveringRow || editingTask ? 1 : 0.25)
                .help(t("Editar tarefa, responsável ou prazo", "Edit task, owner, or due date"))
                .popover(isPresented: $editingTask) {
                    TaskEditorPopover(
                        original: original,
                        current: task,
                        hasEdit: store.hasTaskEdit(ordinal: ordinal, in: doc),
                        suggestions: suggestions,
                        onSave: { text, owner, due in
                            store.updateTask(ordinal: ordinal, original: original, text: text, owner: owner, due: due, in: doc)
                        },
                        onReset: { store.resetTask(ordinal: ordinal, in: doc) },
                        onDismiss: { editingTask = false }
                    )
                }
            }
        }
        .padding(.vertical, 3)
        .onHover { hoveringRow = $0 }
        .contextMenu {
            if let ordinal {
                Button(task.done ? t("Marcar como pendente", "Mark as Pending") : t("Marcar como feita", "Mark as Done")) {
                    store.toggleTaskDone(ordinal: ordinal, original: original, in: doc)
                }
                Button(t("Editar tarefa…", "Edit Task…")) { editingTask = true }
            }
        }
    }

    @ViewBuilder
    private func transcriptView(time: String, originalSpeaker: String, text: String) -> some View {
        let ordinal = transcriptOrdinal ?? 0
        let speaker = store.resolvedSpeaker(transcriptOrdinal: ordinal, original: originalSpeaker, in: doc)
        let isUnnamed = ViewerChecks.isUnnamedVoice(speaker)
        let isYou = Self.youLabels.contains(speaker)

        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if canPlay {
                Button { onPlayLine(time) } label: {
                    Image(systemName: isPlaying ? "stop.circle.fill" : "play.circle")
                        .foregroundStyle(isPlaying ? ProsaTheme.accent : Color.secondary)
                }
                .buttonStyle(.plain)
                .help(isPlaying ? t("Parar", "Stop") : t("Ouvir a reunião deste ponto", "Listen to the meeting from here"))
                .accessibilityLabel(isPlaying ? t("Parar", "Stop") : t("Ouvir de \(time)", "Listen from \(time)"))
            }
            Text(time).font(.caption.monospacedDigit()).foregroundStyle(.tertiary)

            Button { renamingSpeaker = true } label: {
                Text(speaker)
                    .font(.caption.weight(.semibold))
                    .underline(isUnnamed || hoveringRow, pattern: isUnnamed ? .dot : .solid, color: isUnnamed ? .orange : .secondary.opacity(0.5))
                    .foregroundStyle(isYou ? ProsaTheme.accent : (isUnnamed ? Color.orange : Color.secondary))
                    .frame(minWidth: 68, maxWidth: 96, alignment: .leading)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .help(t("Clique para renomear este falante", "Click to rename this speaker"))
            .popover(isPresented: $renamingSpeaker) {
                SpeakerRenamePopover(
                    original: originalSpeaker,
                    current: speaker,
                    hasOverride: store.hasSpeakerOverride(transcriptOrdinal: ordinal, original: originalSpeaker, in: doc),
                    suggestions: suggestions,
                    onSave: { newName, allInMeeting in
                        store.renameSpeaker(original: originalSpeaker, to: newName, transcriptOrdinal: ordinal, allInMeeting: allInMeeting, in: doc)
                    },
                    onReset: { allInMeeting in
                        store.resetSpeaker(original: originalSpeaker, transcriptOrdinal: ordinal, allInMeeting: allInMeeting, in: doc)
                    },
                    onDismiss: { renamingSpeaker = false }
                )
            }

            viewerInline(text)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                ViewerExport.copyTranscriptLine(time: time, speaker: speaker, text: text)
                copiedLine = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copiedLine = false }
            } label: {
                Image(systemName: copiedLine ? "checkmark" : "doc.on.doc")
                    .font(.caption)
                    .foregroundStyle(copiedLine ? Color.green : Color.secondary)
            }
            .buttonStyle(.plain)
            .opacity(hoveringRow || copiedLine ? 1 : 0)
            .help(t("Copiar trecho com o minuto", "Copy passage with timestamp"))
            .accessibilityLabel(t("Copiar fala de \(time)", "Copy line from \(time)"))
        }
        .padding(.vertical, 3)
        .background(matchesQuery(text) ? Color.yellow.opacity(0.18) : Color.clear)
        .onHover { hoveringRow = $0 }
        .contextMenu {
            Button(t("Copiar trecho com minuto", "Copy Passage with Time")) {
                ViewerExport.copyTranscriptLine(time: time, speaker: speaker, text: text)
            }
            Button(t("Renomear falante…", "Rename Speaker…")) {
                renamingSpeaker = true
            }
            if canPlay {
                Divider()
                Button(isPlaying ? t("Parar áudio", "Stop Audio") : t("Ouvir deste ponto", "Listen from Here")) {
                    onPlayLine(time)
                }
            }
        }
    }

    @ViewBuilder private func timeLink(_ time: String) -> some View {
        TimeLink(time: time, canPlay: canPlay, onGo: { onTime(time) }, onPlay: { onPlayTime(time) })
        if canPlay {
            Button { onPlayTime(time) } label: {
                Image(systemName: "play.circle").foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help(t("Ouvir a reunião deste momento", "Listen to the meeting from this moment"))
            .accessibilityLabel(t("Ouvir de \(time)", "Listen from \(time)"))
        }
    }

    private func matchesQuery(_ text: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces)
        return !q.isEmpty && text.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }
}
