import AppKit
import SwiftUI

// Pieces shared by the minutes window's views.

/// Prosa's signature Copacabana sidewalk colors (charcoal #2C2C2A and cream #F1EFE8 from the app icon),
/// adapted dynamically for macOS Light and Dark mode while keeping text and controls in system colors.
enum ProsaTheme {
    private static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return isDark ? dark : light
        })
    }

    static let charcoalNS = NSColor(srgbRed: 0x2C / 255.0, green: 0x2C / 255.0, blue: 0x2A / 255.0, alpha: 1)
    static let creamNS = NSColor(srgbRed: 0xF1 / 255.0, green: 0xEF / 255.0, blue: 0xE8 / 255.0, alpha: 1)

    /// Reading canvas: warm editorial paper in Light mode, deep charcoal in Dark mode.
    static let canvas = dynamic(
        light: NSColor(srgbRed: 0xFC / 255.0, green: 0xFB / 255.0, blue: 0xF8 / 255.0, alpha: 1),
        dark: NSColor(srgbRed: 0x1E / 255.0, green: 0x1E / 255.0, blue: 0x1C / 255.0, alpha: 1)
    )

    /// Sidebar background: Prosa cream in Light mode, Prosa charcoal in Dark mode.
    static let sidebar = dynamic(
        light: creamNS,
        dark: charcoalNS
    )

    /// Subtle surface for cards, badges, and hover states.
    static let surface = dynamic(
        light: creamNS.withAlphaComponent(0.75),
        dark: charcoalNS.withAlphaComponent(0.9)
    )

    /// Highlight for the selected meeting row in the sidebar.
    static let selection = dynamic(
        light: charcoalNS.withAlphaComponent(0.11),
        dark: creamNS.withAlphaComponent(0.14)
    )

    /// Highlight color (links, times, selected filter, the unreviewed dot): the sea green of
    /// Copacabana, light and calm next to charcoal and cream. Text uses the deeper `accentText`
    /// so it stays readable on the paper background.
    static let accent = dynamic(
        light: NSColor(srgbRed: 0x6F / 255.0, green: 0xA8 / 255.0, blue: 0x9C / 255.0, alpha: 1),
        dark: NSColor(srgbRed: 0x8F / 255.0, green: 0xC7 / 255.0, blue: 0xBA / 255.0, alpha: 1)
    )
    static let accentText = dynamic(
        light: NSColor(srgbRed: 0x2F / 255.0, green: 0x6E / 255.0, blue: 0x63 / 255.0, alpha: 1),
        dark: NSColor(srgbRed: 0x9F / 255.0, green: 0xD4 / 255.0, blue: 0xC7 / 255.0, alpha: 1)
    )

    /// Accent ink for the unreviewed dot and subtle Prosa brand details.
    static let ink = dynamic(
        light: charcoalNS,
        dark: creamNS
    )

    /// Soft border matching the charcoal/cream palette.
    static let border = dynamic(
        light: charcoalNS.withAlphaComponent(0.12),
        dark: creamNS.withAlphaComponent(0.14)
    )
}

/// Appearance override for the minutes window (defaults to following macOS Light/Dark mode).
enum ViewerAppearance: String, CaseIterable {
    case system
    case light
    case dark

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var label: String {
        switch self {
        case .system: return ViewerText.t("Automático (sistema)", "Automatic (System)")
        case .light: return ViewerText.t("Claro", "Light")
        case .dark: return ViewerText.t("Escuro", "Dark")
        }
    }
}

/// The Prosa mark: the two waves of Copacabana's sidewalk on a rounded square, as in the app icon
/// (charcoal and cream, swapped in dark mode so it stays visible on the sidebar).
struct ProsaLogo: View {
    var size: CGFloat = 22

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .fill(ProsaTheme.ink)
                Waves()
                    .stroke(ProsaTheme.sidebar, style: StrokeStyle(lineWidth: size * 0.085, lineCap: .round, lineJoin: .round))
                    .padding(.horizontal, size * 0.2)
            }
            .frame(width: size, height: size)
            Text("Prosa")
                .font(.system(size: size * 0.72, weight: .semibold, design: .rounded))
                .foregroundStyle(ProsaTheme.ink)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Prosa")
    }

    private struct Waves: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path()
            let amplitude = rect.height * 0.065
            let wavelength = rect.width / 1.35
            for offset in [-0.13, 0.13] {
                let mid = rect.midY + rect.height * offset
                path.move(to: CGPoint(x: rect.minX, y: mid))
                var x: CGFloat = 0
                while x < rect.width {
                    x = min(rect.width, x + 0.5)
                    path.addLine(to: CGPoint(x: rect.minX + x, y: mid - sin(x / wavelength * 2 * .pi) * amplitude))
                }
            }
            return path
        }
    }
}

