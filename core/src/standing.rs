//! Whether the account is subscribed to a channel and likes a video.

use serde::Serialize;
use serde_json::Value;

/// Nothing where YouTube doesn't tell.
#[derive(Debug, Default, PartialEq, Serialize)]
pub struct Standing {
    pub subscribed: Option<bool>,
    /// "like", "dislike" or "none"
    pub opinion: Option<&'static str>,
}

#[derive(Default)]
struct Found {
    subscribed: Option<bool>,
    status: Option<&'static str>,
    liked: Option<bool>,
    disliked: Option<bool>,
}

/// YouTube writes this in several ways, depending on the app that asks. So this looks
/// for all of them, wherever they are. The first of each kind counts.
pub fn standing(reply: &[u8]) -> Option<Standing> {
    let mut found = Found::default();
    look(&serde_json::from_slice(reply).ok()?, &mut found);
    let pressed = match (found.liked, found.disliked) {
        (Some(true), _) => Some("like"),
        (_, Some(true)) => Some("dislike"),
        (None, None) => None,
        _ => Some("none"),
    };
    Some(Standing {
        subscribed: found.subscribed,
        opinion: found.status.or(pressed),
    })
}

fn look(here: &Value, found: &mut Found) {
    match here {
        Value::Array(list) => list.iter().for_each(|v| look(v, found)),
        Value::Object(map) => {
            for (key, value) in map {
                match key.as_str() {
                    "subscribed" => found.subscribed = found.subscribed.or(value.as_bool()),
                    "likeStatus" => found.status = found.status.or(status(value)),
                    "subscribeButton" | "subscriptionButton" => {
                        found.subscribed = found.subscribed.or_else(|| toggled(value));
                    }
                    "likeButton" => found.liked = found.liked.or_else(|| toggled(value)),
                    "dislikeButton" => found.disliked = found.disliked.or_else(|| toggled(value)),
                    _ => {}
                }
                look(value, found);
            }
        }
        _ => {}
    }
}

fn status(value: &Value) -> Option<&'static str> {
    match value.as_str()? {
        "LIKE" => Some("like"),
        "DISLIKE" => Some("dislike"),
        "INDIFFERENT" => Some("none"),
        _ => None,
    }
}

/// Whether a button is pressed. It is wrapped in one to three layers.
fn toggled(button: &Value) -> Option<bool> {
    let map = button.as_object()?;
    let own = map.get("isToggled").and_then(Value::as_bool);
    own.or_else(|| map.values().find_map(toggled))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn read(reply: &str) -> (Option<bool>, Option<&'static str>) {
        let standing = standing(reply.as_bytes()).unwrap();
        (standing.subscribed, standing.opinion)
    }

    #[test]
    fn every_way_to_write_it_is_understood() {
        // Older buttons
        let reply = r#"{"a":[{"subscribeButtonRenderer":{"subscribed":true,"channelId":"UC1"}},
            {"likeButtonRenderer":{"likeStatus":"LIKE","likesAllowed":true}}]}"#;
        assert_eq!(read(reply), (Some(true), Some("like")));
        // Buttons that can be pressed, as on televisions
        let reply = r#"{"transportControlsRenderer":{
            "subscribeButton":{"toggleButtonRenderer":{"isToggled":true}},
            "likeButton":{"toggleButtonRenderer":{"isToggled":false}},
            "dislikeButton":{"toggleButtonRenderer":{"isToggled":true}}}}"#;
        assert_eq!(read(reply), (Some(true), Some("dislike")));
        // States that are sent beside the page
        let reply = r#"{"frameworkUpdates":{"entityBatchUpdate":{"mutations":[
            {"payload":{"subscriptionStateEntity":{"key":"k","subscribed":false}}},
            {"payload":{"likeStatusEntity":{"key":"k","likeStatus":"INDIFFERENT"}}}]}}}"#;
        assert_eq!(read(reply), (Some(false), Some("none")));
    }

    #[test]
    fn nothing_is_guessed() {
        assert_eq!(read(r#"{"contents":{"title":"subscribed"}}"#), (None, None));
        assert_eq!(standing(b"no reply"), None);
    }
}
