import AppKit
import SwiftUI

// Pieces shared by the minutes window's views.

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
        case .discussed: return ("bubble.left.and.bubble.right.fill", .blue)
        case .postponed: return ("clock.arrow.circlepath", .orange)
        case .notDiscussed: return ("minus.circle", .secondary)
        case .other: return ("circle", .secondary)
        }
    }
}

/// Where the window is: the week, the questions, or one meeting.
enum ViewerPane: Hashable {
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
                .background(Color.accentColor.opacity(0.12), in: Capsule())
                .foregroundStyle(Color.accentColor)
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

/// A small rounded label (owner, due date).
struct ViewerChip: View {
    let text: String
    let systemImage: String
    var tint: Color = .accentColor

    var body: some View {
        Label(text, systemImage: systemImage)
            .labelStyle(.titleAndIcon)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(tint.opacity(0.14), in: Capsule())
    }
}

/// Bold and italics inside a line.
func viewerInline(_ text: String) -> Text {
    let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
    if let attributed = try? AttributedString(markdown: text, options: options) {
        return Text(attributed)
    }
    return Text(text)
}

extension MinutesDocument {
    /// "14 Dec 2026, 11:02" — how a meeting is named in the week and in the answers.
    var shortName: String {
        date.formatted(.dateTime.day().month(.abbreviated).year()) + ", " + date.formatted(.dateTime.hour().minute())
    }
}