extension Date {
    /// A date written in the meetings' language ("14 de dez."), whatever the Mac's own language.
    func viewerText(_ style: Date.FormatStyle) -> String { formatted(style.locale(MeetingLanguage.locale)) }
}

/// Always-visible light/dark switch at the bottom of the sidebar: each click goes
/// automatic → light → dark → automatic (the same setting as More › Appearance).
struct AppearanceButton: View {
    @Binding var appearanceRaw: String

    private var current: ViewerAppearance { ViewerAppearance(rawValue: appearanceRaw) ?? .system }

    private var icon: String {
        switch current {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    var body: some View {
        Button {
            let next: ViewerAppearance = current == .system ? .light : current == .light ? .dark : .system
            appearanceRaw = next.rawValue
        } label: {
            Label(current.label, systemImage: icon)
                .font(.callout)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .help(ViewerText.t("Aparência: automático, claro ou escuro", "Appearance: automatic, light or dark"))
    }
}

/// The window's words, in Portuguese when the meetings are in Portuguese, otherwise in English.
enum ViewerText {
    static var portuguese: Bool { MeetingLanguage.locale.language.languageCode?.identifier == "pt" }

    static func t(_ pt: String, _ en: String) -> String { portuguese ? pt : en }

    static func sectionName(_ section: MinutesSection) -> String {
        switch section {
        case .summary: return t("Resumo", "Summary")
        case .topics: return t("Tópicos", "Topics")
        case .agenda: return t("Pauta", "Agenda")
        case .decisions: return t("Decisões", "Decisions")
        case .tasks: return t("Tarefas", "Tasks")
        case .transcript: return t("Transcrição", "Transcript")
        case .header, .other: return t("Ata", "Minutes")
        }
    }

    static func status(_ status: MinutesAgendaItem.Status, label: String) -> (icon: String, color: Color) {
        switch status {
        case .decided: return ("checkmark.seal.fill", .green)
        case .discussed: return ("bubble.left.and.bubble.right.fill", ProsaTheme.accentText)
        case .postponed: return ("clock.arrow.circlepath", .orange)
        case .notDiscussed: return ("minus.circle", .secondary)
        case .other: return ("circle", .secondary)
        }
    }
}

/// Where the window is: all tasks, the week, the questions, or one meeting.
enum ViewerPane: Hashable {
    case tasks
    case week
    case ask
    case meeting(URL)
}

/// A request to show a moment of a meeting (and maybe play it).
struct MinutesJump: Equatable {
    let id = UUID()
    let document: URL
    /// A transcript time: go to the line at or just before it.
    let time: String?
    /// Otherwise a line of the file (index in its entries); nil with no time = the top.
    let entry: Int?
    let play: Bool
}

/// A small clickable time ("00:12:34") that goes to that moment of the transcript.
struct TimeLink: View {
    let time: String
    var canPlay = false
    let onGo: () -> Void
    var onPlay: (() -> Void)?

    var body: some View {
        Button(action: onGo) {
            Text(time)
                .font(.caption.monospacedDigit())
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(ProsaTheme.accent.opacity(0.16), in: Capsule())
                .foregroundStyle(ProsaTheme.accentText)
        }
        .buttonStyle(.plain)
        .help(ViewerText.t("Ir para este momento da transcrição", "Go to this moment of the transcript"))
        .accessibilityLabel(ViewerText.t("Ir para \(time)", "Go to \(time)"))
        .contextMenu {
            Button(ViewerText.t("Ir para a transcrição", "Go to the Transcript"), action: onGo)
            if canPlay, let onPlay {
                Button(ViewerText.t("Ouvir daqui", "Listen from Here"), action: onPlay)
            }
        }
    }
}

/// A small rounded label (owner, due date, warning).
struct ViewerChip: View {
    let text: String
    let systemImage: String
    var tint: Color = ProsaTheme.accent

    var body: some View {
        Label(text, systemImage: systemImage)
            .labelStyle(.titleAndIcon)
            .font(.caption.weight(.medium))
            .foregroundStyle(tint == ProsaTheme.accent ? Color.primary : tint)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(tint.opacity(0.14), in: Capsule())
    }
}

/// Inline popover to edit a task's description, owner, or due date (saved in the viewer sidecar).
struct TaskEditorPopover: View {
    let original: MinutesTask
    let current: MinutesTask
    let hasEdit: Bool
    let suggestions: [String]
    let onSave: (_ text: String, _ owner: String, _ due: String) -> Void
    let onReset: () -> Void
    let onDismiss: () -> Void

    @State private var text: String
    @State private var owner: String
    @State private var due: String
    private let t = ViewerText.t

    init(original: MinutesTask, current: MinutesTask, hasEdit: Bool, suggestions: [String],
         onSave: @escaping (String, String, String) -> Void, onReset: @escaping () -> Void, onDismiss: @escaping () -> Void) {
        self.original = original
        self.current = current
        self.hasEdit = hasEdit
        self.suggestions = suggestions
        self.onSave = onSave
        self.onReset = onReset
        self.onDismiss = onDismiss
        _text = State(initialValue: current.text)
        _owner = State(initialValue: current.owner ?? "")
        _due = State(initialValue: current.due ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(t("Editar tarefa", "Edit task"))
                .font(.headline)

            VStack(alignment: .leading, spacing: 4) {
                Text(t("Descrição", "Description")).font(.caption).foregroundStyle(.secondary)
                TextField(t("O que precisa ser feito", "What needs to be done"), text: $text, axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(t("Responsável", "Owner")).font(.caption).foregroundStyle(.secondary)
                TextField(t("Nome da pessoa", "Person's name"), text: $owner)
                    .textFieldStyle(.roundedBorder)
                if !suggestions.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(suggestions, id: \.self) { name in
                                Button(name) { owner = name }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(t("Prazo", "Due date")).font(.caption).foregroundStyle(.secondary)
                TextField(t("Ex.: 20/12/2026", "E.g. 12/20/2026"), text: $due)
                    .textFieldStyle(.roundedBorder)
            }

            HStack {
                if hasEdit {
                    Button(t("Restaurar original", "Reset to original"), role: .destructive) {
                        onReset()
                        onDismiss()
                    }
                    .buttonStyle(.borderless)
                    .font(.callout)
                }
                Spacer()
                Button(t("Cancelar", "Cancel")) { onDismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(t("Salvar", "Save")) {
                    onSave(text, owner, due)
                    onDismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(width: 340)
    }
}

/// Inline popover to rename a speaker ("only this line" or "everywhere in this meeting").
struct SpeakerRenamePopover: View {
    let original: String
    let current: String
    let hasOverride: Bool
    let suggestions: [String]
    let onSave: (_ newName: String, _ allInMeeting: Bool) -> Void
    let onReset: (_ allInMeeting: Bool) -> Void
    let onDismiss: () -> Void

    @State private var name: String
    @State private var scopeAll = true
    private let t = ViewerText.t

    init(original: String, current: String, hasOverride: Bool, suggestions: [String],
         onSave: @escaping (String, Bool) -> Void, onReset: @escaping (Bool) -> Void, onDismiss: @escaping () -> Void) {
        self.original = original
        self.current = current
        self.hasOverride = hasOverride
        self.suggestions = suggestions.filter { $0 != current }
        self.onSave = onSave
        self.onReset = onReset
        self.onDismiss = onDismiss
        _name = State(initialValue: ViewerChecks.isUnnamedVoice(current) ? "" : current)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(t("Renomear falante", "Rename speaker"))
                .font(.headline)

            VStack(alignment: .leading, spacing: 4) {
                Text(t("Nome", "Name")).font(.caption).foregroundStyle(.secondary)
                TextField(original, text: $name)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(save)
                if !suggestions.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(suggestions, id: \.self) { s in
                                Button(s) { name = s }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                            }
                        }
                    }
                }
            }

            Picker(t("Aplicar em", "Apply to"), selection: $scopeAll) {
                Text(t("Em toda esta reunião", "Everywhere in this meeting")).tag(true)
                Text(t("Só neste trecho", "Only this line")).tag(false)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()

            HStack {
                if hasOverride {
                    Button(t("Restaurar", "Reset"), role: .destructive) {
                        onReset(scopeAll)
                        onDismiss()
                    }
                    .buttonStyle(.borderless)
                    .font(.callout)
                }
                Spacer()
                Button(t("Cancelar", "Cancel")) { onDismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(t("Salvar", "Save"), action: save)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(16)
        .frame(width: 300)
    }

    private func save() {
        onSave(name, scopeAll)
        onDismiss()
    }
}

/// Bold and italics inside a line. Most lines (the whole transcript) have no marks and skip the
/// Markdown parser; the ones that do are parsed once and kept, since the window redraws often.
@MainActor private var inlineCache: [String: AttributedString] = [:]

@MainActor func viewerInline(_ text: String) -> Text {
    guard text.contains(where: { $0 == "*" || $0 == "_" || $0 == "`" || $0 == "[" }) else { return Text(verbatim: text) }
    if let cached = inlineCache[text] { return Text(cached) }
    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    guard let attributed = try? AttributedString(markdown: text, options: options) else { return Text(verbatim: text) }
    if inlineCache.count > 4000 { inlineCache.removeAll() }
    inlineCache[text] = attributed
    return Text(attributed)
}

extension MinutesDocument {
    /// "14 Dec 2026, 11:02" — how a meeting is named in the week and in the answers.
    var shortName: String {
        date.viewerText(.dateTime.day().month(.abbreviated).year()) + ", " + date.viewerText(.dateTime.hour().minute())
    }
}
