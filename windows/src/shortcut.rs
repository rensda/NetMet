//! The keys that switch the overlay on and off in every program, and the small window to choose them.

use crate::look::SETTINGS;
use crate::with_app;
use std::cell::{Cell, RefCell};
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
const STYLE: WINDOW_STYLE = WINDOW_STYLE(WS_POPUP.0 | WS_CAPTION.0 | WS_SYSMENU.0);
const EXTENDED_STYLE: WINDOW_EX_STYLE = WINDOW_EX_STYLE(WS_EX_TOPMOST.0 | WS_EX_TOOLWINDOW.0);
const HINT: &str = "Tasten drücken und loslassen. Entf entfernt sie, Esc bricht ab.";

thread_local! {
    /// The window to choose the keys while it is open.
    static WINDOW: Cell<HWND> = const { Cell::new(HWND(std::ptr::null_mut())) };
    static RECORDER: RefCell<Option<Recorder>> = const { RefCell::new(None) };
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
    /// Any other key is needed for typing.
    fn is_usable(modifiers: HOT_KEY_MODIFIERS, key: VIRTUAL_KEY) -> bool {
        (VK_F1.0..=VK_F24.0).contains(&key.0) || modifiers.contains(MOD_CONTROL) || modifiers.contains(MOD_ALT)
    }

    /// Explains in German why other keys are not possible.
    fn new(modifiers: HOT_KEY_MODIFIERS, key: VIRTUAL_KEY, layout: HKL) -> std::result::Result<Self, String> {
        if key == VK_F12 {
            return Err("F12 ist in Windows für die Fehlersuche reserviert.".into());
        }
        if !Self::is_usable(modifiers, key) {
            return Err("Bitte Strg oder Alt dazunehmen oder eine Funktionstaste wählen.".into());
        }
        // AltGr is Ctrl and Alt for Windows.
        if modifiers.contains(MOD_CONTROL | MOD_ALT)
            && let Some(character) = character(modifiers, key, layout)
        {
            return Err(format!("Damit wird {character} getippt (AltGr). Bitte andere Tasten wählen."));
        }
        Ok(Self { modifiers, key })
    }

    fn from_number(number: u32) -> Option<Self> {
        let (modifiers, key) = (HOT_KEY_MODIFIERS(number >> 16), VIRTUAL_KEY(number as u16));
        let known = (MOD_CONTROL | MOD_ALT | MOD_SHIFT).contains(modifiers);
        // The layout does not matter for keys that were chosen before.
        (known && key.0 != 0 && Self::is_usable(modifiers, key)).then_some(Self { modifiers, key })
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

    /// While new keys are recorded, the old ones must reach the window and leave the overlay alone.
    fn pause(&self) {
        self.stop();
    }

    fn resume(&mut self) {
        self.stop();
        self.works = self.start();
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

    /// The chosen keys, such as "Strg+Umschalt+F9".
    pub fn keys(&self) -> Option<String> {
        let title = self.shortcut?.title();
        Some(if self.works { title } else { format!("{title} (nicht verfügbar)") })
    }

    /// For the menu.
    pub fn title(&self) -> String {
        self.keys().map_or("Tastenkombination festlegen …".into(), |keys| format!("Tastenkombination: {keys} …"))
    }
}

// MARK: Recorder

/// Takes new keys from the keyboard messages of any window that has the focus. The old keys do nothing meanwhile, so
/// `cancel` has to follow when the window closes or loses the focus.
pub struct Recorder {
    /// The keys that are held, otherwise the chosen ones.
    pub keys: Option<String>,
    /// What to do, or what was wrong.
    pub hint: String,
    /// Pressed, but not released yet.
    pressed: Option<Shortcut>,
}

#[derive(Debug, PartialEq)]
pub enum Reaction {
    /// The message is for the window.
    Ignored,
    /// `keys` and `hint` may have changed.
    Handled,
    /// The keys were saved or removed and work from now on. The recorder can go or take others.
    Chosen,
    /// The user has pressed Escape. The old keys work again.
    Done,
}

impl Recorder {
    pub fn new(hotkey: &Hotkey) -> Self {
        hotkey.pause();
        Self { keys: hotkey.keys(), hint: HINT.into(), pressed: None }
    }

    /// Leaves everything as it was, or as it was chosen last. Does no harm if the recorder is done.
    pub fn cancel(&mut self, hotkey: &mut Hotkey) {
        self.pressed = None;
        hotkey.resume();
        self.keys = hotkey.keys();
    }

    pub fn handle(&mut self, hotkey: &mut Hotkey, message: u32, wparam: WPARAM, lparam: LPARAM) -> Reaction {
        let key = VIRTUAL_KEY(wparam.0 as u16);
        match message {
            // Closes the window as usual.
            WM_SYSKEYDOWN if key == VK_F4 => return Reaction::Ignored,
            WM_KEYDOWN | WM_SYSKEYDOWN => {
                let is_repeated = lparam.0 >> 30 & 1 != 0;
                if !is_repeated {
                    // SAFETY: Plain call.
                    let is_down = |key: VIRTUAL_KEY| unsafe { GetKeyState(key.0.into()) } < 0;
                    let modifiers = [(VK_CONTROL, MOD_CONTROL), (VK_MENU, MOD_ALT), (VK_SHIFT, MOD_SHIFT)]
                        .into_iter()
                        .filter(|(key, _)| is_down(*key))
                        .fold(HOT_KEY_MODIFIERS(0), |all, (_, modifier)| all | modifier);
                    return self.press(hotkey, modifiers, key);
                }
            }
            WM_KEYUP | WM_SYSKEYUP => {
                if let Some(shortcut) = self.pressed.take() {
                    return self.choose(hotkey, Some(shortcut));
                }
            }
            // Windows would beep because nothing takes these characters.
            WM_CHAR | WM_SYSCHAR => {}
            _ => return Reaction::Ignored,
        }
        Reaction::Handled
    }

    fn press(&mut self, hotkey: &mut Hotkey, modifiers: HOT_KEY_MODIFIERS, key: VIRTUAL_KEY) -> Reaction {
        let is_alone = modifiers.0 == 0;
        match key {
            VK_SHIFT | VK_CONTROL | VK_MENU | VK_LWIN | VK_RWIN | VK_CAPITAL | VK_NUMLOCK | VK_SCROLL => {}
            VK_ESCAPE if is_alone => {
                self.cancel(hotkey);
                return Reaction::Done;
            }
            VK_DELETE | VK_BACK if is_alone => return self.choose(hotkey, None),
            // SAFETY: Plain call.
            _ => match Shortcut::new(modifiers, key, unsafe { GetKeyboardLayout(0) }) {
                // They only count once released. Otherwise holding them would switch the overlay right away.
                Ok(shortcut) => {
                    self.pressed = Some(shortcut);
                    (self.keys, self.hint) = (Some(shortcut.title()), HINT.into());
                }
                Err(reason) => {
                    self.pressed = None;
                    (self.keys, self.hint) = (hotkey.keys(), reason);
                }
            },
        }
        Reaction::Handled
    }

    fn choose(&mut self, hotkey: &mut Hotkey, shortcut: Option<Shortcut>) -> Reaction {
        self.pressed = None;
        let is_chosen = hotkey.choose(shortcut);
        self.keys = hotkey.keys();
        self.hint = match shortcut {
            _ if !is_chosen => "Diese Tasten nutzt schon ein anderes Programm.",
            Some(_) => "Gespeichert. Gilt in allen Programmen.",
            None => "Entfernt.",
        }
        .into();
        if !is_chosen {
            hotkey.pause();
            return Reaction::Handled;
        }
        Reaction::Chosen
    }
}

// MARK: Window

pub fn is_open() -> bool {
    !WINDOW.get().is_invalid()
}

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
        let title = w!("Tastenkombination für das Overlay");
        let window = CreateWindowExW(EXTENDED_STYLE, CLASS, title, STYLE, mouse.x, mouse.y, 0, 0, None, None, instance, None)?;
        WINDOW.set(window);

        let dpi = GetDpiForWindow(window).max(96);
        let label_style = WS_CHILD | WS_VISIBLE | WINDOW_STYLE(SS_CENTER.0 | SS_NOPREFIX.0);
        let label = CreateWindowExW(Default::default(), w!("STATIC"), None, label_style, 0, 0, 0, 0, Some(window), None, instance, None)
            .inspect_err(|_| {
                let _ = DestroyWindow(window);
            })?;
        let size = arrange(label, dpi)?;
        // In case the window does not get the focus.
        start();
        cancel();

        let screen = crate::overlay::screen((mouse.x, mouse.y), (1, 1));
        let (x, y) = crate::overlay::clamp((mouse.x - size.0 / 2, mouse.y + dpi as i32 / 6), size, screen);
        SetWindowPos(window, Some(HWND_TOPMOST), x, y, size.0, size.1, SWP_SHOWWINDOW)?;
        let _ = SetForegroundWindow(window);
    }
    Ok(())
}

