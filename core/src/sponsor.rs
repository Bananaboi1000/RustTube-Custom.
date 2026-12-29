//! Parts of a video people want to jump over, found by the community of
//! SponsorBlock, and the number of dislikes, collected by Return YouTube
//! Dislike. Both are free for apps that earn nothing.

use crate::{feed::is_video_id, json::Json};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use sha2::{Digest, Sha256};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Category {
    Sponsor,
    Selfpromo,
    Interaction,
    Intro,
    Outro,
    Preview,
    Hook,
    MusicOfftopic,
    Filler,
}

impl Category {
    fn name(self) -> String {
        match serde_json::to_value(self) {
            Ok(Value::String(name)) => name,
            _ => String::new(),
        }
    }

    fn from_name(name: &str) -> Option<Self> {
        serde_json::from_value(Value::String(name.to_owned())).ok()
    }
}

/// Where to ask. Only the first four letters of a scrambled video id are sent.
/// The answer covers many videos, so nobody learns which one is being watched.
pub fn address(video: &str, categories: &[Category]) -> Option<String> {
    if !is_video_id(video) || categories.is_empty() {
        return None;
    }
    let hash = Sha256::digest(video.as_bytes());
    let names: Vec<String> = categories
        .iter()
        .map(|c| format!("%22{}%22", c.name()))
        .collect();
    Some(format!(
        "https://sponsor.ajay.app/api/skipSegments/{:02x}{:02x}?categories=%5B{}%5D",
        hash[0],
        hash[1],
        names.join(",")
    ))
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Part {
    pub start: f64,
    pub end: f64,
    pub category: Category,
}

/// The parts of this one video, in order. Parts that overlap become one, so the
/// player jumps once and not three times in a row. That only happens to parts that
/// are treated the same way: `auto` are the ones skipped without asking.
pub fn parts(reply: &Json, video: &str, auto: &[Category]) -> Vec<Part> {
    let mut parts: Vec<Part> = reply
        .list()
        .iter()
        .filter(|v| v.text_at("videoID") == Some(video))
        .flat_map(|v| v.list_at("segments"))
        .filter(|s| matches!(s.text_at("actionType"), None | Some("skip")))
        .filter_map(|s| {
            let start = s.at("segment/0")?.number()?;
            let end = s.at("segment/1")?.number()?;
            (start >= 0.0 && end > start).then_some(Part {
                start,
                end,
                category: Category::from_name(s.text_at("category")?)?,
            })
        })
        .collect();
    parts.sort_by(|a, b| a.start.total_cmp(&b.start));
    let mut joined: Vec<Part> = Vec::new();
    for part in parts {
        let is_auto = auto.contains(&part.category);
        let last = joined
            .iter_mut()
            .rev()
            .find(|p| auto.contains(&p.category) == is_auto);
        match last {
            // Less than a second between two parts is not worth watching.
            Some(last) if part.start <= last.end + 1.0 => last.end = last.end.max(part.end),
            _ => joined.push(part),
        }
    }
    joined
}

#[derive(Debug, PartialEq, Serialize)]
pub struct Votes {
    pub likes: String,
    pub dislikes: String,
}

pub fn votes(reply: &Json) -> Option<Votes> {
    Some(Votes {
        likes: short(reply.whole_at("likes")?),
        dislikes: short(reply.whole_at("dislikes")?),
    })
}

/// 1234 as "1.2K", the way YouTube writes numbers.
pub fn short(number: u64) -> String {
    let (size, letter) = match number {
        0..1_000 => return number.to_string(),
        1_000..1_000_000 => (1_000, "K"),
        1_000_000..1_000_000_000 => (1_000_000, "M"),
        _ => (1_000_000_000, "B"),
    };
    // Always rounded down: 999,999 is not a million yet.
    let tenths = number / (size / 10);
    if tenths >= 100 || tenths.is_multiple_of(10) {
        format!("{}{letter}", tenths / 10)
    } else {
        format!("{}.{}{letter}", tenths / 10, tenths % 10)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::json::read;

    const VIDEO: &str = "aaaaaaaaaaa";

    fn found(segments: &str) -> Vec<(f64, f64)> {
        let reply = format!(
            r#"[{{"videoID":"bbbbbbbbbbb","segments":[{{"segment":[0,99],"category":"sponsor"}}]}},{{"videoID":"{VIDEO}","segments":[{segments}]}}]"#
        );
        let parts = parts(
            &read(reply.as_bytes()).unwrap(),
            VIDEO,
            &[Category::Sponsor],
        );
        parts.iter().map(|p| (p.start, p.end)).collect()
    }

    #[test]
    fn nobody_learns_which_video_it_is() {
        let url = address(VIDEO, &[Category::Sponsor, Category::MusicOfftopic]).unwrap();
        assert!(!url.contains(VIDEO));
        let (start, end) = url.split_once('?').unwrap();
        assert_eq!(start.rsplit('/').next().unwrap().len(), 4);
        assert_eq!(end, "categories=%5B%22sponsor%22,%22music_offtopic%22%5D");
        assert_eq!(address("no id", &[Category::Sponsor]), None);
        assert_eq!(address(VIDEO, &[]), None);
    }

    #[test]
    fn only_this_video_counts_and_overlaps_become_one() {
        let list = r#"
            {"segment":[60,90],"category":"selfpromo","actionType":"skip"},
            {"segment":[10,20.5],"category":"sponsor"},
            {"segment":[21,30],"category":"sponsor"},
            {"segment":[15,18],"category":"sponsor"}"#;
        assert_eq!(found(list), [(10.0, 30.0), (60.0, 90.0)]);
    }

    #[test]
    fn a_part_to_ask_about_is_never_skipped_along() {
        let list = r#"
            {"segment":[10,30],"category":"selfpromo"},
            {"segment":[20,40],"category":"sponsor"},
            {"segment":[25,35],"category":"interaction"}"#;
        assert_eq!(found(list), [(10.0, 35.0), (20.0, 40.0)]);
    }

    #[test]
    fn strange_parts_are_left_out() {
        let list = r#"
            {"segment":[5,5],"category":"sponsor"},
            {"segment":[9,2],"category":"sponsor"},
            {"segment":[1],"category":"sponsor"},
            {"segment":[1,2],"category":"new_thing"},
            {"segment":[1,2],"category":"sponsor","actionType":"mute"}"#;
        assert!(found(list).is_empty());
    }

    #[test]
    fn votes_are_written_like_youtube_does() {
        let votes = votes(&read(br#"{"likes":1500,"dislikes":500}"#).unwrap()).unwrap();
        assert_eq!((&*votes.likes, &*votes.dislikes), ("1.5K", "500"));
        for (number, words) in [
            (999, "999"),
            (1_000, "1K"),
            (12_345, "12K"),
            (999_999, "999K"),
            (20_215_891, "20M"),
            (1_250_000_000, "1.2B"),
        ] {
            assert_eq!(short(number), words);
        }
    }
}
