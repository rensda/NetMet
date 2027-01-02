use super::pages::{Corner, Facts, Frame, HEIGHT, LOWEST, NEW_NAME, WIDTH, devices, disk_title, scene};
use super::paint::{Pictures, Ruler, paint};
use super::scene::{Element, Mark, Picture};
use super::*;
use crate::draw::{Artist, Image, Readings, tests::look};
use crate::fans::Fan;
use crate::gpu::Gpu;
use crate::health::{Drives, Health};
use crate::history::{Excerpt, GpuSample, History, Sample};
use crate::language::{Language, tr};
use crate::links::{Frames, LinkSample, Packets, Wifi};
use crate::look::{
    self, Choice, Colors, CpuHeat, CpuView, Design, DiskView, Graph, Layout, Look, NetworkView, Refresh, Section, TimeRange,
    VideoMemoryUnit,
};
use crate::measure::{BandwidthUnit, Battery, ByteCounters, Formatter, Memory, Power, Rate, TemperatureUnit};
use crate::sensors::{Sensors, Service};
use crate::sources::{Adapter, Disk};
use std::cell::RefCell;

/// A PC with everything there is, except for a battery.
struct Fixture {
    readings: Readings,
    history: Excerpt,
    look: Look,
    refresh: Refresh,
    cpu_view: CpuView,
    cpu_heat: CpuHeat,
    network_view: NetworkView,
    disk_view: DiskView,
    has_threads: bool,
    adapters: Vec<Adapter>,
    hidden_adapters: look::List,
    disks: Vec<Disk>,
    hidden_disks: look::List,
    drives: Drives,
    letters: Vec<(u32, char)>,
    overlay_is_on: bool,
    overlay_look: Option<Look>,
    shortcut: (String, String),
    service: Service,
    can_update: bool,
    dark: bool,
}

const GPU: Id = (0, 1);
const STANDARD: Frame = Frame { width: WIDTH, height: HEIGHT, grip: Some(Corner { is_right: false, is_bottom: false }) };

fn low(height: f32) -> Frame {
    Frame { height, ..STANDARD }
}

fn sized(width: f32, height: f32) -> Frame {
    Frame { width, height, ..STANDARD }
}

const BATTERY: Battery = Battery { health: Some(0.92), cycles: Some(212), minutes_left: Some(222) };

impl Fixture {
    fn new() -> Self {
        let mut history = History::default();
        let mut readings = crate::draw::tests::readings(None);
        for second in 0..=60 {
            let x = f64::from(second);
            let peak = |at: f64, width: f64| (-((x - at) / width).powi(2)).exp();
            let noise = 0.5 + 0.5 * (x * 1.9).sin() * (x * 0.7).cos();
            let network = Rate {
                upload: 125_000.0 * (0.1 + 0.08 * noise + 0.35 * peak(8.0, 2.0) + 0.5 * peak(24.0, 1.5) + 0.65 * peak(33.0, 2.0)),
                download: 125_000.0
                    * (0.15 + 0.1 * noise + 1.3 * peak(7.0, 1.8) + 1.4 * peak(33.0, 1.2) + 1.6 * peak(46.0, 1.3) + peak(60.0, 2.0)),
            };
            let disk = Rate {
                download: 1e6 * (0.02 + 0.03 * noise + 0.75 * peak(56.0, 3.0)),
                upload: 1e6 * (0.05 * noise + 0.3 * peak(20.0, 3.0)),
            };
            readings.history.push(network);
            readings.disk.push(disk);
            history.push(Sample {
                time: x,
                network: Some(network),
                links: Vec::new(),
                disk: Some(disk),
                cpu: Some(0.06 + 0.04 * noise + 0.4 * peak(23.0, 3.0)),
                cores: Vec::new(),
                cpu_temperature: Some(54.0 + 5.0 * (x / 60.0) + 3.0 * peak(24.0, 6.0)),
                package_temperature: Some(82.0 + 7.0 * (x / 60.0) + 3.0 * peak(24.0, 6.0)),
                fans: [2850.0, 1180.0, 0.0, 820.0, 790.0, 640.0]
                    .map(|speed| (speed * (1.0 + 0.01 * noise + if speed > 2000.0 { 0.0 } else { 0.35 * peak(28.0, 9.0) })) as f32)
                    .to_vec(),
                drives: vec![(46.0 + 6.0 * x / 60.0 + 3.0 * peak(56.0, 5.0)) as f32, 41.0],
                memory: Some(0.43 + 0.01 * (x / 9.0).sin()),
                modules: vec![Some((40.0 + 1.3 * x / 60.0) as f32), Some((41.4 + 1.2 * x / 60.0) as f32)],
                gpus: vec![GpuSample {
                    id: GPU,
                    load: Some(0.02 + 0.015 * noise + 0.2 * peak(39.0, 3.0)),
                    memory: Some(0.24 + 0.05 * peak(39.0, 4.0)),
                    temperature: Some(45.0 + 5.0 * peak(42.0, 6.0)),
                }],
                power: Some(12.0 + 5.0 * peak(23.0, 3.0) + noise),
                ..Default::default()
            });
        }
        let gigabytes = |used: f64, total: u64| Memory { used: (used * (1u64 << 30) as f64) as u64, total: total << 30 };
        readings.cpu = Some(0.08);
        readings.memory = Some(gigabytes(13.7, 32));
        let name = "NVIDIA GeForce RTX 4070".to_string();
        readings.gpus =
            vec![Gpu { id: GPU, name, load: Some(0.01), memory: Some(gigabytes(2.9, 12)), temperature: Some(45.0), fan: Some(0.0) }];
        readings.sensors = Some(Sensors {
            cpu: Some(59.0),
            package: Some(89.0),
            has_package: true,
            memory: vec![Some(41.3), Some(42.6)],
            fans: Vec::new(),
            counts_frames: true,
        });
        let adapter = |name: &str, description: &str, is_connected| Adapter {
            id: name.to_lowercase(),
            name: name.into(),
            description: description.into(),
            is_connected,
            ..Default::default()
        };
        let disk = |number: u32, name: &str| Disk { id: number.to_string(), name: name.into(), number, counters: ByteCounters::default() };
        Self {
            readings,
            history: history.excerpt(TimeRange::One),
            look: Look { design: Design::Tiles, ..look(Section::ALL.iter().map(|section| section.0).collect()) },
            refresh: Refresh::One,
            cpu_view: CpuView::Total,
            cpu_heat: CpuHeat::Cpu,
            network_view: NetworkView::Bandwidth,
            disk_view: DiskView::Traffic,
            has_threads: false,
            adapters: vec![
                adapter("Ethernet", "Intel(R) Ethernet Controller I226-V", true),
                adapter("WLAN", "Intel(R) Wi-Fi 7 BE200 320MHz", true),
                adapter("Tailscale", "Tailscale", false),
            ],
            hidden_adapters: look::List(vec!["tailscale".into()]),
            disks: vec![disk(0, "Samsung SSD 990 PRO 2TB"), disk(1, "WD Blue SN580")],
            hidden_disks: look::List::default(),
            drives: Drives::with(&[
                ("0", Health { temperature: Some(52.0), wear: Some(0.04), written: Some(56_579_400_000_000), warning: None }),
                ("1", Health { temperature: Some(41.0), wear: Some(0.0), written: Some(812_000_000_000), warning: None }),
            ]),
            letters: vec![(0, 'C'), (1, 'D')],
            overlay_is_on: true,
            overlay_look: None,
            shortcut: ("Tastenkombination festlegen …".into(), "Schaltet das Overlay in allen Programmen ein und aus".into()),
            service: Service::Current,
            can_update: true,
            dark: true,
        }
    }

    /// An hour with a busy phase every now and then, seen in this range. Longer ranges have the same over more time.
    fn with_range(mut self, range: TimeRange) -> Self {
        let mut history = History::default();
        let stretch = (range.seconds() / 3600.0).max(1.0);
        for second in 0..=3700 {
            let x = f64::from(second);
            let noise = 0.5 + 0.5 * (x * 1.9).sin() * (x * 0.7).cos();
            let busy = [400.0, 1900.0, 2700.0, 3300.0, 3600.0].map(|at: f64| (-((x - at) / 45.0).powi(2)).exp()).iter().sum::<f64>();
            let rate = Rate { upload: 60_000.0 * (0.2 * noise + busy), download: 110_000.0 * (0.3 * noise + busy) };
            let sample = Sample {
                time: x * stretch,
                network: Some(rate),
                links: Vec::new(),
                disk: Some(rate),
                cpu: Some(0.06 + 0.06 * noise + 0.5 * busy),
                cores: Vec::new(),
                drives: vec![(44.0 + 9.0 * busy) as f32, 41.0],
                cpu_temperature: Some(60.0 + 3.0 * (x / 300.0).sin() + 15.0 * busy),
                package_temperature: Some(68.0 + 4.0 * (x / 300.0).sin() + 18.0 * busy),
                fans: vec![2850.0, (900.0 + 500.0 * busy) as f32],
                memory: Some(0.43 + 0.05 * (x / 500.0).sin()),
                modules: vec![Some((40.0 + 3.0 * busy) as f32), Some((44.0 + 4.0 * busy) as f32)],
                gpus: vec![GpuSample {
                    id: GPU,
                    load: Some(0.05 * noise + 0.3 * busy),
                    memory: Some(0.24),
                    temperature: Some(45.0 + 9.0 * busy),
                }],
                power: Some(12.0 + 5.0 * busy + noise),
                ..Default::default()
            };
            history.record(sample, (x * stretch / 60.0) as i64);
        }
        self.history = history.excerpt(range);
        self
    }

    /// Shows this many cores, each with a busy phase at another time.
    fn with_cores(mut self, count: usize) -> Self {
        let span = self.history.range.seconds();
        for sample in &mut self.history.samples {
            let load = |index: usize| {
                let x = sample.time / span * 60.0 + index as f64 * 17.0;
                let noise = 0.5 + 0.5 * (x * 1.9).sin() * (x * 0.7).cos();
                (0.03 + 0.09 * noise + 0.88 * (-((x % 60.0 - 30.0) / 5.0).powi(2)).exp()) as f32
            };
            sample.cores = (0..count).map(load).collect();
        }
        self.cpu_view = CpuView::Cores;
        self
    }

    /// Shows how well Ethernet and Wi-Fi work, with a bad phase of the latter.
    fn with_quality(mut self) -> Self {
        let span = self.history.range.seconds();
        for sample in &mut self.history.samples {
            let x = sample.time / span * 60.0;
            let noise = 0.5 + 0.5 * (x * 1.9).sin() * (x * 0.7).cos();
            let bad = (-((x % 60.0 - 38.0) / 5.0).powi(2)).exp();
            let ethernet = LinkSample { id: "ethernet".into(), packets: 900, lost: u32::from(sample.time == 20.0), ..Default::default() };
            let wifi = LinkSample {
                id: "wlan".into(),
                packets: 1000,
                lost: (30.0 * bad) as u32,
                errors: (4.0 * bad).round() as u32,
                frames: 500,
                repeated: Some((25.0 + 20.0 * noise + 150.0 * bad) as u32),
                signal: Some((-56.0 - 3.0 * noise - 18.0 * bad) as f32),
            };
            sample.links = vec![ethernet, wifi];
        }
        for (adapter, speeds) in self.adapters.iter_mut().zip([(2_500_000_000, 2_500_000_000), (1_201_000_000, 864_800_000)]) {
            (adapter.receive_speed, adapter.send_speed) = (Some(speeds.0), Some(speeds.1));
        }
        self.adapters[0].packets = Packets { received_lost: 12, sent_lost: 3, ..Default::default() };
        self.adapters[1].packets =
            Packets { received_lost: 1_284, sent_lost: 31, received_errors: 187, sent_errors: 4, ..Default::default() };
        let frames = Some(Frames { sent: 2_418_007, repeated: 184_221 });
        self.adapters[1].wifi = Some(Wifi { signal: Some(-57.0), frames, ..Default::default() });
        self.network_view = NetworkView::Quality;
        self
    }

    /// Memory modules with these temperatures, which were a little lower before.
    fn set_modules(&mut self, modules: &[Option<f64>]) {
        for sample in &mut self.history.samples {
            let before = |celsius: f64| (celsius - 4.0 + sample.time / 15.0) as f32;
            sample.modules = modules.iter().map(|celsius| celsius.map(before)).collect();
        }
        self.history.extremes.modules = modules.iter().map(|celsius| celsius.map(|celsius| (celsius - 4.0, celsius))).collect();
        self.readings.sensors = Some(Sensors { memory: modules.to_vec(), ..Default::default() });
    }

    fn facts(&self) -> Facts<'_> {
        thread_local! {
            static GERMAN: &'static Formatter = Box::leak(Box::new(Formatter { decimal: ",".into() }));
        }
        Facts {
            readings: &self.readings,
            history: &self.history,
            look: &self.look,
            formatter: GERMAN.with(|formatter| *formatter),
            refresh: self.refresh,
            cpu_view: self.cpu_view,
            cpu_heat: self.cpu_heat,
            network_view: self.network_view,
            disk_view: self.disk_view,
            drives: &self.drives,
            has_threads: self.has_threads,
            adapters: &self.adapters,
            hidden_adapters: &self.hidden_adapters,
            disks: &self.disks,
            hidden_disks: &self.hidden_disks,
            letters: &self.letters,
            overlay_is_on: self.overlay_is_on,
            overlay_look: self.overlay_look.as_ref().unwrap_or(&self.look),
            overlay_has_choice: self.overlay_look.is_some(),
            transparency: 30,
            shortcut: (tr(&self.shortcut.0).into(), tr(&self.shortcut.1).into()),
            service: self.service,
            starts_at_login: true,
            can_update: self.can_update,
            version: "1.2.0",
            language: Language::Automatic,
            dark: self.dark,
        }
    }

    fn scene(&self, state: &State) -> Scene {
        self.scene_in(STANDARD, state)
    }

    fn scene_in(&self, frame: Frame, state: &State) -> Scene {
        // About as wide as Segoe UI.
        scene(&self.facts(), state, frame, &|text, size, _| text.chars().count() as f32 * size * 0.5)
    }

    fn devices(&self) -> Vec<Device> {
        devices(&self.readings, &self.look)
    }
}

fn on(page: Page) -> State {
    let mut state = State::new(Device::Network);
    state.show(page);
    state.weights = crate::look::Weight::ALL.iter().map(|weight| weight.0).collect();
    state
}

const PAGES: [Page; 11] = [
    Page::Device(Device::Network),
    Page::Device(Device::Disk),
    Page::Device(Device::Cpu),
    Page::Device(Device::Gpu),
    Page::Device(Device::Memory),
    Page::Device(Device::Cooling),
    Page::Device(Device::Power),
    Page::Looks,
    Page::Units,
    Page::Overlay,
    Page::System,
];

const COOLING: Page = Page::Device(Device::Cooling);

fn middle(scene: &Scene, key: &str) -> (f32, f32) {
    scene.find(key).unwrap_or_else(|| panic!("no {key}")).visible().middle()
}

/// Clicks an element and returns what follows.
fn click(fixture: &Fixture, state: &mut State, key: &str) -> Effect {
    let scene = fixture.scene(state);
    let point = middle(&scene, key);
    state.press(point, &scene, &fixture.look.order);
    state.release(point, &fixture.scene(state))
}

fn keys(scene: &Scene) -> Vec<&str> {
    scene.elements.iter().map(|element| element.key.as_str()).collect()
}

