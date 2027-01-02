//! NetMet for Windows 11: shows network throughput, disks, load, temperatures and power live in the taskbar.
#![windows_subsystem = "windows"]

mod archive;
mod canvas;
mod designs;
mod draw;
mod fans;
mod frames;
mod gpu;
mod health;
mod history;
mod icons;
mod language;
mod links;
mod look;
mod measure;
mod overlay;
mod panel;
mod segments;
mod sensors;
mod shortcut;
mod sources;
mod space;
mod startup;
mod taskbar;
mod update;

use archive::Archive;
use draw::{Artist, Loads, Readings};
use fans::{Fans, Kind};
use frames::FrameMeter;
use gpu::GpuReader;
use health::Drives;
use history::{GpuSample, History, Sample};
use icons::IconSet;
use language::Language;
use links::{LinkMeter, WifiReader};
use look::{
    Choice, Colors, CpuHeat, CpuView, Design, DiskView, Font, Graph, Layout, List, Look, NetworkView, Refresh, Section, Size, TimeRange,
    VideoMemoryUnit, Weight,
};
use measure::{BandwidthUnit, CoreMeter, CpuMeter, Formatter, Power, RateHistory, RateMeter, TemperatureUnit};
use overlay::Overlay;
use panel::Panel;
use segments::{Drag, Order};
use shortcut::Hotkey;
use std::cell::RefCell;
use std::time::Instant;
use taskbar::Taskbar;
use windows::Win32::Foundation::*;
use windows::Win32::Globalization::{GetLocaleInfoEx, LOCALE_SDECIMAL};
use windows::Win32::System::Com::{COINIT_APARTMENTTHREADED, CoInitializeEx};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::System::Threading::CreateMutexW;
use windows::Win32::UI::Accessibility::{HWINEVENTHOOK, SetWinEventHook, UnhookWinEvent};
use windows::Win32::UI::Input::KeyboardAndMouse::{ReleaseCapture, SetCapture};
use windows::Win32::UI::Shell::ShellExecuteW;
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::{PCWSTR, Result, w};
use windows_registry::CURRENT_USER;

pub const VERSION: &str = match option_env!("NETMET_VERSION") {
    Some(version) => version,
    None => "0.0.0",
};
const MAIN_CLASS: PCWSTR = w!("NetMetMain");
/// Sent by a second NetMet, which then quits: open the panel.
const OPEN_PANEL: u32 = WM_APP + 1;
/// Sent when a button in the taskbar has moved.
const BUTTONS_MOVED: u32 = WM_APP + 2;
const TIMER: usize = 1;
const FIRST_TIMER: usize = 2;
const HIDDEN_ADAPTERS: &str = "hiddenAdapters";
const HIDDEN_DISKS: &str = "hiddenDisks";
/// In seconds, while no one looks at the temperature of the graphics cards.
const GPU_INTERVAL: f64 = 5.0;
/// In seconds, while the panel is closed.
const WIFI_INTERVAL: f64 = 5.0;
/// In seconds. A battery wears out slowly.
const BATTERY_INTERVAL: f64 = 60.0;

struct App {
    window: HWND,
    artist: Artist,
    formatter: Formatter,
    /// One for each screen with a taskbar, the main screen first.
    taskbars: Vec<Taskbar>,
    hooks: Vec<HWINEVENTHOOK>,
    look: Look,
    overlay: Overlay,
    /// Switches the overlay.
    hotkey: Hotkey,
    refresh: Refresh,
    /// How far the curves of the panel look back.
    time_range: TimeRange,
    cpu_view: CpuView,
    cpu_heat: CpuHeat,
    network_view: NetworkView,
    disk_view: DiskView,
    hidden_adapters: List,
    hidden_disks: List,
    dark: bool,
    language: Language,
    can_update: bool,
    next_update_check: f64,
    start: Instant,
    last_refresh: f64,
    rate_meter: RateMeter,
    link_meter: LinkMeter,
    wifi_reader: WifiReader,
    /// When the values of the Wi-Fi adapters were read.
    last_wifi_reading: f64,
    disk_meter: RateMeter,
    cpu_meter: CpuMeter,
    core_meter: CoreMeter,
    /// Whether the cores in Windows are threads, several for each real core.
    has_threads: bool,
    gpu_reader: GpuReader,
    frame_meter: FrameMeter,
    fans: Fans,
    readings: Readings,
    /// The last seven days of every device, also of those that the taskbar does not show.
    past: History,
    /// Keeps them for the next start.
    archive: Archive,
    /// As of the last refresh.
    adapters: Vec<sources::Adapter>,
    disks: Vec<sources::Disk>,
    /// What the drives report about themselves.
    drives: Drives,
    /// When the temperature and the fan of the graphics cards were read.
    last_gpu_reading: f64,
    packs: Vec<measure::Pack>,
    last_battery_reading: f64,
    panel: Option<Panel>,
    /// With the window in the taskbar where it began.
    drag: Option<(HWND, Drag)>,
}

