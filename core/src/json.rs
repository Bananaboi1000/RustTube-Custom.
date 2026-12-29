//! A JSON reader for YouTube's replies. A page of search results is close to a
//! megabyte, and almost all of it is menus, tracking codes and labels nobody
//! sees here. Those are stepped over while reading and never stored, and text
//! stays where it is in the reply instead of being copied.

use serde::de::{Deserialize, Deserializer, IgnoredAny, MapAccess, SeqAccess, Visitor};
use std::{borrow::Cow, fmt};

/// Parts that are never looked at.
const SKIPPED: [&str; 24] = [
    "trackingParams",
    "clickTrackingParams",
    "loggingDirectives",
    "loggingContext",
    "commandMetadata",
    "menu",
    "menuOnTap",
    "menuButton",
    "accessibility",
    "accessibilityData",
    "accessibilityContext",
    "onLongPressCommand",
    "responseContext",
    "frameworkUpdates",
    "topbar",
    "inlinePlaybackEndpoint",
    "inlinePlayerData",
    "richThumbnail",
    "expandableMetadata",
    "themedPalette",
    "thumbnailOverlayToggleButtonRenderer",
    "searchVideoResultEntityKey",
    "styleRuns",
    "adSlotRenderer",
];

#[derive(Debug, Clone, PartialEq)]
pub enum Json<'a> {
    Null,
    Bool(bool),
    Number(f64),
    Text(Cow<'a, str>),
    List(Vec<Json<'a>>),
    Map(Vec<(Cow<'a, str>, Json<'a>)>),
}

pub fn read(bytes: &[u8]) -> Option<Json<'_>> {
    serde_json::from_slice(bytes).ok()
}

impl<'a> Json<'a> {
    pub fn get(&self, key: &str) -> Option<&Json<'a>> {
        match self {
            Json::Map(entries) => entries.iter().find(|(k, _)| k == key).map(|(_, v)| v),
            _ => None,
        }
    }

    /// Follows a path such as `title/runs/0/text`.
    pub fn at(&self, path: &str) -> Option<&Json<'a>> {
        path.split('/').try_fold(self, |here, step| match here {
            Json::List(items) => items.get(step.parse::<usize>().ok()?),
            _ => here.get(step),
        })
    }

    pub fn text(&self) -> Option<&str> {
        match self {
            Json::Text(text) => Some(text),
            _ => None,
        }
    }

    pub fn text_at(&self, path: &str) -> Option<&str> {
        self.at(path)?.text().filter(|text| !text.is_empty())
    }

    /// YouTube sends some numbers as text.
    pub fn number(&self) -> Option<f64> {
        match self {
            Json::Number(number) => Some(*number),
            Json::Text(text) => text.parse().ok(),
            _ => None,
        }
    }

    pub fn whole_at(&self, path: &str) -> Option<u64> {
        let number = self.at(path)?.number()?;
        (number >= 0.0).then_some(number as u64)
    }

    pub fn is_true_at(&self, path: &str) -> bool {
        self.at(path) == Some(&Json::Bool(true))
    }

    pub fn list(&self) -> &[Json<'a>] {
        match self {
            Json::List(items) => items,
            _ => &[],
        }
    }

    pub fn list_at(&self, path: &str) -> &[Json<'a>] {
        self.at(path).map_or(&[], Json::list)
    }

    pub fn entries(&self) -> &[(Cow<'a, str>, Json<'a>)] {
        match self {
            Json::Map(entries) => entries,
            _ => &[],
        }
    }

    /// The first thing called `key`, however deep it is.
    pub fn find(&self, key: &str) -> Option<&Json<'a>> {
        match self {
            Json::Map(entries) => entries
                .iter()
                .find(|(k, _)| k == key)
                .map(|(_, v)| v)
                .or_else(|| entries.iter().find_map(|(_, v)| v.find(key))),
            Json::List(items) => items.iter().find_map(|item| item.find(key)),
            _ => None,
        }
    }

    /// Text in any of the three shapes YouTube writes it in.
    pub fn words(&self) -> Option<String> {
        if let Some(text) = self
            .text()
            .or_else(|| self.text_at("simpleText"))
            .or_else(|| self.text_at("content"))
        {
            return Some(text.trim().to_owned()).filter(|t| !t.is_empty());
        }
        let runs: String = self
            .list_at("runs")
            .iter()
            .filter_map(|run| run.text_at("text"))
            .collect();
        Some(runs.trim().to_owned()).filter(|t| !t.is_empty())
    }

    pub fn words_at(&self, path: &str) -> Option<String> {
        self.at(path)?.words()
    }
}