fn has(scene: &Scene, key: &str) -> bool {
    scene.find(key).is_some()
}

// MARK: Layout

#[test]
fn everything_stays_inside_and_nothing_to_click_overlaps() {
    for language in [Language::German, Language::English] {
        language.apply();
        check_places();
    }
}

fn check_places() {
    let mut fixture = Fixture::new();
    for (power, frame) in [
        (None, STANDARD),
        (Some(Power::PluggedIn(Some(36.2))), STANDARD),
        (None, sized(701.0, 650.0)),
        (None, sized(WIDTH, 1000.0)),
        (Some(Power::PluggedIn(Some(36.2))), sized(1000.0, HEIGHT)),
        (None, Frame { grip: None, ..sized(1920.0, 1032.0) }),
    ] {
        fixture.readings.power = power;
        fixture.readings.battery = power.map(|_| BATTERY);
        for page in PAGES {
            let scene = fixture.scene_in(frame, &on(page));
            let whole = Area::new(0.0, 0.0, frame.width, frame.height);
            for element in &scene.elements {
                // The rest of a long list waits below.
                let Area { left, top, right, bottom } = if element.clip.is_some() { element.visible() } else { element.area };
                assert!(
                    left >= 0.0 && top >= 0.0 && right <= frame.width && bottom <= frame.height,
                    "{page:?}: {} {:?}",
                    element.key,
                    element.area
                );
                assert!(element.clip.is_some() || !element.visible().is_empty(), "{page:?}: {}", element.key);
            }
            let active: Vec<_> = scene.elements.iter().filter(|element| !matches!(element.act, Act::None)).collect();
            for (index, a) in active.iter().enumerate() {
                for b in &active[index + 1..] {
                    assert_ne!(a.key, b.key, "{page:?}");
                    assert_ne!(a.id(), b.id(), "{page:?}: {} {}", a.key, b.key);
                    let common = a.visible().cut(&b.visible());
                    assert!(common.width() < 0.1 || common.height() < 0.1, "{page:?}: {} on {}", a.key, b.key);
                }
            }
            for mark in &scene.marks {
                if let Mark::Text { text, place, .. } = mark {
                    assert!(whole.contains(*place) || place.1 > frame.height, "{page:?}: {text} at {place:?}");
                }
            }
        }
    }
}

#[test]
fn a_larger_panel_gives_its_room_to_the_chart() {
    let mut fixture = Fixture::new().with_cores(16);
    let state = on(Page::Device(Device::Cpu));
    let large = sized(1200.0, 900.0);
    let (before, after) = (fixture.scene(&state), fixture.scene_in(large, &state));
    let grown = |before: Area, after: Area| (after.width() - before.width(), after.height() - before.height());
    assert_eq!(grown(before.plot.unwrap(), after.plot.unwrap()), (560.0, 253.0));
    assert!(cores(&after)[15].area.width() > 1.5 * cores(&before)[15].area.width());
    fixture.cpu_view = CpuView::Total;
    let (before, after) = (fixture.scene(&state), fixture.scene_in(large, &state));
    assert_eq!(grown(before.plot.unwrap(), after.plot.unwrap()), (560.0, 253.0));
    // The columns below spread, but a switch stays close to its name.
    let place = |scene: &Scene, key: &str| scene.find(key).unwrap().area;
    let (narrow, wide) = (place(&before, "section:cpu"), place(&after, "section:cpu"));
    assert_eq!((wide.top - narrow.top, wide.width()), (253.0, 1.5 * narrow.width()));
    assert!(wide.left > narrow.left + 100.0 && place(&after, "sensors").left > wide.right);
    assert_eq!(place(&after, "quit").right - place(&before, "quit").right, 560.0);

    // Settings stay together in the middle.
    let scene = fixture.scene_in(sized(1920.0, 1032.0), &on(Page::Looks));
    let (first, last) = (place(&scene, "design:tiles"), place(&scene, "weight:bold"));
    assert_eq!((first.left, last.right), (560.0, 1360.0));
}

#[test]
fn a_higher_panel_shows_more_of_a_long_list() {
    let mut fixture = Fixture::new();
    for index in 0..4 {
        let name = format!("Ethernet {index}");
        let (id, description) = (name.clone(), "USB".into());
        fixture.adapters.push(Adapter { id, name, description, is_connected: false, ..Default::default() });
    }
    let state = on(Page::Device(Device::Network));
    for (height, overflow) in [(HEIGHT, 120.0), (HEIGHT + 100.0, 70.0), (HEIGHT + 256.0, 0.0), (1000.0, 0.0)] {
        let scene = fixture.scene_in(low(height), &state);
        assert_eq!(scene.column_overflow, overflow, "{height}");
        let last = scene.elements.iter().filter(|element| element.key.starts_with("adapter:")).map(|row| row.visible().bottom);
        assert!(last.fold(0.0, f32::max) <= scene.page.bottom, "{height}");
    }
}

#[test]
fn edges_and_corners_can_be_dragged() {
    let frame = sized(800.0, 700.0);
    for (point, edges) in [
        ((0.0, 0.0), (-1, -1)),
        ((11.0, 3.0), (-1, -1)),
        ((13.0, 3.0), (0, -1)),
        ((790.0, 11.0), (1, -1)),
        ((3.0, 300.0), (-1, 0)),
        ((796.0, 300.0), (1, 0)),
        ((799.0, 699.0), (1, 1)),
        ((400.0, 697.0), (0, 1)),
        ((8.0, 690.0), (-1, 1)),
        ((8.0, 300.0), (0, 0)),
        ((400.0, 350.0), (0, 0)),
    ] {
        assert_eq!(frame.edges_at(point), edges, "{point:?}");
        assert_eq!(Frame { grip: None, ..frame }.edges_at(point), (0, 0), "maximized");
    }
}

#[test]
fn the_panel_can_be_maximized() {
    let fixture = Fixture::new();
    let mut state = on(Page::Device(Device::Network));
    assert!(matches!(click(&fixture, &mut state, "maximize"), Effect::Maximize));
    let lines = |scene: &Scene| {
        scene
            .marks
            .iter()
            .filter(|mark| matches!(mark, Mark::Curve { width: 1.25, points, .. } if points.len() == 2 && points[0].0 < 12.0))
            .count()
    };
    let scene = fixture.scene(&state);
    assert_eq!((scene.find("maximize").unwrap().name.as_str(), lines(&scene)), ("Maximieren", 2));
    let scene = fixture.scene_in(Frame { grip: None, ..STANDARD }, &state);
    assert_eq!((scene.find("maximize").unwrap().name.as_str(), lines(&scene)), ("Wiederherstellen", 0));
}

#[test]
fn the_panel_can_be_pinned() {
    let fixture = Fixture::new();
    let mut state = on(Page::Device(Device::Network));
    assert!(matches!(click(&fixture, &mut state, "pin"), Effect::Pin));
    let pin = |state: &State| fixture.scene(state).find("pin").unwrap().clone();
    assert!(!pin(&state).on && pin(&state).name == "Immer geöffnet lassen");
    assert!(pin(&state).area.left > fixture.scene(&state).find("page:system").unwrap().area.right);

    // Only a pinned one moves with the mouse, and only from where nothing else is.
    let scene = fixture.scene(&state);
    let empty = (WIDTH / 2.0, scene.find("quit").unwrap().area.top - 20.0);
    assert!(matches!(state.press(empty, &scene, &Order::default()), Effect::Draw));
    state.is_pinned = true;
    assert!(pin(&state).on);
    assert!(matches!(state.press(empty, &scene, &Order::default()), Effect::Move));
    assert!(matches!(state.press(middle(&scene, "tab:network"), &scene, &Order::default()), Effect::Draw));
    state.interrupt();
    state.list = Some(List::Range);
    let scene = fixture.scene(&state);
    assert!(matches!(state.press(empty, &scene, &Order::default()), Effect::Draw), "only closes the list");
    assert!(matches!(state.key(Key::Escape, &scene), Effect::Close));
}

#[test]
fn a_pinned_panel_rests_without_the_keyboard() {
    let name = |is_old| Some(Rename { id: "/fan/5".into(), name: "Hinten".into(), is_old });
    let mut state = State { records: true, list: Some(List::Range), shows_focus: true, rename: name(false), ..on(COOLING) };
    assert!(matches!(state.rest(), Effect::Perform(Action::RenameFan(id, name)) if id == "/fan/5" && name == "Hinten"));
    assert!(!state.records && state.list.is_none() && !state.shows_focus && state.rename.is_none());
    state.rename = name(true);
    assert!(matches!(state.rest(), Effect::Draw));
}

#[test]
fn a_tab_can_be_dragged_across_a_wide_panel() {
    let fixture = Fixture::new();
    let mut state = on(Page::Device(Device::Network));
    let scene = fixture.scene_in(sized(1600.0, LOWEST), &state);
    state.press(middle(&scene, "tab:network"), &scene, &Order::default());
    let Effect::Arrange(order) = state.move_mouse((1500.0, 50.0), &scene, &fixture.devices(), 4.0) else { panic!() };
    let mut after = [[Device::Network.segment()], [Device::Memory.segment()]];
    order.sort(&mut after, |segment| segment);
    assert_eq!(after[1], [Device::Network.segment()]);
}

#[test]
fn every_setting_can_be_reached() {
    let fixture = Fixture::new();
    let mut found: Vec<String> = Vec::new();
    for page in PAGES {
        for list in [None, Some(List::Unit), Some(List::Range), Some(List::Refresh)] {
            let state = State { list, ..on(page) };
            found.extend(keys(&fixture.scene(&state)).into_iter().map(String::from));
        }
    }
    let mut wanted =
        vec!["startup", "update", "reset-order", "export", "overlay", "transparency", "shortcut", "sensors", "pin", "maximize", "quit"];
    wanted.extend(["adapter:tailscale", "disk:1", "hide:/fan/5", "fan:/fan/5", "rename:/fan/5"]);
    wanted.iter().for_each(|key| assert!(found.iter().any(|other| other == key), "{key}"));
    fn all<C: Choice>(prefix: &str) -> Vec<String> {
        C::ALL.iter().map(|choice| format!("{prefix}:{}", choice.1)).collect()
    }
    let mut choices = all::<Design>("design");
    choices.extend([all::<Colors>("color"), all::<Graph>("graph"), all::<Layout>("layout"), all::<BandwidthUnit>("unit")].concat());
    choices.extend(
        [
            all::<look::Font>("font"),
            all::<look::Size>("size"),
            all::<Weight>("weight"),
            all::<Refresh>("refresh"),
            all::<TimeRange>("range"),
            all::<CpuView>("view"),
            all::<Language>("language"),
            all::<CpuHeat>("heat"),
            all::<NetworkView>("view"),
            all::<DiskView>("disk-view"),
        ]
        .concat(),
    );
    choices.extend([all::<crate::icons::IconSet>("icons"), all::<TemperatureUnit>("temperature"), all::<VideoMemoryUnit>("vram")].concat());
    let in_taskbar = Section::ALL.iter().filter(|section| section.0 != Section::Power && !section.0.is_for_overlay_only());
    choices.extend(in_taskbar.map(|section| format!("section:{}", section.1)));
    choices
        .extend(Section::ALL.iter().filter(|section| section.0 != Section::Power).map(|section| format!("overlay-section:{}", section.1)));
    for key in choices {
        assert!(found.contains(&key), "{key}");
    }
}

#[test]
fn what_the_device_lacks_is_not_there() {
    let mut fixture = Fixture::new();
    assert!(!has(&fixture.scene(&on(Page::System)), "tab:power"));
    fixture.readings.has_disk = false;
    fixture.readings.gpus.clear();
    fixture.readings.has_gpu_temperature = false;
    fixture.readings.sensors = None;
    fixture.readings.fans.clear();
    fixture.service = Service::Unavailable;
    fixture.can_update = false;
    let tabs =
        |scene: &Scene| scene.elements.iter().filter(|element| element.role == Role::Tab).map(|tab| tab.key.clone()).collect::<Vec<_>>();
    let system = fixture.scene(&on(Page::System));
    assert_eq!(tabs(&system), ["tab:network", "tab:cpu", "tab:memory"]);
    for key in ["update", "section:gpu", "section:disk", "section:cpuTemperature", "section:fans", "section:power"] {
        assert!(!has(&system, key), "{key}");
    }
    let cpu = fixture.scene(&on(Page::Device(Device::Cpu)));
    for key in ["sensors", "value:Temperatur", "value:CPU", "value:CPU Package", "heat:package", "temperature:celsius"] {
        assert!(!has(&cpu, key), "{key}");
    }
    assert!(!has(&fixture.scene(&on(Page::Units)), "vram:percent"));
    // A tab that has just gone leads to the first one.
    assert_eq!(fixture.scene(&on(Page::Device(Device::Gpu))).find("title").unwrap().name, "Netzwerk");
}

#[test]
fn missing_values_get_a_dash() {
    let mut fixture = Fixture::new();
    fixture.readings.sensors = Some(Sensors::default());
    let cpu = fixture.scene(&on(Page::Device(Device::Cpu)));
    assert_eq!(cpu.find("value:Temperatur").unwrap().name, "Temperatur: gerade kein Messwert");
    fixture.readings.power = Some(Power::OnBattery(None));
    let power = fixture.scene(&on(Page::Device(Device::Power)));
    assert_eq!(power.find("detail").unwrap().name, "gerade kein Messwert");
    assert_eq!(power.find("tab:power").unwrap().name, "Strom: –");
}

#[test]
fn every_memory_module_has_a_row() {
    let mut fixture = Fixture::new();
    let page = on(Page::Device(Device::Memory));
    for count in [1, 2, 4, 8] {
        let modules: Vec<_> = (0..count).map(|index| (index != 2).then_some(40.0 + index as f64)).collect();
        fixture.readings.sensors = Some(Sensors { memory: modules, ..Default::default() });
        let scene = fixture.scene(&page);
        let rows: Vec<_> = scene.elements.iter().filter(|element| element.key.starts_with("value:Riegel")).collect();
        assert_eq!(rows.len(), count);
        assert_eq!(rows[0].name, if count == 1 { "Riegel: 40 °C" } else { "Riegel 1: 40 °C" });
        if count > 2 {
            assert_eq!(rows[2].name, "Riegel 3: gerade kein Messwert");
        }
        // More than four scroll.
        assert_eq!(rows.iter().all(|row| row.visible().height() == row.area.height()), count <= 4, "{count}");
        assert!(has(&scene, "section:memoryTemperature") && has(&scene, "temperature:fahrenheit"));
    }
    fixture.readings.sensors = Some(Sensors::default());
    let scene = fixture.scene(&page);
    assert!(has(&scene, "no-modules") && !has(&scene, "section:memoryTemperature") && !has(&scene, "sensors"));
    fixture.service = Service::Outdated;
    assert!(has(&fixture.scene(&page), "sensors-update"));
    (fixture.service, fixture.readings.sensors) = (Service::Missing, None);
    assert!(has(&fixture.scene(&page), "sensors"));
    fixture.service = Service::Unavailable;
    assert!(!has(&fixture.scene(&page), "sensors"));
}

/// The names of the charts of temperatures and fans.
fn charts(scene: &Scene) -> Vec<&str> {
    scene.elements.iter().filter(|element| element.key.starts_with("chart:")).map(|element| element.name.as_str()).collect()
}

