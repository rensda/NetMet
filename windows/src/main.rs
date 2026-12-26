//! NetMet for Windows 11: shows network throughput, disks, load, temperatures and power live in the taskbar.
#![windows_subsystem = "windows"]

mod canvas;
mod designs;
mod draw;
mod gpu;
mod icons;
mod look;
mod measure;
mod overlay;
mod preview;
mod segments;
mod sensors;
mod shortcut;
mod sources;
mod space;
mod startup;
mod taskbar;
mod update;

use draw::{Artist, Loads, Readings};
use gpu::{Gpu, GpuReader};
use icons::IconSet;
use look::{Choice, Colors, Design, Font, Graph, Layout, List, Look, Refresh, Section, Size, VideoMemoryUnit, Weight};
use measure::{BandwidthUnit, CpuMeter, Formatter, Memory, Power, RateHistory, RateMeter, TemperatureUnit, percent};
use overlay::Overlay;
use segments::{Drag, Order, Slot};
use sensors::Service;
use shortcut::Hotkey;
use std::cell::RefCell;
use std::collections::HashMap;
use std::time::Instant;
use taskbar::Taskbar;
use windows::Win32::Foundation::*;
use windows::Win32::Globalization::{GetLocaleInfoEx, LOCALE_SDECIMAL};
use windows::Win32::Graphics::Gdi::{DeleteObject, HBITMAP};
use windows::Win32::System::LibraryLoader::{GetModuleHandleW, GetProcAddress, LOAD_LIBRARY_SEARCH_SYSTEM32, LoadLibraryExW};
use windows::Win32::System::Threading::CreateMutexW;
use windows::Win32::UI::Accessibility::{HWINEVENTHOOK, SetWinEventHook, UnhookWinEvent};
use windows::Win32::UI::HiDpi::GetDpiForWindow;
use windows::Win32::UI::Input::KeyboardAndMouse::{ReleaseCapture, SetCapture};
use windows::Win32::UI::Shell::ShellExecuteW;
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::{HSTRING, PCSTR, PCWSTR, Result, w};
use windows_registry::CURRENT_USER;

pub const VERSION: &str = match option_env!("NETMET_VERSION") {
    Some(version) => version,
    None => "0.0.0",
};
const MAIN_CLASS: PCWSTR = w!("NetMetMain");
/// Sent by a second NetMet, which then quits: open the menu.
const OPEN_MENU: u32 = WM_APP + 1;
/// Sent when a button in the taskbar has moved.
const BUTTONS_MOVED: u32 = WM_APP + 2;
const TIMER: usize = 1;
const FIRST_TIMER: usize = 2;
const HIDDEN_ADAPTERS: &str = "hiddenAdapters";
const HIDDEN_DISKS: &str = "hiddenDisks";
const UPDATE_SERVICE: &str = "Dienst für CPU und Mainboard aktualisieren …";

struct App {
    window: HWND,
    artist: Artist,
    formatter: Formatter,
    taskbar: Option<Taskbar>,
    hook: HWINEVENTHOOK,
    look: Look,
    overlay: Overlay,
    /// Switches the overlay.
    hotkey: Hotkey,
    refresh: Refresh,
    hidden_adapters: List,
    hidden_disks: List,
    dark: bool,
    can_update: bool,
    start: Instant,
    last_refresh: f64,
    rate_meter: RateMeter,
    disk_meter: RateMeter,
    cpu_meter: CpuMeter,
    gpu_reader: GpuReader,
    readings: Readings,
    menu_is_open: bool,
    /// Where the groups in the taskbar are.
    slots: Vec<Slot>,
    drag: Option<Drag>,
}

/// What a menu item does.
#[derive(Clone)]
enum Action {
    Adapter(String),
    Disk(String),
    Section(Section),
    ResetOrder,
    Design(Design),
    IconSet(IconSet),
    Layout(Layout),
    BandwidthUnit(BandwidthUnit),
    Graph(Graph),
    Colors(Colors),
    Font(Font),
    Size(Size),
    Weight(Weight),
    Refresh(Refresh),
    Overlay,
    TemperatureUnit(TemperatureUnit),
    VideoMemoryUnit(VideoMemoryUnit),
    /// Asks the user something, so the app must not be borrowed meanwhile. See `open_menu`.
    Ask(fn(HWND)),
    Startup,
    Update,
    Quit,
}

thread_local! {
    static APP: RefCell<Option<App>> = const { RefCell::new(None) };
}

