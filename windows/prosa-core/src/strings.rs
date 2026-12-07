//! Fixed text of the minutes file in the six built-in languages (MeetingLanguage.swift).
//! The headings must stay identical to the Mac's: a `.md` written here is regenerated there.

#[derive(Debug, Clone)]
pub struct MinutesStrings {
    pub code: &'static str,
    pub title: &'static str,
    pub summary: &'static str,
    pub topics: &'static str,
    pub decisions: &'static str,
    pub next_steps: &'static str,
    pub owner: &'static str,
    pub transcript: &'static str,
    pub you: &'static str,
    pub meeting: &'static str,
    /// "Pessoa %d": one person in the meeting track, told apart by voice.
    pub person: &'static str,
    pub no_topics: &'static str,
    pub no_decisions: &'static str,
    pub no_action_items: &'static str,
    pub not_generated: &'static str,
    pub to_be_defined: &'static str,
    /// `%@` is replaced by the reason.
    pub failure: &'static str,
    pub empty_transcript: &'static str,
    pub warning: &'static str,
    /// English name of the language, for the AI prompt.
    pub language_name: &'static str,
}

impl MinutesStrings {
    pub fn failure_text(&self, reason: &str) -> String {
        self.failure.replace("%@", reason)
    }
}

pub const ENGLISH: MinutesStrings = MinutesStrings {
    code: "en",
    title: "Meeting Minutes",
    summary: "Executive Summary",
    topics: "Key Topics Discussed",
    decisions: "Decisions Made",
    next_steps: "Next Steps / Action Items",
    owner: "Owner",
    transcript: "Full Transcript",
    you: "You",
    meeting: "Meeting",
    person: "Person %d",
    no_topics: "No topics identified.",
    no_decisions: "No decisions recorded.",
    no_action_items: "No action items agreed.",
    not_generated: "(not generated)",
    to_be_defined: "TBD",
    failure: "The minutes were not generated (%@). The full transcript is below.",
    empty_transcript: "No speech was recognized in the recording.",
    warning: "Warning",
    language_name: "English",
};

pub const TABLES: [MinutesStrings; 6] = [
    ENGLISH,
    MinutesStrings {
        code: "pt",
        title: "Ata da Reunião",
        summary: "Resumo Executivo",
        topics: "Principais Tópicos Discutidos",
        decisions: "Decisões Tomadas",
        next_steps: "Próximos Passos / Tarefas",
        owner: "Responsável",
        transcript: "Transcrição Completa",
        you: "Você",
        meeting: "Reunião",
        person: "Pessoa %d",
        no_topics: "Nenhum tópico identificado.",
        no_decisions: "Nenhuma decisão registrada.",
        no_action_items: "Nenhuma tarefa combinada.",
        not_generated: "(não gerado)",
        to_be_defined: "A definir",
        failure: "A ata não foi gerada (%@). A transcrição completa está abaixo.",
        empty_transcript: "Nenhuma fala foi reconhecida na gravação.",
        warning: "Aviso",
        language_name: "Portuguese (Brazil)",
    },
    MinutesStrings {
        code: "es",
        title: "Acta de la Reunión",
        summary: "Resumen Ejecutivo",
        topics: "Principales Temas Tratados",
        decisions: "Decisiones Tomadas",
        next_steps: "Próximos Pasos / Tareas",
        owner: "Responsable",
        transcript: "Transcripción Completa",
        you: "Tú",
        meeting: "Reunión",
        person: "Persona %d",
        no_topics: "No se identificaron temas.",
        no_decisions: "No se registraron decisiones.",
        no_action_items: "No se acordaron tareas.",
        not_generated: "(no generado)",
        to_be_defined: "Por definir",
        failure: "El acta no se generó (%@). La transcripción completa está abajo.",
        empty_transcript: "No se reconoció ninguna voz en la grabación.",
        warning: "Aviso",
        language_name: "Spanish",
    },
    MinutesStrings {
        code: "fr",
        title: "Compte rendu de réunion",
        summary: "Résumé",
        topics: "Principaux sujets abordés",
        decisions: "Décisions prises",
        next_steps: "Prochaines étapes / Actions",
        owner: "Responsable",
        transcript: "Transcription complète",
        you: "Vous",
        meeting: "Réunion",
        person: "Personne %d",
        no_topics: "Aucun sujet identifié.",
        no_decisions: "Aucune décision enregistrée.",
        no_action_items: "Aucune action convenue.",
        not_generated: "(non généré)",
        to_be_defined: "À définir",
        failure: "Le compte rendu n'a pas été généré (%@). La transcription complète figure ci-dessous.",
        empty_transcript: "Aucune parole n'a été reconnue dans l'enregistrement.",
        warning: "Avertissement",
        language_name: "French",
    },
    MinutesStrings {
        code: "de",
        title: "Besprechungsprotokoll",
        summary: "Zusammenfassung",
        topics: "Wichtigste Themen",
        decisions: "Getroffene Entscheidungen",
        next_steps: "Nächste Schritte / Aufgaben",
        owner: "Verantwortlich",
        transcript: "Vollständiges Transkript",
        you: "Sie",
        meeting: "Besprechung",
        person: "Person %d",
        no_topics: "Keine Themen erkannt.",
        no_decisions: "Keine Entscheidungen festgehalten.",
        no_action_items: "Keine Aufgaben vereinbart.",
        not_generated: "(nicht erstellt)",
        to_be_defined: "Offen",
        failure: "Das Protokoll wurde nicht erstellt (%@). Das vollständige Transkript steht unten.",
        empty_transcript: "In der Aufnahme wurde keine Sprache erkannt.",
        warning: "Hinweis",
        language_name: "German",
    },
    MinutesStrings {
        code: "it",
        title: "Verbale della riunione",
        summary: "Sintesi",
        topics: "Principali argomenti discussi",
        decisions: "Decisioni prese",
        next_steps: "Prossimi passi / Attività",
        owner: "Responsabile",
        transcript: "Trascrizione completa",
        you: "Tu",
        meeting: "Riunione",
        person: "Persona %d",
        no_topics: "Nessun argomento individuato.",
        no_decisions: "Nessuna decisione registrata.",
        no_action_items: "Nessuna attività concordata.",
        not_generated: "(non generato)",
        to_be_defined: "Da definire",
        failure: "Il verbale non è stato generato (%@). La trascrizione completa è qui sotto.",
        empty_transcript: "Nessun parlato riconosciuto nella registrazione.",
        warning: "Avviso",
        language_name: "Italian",
    },
];