#[test]
fn every_fan_has_a_line_of_its_own() {
    let mut fixture = Fixture::new();
    let scene = fixture.scene(&on(COOLING));
    let names = [
        "CPU",
        "CPU Package",
        "GPU",
        "SSD",
        "RAM 1",
        "RAM 2",
        "AIO-Pumpe",
        "CPU-Lüfter",
        "Grafikkarte",
        "Gehäuse 1",
        "Gehäuse 2",
        "Gehäuse 3",
    ];
    let found: Vec<_> = charts(&scene).into_iter().map(|name| name.split(": ").next().unwrap().to_string()).collect();
    assert_eq!(found, names);
    assert!(charts(&scene).contains(&"Grafikkarte: steht"));
    assert_eq!(scene.find("tab:cooling").unwrap().name, "Kühlung: 59°, 1.180");
    for id in 0..6 {
        let [line, name, switch] = ["chart", "rename", "fan"].map(|kind| scene.find(&format!("{kind}:/fan/{id}")).unwrap().visible());
        assert_eq!((line.left, line.right), (21.0, WIDTH - 21.0), "over the whole width");
        let eye = scene.find(&format!("hide:/fan/{id}")).unwrap().visible();
        assert!(name.right < switch.left && switch.right < eye.left);
        for part in [name, switch] {
            assert!(part.top >= line.top && part.bottom <= line.bottom && !part.is_empty(), "{id}: {part:?} in {line:?}");
        }
    }

    // Without a single thermometer.
    fixture.drives = Drives::default();
    fixture.readings.sensors = None;
    fixture.readings.has_gpu_temperature = false;
    fixture.readings.fans.retain(|fan| fan.id == "/fan/3");
    assert_eq!(charts(&fixture.scene(&on(COOLING))).len(), 1);
}

#[test]
fn the_cooling_page_shows_every_memory_module() {
    let mut fixture = Fixture::new();
    let page = on(COOLING);
    for count in [0, 1, 2, 3, 4, 8] {
        let modules: Vec<_> = (0..count).map(|index| (index != 2).then_some(40.0 + index as f64)).collect();
        fixture.set_modules(&modules);
        let scene = fixture.scene(&page);
        let tiles: Vec<_> = scene.elements.iter().filter(|element| element.key.starts_with("chart:RAM")).collect();
        assert_eq!(tiles.len(), count);
        if count == 1 {
            assert_eq!(tiles[0].name, "RAM: 40 °C");
        }
        if count > 2 {
            assert_eq!([&tiles[0].name, &tiles[2].name], ["RAM 1: 40 °C", "RAM 3: –"]);
        }
        let gpu = scene.find("chart:GPU").unwrap().area;
        let fan = scene.find("chart:/fan/0").unwrap().area;
        for (index, tile) in tiles.iter().enumerate() {
            assert!(tile.area.left >= 21.0 && tile.area.right <= WIDTH - 21.0, "{count}: {:?}", tile.area);
            assert!(tile.area.top > gpu.bottom && tile.area.bottom < fan.top, "{count}: {:?}", tile.area);
            assert!(tiles[..index].iter().all(|other| other.area.cut(&tile.area).is_empty()), "{count}: {index}");
        }
    }
}

#[test]
fn any_number_of_fans_fits() {
    let mut fixture = Fixture::new();
    let one = fixture.readings.fans.pop().unwrap();
    for count in [1, 2, 7, 8, 9, 16, 30] {
        fixture.readings.fans = (0..count).map(|index| Fan { id: format!("/fan/{index}"), ..one.clone() }).collect();
        for (width, height) in [(WIDTH, HEIGHT), (WIDTH, LOWEST), (1400.0, 900.0)] {
            let mut state = on(COOLING);
            let scene = fixture.scene_in(sized(width, height), &state);
            assert_eq!(scene.column_overflow > 0.0, count > if height > 800.0 { 15 } else { 8 }, "{count}: {height}");
            let areas: Vec<_> = (0..count).map(|index| scene.find(&format!("chart:/fan/{index}")).unwrap().area).collect();
            assert!(areas.iter().all(|area| (36.0..=96.0).contains(&area.height())), "{count}: {areas:?}");
            assert!(areas.windows(2).all(|pair| (pair[0].bottom - pair[1].top).abs() < 0.01), "one below the other");
            // The tab key gets to the last one.
            let last = format!("fan:/fan/{}", count - 1);
            state.focus_element(super::scene::id(&last), &scene);
            let scene = fixture.scene_in(sized(width, height), &state);
            let switch = scene.find(&last).unwrap();
            assert!((switch.visible().height() - switch.area.height()).abs() < 0.01, "{count}: {height}");
            assert!(switch.area.bottom <= scene.page.bottom);
        }
    }
}

#[test]
fn the_mouse_reads_all_fans_at_one_moment() {
    let fixture = Fixture::new();
    let scene = fixture.scene(&on(COOLING));
    let now = charts(&scene).into_iter().map(String::from).collect::<Vec<_>>();
    for key in ["chart:/fan/3", "chart:CPU", "chart:RAM 2"] {
        let area = scene.find(key).unwrap().area;
        let then = fixture.scene(&State { mouse: Some((area.middle().0 + 30.0, area.middle().1)), ..on(COOLING) });
        assert_ne!(now, charts(&then), "{key}");
        assert!(texts(&then).iter().any(|text| text.starts_with("Werte vor ")), "{:?}", texts(&then));
    }
}

#[test]
fn fans_are_switched_one_by_one() {
    let mut fixture = Fixture::new();
    let mut state = on(COOLING);
    let is_on = |fixture: &Fixture, id: usize| fixture.scene(&on(COOLING)).find(&format!("fan:/fan/{id}")).unwrap().on;
    assert_eq!([0, 1, 2].map(|id| is_on(&fixture, id)), [true, true, false], "those of the CPU by themselves");
    assert!(matches!(click(&fixture, &mut state, "fan:/fan/2"), Effect::Perform(Action::Fan(id)) if id == "/fan/2"));
    fixture.look.sections = vec![Section::Fans];
    fixture.look.fans = look::List(vec!["/fan/2".into()]);
    assert_eq!([0, 2].map(|id| is_on(&fixture, id)), [false, true]);
    assert!(matches!(click(&fixture, &mut state, "fan:/fan/2"), Effect::Draw), "the last one stays on");
    fixture.look.sections = vec![Section::Cpu];
    assert_eq!([0, 2].map(|id| is_on(&fixture, id)), [false, false]);
}

#[test]
fn a_click_on_the_name_of_a_fan_changes_it() {
    let fixture = Fixture::new();
    let mut state = on(COOLING);
    let name_of = |state: &State| fixture.scene(state).find(NEW_NAME).unwrap().name.clone();
    let start = |state: &mut State| {
        assert!(matches!(click(&fixture, state, "rename:/fan/3"), Effect::Draw));
        assert_eq!(name_of(state), "Neuer Name: Gehäuse 1");
    };
    let write = |state: &mut State, text: &str| text.chars().for_each(|sign| drop(state.write(sign)));
    let renamed =
        |effect: Effect, name: &str| matches!(effect, Effect::Perform(Action::RenameFan(id, new)) if id == "/fan/3" && new == name);
    let press = |state: &mut State, key: Key| state.key(key, &fixture.scene(state));

    start(&mut state);
    write(&mut state, "\r Vornx\u{8} links");
    assert!(renamed(press(&mut state, Key::Enter), "Vorn links"));
    assert!(state.rename.is_none());

    // Without a letter and with escape, all stays as it is. The panel does not close.
    start(&mut state);
    assert!(matches!(press(&mut state, Key::Enter), Effect::Draw));
    start(&mut state);
    write(&mut state, "Hinten");
    assert!(matches!(press(&mut state, Key::Escape), Effect::Draw));
    assert!(state.rename.is_none());

    // An empty one brings back the standard name. A click into the field does not end it, one beside it does.
    start(&mut state);
    write(&mut state, "\u{8}");
    let scene = fixture.scene(&state);
    state.press(middle(&scene, NEW_NAME), &scene, &fixture.look.order);
    assert!(state.rename.is_some());
    assert!(renamed(state.press((400.0, 125.0), &scene, &fixture.look.order), ""));
    assert!(state.rename.is_none());

    start(&mut state);
    write(&mut state, &"W".repeat(40));
    assert!(renamed(state.end_rename(), &"W".repeat(24)));
    assert!(matches!(state.write('a'), Effect::None), "nothing is being renamed");

    // All of them in one go: with the tab key, or with a click on the next one.
    start(&mut state);
    write(&mut state, "Vorn");
    assert!(renamed(press(&mut state, Key::Tab { backwards: false }), "Vorn"));
    assert_eq!(name_of(&state), "Neuer Name: Gehäuse 2");
    press(&mut state, Key::Tab { backwards: true });
    assert_eq!(name_of(&state), "Neuer Name: Gehäuse 1");
    write(&mut state, "Hinten");
    let scene = fixture.scene(&state);
    let point = middle(&scene, "rename:/fan/0");
    assert!(renamed(state.press(point, &scene, &fixture.look.order), "Hinten"));
    state.release(point, &fixture.scene(&state));
    assert_eq!(name_of(&state), "Neuer Name: AIO-Pumpe");
    press(&mut state, Key::Tab { backwards: true });
    assert!(state.rename.is_none(), "there is none before the first one");
}

#[test]
fn a_fan_can_be_hidden_and_brought_back() {
    let mut fixture = Fixture::new();
    let mut state = on(COOLING);
    let hides = |effect: Effect| matches!(effect, Effect::Perform(Action::HideFan(id)) if id == "/fan/4");
    assert!(!has(&fixture.scene(&state), "hidden-fans"), "nothing is hidden");
    assert!(hides(click(&fixture, &mut state, "hide:/fan/4")));
    let fan = fixture.readings.fans.remove(4);
    fixture.readings.hidden_fans.push(fan);

    let link = |fixture: &Fixture, state: &State| fixture.scene(state).find("hidden-fans").unwrap().name.clone();
    assert!(!has(&fixture.scene(&state), "chart:/fan/4"));
    assert_eq!(link(&fixture, &state), "1 ausgeblendete anzeigen");
    click(&fixture, &mut state, "hidden-fans");
    assert_eq!(link(&fixture, &state), "Ausgeblendete verbergen");
    let scene = fixture.scene(&state);
    assert_eq!(scene.find("hide:/fan/4").unwrap().name, "Gehäuse 2 einblenden");
    assert!(!has(&scene, "fan:/fan/4") && has(&scene, "rename:/fan/4"), "without a switch, but with a name");
    assert!(scene.find("chart:/fan/4").unwrap().area.top > scene.find("chart:/fan/5").unwrap().area.top, "at the end");
    assert!(hides(click(&fixture, &mut state, "hide:/fan/4")));
    state.show(Page::Units);
    assert!(!state.shows_hidden_fans, "only until the page is left");

    // The tab stays with all of them hidden, but there is nothing to show in the taskbar.
    let fans = std::mem::take(&mut fixture.readings.fans);
    fixture.readings.hidden_fans.extend(fans);
    let scene = fixture.scene(&on(COOLING));
    assert!(has(&scene, "tab:cooling") && has(&scene, "no-fans"));
    assert_eq!(link(&fixture, &on(COOLING)), "6 ausgeblendete anzeigen");
    assert!(!has(&fixture.scene(&on(Page::System)), "section:fans"));
}

#[test]
fn the_last_part_of_the_display_cannot_be_hidden() {
    let mut fixture = Fixture::new();
    fixture.look.sections = vec![Section::Fans];
    fixture.look.fans = look::List(vec!["/fan/2".into()]);
    let scene = fixture.scene(&on(COOLING));
    let is_enabled = |id: usize| scene.find(&format!("hide:/fan/{id}")).unwrap().enabled;
    assert_eq!([1, 2].map(is_enabled), [true, false]);
}

#[test]
fn an_old_service_can_be_updated_from_the_fans() {
    let mut fixture = Fixture::new();
    fixture.service = Service::Outdated;
    let scene = fixture.scene(&on(COOLING));
    let link = scene.find("sensors-update").unwrap().area;
    for key in ["chart:GPU", "chart:/fan/0"] {
        assert!(link.cut(&scene.find(key).unwrap().area).is_empty(), "{key}");
    }
    fixture.service = Service::Missing;
    fixture.readings.sensors = None;
    assert!(has(&fixture.scene(&on(COOLING)), "sensors"));
}

#[test]
fn every_memory_module_has_a_curve() {
    let mut fixture = Fixture::new();
    let page = on(Page::Device(Device::Memory));
    let dotted = |scene: &Scene| {
        let colors = scene.marks.iter().filter_map(|mark| match mark {
            Mark::Curve { dash: crate::canvas::Dash::Dots(..), color, .. } => Some(*color),
            _ => None,
        });
        colors.collect::<Vec<_>>()
    };
    let texts = |scene: &Scene| {
        let texts = scene.marks.iter().filter_map(|mark| match mark {
            Mark::Text { text, .. } => Some(text.clone()),
            _ => None,
        });
        texts.collect::<Vec<_>>()
    };
    // Of the scale on the right.
    let unit = |scene: &Scene| {
        let plot = scene.plot.unwrap();
        let unit = scene.marks.iter().find_map(|mark| match mark {
            Mark::Text { text, place, .. } if *place == (plot.right + 10.0, plot.top - 14.0) => Some(text.clone()),
            _ => None,
        });
        unit.unwrap()
    };
    for count in [1, 2, 4, 8] {
        fixture.set_modules(&vec![Some(40.0); count]);
        let scene = fixture.scene(&page);
        let mut colors = dotted(&scene);
        assert_eq!(colors.len(), count);
        colors.dedup();
        assert_eq!(colors.len(), count, "neighbors look the same");
        assert_eq!(unit(&scene), "°C");
    }
    let line = |fixture: &Fixture| fixture.scene(&page).find("extremes").unwrap().name.clone();
    fixture.set_modules(&[Some(40.0), Some(50.0)]);
    assert!(line(&fixture).ends_with("; Riegel 1: Minimum 36 °C, Maximum 40 °C; Riegel 2: Minimum 46 °C, Maximum 50 °C"));
    fixture.set_modules(&[Some(40.0), None, Some(50.0), Some(60.0)]);
    assert!(line(&fixture).ends_with("; Temperatur: Minimum 36 °C, Maximum 60 °C"));
    // One without a sensor has no curve, and the others keep their names.
    let scene = fixture.scene(&page);
    assert_eq!(dotted(&scene).len(), 3);
    let names = |name: &str| texts(&scene).iter().filter(|text| *text == name).count();
    assert_eq!([names("Riegel 1"), names("Riegel 2"), names("Riegel 3")], [2, 1, 2], "in the chart and in the list");
    fixture.set_modules(&[None, None]);
    let scene = fixture.scene(&page);
    assert!(dotted(&scene).is_empty() && unit(&scene) == "GB");
}

#[test]
fn power_says_what_it_means() {
    let mut fixture = Fixture::new();
    for (power, text) in [
        (Power::OnBattery(Some(12.4)), "Verbrauch: 12,4 W"),
        (Power::PluggedIn(Some(36.2)), "Akku lädt mit: 36,2 W"),
        (Power::PluggedIn(Some(-3.0)), "Akku gibt ab: 3,0 W"),
        (Power::PluggedIn(Some(0.0)), "Akku lädt nicht: 0,0 W"),
    ] {
        fixture.readings.power = Some(power);
        let scene = fixture.scene(&on(Page::Device(Device::Power)));
        assert!(scene.elements.iter().any(|element| element.name == text), "{text}");
    }
}