/// What the user can do in the panel.
#[derive(Clone, Debug)]
enum Action {
    Adapter(String),
    Disk(String),
    Section(Section),
    Fan(String),
    /// With its new name.
    RenameFan(String, String),
    /// Hides a fan everywhere or brings it back.
    HideFan(String),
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
    TimeRange(TimeRange),
    CpuView(CpuView),
    CpuHeat(CpuHeat),
    NetworkView(NetworkView),
    DiskView(DiskView),
    Overlay,
    /// Shows or hides a section in the overlay only.
    OverlaySection(Section),
    /// The overlay shows the same as the taskbar again.
    FollowTaskbar,
    TemperatureUnit(TemperatureUnit),
    VideoMemoryUnit(VideoMemoryUnit),
    /// Asks the user something, so the app must not be borrowed meanwhile. The panel closes before.
    Ask(fn(HWND)),
    Language(Language),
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
                let _ = PostMessageW(Some(window), OPEN_PANEL, WPARAM(0), LPARAM(0));
            }
            return Ok(());
        }

        // Screen readers call the panel through this thread. Without it, only they are left out.
        let _ = CoInitializeEx(None, COINIT_APARTMENTTHREADED);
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
        panel::register(instance)?;
        // Never shown. It gets the messages that Windows only sends to windows outside of others.
        let window = CreateWindowExW(WS_EX_TOOLWINDOW, MAIN_CLASS, w!("NetMet"), WS_POPUP, 0, 0, 0, 0, None, None, Some(instance), None)?;
        startup::register_if_wanted();

        let refresh = Refresh::load();
        let language = Language::load();
        // Before anything with a text.
        language.apply();
        let mut app = App {
            window,
            artist: Artist::new()?,
            formatter: Formatter { decimal: decimal_separator() },
            taskbars: Vec::new(),
            hooks: Vec::new(),
            look: Look::load(),
            overlay: Overlay::load(),
            hotkey: Hotkey::load(window),
            refresh,
            time_range: TimeRange::load(),
            cpu_view: CpuView::load(),
            cpu_heat: CpuHeat::load(),
            network_view: NetworkView::load(),
            disk_view: DiskView::load(),
            hidden_adapters: List::load(HIDDEN_ADAPTERS),
            hidden_disks: List::load(HIDDEN_DISKS),
            dark: taskbar_is_dark(),
            language,
            can_update: update::start(),
            next_update_check: 0.0,
            start: Instant::now(),
            last_refresh: 0.0,
            rate_meter: RateMeter::default(),
            link_meter: LinkMeter::default(),
            wifi_reader: WifiReader::default(),
            last_wifi_reading: f64::MIN,
            disk_meter: RateMeter::default(),
            cpu_meter: CpuMeter::default(),
            core_meter: CoreMeter::default(),
            has_threads: sources::has_threads(),
            gpu_reader: GpuReader::default(),
            frame_meter: FrameMeter::default(),
            fans: Fans::load(),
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
                battery: None,
                frame_rate: None,
                hidden_fans: Vec::new(),
                fans: Vec::new(),
                loads: Loads::default(),
            },
            past: History::default(),
            archive: Archive::standard(),
            adapters: Vec::new(),
            disks: Vec::new(),
            drives: Drives::default(),
            last_gpu_reading: f64::MIN,
            packs: Vec::new(),
            last_battery_reading: f64::MIN,
            panel: None,
            drag: None,
        };
        app.measure();
        app.restore_history();
        app.forget_rates();
        app.start_timer();
        APP.set(Some(app));
        space::watch(window, BUTTONS_MOVED);

        let mut message = MSG::default();
        while GetMessageW(&mut message, None, 0, 0).as_bool() {
            let _ = TranslateMessage(&message);
            DispatchMessageW(&message);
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
        OPEN_PANEL => panel::open(display_area(None)),
        WM_HOTKEY => {
            with_app(|app| app.perform(Action::Overlay));
        }
        BUTTONS_MOVED => {
            with_app(|app| {
                // They can belong to a new taskbar.
                app.join_taskbars();
                app.draw();
            });
        }
        // A plugged in cable shows at once, even at a slow refresh rate.
        WM_POWERBROADCAST if wparam.0 as u32 == PBT_APMPOWERSTATUSCHANGE => {
            with_app(|app| {
                app.read_power();
                app.draw();
                app.draw_panel();
            });
            return LRESULT(1);
        }
        WM_SETTINGCHANGE | WM_DISPLAYCHANGE | WM_THEMECHANGED => {
            with_app(|app| {
                app.dark = taskbar_is_dark();
                app.formatter.decimal = decimal_separator();
                app.join_taskbars();
                app.draw();
                app.look_for_panel();
                app.draw_panel();
            });
        }
        WM_CLOSE => {
            with_app(App::close_panel);
            // SAFETY: The window belongs to this thread.
            let _ = unsafe { DestroyWindow(window) };
            return LRESULT(0);
        }
        // Windows shuts down, or an installer needs NetMet closed.
        WM_ENDSESSION if wparam.0 != 0 => {
            // SAFETY: The window belongs to this thread.
            let _ = unsafe { DestroyWindow(window) };
            return LRESULT(0);
        }
        WM_DESTROY => {
            // Here and not after the message loop, because Windows does not wait for that when it shuts down.
            with_app(App::finish_history);
            // SAFETY: Ends the message loop of this thread.
            unsafe { PostQuitMessage(0) };
        }
        _ => {}
    }
    // SAFETY: Passes on what Windows sent.
    unsafe { DefWindowProcW(window, message, wparam, lparam) }
}

