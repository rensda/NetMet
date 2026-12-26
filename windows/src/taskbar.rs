//! The window inside the Windows taskbar. Windows 11 offers no official way to add one,
//! so it becomes a child of the taskbar's window, next to the notification area if there is room.

use crate::draw::{HEIGHT, Image};
use crate::space;
use windows::Win32::Foundation::{COLORREF, ERROR_NOT_FOUND, HWND, POINT, RECT, SIZE};
use windows::Win32::Graphics::Gdi::{AC_SRC_ALPHA, AC_SRC_OVER, BLENDFUNCTION};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::UI::HiDpi::GetDpiForWindow;
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::{PCWSTR, Result, w};

pub const CLASS: PCWSTR = w!("NetMetTaskbar");

pub struct Taskbar {
    pub bar: HWND,
    pub window: HWND,
}

impl Taskbar {
    /// Fails while the Explorer is not running.
    pub fn new() -> Result<Self> {
        // SAFETY: Plain calls with valid arguments. The class is registered at start.
        unsafe {
            let bar = find_bar()?;
            let window = CreateWindowExW(
                WS_EX_LAYERED | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW,
                CLASS,
                w!("NetMet"),
                WS_CHILD | WS_CLIPSIBLINGS,
                0,
                0,
                0,
                0,
                Some(bar),
                None,
                Some(GetModuleHandleW(None)?.into()),
                None,
            )?;
            Ok(Self { bar, window })
        }
    }

    /// False once the Explorer has quit, which takes the window with it.
    pub fn is_alive(&self) -> bool {
        // SAFETY: Both calls accept windows that are gone.
        unsafe { IsWindow(Some(self.window)).as_bool() && GetAncestor(self.window, GA_PARENT) == self.bar }
    }

    /// How many pixels a unit of the drawing takes. None if the taskbar is at the left or right
    /// edge of the screen, where the display does not fit.
    pub fn scale(&self) -> Option<f32> {
        let bar = rect(self.bar)?;
        let (width, height) = (bar.right - bar.left, bar.bottom - bar.top);
        // SAFETY: Returns 0 for a window that is gone.
        let dpi = unsafe { GetDpiForWindow(self.bar) };
        (width > height && height > 0 && dpi > 0).then(|| (dpi as f32 / 96.0).min(height as f32 / HEIGHT))
    }

    pub fn show(&self, image: &mut Image, x: i32) -> Result<()> {
        // Clicks on fully transparent pixels would go to the taskbar behind.
        image.pixels().iter_mut().filter(|pixel| **pixel >> 24 == 0).for_each(|pixel| *pixel = 1 << 24);
        let size = SIZE { cx: image.width, cy: image.height };
        let blend =
            BLENDFUNCTION { BlendOp: AC_SRC_OVER as u8, SourceConstantAlpha: 255, AlphaFormat: AC_SRC_ALPHA as u8, ..Default::default() };
        // SAFETY: All pointers are valid during the call.
        unsafe {
            UpdateLayeredWindow(
                self.window,
                None,
                None,
                Some(&size),
                Some(image.dc),
                Some(&POINT::default()),
                COLORREF(0),
                Some(&blend),
                ULW_ALPHA,
            )?;
        }
        self.place(x, image.height);
        Ok(())
    }

    /// Where a display of `width` pixels goes, and whether it has to cover buttons there.
    pub fn find_place(&self, width: i32) -> Option<(i32, bool)> {
        let bar = rect(self.bar)?;
        let buttons = space::known_buttons();
        let end = self
            .child(w!("TrayNotifyWnd"))
            .filter(|tray| tray.right > tray.left)
            .map(|tray| tray.left)
            // Should Windows no longer have this window, go by the buttons in the notification area.
            .or_else(|| buttons.iter().filter(|button| button.in_tray).map(|button| button.left).min())
            .filter(|end| *end > bar.left)
            // Until they are known, leave the usual space for the icons and the clock.
            .map_or(bar.right - bar.left - 6 * (bar.bottom - bar.top), |end| end - bar.left);
        let buttons: Vec<_> = buttons.iter().map(|button| (button.left - bar.left, button.right - bar.left)).collect();
        Some(match space::free_place(&buttons, end, width) {
            Some(x) => (x, false),
            None => ((end - width).max(0), true),
        })
    }