#[test]
fn the_battery_has_a_column_of_its_own() {
    let mut fixture = Fixture::new();
    let values = |fixture: &Fixture| {
        let scene = fixture.scene(&on(Page::Device(Device::Power)));
        assert!(has(&scene, "section:power"));
        let values = scene.elements.iter().filter(|element| element.key.starts_with("value:")).skip(1);
        values.map(|element| element.name.clone()).collect::<Vec<_>>()
    };
    fixture.readings.power = Some(Power::OnBattery(Some(12.4)));
    assert!(values(&fixture).is_empty());
    fixture.readings.battery = Some(BATTERY);
    assert_eq!(values(&fixture), ["Restlaufzeit: 3:42 Std.", "Zustand: 92 %", "Ladezyklen: 212"]);
    fixture.readings.battery = Some(Battery::default());
    let missing = ["Restlaufzeit", "Zustand", "Ladezyklen"].map(|name| format!("{name}: gerade kein Messwert"));
    assert_eq!(values(&fixture), missing);
    // There is no time left to tell while it charges.
    fixture.readings.power = Some(Power::PluggedIn(Some(36.2)));
    fixture.readings.battery = Some(Battery { minutes_left: None, ..BATTERY });
    assert_eq!(values(&fixture), ["Zustand: 92 %", "Ladezyklen: 212"]);
}

#[test]
fn the_head_names_the_adapters_that_count() {
    let mut fixture = Fixture::new();
    let detail =
        |fixture: &Fixture, device| fixture.scene(&on(Page::Device(device))).find("detail").map(|element| element.name.clone()).unwrap();
    assert_eq!(detail(&fixture, Device::Network), "Ethernet und WLAN");
    assert_eq!(detail(&fixture, Device::Disk), "C: und D:");
    assert_eq!(detail(&fixture, Device::Gpu), "NVIDIA GeForce RTX 4070");
    fixture.hidden_adapters = look::List::default();
    fixture.adapters[2].is_connected = true;
    assert_eq!(detail(&fixture, Device::Network), "3 Netzwerkadapter");
    fixture.adapters.iter_mut().for_each(|adapter| adapter.is_connected = false);
    assert_eq!(detail(&fixture, Device::Network), "Kein Netzwerkadapter verbunden");
    fixture.hidden_adapters = look::List(fixture.adapters.iter().map(|adapter| adapter.id.clone()).collect());
    assert_eq!(detail(&fixture, Device::Network), "Kein Netzwerkadapter eingeschaltet");
}

#[test]
fn an_outdated_service_stands_out() {
    let mut fixture = Fixture::new();
    fixture.service = Service::Outdated;
    let mut state = on(Page::Device(Device::Cpu));
    assert!(!has(&fixture.scene(&state), "sensors"));
    assert!(matches!(click(&fixture, &mut state, "sensors-update"), Effect::Perform(Action::Ask(_))));
}

#[test]
fn the_last_value_of_the_taskbar_stays_on() {
    let mut fixture = Fixture::new();
    fixture.look.sections = vec![Section::Cpu];
    let mut state = on(Page::System);
    assert!(matches!(click(&fixture, &mut state, "section:cpu"), Effect::Draw), "disabled");
    assert!(matches!(click(&fixture, &mut state, "section:memory"), Effect::Perform(Action::Section(Section::Memory))));
    // One that this device lacks does not count.
    fixture.look.sections.push(Section::Power);
    assert!(!fixture.scene(&state).find("section:cpu").unwrap().enabled);
}

#[test]
fn settings_without_effect_are_disabled() {
    let mut fixture = Fixture::new();
    let is_enabled = |fixture: &Fixture, page, key: &str| fixture.scene(&on(page)).find(key).unwrap().enabled;
    assert!(!is_enabled(&fixture, Page::Looks, "graph:area"), "the tiles have curves of their own");
    assert!(is_enabled(&fixture, Page::Looks, "icons:lucide"));
    assert!(!is_enabled(&fixture, Page::System, "reset-order"));
    fixture.look.design = Design::Text;
    assert!(is_enabled(&fixture, Page::Looks, "graph:area"));
    assert!(!is_enabled(&fixture, Page::Looks, "icons:lucide"));
    fixture.overlay_is_on = false;
    assert!(!is_enabled(&fixture, Page::Overlay, "transparency"));
    fixture.look.order = Order::starting_with(&[crate::segments::Segment::Cpu]);
    assert!(is_enabled(&fixture, Page::System, "reset-order"));
    let state = State { weights: vec![Weight::Bold], ..on(Page::Looks) };
    let scene = fixture.scene(&state);
    assert_eq!(["light", "standard", "bold"].map(|name| scene.find(&format!("weight:{name}")).unwrap().enabled), [false, true, true]);
}

#[test]
fn many_adapters_scroll() {
    let mut fixture = Fixture::new();
    for index in 0..4 {
        let name = format!("Ethernet {index} mit einem sehr langen Namen");
        fixture.adapters.push(Adapter { id: name.clone(), name, description: "USB".into(), is_connected: false, ..Default::default() });
    }
    let mut state = on(Page::Device(Device::Network));
    let scene = fixture.scene(&state);
    assert_eq!(scene.column_overflow, 7.0 * 32.0 - 104.0);
    let first = scene.find("adapter:ethernet").unwrap();
    assert!(first.visible().height() == 32.0 && scene.find("adapter:wlan").unwrap().visible().is_empty());
    let point = first.area.middle();
    state.wheel(point, -2.0, &scene);
    assert_eq!(state.column_scroll, 64.0);
    state.wheel(point, -100.0, &scene);
    assert_eq!(state.column_scroll, 120.0);
    let scene = fixture.scene(&state);
    assert!(scene.find("adapter:ethernet").unwrap().visible().is_empty());
    assert_eq!(scene.find("adapter:wlan").unwrap().visible().height(), 32.0);
    // The focus brings the first one back.
    state.shows_focus = true;
    state.focus = Some("title".into());
    state.focus_element(super::scene::id("adapter:ethernet"), &scene);
    assert_eq!(state.column_scroll, 0.0);
}

#[test]
fn a_low_panel_scrolls_between_tabs_and_buttons() {
    let fixture = Fixture::new();
    let mut state = on(Page::System);
    let layout = |state: &State| scene(&fixture.facts(), state, low(400.0), &|text, size, _| text.chars().count() as f32 * size * 0.5);
    let before = layout(&state);
    assert_eq!(before.page_overflow, 247.0);
    assert!(before.find("section:power").is_none() && before.find("section:packageTemperature").unwrap().visible().is_empty());
    assert_eq!(before.find("quit").unwrap().area.bottom, 392.0);
    state.wheel((300.0, 300.0), -100.0, &before);
    let after = layout(&state);
    assert_eq!(after.find("section:packageTemperature").unwrap().visible().height(), 32.0);
    assert_eq!(after.find("tab:cpu").unwrap().area, before.find("tab:cpu").unwrap().area);
}

#[test]
fn the_list_of_adapters_can_be_used_on_a_low_panel() {
    let mut fixture = Fixture::new();
    for index in 0..4 {
        let name = format!("Ethernet {index}");
        fixture.adapters.push(Adapter { id: name.clone(), name, description: "USB".into(), is_connected: false, ..Default::default() });
    }
    for height in [400.0, 492.0, 545.0] {
        let layout = |state: &State| scene(&fixture.facts(), state, low(height), &|text, size, _| text.chars().count() as f32 * size * 0.5);
        let mut state = on(Page::Device(Device::Network));
        state.page_scroll = layout(&state).page_overflow;
        let scrolled = layout(&state);
        assert_eq!(scrolled.find("adapter:ethernet").unwrap().visible().height(), 32.0, "{height}");
        // The clip that gets painted does not cut the rows either.
        let is_painted = |mark: &Mark| matches!(mark, Mark::Clip(area) if *area == scrolled.column && area.height() == 104.0);
        assert!(scrolled.marks.iter().any(is_painted), "{height}");
        // The keyboard scrolls the page and the list.
        for (page, column) in [(0.0, 0.0), (0.0, 120.0), (1000.0, 0.0), (1000.0, 120.0)] {
            for key in ["adapter:ethernet", "adapter:wlan"] {
                (state.page_scroll, state.column_scroll) = (page, column);
                state.focus_element(super::scene::id(key), &layout(&state));
                let element = layout(&state).find(key).unwrap().visible();
                assert!((element.height() - 32.0).abs() < 0.01, "{height} {page} {column} {key}: {element:?}");
            }
        }
    }
}

// MARK: Use

#[test]
fn pages_open_and_lead_back() {
    let fixture = Fixture::new();
    let mut state = on(Page::Device(Device::Cpu));
    click(&fixture, &mut state, "page:looks");
    assert_eq!(state.page, Page::Looks);
    assert!(!fixture.scene(&state).elements.iter().any(|element| element.role == Role::Tab && element.on));
    click(&fixture, &mut state, "page:units");
    click(&fixture, &mut state, "page:units");
    assert_eq!(state.page, Page::Device(Device::Cpu));
    click(&fixture, &mut state, "tab:memory");
    assert_eq!(state.page, Page::Device(Device::Memory));
    click(&fixture, &mut state, "tab:memory");
    assert_eq!(state.page, Page::Device(Device::Memory), "a second click changes nothing");
}

#[test]
fn a_list_chooses_and_closes() {
    let fixture = Fixture::new();
    let mut state = on(Page::Device(Device::Network));
    click(&fixture, &mut state, "unit");
    assert_eq!(state.list, Some(List::Unit));
    let scene = fixture.scene(&state);
    assert!(scene.elements.iter().filter(|element| element.role == Role::Item).count() == 8 && scene.find("unit:automatic").unwrap().on);
    let effect = click(&fixture, &mut state, "unit:megabytes");
    assert!(matches!(effect, Effect::Perform(Action::BandwidthUnit(BandwidthUnit::Megabytes))), "{effect:?}");
    assert_eq!(state.list, None);
    // A click beside it only closes it.
    click(&fixture, &mut state, "refresh");
    assert_eq!(state.list, Some(List::Refresh));
    click(&fixture, &mut state, "page:looks");
    assert_eq!((state.list, state.page), (None, Page::Device(Device::Network)));
    click(&fixture, &mut state, "refresh");
    assert!(matches!(state.key(Key::Escape, &fixture.scene(&state)), Effect::Draw));
    assert!(matches!(state.key(Key::Escape, &fixture.scene(&state)), Effect::Close));
}

#[test]
fn the_time_range_can_be_chosen() {
    for (range, title, count) in [
        (TimeRange::One, "1 Minute", 6.0),
        (TimeRange::Fifteen, "15 Minuten", 5.0),
        (TimeRange::Day, "24 Stunden", 6.0),
        (TimeRange::Week, "7 Tage", 7.0),
    ] {
        let fixture = Fixture::new().with_range(range);
        let mut state = on(Page::Device(Device::Cpu));
        let scene = fixture.scene(&state);
        let (opener, refresh) = (scene.find("range").unwrap(), scene.find("refresh").unwrap());
        assert_eq!(opener.name, format!("Zeitraum: {title}"));
        assert_eq!(refresh.area.left - opener.area.right, 12.0);
        // One line for every time below the chart, on top of the lines at the heights.
        let plot = scene.plot.unwrap();
        let is_line = |mark: &&Mark| matches!(mark, Mark::Block { area, .. } if area.width() == 1.0 && area.top == plot.top && area.bottom == plot.bottom);
        assert_eq!(scene.marks.iter().filter(is_line).count() as f32, count + 1.0);

        let right = opener.area.right;
        click(&fixture, &mut state, "range");
        let scene = fixture.scene(&state);
        let list = scene.list.unwrap();
        assert_eq!((list.right, list.width()), (right, 160.0));
        let items: Vec<_> = scene.elements.iter().filter(|element| element.role == Role::Item).collect();
        assert_eq!(
            items.iter().map(|item| item.name.as_str()).collect::<Vec<_>>(),
            TimeRange::ALL.iter().map(|range| range.2).collect::<Vec<_>>()
        );
        assert_eq!(items.iter().filter(|item| item.on).map(|item| item.name.as_str()).collect::<Vec<_>>(), [title]);
        let effect = click(&fixture, &mut state, "range:30");
        assert!(matches!(effect, Effect::Perform(Action::TimeRange(TimeRange::Thirty))), "{effect:?}");
        assert_eq!(state.list, None);
    }
}

#[test]
fn all_time_ranges_fit_on_a_low_panel() {
    let fixture = Fixture::new();
    let state = State { list: Some(List::Range), ..on(Page::Device(Device::Network)) };
    for height in [400.0, 450.0, 647.0] {
        let scene = scene(&fixture.facts(), &state, low(height), &|text, size, _| text.chars().count() as f32 * size * 0.5);
        let list = scene.list.unwrap();
        assert!(list.top >= 0.0 && list.bottom <= height, "{height}: {list:?}");
        assert_eq!(scene.elements.iter().filter(|element| element.role == Role::Item).count(), TimeRange::ALL.len());
    }
}

#[test]
fn the_system_page_has_room_for_everything() {
    let mut fixture = Fixture::new();
    fixture.readings.power = Some(Power::OnBattery(Some(12.4)));
    let scene = fixture.scene(&on(Page::System));
    let keys = Section::ALL.iter().filter(|section| !section.0.is_for_overlay_only()).map(|section| format!("section:{}", section.1));
    for key in keys.chain(["startup", "update", "reset-order", "export"].map(String::from)) {
        let area = scene.find(&key).unwrap().area;
        assert!(area.bottom <= scene.page.bottom, "{key}: {area:?}");
    }
    let mut state = on(Page::System);
    assert!(matches!(click(&fixture, &mut state, "export"), Effect::Perform(Action::Ask(_))));
}

#[test]
fn the_overlay_has_switches_of_its_own() {
    let mut fixture = Fixture::new();
    let mut state = on(Page::Overlay);
    let is_on = |scene: &Scene, name: &str| scene.find(&format!("overlay-section:{name}")).unwrap().on;
    let scene = fixture.scene(&state);
    for (section, name, _) in Section::ALL.iter().filter(|section| fixture.readings.has(section.0)) {
        assert_eq!(is_on(&scene, name), fixture.look.shows(*section), "{name}");
    }
    assert!(!has(&scene, "follow-taskbar"), "it follows already");
    assert!(matches!(click(&fixture, &mut state, "overlay-section:cpu"), Effect::Perform(Action::OverlaySection(Section::Cpu))));

    fixture.overlay_look = Some(Look { sections: vec![Section::Gpu], ..fixture.look.clone() });
    let scene = fixture.scene(&state);
    assert!(is_on(&scene, "gpu") && !is_on(&scene, "cpu"));
    assert!(!scene.find("overlay-section:gpu").unwrap().enabled, "the last one stays");
    assert!(matches!(click(&fixture, &mut state, "follow-taskbar"), Effect::Perform(Action::FollowTaskbar)));
    // The taskbar keeps its own.
    assert!(fixture.scene(&on(Page::System)).find("section:cpu").unwrap().on);
}

#[test]
fn a_release_elsewhere_does_nothing() {
    let fixture = Fixture::new();
    let mut state = on(Page::Overlay);
    let scene = fixture.scene(&state);
    state.press(middle(&scene, "overlay"), &scene, &Order::default());
    assert!(matches!(state.release(middle(&scene, "shortcut"), &scene), Effect::Draw));
}

