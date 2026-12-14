//! Whisper: the prompt, a clip's transcription, and its echoes and phantoms.

use std::{io, time::Duration};

use whisper_rs::{FullParams, SamplingStrategy, WhisperContext, WhisperContextParameters};

use crate::mic::WHISPER_RATE;

// below this there is no speech, just the click of the chord being released
pub(crate) const MINIMUM_CLIP: Duration = Duration::from_millis(250);
// Whisper has never heard of Hearthstone or Shadowstep and will cheerfully write
// "fire ball". Seeding the decoder with the vocabulary fixes most of it.
pub(crate) const COMMANDS: &str = "Commands: macro, action bar, slot, bind, chat, whisper, party, raid, guild.";
// used until the game has exported a spellbook to take names from: what every
// character carries, whatever its class
pub(crate) const FALLBACK_SPELLS: &[&str] = &["Hearthstone"];
// Whisper keeps only the last ~224 tokens of a prompt; stay well inside that, or
// the cut falls on the spell names, which are the point
pub(crate) const PROMPT_CHARS: usize = 700;
// Whisper fills silence with the endings of the videos it was trained on. These only
// count as heard when the clip had real sound in it.
pub(crate) const PHANTOMS: &[&str] = &["thank you", "thanks for watching", "you", "bye", "thank you for watching"];
pub(crate) fn prompt(spells: &[String]) -> String {
    let mut prompt = String::from("World of Warcraft. Spells and macros: ");
    let names: Vec<&str> = if spells.is_empty() {
        FALLBACK_SPELLS.to_vec()
    } else {
        spells.iter().map(String::as_str).collect()
    };
    let room = PROMPT_CHARS - COMMANDS.len();
    let mut first = true;
    for name in names {
        if prompt.len() + name.len() + 2 > room {
            break;
        }
        if !first {
            prompt.push_str(", ");
        }
        prompt.push_str(name);
        first = false;
    }
    prompt.push_str(". ");
    prompt.push_str(COMMANDS);
    prompt
}

/// The transcript with any echo of Whisper's own prompt taken off the front.
/// Given silence it writes the prompt out ("Commands: the first one."), and given
/// speech it sometimes starts with it ("Commands: and, uh, ..."): dropping every
/// clip that began that way threw away real speech at normal volume. So the echo
/// is cut and what is left is the clip; empty means there was nothing else.
pub(crate) fn without_echo(text: &str) -> String {
    let mut rest = text.trim();
    loop {
        let lowered = rest.to_lowercase();
        let cut = ["commands:", "world of warcraft.", "spells and macros:"]
            .iter()
            .find_map(|echo| lowered.starts_with(echo).then_some(echo.len()));
        match cut {
            Some(len) => rest = rest[len..].trim_start_matches(|c: char| c.is_whitespace() || c == ','),
            None => break,
        }
    }
    // an echo can carry the prompt's own spell list or command words after it
    if rest.to_lowercase().starts_with("macro, action bar, slot") {
        return String::new();
    }
    rest.trim().to_string()
}

pub(crate) fn phantom(text: &str) -> bool {
    let plain: String = text
        .chars()
        .filter(|c| c.is_alphanumeric() || c.is_whitespace())
        .collect::<String>()
        .to_lowercase();
    PHANTOMS.contains(&plain.trim())
}

pub(crate) fn transcribe(whisper: &WhisperContext, clip: &[f32], prompt: &str) -> io::Result<String> {
    let mut state = whisper
        .create_state()
        .map_err(|err| io::Error::other(format!("{err:?}")))?;
    let mut params = FullParams::new(SamplingStrategy::Greedy { best_of: 1 });
    params.set_language(Some("en"));
    params.set_initial_prompt(prompt);
    params.set_translate(false);
    params.set_print_special(false);
    params.set_print_progress(false);
    params.set_print_realtime(false);
    params.set_print_timestamps(false);
    state
        .full(params, clip)
        .map_err(|err| io::Error::other(format!("{err:?}")))?;
    let mut text = String::new();
    for segment in state.as_iter() {
        text.push_str(&segment.to_string());
    }
    let words = without_echo(&text);
    if crate::mic::loudness(clip) < crate::mic::SILENCE && (words != text.trim() || phantom(&text)) {
        return Ok(String::new());
    }
    Ok(words)
}

/// `wow-companion transcribe <model> <clip.wav>`: Whisper on a recorded clip,
/// timed, with no mic, pad or game. How a build is checked on a new machine (the
/// setup window's self-test) and how backends are compared on the same clip:
/// ggml prints which device it loaded (a Vulkan or CUDA GPU, or the CPU).
pub fn transcribe_file(model: &std::path::Path, wav: &std::path::Path) -> io::Result<()> {
    let (samples, channels, rate) = read_clip(wav)?;
    let clip = crate::mic::to_whisper(&samples, channels, rate);
    let path = model.to_str().ok_or_else(|| io::Error::other("model path isn't UTF-8"))?;
    let loading = std::time::Instant::now();
    let whisper = WhisperContext::new_with_params(path, WhisperContextParameters::default())
        .map_err(|err| io::Error::other(format!("{err:?}")))?;
    let loaded = loading.elapsed();
    let started = std::time::Instant::now();
    let text = transcribe(&whisper, &clip, &prompt(&[]))?;
    let took = started.elapsed();
    println!("model loaded in {:.2}s", loaded.as_secs_f32());
    let audio = clip.len() as f32 / WHISPER_RATE as f32;
    println!("{audio:.1}s of audio transcribed in {:.2}s", took.as_secs_f32());
    println!("text: {}", text.trim());
    // the last line, for the setup window: the result as JSON
    println!(
        "{}",
        serde_json::json!({ "engine": "whisper", "text": text.trim(), "audio_seconds": audio, "took_ms": took.as_millis() as u64, "device": whisper_device() })
    );
    Ok(())
}

