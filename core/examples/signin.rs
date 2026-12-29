//! Checks the first steps of signing in on saved pages:
//! `cargo run --example signin -- tv.html script.js front.html`
//! Without a script it only says where that is.
use rusttube_core::account;
use std::{env, fs};

fn main() {
    let read = |n: usize| {
        let bytes = env::args().nth(n).and_then(|path| fs::read(path).ok());
        String::from_utf8_lossy(&bytes.unwrap_or_default()).into_owned()
    };
    println!("{}", account::script_address(&read(1)).unwrap_or_default());
    if let Some(app) = account::app(&read(2)) {
        println!(
            "who is asking: found, {} + {} letters",
            app.id.len(),
            app.secret.len()
        );
    }
    if let Some(stamp) = account::stamp(&read(3)) {
        println!("player: {stamp}");
    }
}
