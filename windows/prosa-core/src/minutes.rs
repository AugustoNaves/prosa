//! The structured minutes the AI returns, its instructions and its JSON Schema
//! (MinutesGenerator.swift). The text must stay identical to the Mac's.

use crate::strings::MinutesStrings;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct ActionItem {
    pub description: String,
    pub owner: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct SpeakerName {
    pub label: String,
    pub name: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Minutes {
    pub summary: String,
    pub topics: Vec<String>,
    pub decisions: Vec<String>,
    pub action_items: Vec<ActionItem>,
    #[serde(default)]
    pub speakers: Vec<SpeakerName>,
}

/// Instructions for the AI. The minutes are written in the meeting language.
pub fn system_prompt(strings: &MinutesStrings, glossary: &[String]) -> String {
    let you = strings.you;
    let meeting = strings.meeting;
    let tbd = strings.to_be_defined;
    let language = strings.language_name;
    format!(
        r#"You write concise, objective meeting minutes from an automatic transcript.

About the transcript:
- Each line has a timestamp and a speaker label. [{you}] is the person who recorded the meeting. [{meeting}] groups everyone else on the call (it may be several people). Other labels are single people told apart by their voice, numbered in order of appearance, or names already worked out. Telling voices apart is automatic and can be wrong for a few lines, or split one person into two numbers (then both get the same name).
- The transcript is automatic and may contain misrecognized words, names included. Interpret them from context, without inventing facts.

Who is who:
- Work out each speaker's name from the conversation: someone introduces themselves, is called by name and answers, or is addressed by name in a turn that replies to them ("Thanks, Ana" right after Ana's line).
- "{you}" is a label, not a name. In every text field, call the person who recorded by their name when you worked it out; otherwise write around it (for example "the team agreed") and never use "{you}" as if it were a name.

What to produce:
- summary: 2 to 5 sentences with the purpose of the meeting and the conclusion it reached.
- topics: the main subjects discussed, one per item, as short sentences.
- decisions: only what was actually decided or agreed. Empty list if nothing was decided.
- action_items: the actions agreed for after the meeting. In description, include the deadline when one was mentioned. In owner, use the person's name; for the person who recorded, their name if you worked it out, otherwise "{you}"; "{tbd}" when nobody was assigned. Empty list if there were no action items.
- speakers: one item for each speaker label in the transcript, with label exactly as written between the brackets (without them) and name: the person's first name as the conversation shows it (with the glossary spelling when it is there). Leave name empty when you are not sure, and for a label that clearly covers more than one person (two people talk to each other under it, or several voices take turns). A wrong name is worse than none.

Use only what is in the transcript. Write every text field in {language}, without Markdown formatting.
{}"#,
        glossary_instruction(glossary)
    )
}

/// Names and terms from the glossary, so the AI spells them right even when the transcript does not.
pub fn glossary_instruction(terms: &[String]) -> String {
    if terms.is_empty() {
        return String::new();
    }
    let list = terms.iter().take(300).cloned().collect::<Vec<_>>().join(", ");
    format!("\nNames and terms this person uses, spelled the way they must be written (the automatic transcript often misspells them; use these spellings when one of them is clearly meant): {list}.")
}

/// The user message: one context line, then the transcript.
pub fn user_text(context: &str, transcript: &str) -> String {
    format!("{context}\n\n<transcript>\n{transcript}\n</transcript>")
}

pub const TASK: &str = "Write the meeting minutes from the transcript sent on standard input.";

pub fn schema() -> Value {
    json!({
        "type": "object",
        "properties": {
            "summary": {"type": "string"},
            "topics": {"type": "array", "items": {"type": "string"}},
            "decisions": {"type": "array", "items": {"type": "string"}},
            "action_items": {
                "type": "array",
                "items": {
                    "type": "object",
                    "properties": {"description": {"type": "string"}, "owner": {"type": "string"}},
                    "required": ["description", "owner"],
                    "additionalProperties": false
                }
            },
            "speakers": {
                "type": "array",
                "items": {
                    "type": "object",
                    "properties": {"label": {"type": "string"}, "name": {"type": "string"}},
                    "required": ["label", "name"],
                    "additionalProperties": false
                }
            }
        },
        "required": ["summary", "topics", "decisions", "action_items", "speakers"],
        "additionalProperties": false
    })
}

/// The JSON object in a text answer (tolerates code fences and text around it).
pub fn parse_json_object(text: &str) -> Option<Value> {
    let mut cleaned = text.trim().to_string();
    if cleaned.starts_with("```") {
        cleaned = cleaned.lines().skip(1).collect::<Vec<_>>().join("\n");
        if let Some(fence) = cleaned.rfind("```") {
            cleaned.truncate(fence);
        }
    }
    if let (Some(first), Some(last)) = (cleaned.find('{'), cleaned.rfind('}')) {
        if first < last {
            cleaned = cleaned[first..=last].to_string();
        }
    }
    let value: Value = serde_json::from_str(&cleaned).ok()?;
    value.is_object().then_some(value)
}

pub fn decode(value: Value) -> Option<Minutes> {
    serde_json::from_value(value).ok()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::strings::for_code;

    #[test]
    fn prompt_uses_the_meeting_language() {
        let p = system_prompt(for_code("pt"), &["GitHub".into()]);
        assert!(p.contains("[Você] is the person who recorded"));
        assert!(p.contains("Write every text field in Portuguese (Brazil)"));
        assert!(p.ends_with("use these spellings when one of them is clearly meant): GitHub."));
    }

    #[test]
    fn parses_fenced_answers_and_missing_speakers() {
        let text = "Here:\n```json\n{\"summary\":\"S\",\"topics\":[],\"decisions\":[],\"action_items\":[{\"description\":\"D\",\"owner\":\"Ana\"}]}\n```";
        let m = decode(parse_json_object(text).unwrap()).unwrap();
        assert_eq!(m.action_items[0].owner, "Ana");
        assert!(m.speakers.is_empty());
    }
}