/// The device Whisper runs on, as whisper.cpp chooses it (`use_gpu` on, device
/// 0): the first GPU ggml has registered, if it starts (whisper.cpp falls back
/// to the CPU when it does not). None is the CPU.
fn whisper_device() -> Option<String> {
    use std::ffi::CStr;
    use whisper_rs::whisper_rs_sys as ggml;
    // SAFETY: ggml's registry calls; every pointer is checked before it is read,
    // and the backend started here is freed before returning
    unsafe {
        let device = ggml::ggml_backend_dev_by_type(ggml::ggml_backend_dev_type_GGML_BACKEND_DEVICE_TYPE_GPU);
        if device.is_null() {
            return None;
        }
        let backend = ggml::ggml_backend_dev_init(device, std::ptr::null());
        if backend.is_null() {
            return None;
        }
        ggml::ggml_backend_free(backend);
        let text = |ptr: *const std::os::raw::c_char| if ptr.is_null() { String::new() } else { CStr::from_ptr(ptr).to_string_lossy().into_owned() };
        Some(format!("{} ({})", text(ggml::ggml_backend_dev_name(device)), text(ggml::ggml_backend_dev_description(device))))
    }
}

/// Setup sends private test audio directly through the child pipe.
pub(crate) fn read_clip(path: &std::path::Path) -> io::Result<(Vec<f32>, u16, u32)> {
    use io::Read;
    let data = if path == std::path::Path::new("-") {
        let mut bytes = Vec::new();
        io::stdin().take(64 << 20).read_to_end(&mut bytes)?;
        bytes
    } else { std::fs::read(path)? };
    read_wav(&data)
}

/// A WAV file's samples as f32, with its channel count and rate: 16-bit PCM or
/// 32-bit float, the two formats anything records.
pub(crate) fn read_wav(bytes: &[u8]) -> io::Result<(Vec<f32>, u16, u32)> {
    let bad = |why: &str| io::Error::new(io::ErrorKind::InvalidData, format!("unusable WAV: {why}"));
    let (header, mut chunks) = bytes.split_first_chunk::<12>().ok_or_else(|| bad("short header"))?;
    let word = |b: &[u8]| u16::from_le_bytes([b[0], b[1]]);
    let dword = |b: &[u8]| u32::from_le_bytes([b[0], b[1], b[2], b[3]]);
    if &header[..4] != b"RIFF" || &header[8..] != b"WAVE" || dword(&header[4..]) as usize != bytes.len() - 8 {
        return Err(bad("invalid RIFF/WAVE header or size"));
    }
    let (mut fmt, mut data) = (None, None);
    while !chunks.is_empty() {
        let (head, rest) = chunks.split_first_chunk::<8>().ok_or_else(|| bad("short chunk header"))?;
        let size = dword(&head[4..]) as usize;
        let (body, rest) = rest.split_at_checked(size).ok_or_else(|| bad("truncated chunk"))?;
        chunks = rest.get(size % 2..).ok_or_else(|| bad("missing padding"))?;
        match &head[..4] {
            b"fmt " if fmt.is_none() => fmt = Some(body.first_chunk::<16>().ok_or_else(|| bad("short format"))?),
            b"data" if data.is_none() => data = Some(body),
            b"fmt " | b"data" => return Err(bad("duplicate chunk")),
            _ => {}
        }
    }
    let fmt = fmt.ok_or_else(|| bad("no format"))?;
    let data = data.ok_or_else(|| bad("no data"))?;
    let (format, channels, rate, bits) = (word(fmt), word(&fmt[2..]), dword(&fmt[4..]), word(&fmt[14..]));
    if !matches!((format, bits), (1, 16) | (3, 32)) {
        return Err(bad("expected 16-bit PCM or 32-bit float"));
    }
    let frame = channels.checked_mul(bits / 8).filter(|n| *n > 0).ok_or_else(|| bad("invalid channel count"))?;
    if rate < 10 || rate > i32::MAX as u32 || word(&fmt[12..]) != frame || rate.checked_mul(u32::from(frame)) != Some(dword(&fmt[8..])) {
        return Err(bad("invalid sample rate or frame size"));
    }
    if data.is_empty() || data.len() % usize::from(frame) != 0 { return Err(bad("incomplete audio frames")); }
    let samples = if format == 1 {
        data.chunks_exact(2).map(|s| i16::from_le_bytes([s[0], s[1]]) as f32 / i16::MAX as f32).collect()
    } else {
        data.chunks_exact(4).map(|s| f32::from_bits(dword(s))).collect()
    };
    Ok((samples, channels, rate))
}

#[cfg(test)]
#[test]
fn wav_rejects_truncation_and_invalid_format_before_transcription() {
    let wav = b"RIFF\x26\0\0\0WAVEfmt \x10\0\0\0\x01\0\x01\0\x80\x3e\0\0\0\x7d\0\0\x02\0\x10\0data\x02\0\0\0\0\0";
    assert_eq!(read_wav(wav).unwrap(), (vec![0.0], 1, 16000));
    for len in 0..wav.len() {
        let mut cut = wav[..len].to_vec();
        if len >= 8 { cut[4..8].copy_from_slice(&((len - 8) as u32).to_le_bytes()); }
        assert_eq!(read_wav(&cut).unwrap_err().kind(), io::ErrorKind::InvalidData);
    }
    for range in [22..24, 24..28, 32..34] {
        let mut bad = *wav;
        bad[range].fill(0);
        assert!(read_wav(&bad).is_err());
    }
}