unsafe extern "system" fn taskbar_procedure(window: HWND, message: u32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    match message {
        WM_LBUTTONDOWN => {
            with_app(|app| {
                app.note_click();
                let slots = app.taskbars.iter().find(|taskbar| taskbar.window == window).map(|taskbar| &taskbar.slots);
                app.drag = slots.and_then(|slots| Drag::new(slots, mouse_x(lparam), &app.look.order)).map(|drag| (window, drag));
            });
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
                panel::toggle(display_area(Some(window)));
            }
            return LRESULT(0);
        }
        // Something else took the mouse away. After a normal end there is nothing left to do.
        WM_CAPTURECHANGED => {
            with_app(App::cancel_drag);
            return LRESULT(0);
        }
        WM_RBUTTONDOWN => {
            with_app(App::note_click);
            return LRESULT(0);
        }
        WM_RBUTTONUP => {
            panel::toggle(display_area(Some(window)));
            return LRESULT(0);
        }
        WM_MOUSEACTIVATE => return LRESULT(MA_NOACTIVATE as isize),
        _ => {}
    }
    // SAFETY: Passes on what Windows sent.
    unsafe { DefWindowProcW(window, message, wparam, lparam) }
}

/// Where the display with this window is on the screen, over the whole height of the taskbar. Without a window, it is the
/// one on the main screen. None without a taskbar.
fn display_area(window: Option<HWND>) -> Option<RECT> {
    with_app(|app| app.taskbars.iter().find(|taskbar| window.is_none_or(|window| taskbar.window == window)).and_then(Taskbar::area))
        .flatten()
}

/// Relative to the window. Negative to the left of it.
fn mouse_x(lparam: LPARAM) -> i32 {
    (lparam.0 & 0xFFFF) as i16 as i32
}

/// Called when a window of the taskbar moves, for example because an icon appears next to the clock.
unsafe extern "system" fn taskbar_moved(_: HWINEVENTHOOK, _: u32, window: HWND, object: i32, _: i32, _: u32, _: u32) {
    if object == OBJID_WINDOW.0 {
        with_app(|app| {
            if app.taskbars.iter().all(|taskbar| taskbar.window != window) {
                app.draw();
            }
        });
    }
}

