//! The window of the panel: where it opens, when it closes, and what mouse, keyboard and screen readers tell it.

use super::pages::{self, Facts, HEIGHT, WIDTH};
use super::paint::{self, Pictures, Ruler};
use super::scene::{DARK, LIGHT, Scene, id};
use super::{Effect, Key, Page, State, automation};
use crate::designs::Device;
use crate::draw::{Artist, Image};
use crate::history::{Excerpt, History};
use crate::look::{Choice, Design, Look, TimeRange, Weight};
use crate::overlay;
use crate::sensors::{self, Service};
use crate::shortcut::{Reaction, Recorder};
use crate::{Action, App, apps_are_dark, sources, startup, with_app};
use std::cell::Cell;
use std::rc::Rc;
use std::time::Instant;
use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Dwm::*;
use windows::Win32::Graphics::Gdi::*;
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::System::SystemInformation::GetTickCount;
use windows::Win32::UI::Controls::WM_MOUSELEAVE;
use windows::Win32::UI::HiDpi::{GetDpiForMonitor, MDT_EFFECTIVE_DPI};
use windows::Win32::UI::Input::KeyboardAndMouse::*;
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::{PCWSTR, Result, w};
use windows_registry::CURRENT_USER;

const CLASS: PCWSTR = w!("NetMetPanel");
/// Sent to itself to close outside of the message that causes it.
const CLOSE: u32 = WM_APP + 1;
/// From a screen reader, with the number of the element.
pub const USE: u32 = WM_APP + 2;
pub const FOCUS: u32 = WM_APP + 3;
/// With the new transparency.
pub const SLIDE: u32 = WM_APP + 4;
/// Something has changed for screen readers. The number says whether that is the focus.
const ANNOUNCE: u32 = WM_APP + 5;
const ANIMATION: usize = 1;
const HINT: usize = 2;
const HINT_DELAY: u32 = 500;
/// Between the panel and the taskbar or the edges of the screen, in units.
const DISTANCE: f32 = 12.0;

thread_local! {
    /// When the panel lost the focus while it was open, in the clock of messages, and whether the current click on the
    /// display is there to close it.
    static LOST_FOCUS: Cell<Option<u32>> = const { Cell::new(None) };
    static CLOSES: Cell<bool> = const { Cell::new(false) };
    /// The device of the last time.
    static DEVICE: Cell<Device> = const { Cell::new(Device::Network) };
}

pub struct Panel {
    pub window: HWND,
    pub state: State,
    pub scene: Scene,
    /// Pixels per unit.
    pub scale: f32,
    /// In units.
    height: f32,
    image: Option<Image>,
    ruler: Ruler,
    /// The miniatures of the designs and what they depend on.
    miniatures: Vec<(Design, Image)>,
    miniatures_of: String,
    /// What the curves show, as of the last refresh.
    history: Rc<Excerpt>,
    /// The drive letters, and the disks at the time they were looked up, because that is slow.
    letters: Vec<(u32, char)>,
    letters_of: (u32, Vec<(String, u32)>),
    service: Service,
    starts_at_login: bool,
    dark: bool,
    tracks_mouse: bool,
    /// Takes the keys for the overlay as long as `state.records` says so.
    recorder: Option<Recorder>,
    /// What became of the keys that were chosen last.
    shortcut_note: Option<String>,
}

pub fn register(instance: HINSTANCE) -> Result<()> {
    // SAFETY: Plain calls with valid arguments.
    unsafe {
        RegisterClassW(&WNDCLASSW {
            style: CS_DROPSHADOW,
            hInstance: instance,
            lpszClassName: CLASS,
            lpfnWndProc: Some(procedure),
            hCursor: LoadCursorW(None, IDC_ARROW)?,
            ..Default::default()
        });
    }
    Ok(())
}

/// Opens the panel next to `anchor`, or closes it if the click began with an open one. Must not run while the app is borrowed.
pub fn toggle(anchor: Option<RECT>) {
    if CLOSES.take() {
        with_app(App::close_panel);
    } else {
        open(anchor);
    }
}

