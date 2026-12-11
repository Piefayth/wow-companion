//! A YouTube video over the game: a small always-on-top window that never takes
//! focus and lets clicks through, so the controller stays on the game. It is its
//! own process (`video-window`, started by the first `video open`), holds the
//! page in WebView2, and leaves when the game does. The game's wheel reaches it
//! through strip commands (requests.rs); everything arrives as a line on a
//! local port. `tv` loads YouTube's TV app instead of a watch page, as a TV does
//! when a phone casts to it (tools/tv_trial.mjs answers the phone, started by hand; the YouTube app casts to
//! it as "WoW TV").

use std::{
    io::{self, BufRead, BufReader, Write},
    net::{Ipv4Addr, TcpListener, TcpStream},
    num::NonZeroIsize,
    os::windows::process::CommandExt,
    path::PathBuf,
    sync::mpsc,
    thread,
    time::Duration,
};

use raw_window_handle::{HandleError, HasWindowHandle, RawWindowHandle, Win32WindowHandle, WindowHandle};
use windows::Win32::Foundation::{COLORREF, HWND, LPARAM, LRESULT, WPARAM};
use windows::Win32::Graphics::Gdi::{BLACK_BRUSH, GetStockObject, HBRUSH};
use windows::Win32::System::Com::{COINIT_APARTMENTTHREADED, CoInitializeEx};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::UI::WindowsAndMessaging::{
    CreateWindowExW, DefWindowProcW, DispatchMessageW, GetMessageW, HWND_TOPMOST, IsWindowVisible, LWA_ALPHA, MA_NOACTIVATE, MSG,
    PostMessageW, RegisterClassW, SW_HIDE, SW_SHOWNOACTIVATE, SWP_NOACTIVATE, SetLayeredWindowAttributes,
    SetWindowPos, ShowWindow, TranslateMessage, WM_APP, WM_MOUSEACTIVATE, WNDCLASSW, WS_EX_LAYERED, WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW, WS_EX_TOPMOST,
    WS_EX_TRANSPARENT, WS_POPUP,
};
use windows::core::w;
use wry::{
    Rect, WebContext, WebViewBuilder, WebViewBuilderExtWindows,
    dpi::{PhysicalPosition, PhysicalSize},
};

const PORT: u16 = 47613;
const CREATE_NO_WINDOW: u32 = 0x0800_0000;
const PLACE: (i32, i32, i32, i32) = (1660, 170, 640, 360);
/// Every web view on one profile must start with the same arguments, or WebView2 refuses the later ones.
const BROWSER_ARGS: &str = "--autoplay-policy=no-user-gesture-required";

/// A watch page's player alone, filling the window, with none of YouTube's page
/// or controls.
const FILL: &str = r#"
(() => {
  if (location.pathname !== '/watch') return;
  const css = `html,body{overflow:hidden!important;background:#000!important}
#masthead-container,ytd-masthead,#secondary,#below,#comments,.ytp-chrome-top,.ytp-chrome-bottom,.ytp-gradient-top,.ytp-gradient-bottom{display:none!important}
#movie_player{position:fixed!important;inset:0!important;width:100vw!important;height:100vh!important;z-index:2147483647!important}
#movie_player video{left:0!important;top:0!important;width:100vw!important;height:100vh!important;object-fit:contain!important}`;
  const add = () => { const s = document.createElement('style'); s.textContent = css; document.documentElement.appendChild(s); };
  document.documentElement ? add() : addEventListener('DOMContentLoaded', add);
})();
"#;

/// The captions YouTube draws, sent to us (`ipc`) whenever they change, one line
/// each; hidden on the video while `wc-captions-out` is set, being shown under it.
const CAPTIONS: &str = r#"
(() => {
  let last = null;
  const read = () => {
    const text = [...document.querySelectorAll('.caption-visual-line')].map(l => l.textContent.trim()).filter(Boolean).join('\n');
    if (text !== last) { last = text; window.ipc.postMessage(text); }
  };
  const start = () => {
    const s = document.createElement('style');
    s.textContent = '.wc-captions-out .caption-window{visibility:hidden!important}';
    document.documentElement.appendChild(s);
    new MutationObserver(read).observe(document.documentElement, { subtree: true, childList: true, characterData: true });
  };
  document.documentElement ? start() : addEventListener('DOMContentLoaded', start);
})();
"#;

