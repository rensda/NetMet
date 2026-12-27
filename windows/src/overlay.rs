//! The overlay: a second display in a window of its own that stays in front of everything, also of full-screen programs.

use crate::draw::{Artist, Image, Readings, rect};
use crate::look::{Look, SETTINGS};
use crate::measure::Formatter;
use crate::{open_menu, with_app};
use std::cell::Cell;
use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Direct2D::D2D1_ROUNDED_RECT;
use windows::Win32::Graphics::Gdi::*;
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::UI::Controls::*;
use windows::Win32::UI::HiDpi::{AdjustWindowRectExForDpi, GetDpiForWindow};
use windows::Win32::UI::Input::KeyboardAndMouse::{ReleaseCapture, SetCapture, SetFocus};
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::{HSTRING, PCWSTR, Result, w};
use windows_registry::CURRENT_USER;

const CLASS: PCWSTR = w!("NetMetOverlay");
const SLIDER_CLASS: PCWSTR = w!("NetMetTransparency");
const IS_ON: &str = "overlay";
const TRANSPARENCY: &str = "overlayTransparency";
const X: &str = "overlayX";
const Y: &str = "overlayY";
/// In percent. Beyond the maximum, the overlay would be impossible to find again.
const STANDARD_TRANSPARENCY: u32 = 30;
const MAX_TRANSPARENCY: u32 = 90;
/// Missing in the windows crate.
const TBM_GETPOS: u32 = WM_USER;
// In units of 1/96 inch.
const PADDING: f32 = 6.0;
const RADIUS: f32 = 8.0;
const DISTANCE_FROM_TOP: f32 = 8.0;

thread_local! {
    /// The window with the slider while it is open.
    static SLIDER: Cell<HWND> = const { Cell::new(HWND(std::ptr::null_mut())) };
}

pub struct Overlay {
    pub is_on: bool,
    /// In percent.
    pub transparency: u32,
    /// The upper left corner on the screen. None until the user has moved it.
    position: Option<(i32, i32)>,
    window: Option<HWND>,
    /// While the user drags the overlay: where in it the mouse is.
    grab: Option<(i32, i32)>,
}

pub fn register(instance: HINSTANCE) -> Result<()> {
    // SAFETY: Plain calls with valid arguments.
    unsafe {
        for (class, procedure) in [(CLASS, overlay_procedure as crate::WindowProcedure), (SLIDER_CLASS, slider_procedure)] {
            RegisterClassW(&WNDCLASSW {
                hInstance: instance,
                lpszClassName: class,
                lpfnWndProc: Some(procedure),
                hCursor: LoadCursorW(None, IDC_ARROW)?,
                hbrBackground: GetSysColorBrush(COLOR_BTNFACE),
                ..Default::default()
            });
        }
        let _ = InitCommonControlsEx(&INITCOMMONCONTROLSEX { dwSize: size_of::<INITCOMMONCONTROLSEX>() as u32, dwICC: ICC_BAR_CLASSES });
    }
    Ok(())
}

impl Overlay {
    pub fn load() -> Self {
        let value = |name| CURRENT_USER.open(SETTINGS).and_then(|key| key.get_u32(name)).ok();
        Self {
            is_on: value(IS_ON) == Some(1),
            transparency: value(TRANSPARENCY).unwrap_or(STANDARD_TRANSPARENCY).min(MAX_TRANSPARENCY),
            // Left of or above the main screen, positions are negative.
            position: value(X).zip(value(Y)).map(|(x, y)| (x as i32, y as i32)),
            window: None,
            grab: None,
        }
    }

    pub fn toggle(&mut self) {
        self.is_on = !self.is_on;
        save(IS_ON, self.is_on.into());
        if !self.is_on {
            // The keys can switch it off while it is being dragged.
            self.drop();
            let slider = SLIDER.get();
            for window in self.window.take().into_iter().chain((!slider.is_invalid()).then_some(slider)) {
                // SAFETY: The window belongs to this thread.
                let _ = unsafe { DestroyWindow(window) };
            }
        }
    }