/// Opens the panel next to `anchor`, or brings it to the front.
pub fn open(anchor: Option<RECT>) {
    let window = with_app(|app| {
        if app.panel.is_none() {
            app.panel = Panel::new(app.window, anchor).ok();
            app.look_for_panel();
            app.draw_panel();
        }
        // One without an image would be an empty window.
        if app.panel.as_ref().is_some_and(|panel| panel.image.is_none()) {
            app.close_panel();
        }
        app.panel.as_ref().map(|panel| panel.window)
    });
    if let Some(Some(window)) = window {
        // SAFETY: The window belongs to this thread. Both send messages, so the app is not borrowed here.
        unsafe {
            let _ = ShowWindow(window, SW_SHOW);
            let _ = SetForegroundWindow(window);
        }
    }
}

/// Whether a click on the display is there to close the panel: it is still open, or this very click took the focus from it,
/// which closed it before the message about the click came. Then the button went down before the panel lost the focus.
/// Both times are milliseconds that start again at 0 after 49 days.
fn is_closing_click(is_open: bool, lost_focus: Option<u32>, pressed: u32) -> bool {
    is_open || lost_focus.is_some_and(|lost| lost.wrapping_sub(pressed) as i32 >= 0)
}

/// How large Windows shows text in addition to the scale of the screen, from 1 to 2.25.
fn text_scale() -> f32 {
    let percent = CURRENT_USER.open(r"Software\Microsoft\Accessibility").and_then(|key| key.get_u32("TextScaleFactor")).unwrap_or(100);
    percent.clamp(100, 225) as f32 / 100.0
}

/// The scale and the height in units for a screen with this free space in pixels. The width always fits.
fn fit(scale: f32, (width, height): (i32, i32)) -> (f32, f32) {
    /// Below this, scrolling is no fun any more.
    const MINIMUM: f32 = 400.0;
    let margin = 2.0 * DISTANCE * scale;
    let (width, height) = (width as f32 - margin, height as f32 - margin);
    let scale = scale.min(width / WIDTH).min(height / MINIMUM).max(0.5);
    (scale, (height / scale).floor().min(HEIGHT))
}

/// The upper left corner. All sizes in pixels. In the lower half of the screen, the panel goes above the anchor.
fn place(anchor: RECT, click: i32, (width, height): (i32, i32), space: RECT, distance: i32) -> (i32, i32) {
    let is_low = anchor.top + anchor.bottom > space.top + space.bottom;
    let y = if is_low { anchor.top.min(space.bottom) - distance - height } else { anchor.bottom.max(space.top) + distance };
    let inside =
        RECT { left: space.left + distance, top: space.top + distance, right: space.right - distance, bottom: space.bottom - distance };
    overlay::clamp((click - width / 2, y), (width, height), inside)
}