/// Runs `action` unless the app is busy: window functions can be called while another one is still running.
fn with_app<T>(action: impl FnOnce(&mut App) -> T) -> Option<T> {
    APP.with(|app| app.try_borrow_mut().ok().and_then(|mut app| app.as_mut().map(action)))
}

fn main() -> Result<()> {
    // SAFETY: Plain calls with valid arguments, all on the main thread.
    unsafe {
        // Windows releases the mutex when NetMet quits.
        let _mutex = CreateMutexW(None, false, w!("NetMet-3a5b7c1e"))?;
        if GetLastError() == ERROR_ALREADY_EXISTS {
            if let Ok(window) = FindWindowW(MAIN_CLASS, None) {
                let mut process = 0;
                GetWindowThreadProcessId(window, Some(&mut process));
                let _ = AllowSetForegroundWindow(process);
                let _ = PostMessageW(Some(window), OPEN_MENU, WPARAM(0), LPARAM(0));
            }
            return Ok(());
        }
        allow_dark_menus();

        let instance = GetModuleHandleW(None)?.into();
        for (class, procedure) in [(MAIN_CLASS, main_procedure as WindowProcedure), (taskbar::CLASS, taskbar_procedure)] {
            RegisterClassW(&WNDCLASSW {
                hInstance: instance,
                lpszClassName: class,
                lpfnWndProc: Some(procedure),
                hCursor: LoadCursorW(None, IDC_ARROW)?,
                ..Default::default()
            });
        }
        overlay::register(instance)?;
        shortcut::register(instance)?;
        // Never shown. It gets the messages that Windows only sends to windows outside of others.
        let window = CreateWindowExW(WS_EX_TOOLWINDOW, MAIN_CLASS, w!("NetMet"), WS_POPUP, 0, 0, 0, 0, None, None, Some(instance), None)?;
        startup::register_if_wanted();

        let refresh = Refresh::load();
        let mut app = App {
            window,
            artist: Artist::new()?,
            formatter: Formatter { decimal: decimal_separator() },
            taskbar: None,
            hook: HWINEVENTHOOK::default(),
            look: Look::load(),
            overlay: Overlay::load(),
            hotkey: Hotkey::load(window),
            refresh,
            hidden_adapters: List::load(HIDDEN_ADAPTERS),
            hidden_disks: List::load(HIDDEN_DISKS),
            dark: taskbar_is_dark(),
            can_update: update::start(window),
            start: Instant::now(),
            last_refresh: 0.0,
            rate_meter: RateMeter::default(),
            disk_meter: RateMeter::default(),
            cpu_meter: CpuMeter::default(),
            gpu_reader: GpuReader::default(),
            readings: Readings {
                history: RateHistory::new(refresh.seconds()),
                disk: RateHistory::new(refresh.seconds()),
                has_disk: false,
                cpu: None,
                memory: None,
                gpus: Vec::new(),
                has_gpu_temperature: false,
                sensors: None,
                power: None,
                loads: Loads::default(),
            },
            menu_is_open: false,
            slots: Vec::new(),
            drag: None,
        };
        app.measure();
        app.start_timer();
        APP.set(Some(app));
        space::watch(window, BUTTONS_MOVED);

        let mut message = MSG::default();
        while GetMessageW(&mut message, None, 0, 0).as_bool() {
            if !overlay::is_slider_message(&message) {
                let _ = TranslateMessage(&message);
                DispatchMessageW(&message);
            }
        }
        APP.set(None);
        update::stop();
    }
    Ok(())
}

type WindowProcedure = unsafe extern "system" fn(HWND, u32, WPARAM, LPARAM) -> LRESULT;

