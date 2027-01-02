//! Finds free space in the taskbar. Windows 11 reserves none for other programs, so NetMet
//! looks where the buttons are and keeps out of their way.

use crate::taskbar::find_bars;
use std::sync::Mutex;
use std::time::Duration;
use windows::Win32::Foundation::{HWND, LPARAM, WPARAM};
use windows::Win32::System::Com::{CLSCTX_INPROC_SERVER, COINIT_MULTITHREADED, CoCreateInstance, CoInitializeEx};
use windows::Win32::UI::Accessibility::*;
use windows::Win32::UI::WindowsAndMessaging::{IsWindow, PostMessageW};
use windows::core::Result;

#[derive(Clone, Debug, PartialEq)]
pub struct Button {
    /// The edges in pixels on the screen.
    pub left: i32,
    pub right: i32,
    /// Belongs to the notification area with the clock.
    pub in_tray: bool,
}

/// The buttons of every taskbar, which is given by its window.
static BUTTONS: Mutex<Vec<(isize, Vec<Button>)>> = Mutex::new(Vec::new());
const INTERVAL: Duration = Duration::from_secs(2);

/// Starts looking, and posts `message` to `window` whenever a button has moved.
/// This has its own thread because the answers come from the Explorer and can take a while.
pub fn watch(window: HWND, message: u32) {
    let window = window.0 as isize;
    std::thread::spawn(move || {
        // SAFETY: Plain calls with valid arguments. The objects stay on this thread.
        let automation: IUIAutomation = unsafe {
            let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
            match CoCreateInstance(&CUIAutomation, None, CLSCTX_INPROC_SERVER) {
                Ok(automation) => automation,
                // Without it, NetMet always sits next to the notification area.
                Err(_) => return,
            }
        };
        loop {
            let mut changed = false;
            for bar in find_bars() {
                // Fails while the Explorer restarts. The next round tries again.
                if let Ok(found) = buttons(&automation, bar) {
                    changed |= remember(&mut BUTTONS.lock().unwrap(), bar.0 as isize, found);
                }
            }
            // SAFETY: Accepts windows that are gone.
            BUTTONS.lock().unwrap().retain(|(bar, _)| unsafe { IsWindow(Some(HWND(*bar as *mut _))) }.as_bool());
            // SAFETY: Posting is allowed from any thread, also to a window that is gone.
            if changed {
                let _ = unsafe { PostMessageW(Some(HWND(window as *mut _)), message, WPARAM(0), LPARAM(0)) };
            }
            std::thread::sleep(INTERVAL);
        }
    });
}

/// Returns whether the buttons of this taskbar are others than before.
fn remember(known: &mut Vec<(isize, Vec<Button>)>, bar: isize, found: Vec<Button>) -> bool {
    match known.iter_mut().find(|(other, _)| *other == bar) {
        Some((_, buttons)) if *buttons == found => return false,
        Some((_, buttons)) => *buttons = found,
        None => known.push((bar, found)),
    }
    true
}

/// Empty until they have been found.
pub fn known_buttons(bar: HWND) -> Vec<Button> {
    BUTTONS.lock().unwrap().iter().find(|(other, _)| *other == bar.0 as isize).map_or(Vec::new(), |(_, buttons)| buttons.clone())
}

fn buttons(automation: &IUIAutomation, bar: HWND) -> Result<Vec<Button>> {
    // SAFETY: Plain calls with valid arguments.
    unsafe {
        let bar = automation.ElementFromHandle(bar)?;
        let kind = |kind: UIA_CONTROLTYPE_ID| automation.CreatePropertyCondition(UIA_ControlTypePropertyId, &kind.0.into());
        let condition = automation.CreateOrCondition(&kind(UIA_ButtonControlTypeId)?, &kind(UIA_EditControlTypeId)?)?;
        // Fetches all positions at once instead of asking the Explorer for each one.
        let cache = automation.CreateCacheRequest()?;
        cache.AddProperty(UIA_BoundingRectanglePropertyId)?;
        cache.AddProperty(UIA_ClassNamePropertyId)?;
        let found = bar.FindAllBuildCache(TreeScope_Descendants, &condition, &cache)?;
        let mut buttons = Vec::new();
        for index in 0..found.Length()? {
            let button = found.GetElement(index)?;
            let rect = button.CachedBoundingRectangle()?;
            if rect.right > rect.left {
                let in_tray = button.CachedClassName().is_ok_and(|name| String::from_utf16_lossy(&name).starts_with("SystemTray."));
                buttons.push(Button { left: rect.left, right: rect.right, in_tray });
            }
        }
        buttons.sort_unstable_by_key(|button| (button.left, button.right));
        Ok(buttons)
    }
}

/// Where the space for the display ends in a taskbar that shows no notification area. Windows can hide the clock on the
/// other screens, which leaves nothing there. Until the buttons are known, this leaves the usual space for icons and clock.
pub fn usual_end(width: i32, height: i32, knows_buttons: bool) -> i32 {
    if knows_buttons { width - height / 4 } else { width - 6 * height }
}

/// Where to put a display of `width` in the space from 0 to `end`, where the notification area begins.
/// Prefers the place furthest to the right. None if it does not fit anywhere.
pub fn free_place(buttons: &[(i32, i32)], end: i32, width: i32) -> Option<i32> {
    let mut right = end;
    let mut from_right: Vec<_> = buttons.iter().filter(|button| button.0 < end && button.1 > 0).collect();
    from_right.sort_unstable_by_key(|button| std::cmp::Reverse(button.1));
    for button in from_right {
        if right - button.1 >= width {
            break;
        }
        right = right.min(button.0);
    }
    (right >= width).then_some(right - width)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn prefers_the_place_next_to_the_notification_area() {
        assert_eq!(free_place(&[], 800, 200), Some(600));
        assert_eq!(free_place(&[(300, 350), (350, 600)], 800, 200), Some(600));
        assert_eq!(free_place(&[(900, 950)], 800, 200), Some(600), "buttons of the notification area do not matter");
    }

    #[test]
    fn a_taskbar_without_a_clock_is_free_up_to_its_end() {
        assert_eq!(usual_end(1920, 48, true), 1908);
        assert_eq!(usual_end(1920, 48, false), 1632, "there may be a clock");
    }

    #[test]
    fn every_taskbar_has_its_own_buttons() {
        let button = |left| vec![Button { left, right: left + 50, in_tray: false }];
        let mut known = Vec::new();
        assert!(remember(&mut known, 1, button(300)));
        assert!(remember(&mut known, 2, button(2220)));
        assert!(!remember(&mut known, 1, button(300)), "nothing has moved");
        assert!(remember(&mut known, 2, button(2270)));
        assert_eq!(known, [(1, button(300)), (2, button(2270))]);
    }

    #[test]
    fn moves_to_the_other_side_if_there_are_too_many_buttons() {
        // The widgets, a gap, then the start button and many programs.
        assert_eq!(free_place(&[(0, 90), (300, 350), (350, 601)], 800, 200), Some(100));
        assert_eq!(free_place(&[(0, 101), (300, 350), (350, 601)], 800, 200), None);
        assert_eq!(free_place(&[(300, 700), (350, 400)], 800, 200), Some(100), "a button inside another one");
    }
}
