//! Updates through WinSparkle, which checks the signature of every download.

use std::ffi::{CString, OsString, c_char, c_int, c_void};
use std::os::windows::ffi::OsStringExt;
use std::os::windows::process::CommandExt;
use std::path::PathBuf;
use std::process::Command;
use std::sync::OnceLock;
use std::sync::atomic::{AtomicIsize, Ordering};
use windows::Win32::Foundation::{HMODULE, HWND, LPARAM, WPARAM};
use windows::Win32::System::Diagnostics::Debug::{IMAGE_DIRECTORY_ENTRY_IAT, IMAGE_NT_HEADERS64};
use windows::Win32::System::LibraryLoader::{
    GetModuleHandleW, GetProcAddress, LOAD_LIBRARY_SEARCH_APPLICATION_DIR, LOAD_LIBRARY_SEARCH_SYSTEM32, LoadLibraryExW,
};
use windows::Win32::System::Memory::{PAGE_READWRITE, VirtualProtect};
use windows::Win32::System::SystemInformation::GetSystemDirectoryW;
use windows::Win32::System::SystemServices::IMAGE_DOS_HEADER;
use windows::Win32::UI::WindowsAndMessaging::{PostMessageW, WM_CLOSE};
use windows::core::{HSTRING, PCSTR, PCWSTR, s, w};

/// Only release builds carry the key that updates are checked against.
const KEY: Option<&str> = option_env!("NETMET_UPDATE_KEY");
/// Only set in the automatic test, which installs the update without asking.
const TEST_FEED: Option<&str> = option_env!("NETMET_FEED_URL");
const FEED: &str = "https://github.com/rensda/NetMet/releases/latest/download/appcast-windows.xml";
const DAY: c_int = 24 * 60 * 60;
/// WINSPARKLE_RETURN_ERROR in winsparkle.h.
const ERROR: c_int = -1;

/// The main window, which WinSparkle's threads ask to close.
static WINDOW: AtomicIsize = AtomicIsize::new(0);
static LIBRARY: OnceLock<usize> = OnceLock::new();

/// HttpQueryInfoA of Windows, which WinSparkle asks for the headers of a download.
type QueryInfo = unsafe extern "system" fn(*mut c_void, u32, *mut c_void, *mut u32, *mut u32) -> i32;
static QUERY_INFO: OnceLock<QueryInfo> = OnceLock::new();
/// From wininet.h.
const HTTP_QUERY_CONTENT_DISPOSITION: u32 = 47;
const FILE_NAME: &[u8] = b"filename=NetMet.msi\0";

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
    if !name_downloads(library) {
        return false;
    }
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
    // Without it, WinSparkle would hand the arguments from the feed to the installer.
    if call!("set_user_run_installer_callback", fn(unsafe extern "C" fn(*const u16) -> c_int), run_installer).is_none() {
        return false;
    }
    call!("init", fn(),);
    if TEST_FEED.is_some() {
        call!("check_update_with_ui_and_install", fn(),);
    }
    true
}

/// WinSparkle 0.9.4 saves a download under the name that the server sends, "..\\" included, and only then checks its
/// signature. A server could so put a file wherever the user may write, for example among the programs that start with
/// Windows. There is no setting against it, so NetMet answers when WinSparkle asks for the name.
/// Returns false if that is not possible, and then there must be no updates.
fn name_downloads(library: HMODULE) -> bool {
    // SAFETY: Windows has loaded the library, so its headers are valid, and so is its table of imported functions, whose
    // entries are as large as a pointer. None of its functions has been called yet, so nobody else uses the table.
    unsafe {
        let Ok(original) = GetModuleHandleW(w!("wininet.dll")).map(|wininet| GetProcAddress(wininet, s!("HttpQueryInfoA"))) else {
            return false;
        };
        let Some(original) = original else { return false };
        let base = library.0.cast::<u8>();
        let headers = base.add((*base.cast::<IMAGE_DOS_HEADER>()).e_lfanew as usize).cast::<IMAGE_NT_HEADERS64>();
        let table = (*headers).OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IAT.0 as usize];
        let entries = base.add(table.VirtualAddress as usize).cast::<usize>();
        let count = table.Size as usize / size_of::<usize>();
        let Some(entry) = (0..count).map(|index| entries.add(index)).find(|entry| **entry == original as usize) else { return false };
        let _ = QUERY_INFO.set(std::mem::transmute::<unsafe extern "system" fn() -> isize, QueryInfo>(original));

        let mut protection = Default::default();
        if VirtualProtect(entry.cast(), size_of::<usize>(), PAGE_READWRITE, &mut protection).is_err() {
            return false;
        }
        *entry = query_info as *const () as usize;
        let _ = VirtualProtect(entry.cast(), size_of::<usize>(), protection, &mut protection);
    }
    true
}