impl App {
    fn start_timer(&mut self) {
        let seconds = self.refresh.seconds();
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
        if self.can_update && time >= self.next_update_check {
            self.next_update_check = time + update::CHECK_INTERVAL;
            update::check_if_due();
        }
        let before = std::mem::replace(&mut self.adapters, sources::adapters());
        self.read_wifi(&before, time);
        let counters = self.adapters.iter().map(|adapter| (adapter.id.clone(), adapter.counters)).collect();
        let rate = self.rate_meter.update(counters, time, |id| !self.hidden_adapters.contains(id));
        // After sleep the old values no longer lead up to the new ones.
        if time - self.last_refresh > (3.0 * self.refresh.seconds()).max(5.0) {
            self.forget_rates();
        }
        self.last_refresh = time;
        self.readings.history.push(rate);
        self.disks = sources::disks();
        let counters = self.disks.iter().map(|disk| (disk.id.clone(), disk.counters)).collect();
        self.readings.has_disk = !self.disks.is_empty();
        self.readings.disk.push(self.disk_meter.update(counters, time, |id| !self.hidden_disks.contains(id)));
        // On battery, a drive may sleep while nobody looks.
        if self.drives.is_due(time) && (self.panel.is_some() || !matches!(self.readings.power, Some(Power::OnBattery(_)))) {
            self.drives.read(&self.disks, time);
        }
        self.readings.cpu = sources::cpu_ticks().and_then(|ticks| self.cpu_meter.update(ticks));
        let cores = sources::core_ticks().map_or(Vec::new(), |ticks| self.core_meter.update(&ticks));
        self.readings.memory = sources::memory();
        if time - self.last_battery_reading >= BATTERY_INTERVAL {
            self.last_battery_reading = time;
            self.packs = sources::battery_packs();
        }
        self.read_power();
        self.readings.frame_rate = self.frame_meter.read(self.wants_frame_rate());
        let before = std::mem::replace(&mut self.readings.gpus, self.gpu_reader.read(time));
        if self.wants_gpu_sensors(time) {
            self.last_gpu_reading = time;
            self.read_gpu_sensors();
        } else if time - self.last_gpu_reading <= GPU_INTERVAL + self.refresh.seconds() {
            // Not asked again yet.
            for gpu in &mut self.readings.gpus {
                let before = before.iter().find(|other| other.id == gpu.id);
                (gpu.temperature, gpu.fan) = before.map_or((None, None), |gpu| (gpu.temperature, gpu.fan));
            }
        }
        self.readings.sensors = sensors::read(self.readings.sensors.as_ref());
        self.find_fans();
        self.readings.remember_loads();
        self.remember(time, cores);
        self.join_taskbars();
        self.draw();
        self.look_for_panel();
        self.draw_panel();
    }

    fn read_power(&mut self) {
        (self.readings.power, self.readings.battery) = sources::power(&self.packs).unzip();
    }

    /// Takes a fan to the taskbar or away from it.
    fn toggle_fan(&mut self, id: &str) {
        let ids = |fans: Vec<&fans::Fan>| fans.into_iter().map(|fan| fan.id.clone()).collect::<Vec<_>>();
        let shown = if self.look.shows(Section::Fans) { ids(self.readings.shown_fans(&self.look)) } else { Vec::new() };
        let all = ids(self.readings.fans.iter().collect());
        let present = self.present_sections();
        self.look.toggle_fan(id, &shown, &all, &present);
    }

    /// Each driver has to be asked for these, so that happens less often while nobody looks at them.
    fn read_wifi(&mut self, before: &[sources::Adapter], time: f64) {
        let is_due = self.panel.is_some() || time - self.last_wifi_reading >= WIFI_INTERVAL;
        if is_due {
            self.last_wifi_reading = time;
        }
        for adapter in self.adapters.iter_mut().filter(|adapter| adapter.is_connected) {
            let Some(wifi) = &mut adapter.wifi else { continue };
            let known = before.iter().find(|other| other.id == adapter.id && other.is_connected).and_then(|other| other.wifi);
            *wifi = known.filter(|_| !is_due).unwrap_or_else(|| self.wifi_reader.read(wifi.id));
        }
    }

