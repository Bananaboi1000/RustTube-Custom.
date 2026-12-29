//! How long the core needs for a saved reply:
//! `cargo run --release --example speed -- search.json`

use rusttube_core::{feed, json};
use std::{env, fs, hint::black_box, time::Instant};

fn main() {
    for path in env::args().skip(1) {
        let reply = fs::read(&path).expect("a file with a reply");
        let middle = |work: &dyn Fn()| {
            let mut times: Vec<_> = (0..60)
                .map(|_| {
                    let start = Instant::now();
                    work();
                    start.elapsed()
                })
                .collect();
            times.sort();
            times[30]
        };
        let ours = middle(&|| {
            black_box(feed::feed(&json::read(&reply).unwrap()));
        });
        let usual = middle(&|| {
            black_box(serde_json::from_slice::<serde_json::Value>(&reply).unwrap());
        });
        println!(
            "{path}: {} KB, whole list {ours:?}. Only reading it the usual way: {usual:?}",
            reply.len() / 1000
        );
        let feed = feed::feed(&json::read(&reply).unwrap());
        println!("{}", serde_json::to_string_pretty(&feed).unwrap());
    }
}
