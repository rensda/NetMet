//! Updates through WinSparkle, which checks the signature of every download.

use std::ffi::{CString, c_char, c_int};
use std::sync::OnceLock;
use std::sync::atomic::{AtomicIsize, Ordering};
use windows::Win32::Foundation::{HMODULE, HWND, LPARAM, WPARAM};
use windows::Win32::System::LibraryLoader::{
    GetProcAddress, LOAD_LIBRARY_SEARCH_APPLICATION_DIR, LOAD_LIBRARY_SEARCH_SYSTEM32, LoadLibraryExW,
};
use windows::Win32::UI::WindowsAndMessaging::{PostMessageW, WM_CLOSE};
use windows::core::{HSTRING, PCSTR, w};

/// Only release builds carry the key that updates are checked against.
const KEY: Option<&str> = option_env!("NETMET_UPDATE_KEY");
/// Only set in the automatic test, which installs the update without asking.
const TEST_FEED: Option<&str> = option_env!("NETMET_FEED_URL");
const FEED: &str = "https://github.com/rensda/NetMet/releases/latest/download/appcast-windows.xml";
const DAY: c_int = 24 * 60 * 60;

/// The main window, which WinSparkle's threads ask to close.
static WINDOW: AtomicIsize = AtomicIsize::new(0);
static LIBRARY: OnceLock<usize> = OnceLock::new();

/// Calls a function of WinSparkle.dll. They all use the C calling convention.
macro_rules! call {
    ($name:literal, fn($($type:ty),*) $(-> $result:ty)?, $($argument:expr),*) => {{
        let library = HMODULE(*LIBRARY.get().expect("WinSparkle is loaded") as *mut _);
        // SAFETY: The signature is the one in winsparkle.h of the version that comes with NetMet.
        unsafe {
            GetProcAddress(library, PCSTR(concat!("win_sparkle_", $name, "\0").as_ptr())).map(|function| {
                let function: unsafe extern "C" fn($($type),*) $(-> $result)? = std::mem::transmute(function);
                function($($argument),*)
            })
        }
    }};
}

/// Returns whether this build can update itself.
pub fn start(window: HWND) -> bool {
    let Some(key) = KEY.filter(|key| !key.is_empty()) else { return false };
    // SAFETY: Loads the DLL only from the folder of NetMet.exe, its own dependencies only from Windows.
    let library = unsafe { LoadLibraryExW(w!("WinSparkle.dll"), None, LOAD_LIBRARY_SEARCH_APPLICATION_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32) };
    let Ok(library) = library else { return false };
    let _ = LIBRARY.set(library.0 as usize);
    WINDOW.store(window.0 as isize, Ordering::Release);

    let key = CString::new(key).unwrap_or_default();
    if call!("set_eddsa_public_key", fn(*const c_char) -> c_int, key.as_ptr()) != Some(1) {
        return false;
    }
    let feed = CString::new(TEST_FEED.unwrap_or(FEED)).unwrap_or_default();
    let [company, app, version] = ["Rene Leitner", "NetMet", crate::VERSION].map(HSTRING::from);
    call!("set_appcast_url", fn(*const c_char), feed.as_ptr());
    call!("set_app_details", fn(*const u16, *const u16, *const u16), company.as_ptr(), app.as_ptr(), version.as_ptr());
    call!("set_registry_path", fn(*const c_char), c"Software\\NetMet\\WinSparkle".as_ptr());
    call!("set_lang", fn(*const c_char), c"de".as_ptr());
    call!("set_automatic_check_for_updates", fn(c_int), 1);
    call!("set_update_check_interval", fn(c_int), DAY);
    call!("set_can_shutdown_callback", fn(extern "C" fn() -> c_int), can_shut_down);
    call!("set_shutdown_request_callback", fn(extern "C" fn()), shut_down);
    call!("init", fn(),);
    if TEST_FEED.is_some() {
        call!("check_update_with_ui_and_install", fn(),);
    }
    true
}

pub fn check() {
    call!("check_update_with_ui", fn(),);
}

pub fn stop() {
    if LIBRARY.get().is_some() {
        call!("cleanup", fn(),);
    }
}

extern "C" fn can_shut_down() -> c_int {
    1
}

extern "C" fn shut_down() {
    let window = HWND(WINDOW.load(Ordering::Acquire) as *mut _);
    // SAFETY: Posting is allowed from any thread, also to a window that is gone.
    let _ = unsafe { PostMessageW(Some(window), WM_CLOSE, WPARAM(0), LPARAM(0)) };
}
