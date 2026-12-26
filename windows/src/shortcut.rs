//! The keys that switch the overlay on and off in every program, and the small window to choose them.

use crate::look::SETTINGS;
use crate::with_app;
use std::cell::Cell;
use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Gdi::*;
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::System::SystemServices::{SS_CENTER, SS_NOPREFIX};
use windows::Win32::UI::HiDpi::{AdjustWindowRectExForDpi, GetDpiForWindow, SystemParametersInfoForDpi};
use windows::Win32::UI::Input::KeyboardAndMouse::*;
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::{HSTRING, PCWSTR, Result, w};
use windows_registry::CURRENT_USER;

const CLASS: PCWSTR = w!("NetMetShortcut");
const SHORTCUT: &str = "overlayShortcut";
/// Tells this hot key from others of the same window. There are none so far.
const ID: i32 = 1;
const HINT: &str = "Gewünschte Tasten drücken und loslassen. Sie gelten in allen Programmen.\nEntf entfernt die Tastenkombination, Esc schließt das Fenster.";

thread_local! {
    /// The window to choose the keys while it is open.
    static WINDOW: Cell<HWND> = const { Cell::new(HWND(std::ptr::null_mut())) };
    /// Pressed in it, but not released yet.
    static PRESSED: Cell<Option<Shortcut>> = const { Cell::new(None) };
}

#[derive(Clone, Copy, Debug, PartialEq)]
struct Shortcut {
    modifiers: HOT_KEY_MODIFIERS,
    key: VIRTUAL_KEY,
}

/// The chosen keys and whether Windows reports them to NetMet.
pub struct Hotkey {
    window: HWND,
    shortcut: Option<Shortcut>,
    works: bool,
}

pub fn register(instance: HINSTANCE) -> Result<()> {
    // SAFETY: Plain calls with valid arguments.
    unsafe {
        RegisterClassW(&WNDCLASSW {
            hInstance: instance,
            lpszClassName: CLASS,
            lpfnWndProc: Some(procedure),
            hCursor: LoadCursorW(None, IDC_ARROW)?,
            hbrBackground: GetSysColorBrush(COLOR_BTNFACE),
            ..Default::default()
        });
    }
    Ok(())
}

impl Shortcut {
    /// Explains in German why other keys are not possible.
    fn new(modifiers: HOT_KEY_MODIFIERS, key: VIRTUAL_KEY, layout: HKL) -> std::result::Result<Self, String> {
        if key == VK_F12 {
            return Err("F12 ist in Windows für die Fehlersuche reserviert.".into());
        }
        let is_function_key = (VK_F1.0..=VK_F24.0).contains(&key.0);
        if !is_function_key && !modifiers.contains(MOD_CONTROL) && !modifiers.contains(MOD_ALT) {
            return Err("Bitte mit Strg oder Alt kombinieren. Nur Funktionstasten gehen allein.".into());
        }
        // AltGr is Ctrl and Alt for Windows.
        if modifiers.contains(MOD_CONTROL | MOD_ALT)
            && let Some(character) = character(modifiers, key, layout)
        {
            return Err(format!("Damit wird das Zeichen {character} getippt (AltGr). Bitte andere Tasten wählen."));
        }
        Ok(Self { modifiers, key })
    }

    fn from_number(number: u32) -> Option<Self> {
        let (modifiers, key) = (HOT_KEY_MODIFIERS(number >> 16), VIRTUAL_KEY(number as u16));
        let known = (MOD_CONTROL | MOD_ALT | MOD_SHIFT).contains(modifiers);
        // The layout does not matter for keys that were chosen before.
        (known && key.0 != 0).then_some(Self { modifiers, key })
    }

    fn number(self) -> u32 {
        self.modifiers.0 << 16 | u32::from(self.key.0)
    }

    fn title(self) -> String {
        let names = [(MOD_CONTROL, "Strg+"), (MOD_ALT, "Alt+"), (MOD_SHIFT, "Umschalt+")];
        let modifiers = names.iter().filter(|(modifier, _)| self.modifiers.contains(*modifier)).map(|(_, name)| *name);
        modifiers.chain([key_name(self.key).as_str()]).collect()
    }
}