impl Panel {
    /// Creates the window, but does not show it yet.
    fn new(owner: HWND, anchor: Option<RECT>) -> Result<Self> {
        // SAFETY: Plain calls with valid arguments. The class is registered at start.
        unsafe {
            let mut mouse = POINT::default();
            let _ = GetCursorPos(&mut mouse);
            let anchor = anchor.unwrap_or(RECT { left: mouse.x, top: mouse.y, right: mouse.x, bottom: mouse.y });
            // After a second start, the mouse is somewhere else.
            let is_at_anchor = (anchor.left..=anchor.right).contains(&mouse.x) && (anchor.top..=anchor.bottom).contains(&mouse.y);
            let click = if is_at_anchor { mouse.x } else { (anchor.left + anchor.right) / 2 };

            let monitor = MonitorFromPoint(POINT { x: click, y: (anchor.top + anchor.bottom) / 2 }, MONITOR_DEFAULTTONEAREST);
            let mut info = MONITORINFO { cbSize: size_of::<MONITORINFO>() as u32, ..Default::default() };
            let _ = GetMonitorInfoW(monitor, &mut info);
            let (mut dpi, mut vertical) = (96, 96);
            let _ = GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, &mut dpi, &mut vertical);
            let space = info.rcWork;
            let wanted = dpi as f32 / 96.0 * text_scale();
            let (scale, height) = fit(wanted, (space.right - space.left, space.bottom - space.top));

            let size = ((WIDTH * scale).ceil() as i32, (height * scale).round() as i32);
            let (x, y) = place(anchor, click, size, space, (DISTANCE * scale) as i32);
            let window = CreateWindowExW(
                WS_EX_TOOLWINDOW | WS_EX_TOPMOST,
                CLASS,
                w!("NetMet"),
                WS_POPUP,
                x,
                y,
                size.0,
                size.1,
                Some(owner),
                None,
                Some(GetModuleHandleW(None)?.into()),
                None,
            )?;
            let dark = apps_are_dark();
            decorate(window, dark);
            Ok(Self {
                window,
                state: State::new(DEVICE.get()),
                scene: Scene::default(),
                scale,
                height,
                image: None,
                ruler: Ruler::default(),
                miniatures: Vec::new(),
                miniatures_of: String::new(),
                history: Rc::new(History::default().excerpt(TimeRange::One)),
                letters: Vec::new(),
                letters_of: Default::default(),
                service: Service::Unavailable,
                starts_at_login: false,
                dark,
                tracks_mouse: false,
                recorder: None,
                shortcut_note: None,
            })
        }
    }

    /// The position of a mouse message in units.
    fn units(&self, lparam: LPARAM) -> (f32, f32) {
        let (x, y) = (lparam.0 as i16, (lparam.0 >> 16) as i16);
        (f32::from(x) / self.scale, f32::from(y) / self.scale)
    }

    fn paint(&self, dc: HDC) {
        if let Some(image) = &self.image {
            // SAFETY: Both contexts are valid.
            let _ = unsafe { BitBlt(dc, 0, 0, image.width, image.height, Some(image.dc), 0, 0, SRCCOPY) };
        }
    }

    /// Draws all miniatures again if something has changed that they show.
    fn draw_miniatures(&mut self, artist: &Artist, facts: &Facts) -> Result<()> {
        let Look { icon_set, colors, font, .. } = facts.look;
        let key = format!("{icon_set:?} {colors:?} {font:?} {} {}", self.scale, facts.dark);
        if self.miniatures_of != key {
            let (readings, look) = pages::example(facts.look);
            self.miniatures.clear();
            for (design, ..) in Design::ALL {
                let look = Look { design: *design, ..look.clone() };
                let image = artist.miniature(&readings, &look, facts.formatter, self.scale * pages::MINIATURE_SCALE, facts.dark)?;
                self.miniatures.push((*design, image));
            }
            self.miniatures_of = key;
        }
        Ok(())
    }

    fn draw(&mut self, artist: &Artist, facts: &Facts) -> Result<()> {
        let weights = Weight::ALL.iter().map(|weight| weight.0);
        self.state.weights = weights.filter(|weight| artist.has_weight(facts.look.font, *weight)).collect();
        let mut overlay = None;
        match self.state.page {
            Page::Looks => self.draw_miniatures(artist, facts)?,
            Page::Overlay => overlay = Some(overlay::image(artist, facts.readings, facts.look, facts.formatter, self.scale)?),
            _ => {}
        }
        let measure = |text: &str, size: f32, bold: bool| self.ruler.width(artist, text, size, bold);
        self.scene = pages::scene(facts, &self.state, self.height, &measure);
        self.state.follow(&self.scene);
        let pictures = Pictures { designs: &mut self.miniatures, overlay: overlay.as_mut() };
        self.image = Some(paint::paint(artist, &self.scene, (WIDTH, self.height), self.scale, pictures)?);
        Ok(())
    }
}

/// Round corners and a border in the color of the panel. Older versions of Windows 11 may not know everything.
fn decorate(window: HWND, dark: bool) {
    let border = if dark { DARK.border } else { LIGHT.border };
    // Blue comes first here.
    let border = COLORREF((border & 0xFF) << 16 | border & 0xFF00 | border >> 16);
    // SAFETY: Each value has the type and size of its attribute.
    unsafe {
        let corners = DWMWCP_ROUND;
        let _ = DwmSetWindowAttribute(window, DWMWA_WINDOW_CORNER_PREFERENCE, (&raw const corners).cast(), size_of_val(&corners) as u32);
        let _ = DwmSetWindowAttribute(window, DWMWA_BORDER_COLOR, (&raw const border).cast(), size_of_val(&border) as u32);
    }
}