    fn find_fans(&mut self) {
        let fans = self.fans.read(self.readings.sensors.as_ref(), &self.readings.gpus);
        (self.readings.hidden_fans, self.readings.fans) = fans.into_iter().partition(|fan| self.fans.hides(&fan.id));
    }

    /// Counting the frames takes a little of every program that draws, so it only happens while the overlay shows them.
    fn wants_frame_rate(&self) -> bool {
        self.overlay.is_on && self.overlay.look(&self.look, &self.readings).shows(Section::FrameRate)
    }

    /// The graphics driver has to be asked for these, which can take a while and wakes up a card that sleeps. So while
    /// nobody looks at them, the history gets a value only now and then, and none on battery.
    fn wants_gpu_sensors(&self, time: f64) -> bool {
        let overlay = self.overlay.is_on.then(|| self.overlay.look(&self.look, &self.readings));
        let shows = |look: &Look| {
            look.shows(Section::GpuTemperature)
                || look.shows(Section::Fans) && self.readings.shown_fans(look).iter().any(|fan| fan.kind == Kind::Gpu)
        };
        shows(&self.look)
            || overlay.as_ref().is_some_and(shows)
            || self.panel.is_some()
            || time - self.last_gpu_reading >= GPU_INTERVAL && !matches!(self.readings.power, Some(Power::OnBattery(_)))
    }

    /// Brings back what an earlier NetMet has measured.
    fn restore_history(&mut self) {
        self.archive.know(self.fans.known(), self.drives.known());
        let stored = self.archive.load(self.start.elapsed().as_secs_f64(), archive::clock());
        self.past.restore(stored);
        self.fans.know(self.archive.names.fans.clone());
        self.drives.know(&self.archive.names.drives);
        self.find_gpus();
    }

    /// The history goes on for a graphics card with another number than before.
    fn find_gpus(&mut self) {
        for (old, new) in self.archive.update_gpus(&self.readings.gpus) {
            self.past.renumber_gpu(old, new);
        }
    }

    /// Stores the minute that has not ended yet.
    fn finish_history(&mut self) {
        if let Some(minute) = self.past.finish_minute() {
            self.archive.know(self.fans.known(), self.drives.known());
            self.archive.save(minute, archive::clock() - (self.start.elapsed().as_secs_f64() - minute.time));
        }
    }

    /// The last seven days as CSV.
    fn table(&self) -> String {
        let fans = self.readings.fans.iter().chain(&self.readings.hidden_fans);
        let style = archive::Style {
            decimal: &self.formatter.decimal,
            core: if self.has_threads { "Thread" } else { "Kern" },
            fans: fans.map(|fan| (fan.id.as_str(), fan.name.as_str())).collect(),
            drives: self.disks.iter().map(|disk| (disk.id.as_str(), disk.name.as_str())).collect(),
            adapters: self.adapters.iter().map(|adapter| (adapter.id.as_str(), adapter.name.as_str())).collect(),
        };
        self.archive.table(&self.past.minutes(), &style, self.start.elapsed().as_secs_f64(), archive::clock())
    }