/// As Windows calls the key in the current keyboard layout.
fn key_name(key: VIRTUAL_KEY) -> String {
    // SAFETY: Plain calls. The buffer brings its length.
    unsafe {
        let code = MapVirtualKeyW(key.0.into(), MAPVK_VK_TO_VSC_EX);
        // Keys that the number pad has as well, such as the arrows.
        let is_extended = code >> 8 != 0 || (VK_PRIOR.0..=VK_DOWN.0).contains(&key.0) || [VK_INSERT, VK_DELETE].contains(&key);
        let mut name = [0; 64];
        let length = GetKeyNameTextW(((code & 0xFF) << 16 | u32::from(is_extended) << 24) as i32, &mut name);
        if length > 0 { String::from_utf16_lossy(&name[..length as usize]) } else { format!("Taste {}", key.0) }
    }
}

/// What the keys type.
fn character(modifiers: HOT_KEY_MODIFIERS, key: VIRTUAL_KEY, layout: HKL) -> Option<char> {
    let mut state = [0; 256];
    for (modifier, key) in [(MOD_CONTROL, VK_CONTROL), (MOD_ALT, VK_MENU), (MOD_SHIFT, VK_SHIFT)] {
        if modifiers.contains(modifier) {
            state[key.0 as usize] = 0x80;
        }
    }
    let mut buffer = [0; 8];
    /// Leaves accents alone that the user is just typing.
    const KEEP_STATE: u32 = 4;
    // SAFETY: Both arrays are valid, and the buffer brings its length.
    let length = unsafe {
        let code = MapVirtualKeyExW(key.0.into(), MAPVK_VK_TO_VSC, Some(layout));
        ToUnicodeEx(key.0.into(), code, &state, &mut buffer, KEEP_STATE, Some(layout))
    };
    // Accents have a negative length.
    let character = char::decode_utf16(buffer).next()?.ok()?;
    (length != 0 && !character.is_control()).then_some(character)
}

impl Hotkey {
    pub fn load(window: HWND) -> Self {
        let number = CURRENT_USER.open(SETTINGS).and_then(|key| key.get_u32(SHORTCUT)).ok();
        let mut hotkey = Self { window, shortcut: number.and_then(Shortcut::from_number), works: false };
        hotkey.works = hotkey.start();
        hotkey
    }

    /// False if another program already has the keys.
    fn start(&self) -> bool {
        let Some(Shortcut { modifiers, key }) = self.shortcut else { return false };
        // SAFETY: The window belongs to this thread.
        unsafe { RegisterHotKey(Some(self.window), ID, modifiers | MOD_NOREPEAT, key.0.into()) }.is_ok()
    }

    fn stop(&self) {
        // SAFETY: The window belongs to this thread. It fails if no keys are registered.
        let _ = unsafe { UnregisterHotKey(Some(self.window), ID) };
    }

    /// Keeps the old keys and returns false if another program already has the new ones.
    fn choose(&mut self, shortcut: Option<Shortcut>) -> bool {
        self.stop();
        let old = std::mem::replace(&mut self.shortcut, shortcut);
        self.works = self.start();
        if shortcut.is_some() && !self.works {
            self.shortcut = old;
            self.works = self.start();
            return false;
        }
        // If the registry refuses, the setting still holds until NetMet quits.
        let _ = CURRENT_USER.create(SETTINGS).and_then(|key| match shortcut {
            Some(shortcut) => key.set_u32(SHORTCUT, shortcut.number()),
            None => key.remove_value(SHORTCUT),
        });
        true
    }

    /// For the menu.
    pub fn title(&self) -> String {
        match self.shortcut {
            None => "Tastenkombination festlegen …".into(),
            Some(shortcut) if self.works => format!("Tastenkombination: {} …", shortcut.title()),
            Some(shortcut) => format!("Tastenkombination: {} (nicht verfügbar) …", shortcut.title()),
        }
    }
}

// MARK: Window

pub fn open(_: HWND) {
    let open = WINDOW.get();
    if open.is_invalid() {
        let _ = create();
    } else {
        // SAFETY: Plain call.
        let _ = unsafe { SetForegroundWindow(open) };
    }
}