/// The captions' own window, under the video.
const CAPTION_PAGE: &str = r#"<!doctype html><html><head><style>
html,body{margin:0;height:100%;overflow:hidden;background:#000;color:#fff;font:600 30vh/1.15 "Segoe UI",sans-serif}
body{display:flex;flex-direction:column;justify-content:flex-end;align-items:center;text-align:center;padding:0 2vw;box-sizing:border-box}
</style></head><body><div id="t"></div><script>
function show(text) { const t = document.getElementById('t'); t.textContent = ''; for (const line of text.split('\n')) { const d = document.createElement('div'); d.textContent = line; t.appendChild(d); } }
</script></body></html>"#;

fn captions_file() -> Option<PathBuf> {
    place_file().and_then(|file| file.parent().map(|dir| dir.join("video-captions.txt")))
}

/// The captions' window: under the video, a quarter of its height.
fn caption_place((x, y, w, h): (i32, i32, i32, i32)) -> (i32, i32, i32, i32) {
    (x, y + h, w, h / 4)
}

/// A TV's browser identity: youtube.com/tv sends any other to the desktop site.
const TV: &str = "Mozilla/5.0 (SMART-TV; Linux; Tizen 6.0) AppleWebKit/537.36 (KHTML, like Gecko) 85.0.4183.93/6.0 TV Safari/537.36";

/// The browser identity the next page loads with.
fn identity(view: &wry::WebView, agent: &str) -> windows::core::Result<()> {
    use webview2_com::Microsoft::Web::WebView2::Win32::ICoreWebView2Settings2;
    use windows::core::{HSTRING, Interface};
    use wry::WebViewExtWindows;
    // SAFETY: the web view's own settings, on its thread
    unsafe { view.webview().Settings()?.cast::<ICoreWebView2Settings2>()?.SetUserAgent(&HSTRING::from(agent)) }
}

fn agent(view: &wry::WebView) -> String {
    use webview2_com::Microsoft::Web::WebView2::Win32::ICoreWebView2Settings2;
    use windows::core::{Interface, PWSTR};
    use wry::WebViewExtWindows;
    let mut text = PWSTR::null();
    // SAFETY: the web view's own settings, on its thread; the string is ours to read
    unsafe {
        let _ = view.webview().Settings().and_then(|s| s.cast::<ICoreWebView2Settings2>()).and_then(|s| s.UserAgent(&mut text));
        if text.is_null() { String::new() } else { text.to_string().unwrap_or_default() }
    }
}

fn place_file() -> Option<PathBuf> {
    Some(wow_companion_settings::dir()?.join("video-place.txt"))
}

fn saved_place() -> (i32, i32, i32, i32) {
    let text = place_file().and_then(|file| std::fs::read_to_string(file).ok()).unwrap_or_default();
    let n: Vec<i32> = text.split_whitespace().filter_map(|word| word.parse().ok()).collect();
    match n.as_slice() {
        [x, y, w, h] if *w > 0 && *h > 0 => (*x, *y, *w, *h),
        _ => PLACE,
    }
}

/// The 11-character id of a YouTube link, or the id itself.
fn video_id(link: &str) -> Option<String> {
    let valid = |id: &str| id.len() == 11 && id.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_');
    if valid(link) {
        return Some(link.to_string());
    }
    let host = link.split("://").nth(1).unwrap_or(link).split('/').next()?;
    if !matches!(host, "youtu.be" | "youtube.com" | "www.youtube.com" | "m.youtube.com" | "music.youtube.com") {
        return None;
    }
    let id = ["youtu.be/", "v=", "/shorts/", "/live/", "/embed/"]
        .iter()
        .find_map(|mark| link.split_once(mark).map(|(_, rest)| rest.split(['&', '?', '#', '/']).next().unwrap_or_default().to_string()))?;
    valid(&id).then_some(id)
}

/// `video open <link>`, `tv <launch query>`, `toggle`, `seek <seconds>`, `mute on|off`,
/// `show`, `captions` (under the video or on it), `place <x> <y> <w> <h>`, `quit`.
pub(crate) fn command(words: &[String]) -> io::Result<()> {
    send(&words.join(" "))
}

pub(crate) fn send(line: &str) -> io::Result<()> {
    if (line.starts_with("open ") || line.starts_with("tv ")) && TcpStream::connect((Ipv4Addr::LOCALHOST, PORT)).is_err() {
        std::process::Command::new(std::env::current_exe()?).arg("video-window").creation_flags(CREATE_NO_WINDOW).spawn()?;
        for _ in 0..50 {
            if TcpStream::connect((Ipv4Addr::LOCALHOST, PORT)).is_ok() {
                break;
            }
            thread::sleep(Duration::from_millis(100));
        }
    }
    let mut stream = TcpStream::connect((Ipv4Addr::LOCALHOST, PORT)).map_err(|_| io::Error::other("no video is open"))?;
    writeln!(stream, "{line}")
}

struct Parent(HWND);
impl HasWindowHandle for Parent {
    fn window_handle(&self) -> Result<WindowHandle<'_>, HandleError> {
        let handle = NonZeroIsize::new(self.0.0 as isize).ok_or(HandleError::Unavailable)?;
        // SAFETY: the window outlives the web view; both live until the process ends
        Ok(unsafe { WindowHandle::borrow_raw(RawWindowHandle::Win32(Win32WindowHandle::new(handle))) })
    }
}