unsafe extern "system" fn main_procedure(window: HWND, message: u32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    match message {
        WM_TIMER => {
            with_app(|app| {
                if wparam.0 == FIRST_TIMER {
                    // SAFETY: The timer belongs to this window.
                    let _ = unsafe { KillTimer(Some(window), FIRST_TIMER) };
                }
                app.measure();
            });
        }
        OPEN_MENU => open_menu(),
        WM_HOTKEY => {
            with_app(|app| app.perform(Action::Overlay));
        }
        BUTTONS_MOVED => {
            with_app(App::draw);
        }
        // A plugged in cable shows at once, even at a slow refresh rate.
        WM_POWERBROADCAST if wparam.0 as u32 == PBT_APMPOWERSTATUSCHANGE => {
            with_app(|app| {
                app.readings.power = sources::power();
                app.draw();
            });
            return LRESULT(1);
        }
        WM_SETTINGCHANGE | WM_DISPLAYCHANGE | WM_THEMECHANGED => {
            with_app(|app| {
                app.dark = taskbar_is_dark();
                app.formatter.decimal = decimal_separator();
                app.draw();
            });
        }
        WM_CLOSE => {
            // SAFETY: Both belong to this thread. An open menu would otherwise keep NetMet running.
            unsafe {
                let _ = EndMenu();
                let _ = DestroyWindow(window);
            }
            return LRESULT(0);
        }
        // Windows shuts down, or an installer needs NetMet closed.
        WM_ENDSESSION if wparam.0 != 0 => {
            // SAFETY: The window belongs to this thread.
            let _ = unsafe { DestroyWindow(window) };
            return LRESULT(0);
        }
        // SAFETY: Ends the message loop of this thread.
        WM_DESTROY => unsafe { PostQuitMessage(0) },
        _ => {}
    }
    // SAFETY: Passes on what Windows sent.
    unsafe { DefWindowProcW(window, message, wparam, lparam) }
}

unsafe extern "system" fn taskbar_procedure(window: HWND, message: u32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    match message {
        WM_LBUTTONDOWN => {
            with_app(|app| app.drag = Drag::new(&app.slots, mouse_x(lparam), &app.look.order));
            // Keeps the mouse messages coming when it leaves the display.
            // SAFETY: The window belongs to this thread.
            unsafe { SetCapture(window) };
            return LRESULT(0);
        }
        WM_MOUSEMOVE => {
            with_app(|app| app.follow_mouse(mouse_x(lparam)));
            return LRESULT(0);
        }
        WM_LBUTTONUP => {
            let was_dragged = with_app(App::drop_segment).unwrap_or(false);
            // SAFETY: Plain call. It sends WM_CAPTURECHANGED, which finds no drag any more.
            let _ = unsafe { ReleaseCapture() };
            if !was_dragged {
                open_menu();
            }
            return LRESULT(0);
        }
        // Something else took the mouse away. After a normal end there is nothing left to do.
        WM_CAPTURECHANGED => {
            with_app(App::cancel_drag);
            return LRESULT(0);
        }
        WM_RBUTTONUP => {
            open_menu();
            return LRESULT(0);
        }
        WM_MOUSEACTIVATE => return LRESULT(MA_NOACTIVATE as isize),
        _ => {}
    }
    // SAFETY: Passes on what Windows sent.
    unsafe { DefWindowProcW(window, message, wparam, lparam) }
}

/// Relative to the window. Negative to the left of it.
fn mouse_x(lparam: LPARAM) -> i32 {
    (lparam.0 & 0xFFFF) as i16 as i32
}

/// Called when a window of the taskbar moves, for example because an icon appears next to the clock.
unsafe extern "system" fn taskbar_moved(_: HWINEVENTHOOK, _: u32, window: HWND, object: i32, _: i32, _: u32, _: u32) {
    if object == OBJID_WINDOW.0 {
        with_app(|app| {
            if let Some(taskbar) = &app.taskbar
                && window != taskbar.window
            {
                app.draw();
            }
        });
    }
}

impl App {
    fn start_timer(&mut self) {
        let seconds = self.refresh.seconds();
        // Readings taken at another rate would distort the graph.
        self.forget_rates();
        // SAFETY: The window belongs to this thread.
        unsafe {
            SetTimer(Some(self.window), TIMER, (seconds * 1000.0) as u32, None);
            // The first reading comes early so that slow rates do not start with an empty display.
            if seconds > 1.0 {
                SetTimer(Some(self.window), FIRST_TIMER, 1000, None);
            }
        }
    }

    fn forget_rates(&mut self) {
        let empty = RateHistory::new(self.refresh.seconds());
        (self.readings.history, self.readings.disk) = (empty.clone(), empty);
        self.readings.loads = Loads::default();
    }