#[test]
fn several_graphics_cards_can_be_chosen() {
    let mut fixture = Fixture::new();
    fixture.readings.gpus.push(Gpu { id: (0, 2), name: "Intel UHD Graphics 770".into(), load: Some(0.5), ..Default::default() });
    let mut state = on(Page::Device(Device::Gpu));
    click(&fixture, &mut state, "gpu");
    click(&fixture, &mut state, "gpu:0-2");
    let scene = fixture.scene(&state);
    assert_eq!(scene.find("gpu").unwrap().name, "Grafikkarte: Intel UHD Graphics 770");
    assert_eq!(scene.find("value:Auslastung").unwrap().name, "Auslastung: 50 %");
    assert!(!has(&scene, "value:VRAM"));
    assert_eq!(scene.find("tab:gpu").unwrap().name, "GPU: 1 %, 45°", "the tab stays like the taskbar");
}

#[test]
fn the_slider_follows_mouse_and_keyboard() {
    let fixture = Fixture::new();
    let mut state = on(Page::Overlay);
    let scene = fixture.scene(&state);
    let area = scene.find("transparency").unwrap().area;
    let y = area.middle().1;
    let value = |effect: Effect| if let Effect::Transparency(value) = effect { value } else { panic!("{effect:?}") };
    assert_eq!(value(state.press((area.middle().0, y), &scene, &Order::default())), 45);
    assert_eq!(value(state.move_mouse((area.right + 100.0, y), &scene, &fixture.devices(), 4.0)), 90);
    assert_eq!(value(state.move_mouse((0.0, y), &scene, &fixture.devices(), 4.0)), 0);
    state.release((0.0, y), &scene);
    state.focus_element(super::scene::id("transparency"), &scene);
    for (key, expected) in [(Key::Arrow(1.0, 0.0), 31), (Key::Arrow(0.0, 1.0), 29), (Key::PageUp, 40), (Key::PageDown, 20)] {
        assert_eq!(value(state.key(key, &scene)), expected);
    }
}

#[test]
fn a_dragged_tab_rearranges_the_devices() {
    let mut fixture = Fixture::new();
    let mut state = on(Page::Device(Device::Network));
    let scene = fixture.scene(&state);
    let start = middle(&scene, "tab:cpu");
    state.press(start, &scene, &fixture.look.order);
    let follow = |state: &mut State, fixture: &mut Fixture, x: f32| {
        let effect = state.move_mouse((x, start.1), &fixture.scene(state), &fixture.devices(), 4.0);
        if let Effect::Arrange(order) = &effect {
            fixture.look.order = order.clone();
        }
        effect
    };
    assert!(matches!(follow(&mut state, &mut fixture, start.0 - 3.0), Effect::None), "maybe just a click");
    follow(&mut state, &mut fixture, start.0 - 250.0);
    use Device::*;
    assert_eq!(fixture.devices(), [Cpu, Network, Disk, Gpu, Memory, Cooling]);
    assert_eq!(state.shifts.iter().map(|shift| shift.0).collect::<Vec<_>>(), [Network, Disk], "they slide to their places");
    assert!(state.shifts.iter().all(|shift| shift.1 < 0.0));
    assert!(!state.animate(Instant::now() + MOVE_TIME) && state.shifts.is_empty());
    let scene = fixture.scene(&state);
    assert_eq!(scene.find("title").unwrap().name, "Netzwerk", "the page stays");
    assert!(matches!(state.release((start.0 - 250.0, start.1), &scene), Effect::SaveOrder));
    assert_eq!(state.page, Page::Device(Network));

    // Escape brings the old order back.
    let start = middle(&scene, "tab:memory");
    state.press(start, &scene, &fixture.look.order);
    follow(&mut state, &mut fixture, 100.0);
    assert_eq!(fixture.devices()[0], Memory);
    let Effect::Restore(order) = state.key(Key::Escape, &scene) else { panic!("not restored") };
    fixture.look.order = order;
    assert_eq!(fixture.devices(), [Cpu, Network, Disk, Gpu, Memory, Cooling]);
    assert!(state.lifted.is_none());
}

#[test]
fn a_dragged_tab_takes_only_its_own_segment_along() {
    let fixture = Fixture::new();
    let mut state = on(Page::Device(Device::Network));
    let scene = fixture.scene(&state);
    state.press(middle(&scene, "tab:memory"), &scene, &Order::default());
    let Effect::Arrange(order) = state.move_mouse((0.0, 50.0), &scene, &fixture.devices(), 4.0) else { panic!() };
    use crate::segments::Segment::*;
    let mut groups = [[Network], [Temperature], [Fans], [Memory]];
    order.sort(&mut groups, |group| group);
    assert_eq!(groups, [[Memory], [Network], [Temperature], [Fans]]);
}

#[test]
fn a_tab_that_comes_back_changes_nothing() {
    let mut fixture = Fixture::new();
    fixture.readings.power = Some(Power::OnBattery(Some(12.4)));
    for chosen in [Order::default(), Order::starting_with(&[crate::segments::Segment::Temperature])] {
        fixture.look.order = chosen.clone();
        let mut state = on(Page::Device(Device::Network));
        let scene = fixture.scene(&state);
        let start = middle(&scene, "tab:power");
        state.press(start, &scene, &chosen);
        for x in [start.0 - 120.0, start.0 - 300.0, start.0] {
            let scene = fixture.scene(&state);
            let effect = state.move_mouse((x, start.1), &scene, &fixture.devices(), 4.0);
            let Effect::Arrange(order) = effect else { panic!("{x}") };
            fixture.look.order = order;
            assert_eq!(fixture.look.order == chosen, x == start.0, "{x}");
        }
    }
}

#[test]
fn the_keyboard_reaches_everything() {
    let fixture = Fixture::new();
    for page in PAGES.into_iter().filter(|page| *page != Page::Device(Device::Power)) {
        let mut state = on(page);
        let mut visited: Vec<String> = Vec::new();
        loop {
            state.key(Key::Tab { backwards: false }, &fixture.scene(&state));
            let focus = state.focus.clone().unwrap();
            if visited.contains(&focus) {
                break;
            }
            visited.push(focus);
        }
        let scene = fixture.scene(&state);
        let is_reached = |element: &Element| {
            visited.contains(&element.key)
                || element.group.is_some_and(|group| visited.iter().any(|key| scene.find(key).unwrap().group == Some(group)))
        };
        let missed: Vec<_> =
            scene.elements.iter().filter(|element| element.can_focus() && !is_reached(element)).map(|element| &element.key).collect();
        assert!(missed.is_empty(), "{page:?}: {missed:?}");
    }
}

#[test]
fn the_keyboard_opens_and_chooses() {
    let fixture = Fixture::new();
    let mut state = on(Page::Device(Device::Network));
    let key = |state: &mut State, key| state.key(key, &fixture.scene(state));
    key(&mut state, Key::Tab { backwards: false });
    assert_eq!(state.focus.as_deref(), Some("tab:network"));
    key(&mut state, Key::Arrow(1.0, 0.0));
    key(&mut state, Key::Press);
    assert_eq!(state.page, Page::Device(Device::Disk));
    state.focus = Some("range".into());
    key(&mut state, Key::Tab { backwards: false });
    assert_eq!(state.focus.as_deref(), Some("refresh"));
    key(&mut state, Key::Press);
    // The first key leads into the list, to the present choice.
    key(&mut state, Key::Arrow(0.0, 1.0));
    assert_eq!(state.focus.as_deref(), Some("refresh:1"));
    key(&mut state, Key::Arrow(0.0, 1.0));
    assert!(matches!(key(&mut state, Key::Press), Effect::Perform(Action::Refresh(Refresh::Two))));
}

#[test]
fn the_choice_of_keys_ends_with_a_click_elsewhere_or_another_page() {
    let fixture = Fixture::new();
    let mut state = on(Page::Overlay);
    click(&fixture, &mut state, "shortcut");
    assert!(state.records);
    click(&fixture, &mut state, "shortcut");
    assert!(state.records, "it starts again");
    let scene = fixture.scene(&state);
    state.press((5.0, 300.0), &scene, &Order::default());
    assert!(!state.records);
    click(&fixture, &mut state, "shortcut");
    state.use_element(scene.find("page:system").unwrap().id(), &scene);
    assert!(!state.records);
}

#[test]
fn the_reading_mark_tells_the_values_of_a_moment() {
    let fixture = Fixture::new();
    let texts = |scene: &Scene| -> Vec<String> {
        scene.marks.iter().filter_map(|mark| if let Mark::Text { text, .. } = mark { Some(text.clone()) } else { None }).collect()
    };
    let mut state = on(Page::Device(Device::Gpu));
    let plot = fixture.scene(&state).plot.unwrap();
    state.mouse = Some((plot.right - 21.0 * plot.width() / 60.0 + 2.0, plot.middle().1));
    let shown = texts(&fixture.scene(&state));
    let start = shown.iter().position(|text| text == "vor 21 s").unwrap();
    assert_eq!(shown[start + 1..start + 3], ["Temperatur", "49°"].map(String::from));
    assert_eq!(shown[start + 3], "VRAM");
    state.mouse = Some((plot.left - 5.0, plot.middle().1));
    assert!(
        !texts(&fixture.scene(&state)).contains(&"vor 60 s".to_string())
            || texts(&fixture.scene(&state)).iter().filter(|text| *text == "vor 60 s").count() == 1
    );
}

#[test]
fn the_reading_mark_tells_minutes_in_long_ranges() {
    let fixture = Fixture::new().with_range(TimeRange::Sixty);
    let mut state = on(Page::Device(Device::Cpu));
    let plot = fixture.scene(&state).plot.unwrap();
    let mut has = |x: f32, wanted: &str| {
        state.mouse = Some((x, plot.middle().1));
        fixture
            .scene(&state)
            .marks
            .iter()
            .any(|mark| matches!(mark, Mark::Text { text, .. } if text.starts_with(wanted) && text != "vor 30 min"))
    };
    assert!(has(plot.middle().0, "vor 30 min ") || has(plot.middle().0, "vor 29 min "));
    assert!(has(plot.right, "jetzt"));
}

fn texts(scene: &Scene) -> Vec<&str> {
    scene.marks.iter().filter_map(|mark| if let Mark::Text { text, .. } = mark { Some(text.as_str()) } else { None }).collect()
}

fn cores(scene: &Scene) -> Vec<&Element> {
    scene.elements.iter().filter(|element| element.key.starts_with("core:")).collect()
}

#[test]
fn the_cpu_can_show_its_cores() {
    let mut fixture = Fixture::new().with_cores(8);
    fixture.cpu_view = CpuView::Total;
    let mut state = on(Page::Device(Device::Cpu));
    let total = fixture.scene(&state);
    let (title, first, last) = (total.find("title").unwrap(), total.find("view:total").unwrap(), total.find("view:cores").unwrap());
    assert_eq!((first.area.left - title.area.right, first.area.middle().1), (16.0, total.find("range").unwrap().area.middle().1));
    assert!(first.on && !last.on && last.area.right < total.find("range").unwrap().area.left);
    assert!(cores(&total).is_empty());
    let effect = click(&fixture, &mut state, "view:cores");
    assert!(matches!(effect, Effect::Perform(Action::CpuView(CpuView::Cores))), "{effect:?}");
    fixture.cpu_view = CpuView::Cores;
    let scene = fixture.scene(&state);
    assert!(scene.find("view:cores").unwrap().on && has(&scene, "value:Auslastung"));
    assert_eq!(cores(&scene).len(), 8);
    assert!(!has(&fixture.scene(&on(Page::Device(Device::Gpu))), "view:cores"), "only the CPU has this choice");
}

const DISK: Page = Page::Device(Device::Disk);

#[test]
fn the_drives_can_show_their_condition() {
    let mut fixture = Fixture::new();
    let mut state = on(DISK);
    let traffic = fixture.scene(&state);
    let last = traffic.find("disk-view:health").unwrap();
    assert!(!last.on && last.area.right < traffic.find("detail").unwrap().area.left);
    let effect = click(&fixture, &mut state, "disk-view:health");
    assert!(matches!(effect, Effect::Perform(Action::DiskView(DiskView::Health))), "{effect:?}");

    fixture.disk_view = DiskView::Health;
    let scene = fixture.scene(&state);
    assert!(scene.find("disk-view:health").unwrap().on && has(&scene, "disk:1") && !has(&scene, "detail"));
    let name = |scene: &Scene, id: &str| scene.find(&format!("drive:{id}")).unwrap().name.clone();
    assert_eq!(name(&scene, "0"), "Samsung SSD 990 PRO 2TB (C:): 52 °C, Verschleiß 4 %, geschrieben 56,6 TB");
    assert_eq!(name(&scene, "1"), "WD Blue SN580 (D:): 41 °C, Verschleiß 0 %, geschrieben 812 GB");
    for text in ["Temperatur", "Verschleiß", "Geschrieben", "vor 60 s", "jetzt"] {
        assert!(texts(&scene).contains(&text), "{text}");
    }

    // The mouse shows an earlier temperature.
    let plot = scene.plot.unwrap();
    let marked = fixture.scene(&State { mouse: Some((plot.left + 1.0, plot.top + 20.0)), ..on(DISK) });
    assert!(name(&marked, "0").contains(": 46 °C, Verschleiß 4 %"), "{}", name(&marked, "0"));
    assert!(texts(&marked).contains(&"vor 60 s"));
}

#[test]
fn what_a_drive_does_not_report_is_a_dash() {
    let mut fixture = Fixture::new();
    fixture.disk_view = DiskView::Health;
    let failing = Health { temperature: Some(60.0), wear: Some(1.07), written: None, warning: Some("nur noch lesbar") };
    fixture.drives = Drives::with(&[("0", Health::default()), ("1", failing)]);
    let scene = fixture.scene(&on(DISK));
    let name = |id: &str| scene.find(&format!("drive:{id}")).unwrap().name.clone();
    assert!(name("0").ends_with(": –, Verschleiß –, geschrieben –"), "{}", name("0"));
    assert!(name("1").ends_with(": 60 °C, Verschleiß 107 %, geschrieben –, Warnung: nur noch lesbar"), "{}", name("1"));
    assert!(texts(&scene).contains(&"nur noch lesbar"));

    fixture.drives = Drives::with(&[("0", Health::default())]);
    let scene = fixture.scene(&on(DISK));
    assert!(!has(&scene, "disk-view:health") && !has(&scene, "drive:0") && has(&scene, "extremes"), "no drive reports anything");
}

#[test]
fn many_drives_fit() {
    let mut fixture = Fixture::new();
    fixture.disk_view = DiskView::Health;
    for count in [1, 2, 5, 11, 30] {
        fixture.disks =
            (0..count).map(|number| Disk { id: number.to_string(), name: "Disk".into(), number, counters: Default::default() }).collect();
        let scene = fixture.scene(&on(DISK));
        let rows: Vec<_> = scene.elements.iter().filter(|element| element.key.contains("drive")).collect();
        assert!(rows.iter().all(|row| row.area.height() >= 24.0 && row.area.bottom <= 420.0), "{count}");
        assert!(rows.windows(2).all(|rows| rows[0].area.bottom <= rows[1].area.top + 0.01), "{count}");
        let rest = scene.find("more-drives").map_or(0, |rest| rest.name.split(' ').next().unwrap().parse::<u32>().unwrap());
        let shown = rows.iter().filter(|row| row.key.starts_with("drive:")).count() as u32;
        assert_eq!(shown + rest, count);
    }
}

