//! The minutes file (MarkdownWriter in Processing.swift). Same headings and layout as the Mac,
//! so a `.md` written on Windows opens and regenerates on the Mac, and the other way around.

use crate::minutes::{Minutes, SpeakerName};
use crate::strings::{title_date, you_labels, LocalDateTime, MinutesStrings};
use crate::text::one_line;

pub fn title(dt: LocalDateTime, strings: &MinutesStrings) -> String {
    format!("# {} - {}", strings.title, title_date(dt, strings.code))
}

/// "2026-11-23_17-58_Meeting" (the file name without the counter and the extension).
pub fn file_base(dt: LocalDateTime) -> String {
    format!(
        "{:04}-{:02}-{:02}_{:02}-{:02}_Meeting",
        dt.year, dt.month, dt.day, dt.hour, dt.minute
    )
}

pub fn render(
    title: &str,
    strings: &MinutesStrings,
    minutes: Option<&Minutes>,
    failure: Option<&str>,
    transcript: &str,
    warnings: &[String],
) -> String {
    let mut md = format!("{title}\n\n");
    for warning in warnings {
        md += &format!("> **{}:** {}\n\n", strings.warning, one_line(warning));
    }

    md += &format!("## {}\n", strings.summary);
    match minutes {
        Some(m) => md += &format!("{}\n\n", m.summary.trim()),
        None => {
            let reason = failure.map(one_line).unwrap_or_else(|| "unknown reason".into());
            md += &format!("_{}_\n\n", strings.failure_text(&reason));
        }
    }

    md += &format!("## {}\n", strings.topics);
    md += &list(minutes.map(|m| &m.topics[..]), strings.no_topics, strings);
    md += &format!("## {}\n", strings.decisions);
    md += &list(minutes.map(|m| &m.decisions[..]), strings.no_decisions, strings);

    md += &format!("## {}\n", strings.next_steps);
    match minutes {
        Some(m) => {
            let items: Vec<_> = m.action_items.iter().filter(|i| !i.description.trim().is_empty()).collect();
            if items.is_empty() {
                md += &format!("- {}\n\n", strings.no_action_items);
            } else {
                for item in items {
                    let owner = one_line(&item.owner);
                    let owner = if owner.is_empty() {
                        strings.to_be_defined.to_string()
                    } else {
                        owner
                    };
                    md += &format!("- [ ] {} — **{}:** {}\n", one_line(&item.description), strings.owner, owner);
                }
                md += "\n";
            }
        }
        None => md += &format!("- _{}_\n\n", strings.not_generated),
    }

    md += &format!("---\n\n## {}\n", strings.transcript);
    let body = transcript.trim();
    if body.is_empty() {
        md += &format!("_{}_\n", strings.empty_transcript);
    } else {
        md += &format!("{body}\n");
    }
    md
}

fn list(items: Option<&[String]>, empty: &str, strings: &MinutesStrings) -> String {
    let Some(items) = items else {
        return format!("- _{}_\n\n", strings.not_generated);
    };
    let clean: Vec<String> = items.iter().map(|s| one_line(s)).filter(|s| !s.is_empty()).collect();
    if clean.is_empty() {
        return format!("- {empty}\n\n");
    }
    clean.iter().map(|s| format!("- {s}\n")).collect::<String>() + "\n"
}

/// Puts the names the AI worked out from the conversation in place of the speaker labels
/// ("[Reunião]" becomes "[Ana]"). "[You]" stays, so your lines stand out.
pub fn naming_speakers(transcript: &str, speakers: &[SpeakerName]) -> String {
    let you = you_labels();
    let mut text = transcript.to_string();
    for speaker in speakers {
        let label = speaker
            .label
            .trim_matches(|c: char| c == '[' || c == ']' || c.is_whitespace());
        let name = one_line(&speaker.name);
        // "Ana e Bruno" or "Ana, Bruno" is a group, not a speaker.
        let is_group =
            name.contains([',', '/', '&']) || [" e ", " and ", " y ", " et ", " und "].iter().any(|s| name.contains(s));
        if label.is_empty()
            || name.is_empty()
            || name == label
            || name.chars().count() > 40
            || you.contains(&label)
            || you.contains(&name.as_str())
            || is_group
        {
            continue;
        }
        text = text.replace(&format!("] [{label}]:**"), &format!("] [{name}]:**"));
    }
    text
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::minutes::ActionItem;
    use crate::strings::{for_code, ENGLISH};

    const DT: LocalDateTime = LocalDateTime {
        year: 2026,
        month: 11,
        day: 23,
        hour: 17,
        minute: 58,
    };

    #[test]
    fn same_layout_as_the_mac_example() {
        let minutes = Minutes {
            summary: "The team met.".into(),
            topics: vec!["Timeline.".into()],
            decisions: vec![],
            action_items: vec![ActionItem {
                description: "Send the figures by Thursday.".into(),
                owner: "Ana".into(),
            }],
            speakers: vec![],
        };
        let transcript = "**[00:00:00] [Meeting]:** Good morning.\n\n**[00:00:05] [You]:** Morning.";
        let md = render(&title(DT, &ENGLISH), &ENGLISH, Some(&minutes), None, transcript, &[]);
        let expected = "# Meeting Minutes - November 23, 2026 at 5:58 PM\n\n## Executive Summary\nThe team met.\n\n## Key Topics Discussed\n- Timeline.\n\n## Decisions Made\n- No decisions recorded.\n\n## Next Steps / Action Items\n- [ ] Send the figures by Thursday. — **Owner:** Ana\n\n---\n\n## Full Transcript\n**[00:00:00] [Meeting]:** Good morning.\n\n**[00:00:05] [You]:** Morning.\n";
        assert_eq!(md, expected);
    }

    #[test]
    fn without_ai() {
        let s = for_code("pt");
        let md = render(&title(DT, s), s, None, Some("sem IA"), "", &["Pouca fala.".into()]);
        assert!(md.starts_with("# Ata da Reunião - 23 de novembro de 2026 às 17:58\n\n> **Aviso:** Pouca fala.\n\n## Resumo Executivo\n_A ata não foi gerada (sem IA)."));
        assert!(md.contains("## Principais Tópicos Discutidos\n- _(não gerado)_\n\n"));
        assert!(md.ends_with("## Transcrição Completa\n_Nenhuma fala foi reconhecida na gravação._\n"));
    }

    #[test]
    fn names_speakers_but_never_you_or_groups() {
        let t = "**[00:00:00] [Reunião]:** Oi.\n\n**[00:00:02] [Você]:** Oi.";
        let named = naming_speakers(
            t,
            &[
                SpeakerName {
                    label: "Reunião".into(),
                    name: "Ana".into(),
                },
                SpeakerName {
                    label: "Você".into(),
                    name: "Bruno".into(),
                },
            ],
        );
        assert_eq!(named, "**[00:00:00] [Ana]:** Oi.\n\n**[00:00:02] [Você]:** Oi.");
        let group = naming_speakers(
            t,
            &[SpeakerName {
                label: "Reunião".into(),
                name: "Ana e Bruno".into(),
            }],
        );
        assert_eq!(group, t);
    }

    #[test]
    fn file_name() {
        assert_eq!(file_base(DT), "2026-11-23_17-58_Meeting");
    }
}