/// Stands in for HttpQueryInfoA inside WinSparkle.
unsafe extern "system" fn query_info(request: *mut c_void, level: u32, buffer: *mut c_void, length: *mut u32, index: *mut u32) -> i32 {
    if level != HTTP_QUERY_CONTENT_DISPOSITION {
        // SAFETY: Passes on what WinSparkle sent. The function is set before this one gets called.
        return QUERY_INFO.get().map_or(0, |original| unsafe { original(request, level, buffer, length, index) });
    }
    // SAFETY: As for the function of Windows, `length` says how large `buffer` is.
    unsafe {
        if buffer.is_null() || length.is_null() || (*length as usize) < FILE_NAME.len() {
            return 0;
        }
        buffer.cast::<u8>().copy_from_nonoverlapping(FILE_NAME.as_ptr(), FILE_NAME.len());
        *length = FILE_NAME.len() as u32 - 1;
    }
    1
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

/// Installs the downloaded file, whose signature WinSparkle has checked. The signature does not cover the feed, so
/// its installerArguments must not count: msiexec would take a TRANSFORMS= from there and run foreign code.
/// After a 1, WinSparkle asks NetMet to quit through `shut_down`. After an error, it tells the user.
unsafe extern "C" fn run_installer(file: *const u16) -> c_int {
    // SAFETY: WinSparkle passes a path that ends with a zero and stays valid during the call.
    let file = unsafe { OsString::from_wide(PCWSTR(file).as_wide()) };
    match installer(file).map(|mut installer| installer.spawn()) {
        Some(Ok(_)) => 1,
        _ => ERROR,
    }
}

/// None if the path could end its quotation marks early. The name of its folder depends on the user.
fn installer(file: OsString) -> Option<Command> {
    if file.is_empty() || file.to_string_lossy().contains('"') {
        return None;
    }
    let mut folder = [0; 260];
    // SAFETY: The buffer is valid. The length is 0 after an error and larger than the buffer if that is too small.
    let length = unsafe { GetSystemDirectoryW(Some(&mut folder)) } as usize;
    let folder = PathBuf::from(OsString::from_wide(folder.get(..length).filter(|folder| !folder.is_empty())?));
    let mut quoted = OsString::from("\"");
    quoted.push(file);
    quoted.push("\"");
    let mut command = Command::new(folder.join("msiexec.exe"));
    // "/passive" installs without questions and shows the progress.
    command.arg("/i").raw_arg(quoted).args(["/passive", "/norestart"]);
    Some(command)
}

extern "C" fn shut_down() {
    let window = HWND(WINDOW.load(Ordering::Acquire) as *mut _);
    // SAFETY: Posting is allowed from any thread, also to a window that is gone.
    let _ = unsafe { PostMessageW(Some(window), WM_CLOSE, WPARAM(0), LPARAM(0)) };
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_installer_is_the_one_of_windows_with_fixed_arguments() {
        let command = installer(r"C:\Users\A B\Update\NetMet.msi".into()).unwrap();
        let program = command.get_program().to_string_lossy().to_lowercase();
        assert!(program.contains(r":\") && program.ends_with(r"\system32\msiexec.exe"), "{program}");
        let arguments: Vec<_> = command.get_args().map(|argument| argument.to_string_lossy()).collect();
        assert_eq!(arguments, ["/i", r#""C:\Users\A B\Update\NetMet.msi""#, "/passive", "/norestart"]);
    }

    #[test]
    fn the_server_does_not_choose_the_file_name() {
        let mut buffer = [0xFF_u8; 512];
        let mut length = buffer.len() as u32;
        let mut ask = |length: &mut u32| {
            // SAFETY: The buffer is as large as `length` says. The request does not matter for this header.
            unsafe {
                query_info(std::ptr::null_mut(), HTTP_QUERY_CONTENT_DISPOSITION, buffer.as_mut_ptr().cast(), length, std::ptr::null_mut())
            }
        };
        assert_eq!(ask(&mut length), 1);
        assert_eq!(ask(&mut 19), 0, "too small");
        assert_eq!(&buffer[..length as usize + 1], FILE_NAME);
    }

    #[test]
    fn a_file_name_cannot_add_arguments() {
        assert!(installer(r#"C:\a.msi" TRANSFORMS="b.mst"#.into()).is_none());
        assert!(installer("".into()).is_none());
    }
}