    fn measure(&mut self) {
        let time = self.start.elapsed().as_secs_f64();
        let counters = sources::adapters().into_iter().map(|adapter| (adapter.id, adapter.counters)).collect();
        let rate = self.rate_meter.update(counters, time, |id| !self.hidden_adapters.contains(id));
        // After sleep the old values no longer lead up to the new ones.
        if time - self.last_refresh > (3.0 * self.refresh.seconds()).max(5.0) {
            self.forget_rates();
        }
        self.last_refresh = time;
        self.readings.history.push(rate);
        let disks: HashMap<_, _> = sources::disks().into_iter().map(|disk| (disk.id, disk.counters)).collect();
        self.readings.has_disk = !disks.is_empty();
        self.readings.disk.push(self.disk_meter.update(disks, time, |id| !self.hidden_disks.contains(id)));
        self.readings.cpu = sources::cpu_ticks().and_then(|ticks| self.cpu_meter.update(ticks));
        self.readings.memory = sources::memory();
        self.readings.gpus = self.gpu_reader.read(time);
        self.readings.remember_loads();
        if self.look.shows(Section::GpuTemperature) {
            self.read_gpu_temperatures();
        }
        self.readings.sensors = sensors::read();
        self.readings.power = sources::power();
        self.draw();
    }

    fn read_gpu_temperatures(&mut self) {
        self.gpu_reader.read_temperatures(&mut self.readings.gpus);
        self.readings.has_gpu_temperature = self.readings.gpus.first().is_some_and(|gpu| self.gpu_reader.has_thermometer(gpu));
    }

    fn draw_overlay(&mut self) {
        // If it fails, the old image stays until the next refresh.
        let _ = self.overlay.draw(&mut self.artist, &self.readings, &self.look, &self.formatter, self.menu_is_open);
    }

    fn draw(&mut self) {
        self.draw_overlay();
        if !self.taskbar.as_ref().is_some_and(Taskbar::is_alive) {
            self.join_taskbar();
        }
        let Some(taskbar) = &self.taskbar else { return };
        let Some(scale) = taskbar.scale() else { return taskbar.hide() };
        let mut display = |solid| {
            let draw = |artist: &Artist| artist.display(&self.readings, &self.look, &self.formatter, scale, self.dark, solid);
            draw(&self.artist).or_else(|_| {
                self.artist.renew()?;
                draw(&self.artist)
            })
        };
        // If it fails with a new target as well, the old image stays until the next refresh.
        let Ok(mut image) = display(false) else { return };
        let Some((x, covers_buttons)) = taskbar.find_place(image.width) else { return };
        if covers_buttons && let Ok(solid) = display(true) {
            image = solid;
        }
        if let Some(drag) = &self.drag {
            drag.highlight(&mut image);
        }
        if taskbar.show(&mut image, x).is_ok() {
            self.slots = std::mem::take(&mut image.slots);
        }
    }

    fn follow_mouse(&mut self, x: i32) {
        // SAFETY: Plain call. It returns 0 if it fails.
        let threshold = unsafe { GetSystemMetrics(SM_CXDRAG) }.max(4);
        if self.drag.as_mut().is_some_and(|drag| drag.follow(x, &self.slots, &mut self.look.order, threshold)) {
            self.draw();
        }
    }

    /// The mouse button is up. Returns false if it was just a click.
    fn drop_segment(&mut self) -> bool {
        let Some(drag) = self.drag.take().filter(Drag::has_moved) else { return false };
        if self.look.order != drag.before {
            self.look.order.save();
        }
        self.draw();
        true
    }

    fn cancel_drag(&mut self) {
        if let Some(drag) = self.drag.take() {
            self.look.order = drag.before;
            self.draw();
        }
    }

    /// At start, and again after the Explorer has been restarted.
    fn join_taskbar(&mut self) {
        // The old window took the mouse with it.
        if let Some(drag) = self.drag.take() {
            self.look.order = drag.before;
        }
        self.taskbar = Taskbar::new().ok();
        // SAFETY: The callback matches the expected type and only runs in this thread's message loop.
        unsafe {
            if !self.hook.is_invalid() {
                let _ = UnhookWinEvent(self.hook);
                self.hook = HWINEVENTHOOK::default();
            }
            if let Some(taskbar) = &self.taskbar {
                let mut process = 0;
                let thread = GetWindowThreadProcessId(taskbar.bar, Some(&mut process));
                self.hook = SetWinEventHook(
                    EVENT_OBJECT_LOCATIONCHANGE,
                    EVENT_OBJECT_LOCATIONCHANGE,
                    None,
                    Some(taskbar_moved),
                    process,
                    thread,
                    WINEVENT_OUTOFCONTEXT | WINEVENT_SKIPOWNPROCESS,
                );
            }
        }
    }

    /// The sections this device can show.
    fn present_sections(&self) -> Vec<Section> {
        Section::ALL.iter().map(|section| section.0).filter(|section| self.readings.has(*section)).collect()
    }