    /// Draws the overlay if it is on. `stays_behind` leaves an open menu in front of it.
    pub fn draw(&mut self, artist: &mut Artist, readings: &Readings, look: &Look, formatter: &Formatter, stays_behind: bool) -> Result<()> {
        if !self.is_on {
            return Ok(());
        }
        let window = self.window()?;
        // SAFETY: The window belongs to this thread.
        let scale = || unsafe { GetDpiForWindow(window) }.max(96) as f32 / 96.0;
        // Again if the first round has moved it to a screen with another scale.
        for _ in 0..2 {
            let drawn = scale();
            let image = image(artist, readings, look, formatter, drawn).or_else(|_| {
                artist.renew()?;
                image(artist, readings, look, formatter, drawn)
            })?;
            self.show(window, &image, drawn, stays_behind)?;
            if scale() == drawn {
                break;
            }
        }
        Ok(())
    }

    fn window(&mut self) -> Result<HWND> {
        if let Some(window) = self.window {
            return Ok(window);
        }
        let (x, y) = self.position.unwrap_or_default();
        // SAFETY: Plain calls with valid arguments. The class is registered at start.
        let window = unsafe {
            CreateWindowExW(
                WS_EX_LAYERED | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_TOPMOST,
                CLASS,
                w!("NetMet"),
                WS_POPUP,
                x,
                y,
                0,
                0,
                None,
                None,
                Some(GetModuleHandleW(None)?.into()),
                None,
            )?
        };
        self.window = Some(window);
        Ok(window)
    }

    fn show(&self, window: HWND, image: &Image, scale: f32, stays_behind: bool) -> Result<()> {
        let (width, height) = (image.width, image.height);
        let (x, y) = corner(self.position, (width, height), scale, |corner| screen(corner, (1, 1)));
        let blend = BLENDFUNCTION {
            BlendOp: AC_SRC_OVER as u8,
            SourceConstantAlpha: opacity(self.transparency),
            AlphaFormat: AC_SRC_ALPHA as u8,
            ..Default::default()
        };
        // Other programs in front of everything push the overlay back, so it returns to the front each time.
        let order =
            if stays_behind || !SLIDER.get().is_invalid() || crate::shortcut::is_open() { SWP_NOZORDER } else { Default::default() };
        // SAFETY: All pointers are valid during the call. The window belongs to this thread.
        unsafe {
            UpdateLayeredWindow(
                window,
                None,
                Some(&POINT { x, y }),
                Some(&SIZE { cx: width, cy: height }),
                Some(image.dc),
                Some(&POINT::default()),
                COLORREF(0),
                Some(&blend),
                ULW_ALPHA,
            )?;
            SetWindowPos(window, Some(HWND_TOPMOST), 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW | order)
        }
    }

    fn drag(&mut self) {
        let (Some(window), Some(grab)) = (self.window, self.grab) else { return };
        let (Some(mouse), Some(now)) = (mouse(), place(window)) else { return };
        let position = (mouse.0 - grab.0, mouse.1 - grab.1);
        // A click alone does not count as moving.
        if position == (now.left, now.top) {
            return;
        }
        let size = (now.right - now.left, now.bottom - now.top);
        let (x, y) = clamp(position, size, screen(position, size));
        self.position = Some((x, y));
        // SAFETY: The window belongs to this thread.
        let _ = unsafe { SetWindowPos(window, None, x, y, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE) };
    }

    fn drop(&mut self) {
        if self.grab.take().is_some()
            && let Some((x, y)) = self.position
        {
            save(X, x as u32);
            save(Y, y as u32);
        }
    }
}

/// The same display as in the taskbar, on a dark background.
fn image(artist: &Artist, readings: &Readings, look: &Look, formatter: &Formatter, scale: f32) -> Result<Image> {
    let mut display = artist.display(readings, look, formatter, scale, true, false)?;
    let padding = (PADDING * scale).round() as i32;
    let (width, height) = (display.width + 2 * padding, display.height + 2 * padding);
    let area = rect(0.0, 0.0, width as f32, height as f32);
    let mut image = artist.image(width as f32, height as f32, 1.0, || {
        let area = D2D1_ROUNDED_RECT { rect: area, radiusX: RADIUS * scale, radiusY: RADIUS * scale };
        // SAFETY: Drawing call between BeginDraw and EndDraw.
        unsafe { artist.target.FillRoundedRectangle(&area, &artist.brush(0x181818, 1.0)?) };
        Ok(())
    })?;
    let rows = image.pixels().chunks_exact_mut(width as usize).skip(padding as usize);
    let display_width = display.width as usize;
    for (row, source) in rows.zip(display.pixels().chunks_exact(display_width)) {
        row[padding as usize..].iter_mut().zip(source).for_each(|(below, above)| *below = over(*above, *below));
    }
    Ok(image)
}