#[test]
fn the_cooling_page_shows_the_warmest_drive() {
    let mut fixture = Fixture::new();
    let scene = fixture.scene(&on(COOLING));
    let tile = scene.find("chart:SSD").unwrap();
    assert!(tile.name.starts_with("SSD: 5"), "{}", tile.name);
    let hint = "Die wärmste von 2 SSDs. Samsung SSD 990 PRO 2TB: 52 °C, WD Blue SN580: 41 °C";
    assert_eq!(tile.hint.as_deref(), Some(hint));
    fixture.disks.remove(0);
    let scene = fixture.scene(&on(COOLING));
    let tile = scene.find("chart:SSD").unwrap();
    assert_eq!((tile.name.as_str(), &tile.hint), ("SSD: 41 °C", &None));
    fixture.drives = Drives::default();
    assert!(!has(&fixture.scene(&on(COOLING)), "chart:SSD"));
}

#[test]
fn the_chart_shows_the_chosen_temperature() {
    let mut fixture = Fixture::new();
    let mut state = on(Page::Device(Device::Cpu));
    let scene = fixture.scene(&state);
    let (first, last) = (scene.find("heat:cpu").unwrap(), scene.find("heat:package").unwrap());
    assert!(first.on && !last.on && last.name == "Temperatur: CPU Package");
    assert!(first.area.left > scene.find("view:cores").unwrap().area.right && last.area.right < scene.find("range").unwrap().area.left);
    assert_eq!(scene.find("value:CPU").unwrap().name, "CPU: 59 °C");
    assert_eq!(scene.find("value:CPU Package").unwrap().name, "CPU Package: 89 °C");
    assert!(scene.find("extremes").unwrap().name.ends_with("Temperatur: Minimum 54 °C, Maximum 59 °C"));
    let effect = click(&fixture, &mut state, "heat:package");
    assert!(matches!(effect, Effect::Perform(Action::CpuHeat(CpuHeat::Package))), "{effect:?}");
    fixture.cpu_heat = CpuHeat::Package;
    let scene = fixture.scene(&state);
    assert!(scene.find("heat:package").unwrap().on);
    assert!(scene.find("extremes").unwrap().name.ends_with("Package: Minimum 82 °C, Maximum 89 °C"));
    // The charts of the cores have no temperature.
    fixture.cpu_view = CpuView::Cores;
    assert!(!has(&fixture.scene(&state), "heat:cpu"));

    // A processor with a single temperature, or a service that only knows one.
    fixture.cpu_view = CpuView::Total;
    fixture.readings.sensors = Some(Sensors { cpu: Some(59.0), ..Default::default() });
    let scene = fixture.scene(&state);
    for key in ["heat:cpu", "heat:package", "value:CPU Package", "section:packageTemperature"] {
        assert!(!has(&scene, key), "{key}");
    }
    assert_eq!(scene.find("value:Temperatur").unwrap().name, "Temperatur: 59 °C");
    assert!(scene.find("extremes").unwrap().name.ends_with("Temperatur: Minimum 54 °C, Maximum 59 °C"));
}

#[test]
fn the_network_can_show_how_well_it_works() {
    let mut fixture = Fixture::new().with_quality();
    fixture.network_view = NetworkView::Bandwidth;
    let mut state = on(Page::Device(Device::Network));
    assert!(!has(&fixture.scene(&state), "link:wlan:signal"));
    let effect = click(&fixture, &mut state, "view:quality");
    assert!(matches!(effect, Effect::Perform(Action::NetworkView(NetworkView::Quality))), "{effect:?}");
    fixture.network_view = NetworkView::Quality;
    let scene = fixture.scene(&state);
    let name = |scene: &Scene, key: &str| scene.find(key).unwrap_or_else(|| panic!("no {key}")).name.clone();
    assert_eq!(name(&scene, "link:ethernet"), "Ethernet: Link 2,5 Gbit/s");
    assert_eq!(name(&scene, "link:wlan"), "WLAN: Link ↓ 1,2 Gbit/s  ↑ 864,8 Mbit/s");
    assert_eq!(name(&scene, "link:ethernet:loss"), "Paketverlust: < 0,01 %, ↓ 12  ↑ 3");
    assert_eq!(name(&scene, "link:wlan:signal"), "Signal: −57 dBm, −76 bis −56");
    assert!(name(&scene, "link:wlan:repeated").ends_with(", ↑ 184.221"));
    assert!(!has(&scene, "link:ethernet:signal"), "a cable has no signal");
    assert!(!has(&scene, "link:tailscale"), "not connected");
    assert!(has(&scene, "adapter:wlan") && has(&scene, "value:Upload"), "the settings stay");

    // The mouse reads all values of the same moment.
    let plot = scene.find("link:wlan:signal").unwrap().area;
    state.mouse = Some((plot.left + plot.width() * 38.0 / 60.0, plot.middle().1));
    let marked = fixture.scene(&state);
    assert!(name(&marked, "link:wlan:signal").starts_with("Signal: −76 dBm"), "{}", name(&marked, "link:wlan:signal"));
    assert!(name(&marked, "link:wlan:errors").starts_with("Fehler: 4,"));
    assert!(texts(&marked).contains(&"Werte vor 22 s"), "{:?}", texts(&marked));
}

#[test]
fn a_driver_without_these_values_gets_a_dash() {
    let mut fixture = Fixture::new().with_quality();
    fixture.adapters[1].wifi = Some(Wifi::default());
    for link in fixture.history.samples.iter_mut().flat_map(|sample| &mut sample.links) {
        (link.repeated, link.signal) = (None, None);
    }
    let scene = fixture.scene(&on(Page::Device(Device::Network)));
    assert_eq!(scene.find("link:wlan:repeated").unwrap().name, "Wiederholt: –, nicht gemeldet");
    assert_eq!(scene.find("link:wlan:signal").unwrap().name, "Signal: –");
}

#[test]
fn the_quality_says_when_there_is_no_adapter_or_no_room() {
    let mut fixture = Fixture::new().with_quality();
    for index in 2..9 {
        let name = format!("Ethernet {index}");
        fixture.adapters.push(Adapter { id: name.clone(), name, is_connected: true, ..Default::default() });
    }
    let state = on(Page::Device(Device::Network));
    let blocks = |scene: &Scene| scene.elements.iter().filter(|element| element.key.ends_with(":loss")).count();
    let scene = fixture.scene(&state);
    assert_eq!(blocks(&scene), 3);
    assert!(texts(&scene).contains(&"6 weitere bei größerem Fenster"));
    assert_eq!(blocks(&fixture.scene_in(sized(1000.0, 1300.0), &state)), 9);
    fixture.adapters.iter_mut().for_each(|adapter| adapter.is_connected = false);
    let scene = fixture.scene(&state);
    assert!(has(&scene, "no-link") && blocks(&scene) == 0);
}

#[test]
fn every_core_has_a_chart() {
    let state = on(Page::Device(Device::Cpu));
    let mut fixture = Fixture::new().with_cores(8);
    fixture.history.samples.last_mut().unwrap().cores[2] = 0.45;
    let scene = fixture.scene(&state);
    assert_eq!(scene.plot, Some(Area { left: 21.0, top: 153.0, right: 619.0, bottom: 419.0 }));
    assert_eq!((cores(&scene)[2].name.as_str(), cores(&scene)[2].role), ("Kern 3: 45 %", Role::Text));
    let shown = texts(&scene);
    for text in ["Kern 1", "Kern 8", "45 %", "vor 60 s", "jetzt", "jeweils 0 bis 100 %"] {
        assert_eq!(shown.iter().filter(|other| **other == text).count(), 1, "{text}");
    }

    let mut fixture = Fixture::new().with_cores(16);
    fixture.has_threads = true;
    let scene = fixture.scene(&state);
    assert!(cores(&scene).len() == 16 && cores(&scene)[15].name.starts_with("Thread 16: "));
    assert!(texts(&scene).contains(&"Thread 16"));

    // No room for the names, and later for no text at all. All cells have the same form, also where the name would fit.
    let mut fixture = Fixture::new().with_cores(32);
    fixture.history.samples.last_mut().unwrap().cores[0] = 0.05;
    let scene = fixture.scene(&state);
    assert!(["1", "32", "5 %"].iter().all(|text| texts(&scene).contains(text)));
    assert!(!texts(&scene).iter().any(|text| text.starts_with("Kern ")));
    let scene = Fixture::new().with_cores(128).scene(&state);
    assert_eq!(cores(&scene).len(), 128);
    assert!(!texts(&scene).contains(&"128") && cores(&scene)[127].name.starts_with("Kern 128: "));

    let scene = Fixture::new().with_cores(0).scene(&state);
    assert!(cores(&scene).is_empty() && scene.plot.is_none());
    assert_eq!(scene.find("cores").unwrap().name, "gerade kein Messwert");
    assert!(texts(&scene).contains(&"gerade kein Messwert") && !texts(&scene).contains(&"jeweils 0 bis 100 %"));
}

#[test]
fn the_mouse_reads_all_cores_at_one_moment() {
    let mut fixture = Fixture::new().with_cores(8);
    for (index, load) in fixture.history.samples[48].cores.iter_mut().enumerate() {
        *load = 0.43 + index as f32 / 100.0;
    }
    let mut state = on(Page::Device(Device::Cpu));
    let lines = |scene: &Scene| scene.marks.iter().filter(|mark| matches!(mark, Mark::Block { alpha: 0.7, .. })).count();
    // On a high and on a low panel that is scrolled.
    for (height, scroll) in [(HEIGHT, 0.0), (400.0, 100.0)] {
        state.page_scroll = scroll;
        let layout = |state: &State| scene(&fixture.facts(), state, low(height), &|text, size, _| text.chars().count() as f32 * size * 0.5);
        let before = layout(&state);
        let cell = cores(&before)[2].area;
        let point = (cell.right - 12.0 * cell.width() / 60.0, cell.bottom - 20.0);
        let effect = state.move_mouse(point, &before, &fixture.devices(), 4.0);
        assert!(matches!(effect, Effect::Draw), "{effect:?}");
        let scene = layout(&state);
        assert_eq!(lines(&scene), 8);
        assert!(texts(&scene).contains(&"Kern 3, vor 12 s: 45 %"), "{:?}", texts(&scene));
        assert_eq!(cores(&scene).iter().map(|core| core.name.as_str()).collect::<Vec<_>>()[..2], ["Kern 1: 43 %", "Kern 2: 44 %"]);
        state.mouse = Some((cell.right - 0.5, point.1));
        assert!(texts(&layout(&state)).iter().any(|text| text.starts_with("Kern 3, jetzt: ")));
        // The text above a chart does not belong to it.
        state.mouse = Some((point.0, cell.top + 5.0));
        assert_eq!(lines(&layout(&state)), 0);
    }
}

/// The texts of the line above the chart, with their colors.
fn extremes_line(scene: &Scene) -> Vec<(String, u32)> {
    let line = scene.plot.unwrap().top - 14.0;
    let left = scene.plot.unwrap().left;
    let texts = scene.marks.iter().filter_map(|mark| match mark {
        Mark::Text { text, place, color, .. } if place.1 == line && (left..left + 500.0).contains(&place.0) => Some((text.clone(), *color)),
        _ => None,
    });
    texts.collect()
}

#[test]
fn the_extremes_stand_above_the_chart() {
    let mut fixture = Fixture::new();
    let mut history = History::default();
    let rate = |download, upload| Some(Rate { download, upload });
    for (time, network, share, celsius) in [(0.0, rate(125_000.0, 1_250.0), 0.05, 54.0), (1.0, rate(12_500.0, 25_000.0), 0.6, 91.0)] {
        let gpus = vec![GpuSample { id: GPU, load: Some(share), memory: Some(0.25), temperature: None }];
        history.push(Sample { time, network, cpu: Some(share), cpu_temperature: Some(celsius), gpus, ..Default::default() });
    }
    fixture.history = history.excerpt(TimeRange::One);
    let line = |fixture: &Fixture, device| {
        let texts = extremes_line(&fixture.scene(&on(Page::Device(device))));
        texts.into_iter().map(|text| text.0).collect::<Vec<_>>().join(" ")
    };
    assert_eq!(line(&fixture, Device::Network), "Upload Min 10 kbit/s Max 200 kbit/s Download Min 100 kbit/s Max 1,0 Mbit/s");
    assert_eq!(line(&fixture, Device::Cpu), "Auslastung Min 5 % Max 60 % Temperatur Min 54 °C Max 91 °C");
    assert_eq!(line(&fixture, Device::Gpu), "Auslastung Min 5 % Max 60 % VRAM Min 3,0 GB Max 3,0 GB");
    let scene = fixture.scene(&on(Page::Device(Device::Cpu)));
    let spoken = "Auslastung: Minimum 5 %, Maximum 60 %; Temperatur: Minimum 54 °C, Maximum 91 °C";
    assert_eq!(scene.find("extremes").unwrap().name, spoken);
    // Only the high temperature stands out.
    let texts = extremes_line(&scene);
    let color = |wanted: &str| texts.iter().find(|text| text.0 == wanted).unwrap().1;
    assert!(color("60 %") == color("54 °C") && color("91 °C") != color("54 °C"));

    fixture.look.layout = Layout::Combined;
    fixture.look.temperature = TemperatureUnit::Fahrenheit;
    fixture.look.video_memory = VideoMemoryUnit::Percent;
    assert_eq!(line(&fixture, Device::Network), "Summe Min 300 kbit/s Max 1,0 Mbit/s");
    assert!(line(&fixture, Device::Cpu).ends_with("Temperatur Min 129 °F Max 196 °F"));
    assert!(line(&fixture, Device::Gpu).ends_with("VRAM Min 25 % Max 25 %"));
    // Nothing was measured there.
    for device in [Device::Disk, Device::Memory] {
        assert_eq!(line(&fixture, device), "");
        assert!(!has(&fixture.scene(&on(Page::Device(device))), "extremes"));
    }
}

#[test]
fn the_extremes_always_fit() {
    let mut fixture = Fixture::new();
    let mut history = History::default();
    for (time, bytes) in [(0.0, 1_100_000_000.0), (1.0, 1_250_000_000.0)] {
        history.push(Sample { time, network: Some(Rate { download: bytes, upload: bytes }), ..Default::default() });
    }
    for history in [fixture.history, history.excerpt(TimeRange::One)] {
        fixture.history = history;
        for unit in [BandwidthUnit::Automatic, BandwidthUnit::Kilobits] {
            fixture.look.bandwidth = unit;
            for device in fixture.devices() {
                let scene = fixture.scene(&on(Page::Device(device)));
                let Some(element) = scene.find("extremes") else { continue };
                let plot = scene.plot.unwrap();
                assert!(element.area.right <= plot.right && element.area.bottom < plot.top, "{device:?} {unit:?}: {:?}", element.area);
            }
        }
    }
}

#[test]
fn long_names_come_as_a_hint() {
    let mut fixture = Fixture::new();
    fixture.adapters[0].name = "Ethernet mit einem sehr langen Namen".into();
    let mut state = on(Page::Device(Device::Network));
    let scene = fixture.scene(&state);
    let point = scene.find("adapter:ethernet").unwrap().area.middle();
    state.move_mouse(point, &scene, &fixture.devices(), 4.0);
    state.shows_hint = true;
    let name = "Ethernet mit einem sehr langen Namen (Intel(R) Ethernet Controller I226-V)";
    let is_shown = |scene: &Scene| scene.marks.iter().any(|mark| matches!(mark, Mark::Text { text, .. } if text == name));
    assert!(!is_shown(&scene) && is_shown(&fixture.scene(&state)));
}

// MARK: Languages