fn create() -> Result<()> {
    // SAFETY: Plain calls with valid arguments. Both windows belong to this thread.
    unsafe {
        let instance = Some(GetModuleHandleW(None)?.into());
        let mut mouse = POINT::default();
        let _ = GetCursorPos(&mut mouse);
        let (style, extended) = (WS_POPUP | WS_CAPTION | WS_SYSMENU, WS_EX_TOPMOST | WS_EX_TOOLWINDOW);
        let title = w!("Tastenkombination für das Overlay");
        let window = CreateWindowExW(extended, CLASS, title, style, mouse.x, mouse.y, 0, 0, None, None, instance, None)?;
        WINDOW.set(window);

        let dpi = GetDpiForWindow(window).max(96);
        let pixels = |units: i32| units * dpi as i32 / 96;
        let (width, height, margin) = (pixels(440), pixels(116), pixels(14));
        let label_style = WS_CHILD | WS_VISIBLE | WINDOW_STYLE(SS_CENTER.0 | SS_NOPREFIX.0);
        let (inner_width, inner_height) = (width - 2 * margin, height - 2 * margin);
        let label = CreateWindowExW(
            Default::default(),
            w!("STATIC"),
            None,
            label_style,
            margin,
            margin,
            inner_width,
            inner_height,
            Some(window),
            None,
            instance,
            None,
        )
        .inspect_err(|_| {
            let _ = DestroyWindow(window);
        })?;
        let mut metrics = NONCLIENTMETRICSW { cbSize: size_of::<NONCLIENTMETRICSW>() as u32, ..Default::default() };
        if SystemParametersInfoForDpi(SPI_GETNONCLIENTMETRICS.0, metrics.cbSize, Some((&raw mut metrics).cast()), 0, dpi).is_ok() {
            let font = CreateFontIndirectW(&metrics.lfMessageFont);
            SendMessageW(label, WM_SETFONT, Some(WPARAM(font.0 as usize)), None);
        }
        show_chosen(HINT);

        let mut area = RECT { left: 0, top: 0, right: width, bottom: height };
        AdjustWindowRectExForDpi(&mut area, style, false, extended, dpi)?;
        let size = (area.right - area.left, area.bottom - area.top);
        let screen = crate::overlay::screen((mouse.x, mouse.y), (1, 1));
        let (x, y) = crate::overlay::clamp((mouse.x - size.0 / 2, mouse.y + pixels(16)), size, screen);
        SetWindowPos(window, Some(HWND_TOPMOST), x, y, size.0, size.1, SWP_SHOWWINDOW)?;
        let _ = SetForegroundWindow(window);
    }
    Ok(())
}

fn label() -> Option<HWND> {
    // SAFETY: Plain call.
    unsafe { FindWindowExW(Some(WINDOW.get()), None, w!("STATIC"), None) }.ok()
}

fn show(keys: &str, text: &str) {
    if let Some(label) = label() {
        // SAFETY: The window belongs to this thread.
        let _ = unsafe { SetWindowTextW(label, &HSTRING::from(format!("{keys}\n\n{text}"))) };
    }
}

/// Shows the keys that are in use now.
fn show_chosen(text: &str) {
    let shortcut = with_app(|app| app.hotkey.shortcut).flatten();
    show(&shortcut.map_or("Keine Tastenkombination".into(), Shortcut::title), text);
}

fn choose(shortcut: Option<Shortcut>) {
    match with_app(|app| app.hotkey.choose(shortcut)) {
        Some(true) if shortcut.is_some() => show_chosen(&format!("Gespeichert. {HINT}")),
        Some(true) => show_chosen(HINT),
        _ => show_chosen("Diese Tasten nutzt schon ein anderes Programm. Bitte andere wählen."),
    }
}

fn press(window: HWND, key: VIRTUAL_KEY) {
    // SAFETY: Plain call.
    let is_down = |key: VIRTUAL_KEY| unsafe { GetKeyState(key.0.into()) } < 0;
    let modifiers = [(VK_CONTROL, MOD_CONTROL), (VK_MENU, MOD_ALT), (VK_SHIFT, MOD_SHIFT)]
        .into_iter()
        .filter(|(key, _)| is_down(*key))
        .fold(HOT_KEY_MODIFIERS(0), |all, (_, modifier)| all | modifier);
    let is_alone = modifiers.0 == 0;
    match key {
        VK_SHIFT | VK_CONTROL | VK_MENU | VK_LWIN | VK_RWIN | VK_CAPITAL | VK_NUMLOCK | VK_SCROLL => {}
        VK_ESCAPE if is_alone => {
            // SAFETY: The window belongs to this thread.
            let _ = unsafe { DestroyWindow(window) };
        }
        VK_DELETE | VK_BACK if is_alone => choose(None),
        // SAFETY: Plain call.
        _ => match Shortcut::new(modifiers, key, unsafe { GetKeyboardLayout(0) }) {
            // They only count once released. Otherwise holding them would switch the overlay right away.
            Ok(shortcut) => {
                PRESSED.set(Some(shortcut));
                show(&shortcut.title(), HINT);
            }
            Err(reason) => {
                PRESSED.set(None);
                show_chosen(&reason);
            }
        },
    }
}