    /// Values that are too long for the taskbar.
    fn details(&self) -> Vec<String> {
        let mut lines = Vec::new();
        let size = |memory: Memory| format!("{} von {}", self.formatter.gigabytes(memory.used), self.formatter.gigabytes(memory.total));
        let degrees = |celsius| self.formatter.temperature(celsius, self.look.temperature);
        let sensors = self.readings.sensors.clone().unwrap_or_default();
        let cpu: Vec<_> = self.readings.cpu.map(percent).into_iter().chain(sensors.cpu.map(degrees)).collect();
        if !cpu.is_empty() {
            lines.push(format!("CPU: {}", cpu.join(", ")));
        }
        if let Some(memory) = self.readings.memory {
            lines.push(format!("RAM: {}", size(memory)));
        }
        for Gpu { name, load, memory, temperature, .. } in &self.readings.gpus {
            let memory = memory.map(|memory| format!("VRAM {}", size(memory)));
            let values: Vec<_> = [load.map(percent), temperature.map(degrees), memory].into_iter().flatten().collect();
            lines.push(format!("{name}: {}", values.join(", ")));
        }
        if let Some(board) = sensors.board {
            let sensor = sensors.board_sensor.map_or(String::new(), |name| format!(" (Sensor „{name}“)"));
            lines.push(format!("Mainboard: {}{sensor}", degrees(board)));
        }
        if self.readings.has_disk {
            let disk = self.readings.disk.last();
            let rate = |rate| self.formatter.disk_rate(rate, rate);
            lines.push(format!("Festplatte: liest {}, schreibt {}", rate(disk.download), rate(disk.upload)));
        }
        lines.push(match self.readings.power {
            None => "Strom: ohne Akku nicht messbar".into(),
            Some(Power::OnBattery(None) | Power::PluggedIn(None)) => "Strom: gerade kein Messwert".into(),
            Some(Power::OnBattery(Some(watts))) => format!("Verbrauch: {}", self.formatter.watts(watts)),
            Some(Power::PluggedIn(Some(watts))) if watts > 0.05 => format!("Akku lädt mit {}", self.formatter.watts(watts)),
            Some(Power::PluggedIn(Some(watts))) if watts < -0.05 => format!("Akku gibt {} ab", self.formatter.watts(-watts)),
            Some(Power::PluggedIn(Some(_))) => "Akku lädt nicht".into(),
        });
        lines
    }