impl App {
    /// A mouse button goes down on the display. That decides whether the click opens or closes the panel.
    pub fn note_click(&mut self) {
        // SAFETY: Plain call. When the button went down, not when its message arrived.
        let pressed = unsafe { GetMessageTime() } as u32;
        CLOSES.set(is_closing_click(self.panel.is_some(), LOST_FOCUS.take(), pressed));
    }

    pub fn close_panel(&mut self) {
        if let Some(mut panel) = self.panel.take() {
            if let Effect::Restore(order) = panel.state.interrupt() {
                self.look.order = order;
            }
            if let Some(recorder) = &mut panel.recorder {
                recorder.cancel(&mut self.hotkey);
            }
            DEVICE.set(panel.state.device());
            // SAFETY: The window belongs to this thread. Its messages find the app borrowed and do nothing.
            let _ = unsafe { DestroyWindow(panel.window) };
            self.draw();
        }
    }

    /// Reads what only the panel shows.
    pub fn look_for_panel(&mut self) {
        let Some(panel) = &mut self.panel else { return };
        panel.history = Rc::new(self.past.excerpt(self.time_range));
        panel.service = sensors::service();
        let disks: Vec<_> = self.disks.iter().map(|disk| (disk.id.clone(), disk.number)).collect();
        // Windows can give a new disk its letter later.
        let disks = (sources::present_letters(), disks);
        if panel.letters_of != disks {
            panel.letters = sources::drive_letters();
            panel.letters_of = disks;
        }
        panel.starts_at_login = startup::status() == startup::Status::On;
        let dark = apps_are_dark();
        if panel.dark != dark {
            panel.dark = dark;
            decorate(panel.window, dark);
        }
        if panel.image.is_none() {
            // An old service keeps running with system rights, so its update must not go unnoticed.
            if panel.service == Service::Outdated {
                panel.state.show(Page::Device(Device::Cpu));
            }
            self.read_gpu_temperatures();
        }
    }

    pub fn draw_panel(&mut self) {
        let Some(mut panel) = self.panel.take() else { return };
        let facts = Facts {
            readings: &self.readings,
            history: &panel.history.clone(),
            look: &self.look,
            formatter: &self.formatter,
            refresh: self.refresh,
            cpu_view: self.cpu_view,
            has_threads: self.has_threads,
            adapters: &self.adapters,
            hidden_adapters: &self.hidden_adapters,
            disks: &self.disks,
            hidden_disks: &self.hidden_disks,
            letters: &panel.letters.clone(),
            overlay_is_on: self.overlay.is_on,
            transparency: self.overlay.transparency,
            shortcut: self.shortcut_texts(&panel),
            service: panel.service,
            starts_at_login: panel.starts_at_login,
            can_update: self.can_update,
            version: crate::VERSION,
            dark: panel.dark,
        };
        if panel.draw(&self.artist, &facts).is_err() && self.artist.renew().is_ok() {
            // If it fails with a new target as well, the old image stays until the next refresh.
            let _ = panel.draw(&self.artist, &facts);
        }
        // SAFETY: The window belongs to this thread.
        unsafe {
            let _ = InvalidateRect(Some(panel.window), None, false);
            if automation::has_listeners() {
                let _ = PostMessageW(Some(panel.window), ANNOUNCE, WPARAM(0), LPARAM(0));
            }
        }
        self.panel = Some(panel);
    }

    /// The button with the keys and the line below the name of the setting.
    fn shortcut_texts(&self, panel: &Panel) -> (String, String) {
        const PURPOSE: &str = "Schaltet das Overlay in allen Programmen ein und aus";
        if let Some(recorder) = &panel.recorder {
            return (recorder.keys.clone().unwrap_or_else(|| "Tasten drücken …".into()), recorder.hint.clone());
        }
        let detail = panel.shortcut_note.as_deref().unwrap_or(PURPOSE);
        (self.hotkey.keys().unwrap_or_else(|| "Tastenkombination festlegen …".into()), detail.into())
    }