/// Puts one pixel over another. Both have their colors already multiplied by their alpha.
fn over(above: u32, below: u32) -> u32 {
    let rest = 255 - (above >> 24);
    [24, 16, 8, 0].iter().fold(0, |pixel, shift| {
        let channel = (above >> shift & 0xFF) + ((below >> shift & 0xFF) * rest + 127) / 255;
        pixel | channel.min(255) << shift
    })
}

fn opacity(transparency: u32) -> u8 {
    (255 * (100 - transparency.min(MAX_TRANSPARENCY)) / 100) as u8
}

/// Where the overlay goes. Its corner alone decides on which screen, so that it does not change to the next one when it grows.
fn corner(saved: Option<(i32, i32)>, size: (i32, i32), scale: f32, screen: impl Fn((i32, i32)) -> RECT) -> (i32, i32) {
    let screen = screen(saved.unwrap_or_default());
    let top_center = || (screen.left + (screen.right - screen.left - size.0) / 2, screen.top + (DISTANCE_FROM_TOP * scale) as i32);
    clamp(saved.unwrap_or_else(top_center), size, screen)
}

/// Moves a window of `size` so that all of it is on the screen, or its upper left corner if it is too large.
pub fn clamp((x, y): (i32, i32), (width, height): (i32, i32), screen: RECT) -> (i32, i32) {
    (x.min(screen.right - width).max(screen.left), y.min(screen.bottom - height).max(screen.top))
}

/// The screen that a window at `position` is on, or the closest one.
pub fn screen((x, y): (i32, i32), (width, height): (i32, i32)) -> RECT {
    let mut info = MONITORINFO { cbSize: size_of::<MONITORINFO>() as u32, ..Default::default() };
    // SAFETY: `info` is valid and says how large it is.
    unsafe {
        let monitor = MonitorFromRect(&RECT { left: x, top: y, right: x + width, bottom: y + height }, MONITOR_DEFAULTTONEAREST);
        let _ = GetMonitorInfoW(monitor, &mut info);
    }
    info.rcMonitor
}

fn save(name: &str, value: u32) {
    // If the registry refuses, the setting still holds until NetMet quits.
    let _ = CURRENT_USER.create(SETTINGS).and_then(|key| key.set_u32(name, value));
}

fn place(window: HWND) -> Option<RECT> {
    let mut place = RECT::default();
    // SAFETY: `place` is valid.
    unsafe { GetWindowRect(window, &mut place) }.ok()?;
    Some(place)
}

fn mouse() -> Option<(i32, i32)> {
    let mut mouse = POINT::default();
    // SAFETY: `mouse` is valid.
    unsafe { GetCursorPos(&mut mouse) }.ok()?;
    Some((mouse.x, mouse.y))
}

unsafe extern "system" fn overlay_procedure(window: HWND, message: u32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    match message {
        WM_LBUTTONDOWN => {
            with_app(|app| {
                app.overlay.grab = mouse().zip(place(window)).map(|(mouse, place)| (mouse.0 - place.left, mouse.1 - place.top));
            });
            // SAFETY: The window belongs to this thread.
            unsafe { SetCapture(window) };
        }
        WM_MOUSEMOVE => {
            with_app(|app| app.overlay.drag());
        }
        // SAFETY: Plain call. It sends the message below.
        WM_LBUTTONUP => {
            let _ = unsafe { ReleaseCapture() };
        }
        WM_CAPTURECHANGED => {
            with_app(|app| {
                app.overlay.drop();
                app.draw_overlay();
            });
        }
        WM_RBUTTONUP => open_menu(),
        WM_DPICHANGED => {
            with_app(|app| app.draw_overlay());
        }
        WM_MOUSEACTIVATE => return LRESULT(MA_NOACTIVATE as isize),
        // Only the menu and the keys switch it off. Closed by another program, it would stay on without being visible.
        WM_CLOSE => {}
        // SAFETY: Passes on what Windows sent.
        _ => return unsafe { DefWindowProcW(window, message, wparam, lparam) },
    }
    LRESULT(0)
}