    /// Adds the newest values to the history that the panel shows.
    fn remember(&mut self, time: f64, cores: Vec<f32>) {
        self.find_gpus();
        let Readings { history, disk, cpu, memory, gpus, sensors, power, fans, hidden_fans, .. } = &self.readings;
        let gpus = gpus.iter().map(|gpu| GpuSample {
            id: gpu.id,
            load: gpu.load,
            memory: gpu.memory.map(|memory| memory.share()),
            temperature: gpu.temperature,
        });
        // The first reading only starts the meters.
        let is_first = self.past.is_empty();
        let is_connected = self.adapters.iter().any(|adapter| !self.hidden_adapters.contains(&adapter.id));
        let has_disk = self.disks.iter().any(|disk| !self.hidden_disks.contains(&disk.id));
        let links = self.link_meter.update(&self.adapters);
        let sample = Sample {
            time,
            span: 0.0,
            extremes: None,
            links,
            network: (is_connected && !is_first).then(|| history.last()),
            disk: (has_disk && !is_first).then(|| disk.last()),
            cpu: *cpu,
            cores,
            cpu_temperature: sensors.as_ref().and_then(|sensors| sensors.cpu),
            package_temperature: sensors.as_ref().and_then(|sensors| sensors.package),
            fans: self
                .fans
                .speeds(fans.iter().chain(hidden_fans))
                .into_iter()
                .map(|speed| speed.map_or(f32::NAN, |speed| speed as f32))
                .collect(),
            drives: self.drives.temperatures(&self.disks, time, health::INTERVAL + self.refresh.seconds()),
            memory: memory.map(|memory| memory.share()),
            modules: sensors.iter().flat_map(|sensors| &sensors.memory).map(|celsius| celsius.map(|celsius| celsius as f32)).collect(),
            gpus: gpus.collect(),
            power: match power {
                Some(Power::OnBattery(watts) | Power::PluggedIn(watts)) => watts.map(f64::abs),
                None => None,
            },
        };
        let clock = archive::clock();
        if let Some(minute) = self.past.record(sample, (clock / history::MINUTE).floor() as i64) {
            self.archive.know(self.fans.known(), self.drives.known());
            self.archive.save(minute, clock - (time - minute.time));
        }
    }

    fn read_gpu_sensors(&mut self) {
        self.gpu_reader.read_sensors(&mut self.readings.gpus);
        self.readings.has_gpu_temperature = self.readings.gpus.first().is_some_and(|gpu| self.gpu_reader.has_thermometer(gpu));
    }

    fn draw_overlay(&mut self) {
        let look = self.overlay.look(&self.look, &self.readings);
        // If it fails, the old image stays until the next refresh.
        let _ = self.overlay.draw(&mut self.artist, &self.readings, &look, &self.formatter, self.panel.as_ref().map(|panel| panel.window));
    }

    fn draw(&mut self) {
        self.draw_overlay();
        if self.taskbars.is_empty() || !self.taskbars.iter().all(Taskbar::is_alive) {
            self.join_taskbars();
        }
        for index in 0..self.taskbars.len() {
            self.draw_display(index);
        }
    }

    /// Every screen can have its own scale, and its taskbar its own buttons.
    fn draw_display(&mut self, index: usize) {
        let taskbar = &mut self.taskbars[index];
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
        if let Some((_, drag)) = &self.drag {
            drag.highlight(&mut image);
        }
        if taskbar.show(&mut image, x).is_ok() {
            taskbar.slots = std::mem::take(&mut image.slots);
        }
    }

    fn follow_mouse(&mut self, x: i32) {
        // SAFETY: Plain call. It returns 0 if it fails.
        let threshold = unsafe { GetSystemMetrics(SM_CXDRAG) }.max(4);
        let Some((window, drag)) = &mut self.drag else { return };
        let Some(taskbar) = self.taskbars.iter().find(|taskbar| taskbar.window == *window) else { return };
        if drag.follow(x, &taskbar.slots, &mut self.look.order, threshold) {
            self.draw();
        }
    }

    /// The mouse button is up. Returns false if it was just a click.
    fn drop_segment(&mut self) -> bool {
        let Some((_, drag)) = self.drag.take().filter(|(_, drag)| drag.has_moved()) else { return false };
        if self.look.order != drag.before {
            self.look.order.save();
        }
        self.draw();
        self.draw_panel();
        true
    }

    fn cancel_drag(&mut self) {
        if let Some((_, drag)) = self.drag.take() {
            self.look.order = drag.before;
            self.draw();
            self.draw_panel();
        }
    }

    /// Adds the display to every taskbar that lacks it: at start, after the Explorer has been restarted, and when a screen
    /// has been connected.
    fn join_taskbars(&mut self) {
        let bars = taskbar::find_bars();
        let before = self.taskbars.len();
        // One that is only missing among the found ones stays.
        self.taskbars.retain(Taskbar::is_alive);
        let mut has_changed = self.taskbars.len() != before;
        for bar in &bars {
            if self.taskbars.iter().all(|taskbar| taskbar.bar != *bar)
                && let Ok(taskbar) = Taskbar::new(*bar)
            {
                self.taskbars.push(taskbar);
                has_changed = true;
            }
        }
        if !has_changed {
            return;
        }
        self.taskbars.sort_by_key(|taskbar| bars.iter().position(|bar| *bar == taskbar.bar).unwrap_or(usize::MAX));
        // The old window took the mouse with it.
        if let Some((_, drag)) = self.drag.take_if(|(window, _)| self.taskbars.iter().all(|taskbar| taskbar.window != *window)) {
            self.look.order = drag.before;
        }
        self.watch_taskbars();
    }