    /// While the panel waits for new keys, it gets every key first. Returns whether the message is done.
    fn record(&mut self, message: u32, wparam: WPARAM, lparam: LPARAM) -> bool {
        let Some(panel) = &mut self.panel else { return false };
        let Some(recorder) = &mut panel.recorder else { return false };
        match recorder.handle(&mut self.hotkey, message, wparam, lparam) {
            Reaction::Ignored => return false,
            Reaction::Handled => {}
            Reaction::Chosen => {
                panel.shortcut_note = Some(recorder.hint.clone());
                (panel.recorder, panel.state.records) = (None, false);
            }
            Reaction::Done => (panel.recorder, panel.state.records) = (None, false),
        }
        self.draw_panel();
        true
    }

    /// Starts or ends the recorder after the state has changed.
    fn follow_recording(&mut self) {
        let Some(panel) = &mut self.panel else { return };
        // Without the keyboard, nothing would ever end it, and the old keys would stay without effect.
        // SAFETY: Plain call.
        panel.state.records &= unsafe { GetFocus() } == panel.window;
        match &mut panel.recorder {
            None if panel.state.records => {
                panel.recorder = Some(Recorder::new(&self.hotkey));
                panel.shortcut_note = None;
            }
            Some(recorder) if !panel.state.records => {
                recorder.cancel(&mut self.hotkey);
                panel.recorder = None;
            }
            _ => {}
        }
        if panel.state.page != Page::Overlay {
            panel.shortcut_note = None;
        }
    }

    /// Returns what has to run once the app is no longer borrowed.
    fn follow(&mut self, effect: Effect) -> Option<fn(HWND)> {
        match effect {
            Effect::None => return None,
            Effect::Draw => {}
            Effect::Perform(Action::Ask(ask)) => {
                self.close_panel();
                return Some(ask);
            }
            Effect::Perform(action) => {
                // Their windows would lie below the panel.
                if matches!(action, Action::Update | Action::Quit) {
                    self.close_panel();
                }
                self.perform(action);
                return None;
            }
            Effect::Arrange(order) | Effect::Restore(order) => {
                self.look.order = order;
                self.draw();
            }
            Effect::SaveOrder => self.look.order.save(),
            Effect::Transparency(transparency) => {
                self.overlay.set_transparency(transparency);
                self.draw_overlay();
            }
            Effect::Close => {
                self.close_panel();
                return None;
            }
        }
        self.draw_panel();
        None
    }

