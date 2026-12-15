import Foundation

// Local search over every minutes file ("Ask the minutes"): simple word scoring (BM25 over short
// passages), accent- and case-insensitive, that prefers the minutes themselves to the transcript.
// Foundation only, so it can be checked on its own.

/// A piece of one minutes file that can answer a question.
struct MinutesPassage: Identifiable, Hashable, Sendable {
    let id: Int
    let documentURL: URL
    let documentDate: Date
    let section: MinutesSection
    /// Index of the line in the document's entries.
    let entry: Int
    let time: String?
    let speaker: String?
    /// What is shown.
    let text: String
}

struct ScoredPassage: Identifiable, Hashable, Sendable {
    let passage: MinutesPassage
    let score: Double
    var id: Int { passage.id }
}

final class MinutesSearchIndex: @unchecked Sendable {
    private struct Indexed {
        let passage: MinutesPassage
        /// Stem → how many times it appears.
        let stems: [String: Int]
        let words: Set<String>
        let folded: String
        let length: Int
    }

    private let items: [Indexed]
    private let documentFrequency: [String: Int]
    private let averageLength: Double
    private let documents: [URL: MinutesDocument]
    /// Which documents (and versions) this index was built from.
    let signature: [MinutesDocument]

    init(documents: [MinutesDocument]) {
        signature = documents
        var docs: [URL: MinutesDocument] = [:]
        var items: [Indexed] = []
        var df: [String: Int] = [:]
        var nextID = 0
        for doc in documents {
            docs[doc.url] = doc
            for (index, entry) in doc.entries.enumerated() {
                guard let (text, time, speaker) = Self.passageText(entry) else { continue }
                let words = Self.words(in: text)
                guard !words.isEmpty else { continue }
                var stems: [String: Int] = [:]
                for word in words { stems[Self.stem(word), default: 0] += 1 }
                for stem in stems.keys { df[stem, default: 0] += 1 }
                let passage = MinutesPassage(id: nextID, documentURL: doc.url, documentDate: doc.date, section: entry.section,
                                             entry: index, time: time, speaker: speaker, text: text)
                nextID += 1
                items.append(Indexed(passage: passage, stems: stems, words: Set(words),
                                     folded: viewerFold(text), length: words.count))
            }
        }
        self.items = items
        self.documents = docs
        documentFrequency = df
        averageLength = items.isEmpty ? 1 : Double(items.reduce(0) { $0 + $1.length }) / Double(items.count)
    }

    var passageCount: Int { items.count }

    /// What a line contributes to the search, if anything.
    private static func passageText(_ entry: MinutesEntry) -> (String, String?, String?)? {
        switch entry.line {
        case let .paragraph(text) where entry.section != .transcript:
            return (plain(text), nil, nil)
        case let .bullet(text, time) where !MinutesVocabulary.isPlaceholder(text):
            return (plain(text), time, nil)
        case let .task(task) where !MinutesVocabulary.isPlaceholder(task.text):
            var text = plain(task.text)
            if let owner = task.owner { text += " — \(owner)" }
            if let due = task.due { text += " — \(due)" }
            return (text, task.time, nil)
        case let .agenda(item):
            var text = "\(item.label): \(plain(item.text))"
            if let note = item.note { text += " — \(plain(note))" }
            return (text, item.time, nil)
        case let .transcript(time, speaker, text):
            return (text, time, speaker)
        default:
            return nil
        }
    }

