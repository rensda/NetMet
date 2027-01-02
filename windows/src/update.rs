//! Updates through WinSparkle, which checks the signature of every download.

use crate::language::is_english;
use std::ffi::{CString, OsString, c_char, c_int, c_void};
use std::os::windows::ffi::OsStringExt;
use std::os::windows::process::CommandExt;
use std::path::PathBuf;
use std::process::Command;
use std::sync::OnceLock;
use std::time::{SystemTime, UNIX_EPOCH};
use windows::Win32::Foundation::{ERROR_ACCESS_DISABLED_BY_POLICY, HMODULE, SetLastError};
use windows::Win32::System::Diagnostics::Debug::{IMAGE_DIRECTORY_ENTRY_IAT, IMAGE_NT_HEADERS64};
use windows::Win32::System::LibraryLoader::{
    GetModuleHandleW, GetProcAddress, LOAD_LIBRARY_SEARCH_APPLICATION_DIR, LOAD_LIBRARY_SEARCH_SYSTEM32, LoadLibraryExW,
};
use windows::Win32::System::Memory::{PAGE_READWRITE, VirtualProtect};
use windows::Win32::System::SystemInformation::GetSystemDirectoryW;
use windows::Win32::System::SystemServices::IMAGE_DOS_HEADER;
use windows::core::{HSTRING, PCSTR, PCWSTR, s, w};