unsafe extern "system" fn procedure(window: HWND, message: u32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    let key = VIRTUAL_KEY(wparam.0 as u16);
    match message {
        // Alt+F4 closes the window as usual.
        WM_KEYDOWN | WM_SYSKEYDOWN if message == WM_KEYDOWN || key != VK_F4 => {
            let is_repeated = lparam.0 >> 30 & 1 != 0;
            if !is_repeated {
                press(window, key);
            }
        }
        WM_KEYUP | WM_SYSKEYUP => {
            if let Some(shortcut) = PRESSED.take() {
                choose(Some(shortcut));
            }
        }
        // Windows would beep because there is no menu for these keys.
        WM_SYSCHAR => {}
        WM_DESTROY => {
            if let Some(label) = label() {
                // SAFETY: The font was made for this window, which is about to go. Windows ignores a missing one.
                unsafe {
                    let font = SendMessageW(label, WM_GETFONT, None, None);
                    let _ = DeleteObject(HGDIOBJ(font.0 as *mut _));
                }
            }
            PRESSED.set(None);
            WINDOW.set(HWND::default());
        }
        // SAFETY: Passes on what Windows sent.
        _ => return unsafe { DefWindowProcW(window, message, wparam, lparam) },
    }
    LRESULT(0)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn german() -> HKL {
        // SAFETY: Plain call. The layout comes with every Windows.
        unsafe { LoadKeyboardLayoutW(w!("00000407"), KLF_NOTELLSHELL) }.unwrap()
    }

    #[test]
    fn letters_need_ctrl_or_alt() {
        let new = |modifiers, key| Shortcut::new(modifiers, key, german());
        assert!(new(MOD_CONTROL, VK_O).is_ok());
        assert!(new(MOD_ALT | MOD_SHIFT, VK_O).is_ok());
        assert!(new(HOT_KEY_MODIFIERS(0), VK_F9).is_ok());
        assert!(new(HOT_KEY_MODIFIERS(0), VK_O).is_err());
        assert!(new(MOD_SHIFT, VK_O).is_err());
        assert!(new(MOD_CONTROL, VK_F12).is_err());
    }

    #[test]
    fn characters_with_alt_gr_can_still_be_typed() {
        assert_eq!(character(MOD_CONTROL | MOD_ALT, VK_Q, german()), Some('@'));
        assert!(Shortcut::new(MOD_CONTROL | MOD_ALT, VK_Q, german()).is_err_and(|reason| reason.contains('@')));
        assert!(Shortcut::new(MOD_CONTROL | MOD_ALT, VK_O, german()).is_ok());
    }

    #[test]
    fn shortcuts_survive_the_registry() {
        let shortcut = Shortcut { modifiers: MOD_CONTROL | MOD_SHIFT, key: VK_F9 };
        assert_eq!(shortcut.number(), 0x60078);
        assert_eq!(Shortcut::from_number(0x60078), Some(shortcut));
        assert_eq!(Shortcut::from_number(0x60000), None, "no key");
        assert_eq!(Shortcut::from_number(0x100078), None, "unknown modifier");
    }

    #[test]
    fn keys_have_names() {
        assert_eq!(Shortcut { modifiers: MOD_CONTROL | MOD_ALT | MOD_SHIFT, key: VK_F9 }.title(), "Strg+Alt+Umschalt+F9");
        assert_eq!(Shortcut { modifiers: MOD_CONTROL, key: VK_O }.title(), "Strg+O");
        assert_ne!(key_name(VK_LEFT), key_name(VK_NUMPAD4));
    }
}