    static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
    }

    // MARK: Words

    private static let stopWords = Set<String>([
        // Portuguese
        "a", "o", "as", "os", "um", "uma", "uns", "umas", "de", "da", "do", "das", "dos", "e", "em", "no", "na", "nos",
        "nas", "ao", "aos", "para", "pra", "por", "pelo", "pela", "com", "sem", "que", "se", "como", "mais", "mas",
        "foi", "ser", "sao", "era", "sobre", "qual", "quais", "quem", "quando", "onde", "porque", "isso", "isto",
        "este", "esta", "esse", "essa", "aquele", "aquela", "ele", "ela", "eles", "elas", "nos", "eu", "voce", "voces",
        "me", "meu", "minha", "seu", "sua", "ja", "ou", "tem", "ter", "teve", "vai", "vamos", "ficou", "fica",
        "ata", "atas", "reuniao", "reunioes", "algum", "alguma", "alguem", "ha", "entre", "ate", "depois", "antes",
        "falou", "falamos", "disse", "dissemos", "sim", "nao", "la", "aqui", "tambem", "so", "muito", "the",
        // English
        "an", "of", "and", "to", "in", "on", "for", "at", "by", "with", "about", "what", "which", "who", "whom",
        "when", "where", "why", "how", "is", "are", "was", "were", "be", "been", "did", "do", "does", "done",
        "we", "our", "they", "their", "it", "its", "this", "that", "these", "those", "there", "any", "anything",
        "meeting", "meetings", "minutes", "said", "say", "talk", "talked", "has", "have", "had", "from", "or", "not",
    ])

    /// Folded words of two letters or more (numbers too), without the most common ones.
    static func words(in text: String) -> [String] {
        viewerFold(text)
            .split { !($0.isLetter || $0.isNumber) }
            .map(String.init)
            .filter { ($0.count >= 2 || $0.first?.isNumber == true) && !stopWords.contains($0) }
    }

    /// A rough stem that lets "decisão", "decisões" and "decidimos" meet: the first five letters.
    static func stem(_ word: String) -> String {
        word.count > 5 ? String(word.prefix(5)) : word
    }

    private static func weight(_ section: MinutesSection) -> Double {
        switch section {
        case .decisions: return 1.8
        case .tasks: return 1.7
        case .agenda: return 1.6
        case .summary: return 1.6
        case .topics: return 1.4
        case .header, .other: return 1.2
        case .transcript: return 1.0
        }
    }

    // MARK: Search

    /// The best passages for a question, best first, at most `perDocument` from the same meeting.
    func search(_ question: String, limit: Int = 8, perDocument: Int = 4) -> [ScoredPassage] {
        let queryWords = Array(Set(Self.words(in: question)))
        guard !queryWords.isEmpty, !items.isEmpty else { return [] }
        let queryStems = Array(Set(queryWords.map(Self.stem)))
        let n = Double(items.count)
        let idf: [String: Double] = Dictionary(uniqueKeysWithValues: queryStems.map { stem in
            let df = Double(documentFrequency[stem] ?? 0)
            return (stem, log(1 + (n - df + 0.5) / (df + 0.5)))
        })
        let phrase = viewerFold(question).trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let k1 = 1.2, b = 0.75

        var scored: [ScoredPassage] = []
        for item in items {
            var score = 0.0
            var matched = 0
            for stem in queryStems {
                guard let tf = item.stems[stem] else { continue }
                matched += 1
                let f = Double(tf)
                let norm = f * (k1 + 1) / (f + k1 * (1 - b + b * Double(item.length) / averageLength))
                score += (idf[stem] ?? 0) * norm
            }
            guard matched > 0 else { continue }
            // Exact words count a little more than words that only share the stem.
            let exact = queryWords.filter { item.words.contains($0) }.count
            score += 0.25 * Double(exact)
            // Passages that cover more of the question come first.
            let coverage = Double(matched) / Double(queryStems.count)
            score *= 0.4 + 0.6 * coverage * coverage
            if phrase.count >= 8, queryWords.count >= 2, item.folded.contains(phrase) { score *= 1.5 }
            // Very short transcript lines ("sim, isso") say little on their own.
            if item.passage.section == .transcript, item.length < 4 { score *= 0.6 }
            score *= Self.weight(item.passage.section)
            scored.append(ScoredPassage(passage: item.passage, score: score))
        }
        scored.sort { $0.score != $1.score ? $0.score > $1.score : $0.passage.documentDate > $1.passage.documentDate }

        var perDoc: [URL: Int] = [:]
        var result: [ScoredPassage] = []
        for candidate in scored {
            let url = candidate.passage.documentURL
            guard perDoc[url, default: 0] < perDocument else { continue }
            // Skip a transcript line right next to one already chosen (same moment of the meeting).
            if candidate.passage.section == .transcript, result.contains(where: {
                $0.passage.documentURL == url && $0.passage.section == .transcript && abs($0.passage.entry - candidate.passage.entry) <= 1
            }) { continue }
            perDoc[url, default: 0] += 1
            result.append(candidate)
            if result.count >= limit { break }
        }
        return result
    }

    // MARK: Context for the AI

    /// The passages as numbered text for the AI, within `budget` characters. Transcript lines come with
    /// the line before and after them. Returns the text and the passages it numbers ([#1] is the first).
    func context(for results: [ScoredPassage], budget: Int = 12_000, dateText: (Date) -> String,
                 sectionName: (MinutesSection) -> String) -> (text: String, passages: [MinutesPassage]) {
        var text = ""
        var used: [MinutesPassage] = []
        for result in results {
            let p = result.passage
            var body = p.text
            if p.section == .transcript, let doc = documents[p.documentURL] {
                body = transcriptWindow(doc, around: p.entry)
            }
            var header = "[#\(used.count + 1)] \(dateText(p.documentDate)) · \(sectionName(p.section))"
            if let time = p.time { header += " · \(time)" }
            let block = "\(header)\n\(body)\n\n"
            if text.count + block.count > budget {
                if used.isEmpty { text = String(block.prefix(budget)); used.append(p) }
                break
            }
            text += block
            used.append(p)
        }
        return (text.trimmingCharacters(in: .whitespacesAndNewlines), used)
    }

    private func transcriptWindow(_ doc: MinutesDocument, around entry: Int) -> String {
        var lines: [String] = []
        for i in max(0, entry - 1)...min(doc.entries.count - 1, entry + 1) {
            if case let .transcript(time, speaker, text) = doc.entries[i].line {
                lines.append("[\(time)] \(speaker): \(text)")
            }
        }
        return lines.joined(separator: "\n")
    }
}
