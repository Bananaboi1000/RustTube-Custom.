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

impl Stream {
    /// The number in "1080p". For a tall video that is its width.
    pub fn size(&self) -> u64 {
        if self.width > 0 {
            self.width.min(self.height)
        } else {
            self.height
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Caption {
    pub url: String,
    pub language: String,
    pub name: String,
    /// Written by a computer.
    pub automatic: bool,
}

/// One of the languages a video can be heard in.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Voice {
    /// "fr.4", or nothing when there is only one.
    pub id: String,
    /// "fr" or "en-US"
    pub language: String,
    /// "French original"
    pub name: String,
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
    /// What that sound speaks, and everything there is, the original first.
    pub voice: Option<Voice>,
    pub voices: Vec<Voice>,
    /// Picture and sound in one file, for when nothing else is there.
    pub simple: Option<String>,
    pub captions: Vec<Caption>,
    pub expires_in: u64,
}

/// `av1`: the phone has a chip for AV1 (iPhone 15 Pro and newer). `voice`: a language or
/// the id of a [`Voice`], if the original is not wanted.
pub fn player(reply: &Json, av1: bool, voice: Option<&str>) -> Player {
    let status = reply.text_at("playabilityStatus/status").unwrap_or("ERROR");
    let about = reply.get("videoDetails");
    let streams = reply.get("streamingData");
    let all = streams.map_or(&[][..], |s| s.list_at("adaptiveFormats"));

    let voices = voices(all);
    let (voice, audio) = choose(&voices, voice)
        .and_then(|place| voices.get(place).cloned())
        .unzip();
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
        audio,
        voice,
        voices: voices.into_iter().map(|(v, _)| v).collect(),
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

/// Every language of a video, the original first, each with its best sound.
fn voices(all: &[Json]) -> Vec<(Voice, Stream)> {
    let mut best: Vec<(u8, Voice, Stream)> = Vec::new();
    for f in all
        .iter()
        .filter(|f| mime(f).starts_with("audio/mp4") && mime(f).contains("mp4a"))
    {
        let Some(stream) = stream(f) else { continue };
        let id = f.text_at("audioTrack/id").unwrap_or_default();
        let rank = originality(id, &stream.url, f);
        let voice = Voice {
            id: id.to_owned(),
            language: id.split('.').next().unwrap_or_default().to_owned(),
            name: f.words_at("audioTrack/displayName").unwrap_or_default(),
        };
        match best.iter_mut().find(|(_, v, _)| v.id == id) {
            Some(other) if stream.bitrate > other.2.bitrate => *other = (rank, voice, stream),
            Some(_) => {}
            None => best.push((rank, voice, stream)),
        }
    }
    best.sort_by_key(|(rank, ..)| std::cmp::Reverse(*rank));
    best.into_iter().map(|(_, v, s)| (v, s)).collect()
}

/// How sure it is that this is the language the video was made in. YouTube says so in
/// three ways, and not always in all of them. What it calls "default" is only the last
/// resort: that can be a translation spoken by a computer, in the language of the phone.
fn originality(id: &str, url: &str, format: &Json) -> u8 {
    let kind = url
        .split("acont%3D")
        .nth(1)
        .or_else(|| url.split("acont=").nth(1))
        .unwrap_or_default();
    let name = format
        .words_at("audioTrack/displayName")
        .unwrap_or_default()
        .to_lowercase();
    if id.is_empty() || kind.starts_with("original") || id.ends_with(".4") {
        4
    } else if name.contains("original") {
        3
    } else if kind.starts_with("dubbed") || kind.starts_with("descriptive") || id.ends_with(".10") {
        0
    } else if format.is_true_at("audioTrack/audioIsDefault") {
        2
    } else {
        1
    }
}

/// The voice someone wants: one of the video, or a language. Without a wish, or when the
/// video doesn't have it, the original.
fn choose(voices: &[(Voice, Stream)], wish: Option<&str>) -> Option<usize> {
    let main = |language: &str| {
        language
            .split('-')
            .next()
            .unwrap_or_default()
            .to_lowercase()
    };
    let wished = wish.filter(|w| !w.is_empty()).and_then(|wish| {
        let speaks = |v: &Voice| !v.language.is_empty() && main(&v.language) == main(wish);
        voices
            .iter()
            .position(|(v, _)| v.id == wish)
            .or_else(|| voices.iter().position(|(v, _)| speaks(v)))
    });
    wished.or((!voices.is_empty()).then_some(0))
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