    fn panel_message(&mut self, message: u32, wparam: WPARAM, lparam: LPARAM) -> Option<fn(HWND)> {
        let devices = self.devices();
        let order = self.look.order.clone();
        let panel = self.panel.as_mut()?;
        let (window, scene) = (panel.window, &panel.scene);
        let point = panel.units(lparam);
        let effect = match message {
            WM_MOUSEMOVE => {
                if !std::mem::replace(&mut panel.tracks_mouse, true) {
                    let mut track = TRACKMOUSEEVENT {
                        cbSize: size_of::<TRACKMOUSEEVENT>() as u32,
                        dwFlags: TME_LEAVE,
                        hwndTrack: window,
                        dwHoverTime: 0,
                    };
                    // SAFETY: `track` is valid.
                    let _ = unsafe { TrackMouseEvent(&mut track) };
                }
                // Windows also sends this without a movement, for example after the window has changed.
                if panel.state.mouse == Some(point) {
                    return None;
                }
                // SAFETY: Plain calls. The window belongs to this thread.
                let threshold = unsafe {
                    SetTimer(Some(window), HINT, HINT_DELAY, None);
                    GetSystemMetrics(SM_CXDRAG).max(4)
                };
                panel.state.move_mouse(point, scene, &devices, threshold as f32 / panel.scale)
            }
            WM_MOUSELEAVE => {
                panel.tracks_mouse = false;
                panel.state.leave()
            }
            WM_LBUTTONDOWN => panel.state.press(point, scene, &order),
            WM_LBUTTONUP => panel.state.release(point, scene),
            WM_CAPTURECHANGED => panel.state.interrupt(),
            WM_MOUSEWHEEL => {
                let mut mouse = POINT { x: lparam.0 as i16 as i32, y: (lparam.0 >> 16) as i16 as i32 };
                // SAFETY: `mouse` is valid.
                let _ = unsafe { ScreenToClient(window, &mut mouse) };
                let point = (mouse.x as f32 / panel.scale, mouse.y as f32 / panel.scale);
                panel.state.wheel(point, f32::from((wparam.0 >> 16) as i16) / WHEEL_DELTA as f32, scene)
            }
            // Held after it has ended the choice of keys, it must not close the panel as well.
            WM_KEYDOWN if wparam.0 == VK_ESCAPE.0.into() && lparam.0 >> 30 & 1 != 0 => Effect::None,
            // Held down, they would switch on and off all the time.
            WM_KEYDOWN if [VK_RETURN, VK_SPACE].contains(&VIRTUAL_KEY(wparam.0 as u16)) && lparam.0 >> 30 & 1 != 0 => Effect::None,
            WM_KEYDOWN => panel.state.key(key(VIRTUAL_KEY(wparam.0 as u16))?, scene),
            WM_TIMER if wparam.0 == HINT => {
                // SAFETY: The timer belongs to this window.
                let _ = unsafe { KillTimer(Some(window), HINT) };
                let hovered = panel.state.hover.as_deref().and_then(|key| scene.find(key));
                panel.state.shows_hint = panel.state.pressed.is_none() && hovered.is_some_and(|element| element.hint.is_some());
                if panel.state.shows_hint { Effect::Draw } else { Effect::None }
            }
            WM_TIMER => {
                if !panel.state.animate(Instant::now()) {
                    // SAFETY: The timer belongs to this window.
                    let _ = unsafe { KillTimer(Some(window), ANIMATION) };
                }
                Effect::Draw
            }
            USE => panel.state.use_element(wparam.0 as i32, scene),
            FOCUS => panel.state.focus_element(wparam.0 as i32, scene),
            SLIDE => Effect::Transparency(wparam.0 as u32),
            CLOSE => Effect::Close,
            _ => Effect::None,
        };
        if let Effect::Arrange(_) = effect {
            // SAFETY: The window belongs to this thread.
            unsafe { SetTimer(Some(window), ANIMATION, 15, None) };
        }
        self.follow_recording();
        self.follow(effect)
    }

    fn devices(&self) -> Vec<Device> {
        pages::devices(&self.readings, &self.look)
    }
}

/// None for keys without a meaning.
fn key(key: VIRTUAL_KEY) -> Option<Key> {
    Some(match key {
        // SAFETY: Plain call. The highest bit says whether the key is down.
        VK_TAB => Key::Tab { backwards: unsafe { GetKeyState(VK_SHIFT.0.into()) } < 0 },
        VK_LEFT => Key::Arrow(-1.0, 0.0),
        VK_RIGHT => Key::Arrow(1.0, 0.0),
        VK_UP => Key::Arrow(0.0, -1.0),
        VK_DOWN => Key::Arrow(0.0, 1.0),
        VK_PRIOR => Key::PageUp,
        VK_NEXT => Key::PageDown,
        VK_SPACE | VK_RETURN => Key::Press,
        VK_ESCAPE => Key::Escape,
        _ => return None,
    })
}