unsafe extern "system" fn procedure(window: HWND, message: u32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    if message == WM_MOUSEACTIVATE {
        return LRESULT(MA_NOACTIVATE as isize);
    }
    unsafe { DefWindowProcW(window, message, wparam, lparam) }
}

fn bounds(w: i32, h: i32) -> Rect {
    Rect { position: PhysicalPosition::new(0, 0).into(), size: PhysicalSize::new(w as u32, h as u32).into() }
}

/// One of our windows: on top, never focused, click-through, hidden until shown.
fn popup((x, y, w, h): (i32, i32, i32, i32)) -> io::Result<HWND> {
    // SAFETY: a window of this thread's own, used only on this thread
    unsafe {
        let instance = GetModuleHandleW(None)?.into();
        let class = WNDCLASSW {
            lpfnWndProc: Some(procedure),
            hInstance: instance,
            hbrBackground: HBRUSH(GetStockObject(BLACK_BRUSH).0),
            lpszClassName: w!("WowCompanionVideo"),
            ..Default::default()
        };
        RegisterClassW(&class);
        let style = WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_TOPMOST | WS_EX_LAYERED | WS_EX_TRANSPARENT;
        let hwnd = CreateWindowExW(style, w!("WowCompanionVideo"), w!("WoW Companion video"), WS_POPUP, x, y, w, h, None, None, Some(instance), None)?;
        SetLayeredWindowAttributes(hwnd, COLORREF(0), 255, LWA_ALPHA)?;
        Ok(hwnd)
    }
}