/// Fits the label and its font to the scale of the screen. Returns how large the window has to be.
fn arrange(label: HWND, dpi: u32) -> Result<(i32, i32)> {
    let pixels = |units: i32| units * dpi as i32 / 96;
    let (width, height, margin) = (pixels(440), pixels(80), pixels(14));
    // SAFETY: Plain calls with valid arguments. The label belongs to this thread.
    unsafe {
        MoveWindow(label, margin, margin, width - 2 * margin, height - 2 * margin, true)?;
        let mut metrics = NONCLIENTMETRICSW { cbSize: size_of::<NONCLIENTMETRICSW>() as u32, ..Default::default() };
        if SystemParametersInfoForDpi(SPI_GETNONCLIENTMETRICS.0, metrics.cbSize, Some((&raw mut metrics).cast()), 0, dpi).is_ok() {
            let old = SendMessageW(label, WM_GETFONT, None, None);
            let font = CreateFontIndirectW(&metrics.lfMessageFont);
            SendMessageW(label, WM_SETFONT, Some(WPARAM(font.0 as usize)), Some(LPARAM(1)));
            // Windows ignores a missing one.
            let _ = DeleteObject(HGDIOBJ(old.0 as *mut _));
        }
        let mut area = RECT { left: 0, top: 0, right: width, bottom: height };
        AdjustWindowRectExForDpi(&mut area, STYLE, false, EXTENDED_STYLE, dpi)?;
        Ok((area.right - area.left, area.bottom - area.top))
    }
}

