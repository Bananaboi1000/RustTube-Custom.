//! Prints what the core makes of a saved video page.
use rusttube_core::{json, watch};

fn main() {
    let reply =
        std::fs::read(std::env::args().nth(1).expect("a file")).expect("a file with a reply");
    println!(
        "{}",
        serde_json::to_string_pretty(&watch::watch(&json::read(&reply).unwrap())).unwrap()
    );
}
