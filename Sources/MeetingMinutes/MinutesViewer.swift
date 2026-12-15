import AppKit
import SwiftUI

// The minutes files are read in ViewerParsing.swift (MinutesDocument, MinutesLine), searched in
// ViewerSearch.swift; the week is in ViewerWeek.swift, the questions in ViewerAsk.swift and the
// kept audio is played by ViewerAudio.swift.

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

/// A small reader for the minutes: the list on the left, the minutes on the right, a search
/// over everything, the week's decisions and tasks, and questions to the minutes.
/// The files stay plain Markdown in the minutes folder.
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
                contentRect: NSRect(x: 0, y: 0, width: 960, height: 640),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false
            )
            window.title = "Prosa"
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("ProsaMinutesViewer")
            window.contentMinSize = NSSize(width: 680, height: 420)
            window.contentViewController = NSHostingController(rootView: MinutesViewerView(model: model))
            if !window.setFrameUsingName("ProsaMinutesViewer") { window.center() }
            // Closing the window stops any meeting audio playing.
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { _ in
                MainActor.assumeIsolated { MinutesAudioPlayer.shared.stop() }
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
    /// A moment of a meeting to show (set by the time links, the week and the answers).
    @Published var jump: MinutesJump?
    /// How many weeks before the current one "Week" shows (0 = the 7 days ending today).
    @Published var weeksBack = 0
    let ask = MinutesAskModel()

    var filtered: [MinutesDocument] { documents.filter { $0.matches(query) } }

    var selection: URL? {
        if case let .meeting(url) = pane { return url }
        return nil
    }

    var selected: MinutesDocument? {
        guard let selection else { return nil }
        return documents.first { $0.url == selection }
    }

    func reload(selecting url: URL? = nil) {
        let loaded = MinutesDocument.loadAll()
        if loaded != documents { documents = loaded }
        if let url {
            // The same file may come as a differently written URL (from a notification, the menu).
            let path = url.standardizedFileURL.resolvingSymlinksInPath().path
            let match = documents.first { $0.url.standardizedFileURL.resolvingSymlinksInPath().path == path }
            pane = .meeting(match?.url ?? url)
        }
        switch pane {
        case .week, .ask:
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
    private let t = ViewerText.t

    var body: some View {
        NavigationSplitView {
            List(selection: $model.pane) {
                Section {
                    Label(t("Semana", "Week"), systemImage: "calendar")
                        .tag(ViewerPane.week)
                    Label(t("Pergunte às atas", "Ask the Minutes"), systemImage: "questionmark.bubble")
                        .tag(ViewerPane.ask)
                }
                Section(t("Reuniões", "Meetings")) {
                    if model.documents.isEmpty {
                        Text(t("Nenhuma ata ainda. Use o atalho de gravação numa reunião: a ata aparece aqui.",
                               "No minutes yet. Press the recording shortcut in a meeting: the minutes show up here."))
                            .font(.callout).foregroundStyle(.secondary)
                            .selectionDisabled()
                    } else if model.filtered.isEmpty {
                        Text(t("Nenhuma ata com “\(model.query)”.", "No minutes with “\(model.query)”."))
                            .font(.callout).foregroundStyle(.secondary)
                            .selectionDisabled()
                    }
                    ForEach(model.filtered) { doc in
                        MinutesRow(doc: doc).tag(ViewerPane.meeting(doc.url))
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 240, ideal: 290, max: 380)
        } detail: {
            switch model.pane {
            case .week:
                MinutesWeekView(model: model)
            case .ask:
                MinutesAskView(model: model, ask: model.ask)
            case .meeting:
                if let doc = model.selected {
                    MinutesDetail(doc: doc, query: model.query, model: model)
                } else {
                    ContentUnavailableView(t("Escolha uma reunião", "Pick a meeting"), systemImage: "doc.text")
                }
            case nil:
                ContentUnavailableView(t("Escolha uma reunião", "Pick a meeting"), systemImage: "doc.text")
            }
        }
        .searchable(text: $model.query, placement: .sidebar, prompt: t("Buscar em todas as atas", "Search all minutes"))
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            model.reload()
        }
    }
}

struct MinutesRow: View {
    let doc: MinutesDocument

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(doc.date, format: .dateTime.day().month(.abbreviated).year())
                    .font(.headline)
                Spacer()
                Text(doc.date, format: .dateTime.hour().minute())
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            if !doc.excerpt.isEmpty {
                Text(doc.excerpt).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            if let duration = doc.duration {
                Label(duration, systemImage: "clock").font(.caption).foregroundStyle(.tertiary).monospacedDigit()
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - One meeting

struct MinutesDetail: View {
    let doc: MinutesDocument
    let query: String
    @ObservedObject var model: MinutesViewerModel
    @ObservedObject private var player = MinutesAudioPlayer.shared
    @State private var copied = false
    @State private var highlighted: Int?
    private let t = ViewerText.t

    var body: some View {
        let canPlay = !MinutesAudioPlayer.tracks(for: doc.url).isEmpty
        let playing = player.playing?.document == doc.url ? player.playing : nil

        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(doc.entries.indices, id: \.self) { index in
                        MinutesLineView(
                            line: doc.entries[index].line, query: query, canPlay: canPlay,
                            isPlaying: playing?.entry == index,
                            onTime: { time in show(time: time, entry: nil, play: false, proxy) },
                            onPlayTime: { time in show(time: time, entry: nil, play: true, proxy) },
                            onPlayLine: { time in player.toggle(document: doc.url, entry: index, time: time) }
                        )
                        .padding(.horizontal, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(Color.accentColor.opacity(highlighted == index ? 0.18 : 0))
                        )
                        .padding(.horizontal, -6)
                        .id(index)
                    }
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.horizontal, 32)
                .padding(.vertical, 24)
                .padding(.bottom, playing == nil ? 0 : 40)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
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
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(doc.minutesPart, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                } label: {
                    Label(copied ? t("Copiada", "Copied") : t("Copiar Ata", "Copy Minutes"),
                          systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .help(t("Copiar a ata (sem a transcrição)", "Copy the minutes (without the transcript)"))
                Button { NSWorkspace.shared.open(doc.url) } label: {
                    Label(t("Abrir Arquivo", "Open File"), systemImage: "square.and.pencil")
                }
                .help(t("Abrir o .md no seu app padrão", "Open the .md in your default app"))
                Button { NSWorkspace.shared.activateFileViewerSelecting([doc.url]) } label: {
                    Label(t("Mostrar no Finder", "Show in Finder"), systemImage: "folder")
                }
            }
        }
        .navigationTitle(doc.date.formatted(.dateTime.day().month(.wide).year()))
    }

    /// A jump asked from elsewhere (the week, an answer) for this meeting.
    private func consumeJump(_ proxy: ScrollViewProxy) {
        guard let jump = model.jump, jump.document == doc.url else { return }
        model.jump = nil
        // Give the list a moment to lay out before scrolling (it may have just appeared).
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

/// Shown while the meeting audio plays: where it started, go back there, stop (Esc).
struct NowPlayingBar: View {
    let time: String
    let onShow: () -> Void
    let onStop: () -> Void
    private let t = ViewerText.t

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.wave.2.fill").foregroundStyle(Color.accentColor)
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
    let line: MinutesLine
    let query: String
    var canPlay = false
    var isPlaying = false
    var onTime: (String) -> Void = { _ in }
    var onPlayTime: (String) -> Void = { _ in }
    var onPlayLine: (String) -> Void = { _ in }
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
                .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
        case let .task(task):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: task.done ? "checkmark.square" : "square").foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    viewerInline(task.text)
                    if task.owner != nil || task.due != nil || task.time != nil {
                        HStack(spacing: 6) {
                            if let owner = task.owner {
                                ViewerChip(text: owner, systemImage: "person")
                                    .help(t("Responsável", "Owner"))
                            }
                            if let due = task.due {
                                ViewerChip(text: due, systemImage: "calendar", tint: .orange)
                                    .help(t("Prazo", "Due"))
                            }
                            if let time = task.time { timeLink(time) }
                        }
                    }
                }
            }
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
                Text("•").foregroundStyle(.secondary)
                viewerInline(text)
                if let time { timeLink(time) }
            }
        case let .transcript(time, speaker, text):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                if canPlay {
                    Button { onPlayLine(time) } label: {
                        Image(systemName: isPlaying ? "stop.circle.fill" : "play.circle")
                            .foregroundStyle(isPlaying ? Color.accentColor : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(isPlaying ? t("Parar", "Stop") : t("Ouvir a reunião deste ponto", "Listen to the meeting from here"))
                    .accessibilityLabel(isPlaying ? t("Parar", "Stop") : t("Ouvir de \(time)", "Listen from \(time)"))
                }
                Text(time).font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
                Text(speaker).font(.caption.weight(.semibold))
                    .foregroundStyle(Self.youLabels.contains(speaker) ? Color.accentColor : Color.secondary)
                    .frame(width: 64, alignment: .leading)
                viewerInline(text)
            }
            .padding(.vertical, 2)
            .background(matchesQuery(text) ? Color.yellow.opacity(0.18) : Color.clear)
        case let .note(text):
            Text(text).italic().foregroundStyle(.secondary)
        case let .paragraph(text):
            viewerInline(text).lineSpacing(3)
        case .divider:
            Divider().padding(.vertical, 10)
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
