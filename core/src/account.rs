//! Signing in the way a television does: the app shows a short code, the person
//! types it in at Google, and the app gets a key for YouTube. The password never
//! comes near the app. The key goes to YouTube only, see [`crate::request`].
//!
//! The steps were learned from Opaline by verback2308 (GPL-3.0).

use crate::json::Json;
use serde::Serialize;

/// Finds the script of YouTube's television page, which says who is asking.
pub fn script_address(page: &str) -> Option<String> {
    let tag = page.split("id=\"base-js\"").nth(1)?;
    let path = tag.split("src=\"").nth(1)?.split('"').next()?;
    let url = match path.strip_prefix('/') {
        Some(rest) if !rest.starts_with('/') => format!("https://www.youtube.com/{rest}"),
        _ => path.to_owned(),
    };
    url.starts_with("https://www.youtube.com/").then_some(url)
}

#[derive(Debug, PartialEq, Serialize)]
pub struct App {
    pub id: String,
    pub secret: String,
}

/// `clientId:"…",xy:"…"`
pub fn app(script: &str) -> Option<App> {
    let fine = |s: &str| !s.is_empty() && s.len() < 200 && s.bytes().all(|b| b.is_ascii_graphic());
    script.split("clientId:\"").skip(1).find_map(|rest| {
        let (id, rest) = rest.split_once('"')?;
        let (name, rest) = rest.strip_prefix(',')?.split_once(":\"")?;
        let (secret, _) = rest.split_once('"')?;
        (name.trim().len() < 40 && fine(id) && fine(secret)).then(|| App {
            id: id.to_owned(),
            secret: secret.to_owned(),
        })
    })
}

#[derive(Debug, PartialEq, Serialize)]
pub struct Code {
    pub device: String,
    /// What the person types in.
    pub user: String,
    pub address: String,
    /// Seconds between two looks whether it was typed in.
    pub wait: u64,
    /// Seconds until the code is worth nothing.
    pub expires: u64,
}

/// Where Google lets people type the code in.
const GOOGLE: &str = "https://www.google.com/device";

pub fn code(reply: &Json) -> Option<Code> {
    let google = |url: &&str| {
        url.starts_with("https://www.google.com/") || url.starts_with("https://www.youtube.com/")
    };
    Some(Code {
        device: reply.text_at("device_code")?.to_owned(),
        user: reply.text_at("user_code")?.to_owned(),
        address: reply
            .text_at("verification_url")
            .filter(google)
            .unwrap_or(GOOGLE)
            .to_owned(),
        wait: reply.whole_at("interval").unwrap_or(5).clamp(1, 60),
        expires: reply.whole_at("expires_in").unwrap_or(1800),
    })
}

#[derive(Debug, PartialEq, Serialize)]
#[serde(tag = "is", rename_all = "lowercase")]
pub enum Key {
    /// Signed in. `refresh` is only sent the first time.
    Ready {
        access: String,
        refresh: Option<String>,
        seconds: u64,
    },
    /// The code was not typed in yet.
    Waiting,
    /// Ask less often.
    Slower,
    /// The code ran out or was refused, or Google has a problem of its own.
    Over,
    /// The access was taken away for good, for example in the Google account.
    Gone,
}

pub fn key(reply: &Json) -> Key {
    if let Some(access) = reply.text_at("access_token") {
        return Key::Ready {
            access: access.to_owned(),
            refresh: reply.text_at("refresh_token").map(str::to_owned),
            seconds: reply.whole_at("expires_in").unwrap_or(3600),
        };
    }
    match reply.text_at("error") {
        Some("authorization_pending") => Key::Waiting,
        Some("slow_down") => Key::Slower,
        Some("invalid_grant") => Key::Gone,
        _ => Key::Over,
    }
}

/// The number of YouTube's current player, `"STS":20445` on its front page.
/// Without it there is no reply for the watch history.
pub fn stamp(page: &str) -> Option<u64> {
    let rest = page.split_once("\"STS\":")?.1;
    let end = rest.find(|c: char| !c.is_ascii_digit())?;
    rest[..end].parse().ok()
}