    fn menu(&self) -> Result<Menu> {
        let mut menu = Menu::new()?;
        let root = menu.root;
        for line in self.details() {
            menu.text(root, &line)?;
        }
        menu.separator(root)?;

        let service = sensors::service();
        // An old service keeps running with system rights, so its update must not go unnoticed in a submenu.
        if service == Service::Outdated {
            menu.item(root, UPDATE_SERVICE, false, Action::Ask(sensors::set_up))?;
            menu.separator(root)?;
        }

        menu.text(root, "Netzwerkadapter")?;
        let mut adapters = sources::adapters();
        adapters.sort_by_key(|adapter| adapter.name.to_lowercase());
        for adapter in adapters {
            let title = format!("{} ({})", adapter.name, adapter.description);
            let shown = !self.hidden_adapters.contains(&adapter.id);
            menu.item(root, &title, shown, Action::Adapter(adapter.id))?;
        }
        menu.separator(root)?;

        let sections = menu.submenu(root, "In der Taskleiste")?;
        let present = self.present_sections();
        for (section, _, title) in Section::ALL.iter().filter(|section| present.contains(&section.0)) {
            menu.item(sections, title, self.look.shows(*section), Action::Section(*section))?;
        }
        menu.separator(sections)?;
        menu.text(sections, "Reihenfolge: Segmente in der Anzeige mit der Maus ziehen")?;
        menu.item(sections, "Reihenfolge zurücksetzen", false, Action::ResetOrder)?;
        if !self.look.order.is_chosen() {
            menu.disable(sections, present.len() + 2);
        }
        let mut disks = sources::disks();
        if !disks.is_empty() {
            disks.sort_by_key(|disk| disk.number);
            let letters = sources::drive_letters();
            let submenu = menu.submenu(root, "Festplatten")?;
            for disk in disks {
                let shown = !self.hidden_disks.contains(&disk.id);
                menu.item(submenu, &disk_title(&disk, &letters), shown, Action::Disk(disk.id))?;
            }
        }
        // SAFETY: Plain call with a valid window.
        let dpi = unsafe { GetDpiForWindow(self.taskbar.as_ref().map_or(self.window, |taskbar| taskbar.bar)) }.max(96);
        let designs = menu.choices(root, "Design", self.look.design, Action::Design)?;
        let previews = self.artist.previews(&self.look, &self.formatter, dpi as f32 / 96.0, apps_are_dark())?;
        for (position, preview) in previews.into_iter().enumerate() {
            menu.image(designs, position, preview.into_bitmap())?;
        }
        if self.look.design != Design::Text {
            menu.choices(root, "Icons", self.look.icon_set, Action::IconSet)?;
        }
        let network = menu.choices(root, "Upload und Download", self.look.layout, Action::Layout)?;
        menu.separator(network)?;
        menu.add_choices(network, self.look.bandwidth, Action::BandwidthUnit)?;
        // This one has curves of its own.
        if self.look.design != Design::Tiles {
            menu.choices(root, "Graph", self.look.graph, Action::Graph)?;
        }
        let colors = menu.choices(root, "Farbe", self.look.colors, Action::Colors)?;
        for (position, (choice, _, _)) in Colors::ALL.iter().enumerate().filter(|(_, choice)| choice.0 != Colors::Automatic) {
            menu.image(colors, position, self.artist.dot(*choice, dpi as i32 / 6, apps_are_dark())?.into_bitmap())?;
        }
        menu.choices(root, "Schrift", self.look.font, Action::Font)?;
        menu.choices(root, "Schriftgröße", self.look.size, Action::Size)?;
        let weight = self.artist.weight(self.look.font, self.look.weight);
        let weights = menu.choices(root, "Schriftdicke", weight, Action::Weight)?;
        for (position, choice) in Weight::ALL.iter().enumerate() {
            if !self.artist.has_weight(self.look.font, choice.0) {
                menu.disable(weights, position);
            }
        }
        let overlay = menu.submenu(root, "Overlay")?;
        menu.item(overlay, "Immer im Vordergrund anzeigen", self.overlay.is_on, Action::Overlay)?;
        menu.item(overlay, &format!("Transparenz: {} % …", self.overlay.transparency), false, Action::Ask(overlay::open_slider))?;
        if !self.overlay.is_on {
            menu.disable(overlay, 1);
        }
        menu.item(overlay, &self.hotkey.title(), false, Action::Ask(shortcut::open))?;
        let temperature = menu.choices(root, "Temperatur", self.look.temperature, Action::TemperatureUnit)?;
        if service != Service::Unavailable {
            menu.separator(temperature)?;
        }
        match service {
            Service::Unavailable => {}
            Service::Missing => menu.item(temperature, "CPU und Mainboard messen …", false, Action::Ask(sensors::set_up))?,
            Service::Outdated => menu.item(temperature, UPDATE_SERVICE, false, Action::Ask(sensors::set_up))?,
            Service::Current => menu.item(temperature, "CPU und Mainboard messen …", true, Action::Ask(sensors::remove))?,
        }
        if self.readings.has(Section::VideoMemory) {
            menu.choices(root, "VRAM", self.look.video_memory, Action::VideoMemoryUnit)?;
        }
        menu.choices(root, "Aktualisierung", self.refresh, Action::Refresh)?;
        menu.separator(root)?;

        menu.item(root, "Bei Anmeldung starten", startup::status() == startup::Status::On, Action::Startup)?;
        if self.can_update {
            menu.item(root, "Nach Updates suchen …", false, Action::Update)?;
        }
        menu.separator(root)?;
        menu.item(root, "NetMet beenden", false, Action::Quit)?;
        Ok(menu)
    }