impl<'de: 'a, 'a> Deserialize<'de> for Json<'a> {
    fn deserialize<D: Deserializer<'de>>(from: D) -> Result<Self, D::Error> {
        from.deserialize_any(Reader)
    }
}

/// Keys and text, kept in the reply where that is possible. Only text with
/// escaped characters needs a copy.
struct Words<'a>(Cow<'a, str>);

impl<'de: 'a, 'a> Deserialize<'de> for Words<'a> {
    fn deserialize<D: Deserializer<'de>>(from: D) -> Result<Self, D::Error> {
        struct Read;
        impl<'de> Visitor<'de> for Read {
            type Value = Words<'de>;
            fn expecting(&self, f: &mut fmt::Formatter) -> fmt::Result {
                f.write_str("text")
            }
            fn visit_borrowed_str<E>(self, text: &'de str) -> Result<Self::Value, E> {
                Ok(Words(Cow::Borrowed(text)))
            }
            fn visit_str<E>(self, text: &str) -> Result<Self::Value, E> {
                Ok(Words(Cow::Owned(text.to_owned())))
            }
        }
        from.deserialize_str(Read)
    }
}

struct Reader;

impl<'de> Visitor<'de> for Reader {
    type Value = Json<'de>;

    fn expecting(&self, f: &mut fmt::Formatter) -> fmt::Result {
        f.write_str("JSON")
    }
    fn visit_unit<E>(self) -> Result<Self::Value, E> {
        Ok(Json::Null)
    }
    fn visit_bool<E>(self, value: bool) -> Result<Self::Value, E> {
        Ok(Json::Bool(value))
    }
    fn visit_i64<E>(self, value: i64) -> Result<Self::Value, E> {
        Ok(Json::Number(value as f64))
    }
    fn visit_u64<E>(self, value: u64) -> Result<Self::Value, E> {
        Ok(Json::Number(value as f64))
    }
    fn visit_f64<E>(self, value: f64) -> Result<Self::Value, E> {
        Ok(Json::Number(value))
    }
    fn visit_borrowed_str<E>(self, text: &'de str) -> Result<Self::Value, E> {
        Ok(Json::Text(Cow::Borrowed(text)))
    }
    fn visit_str<E>(self, text: &str) -> Result<Self::Value, E> {
        Ok(Json::Text(Cow::Owned(text.to_owned())))
    }
    fn visit_seq<A: SeqAccess<'de>>(self, mut from: A) -> Result<Self::Value, A::Error> {
        let mut items = Vec::new();
        while let Some(item) = from.next_element()? {
            items.push(item);
        }
        Ok(Json::List(items))
    }
    fn visit_map<A: MapAccess<'de>>(self, mut from: A) -> Result<Self::Value, A::Error> {
        let mut entries = Vec::new();
        while let Some(Words(key)) = from.next_key()? {
            if SKIPPED.contains(&&*key) {
                from.next_value::<IgnoredAny>()?;
            } else {
                entries.push((key, from.next_value()?));
            }
        }
        Ok(Json::Map(entries))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn follows_paths_and_steps_over_the_rest() {
        let reply =
            br#"{"a":{"list":[{"t":"x"},{"t":"y"}]},"trackingParams":{"deep":[1,2]},"n":"12"}"#;
        let json = read(reply).unwrap();
        assert_eq!(json.text_at("a/list/1/t"), Some("y"));
        assert_eq!(json.whole_at("n"), Some(12));
        assert_eq!(json.get("trackingParams"), None);
        assert_eq!(json.at("a/list/7/t"), None);
    }

    #[test]
    fn text_comes_in_three_shapes() {
        for reply in [
            &br#"{"simpleText":" Hi "}"#[..],
            br#"{"runs":[{"text":"H"},{"text":"i"}]}"#,
            br#"{"content":"Hi"}"#,
            br#""Hi""#,
        ] {
            assert_eq!(read(reply).unwrap().words().as_deref(), Some("Hi"));
        }
        assert_eq!(read(br#"{"runs":[]}"#).unwrap().words(), None);
    }

    #[test]
    fn plain_text_is_not_copied_and_escaped_text_is_right() {
        let json = read(br#"["plain","tab\tand \u00e9"]"#).unwrap();
        assert!(matches!(&json.list()[0], Json::Text(Cow::Borrowed(_))));
        assert_eq!(json.list()[1].text(), Some("tab\tand é"));
    }

    #[test]
    fn broken_replies_give_nothing() {
        assert_eq!(read(b"<html>"), None);
        assert_eq!(read(b""), None);
    }
}