/// The table for a language code ("pt", "pt-BR", "en_US"…); English when there is none.
pub fn for_code(code: &str) -> &'static MinutesStrings {
    let base = code.split(['-', '_']).next().unwrap_or("en").to_lowercase();
    TABLES.iter().find(|t| t.code == base).unwrap_or(&TABLES[0])
}

/// Every built-in "[You]" label, so a name never replaces it.
pub fn you_labels() -> Vec<&'static str> {
    TABLES.iter().map(|t| t.you).collect()
}

/// A local date and time, as the title of the minutes shows it.
#[derive(Debug, Clone, Copy)]
pub struct LocalDateTime {
    pub year: i32,
    pub month: u32,
    pub day: u32,
    pub hour: u32,
    pub minute: u32,
}

const MONTHS: [(&str, [&str; 12]); 6] = [
    (
        "en",
        [
            "January",
            "February",
            "March",
            "April",
            "May",
            "June",
            "July",
            "August",
            "September",
            "October",
            "November",
            "December",
        ],
    ),
    (
        "pt",
        [
            "janeiro",
            "fevereiro",
            "março",
            "abril",
            "maio",
            "junho",
            "julho",
            "agosto",
            "setembro",
            "outubro",
            "novembro",
            "dezembro",
        ],
    ),
    (
        "es",
        [
            "enero",
            "febrero",
            "marzo",
            "abril",
            "mayo",
            "junio",
            "julio",
            "agosto",
            "septiembre",
            "octubre",
            "noviembre",
            "diciembre",
        ],
    ),
    (
        "fr",
        [
            "janvier",
            "février",
            "mars",
            "avril",
            "mai",
            "juin",
            "juillet",
            "août",
            "septembre",
            "octobre",
            "novembre",
            "décembre",
        ],
    ),
    (
        "de",
        [
            "Januar",
            "Februar",
            "März",
            "April",
            "Mai",
            "Juni",
            "Juli",
            "August",
            "September",
            "Oktober",
            "November",
            "Dezember",
        ],
    ),
    (
        "it",
        [
            "gennaio",
            "febbraio",
            "marzo",
            "aprile",
            "maggio",
            "giugno",
            "luglio",
            "agosto",
            "settembre",
            "ottobre",
            "novembre",
            "dicembre",
        ],
    ),
];

/// Long date and short time in the meeting language, close to what the Mac's DateFormatter
/// writes ("November 23, 2026 at 5:58 PM", "23 de novembro de 2026 às 17:58").
pub fn title_date(dt: LocalDateTime, code: &str) -> String {
    let lang = for_code(code).code;
    let months = MONTHS.iter().find(|m| m.0 == lang).map(|m| m.1).unwrap_or(MONTHS[0].1);
    let month = months[(dt.month.clamp(1, 12) - 1) as usize];
    let (d, y, h, m) = (dt.day, dt.year, dt.hour, dt.minute);
    match lang {
        "pt" => format!("{d} de {month} de {y} às {h:02}:{m:02}"),
        "es" => format!("{d} de {month} de {y}, {h}:{m:02}"),
        "fr" => format!("{d} {month} {y} à {h:02}:{m:02}"),
        "de" => format!("{d}. {month} {y} um {h:02}:{m:02}"),
        "it" => format!("{d} {month} {y} alle ore {h:02}:{m:02}"),
        _ => {
            let (h12, ampm) = match h {
                0 => (12, "AM"),
                1..=11 => (h, "AM"),
                12 => (12, "PM"),
                _ => (h - 12, "PM"),
            };
            format!("{month} {d}, {y} at {h12}:{m:02} {ampm}")
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dates_like_the_mac() {
        let dt = LocalDateTime {
            year: 2026,
            month: 11,
            day: 23,
            hour: 17,
            minute: 58,
        };
        assert_eq!(title_date(dt, "en"), "November 23, 2026 at 5:58 PM");
        assert_eq!(title_date(dt, "pt-BR"), "23 de novembro de 2026 às 17:58");
    }

    #[test]
    fn unknown_language_is_english() {
        assert_eq!(for_code("ja").title, "Meeting Minutes");
        assert_eq!(for_code("pt_BR").you, "Você");
    }
}