unsafe extern "system" fn procedure(window: HWND, message: u32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    if (WM_KEYFIRST..=WM_KEYLAST).contains(&message) && with_app(|app| app.record(message, wparam, lparam)) == Some(true) {
        return LRESULT(0);
    }
    match message {
        WM_PAINT => {
            let mut paint = PAINTSTRUCT::default();
            // SAFETY: `paint` is valid. Both calls belong together.
            unsafe {
                let dc = BeginPaint(window, &mut paint);
                with_app(|app| app.panel.iter().for_each(|panel| panel.paint(dc)));
                let _ = EndPaint(window, &paint);
            }
            return LRESULT(0);
        }
        // Everything is in the image.
        WM_ERASEBKGND => return LRESULT(1),
        WM_ACTIVATE if wparam.0 as u32 & 0xFFFF == WA_INACTIVE => {
            // While the app closes the panel itself, it is busy.
            if with_app(|app| app.panel.is_some()) == Some(true) {
                // SAFETY: Plain call.
                LOST_FOCUS.set(Some(unsafe { GetTickCount() }));
            }
            // SAFETY: The window belongs to this thread.
            let _ = unsafe { PostMessageW(Some(window), CLOSE, WPARAM(0), LPARAM(0)) };
        }
        WM_GETOBJECT if lparam.0 as i32 == automation::ROOT => return automation::answer(window, wparam, lparam),
        WM_CLOSE => {
            with_app(App::close_panel);
            return LRESULT(0);
        }
        // The size and place no longer fit.
        WM_DISPLAYCHANGE => {
            with_app(App::close_panel);
            return LRESULT(0);
        }
        WM_DESTROY => automation::end(window),
        WM_SETCURSOR | WM_NCHITTEST | WM_MOUSEACTIVATE => {}
        ANNOUNCE => {
            automation::announce(window);
            return LRESULT(0);
        }
        WM_LBUTTONDOWN | WM_LBUTTONUP | WM_MOUSEMOVE | WM_MOUSELEAVE | WM_CAPTURECHANGED | WM_MOUSEWHEEL | WM_KEYDOWN | WM_TIMER | USE
        | FOCUS | SLIDE | CLOSE => {
            let ask = with_app(|app| app.panel_message(message, wparam, lparam).map(|ask| (app.window, ask)));
            // Outside of the app, because they send messages of their own.
            // SAFETY: Plain calls.
            unsafe {
                match message {
                    WM_LBUTTONDOWN => {
                        SetCapture(window);
                    }
                    WM_LBUTTONUP => {
                        let _ = ReleaseCapture();
                    }
                    _ => {}
                }
            }
            if let Some(Some((owner, ask))) = ask {
                ask(owner);
            }
            return LRESULT(0);
        }
        _ => {}
    }
    // SAFETY: Passes on what Windows sent.
    unsafe { DefWindowProcW(window, message, wparam, lparam) }
}

/// The number that Windows knows an element by.
pub fn runtime_id(key: &str) -> i32 {
    id(key)
}

#[cfg(test)]
mod tests {
    use super::*;

    const SCREEN: RECT = RECT { left: 0, top: 0, right: 1920, bottom: 1032 };

    #[test]
    fn the_panel_opens_next_to_the_display_and_stays_on_the_screen() {
        let taskbar = RECT { left: 0, top: 1032, right: 1920, bottom: 1080 };
        assert_eq!(place(taskbar, 1500, (640, 647), SCREEN, 12), (1180, 373));
        assert_eq!(place(taskbar, 1910, (640, 647), SCREEN, 12), (1268, 373));
        assert_eq!(place(taskbar, 5, (640, 647), SCREEN, 12), (12, 373));
        let overlay = RECT { left: 700, top: 8, right: 1200, bottom: 60 };
        assert_eq!(place(overlay, 900, (640, 647), SCREEN, 12), (580, 72), "below the overlay at the top");
        // A taskbar that hides leaves the whole screen free.
        let hidden = RECT { left: 0, top: 1032, right: 1920, bottom: 1080 };
        assert_eq!(place(hidden, 900, (640, 647), RECT { bottom: 1080, ..SCREEN }, 12).1, 373);
    }

    #[test]
    fn only_the_click_that_took_the_focus_keeps_the_panel_closed() {
        assert!(is_closing_click(true, None, 1000));
        assert!(is_closing_click(false, Some(1000), 1000), "this click has just closed it");
        assert!(is_closing_click(false, Some(1015), 1000));
        assert!(!is_closing_click(false, Some(1000), 1016), "another click had closed it");
        assert!(!is_closing_click(false, None, 1000), "closed with Escape");
        assert!(is_closing_click(false, Some(5), u32::MAX - 5), "the clock starts again");
        assert!(!is_closing_click(false, Some(u32::MAX - 5), 5));
    }

    #[test]
    fn small_screens_get_a_lower_panel() {
        assert_eq!(fit(1.0, (1920, 1032)), (1.0, HEIGHT));
        assert_eq!(fit(1.5, (1920, 1008)), (1.5, HEIGHT));
        assert_eq!(fit(1.0, (1024, 600)), (1.0, 576.0));
        let (scale, height) = fit(3.0, (1280, 720));
        assert!(scale * WIDTH <= 1280.0 && height * scale <= 720.0 && height >= 399.0, "{scale} {height}");
    }
}