// MARK: Slider

fn slider_title(transparency: u32) -> String {
    format!("Transparenz: {transparency} %")
}

/// Menus cannot hold a slider, so it gets a small window next to the mouse.
pub fn open_slider(_: HWND) {
    let open = SLIDER.get();
    // SAFETY: Plain calls with valid arguments. Both windows belong to this thread.
    unsafe {
        if !open.is_invalid() {
            let _ = SetForegroundWindow(open);
            return;
        }
        let Some(transparency) = with_app(|app| app.overlay.transparency) else { return };
        let _ = create_slider(transparency);
    }
}

unsafe fn create_slider(transparency: u32) -> Result<()> {
    // SAFETY: Plain calls with valid arguments. Both windows belong to this thread.
    unsafe {
        let instance = Some(GetModuleHandleW(None)?.into());
        let (x, y) = mouse().unwrap_or_default();
        let (style, extended) = (WS_POPUP | WS_CAPTION | WS_SYSMENU, WS_EX_TOPMOST | WS_EX_TOOLWINDOW);
        let title = HSTRING::from(slider_title(transparency));
        let window = CreateWindowExW(extended, SLIDER_CLASS, &title, style, x, y, 0, 0, None, None, instance, None)?;
        SLIDER.set(window);
        let bar_style = WS_CHILD | WS_VISIBLE | WS_TABSTOP | WINDOW_STYLE(TBS_HORZ | TBS_NOTICKS);
        let bar = CreateWindowExW(Default::default(), TRACKBAR_CLASSW, None, bar_style, 0, 0, 0, 0, Some(window), None, instance, None)
            .inspect_err(|_| {
                let _ = DestroyWindow(window);
            })?;
        for (message, value) in
            [(TBM_SETRANGEMAX, MAX_TRANSPARENCY), (TBM_SETLINESIZE, 1), (TBM_SETPAGESIZE, 10), (TBM_SETPOS, transparency)]
        {
            // The first parameter only asks for a redraw, or is not used.
            SendMessageW(bar, message, Some(WPARAM(1)), Some(LPARAM(value as isize)));
        }

        let dpi = GetDpiForWindow(window).max(96);
        let pixels = |units: i32| units * dpi as i32 / 96;
        let mut area = RECT { left: 0, top: 0, right: pixels(280), bottom: pixels(48) };
        AdjustWindowRectExForDpi(&mut area, style, false, extended, dpi)?;
        let size = (area.right - area.left, area.bottom - area.top);
        let (x, y) = clamp((x - size.0 / 2, y + pixels(16)), size, screen((x, y), (1, 1)));
        SetWindowPos(window, Some(HWND_TOPMOST), x, y, size.0, size.1, SWP_SHOWWINDOW)?;
        let _ = SetForegroundWindow(window);
    }
    Ok(())
}

/// Handles the keys for the window with the slider, such as Escape.
pub fn is_slider_message(message: &MSG) -> bool {
    let window = SLIDER.get();
    // SAFETY: Plain call with a window of this thread.
    !window.is_invalid() && unsafe { IsDialogMessageW(window, message) }.as_bool()
}