fn label() -> Option<HWND> {
    // SAFETY: Plain call.
    unsafe { FindWindowExW(Some(WINDOW.get()), None, w!("STATIC"), None) }.ok()
}

fn show() {
    let text = RECORDER.with_borrow(|recorder| {
        recorder.as_ref().map(|recorder| format!("{}\n\n{}", recorder.keys.as_deref().unwrap_or("Keine Tastenkombination"), recorder.hint))
    });
    if let Some((label, text)) = label().zip(text) {
        // SAFETY: The window belongs to this thread.
        let _ = unsafe { SetWindowTextW(label, &HSTRING::from(text)) };
    }
}

fn start() {
    RECORDER.set(with_app(|app| Recorder::new(&app.hotkey)));
    show();
}

fn cancel() {
    RECORDER.with_borrow_mut(|recorder| recorder.as_mut().and_then(|recorder| with_app(|app| recorder.cancel(&mut app.hotkey))));
    show();
}

fn record(message: u32, wparam: WPARAM, lparam: LPARAM) -> Reaction {
    RECORDER
        .with_borrow_mut(|recorder| {
            let recorder = recorder.as_mut()?;
            with_app(|app| recorder.handle(&mut app.hotkey, message, wparam, lparam))
        })
        .unwrap_or(Reaction::Ignored)
}