    fn perform(&mut self, action: Action) {
        fn choose<C: Choice>(setting: &mut C, choice: C) {
            *setting = choice;
            choice.save();
        }
        match action {
            Action::Adapter(id) => {
                self.hidden_adapters.toggle(&id, HIDDEN_ADAPTERS);
                // The old values include or lack this adapter's traffic.
                self.start_timer();
            }
            Action::Disk(id) => {
                self.hidden_disks.toggle(&id, HIDDEN_DISKS);
                self.start_timer();
            }
            Action::Section(section) => {
                self.look.toggle(section, &self.present_sections());
                // Otherwise it would only show up with the next refresh.
                if self.look.shows(Section::GpuTemperature) {
                    self.read_gpu_temperatures();
                }
            }
            Action::ResetOrder => {
                self.look.order = Order::default();
                self.look.order.save();
            }
            Action::Design(choice) => choose(&mut self.look.design, choice),
            Action::IconSet(choice) => choose(&mut self.look.icon_set, choice),
            Action::Layout(choice) => choose(&mut self.look.layout, choice),
            Action::BandwidthUnit(choice) => choose(&mut self.look.bandwidth, choice),
            Action::Graph(choice) => choose(&mut self.look.graph, choice),
            Action::Colors(choice) => choose(&mut self.look.colors, choice),
            Action::Font(choice) => choose(&mut self.look.font, choice),
            Action::Size(choice) => choose(&mut self.look.size, choice),
            Action::Weight(choice) => choose(&mut self.look.weight, choice),
            Action::Refresh(choice) => {
                choose(&mut self.refresh, choice);
                self.start_timer();
            }
            Action::Overlay => self.overlay.toggle(),
            Action::TemperatureUnit(choice) => choose(&mut self.look.temperature, choice),
            Action::VideoMemoryUnit(choice) => choose(&mut self.look.video_memory, choice),
            Action::Ask(_) => return,
            Action::Startup => match startup::status() {
                startup::Status::Blocked => {
                    // SAFETY: Opens the page of the Windows settings where autostart was switched off.
                    unsafe { ShellExecuteW(None, w!("open"), w!("ms-settings:startupapps"), None, None, SW_SHOWNORMAL) };
                }
                status => {
                    let _ = startup::choose(status == startup::Status::Off);
                }
            },
            Action::Update => update::check(),
            Action::Quit => {
                // SAFETY: The window belongs to this thread.
                let _ = unsafe { PostMessageW(Some(self.window), WM_CLOSE, WPARAM(0), LPARAM(0)) };
            }
        }
        self.draw();
    }
}

fn open_menu() {
    let menu = with_app(|app| {
        if std::mem::replace(&mut app.menu_is_open, true) {
            return None;
        }
        app.read_gpu_temperatures();
        let menu = app.menu().or_else(|_| {
            app.artist.renew()?;
            app.menu()
        });
        let menu = menu.ok();
        app.menu_is_open = menu.is_some();
        menu.map(|menu| (app.window, menu))
    });
    let Some(Some((window, menu))) = menu else { return };
    // The app is not borrowed here, so the display stays live while the menu is open.
    let action = menu.choose(window);
    with_app(|app| app.menu_is_open = false);
    match action {
        Some(Action::Ask(ask)) => ask(window),
        Some(action) => {
            with_app(|app| app.perform(action));
        }
        None => {}
    }
}

/// A menu that knows what its items do.
struct Menu {
    root: HMENU,
    actions: Vec<Action>,
    images: Vec<HBITMAP>,
}

// SAFETY of the calls below: all of them use menus that live as long as `Menu`.
impl Menu {
    fn new() -> Result<Self> {
        Ok(Self { root: unsafe { CreatePopupMenu() }?, actions: Vec::new(), images: Vec::new() })
    }

    fn append(&self, menu: HMENU, flags: MENU_ITEM_FLAGS, id: usize, title: &str) -> Result<()> {
        // A single & would underline the next letter.
        unsafe { AppendMenuW(menu, flags, id, &HSTRING::from(title.replace('&', "&&"))) }
    }

    fn text(&self, menu: HMENU, title: &str) -> Result<()> {
        self.append(menu, MF_STRING | MF_GRAYED, 0, title)
    }

    fn separator(&self, menu: HMENU) -> Result<()> {
        self.append(menu, MF_SEPARATOR, 0, "")
    }

    fn item(&mut self, menu: HMENU, title: &str, checked: bool, action: Action) -> Result<()> {
        self.actions.push(action);
        self.append(menu, MF_STRING | if checked { MF_CHECKED } else { MF_UNCHECKED }, self.actions.len(), title)
    }

    fn submenu(&self, menu: HMENU, title: &str) -> Result<HMENU> {
        let submenu = unsafe { CreatePopupMenu() }?;
        self.append(menu, MF_POPUP, submenu.0 as usize, title)?;
        Ok(submenu)
    }

    fn choices<C: Choice>(&mut self, menu: HMENU, title: &str, current: C, action: fn(C) -> Action) -> Result<HMENU> {
        let submenu = self.submenu(menu, title)?;
        self.add_choices(submenu, current, action)?;
        Ok(submenu)
    }