unsafe extern "system" fn slider_procedure(window: HWND, message: u32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    // SAFETY: Plain calls with windows of this thread. What Windows sent is passed on, and the
    // rectangle of WM_DPICHANGED is valid while the message is handled.
    unsafe {
        let bar = || FindWindowExW(Some(window), None, TRACKBAR_CLASSW, None);
        match message {
            WM_HSCROLL => {
                let position = SendMessageW(HWND(lparam.0 as *mut _), TBM_GETPOS, None, None).0;
                let transparency = (position.max(0) as u32).min(MAX_TRANSPARENCY);
                let _ = SetWindowTextW(window, &HSTRING::from(slider_title(transparency)));
                with_app(|app| {
                    if app.overlay.transparency != transparency {
                        app.overlay.transparency = transparency;
                        save(TRANSPARENCY, transparency);
                        app.draw_overlay();
                    }
                });
            }
            WM_SIZE => {
                if let Ok(bar) = bar() {
                    let (width, height) = ((lparam.0 & 0xFFFF) as i32, (lparam.0 >> 16 & 0xFFFF) as i32);
                    let margin = height / 5;
                    let _ = MoveWindow(bar, margin, margin, width - 2 * margin, height - 2 * margin, true);
                }
            }
            WM_SETFOCUS => {
                if let Ok(bar) = bar() {
                    let _ = SetFocus(Some(bar));
                }
            }
            WM_DPICHANGED => {
                let RECT { left, top, right, bottom } = *(lparam.0 as *const RECT);
                let _ = SetWindowPos(window, None, left, top, right - left, bottom - top, SWP_NOZORDER | SWP_NOACTIVATE);
            }
            // Escape.
            WM_COMMAND if wparam.0 & 0xFFFF == IDCANCEL.0 as usize => {
                let _ = DestroyWindow(window);
            }
            WM_DESTROY => SLIDER.set(HWND::default()),
            _ => return DefWindowProcW(window, message, wparam, lparam),
        }
        LRESULT(0)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::draw::tests::{look, readings};
    use crate::look::{Choice, Design, Section};

    #[test]
    fn the_overlay_stays_on_the_screen() {
        let screen = RECT { left: -1920, top: 100, right: 0, bottom: 1180 };
        assert_eq!(clamp((-1000, 500), (400, 50), screen), (-1000, 500));
        assert_eq!(clamp((-100, 1170), (400, 50), screen), (-400, 1130));
        assert_eq!(clamp((-5000, 0), (400, 50), screen), (-1920, 100));
        assert_eq!(clamp((-1000, 500), (4000, 50), screen), (-1920, 500), "too wide");
    }

    #[test]
    fn the_overlay_stays_on_its_screen_when_it_grows() {
        let screen = |(x, _): (i32, i32)| {
            let left = if x < 1920 { 0 } else { 1920 };
            RECT { left, top: 0, right: left + 1920, bottom: 1080 }
        };
        // 150 pixels from the next screen.
        assert_eq!(corner(Some((1770, 8)), (100, 40), 1.0, screen), (1770, 8));
        assert_eq!(corner(Some((1770, 8)), (700, 40), 1.0, screen), (1220, 8));
        assert_eq!(corner(Some((1920, 8)), (700, 40), 1.0, screen), (1920, 8));
        assert_eq!(corner(None, (700, 40), 2.0, screen), (610, 16));
        assert_eq!(corner(None, (2500, 40), 1.0, screen), (0, 8), "too wide");
    }

    #[test]
    fn the_overlay_never_gets_invisible() {
        assert_eq!([0, 30, 90, 100].map(opacity), [255, 178, 25, 25]);
    }

    #[test]
    fn pixels_cover_what_is_below() {
        assert_eq!(over(0, 0xFF181818), 0xFF181818);
        assert_eq!(over(0xFF123456, 0xFF181818), 0xFF123456);
        assert_eq!(over(0x80800000, 0xFF000064), 0xFF800032);
    }

    #[test]
    fn every_design_gets_a_background_with_round_corners() {
        let artist = Artist::new().unwrap();
        let formatter = Formatter { decimal: ",".into() };
        for (design, _, _) in Design::ALL {
            let look = Look { design: *design, ..look(vec![Section::Network, Section::Cpu]) };
            let mut image = image(&artist, &readings(None), &look, &formatter, 1.5).unwrap();
            let (width, height) = (image.width as usize, image.height as usize);
            let pixels = image.pixels();
            assert!([0, width - 1, pixels.len() - 1].iter().all(|corner| pixels[*corner] >> 24 < 64), "{design:?}");
            assert_eq!(pixels[height / 2 * width + 2], 0xFF181818);
            assert!(pixels.iter().any(|pixel| pixel & 0xFF > 0x80), "{design:?} is empty");
        }
    }
}
