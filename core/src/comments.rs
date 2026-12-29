//! What people wrote below a video, and how to add something.

use crate::feed::is_id;
use serde::Serialize;
use serde_json::Value;

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Comment {
    pub id: String,
    /// "@someone"
    pub author: String,
    pub channel: Option<String>,
    pub avatar: Option<String>,
    pub text: String,
    /// "2 days ago"
    pub age: Option<String>,
    pub likes: Option<String>,
    /// How many replies there are, and what to ask with for them.
    pub replies: Option<String>,
    pub more: Option<String>,
    pub pinned: bool,
    /// Written by the person who made the video.
    pub creator: bool,
    pub verified: bool,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Sort {
    pub name: String,
    pub token: String,
    pub chosen: bool,
}

#[derive(Debug, Default, PartialEq, Serialize)]
pub struct Comments {
    /// "2,214 Comments"
    pub count: Option<String>,
    pub sorts: Vec<Sort>,
    pub items: Vec<Comment>,
    /// Ask with this for the rest.
    pub more: Option<String>,
}

/// Every reply is a flat list: the head, the comments and at the end the token for what
/// follows. Only that list is read. A search through everything would also find the
/// tokens for the replies to a single comment.
pub fn comments(reply: &[u8]) -> Option<Comments> {
    let reply: Value = serde_json::from_slice(reply).ok()?;
    let written: Vec<&Value> = list(&reply["frameworkUpdates"]["entityBatchUpdate"]["mutations"])
        .iter()
        .map(|m| &m["payload"]["commentEntityPayload"])
        .filter(|c| c.is_object())
        .collect();
    let items = list(&reply["onResponseReceivedEndpoints"])
        .iter()
        .flat_map(|e| {
            [
                "reloadContinuationItemsCommand",
                "appendContinuationItemsAction",
            ]
            .into_iter()
            .flat_map(|key| list(&e[key]["continuationItems"]))
        });
    let mut all = Comments::default();
    for item in items {
        if let Some(token) = token(item) {
            all.more = Some(token);
        } else if item["commentsHeaderRenderer"].is_object() {
            let head = &item["commentsHeaderRenderer"];
            all.count = words(&head["countText"]);
            all.sorts = list(&head["sortMenu"]["sortFilterSubMenuRenderer"]["subMenuItems"])
                .iter()
                .filter_map(|s| {
                    Some(Sort {
                        name: words(&s["title"])?,
                        token: text(&s["serviceEndpoint"]["continuationCommand"]["token"])?,
                        chosen: s["selected"] == true,
                    })
                })
                .collect();
        } else if let Some(comment) = comment(item, &written) {
            all.items.push(comment);
        }
    }
    Some(all)
}

/// A comment comes in a thread, a reply to one without.
fn comment(item: &Value, written: &[&Value]) -> Option<Comment> {
    let thread = &item["commentThreadRenderer"];
    let view = if thread.is_object() {
        &thread["commentViewModel"]["commentViewModel"]
    } else {
        &item["commentViewModel"]
    };
    let id = view["commentId"].as_str()?;
    let all = written
        .iter()
        .find(|c| c["properties"]["commentId"] == id)?;
    let (author, buttons) = (&all["author"], &all["toolbar"]);
    let some = |v: &Value| text(v).filter(|t| t != "0");
    Some(Comment {
        id: id.to_owned(),
        author: text(&author["displayName"])?,
        channel: text(&author["channelId"]).filter(|c| is_id(c)),
        avatar: text(&author["avatarThumbnailUrl"]).filter(|a| a.starts_with("https://")),
        text: words(&all["properties"]["content"])?,
        age: text(&all["properties"]["publishedTime"]),
        likes: some(&buttons["likeCountNotliked"]),
        replies: some(&buttons["replyCount"]),
        more: list(&thread["replies"]["commentRepliesRenderer"]["contents"])
            .iter()
            .find_map(token),
        pinned: view["pinnedText"].is_string(),
        creator: author["isCreator"] == true,
        verified: author["isVerified"] == true,
    })
}

fn list(value: &Value) -> &[Value] {
    value.as_array().map_or(&[], Vec::as_slice)
}

fn text(value: &Value) -> Option<String> {
    let text = value.as_str()?.trim();
    (!text.is_empty()).then(|| text.to_owned())
}

fn words(value: &Value) -> Option<String> {
    text(value)
        .or_else(|| text(&value["content"]))
        .or_else(|| text(&value["simpleText"]))
        .or_else(|| {
            let runs = list(&value["runs"]).iter();
            let all: String = runs.filter_map(|r| r["text"].as_str()).collect();
            Some(all).filter(|t| !t.is_empty())
        })
}

/// What follows is asked for by itself or, for replies, with a button.
fn token(item: &Value) -> Option<String> {
    let next = &item["continuationItemRenderer"];
    text(&next["continuationEndpoint"]["continuationCommand"]["token"]).or_else(|| {
        text(&next["button"]["buttonRenderer"]["command"]["continuationCommand"]["token"])
    })
}

/// Whether YouTube took a new comment. An answer without a mistake is not enough: it
/// has to say so.
pub fn was_written(reply: &[u8]) -> bool {
    serde_json::from_slice::<Value>(reply)
        .is_ok_and(|r| r["actionResult"]["status"] == "STATUS_SUCCEEDED")
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn follows(token: &str) -> Value {
        json!({ "continuationItemRenderer": { "continuationEndpoint": { "continuationCommand": { "token": token } } } })
    }

    fn written(id: &str, text: &str, creator: bool) -> Value {
        json!({ "payload": { "commentEntityPayload": {
            "properties": { "commentId": id, "content": { "content": text }, "publishedTime": "2 days ago" },
            "author": { "displayName": "@ann", "channelId": "UCann", "avatarThumbnailUrl": "https://yt3.example/a", "isCreator": creator },
            "toolbar": { "likeCountNotliked": "4.4K", "replyCount": "0" },
        }}})
    }

    #[test]
    fn comments_are_read_with_their_own_tokens() {
        let reply = json!({
            "onResponseReceivedEndpoints": [
                { "reloadContinuationItemsCommand": { "continuationItems": [{ "commentsHeaderRenderer": {
                    "countText": { "runs": [{ "text": "2,214" }, { "text": " Comments" }] },
                    "sortMenu": { "sortFilterSubMenuRenderer": { "subMenuItems": [
                        { "title": "Top", "selected": true, "serviceEndpoint": { "continuationCommand": { "token": "TOP" } } },
                    ]}},
                }}]}},
                { "reloadContinuationItemsCommand": { "continuationItems": [
                    { "commentThreadRenderer": {
                        "commentViewModel": { "commentViewModel": { "commentId": "A", "pinnedText": "Pinned by @bob" } },
                        "replies": { "commentRepliesRenderer": { "contents": [follows("REPLIES")] } },
                    }},
                    follows("NEXT"),
                ]}},
            ],
            "frameworkUpdates": { "entityBatchUpdate": { "mutations": [written("B", "other", false), written("A", "Hello", true)] } },
        });
        let all = comments(reply.to_string().as_bytes()).unwrap();
        assert_eq!(all.count.as_deref(), Some("2,214 Comments"));
        assert_eq!(all.sorts[0].token, "TOP");
        assert_eq!(all.more.as_deref(), Some("NEXT"));
        let first = &all.items[0];
        assert_eq!(
            (first.text.as_str(), first.author.as_str()),
            ("Hello", "@ann")
        );
        assert_eq!(first.more.as_deref(), Some("REPLIES"));
        assert_eq!(first.replies, None);
        assert!(first.pinned && first.creator);
    }

    #[test]
    fn replies_come_without_a_thread() {
        let reply = json!({
            "onResponseReceivedEndpoints": [{ "appendContinuationItemsAction": { "continuationItems": [
                { "commentViewModel": { "commentId": "B" } },
                { "continuationItemRenderer": { "button": { "buttonRenderer": { "command": { "continuationCommand": { "token": "MORE" } } } } } },
            ]}}],
            "frameworkUpdates": { "entityBatchUpdate": { "mutations": [written("B", "Me too", false)] } },
        });
        let all = comments(reply.to_string().as_bytes()).unwrap();
        assert_eq!(all.items[0].text, "Me too");
        assert_eq!(all.more.as_deref(), Some("MORE"));
    }

    #[test]
    fn only_a_clear_yes_counts_as_written() {
        assert!(was_written(
            br#"{"actionResult":{"status":"STATUS_SUCCEEDED"}}"#
        ));
        assert!(!was_written(
            br#"{"actionResult":{"status":"STATUS_FAILED"}}"#
        ));
        assert!(!was_written(b"{}"));
    }
}
