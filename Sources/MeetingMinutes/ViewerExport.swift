import AppKit
import CoreText
import Foundation
import UniformTypeIdentifiers

/// Copy formats and PDF/Word (.docx) export for minutes, tasks, and week summaries.
/// Uses resolved local edits (done checkboxes, edited tasks, renamed speakers) without touching the .md file.
enum ViewerExport {
    enum CopyFormat {
        case minutes
        case whatsapp
        case email
        case full
    }

    // MARK: - Copy to pasteboard

    @MainActor
    static func copy(_ format: CopyFormat, doc: MinutesDocument, store: ViewerStore) {
        let pb = NSPasteboard.general
        pb.clearContents()
        switch format {
        case .minutes:
            pb.setString(renderMarkdown(doc: doc, store: store, includeTranscript: false), forType: .string)
        case .full:
            pb.setString(renderMarkdown(doc: doc, store: store, includeTranscript: true), forType: .string)
        case .whatsapp:
            pb.setString(renderWhatsApp(doc: doc, store: store), forType: .string)
        case .email:
            let plain = renderEmailPlain(doc: doc, store: store)
            let html = renderEmailHTML(doc: doc, store: store)
            let item = NSPasteboardItem()
            item.setString(plain, forType: .string)
            if let htmlData = html.data(using: .utf8) {
                item.setData(htmlData, forType: .html)
                if let attr = try? NSAttributedString(
                    data: htmlData,
                    options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue],
                    documentAttributes: nil
                ), let rtf = try? attr.data(from: NSRange(location: 0, length: attr.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]) {
                    item.setData(rtf, forType: .rtf)
                }
            }
            pb.writeObjects([item])
        }
    }

    static func copyTranscriptLine(time: String, speaker: String, text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString("[\(time)] \(speaker): \(text)", forType: .string)
    }

    @MainActor
    static func copyTaskList(_ items: [(doc: MinutesDocument, task: MinutesTask)], title: String) {
        let t = ViewerText.t
        var lines = ["*\(title)*", ""]
        for item in items {
            let box = item.task.done ? "☑" : "☐"
            var line = "\(box) \(plain(item.task.text))"
            var meta: [String] = []
            if let owner = item.task.owner, !ViewerChecks.isOwnerless(owner) {
                meta.append(owner)
            } else {
                meta.append(t("Sem dono", "No owner"))
            }
            if let due = item.task.due, !due.isEmpty {
                meta.append(due)
            }
            meta.append(item.doc.date.viewerText(.dateTime.day().month(.abbreviated)))
            line += " (\(meta.joined(separator: " · ")))"
            lines.append(line)
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(lines.joined(separator: "\n"), forType: .string)
    }

    @MainActor
    static func copyWeekSummary(meetings: [MinutesDocument], rangeTitle: String, store: ViewerStore) {
        let t = ViewerText.t
        var lines = ["*\(t("Semana", "Week")) — \(rangeTitle)*", ""]
        for doc in meetings {
            let decisions = doc.decisions
            let tasks = store.resolvedTasks(in: doc)
            if decisions.isEmpty && tasks.isEmpty { continue }
            lines.append("*\(doc.shortName)*")
            if !decisions.isEmpty {
                lines.append(t("Decisões:", "Decisions:"))
                for d in decisions { lines.append("• \(plain(d.text))") }
            }
            if !tasks.isEmpty {
                lines.append(t("Tarefas:", "Tasks:"))
                for item in tasks {
                    let box = item.task.done ? "☑" : "☐"
                    var tail: [String] = []
                    if let owner = item.task.owner, !ViewerChecks.isOwnerless(owner) { tail.append(owner) }
                    if let due = item.task.due, !due.isEmpty { tail.append(due) }
                    let suffix = tail.isEmpty ? "" : " (\(tail.joined(separator: " · ")))"
                    lines.append("\(box) \(plain(item.task.text))\(suffix)")
                }
            }
            lines.append("")
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), forType: .string)
    }

    // MARK: - Text renderers

    @MainActor
    static func renderMarkdown(doc: MinutesDocument, store: ViewerStore, includeTranscript: Bool) -> String {
        let t = ViewerText.t
        var out: [String] = []
        var taskOrdinal = 0
        var transcriptOrdinal = 0

        for entry in doc.entries {
            if !includeTranscript && (entry.section == .transcript || entry.line == .divider) {
                break
            }
            switch entry.line {
            case let .title(text):
                out.append("# \(text)\n")
            case let .warning(text):
                out.append("> \(text)\n")
            case let .heading(text):
                out.append("\n## \(text)")
            case let .paragraph(text):
                out.append(text)
            case let .note(text):
                out.append("_\(text)_")
            case let .bullet(text, time):
                let suffix = time.map { " — [\($0)]" } ?? ""
                out.append("- \(text)\(suffix)")
            case let .agenda(item):
                var line = "- **\(item.label):** \(item.text)"
                if let note = item.note { line += " — \(note)" }
                if let time = item.time { line += " — [\(time)]" }
                out.append(line)
            case let .task(original):
                let task = store.resolvedTask(ordinal: taskOrdinal, original: original, in: doc)
                taskOrdinal += 1
                let mark = task.done ? "x" : " "
                var line = "- [\(mark)] \(task.text)"
                if let owner = task.owner, !owner.isEmpty {
                    line += " — **\(t("Responsável", "Owner")):** \(owner)"
                }
                if let due = task.due, !due.isEmpty {
                    line += " — **\(t("Prazo", "Due")):** \(due)"
                }
                if let time = task.time { line += " — [\(time)]" }
                out.append(line)
            case .divider:
                out.append("\n---")
            case let .transcript(time, speaker, text):
                let name = store.resolvedSpeaker(transcriptOrdinal: transcriptOrdinal, original: speaker, in: doc)
                transcriptOrdinal += 1
                out.append("**[\(time)] [\(name)]:** \(text)")
            }
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @MainActor
    static func renderWhatsApp(doc: MinutesDocument, store: ViewerStore) -> String {
        let t = ViewerText.t
        var lines: [String] = []
        let dateLabel = doc.date.viewerText(.dateTime.day().month(.abbreviated).year().hour().minute())
        lines.append("*\(t("Ata", "Minutes")) — \(dateLabel)*")

        let summary = summaryParagraphs(in: doc)
        if !summary.isEmpty {
            lines.append("")
            lines.append("*\(t("Resumo", "Summary"))*")
            lines.append(summary.map(plain).joined(separator: "\n"))
        }

        let decisions = doc.decisions
        if !decisions.isEmpty {
            lines.append("")
            lines.append("*\(t("Decisões", "Decisions"))*")
            for d in decisions {
                lines.append("• \(plain(d.text))")
            }
        }

        let tasks = store.resolvedTasks(in: doc)
        if !tasks.isEmpty {
            lines.append("")
            lines.append("*\(t("Tarefas", "Tasks"))*")
            for item in tasks {
                let box = item.task.done ? "☑" : "☐"
                var meta: [String] = []
                if let owner = item.task.owner, !ViewerChecks.isOwnerless(owner) { meta.append(owner) }
                if let due = item.task.due, !due.isEmpty { meta.append(due) }
                let tail = meta.isEmpty ? "" : " — \(meta.joined(separator: " · "))"
                lines.append("\(box) \(plain(item.task.text))\(tail)")
            }
        }
        return lines.joined(separator: "\n")
    }

    @MainActor
    static func renderEmailPlain(doc: MinutesDocument, store: ViewerStore) -> String {
        let t = ViewerText.t
        var lines: [String] = []
        lines.append(doc.title)
        let summary = summaryParagraphs(in: doc)
        if !summary.isEmpty {
            lines.append("")
            lines.append(t("Resumo", "Summary"))
            lines.append(summary.map(plain).joined(separator: "\n\n"))
        }
        let decisions = doc.decisions
        if !decisions.isEmpty {
            lines.append("")
            lines.append(t("Decisões", "Decisions"))
            for d in decisions { lines.append("- \(plain(d.text))") }
        }
        let tasks = store.resolvedTasks(in: doc)
        if !tasks.isEmpty {
            lines.append("")
            lines.append(t("Tarefas", "Tasks"))
            for item in tasks {
                let box = item.task.done ? "[x]" : "[ ]"
                var meta: [String] = []
                if let owner = item.task.owner, !ViewerChecks.isOwnerless(owner) { meta.append("\(t("Responsável", "Owner")): \(owner)") }
                if let due = item.task.due, !due.isEmpty { meta.append("\(t("Prazo", "Due")): \(due)") }
                let tail = meta.isEmpty ? "" : " (\(meta.joined(separator: " · ")))"
                lines.append("\(box) \(plain(item.task.text))\(tail)")
            }
        }
        return lines.joined(separator: "\n")
    }

    @MainActor
    static func renderEmailHTML(doc: MinutesDocument, store: ViewerStore) -> String {
        let t = ViewerText.t
        var body = "<h2 style=\"font-family:-apple-system,Helvetica,Arial,sans-serif;margin:0 0 12px;\">\(escapeHTML(doc.title))</h2>"
        let summary = summaryParagraphs(in: doc)
        if !summary.isEmpty {
            body += "<h3 style=\"font-family:-apple-system,Helvetica,Arial,sans-serif;margin:16px 0 6px;\">\(escapeHTML(t("Resumo", "Summary")))</h3>"
            for p in summary {
                body += "<p style=\"font-family:-apple-system,Helvetica,Arial,sans-serif;margin:0 0 8px;line-height:1.45;\">\(escapeHTML(plain(p)))</p>"
            }
        }
        let decisions = doc.decisions
        if !decisions.isEmpty {
            body += "<h3 style=\"font-family:-apple-system,Helvetica,Arial,sans-serif;margin:16px 0 6px;\">\(escapeHTML(t("Decisões", "Decisions")))</h3><ul style=\"font-family:-apple-system,Helvetica,Arial,sans-serif;margin:0 0 8px;padding-left:20px;\">"
            for d in decisions {
                body += "<li style=\"margin:4px 0;\">\(escapeHTML(plain(d.text)))</li>"
            }
            body += "</ul>"
        }
        let tasks = store.resolvedTasks(in: doc)
        if !tasks.isEmpty {
            body += "<h3 style=\"font-family:-apple-system,Helvetica,Arial,sans-serif;margin:16px 0 6px;\">\(escapeHTML(t("Tarefas", "Tasks")))</h3><ul style=\"font-family:-apple-system,Helvetica,Arial,sans-serif;margin:0;padding-left:20px;list-style:none;\">"
            for item in tasks {
                let box = item.task.done ? "☑" : "☐"
                var meta: [String] = []
                if let owner = item.task.owner, !ViewerChecks.isOwnerless(owner) { meta.append("<strong>\(escapeHTML(owner))</strong>") }
                if let due = item.task.due, !due.isEmpty { meta.append(escapeHTML(due)) }
                let tail = meta.isEmpty ? "" : " <span style=\"color:#666;\">— \(meta.joined(separator: " · "))</span>"
                let text = escapeHTML(plain(item.task.text))
                let styledText = item.task.done ? "<s>\(text)</s>" : text
                body += "<li style=\"margin:5px 0;\">\(box) \(styledText)\(tail)</li>"
            }
            body += "</ul>"
        }
        return "<html><head><meta charset=\"utf-8\"></head><body>\(body)</body></html>"
    }

    // MARK: - PDF & Word (.docx) Export

    enum ExportFormat {
        case pdf
        case docx

        var fileExtension: String {
            switch self {
            case .pdf: return "pdf"
            case .docx: return "docx"
            }
        }

        var contentType: UTType {
            switch self {
            case .pdf: return .pdf
            case .docx: return UTType(filenameExtension: "docx") ?? .data
            }
        }
    }

    @MainActor
    static func presentExportPanel(format: ExportFormat, doc: MinutesDocument, store: ViewerStore) {
        let t = ViewerText.t
        let panel = NSSavePanel()
        panel.allowedContentTypes = [format.contentType]
        let baseName = doc.url.deletingPathExtension().lastPathComponent
        panel.nameFieldStringValue = "\(baseName).\(format.fileExtension)"
        panel.canCreateDirectories = true

        let checkbox = NSButton(checkboxWithTitle: t("Incluir transcrição completa", "Include full transcript"), target: nil, action: nil)
        checkbox.state = .off
        checkbox.sizeToFit()
        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: max(260, checkbox.frame.width + 24), height: 34))
        checkbox.frame.origin = NSPoint(x: 12, y: 8)
        accessory.addSubview(checkbox)
        panel.accessoryView = accessory

        guard panel.runModal() == .OK, let destination = panel.url else { return }
        let includeTranscript = checkbox.state == .on
        let attributed = buildAttributedDocument(doc: doc, store: store, includeTranscript: includeTranscript)
        do {
            switch format {
            case .pdf:
                try writePDF(attributed, to: destination)
            case .docx:
                try writeDOCX(attributed, to: destination)
            }
            NSWorkspace.shared.activateFileViewerSelecting([destination])
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = t("Não foi possível exportar", "Could not export")
            alert.informativeText = error.localizedDescription
            alert.runModal()
        }
    }

    /// Generates a clean styled attributed string used for both PDF and Word (.docx) export.
    @MainActor
    static func buildAttributedDocument(doc: MinutesDocument, store: ViewerStore, includeTranscript: Bool) -> NSAttributedString {
        let t = ViewerText.t
        let result = NSMutableAttributedString()

        let titleFont = NSFont.systemFont(ofSize: 18, weight: .bold)
        let headingFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let bodyFont = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        let boldFont = NSFont.systemFont(ofSize: 10.5, weight: .semibold)
        let metaFont = NSFont.systemFont(ofSize: 9.5, weight: .regular)
        let monoFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular)

        let textColor = NSColor.black
        let secondaryColor = NSColor(white: 0.35, alpha: 1)
        let accentColor = NSColor(srgbRed: 0x2F / 255.0, green: 0x6E / 255.0, blue: 0x63 / 255.0, alpha: 1)

        func paraStyle(spaceBefore: CGFloat = 0, spaceAfter: CGFloat = 4, indent: CGFloat = 0, lineSpacing: CGFloat = 2.5) -> NSMutableParagraphStyle {
            let p = NSMutableParagraphStyle()
            p.paragraphSpacingBefore = spaceBefore
            p.paragraphSpacing = spaceAfter
            p.firstLineHeadIndent = indent
            p.headIndent = indent
            p.lineSpacing = lineSpacing
            return p
        }

        func append(_ string: String, font: NSFont, color: NSColor = textColor, style: NSParagraphStyle? = nil) {
            var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            if let style { attrs[.paragraphStyle] = style }
            result.append(NSAttributedString(string: string, attributes: attrs))
        }

        var taskOrdinal = 0
        var transcriptOrdinal = 0
        for entry in doc.entries {
            if !includeTranscript && (entry.section == .transcript || entry.line == .divider) {
                break
            }
            switch entry.line {
            case let .title(text):
                append("\(text)\n", font: titleFont, style: paraStyle(spaceAfter: 8))
            case let .warning(text):
                append("\(plain(text))\n", font: metaFont, color: NSColor(red: 0.65, green: 0.35, blue: 0.0, alpha: 1), style: paraStyle(spaceAfter: 6))
            case let .heading(text):
                append("\(text)\n", font: headingFont, color: accentColor, style: paraStyle(spaceBefore: 12, spaceAfter: 4))
            case let .paragraph(text):
                append("\(plain(text))\n", font: bodyFont, style: paraStyle(spaceAfter: 6))
            case let .note(text):
                append("\(plain(text))\n", font: metaFont, color: secondaryColor, style: paraStyle(spaceAfter: 4))
            case let .bullet(text, time):
                let style = paraStyle(spaceAfter: 3, indent: 10)
                append("• \(plain(text))", font: bodyFont, style: style)
                if let time { append("  [\(time)]", font: monoFont, color: secondaryColor, style: style) }
                append("\n", font: bodyFont, style: style)
            case let .agenda(item):
                let style = paraStyle(spaceAfter: 4, indent: 10)
                append("• \(item.label): ", font: boldFont, color: accentColor, style: style)
                append(plain(item.text), font: bodyFont, style: style)
                if let note = item.note { append(" — \(plain(note))", font: bodyFont, color: secondaryColor, style: style) }
                if let time = item.time { append("  [\(time)]", font: monoFont, color: secondaryColor, style: style) }
                append("\n", font: bodyFont, style: style)
            case let .task(original):
                let task = store.resolvedTask(ordinal: taskOrdinal, original: original, in: doc)
                taskOrdinal += 1
                let style = paraStyle(spaceAfter: 4, indent: 10)
                let box = task.done ? "☑ " : "☐ "
                append(box, font: bodyFont, color: task.done ? secondaryColor : accentColor, style: style)
                append(plain(task.text), font: bodyFont, color: task.done ? secondaryColor : textColor, style: style)
                var details: [String] = []
                if let owner = task.owner, !owner.isEmpty { details.append("\(t("Responsável", "Owner")): \(owner)") }
                if let due = task.due, !due.isEmpty { details.append("\(t("Prazo", "Due")): \(due)") }
                if !details.isEmpty {
                    append(" — \(details.joined(separator: " · "))", font: metaFont, color: secondaryColor, style: style)
                }
                if let time = task.time { append("  [\(time)]", font: monoFont, color: secondaryColor, style: style) }
                append("\n", font: bodyFont, style: style)
            case .divider:
                append("\n", font: bodyFont, style: paraStyle(spaceAfter: 4))
            case let .transcript(time, speaker, text):
                let name = store.resolvedSpeaker(transcriptOrdinal: transcriptOrdinal, original: speaker, in: doc)
                transcriptOrdinal += 1
                let style = paraStyle(spaceAfter: 3)
                append("[\(time)] ", font: monoFont, color: secondaryColor, style: style)
                append("\(name): ", font: boldFont, color: MeetingLanguage.youLabels.contains(name) ? accentColor : textColor, style: style)
                append("\(plain(text))\n", font: bodyFont, style: style)
            }
        }
        return result
    }

    /// Writes a paginated A4 PDF using CoreText (no print panel, no external dependencies).
    static func writePDF(_ attributed: NSAttributedString, to url: URL) throws {
        var mediaBox = CGRect(x: 0, y: 0, width: 595.2, height: 841.8) // A4 in points
        let margin: CGFloat = 54
        let contentRect = mediaBox.insetBy(dx: margin, dy: margin)

        guard let consumer = CGDataConsumer(url: url as CFURL),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)
        else {
            throw NSError(domain: "ProsaExport", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not create PDF file."])
        }

        let framesetter = CTFramesetterCreateWithAttributedString(attributed as CFAttributedString)
        var currentIndex = 0
        let totalLength = attributed.length

        while currentIndex < totalLength {
            context.beginPDFPage(nil)
            let path = CGPath(rect: contentRect, transform: nil)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: currentIndex, length: 0), path, nil)
            CTFrameDraw(frame, context)
            let visible = CTFrameGetVisibleStringRange(frame)
            context.endPDFPage()
            if visible.length <= 0 { break }
            currentIndex += visible.length
        }
        context.closePDF()
    }

    /// Writes a Word (.docx) document using AppKit's native Office Open XML writer.
    static func writeDOCX(_ attributed: NSAttributedString, to url: URL) throws {
        let range = NSRange(location: 0, length: attributed.length)
        let data = try attributed.data(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.officeOpenXML])
        try data.write(to: url, options: .atomic)
    }

    // MARK: - Helpers

    private static func summaryParagraphs(in doc: MinutesDocument) -> [String] {
        doc.entries.compactMap { entry in
            guard entry.section == .summary, case let .paragraph(text) = entry.line,
                  !MinutesVocabulary.isPlaceholder(text) else { return nil }
            return text
        }
    }

    private static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
    }

    private static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