/// Where YouTube wants to hear that a video was watched, and where the account
/// left it.
#[derive(Debug, PartialEq, Serialize)]
pub struct History {
    pub started: String,
    pub progress: String,
    /// The second to go on from, also after watching in another app.
    pub start: Option<u64>,
}

pub fn history(reply: &Json) -> Option<History> {
    let address = |key: &str| {
        let url = reply.text_at(&format!("playbackTracking/{key}/baseUrl"))?;
        // The key is sent along, so it has to be YouTube and nobody else.
        let youtube = url.starts_with("https://www.youtube.com/api/stats/")
            || url.starts_with("https://s.youtube.com/api/stats/");
        youtube.then(|| url.to_owned())
    };
    Some(History {
        started: address("videostatsPlaybackUrl")?,
        progress: address("videostatsWatchtimeUrl")?,
        start: reply
            .whole_at("playerConfig/playbackStartConfig/startSeconds")
            .filter(|seconds| *seconds > 0),
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::json::read;

    #[test]
    fn finds_who_is_asking() {
        let page = r#"<script id="base-js" src="/s/_/ytlr/_/js/a=b" nonce="x"></script>"#;
        let url = script_address(page).unwrap();
        assert_eq!(url, "https://www.youtube.com/s/_/ytlr/_/js/a=b");
        for bad in ["https://example.org/a.js", "//example.org/a.js"] {
            let page = page.replace("/s/_/ytlr/_/js/a=b", bad);
            assert_eq!(script_address(&page), None);
        }

        let script = r#"a={clientId:x};b={clientId:"123.apps",Qx:"s3cret",c:1}"#;
        let app = app(script).unwrap();
        assert_eq!(app.id, "123.apps");
        assert_eq!(app.secret, "s3cret");
    }

    #[test]
    fn a_code_never_sends_people_to_a_strange_place() {
        let reply = br#"{"device_code":"d","user_code":"ABC-DEF","verification_url":"https://example.org/","interval":5}"#;
        let code = code(&read(reply).unwrap()).unwrap();
        assert_eq!(code.user, "ABC-DEF");
        assert_eq!(code.address, GOOGLE);
    }

    #[test]
    fn knows_when_to_wait_and_when_to_stop() {
        let key = |reply: &str| key(&read(reply.as_bytes()).unwrap());
        assert_eq!(key(r#"{"error":"authorization_pending"}"#), Key::Waiting);
        assert_eq!(key(r#"{"error":"slow_down"}"#), Key::Slower);
        assert_eq!(key(r#"{"error":"access_denied"}"#), Key::Over);
        // Only this one means that the person has to sign in again
        assert_eq!(key(r#"{"error":"invalid_grant"}"#), Key::Gone);
        assert_eq!(key(r#"{"error":"internal_failure"}"#), Key::Over);
        assert_eq!(
            key(r#"{"access_token":"a","expires_in":10}"#),
            Key::Ready {
                access: "a".into(),
                refresh: None,
                seconds: 10
            }
        );
    }

    #[test]
    fn the_history_only_goes_to_youtube() {
        let reply = |host: &str| {
            format!(
                r#"{{"playbackTracking":{{"videostatsPlaybackUrl":{{"baseUrl":"https://{host}/api/stats/playback?a"}},"videostatsWatchtimeUrl":{{"baseUrl":"https://{host}/api/stats/watchtime?a"}}}}}}"#
            )
        };
        let youtube = reply("s.youtube.com");
        let found = history(&read(youtube.as_bytes()).unwrap()).unwrap();
        assert_eq!(found.start, None);
        let left = youtube.replacen(
            '{',
            r#"{"playerConfig":{"playbackStartConfig":{"startSeconds":754}},"#,
            1,
        );
        let left = history(&read(left.as_bytes()).unwrap()).unwrap();
        assert_eq!(left.start, Some(754));
        let strange = reply("example.org");
        assert_eq!(history(&read(strange.as_bytes()).unwrap()), None);
    }

    #[test]
    fn finds_the_number_of_the_player() {
        assert_eq!(stamp(r#"{"X":1,"STS":20445,"Y":2}"#), Some(20445));
        assert_eq!(stamp("nothing"), None);
    }
}