/// The window's process: lines from the port and the game's exit, on this thread.
pub(crate) fn window() -> io::Result<()> {
    let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, PORT))?;
    // SAFETY: COM for this thread, which holds both web views
    unsafe { CoInitializeEx(None, COINIT_APARTMENTTHREADED).ok().map_err(io::Error::other)? };
    let mut place = saved_place();
    let hwnd = popup(place)?;
    let caption_hwnd = popup(caption_place(place))?;
    // SAFETY: our own window
    let _ = unsafe { ShowWindow(hwnd, SW_SHOWNOACTIVATE) };
    let data = place_file().and_then(|file| file.parent().map(|dir| dir.join("video-web")));
    let mut context = WebContext::new(data);

    let (lines, inbox) = mpsc::channel::<String>();
    let (said, heard) = mpsc::channel::<String>();
    let raw = hwnd.0 as isize;
    let wake = move || {
        // SAFETY: posting to a window handle is safe from any thread
        let _ = unsafe { PostMessageW(Some(HWND(raw as *mut _)), WM_APP, WPARAM(0), LPARAM(0)) };
    };
    let view = WebViewBuilder::new_with_web_context(&mut context)
        .with_initialization_script(FILL)
        .with_initialization_script(CAPTIONS)
        .with_ipc_handler(move |request| {
            if said.send(request.into_body()).is_ok() {
                wake();
            }
        })
        .with_additional_browser_args(BROWSER_ARGS)
        .with_focused(false)
        .with_bounds(bounds(place.2, place.3))
        .with_url("about:blank")
        .build_as_child(&Parent(hwnd))
        .map_err(io::Error::other)?;
    let caption_view = WebViewBuilder::new_with_web_context(&mut context)
        .with_html(CAPTION_PAGE)
        .with_additional_browser_args(BROWSER_ARGS)
        .with_focused(false)
        .with_bounds(bounds(caption_place(place).2, caption_place(place).3))
        .build_as_child(&Parent(caption_hwnd))
        .map_err(io::Error::other)?;
    let mut under = captions_file().and_then(|file| std::fs::read_to_string(file).ok()).is_none_or(|text| text.trim() != "on-video");
    let mut caption = String::new();
    // the captions' window is shown with the video, while they are under it and there are some
    let fit = |under: bool, caption: &str| {
        // SAFETY: our own windows
        unsafe {
            let shown = IsWindowVisible(hwnd).as_bool() && under && !caption.is_empty();
            let _ = ShowWindow(caption_hwnd, if shown { SW_SHOWNOACTIVATE } else { SW_HIDE });
        }
    };

    let desktop = agent(&view);
    let (to_loop, wake_port) = (lines.clone(), wake);
    thread::spawn(move || {
        for stream in listener.incoming().flatten() {
            let mut line = String::new();
            if BufReader::new(stream).read_line(&mut line).is_ok() && to_loop.send(line.trim().to_string()).is_ok() {
                wake_port();
            }
        }
    });
    thread::spawn(move || {
        loop {
            thread::sleep(Duration::from_secs(5));
            if wow_companion_settings::platform::process_count("Wow.exe") == 0 {
                let _ = lines.send("quit".into());
                wake();
                return;
            }
        }
    });

    // SAFETY: the standard message loop of this thread's window
    unsafe {
        let mut msg = MSG::default();
        while GetMessageW(&mut msg, None, 0, 0).as_bool() {
            if msg.message != WM_APP {
                let _ = TranslateMessage(&msg);
                DispatchMessageW(&msg);
                continue;
            }
            while let Ok(text) = heard.try_recv() {
                let _ = view.evaluate_script(&format!("document.documentElement.classList.toggle('wc-captions-out', {under})"));
                let _ = caption_view.evaluate_script(&format!("show({})", serde_json::Value::String(text.clone())));
                caption = text;
                fit(under, &caption);
            }
            while let Ok(line) = inbox.try_recv() {
                let words: Vec<&str> = line.split_whitespace().collect();
                match words.as_slice() {
                    ["open", link] => {
                        if let Some(id) = video_id(link) {
                            let _ = identity(&view, &desktop);
                            let _ = view.load_url(&format!("https://www.youtube.com/watch?v={id}"));
                            let _ = ShowWindow(hwnd, SW_SHOWNOACTIVATE);
                        }
                    }
                    ["tv", query] => {
                        let _ = identity(&view, TV);
                        let _ = view.load_url(&format!("https://www.youtube.com/tv?{query}"));
                        let _ = ShowWindow(hwnd, SW_SHOWNOACTIVATE);
                    }
                    ["toggle"] => {
                        let _ = view.evaluate_script("(v=>v&&(v.paused?v.play():v.pause()))(document.querySelector('video'))");
                    }
                    ["seek", seconds] => {
                        if let Ok(seconds) = seconds.parse::<f64>() {
                            let _ = view.evaluate_script(&format!("(v=>v&&(v.currentTime+={seconds}))(document.querySelector('video'))"));
                        }
                    }
                    ["mute", on] => {
                        let _ = view.evaluate_script(&format!("(v=>v&&(v.muted={}))(document.querySelector('video'))", *on == "on"));
                    }
                    ["show"] => {
                        let shown = IsWindowVisible(hwnd).as_bool();
                        let _ = ShowWindow(hwnd, if shown { SW_HIDE } else { SW_SHOWNOACTIVATE });
                        fit(under, &caption);
                    }
                    ["captions"] => {
                        under = !under;
                        let _ = view.evaluate_script(&format!("document.documentElement.classList.toggle('wc-captions-out', {under})"));
                        fit(under, &caption);
                        if let Some(file) = captions_file() {
                            let _ = wow_companion_settings::replace_file(file, if under { "under" } else { "on-video" });
                        }
                    }
                    ["place", x, y, w, h] => {
                        if let (Ok(x), Ok(y), Ok(w), Ok(h)) = (x.parse::<i32>(), y.parse::<i32>(), w.parse::<i32>(), h.parse::<i32>())
                            && w > 0
                            && h > 0
                        {
                            place = (x, y, w, h);
                            let _ = SetWindowPos(hwnd, Some(HWND_TOPMOST), x, y, w, h, SWP_NOACTIVATE);
                            let _ = view.set_bounds(bounds(w, h));
                            let (cx, cy, cw, ch) = caption_place(place);
                            let _ = SetWindowPos(caption_hwnd, Some(HWND_TOPMOST), cx, cy, cw, ch, SWP_NOACTIVATE);
                            let _ = caption_view.set_bounds(bounds(cw, ch));
                            if let Some(file) = place_file() {
                                let _ = wow_companion_settings::replace_file(file, format!("{x} {y} {w} {h}"));
                            }
                        }
                    }
                    ["quit"] => return Ok(()),
                    _ => {}
                }
            }
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::video_id;

    #[test]
    fn reads_youtube_links_only() {
        for link in ["dQw4w9WgXcQ", "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=4", "https://youtu.be/dQw4w9WgXcQ?si=x", "https://youtube.com/shorts/dQw4w9WgXcQ"] {
            assert_eq!(video_id(link).as_deref(), Some("dQw4w9WgXcQ"), "{link}");
        }
        assert_eq!(video_id("https://evil.example/watch?v=dQw4w9WgXcQ"), None);
    }
}