/// Everything that can be read or heard, also as a hint.
fn words(scene: &Scene) -> Vec<String> {
    let marks = scene.marks.iter().filter_map(|mark| if let Mark::Text { text, .. } = mark { Some(text.clone()) } else { None });
    let elements = scene.elements.iter().flat_map(|element| [Some(element.name.clone()), element.hint.clone()]).flatten();
    marks.chain(elements).collect()
}

/// A text that is the same in both languages has probably been forgotten. Either it is missing in the table, or nobody asked it.
#[test]
fn everything_is_translated() {
    const SAME: &str = "Design Icons Icon Graph Standard Orange Pink Indigo Overlay System Version Updates Upload Download Ethernet WLAN Tailscale \
                        Intel Wi-Fi Controller Samsung SSD PRO WD Blue NVIDIA GeForce RTX CPU GPU RAM VRAM Mainboard Thread Minimum Maximum Min Max \
                        Celsius Fahrenheit Serif Bahnschrift DIN Calibri Verdana Trebuchet MS Lucide Deutsch English Alt \
                        Package Link Signal FPS dBm kbit Mbit Gbit kB MB GB TB NetMet PawnIO";
    let fixture = |change: fn(&mut Fixture)| {
        let mut fixture = Fixture::new();
        for (index, fan) in fixture.readings.fans.iter_mut().enumerate() {
            // Otherwise it would be the name that the user has chosen.
            fan.name = index.to_string();
        }
        change(&mut fixture);
        fixture
    };
    let mut fixtures = vec![
        fixture(|_| {}),
        fixture(|fixture| {
            fixture.service = Service::Outdated;
            fixture.look.layout = Layout::Combined;
            fixture.hidden_adapters = look::List(fixture.adapters.iter().map(|adapter| adapter.id.clone()).collect());
            fixture.hidden_disks = look::List(fixture.disks.iter().map(|disk| disk.id.clone()).collect());
            fixture.readings.hidden_fans = std::mem::take(&mut fixture.readings.fans);
        }),
        fixture(|fixture| {
            fixture.service = Service::Missing;
            fixture.readings.sensors = None;
            fixture.cpu_view = CpuView::Cores;
            fixture.readings.hidden_fans = fixture.readings.fans.split_off(3);
            fixture.adapters.iter_mut().for_each(|adapter| adapter.is_connected = false);
            fixture.disks.iter_mut().for_each(|disk| disk.name.clear());
            fixture.letters.clear();
        }),
        fixture(|fixture| fixture.set_modules(&[Some(41.0), None, Some(42.0)])),
        fixture(|fixture| {
            fixture.set_modules(&[Some(41.0)]);
            *fixture = Fixture {
                look: fixture.look.clone(),
                readings: std::mem::replace(&mut fixture.readings, Fixture::new().readings),
                ..Fixture::new().with_cores(8)
            };
        }),
        fixture(|fixture| fixture.readings.memory = None),
        fixture(|_| {}).with_range(TimeRange::Day),
        fixture(|_| {}).with_range(TimeRange::Week),
        fixture(|fixture| fixture.overlay_look = Some(fixture.look.clone())),
        fixture(|fixture| fixture.disk_view = DiskView::Health),
        fixture(|fixture| fixture.cpu_heat = CpuHeat::Package),
        fixture(|fixture| fixture.readings.sensors = Some(Sensors { cpu: Some(59.0), ..Default::default() })),
        fixture(|_| {}).with_quality(),
        {
            let mut fixture = fixture(|_| {}).with_quality();
            fixture.adapters[1].wifi = Some(Wifi::default());
            for index in 2..20 {
                let name = index.to_string();
                fixture.adapters.push(Adapter { id: name.clone(), name, is_connected: true, ..Default::default() });
            }
            fixture
        },
        fixture(|fixture| {
            fixture.network_view = NetworkView::Quality;
            fixture.adapters.iter_mut().for_each(|adapter| adapter.is_connected = false);
        }),
        fixture(|fixture| {
            fixture.look.temperature = TemperatureUnit::Fahrenheit;
            fixture.disk_view = DiskView::Health;
            let failing = Health { temperature: Some(60.0), warning: Some("nur noch lesbar"), ..Default::default() };
            fixture.drives = Drives::with(&[("0", failing), ("1", Health::default())]);
            let more =
                (2..30).map(|number| Disk { id: number.to_string(), name: number.to_string(), number, counters: Default::default() });
            fixture.disks.extend(more);
        }),
    ];
    for power in [Power::OnBattery(Some(12.4)), Power::PluggedIn(Some(40.0))] {
        let mut fixture = fixture(|_| {});
        fixture.readings.power = Some(power);
        fixture.readings.battery = Some(BATTERY);
        fixtures.push(fixture);
    }
    for watts in [Some(1.0), Some(0.0), Some(-1.0), None] {
        let mut fixture = fixture(|_| {});
        fixture.readings.power = Some(Power::PluggedIn(watts));
        fixtures.push(fixture);
    }
    let mut states: Vec<_> = PAGES.map(on).into();
    states.extend([List::Unit, List::Range, List::Refresh].map(|list| State { list: Some(list), ..on(Page::Device(Device::Network)) }));
    states.extend(PAGES.map(|page| State { mouse: Some((300.0, 300.0)), shows_hidden_fans: true, ..on(page) }));
    for color in Colors::ALL {
        states.push(State { hover: Some(format!("color:{}", color.1)), ..on(Page::Looks) });
    }
    states.push(State { rename: Some(Rename { id: "/fan/1".into(), name: "1".into(), is_old: true }), ..on(COOLING) });
    let mut forgotten = std::collections::BTreeSet::new();
    for fixture in &fixtures {
        for state in &states {
            let [german, english] = [Language::German, Language::English].map(|language| {
                language.apply();
                // Wide enough for all texts.
                words(&fixture.scene_in(sized(1600.0, 1000.0), state))
            });
            assert_eq!(german.len(), english.len());
            let is_known = |word: &str| {
                word.chars().filter(|sign| sign.is_alphabetic()).count() < 2 || SAME.split_whitespace().any(|same| same == word)
            };
            let same = german.iter().zip(&english).filter(|(german, english)| german == english).map(|(text, _)| text);
            // Words with digits are names of products.
            forgotten.extend(
                same.filter(|text| {
                    let mut words = text.split(|sign: char| !sign.is_alphanumeric() && sign != '-');
                    !words.all(|word| is_known(word) || word.contains(|sign: char| sign.is_ascii_digit()))
                })
                .cloned(),
            );
        }
    }
    assert!(forgotten.is_empty(), "{forgotten:#?}");
}

// MARK: Drawing

struct Studio {
    artist: Artist,
    ruler: Ruler,
}

impl Studio {
    fn draw(&self, fixture: &Fixture, state: &State, scale: f32) -> Image {
        self.draw_in(STANDARD, fixture, state, scale)
    }

    fn draw_in(&self, frame: Frame, fixture: &Fixture, state: &State, scale: f32) -> Image {
        let facts = fixture.facts();
        let measure = |text: &str, size: f32, bold: bool| self.ruler.width(&self.artist, text, size, bold);
        let scene = scene(&facts, state, frame, &measure);
        let (readings, look) = super::pages::example(facts.look);
        let mut designs = Vec::new();
        if state.page == Page::Looks {
            for (design, ..) in Design::ALL {
                let look = Look { design: *design, ..look.clone() };
                let miniature_scale = scale * super::pages::MINIATURE_SCALE;
                designs.push((*design, self.artist.miniature(&readings, &look, facts.formatter, miniature_scale, facts.dark).unwrap()));
            }
        }
        let has_overlay = scene.marks.iter().any(|mark| matches!(mark, Mark::Picture { picture: Picture::Overlay, .. }));
        let mut overlay =
            has_overlay.then(|| crate::overlay::image(&self.artist, facts.readings, facts.overlay_look, facts.formatter, scale).unwrap());
        paint(&self.artist, &scene, (frame.width, frame.height), scale, Pictures { designs: &mut designs, overlay: overlay.as_mut() })
            .unwrap()
    }
}

fn save(file: &str, (width, height): (usize, usize), pixels: &[u32]) {
    let size = pixels.len() as u32 * 4;
    let mut data = b"BM".to_vec();
    for value in [size + 54, 0, 54, 40, width as u32, (-(height as i32)) as u32, 0x0020_0001, 0, size, 0, 0, 0, 0] {
        data.extend(value.to_le_bytes());
    }
    pixels.iter().for_each(|pixel| data.extend(pixel.to_le_bytes()));
    std::fs::write(file, data).unwrap();
}

