//! "I have 20 minutes": picks videos that fill the time.

use serde::Deserialize;

#[derive(Debug, Clone, Deserialize)]
pub struct Wish {
    pub minutes: f64,
    /// How fast the videos are played.
    pub speed: f64,
    /// Counts up when someone wants another mix.
    pub turn: u64,
    /// The most interesting first.
    pub items: Vec<Candidate>,
}

#[derive(Debug, Clone, Deserialize)]
pub struct Candidate {
    pub id: String,
    pub seconds: f64,
}

/// Seconds that count as one step. Finer steps would only take longer.
const STEP: f64 = 5.0;
const MOST: usize = 90;

/// The ids of the videos, in the order to watch them. Together they never take longer
/// than the wish.
pub fn plan(wish: &Wish) -> Vec<String> {
    let room = (wish.minutes * 60.0 * wish.speed.clamp(0.25, 4.0) / STEP).max(0.0) as usize;
    let mut items: Vec<_> = wish
        .items
        .iter()
        .filter(|i| i.seconds >= 45.0 && i.seconds <= wish.minutes * 60.0 * wish.speed)
        .take(MOST)
        .collect();
    if wish.turn > 0 {
        shuffle(&mut items, wish.turn);
    }
    // Filling the time counts most, and a minute of something further down counts less.
    let mut best = vec![0u64; room + 1];
    let mut takes = vec![false; items.len() * (room + 1)];
    let long = |i: &Candidate| (i.seconds / STEP).ceil() as usize;
    for (rank, item) in items.iter().enumerate() {
        let size = long(item);
        let worth = size as u64 * (1000 - rank as u64 * 8);
        for used in (size..=room).rev() {
            let with = best[used - size] + worth;
            if with > best[used] {
                best[used] = with;
                takes[rank * (room + 1) + used] = true;
            }
        }
    }
    let mut left = room;
    let mut chosen = Vec::new();
    for rank in (0..items.len()).rev() {
        if takes[rank * (room + 1) + left] {
            chosen.push(items[rank].id.clone());
            left -= long(items[rank]);
        }
    }
    chosen.reverse();
    chosen
}

/// The same turn always gives the same order. Neighbours change places rather than
/// everything, so that good ones stay near the top.
fn shuffle(items: &mut Vec<&Candidate>, turn: u64) {
    let mut state = turn.wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1;
    let mut keyed: Vec<_> = items
        .drain(..)
        .enumerate()
        .map(|(rank, item)| {
            state ^= state << 13;
            state ^= state >> 7;
            state ^= state << 17;
            (rank as u64 + state % 40, item)
        })
        .collect();
    keyed.sort_by_key(|(key, _)| *key);
    items.extend(keyed.into_iter().map(|(_, item)| item));
}

#[cfg(test)]
mod tests {
    use super::*;

    fn wish(minutes: f64, speed: f64, turn: u64, lengths: &[f64]) -> Wish {
        let items = lengths
            .iter()
            .enumerate()
            .map(|(n, seconds)| Candidate {
                id: n.to_string(),
                seconds: *seconds,
            })
            .collect();
        Wish {
            minutes,
            speed,
            turn,
            items,
        }
    }

    fn total(wish: &Wish) -> f64 {
        let chosen = plan(wish);
        wish.items
            .iter()
            .filter(|i| chosen.contains(&i.id))
            .map(|i| i.seconds)
            .sum()
    }

    const USUAL: [f64; 14] = [
        754.0, 1310.0, 421.0, 95.0, 2400.0, 612.0, 333.0, 187.0, 905.0, 1120.0, 240.0, 71.0,
        3601.0, 530.0,
    ];

    #[test]
    fn fills_the_time_and_never_takes_longer() {
        for minutes in [10.0, 15.0, 20.0, 30.0, 45.0, 60.0, 90.0] {
            for turn in 0..6 {
                let wish = wish(minutes, 1.0, turn, &USUAL);
                let (total, room) = (total(&wish), minutes * 60.0);
                assert!(total <= room, "{minutes} min, turn {turn}: {total}");
                assert!(total > room * 0.9, "{minutes} min, turn {turn}: {total}");
            }
        }
    }

    #[test]
    fn faster_playing_leaves_room_for_more() {
        let wish = wish(20.0, 1.5, 0, &USUAL);
        let total = total(&wish);
        assert!(total > 1200.0 && total <= 1800.0, "{total}");
    }

    #[test]
    fn prefers_what_is_at_the_top() {
        let same = wish(10.0, 1.0, 0, &[300.0; 20]);
        assert_eq!(plan(&same), ["0", "1"]);
    }

    #[test]
    fn another_turn_gives_another_mix() {
        let mixes: std::collections::HashSet<_> = (0..5)
            .map(|turn| plan(&wish(20.0, 1.0, turn, &[240.0; 40])))
            .collect();
        assert!(mixes.len() >= 4, "{mixes:?}");
    }

    #[test]
    fn nothing_fits_or_nothing_is_there() {
        assert!(plan(&wish(10.0, 1.0, 0, &[])).is_empty());
        assert!(plan(&wish(10.0, 1.0, 3, &[700.0, 20.0])).is_empty());
        assert!(plan(&wish(0.0, 1.0, 0, &USUAL)).is_empty());
    }
}