/// Only release builds carry the key that updates are checked against.
const KEY: Option<&str> = option_env!("NETMET_UPDATE_KEY");
/// Only set in the automatic test, which installs the update without asking.
const TEST_FEED: Option<&str> = option_env!("NETMET_FEED_URL");
const FEED: &str = "https://github.com/rensda/NetMet/releases/latest/download/appcast-windows.xml";
/// In seconds.
const DAY: i64 = 24 * 60 * 60;
/// How long to wait, in seconds, before looking again whether a check is due.
pub const CHECK_INTERVAL: f64 = if TEST_FEED.is_some() { 10.0 } else { 3600.0 };
/// WINSPARKLE_RETURN_ERROR in winsparkle.h.
const ERROR: c_int = -1;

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
pub fn start() -> bool {
    let Some(key) = KEY.filter(|key| !key.is_empty()) else { return false };
    // SAFETY: Loads the DLL only from the folder of NetMet.exe, its own dependencies only from Windows.
    let library = unsafe { LoadLibraryExW(w!("WinSparkle.dll"), None, LOAD_LIBRARY_SEARCH_APPLICATION_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32) };
    let Ok(library) = library else { return false };
    if !guard(library) {
        return false;
    }
    let _ = LIBRARY.set(library.0 as usize);

    let key = CString::new(key).unwrap_or_default();
    if call!("set_eddsa_public_key", fn(*const c_char) -> c_int, key.as_ptr()) != Some(1) {
        return false;
    }
    let feed = CString::new(TEST_FEED.unwrap_or(FEED)).unwrap_or_default();
    let [company, app, version] = ["Rene Leitner", "NetMet", crate::VERSION].map(HSTRING::from);
    call!("set_appcast_url", fn(*const c_char), feed.as_ptr());
    call!("set_app_details", fn(*const u16, *const u16, *const u16), company.as_ptr(), app.as_ptr(), version.as_ptr());
    call!("set_registry_path", fn(*const c_char), c"Software\\NetMet\\WinSparkle".as_ptr());
    // It cannot change any more once WinSparkle runs, so another choice only counts after the next start.
    call!("set_lang", fn(*const c_char), if is_english() { c"en" } else { c"de" }.as_ptr());
    // `check_if_due` does that: after a single failed check, for example without a network, WinSparkle never tries again.
    call!("set_automatic_check_for_updates", fn(c_int), 0);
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

/// Puts NetMet between WinSparkle 0.9.4 and two functions of Windows, because there are no settings for that:
/// It saves a download under the name that the server sends, "..\\" included, and only then checks its signature. A server
/// could so put a file wherever the user may write, for example among the programs that start with Windows.
/// For an update without a download, it opens the link in the feed, which nobody has signed and which could name a program.
/// Returns false if that is not possible, and then there must be no updates.
fn guard(library: HMODULE) -> bool {
    // SAFETY: The replacements have the signatures of the functions they stand in for. No function of the library has been
    // called yet, so nobody else uses its table.
    unsafe {
        let Some(query) = replace(library, w!("wininet.dll"), s!("HttpQueryInfoA"), query_info as *const ()) else { return false };
        let _ = QUERY_INFO.set(std::mem::transmute::<unsafe extern "system" fn() -> isize, QueryInfo>(query));
        replace(library, w!("shell32.dll"), s!("ShellExecuteExW"), open as *const ()).is_some()
    }
}

/// Lets `library` call something else instead of a function that it imports. Returns that function.
///
/// # Safety
/// The library has to be loaded and its table not in use, and `replacement` needs the signature of the function.
unsafe fn replace(
    library: HMODULE,
    module: PCWSTR,
    function: PCSTR,
    replacement: *const (),
) -> Option<unsafe extern "system" fn() -> isize> {
    // SAFETY: Windows has loaded the library, so its headers are valid, and so is its table of imported functions, whose
    // entries are as large as a pointer.
    unsafe {
        let original = GetProcAddress(GetModuleHandleW(module).ok()?, function)?;
        let base = library.0.cast::<u8>();
        let headers = base.add((*base.cast::<IMAGE_DOS_HEADER>()).e_lfanew as usize).cast::<IMAGE_NT_HEADERS64>();
        let table = (*headers).OptionalHeader.DataDirectory[IMAGE_DIRECTORY_ENTRY_IAT.0 as usize];
        let entries = base.add(table.VirtualAddress as usize).cast::<usize>();
        let count = table.Size as usize / size_of::<usize>();
        let entry = (0..count).map(|index| entries.add(index)).find(|entry| **entry == original as usize)?;

        let mut protection = Default::default();
        VirtualProtect(entry.cast(), size_of::<usize>(), PAGE_READWRITE, &mut protection).ok()?;
        *entry = replacement as usize;
        let _ = VirtualProtect(entry.cast(), size_of::<usize>(), protection, &mut protection);
        Some(original)
    }
}

/// Stands in for ShellExecuteExW inside WinSparkle, which starts nothing that way but links: `run_installer` starts the
/// installer, and the feed of NetMet has no links. WinSparkle then says that it cannot open the link.
unsafe extern "system" fn open(_: *mut c_void) -> i32 {
    // SAFETY: Plain call.
    unsafe { SetLastError(ERROR_ACCESS_DISABLED_BY_POLICY) };
    0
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

/// Checks once a day, in the background. WinSparkle only remembers checks that worked, so others are soon repeated.
pub fn check_if_due() {
    let now = SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |time| time.as_secs() as i64);
    if is_due(call!("get_last_check_time", fn() -> i64,).unwrap_or(-1), now) {
        call!("check_update_without_ui", fn(),);
    }
}

/// `last` is -1 if there was no check yet. It can be in the future if the clock was wrong.
fn is_due(last: i64, now: i64) -> bool {
    !(last..last.saturating_add(DAY)).contains(&now)
}

pub fn check() {
    call!("check_update_with_ui", fn(),);
}

pub fn stop() {
    if LIBRARY.get().is_some() {
        call!("cleanup", fn(),);
    }
}

/// Installs the downloaded file, whose signature WinSparkle has checked. The signature does not cover the feed, so
/// its installerArguments must not count: msiexec would take a TRANSFORMS= from there and run foreign code.
/// After an error, WinSparkle tells the user. NetMet does not quit by itself: the package closes it once Windows really
/// installs, which it refuses while another installation runs.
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
    fn updates_are_due_once_a_day() {
        let now = 1_800_000_000;
        for (last, expected) in [(-1, true), (now, false), (now - DAY + 1, false), (now - DAY, true), (now + 60, true), (i64::MAX, true)] {
            assert_eq!(is_due(last, now), expected, "{last}");
        }
    }

    #[test]
    fn a_file_name_cannot_add_arguments() {
        assert!(installer(r#"C:\a.msi" TRANSFORMS="b.mst"#.into()).is_none());
        assert!(installer("".into()).is_none());
    }
}