    fn add_choices<C: Choice>(&mut self, menu: HMENU, current: C, action: fn(C) -> Action) -> Result<()> {
        for (choice, _, title) in C::ALL {
            self.item(menu, title, *choice == current, action(*choice))?;
        }
        Ok(())
    }

    fn disable(&self, menu: HMENU, position: usize) {
        let _ = unsafe { EnableMenuItem(menu, position as u32, MF_BYPOSITION | MF_GRAYED) };
    }

    fn image(&mut self, menu: HMENU, position: usize, image: HBITMAP) -> Result<()> {
        self.images.push(image);
        let info = MENUITEMINFOW { cbSize: size_of::<MENUITEMINFOW>() as u32, fMask: MIIM_BITMAP, hbmpItem: image, ..Default::default() };
        unsafe { SetMenuItemInfoW(menu, position as u32, true, &info) }
    }

    /// Shows the menu at the mouse and waits for the user.
    fn choose(self, window: HWND) -> Option<Action> {
        let id = unsafe {
            let mut mouse = POINT::default();
            let _ = GetCursorPos(&mut mouse);
            // Without this, the menu would stay open after a click elsewhere.
            let _ = SetForegroundWindow(window);
            TrackPopupMenu(
                self.root,
                TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON | TPM_BOTTOMALIGN,
                mouse.x,
                mouse.y,
                None,
                window,
                None,
            )
            .0
        };
        self.actions.get((id as usize).checked_sub(1)?).cloned()
    }
}

impl Drop for Menu {
    fn drop(&mut self) {
        unsafe {
            // Includes the submenus, but not the images.
            let _ = DestroyMenu(self.root);
            for image in &self.images {
                let _ = DeleteObject((*image).into());
            }
        }
    }
}

/// Product and drive letters, such as "Samsung SSD 990 PRO 2TB (C:, D:)".
fn disk_title(disk: &sources::Disk, letters: &[(u32, char)]) -> String {
    let letters: Vec<_> = letters.iter().filter(|(number, _)| *number == disk.number).map(|(_, letter)| format!("{letter}:")).collect();
    let place = if letters.is_empty() { format!("Datenträger {}", disk.number) } else { letters.join(", ") };
    if disk.name.is_empty() { place } else { format!("{} ({place})", disk.name) }
}

fn decimal_separator() -> String {
    let mut buffer = [0; 4];
    // SAFETY: The buffer is as long as Windows allows for this value.
    let length = unsafe { GetLocaleInfoEx(PCWSTR::null(), LOCALE_SDECIMAL, Some(&mut buffer)) };
    // The length includes the final zero.
    if length > 1 { String::from_utf16_lossy(&buffer[..length as usize - 1]) } else { ".".into() }
}

fn personalization(name: &str) -> Option<u32> {
    CURRENT_USER.open(r"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize").and_then(|key| key.get_u32(name)).ok()
}

fn taskbar_is_dark() -> bool {
    personalization("SystemUsesLightTheme") != Some(1)
}

fn apps_are_dark() -> bool {
    personalization("AppsUseLightTheme") == Some(0)
}

/// Lets menus follow the dark mode of Windows. There is no documented function for it. This one has been
/// in Windows since 2019 and many programs use it; if it ever goes away, menus are just always light.
fn allow_dark_menus() {
    const SET_PREFERRED_APP_MODE: usize = 135;
    const ALLOW_DARK: i32 = 1;
    // SAFETY: The function takes and returns a number. Functions without a name are looked up by their number.
    unsafe {
        let Ok(library) = LoadLibraryExW(w!("uxtheme.dll"), None, LOAD_LIBRARY_SEARCH_SYSTEM32) else { return };
        if let Some(function) = GetProcAddress(library, PCSTR(SET_PREFERRED_APP_MODE as *const u8)) {
            let function: unsafe extern "system" fn(i32) -> i32 = std::mem::transmute(function);
            function(ALLOW_DARK);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn disks_are_named_after_product_and_letters() {
        let disk = |name: &str, number| sources::Disk { id: "".into(), name: name.into(), number, counters: Default::default() };
        let letters = [(0, 'C'), (1, 'D'), (0, 'E')];
        assert_eq!(disk_title(&disk("Samsung SSD 990 PRO 2TB", 0), &letters), "Samsung SSD 990 PRO 2TB (C:, E:)");
        assert_eq!(disk_title(&disk("SanDisk Ultra", 2), &letters), "SanDisk Ultra (Datenträger 2)");
        assert_eq!(disk_title(&disk("", 1), &letters), "D:");
    }
}