    fn watch_taskbars(&mut self) {
        // SAFETY: The callback matches the expected type and only runs in this thread's message loop.
        unsafe {
            for hook in self.hooks.drain(..) {
                let _ = UnhookWinEvent(hook);
            }
            let mut threads = Vec::new();
            for taskbar in &self.taskbars {
                let mut process = 0;
                let thread = GetWindowThreadProcessId(taskbar.bar, Some(&mut process));
                // Several taskbars can share a thread.
                if thread == 0 || threads.contains(&thread) {
                    continue;
                }
                threads.push(thread);
                let hook = SetWinEventHook(
                    EVENT_OBJECT_LOCATIONCHANGE,
                    EVENT_OBJECT_LOCATIONCHANGE,
                    None,
                    Some(taskbar_moved),
                    process,
                    thread,
                    WINEVENT_OUTOFCONTEXT | WINEVENT_SKIPOWNPROCESS,
                );
                if !hook.is_invalid() {
                    self.hooks.push(hook);
                }
            }
        }
    }

    /// The sections this device can show.
    fn present_sections(&self) -> Vec<Section> {
        Section::ALL.iter().map(|section| section.0).filter(|section| self.readings.has(*section)).collect()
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
                self.past.forget_network();
                self.readings.history = RateHistory::new(self.refresh.seconds());
                self.start_timer();
            }
            Action::Disk(id) => {
                self.hidden_disks.toggle(&id, HIDDEN_DISKS);
                self.past.forget_disk();
                self.readings.disk = RateHistory::new(self.refresh.seconds());
                self.start_timer();
            }
            Action::Section(section) => {
                self.look.toggle(section, &self.present_sections());
                // Otherwise it would only show up with the next refresh.
                if self.look.shows(Section::GpuTemperature) {
                    self.read_gpu_sensors();
                }
            }
            Action::Fan(id) => self.toggle_fan(&id),
            Action::HideFan(id) => {
                let is_in_taskbar =
                    |app: &Self| app.look.shows(Section::Fans) && app.readings.shown_fans(&app.look).iter().any(|fan| fan.id == id);
                if is_in_taskbar(self) {
                    self.toggle_fan(&id);
                }
                // The last part of the display stays.
                if !is_in_taskbar(self) {
                    self.fans.toggle_hidden(&id);
                    self.find_fans();
                }
            }
            Action::RenameFan(id, name) => {
                self.fans.rename(&id, &name);
                self.find_fans();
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
                if choice != self.refresh {
                    choose(&mut self.refresh, choice);
                    // Readings taken at another rate would distort the graph.
                    self.forget_rates();
                    self.start_timer();
                }
            }
            Action::TimeRange(choice) => choose(&mut self.time_range, choice),
            Action::CpuView(choice) => choose(&mut self.cpu_view, choice),
            Action::CpuHeat(choice) => choose(&mut self.cpu_heat, choice),
            Action::NetworkView(choice) => choose(&mut self.network_view, choice),
            Action::DiskView(choice) => choose(&mut self.disk_view, choice),
            Action::Overlay => self.overlay.toggle(),
            Action::OverlaySection(section) => {
                let look = self.overlay.look(&self.look, &self.readings);
                self.overlay.toggle_section(section, &look, &self.present_sections());
            }
            Action::FollowTaskbar => self.overlay.follow_taskbar(),
            Action::TemperatureUnit(choice) => choose(&mut self.look.temperature, choice),
            Action::VideoMemoryUnit(choice) => choose(&mut self.look.video_memory, choice),
            Action::Language(choice) => {
                choose(&mut self.language, choice);
                choice.apply();
                // Their names are in the old language.
                self.find_fans();
            }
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
        self.look_for_panel();
        self.draw_panel();
    }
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