/// Draws every page and the states that are hard to reach, dark on the left and light on the right. With NETMET_PANEL_FILE
/// set, saves them as a BMP, in English with NETMET_PANEL_LANGUAGE=english.
#[test]
fn every_page_can_be_drawn() {
    if std::env::var("NETMET_PANEL_LANGUAGE").is_ok_and(|language| language == "english") {
        Language::English.apply();
    }
    let studio = Studio { artist: Artist::new().unwrap(), ruler: Ruler::default() };
    let mut scenes: Vec<(Box<dyn Fn(&mut Fixture)>, State)> = PAGES
        .into_iter()
        .map(|page| {
            let has_power = page == Page::Device(Device::Power);
            let change = move |fixture: &mut Fixture| {
                fixture.readings.power = has_power.then_some(Power::OnBattery(Some(12.4)));
                fixture.readings.battery = has_power.then_some(BATTERY);
            };
            (Box::new(change) as Box<dyn Fn(&mut Fixture)>, on(page))
        })
        .collect();
    let list = State { list: Some(List::Unit), hover: Some("unit:megabits".into()), ..on(Page::Device(Device::Network)) };
    scenes.push((Box::new(|_| {}), list));
    let reading = State { mouse: Some((409.0, 300.0)), ..on(Page::Device(Device::Gpu)) };
    scenes.push((Box::new(|_| {}), reading));
    let dragged = State { lifted: Some((Device::Cpu, 13.0)), ..on(Page::Device(Device::Network)) };
    let first = |fixture: &mut Fixture| fixture.look.order = Order::starting_with(&[crate::segments::Segment::Cpu]);
    scenes.push((Box::new(first), dragged));
    let outdated = |fixture: &mut Fixture| {
        fixture.service = Service::Outdated;
        fixture.look.layout = Layout::Combined;
        fixture.look.temperature = TemperatureUnit::Fahrenheit;
    };
    scenes.push((Box::new(outdated), on(Page::Device(Device::Cpu))));
    let modules = |fixture: &mut Fixture| {
        fixture.set_modules(&[Some(41.3), None, Some(42.6), Some(80.2)]);
    };
    scenes.push((Box::new(modules), on(Page::Device(Device::Memory))));
    let warm = |fixture: &mut Fixture| fixture.set_modules(&[Some(41.3), Some(42.6), Some(44.1), Some(46.2)]);
    scenes.push((Box::new(warm), State { mouse: Some((300.0, 300.0)), ..on(Page::Device(Device::Memory)) }));
    let one = |fixture: &mut Fixture| fixture.set_modules(&[Some(52.0)]);
    scenes.push((Box::new(one), on(Page::Device(Device::Memory))));
    let eight = |fixture: &mut Fixture| fixture.set_modules(&(0..8).map(|index| Some(40.0 + 3.0 * f64::from(index))).collect::<Vec<_>>());
    scenes.push((Box::new(eight), State { mouse: Some((300.0, 300.0)), ..on(Page::Device(Device::Memory)) }));
    let old_service = |fixture: &mut Fixture| {
        fixture.service = Service::Outdated;
        fixture.readings.sensors = Some(Sensors::default());
    };
    scenes.push((Box::new(old_service), on(Page::Device(Device::Memory))));
    let disabled = |fixture: &mut Fixture| {
        fixture.overlay_is_on = false;
        fixture.shortcut = ("Strg+Alt+N".into(), "Schaltet das Overlay in allen Programmen ein und aus".into());
    };
    let waiting = |fixture: &mut Fixture| {
        fixture.shortcut = ("Strg+Alt+N".into(), "Tasten drücken und loslassen. Entf entfernt sie, Esc bricht ab.".into());
    };
    scenes.push((Box::new(waiting), State { records: true, ..on(Page::Overlay) }));
    let focused = State { focus: Some("shortcut".into()), shows_focus: true, ..on(Page::Overlay) };
    scenes.push((Box::new(disabled), focused));
    let chosen = |fixture: &mut Fixture| {
        fixture.overlay_look = Some(Look { sections: vec![Section::Cpu, Section::Gpu, Section::GpuTemperature], ..fixture.look.clone() });
    };
    scenes.push((Box::new(chosen), on(Page::Overlay)));
    let crowded = |fixture: &mut Fixture| {
        fixture.look.layout = Layout::Combined;
        for index in 2..6 {
            let name = format!("Ethernet {index}");
            fixture.adapters.push(Adapter { id: name.clone(), name, description: "USB".into(), is_connected: true, ..Default::default() });
        }
    };
    scenes.push((Box::new(crowded), on(Page::Device(Device::Network))));

    let fast = |fixture: &mut Fixture| {
        let mut history = History::default();
        for second in 0..=60 {
            let bytes = 1.25e9 * (0.8 + 0.2 * (f64::from(second) / 5.0).sin());
            history.push(Sample { time: f64::from(second), network: Some(Rate { download: bytes, upload: bytes }), ..Default::default() });
        }
        fixture.history = history.excerpt(TimeRange::One);
        fixture.look.bandwidth = BandwidthUnit::Kilobits;
    };
    scenes.push((Box::new(fast), on(Page::Device(Device::Network))));

    let hour = |fixture: &mut Fixture| *fixture = Fixture { dark: fixture.dark, ..Fixture::new().with_range(TimeRange::Sixty) };
    let list = State { list: Some(List::Range), hover: Some("range:30".into()), ..on(Page::Device(Device::Network)) };
    scenes.push((Box::new(hour), list));
    let quarter = |fixture: &mut Fixture| *fixture = Fixture { dark: fixture.dark, ..Fixture::new().with_range(TimeRange::Fifteen) };
    scenes.push((Box::new(quarter), State { mouse: Some((300.0, 300.0)), ..on(Page::Device(Device::Cpu)) }));

    let week = |fixture: &mut Fixture| *fixture = Fixture { dark: fixture.dark, ..Fixture::new().with_range(TimeRange::Week) };
    scenes.push((Box::new(week), State { mouse: Some((300.0, 300.0)), ..on(Page::Device(Device::Cpu)) }));

    let cores = |fixture: &mut Fixture| *fixture = Fixture { dark: fixture.dark, ..Fixture::new().with_cores(10) };
    scenes.push((Box::new(cores), State { mouse: Some((300.0, 220.0)), ..on(Page::Device(Device::Cpu)) }));
    let threads = |fixture: &mut Fixture| {
        *fixture = Fixture { dark: fixture.dark, has_threads: true, ..Fixture::new().with_range(TimeRange::Fifteen).with_cores(32) }
    };
    scenes.push((Box::new(threads), on(Page::Device(Device::Cpu))));
    let many = |fixture: &mut Fixture| *fixture = Fixture { dark: fixture.dark, ..Fixture::new().with_cores(128) };
    scenes.push((Box::new(many), on(Page::Device(Device::Cpu))));
    let unknown = |fixture: &mut Fixture| fixture.cpu_view = CpuView::Cores;
    scenes.push((Box::new(unknown), on(Page::Device(Device::Cpu))));

    let package = |fixture: &mut Fixture| fixture.cpu_heat = CpuHeat::Package;
    scenes.push((Box::new(package), State { mouse: Some((300.0, 300.0)), ..on(Page::Device(Device::Cpu)) }));
    let hot = |fixture: &mut Fixture| {
        fixture.look.temperature = TemperatureUnit::Fahrenheit;
        fixture.cpu_heat = CpuHeat::Package;
    };
    scenes.push((Box::new(hot), on(Page::Device(Device::Cpu))));
    let single = |fixture: &mut Fixture| fixture.readings.sensors = Some(Sensors { cpu: Some(59.0), ..Default::default() });
    scenes.push((Box::new(single), on(Page::Device(Device::Cpu))));
    let quality = |fixture: &mut Fixture| *fixture = Fixture { dark: fixture.dark, ..Fixture::new().with_quality() };
    scenes.push((Box::new(quality), on(Page::Device(Device::Network))));
    scenes.push((Box::new(quality), State { mouse: Some((400.0, 375.0)), ..on(Page::Device(Device::Network)) }));
    let only_wifi = move |fixture: &mut Fixture| {
        quality(fixture);
        fixture.adapters[0].is_connected = false;
    };
    scenes.push((Box::new(only_wifi), on(Page::Device(Device::Network))));

    let at_fan = State { mouse: Some((420.0, 390.0)), ..on(COOLING) };
    scenes.push((Box::new(|_| {}), at_fan));
    scenes.push((Box::new(|_| {}), State { hover: Some("rename:/fan/3".into()), ..on(COOLING) }));
    let rename = |name: &str, is_old| Some(Rename { id: "/fan/3".into(), name: name.into(), is_old });
    scenes.push((Box::new(|_| {}), State { rename: rename("Gehäuse 1", true), ..on(COOLING) }));
    scenes.push((Box::new(|_| {}), State { rename: rename("Vorn lin", false), ..on(COOLING) }));
    let all_tabs = |fixture: &mut Fixture| {
        fixture.readings.power = Some(Power::OnBattery(Some(12.4)));
        fixture.service = Service::Outdated;
        fixture.readings.fans.truncate(2);
    };
    scenes.push((Box::new(all_tabs), on(COOLING)));
    let many_fans = |fixture: &mut Fixture| {
        let last = fixture.readings.fans.pop().unwrap();
        fixture.readings.fans.extend((4..14).map(|index| {
            let name = format!("Gehäuse {index} hinten oben");
            Fan { id: format!("/fan/{index}"), name, place: index % 6, ..last.clone() }
        }));
    };
    scenes.push((Box::new(many_fans), on(COOLING)));
    let full_board = |fixture: &mut Fixture| {
        fixture.readings.fans.remove(2);
        let last = fixture.readings.fans[4].clone();
        fixture.readings.fans.extend([4, 5].map(|number| Fan {
            id: format!("/fan/{}", number + 2),
            name: format!("Gehäuse {number}"),
            ..last.clone()
        }));
    };
    let hide = |fixture: &mut Fixture, count: usize| {
        fixture.readings.hidden_fans = fixture.readings.fans.split_off(6 - count);
    };
    scenes.push((Box::new(move |fixture| hide(fixture, 2)), State { shows_hidden_fans: true, ..on(COOLING) }));
    scenes.push((Box::new(move |fixture| hide(fixture, 1)), State { hover: Some("hide:/fan/3".into()), ..on(COOLING) }));
    scenes.push((Box::new(move |fixture| hide(fixture, 6)), on(COOLING)));
    scenes.push((Box::new(full_board), State { hover: Some("rename:/fan/1".into()), ..on(COOLING) }));

    let four = |fixture: &mut Fixture| {
        fixture.set_modules(&[Some(41.3), None, Some(42.6), Some(80.2)]);
        fixture.look.temperature = TemperatureUnit::Fahrenheit;
    };
    scenes.push((Box::new(four), State { mouse: Some((420.0, 390.0)), ..on(COOLING) }));
    let eight = |fixture: &mut Fixture| fixture.set_modules(&(0..8).map(|index| Some(40.0 + 3.0 * f64::from(index))).collect::<Vec<_>>());
    scenes.push((Box::new(eight), on(COOLING)));
    let health = |fixture: &mut Fixture| fixture.disk_view = DiskView::Health;
    scenes.push((Box::new(health), on(DISK)));
    let failing = |fixture: &mut Fixture| {
        fixture.disk_view = DiskView::Health;
        let warning = Some("nicht mehr zuverlässig");
        let first = Health { temperature: Some(74.0), wear: Some(1.07), written: Some(1_250_000_000_000_000), warning };
        let hard_disk = Health { written: Some(62_000_000_000_000), ..Default::default() };
        fixture.drives = Drives::with(&[("0", first), ("1", Health::default()), ("2", hard_disk)]);
        fixture.disks.push(Disk { id: "2".into(), name: "Seagate ST2000DX002-2DV164".into(), number: 2, counters: Default::default() });
    };
    scenes.push((Box::new(failing), State { mouse: Some((300.0, 190.0)), ..on(DISK) }));

    let scale = std::env::var("NETMET_PANEL_SCALE").map_or(1.0, |scale| scale.parse().unwrap());
    let (width, height) = ((WIDTH * scale) as usize, (HEIGHT * scale) as usize);
    let gap = 20;
    let row = (height + gap) * (2 * width + gap);
    let mut canvas = vec![0xFF80_8080u32; row * scenes.len()];
    let known = RefCell::new(Vec::<Vec<u32>>::new());
    for (index, (change, state)) in scenes.iter().enumerate() {
        for (column, dark) in [true, false].into_iter().enumerate() {
            let mut fixture = Fixture { dark, ..Fixture::new() };
            change(&mut fixture);
            let mut image = studio.draw(&fixture, state, scale);
            assert_eq!((image.width as usize, image.height as usize), (width, height));
            let pixels = image.pixels();
            assert!(pixels.iter().all(|pixel| pixel >> 24 == 255), "a hole in the panel");
            for (y, line) in pixels.chunks_exact(width).enumerate() {
                let start = index * row + y * (2 * width + gap) + column * (width + gap);
                canvas[start..start + width].copy_from_slice(line);
            }
            assert!(!known.borrow().contains(&pixels.to_vec()), "looks like another one");
            known.borrow_mut().push(pixels.to_vec());
        }
    }
    // As wide as both columns.
    let large = sized(2.0 * WIDTH, 800.0);
    let threads = Fixture { has_threads: true, dark: false, ..Fixture::new().with_range(TimeRange::Fifteen).with_cores(32) };
    for (fixture, frame, page) in [
        (Fixture::new(), large, Page::Device(Device::Network)),
        (threads, large, Page::Device(Device::Cpu)),
        (Fixture::new(), Frame { grip: None, ..large }, Page::Looks),
    ] {
        let mut image = studio.draw_in(frame, &fixture, &on(page), scale);
        let width = image.width as usize;
        for line in image.pixels().chunks_exact(width) {
            assert!(line.iter().all(|pixel| pixel >> 24 == 255), "a hole in the panel");
            canvas.extend(line);
            canvas.extend(vec![0xFF80_8080u32; gap]);
        }
        canvas.extend(vec![0xFF80_8080u32; gap * (width + gap)]);
    }
    if let Ok(file) = std::env::var("NETMET_PANEL_FILE") {
        let width = 2 * width + gap;
        save(&file, (width, canvas.len() / width), &canvas);
    }
}

#[test]
fn every_scale_can_be_drawn() {
    let studio = Studio { artist: Artist::new().unwrap(), ruler: Ruler::default() };
    for scale in [1.0, 1.25, 1.5, 1.75, 3.0] {
        let mut image = studio.draw(&Fixture::new(), &on(Page::Device(Device::Network)), scale);
        let width = image.width as usize;
        // The accent of the chosen tab is sharp at every scale.
        let row = ((1.0 * scale).round() as usize) * width;
        assert_eq!(image.pixels()[row + (60.0 * scale) as usize], 0xFF4CC2FF, "{scale}");
    }
}

#[test]
fn a_line_break_in_a_name_does_not_stop_the_drawing() {
    let studio = Studio { artist: Artist::new().unwrap(), ruler: Ruler::default() };
    let mut fixture = Fixture::new();
    for sign in ['\n', '\r', '\u{85}', '\u{2028}'] {
        fixture.adapters[0].name = format!("Zwei{sign}Zeilen");
        studio.draw(&fixture, &on(Page::Device(Device::Network)), 1.0);
    }
}

#[test]
fn long_values_do_not_run_into_anything() {
    for language in [Language::German, Language::English] {
        language.apply();
        check_long_values();
    }
}

fn check_long_values() {
    let studio = Studio { artist: Artist::new().unwrap(), ruler: Ruler::default() };
    let measure = |text: &str, size: f32, bold: bool| studio.ruler.width(&studio.artist, text, size, bold);
    let check = |fixture: &Fixture, state: &State| {
        let scene = scene(&fixture.facts(), state, STANDARD, &measure);
        let texts = scene.marks.iter().filter_map(|mark| match mark {
            Mark::Text { text, size, bold, place, .. } => Some((text, place.0, place.0 + measure(text, *size, *bold), place.1)),
            _ => None,
        });
        let texts: Vec<_> = texts.collect();
        for (index, one) in texts.iter().enumerate() {
            assert!(one.1 >= 2.0, "{one:?} starts outside");
            // The box with the values covers what is in the chart.
            for other in texts[index + 1..].iter().filter(|other| other.3 == one.3) {
                assert!(one.2 <= other.1 || other.2 <= one.1, "{one:?} and {other:?}");
            }
        }
    };
    for page in PAGES {
        check(&Fixture::new(), &on(page));
    }
    for unit in BandwidthUnit::ALL.iter().map(|unit| unit.0) {
        for factor in [1.0, 100.0, 2500.0] {
            let mut fixture = Fixture::new();
            fixture.look.bandwidth = unit;
            for sample in &mut fixture.history.samples {
                sample.network = sample.network.map(|rate| Rate { upload: rate.upload * factor, download: rate.download * factor });
            }
            for layout in [Layout::Separate, Layout::Combined] {
                fixture.look.layout = layout;
                let mut state = on(Page::Device(Device::Network));
                let plot = fixture.scene(&state).plot.unwrap();
                for share in [0.1, 0.55, 0.77, 1.0] {
                    state.mouse = Some((plot.left + share * plot.width(), plot.middle().1));
                    check(&fixture, &state);
                }
            }
        }
    }
    for (range, ..) in TimeRange::ALL {
        // Both axes leave the least room for the times.
        let fixture = Fixture::new().with_range(*range);
        check(&fixture, &on(Page::Device(Device::Cpu)));
    }
    check(&Fixture::new(), &on(Page::System));
    let quality = Fixture::new().with_quality();
    check(&quality, &on(Page::Device(Device::Network)));
    check(&quality, &State { mouse: Some((400.0, 375.0)), ..on(Page::Device(Device::Network)) });
    let mut fixture = Fixture::new();
    for power in [Power::PluggedIn(Some(136.2)), Power::PluggedIn(Some(0.0)), Power::PluggedIn(Some(-36.2)), Power::OnBattery(Some(112.4))]
    {
        fixture.readings.power = Some(power);
        for battery in [BATTERY, Battery { health: Some(1.0), cycles: Some(1888), minutes_left: Some(1_439) }] {
            fixture.readings.battery = Some(battery);
            check(&fixture, &on(Page::Device(Device::Power)));
        }
    }
    fixture.look.temperature = TemperatureUnit::Fahrenheit;
    fixture.readings.fans[3].name = "W".repeat(24);
    for count in [1, 4, 6] {
        for (sensors, service) in [(true, Service::Current), (true, Service::Outdated), (false, Service::Missing)] {
            fixture.service = service;
            fixture.readings.sensors = sensors.then(|| Sensors { cpu: Some(99.0), ..Default::default() });
            let all = fixture.readings.fans.clone();
            fixture.readings.fans.drain(..6 - count);
            check(&fixture, &on(COOLING));
            check(&fixture, &State { mouse: Some((420.0, 390.0)), ..on(COOLING) });
            fixture.readings.fans = all;
        }
    }
    for count in [0, 1, 2, 4, 8] {
        fixture.set_modules(&vec![Some(99.0); count]);
        for service in [Service::Missing, Service::Outdated, Service::Current] {
            fixture.service = service;
            check(&fixture, &on(Page::Device(Device::Memory)));
            check(&fixture, &State { mouse: Some((300.0, 300.0)), ..on(Page::Device(Device::Memory)) });
            check(&fixture, &on(Page::Device(Device::Cpu)));
            check(&fixture, &on(COOLING));
            check(&fixture, &State { mouse: Some((420.0, 390.0)), ..on(COOLING) });
        }
    }
}

#[test]
fn disks_are_named_after_product_and_letters() {
    let title = |name: &str, number| {
        let (name, place) = disk_title(&Disk { id: "".into(), name: name.into(), number, counters: Default::default() }, &LETTERS);
        (name.leak() as &str, place.leak() as &str)
    };
    const LETTERS: [(u32, char); 3] = [(0, 'C'), (1, 'D'), (0, 'E')];
    assert_eq!(title("Samsung SSD 990 PRO 2TB", 0), ("Samsung SSD 990 PRO 2TB", "C:, E:"));
    assert_eq!(title("SanDisk Ultra", 2), ("SanDisk Ultra", "Datenträger 2"));
    assert_eq!(title("", 1), ("D:", ""));
}

#[test]
fn an_open_list_covers_what_is_below_its_edge() {
    let mut fixture = Fixture::new();
    fixture.readings.gpus.push(Gpu { id: (0, 2), name: "Intel".into(), ..Default::default() });
    for (device, opener) in [(Device::Network, "unit"), (Device::Network, "range"), (Device::Network, "refresh"), (Device::Gpu, "gpu")] {
        let mut state = on(Page::Device(device));
        click(&fixture, &mut state, opener);
        let scene = fixture.scene(&state);
        let list = scene.list.unwrap();
        for y in list.top as i32 + 1..list.bottom as i32 {
            for x in list.left as i32 + 1..list.right as i32 {
                let hit = scene.at((x as f32, y as f32));
                assert!(hit.is_none_or(|element| element.role == Role::Item), "{opener}: {:?}", hit.map(|element| &element.key));
            }
        }
    }
}

#[test]
fn a_list_closes_when_its_device_is_gone() {
    let mut fixture = Fixture::new();
    fixture.readings.gpus.push(Gpu { id: (0, 2), name: "Intel".into(), ..Default::default() });
    let mut state = on(Page::Device(Device::Gpu));
    click(&fixture, &mut state, "gpu");
    state.follow(&fixture.scene(&state));
    assert!(state.list.is_some());
    fixture.readings.gpus.pop();
    let scene = fixture.scene(&state);
    state.follow(&scene);
    assert!(state.list.is_none());
    state.key(Key::Tab { backwards: false }, &scene);
    let first = state.focus.clone();
    state.key(Key::Tab { backwards: false }, &scene);
    assert_ne!(state.focus, first);
}

#[test]
fn a_scrolled_chart_ignores_the_mouse_over_the_tabs() {
    let fixture = Fixture::new();
    let mut state = on(Page::Device(Device::Cpu));
    state.page_scroll = 150.0;
    let marks = |state: &State| {
        let scene = scene(&fixture.facts(), state, low(400.0), &|text, size, _| text.chars().count() as f32 * size * 0.5);
        scene.marks.len()
    };
    let without = marks(&state);
    state.mouse = Some((300.0, 50.0));
    assert_eq!(marks(&state), without);
    state.mouse = Some((300.0, 150.0));
    assert!(marks(&state) > without);
}
