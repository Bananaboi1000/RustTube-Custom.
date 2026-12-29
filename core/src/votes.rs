//! The number of dislikes, collected by Return YouTube Dislike. Free for apps that
//! earn nothing.

use crate::json::Json;
use serde::Serialize;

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
