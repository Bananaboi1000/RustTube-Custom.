//! The streams of a video, and which of them this phone should play.

use crate::{feed::picture, json::Json};
use serde::Serialize;

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Stream {
    pub itag: u64,
    pub url: String,
    pub codecs: String,
    pub bitrate: u64,
    pub width: u64,
    pub height: u64,
    pub fps: u64,
    /// "1080p60", as YouTube writes it.
    pub label: Option<String>,
    /// First and last byte of the part a player reads first.
    pub init: (u64, u64),
    /// First and last byte of the table of contents.
    pub index: (u64, u64),
    pub size: u64,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Caption {
    pub url: String,
    pub language: String,
    pub name: String,
    /// Written by a computer.
    pub automatic: bool,
}

#[derive(Debug, Default, PartialEq, Serialize)]
pub struct Player {
    /// Why it cannot be played, in YouTube's words.
    pub problem: Option<String>,
    /// YouTube wants proof that this is a person, or an account.
    pub wants_sign_in: bool,
    pub title: Option<String>,
    pub author: Option<String>,
    pub channel: Option<String>,
    pub thumbnail: Option<String>,
    pub seconds: u64,
    pub live: bool,
    /// A playlist YouTube made itself. Live videos always have one.
    pub hls: Option<String>,
    /// One stream for each height, the best this phone can decode, tallest first.
    pub video: Vec<Stream>,
    pub audio: Option<Stream>,
    /// Picture and sound in one file, for when nothing else is there.
    pub simple: Option<String>,
    pub captions: Vec<Caption>,
    pub expires_in: u64,
}

/// `av1`: the phone has a chip for AV1 (iPhone 15 Pro and newer).
pub fn player(reply: &Json, av1: bool) -> Player {
    let status = reply.text_at("playabilityStatus/status").unwrap_or("ERROR");
    let about = reply.get("videoDetails");
    let streams = reply.get("streamingData");
    let all = streams.map_or(&[][..], |s| s.list_at("adaptiveFormats"));

    let mut player = Player {
        wants_sign_in: status == "LOGIN_REQUIRED",
        title: about.and_then(|a| a.words_at("title")),
        author: about.and_then(|a| a.words_at("author")),
        channel: about.and_then(|a| a.words_at("channelId")),
        thumbnail: about.and_then(|a| picture(a.list_at("thumbnail/thumbnails"))),
        seconds: about.and_then(|a| a.whole_at("lengthSeconds")).unwrap_or(0),
        live: about.is_some_and(|a| a.is_true_at("isLive")),
        hls: streams.and_then(|s| https(s.text_at("hlsManifestUrl"))),
        video: videos(all, av1),
        audio: audio(all),
        simple: streams.and_then(|s| {
            s.list_at("formats")
                .iter()
                .filter(|f| mime(f).starts_with("video/mp4"))
                .max_by_key(|f| f.whole_at("bitrate"))
                .and_then(|f| https(f.text_at("url")))
        }),
        captions: reply
            .list_at("captions/playerCaptionsTracklistRenderer/captionTracks")
            .iter()
            .filter_map(caption)
            .collect(),
        expires_in: streams
            .and_then(|s| s.whole_at("expiresInSeconds"))
            .unwrap_or(0),
        problem: None,
    };
    let playable = player.hls.is_some()
        || player.simple.is_some()
        || (!player.video.is_empty() && player.audio.is_some());
    if status != "OK" || !playable {
        player.problem = Some(
            reply
                .words_at("playabilityStatus/reason")
                .unwrap_or_else(|| "YouTube sent no video.".to_owned()),
        );
    }
    player
}

fn https(url: Option<&str>) -> Option<String> {
    url.filter(|u| u.starts_with("https://")).map(str::to_owned)
}

fn mime<'j>(format: &'j Json) -> &'j str {
    format.text_at("mimeType").unwrap_or_default()
}

fn stream(f: &Json) -> Option<Stream> {
    let range = |key: &str| {
        let start = f.whole_at(&format!("{key}/start"))?;
        let end = f.whole_at(&format!("{key}/end"))?;
        (start < end).then_some((start, end))
    };
    let codecs = mime(f).split("codecs=\"").nth(1)?.split('"').next()?;
    // This ends up between quotes in a playlist.
    if !codecs
        .bytes()
        .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b',' | b' ' | b'-' | b'_'))
    {
        return None;
    }
    Some(Stream {
        itag: f.whole_at("itag")?,
        url: https(f.text_at("url")).filter(|u| !u.contains(['"', '\n', '\r', ' ']))?,
        codecs: codecs.to_owned(),
        bitrate: f.whole_at("bitrate")?,
        width: f.whole_at("width").unwrap_or(0),
        height: f.whole_at("height").unwrap_or(0),
        fps: f.whole_at("fps").unwrap_or(30),
        label: f.words_at("qualityLabel"),
        init: range("initRange")?,
        index: range("indexRange")?,
        size: f.whole_at("contentLength")?,
    })
}

fn videos(all: &[Json], av1: bool) -> Vec<Stream> {
    let mut best: Vec<Stream> = Vec::new();
    let usable = all
        .iter()
        .filter(|f| mime(f).starts_with("video/mp4"))
        .filter_map(stream)
        .filter(|s| s.height > 0 && !s.label.as_deref().unwrap_or_default().contains("HDR"))
        .filter(|s| s.codecs.starts_with("avc1") || (av1 && s.codecs.starts_with("av01")));
    for stream in usable {
        // AV1 looks the same with a third less data, so it loads sooner.
        let rank = |s: &Stream| (s.codecs.starts_with("av01"), s.fps, s.bitrate);
        match best.iter_mut().find(|b| b.height == stream.height) {
            Some(other) if rank(&stream) > rank(other) => *other = stream,
            Some(_) => {}
            None => best.push(stream),
        }
    }
    best.sort_by_key(|s| std::cmp::Reverse(s.height));
    best
}

/// The best sound in the language the video was made in. YouTube marks that one
/// with ".4"; its own "default" can be a translation spoken by a computer.
fn audio(all: &[Json]) -> Option<Stream> {
    all.iter()
        .filter(|f| mime(f).starts_with("audio/mp4") && mime(f).contains("mp4a"))
        .filter_map(|f| {
            let original = f
                .text_at("audioTrack/id")
                .is_none_or(|id| id.ends_with(".4"));
            let usual = f.is_true_at("audioTrack/audioIsDefault");
            Some(((original, usual), stream(f)?))
        })
        .max_by_key(|(rank, s)| (*rank, s.bitrate))
        .map(|(_, stream)| stream)
}

/// The address without the form YouTube chose, so that the app can ask for its own.
fn any_form(url: &str) -> String {
    let (start, wishes) = url.split_once('?').unwrap_or((url, ""));
    let kept: Vec<_> = wishes
        .split('&')
        .filter(|w| !w.starts_with("fmt="))
        .collect();
    format!("{start}?{}", kept.join("&"))
}

fn caption(track: &Json) -> Option<Caption> {
    Some(Caption {
        url: any_form(&https(track.text_at("baseUrl"))?),
        language: track.text_at("languageCode")?.to_owned(),
        name: track.words_at("name")?,
        automatic: track.text_at("kind") == Some("asr"),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn captions_can_be_asked_for_in_any_form() {
        let url = "https://www.youtube.com/api/timedtext?v=a&fmt=srv3&lang=en";
        assert_eq!(
            any_form(url),
            "https://www.youtube.com/api/timedtext?v=a&lang=en"
        );
    }
}