unsafe extern "system" fn procedure(window: HWND, message: u32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    match message {
        WM_KEYFIRST..=WM_KEYLAST => match record(message, wparam, lparam) {
            // SAFETY: Passes on what Windows sent.
            Reaction::Ignored => return unsafe { DefWindowProcW(window, message, wparam, lparam) },
            Reaction::Handled | Reaction::Chosen => show(),
            // SAFETY: The window belongs to this thread.
            Reaction::Done => drop(unsafe { DestroyWindow(window) }),
        },
        WM_SETFOCUS => start(),
        WM_KILLFOCUS => cancel(),
        WM_DPICHANGED => {
            if let Some(Ok((width, height))) = label().map(|label| arrange(label, wparam.0 as u32 & 0xFFFF)) {
                // SAFETY: The rectangle is valid while the message is handled. The window belongs to this thread.
                unsafe {
                    let RECT { left, top, .. } = *(lparam.0 as *const RECT);
                    let _ = SetWindowPos(window, None, left, top, width, height, SWP_NOZORDER | SWP_NOACTIVATE);
                }
            }
        }
        WM_DESTROY => {
            if let Some(label) = label() {
                // SAFETY: The font was made for this window, which is about to go. Windows ignores a missing one.
                unsafe {
                    let font = SendMessageW(label, WM_GETFONT, None, None);
                    let _ = DeleteObject(HGDIOBJ(font.0 as *mut _));
                }
            }
            RECORDER.set(None);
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
        assert_eq!(Shortcut::from_number(0x4F), None, "O could no longer be typed");
        assert_eq!(Shortcut::from_number(0x4004F), None, "nor could a capital O");
        assert!(Shortcut::from_number(0x78).is_some(), "F9");
    }

    #[test]
    fn keys_have_names() {
        assert_eq!(Shortcut { modifiers: MOD_CONTROL | MOD_ALT | MOD_SHIFT, key: VK_F9 }.title(), "Strg+Alt+Umschalt+F9");
        assert_eq!(Shortcut { modifiers: MOD_CONTROL, key: VK_O }.title(), "Strg+O");
        assert_ne!(key_name(VK_LEFT), key_name(VK_NUMPAD4));
    }

    #[test]
    fn the_recorder_explains_what_to_do() {
        let shortcut = Shortcut { modifiers: MOD_CONTROL | MOD_SHIFT, key: VK_F9 };
        let mut hotkey = Hotkey { window: HWND::default(), shortcut: Some(shortcut), works: true };
        let mut recorder = Recorder::new(&hotkey);
        assert_eq!(recorder.keys.as_deref(), Some("Strg+Umschalt+F9"));
        assert_eq!(recorder.press(&mut hotkey, HOT_KEY_MODIFIERS(0), VK_O), Reaction::Handled);
        assert!(recorder.hint.contains("Strg oder Alt"));

        recorder.press(&mut hotkey, MOD_CONTROL, VK_O);
        assert_eq!(recorder.keys.as_deref(), Some("Strg+O"));
        assert_eq!((recorder.hint.as_str(), hotkey.shortcut), (HINT, Some(shortcut)), "it only counts once released");
        assert_eq!(recorder.press(&mut hotkey, HOT_KEY_MODIFIERS(0), VK_ESCAPE), Reaction::Done);
        assert_eq!(recorder.handle(&mut hotkey, WM_SYSKEYDOWN, WPARAM(VK_F4.0.into()), LPARAM(0)), Reaction::Ignored);
        assert_eq!(recorder.handle(&mut hotkey, WM_PAINT, WPARAM(0), LPARAM(0)), Reaction::Ignored);
    }
}
