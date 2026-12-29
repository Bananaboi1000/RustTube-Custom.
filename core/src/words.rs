//! Captions and chapters.

use crate::json::Json;
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Line {
    pub start: f64,
    pub end: f64,
    /// When the last word is over. The line often stays longer than that.
    pub spoken: f64,
    pub words: String,
}

/// Captions in YouTube's `json3` form, one after the other.
pub fn captions(reply: &Json) -> Vec<Line> {
    let mut lines: Vec<Line> = reply
        .list_at("events")
        .iter()
        .filter_map(|event| {
            let start = event.at("tStartMs")?.number()? / 1000.0;
            let length = event.at("dDurationMs")?.number()? / 1000.0;
            let words: String = event
                .list_at("segs")
                .iter()
                .filter_map(|s| s.text_at("utf8"))
                .collect();
            let words = words.trim().to_owned();
            // Only captions written by a computer say when each word begins.
            let last = event
                .list_at("segs")
                .iter()
                .filter_map(|s| Some((s.at("tOffsetMs")?.number()?, s.text_at("utf8")?)))
                .next_back();
            let spoken = last.map_or(start + length, |(offset, word)| {
                let takes = 0.25 + 0.06 * word.trim().chars().count() as f64;
                (start + offset / 1000.0 + takes).min(start + length)
            });
            (!words.is_empty() && length > 0.0).then_some(Line {
                start,
                end: start + length,
                spoken,
                words,
            })
        })
        .collect();
    // Captions written by a computer overlap: each stays until the next but one.
    for i in 1..lines.len() {
        let next = lines[i].start;
        lines[i - 1].end = lines[i - 1].end.min(next);
        lines[i - 1].spoken = lines[i - 1].spoken.min(next);
    }
    lines.retain(|l| l.end > l.start);
    lines
}

/// A stretch where nobody talks, in seconds.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Pause {
    pub start: f64,
    pub end: f64,
}

/// Shorter ones belong to normal talking, longer ones are there to be watched.
const SHORTEST: f64 = 1.1;
const LONGEST: f64 = 9.0;

/// The pauses between the lines, with a little air on both sides.
pub fn pauses(lines: &[Line]) -> Vec<Pause> {
    lines
        .windows(2)
        .filter(|pair| (SHORTEST..=LONGEST).contains(&(pair[1].start - pair[0].spoken)))
        .map(|pair| Pause {
            start: pair[0].spoken + 0.2,
            end: pair[1].start - 0.25,
        })
        .collect()
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Chapter {
    pub start: f64,
    pub title: String,
}

/// The chapters on a video's page. YouTube lists them more than once.
pub fn chapters(page: &Json) -> Vec<Chapter> {
    let mut chapters = Vec::new();
    collect(page.at("engagementPanels"), &mut chapters);
    chapters.sort_by(|a: &Chapter, b| a.start.total_cmp(&b.start));
    chapters.dedup_by(|a, b| a.start == b.start);
    // One chapter alone, or none at the start, is something else.
    if chapters.len() < 2 || chapters[0].start > 0.0 {
        chapters.clear();
    }
    chapters
}

fn collect(here: Option<&Json>, into: &mut Vec<Chapter>) {
    let Some(here) = here else { return };
    for item in here.list() {
        collect(Some(item), into);
    }
    for (key, value) in here.entries() {
        if key == "macroMarkersListItemRenderer" {
            let start = value.whole_at("onTap/watchEndpoint/startTimeSeconds");
            if let (Some(title), Some(start)) = (value.words_at("title"), start) {
                into.push(Chapter {
                    start: start as f64,
                    title,
                });
            }
        } else {
            collect(Some(value), into);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::json::read;

    #[test]
    fn captions_never_cover_each_other() {
        let reply = br#"{"events":[
            {"tStartMs":0,"dDurationMs":500},
            {"tStartMs":1000,"dDurationMs":5000,"segs":[{"utf8":"Hello "},{"utf8":"you"}]},
            {"tStartMs":3000,"dDurationMs":10,"segs":[{"utf8":"\n"}]},
            {"tStartMs":4000,"dDurationMs":2000,"segs":[{"utf8":"and you"}]}
        ]}"#;
        let lines = captions(&read(reply).unwrap());
        let told: Vec<_> = lines
            .iter()
            .map(|l| (l.start, l.end, l.words.as_str()))
            .collect();
        assert_eq!(told, [(1.0, 4.0, "Hello you"), (4.0, 6.0, "and you")]);
    }

    #[test]
    fn pauses_are_found_between_single_words() {
        // The first line stays until the second one, but its last word ends long before.
        let reply = br#"{"events":[
            {"tStartMs":1000,"dDurationMs":7000,"segs":[{"utf8":"We're"},{"utf8":" here","tOffsetMs":500}]},
            {"tStartMs":5000,"dDurationMs":2000,"segs":[{"utf8":"now"},{"utf8":" really","tOffsetMs":1400}]},
            {"tStartMs":7100,"dDurationMs":1000,"segs":[{"utf8":"[Music]"}]},
            {"tStartMs":40000,"dDurationMs":1000,"segs":[{"utf8":"later"}]}
        ]}"#;
        let lines = captions(&read(reply).unwrap());
        let pauses = pauses(&lines);
        assert_eq!(pauses.len(), 1, "{pauses:?}");
        assert!((pauses[0].start - 2.19).abs() < 0.01, "{pauses:?}");
        assert!((pauses[0].end - 4.75).abs() < 0.01, "{pauses:?}");
    }

    fn page(chapters: &[(&str, u64)]) -> String {
        let items: Vec<_> = chapters
            .iter()
            .map(|(title, start)| {
                format!(r#"{{"macroMarkersListItemRenderer":{{"title":{{"simpleText":"{title}"}},"onTap":{{"watchEndpoint":{{"startTimeSeconds":{start}}}}}}}}}"#)
            })
            .collect();
        let list = items.join(",");
        // The same list twice, as on the real page
        format!(r#"{{"engagementPanels":[{{"a":[{list}]}},{{"b":[{list}]}}]}}"#)
    }

    #[test]
    fn chapters_are_listed_once_and_in_order() {
        let reply = page(&[("Start", 0), ("End", 90), ("Middle", 30)]);
        let chapters = chapters(&read(reply.as_bytes()).unwrap());
        let titles: Vec<_> = chapters.iter().map(|c| c.title.as_str()).collect();
        assert_eq!(titles, ["Start", "Middle", "End"]);
    }

    #[test]
    fn a_single_marker_is_no_chapter() {
        for reply in [page(&[("Start", 0)]), page(&[("A", 5), ("B", 9)])] {
            assert!(chapters(&read(reply.as_bytes()).unwrap()).is_empty());
        }
    }
}