    fn child(&self, class: PCWSTR) -> Option<RECT> {
        // SAFETY: Plain call with valid arguments.
        unsafe { FindWindowExW(Some(self.bar), None, class, None) }.ok().and_then(rect)
    }

    /// Moves the window to `x`, in front of the taskbar's own content.
    fn place(&self, x: i32, height: i32) {
        let Some(bar) = rect(self.bar) else { return };
        // On touch devices the window of the taskbar can be higher than its visible part at the bottom.
        let visible = self
            .child(w!("Start"))
            .map(|start| start.bottom - start.top)
            .filter(|visible| *visible >= height && *visible < bar.bottom - bar.top)
            .unwrap_or(bar.bottom - bar.top);
        let y = bar.bottom - bar.top - visible + (visible - height) / 2;

        let current = rect(self.window).map(|window| (window.left - bar.left, window.top - bar.top));
        // SAFETY: Plain calls that accept windows that are gone.
        unsafe {
            let in_front = GetWindow(self.window, GW_HWNDPREV).is_err();
            if current != Some((x, y)) || !in_front || !IsWindowVisible(self.window).as_bool() {
                let _ =
                    SetWindowPos(self.window, Some(HWND_TOP), x, y, 0, 0, SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW | SWP_NOOWNERZORDER);
            }
        }
    }

    /// Where the display is on the screen, over the whole height of the taskbar.
    pub fn area(&self) -> Option<RECT> {
        let (bar, window) = (rect(self.bar)?, rect(self.window)?);
        Some(RECT { left: window.left, right: window.right, ..bar })
    }

    pub fn hide(&self) {
        // SAFETY: Accepts a window that is gone.
        let _ = unsafe { ShowWindow(self.window, SW_HIDE) };
    }
}

impl Drop for Taskbar {
    fn drop(&mut self) {
        // SAFETY: Fails harmlessly if the Explorer has already taken the window with it.
        let _ = unsafe { DestroyWindow(self.window) };
    }
}

/// The window of the taskbar on the main screen. Fails while the Explorer is not running or still starting.
pub fn find_bar() -> Result<HWND> {
    const CLASS: PCWSTR = w!("Shell_TrayWnd");
    // SAFETY: Plain calls that accept windows that are gone.
    unsafe {
        // Any program can name a window like the taskbar. The real one belongs to the process that shows the desktop.
        let shell = process(GetShellWindow());
        let is_bar = |window| shell != 0 && process(window) == shell;
        let mut previous = None;
        while let Ok(window) = FindWindowExW(None, previous, CLASS, None) {
            if is_bar(window) {
                return Ok(window);
            }
            previous = Some(window);
        }
        // While the start menu is open, FindWindowEx can miss the taskbar. Going from window to window does not.
        let mut next = GetWindow(GetDesktopWindow(), GW_CHILD);
        while let Ok(window) = next {
            let mut name = [0; 32];
            let length = GetClassNameW(window, &mut name) as usize;
            if name[..length] == *CLASS.as_wide() && is_bar(window) {
                return Ok(window);
            }
            next = GetWindow(window, GW_HWNDNEXT);
        }
        Err(ERROR_NOT_FOUND.into())
    }
}

/// The process that a window belongs to. 0 if there is no such window.
fn process(window: HWND) -> u32 {
    let mut process = 0;
    // SAFETY: `process` is valid, and the call accepts windows that are gone.
    unsafe { GetWindowThreadProcessId(window, Some(&mut process)) };
    process
}

fn rect(window: HWND) -> Option<RECT> {
    let mut rect = RECT::default();
    // SAFETY: `rect` is valid.
    unsafe { GetWindowRect(window, &mut rect) }.ok()?;
    Some(rect)
}
