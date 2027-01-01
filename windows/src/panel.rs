//! The panel that opens with a click on the display: a chart for every device and all settings.
//! `pages` decides what stands where, `paint` draws it, and `window` connects both with Windows.

mod automation;
mod builder;
mod chart;
mod pages;
mod paint;
mod quality;
mod scene;
mod window;

pub use window::{Panel, open, register, toggle};

use crate::Action;
use crate::designs::Device;
use crate::fans::LONGEST_NAME;
use crate::gpu::Id;
use crate::look::Weight;
use crate::segments::Order;
use pages::{slider_value, tab_edges, tab_target};
use scene::{Act, Area, List, Role, Scene, Scroller};
use std::time::{Duration, Instant};

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Page {
    Device(Device),
    Looks,
    Units,
    Overlay,
    System,
}

/// What the user does with the panel. All of it ends when the panel closes, only the device stays for the next time.
pub struct State {
    pub page: Page,
    /// Where a second click on the button of a page leads back to.
    device: Device,
    /// None for the first one.
    pub gpu: Option<Id>,
    /// In units, relative to the window. None while the mouse is outside.
    pub mouse: Option<(f32, f32)>,
    /// Keys of the elements below the mouse, held down and focused.
    pub hover: Option<String>,
    pub pressed: Option<String>,
    pub focus: Option<String>,
    /// Only after the keyboard has been used.
    pub shows_focus: bool,
    pub shows_hint: bool,
    pub list: Option<List>,
    pub page_scroll: f32,
    pub column_scroll: f32,
    /// The dragged tab and its left edge.
    pub lifted: Option<(Device, f32)>,
    /// How far tabs still are from their new places.
    pub shifts: Vec<(Device, f32)>,
    /// The weights that the chosen font really has.
    pub weights: Vec<Weight>,
    /// The keyboard chooses the keys for the overlay instead of moving the focus. `Recorder` gets them before `key`.
    pub records: bool,
    /// The keyboard writes the name of a fan.
    pub rename: Option<Rename>,
    /// A click elsewhere does not close the panel.
    pub is_pinned: bool,
    /// The page for the fans also shows the hidden ones.
    pub shows_hidden_fans: bool,
    grab: Option<Grab>,
    moves: Vec<Move>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Rename {
    pub id: String,
    pub name: String,
    /// Nothing has been written yet. The first letter replaces the old name.
    pub is_old: bool,
}

/// What the held mouse button does.
enum Grab {
    /// Maybe just a click. `grip` is where in the tab the mouse is.
    Tab {
        device: Device,
        start: f32,
        grip: f32,
        before: Order,
    },
    Slider(Area),
    /// Where mouse and content were, and how far the content moves per unit of the mouse.
    Bar {
        scroller: Scroller,
        start: f32,
        from: f32,
        speed: f32,
    },
}

/// A tab on the way to its new place.
struct Move {
    device: Device,
    distance: f32,
    start: Instant,
}

const MOVE_TIME: Duration = Duration::from_millis(120);

/// What has to happen after the state has changed.
#[derive(Debug, Default)]
pub enum Effect {
    #[default]
    None,
    Draw,
    Perform(Action),
    /// The devices in this order, which is only stored with the end of the drag.
    Arrange(Order),
    SaveOrder,
    /// The drag was interrupted.
    Restore(Order),
    Transparency(u32),
    Pin,
    Maximize,
    /// The mouse holds an empty spot of a pinned panel and takes the window along.
    Move,
    Close,
}

/// Keys that mean something in the panel.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Key {
    Tab {
        backwards: bool,
    },
    Arrow(f32, f32),
    PageUp,
    PageDown,
    /// The space bar.
    Press,
    Enter,
    Escape,
}

impl State {
    pub fn new(device: Device) -> Self {
        Self {
            page: Page::Device(device),
            device,
            gpu: None,
            mouse: None,
            hover: None,
            pressed: None,
            focus: None,
            shows_focus: false,
            shows_hint: false,
            list: None,
            page_scroll: 0.0,
            column_scroll: 0.0,
            lifted: None,
            shifts: Vec::new(),
            weights: Vec::new(),
            records: false,
            rename: None,
            is_pinned: false,
            shows_hidden_fans: false,
            grab: None,
            moves: Vec::new(),
        }
    }

    pub fn device(&self) -> Device {
        self.device
    }

    // MARK: Mouse

    /// `devices` are those with a tab, in their current order, `threshold` how far a click may slip.
    pub fn move_mouse(&mut self, point: (f32, f32), scene: &Scene, devices: &[Device], threshold: f32) -> Effect {
        let before = self.mouse.replace(point);
        self.shows_hint = false;
        match &self.grab {
            Some(Grab::Tab { device, start, grip, before }) => {
                let (device, left, before) = (*device, point.0 - grip, before.clone());
                if self.lifted.is_none() && (point.0 - start).abs() < threshold {
                    return Effect::None;
                }
                let edges = tab_edges(devices.len(), scene.width);
                let left = left.clamp(edges[0] - 6.0, edges[devices.len() - 1] + 6.0);
                self.lifted = Some((device, left));
                self.list = None;
                return self.arrange(device, tab_target(devices.len(), scene.width, left), &edges, devices, &before);
            }
            Some(Grab::Slider(area)) => return Effect::Transparency(slider_value(area, point.0)),
            Some(Grab::Bar { scroller, start, from, speed }) => {
                let scroll = from + (point.1 - start) * speed;
                return self.scroll_to(*scroller, scroll, scene);
            }
            None => {}
        }
        let hover = scene.at(point).filter(|element| element.enabled || element.hint.is_some()).map(|element| element.key.clone());
        let is_in_plot = |point: (f32, f32)| scene.plot.is_some_and(|plot| plot.grown(1.0).contains(point));
        let is_same = hover == self.hover;
        self.hover = hover;
        let moves_mark = self.page == Page::Device(self.device) && (is_in_plot(point) || before.is_some_and(is_in_plot));
        if is_same && !moves_mark { Effect::None } else { Effect::Draw }
    }

    /// Moves a tab to another place and lets the others slide there. `before` is the order before the mouse took the tab.
    fn arrange(&mut self, device: Device, to: usize, edges: &[f32], devices: &[Device], before: &Order) -> Effect {
        let Some(from) = devices.iter().position(|other| *other == device).filter(|from| *from != to) else { return Effect::Draw };
        let mut after = devices.to_vec();
        after.remove(from);
        after.insert(to, device);
        let now = Instant::now();
        for (index, other) in after.iter().enumerate().filter(|(_, other)| **other != device) {
            let old = devices.iter().position(|device| device == other).unwrap_or(index);
            if old != index {
                let still = self.shifts.iter().find(|shift| shift.0 == *other).map_or(0.0, |shift| shift.1);
                self.moves.retain(|other_move| other_move.device != *other);
                self.moves.push(Move { device: *other, distance: edges[old] + still - edges[index], start: now });
            }
        }
        self.animate(now);
        // Always from the old order, or a tab that comes back would have moved past segments without a tab.
        let shown = before.sorted(devices.iter().map(|device| device.segment()).collect());
        let from = shown.iter().position(|segment| *segment == device.segment()).unwrap_or(from);
        Effect::Arrange(if from == to { before.clone() } else { before.with_moved(&shown, from, to) })
    }

    /// The places of the tabs at `now`. Returns whether some are still on their way.
    pub fn animate(&mut self, now: Instant) -> bool {
        self.moves.retain(|tab| now.duration_since(tab.start) < MOVE_TIME);
        let shift = |tab: &Move| {
            let rest = 1.0 - now.duration_since(tab.start).as_secs_f32() / MOVE_TIME.as_secs_f32();
            (tab.device, tab.distance * rest * rest)
        };
        self.shifts = self.moves.iter().map(shift).collect();
        !self.moves.is_empty()
    }

    pub fn leave(&mut self) -> Effect {
        self.mouse = None;
        self.hover = None;
        self.shows_hint = false;
        Effect::Draw
    }

    pub fn press(&mut self, point: (f32, f32), scene: &Scene, order: &Order) -> Effect {
        self.mouse = Some(point);
        self.shows_focus = false;
        self.shows_hint = false;
        self.records = false;
        // A click beside the name stores it, and still does what it would do otherwise.
        if self.rename.is_some() && scene.find(pages::NEW_NAME).is_none_or(|field| !field.visible().contains(point)) {
            let stored = self.end_rename();
            let effect = self.press(point, scene, order);
            return if matches!(stored, Effect::Perform(_)) { stored } else { effect };
        }
        if scene.list.is_some_and(|list| !list.contains(point)) {
            self.list = None;
            return Effect::Draw;
        }
        let empty = if self.is_pinned { Effect::Move } else { Effect::Draw };
        let Some(element) = scene.at(point).filter(|element| element.enabled) else { return empty };
        if element.can_focus() {
            self.focus = Some(element.key.clone());
        }
        match &element.act {
            Act::None => return empty,
            Act::Slide => {
                self.grab = Some(Grab::Slider(element.area));
                self.pressed = Some(element.key.clone());
                return Effect::Transparency(slider_value(&element.area, point.0));
            }
            Act::Scroll(scroller, speed) => {
                self.grab = Some(Grab::Bar { scroller: *scroller, start: point.1, from: *self.scroller(*scroller), speed: *speed });
            }
            Act::Show(Page::Device(device)) => {
                self.grab = Some(Grab::Tab { device: *device, start: point.0, grip: point.0 - element.area.left, before: order.clone() });
            }
            _ => {}
        }
        self.pressed = Some(element.key.clone());
        Effect::Draw
    }

    pub fn release(&mut self, point: (f32, f32), scene: &Scene) -> Effect {
        let (grab, lifted, pressed) = (self.grab.take(), self.lifted.take(), self.pressed.take());
        self.hover = scene.at(point).map(|element| element.key.clone());
        if lifted.is_some() {
            return Effect::SaveOrder;
        }
        if matches!(grab, Some(Grab::Slider(_) | Grab::Bar { .. })) {
            return Effect::Draw;
        }
        let element = pressed.and_then(|key| scene.at(point).filter(|element| element.key == key && element.enabled));
        element.map_or(Effect::Draw, |element| self.act(&element.act.clone()))
    }

    /// Another window has the keyboard, but the panel stays open. Returns what stores the new name of a fan.
    pub fn rest(&mut self) -> Effect {
        self.records = false;
        self.list = None;
        self.shows_focus = false;
        self.end_rename()
    }

    /// Something else took the mouse away.
    pub fn interrupt(&mut self) -> Effect {
        self.pressed = None;
        match (self.grab.take(), self.lifted.take()) {
            (Some(Grab::Tab { before, .. }), Some(_)) => Effect::Restore(before),
            (None, None) => Effect::None,
            _ => Effect::Draw,
        }
    }

    pub fn wheel(&mut self, point: (f32, f32), notches: f32, scene: &Scene) -> Effect {
        const COLUMN_STEP: f32 = 32.0;
        const PAGE_STEP: f32 = 48.0;
        if self.list.is_some() || self.lifted.is_some() {
            return Effect::None;
        }
        let in_column = |element: &&scene::Element| matches!(element.clip, Some((Scroller::Column, clip)) if clip.contains(point));
        let (scroller, step) = if scene.elements.iter().any(|element| in_column(&element)) {
            (Scroller::Column, COLUMN_STEP)
        } else {
            (Scroller::Page, PAGE_STEP)
        };
        let from = *self.scroller(scroller);
        self.scroll_to(scroller, from - notches * step, scene)
    }

    /// Takes over what the scene had no room or no use for, for example when a device is gone.
    pub fn follow(&mut self, scene: &Scene) {
        self.page_scroll = self.page_scroll.min(scene.page_overflow);
        self.column_scroll = self.column_scroll.min(scene.column_overflow);
        if scene.list.is_none() {
            self.list = None;
        }
    }

    fn scroller(&mut self, scroller: Scroller) -> &mut f32 {
        match scroller {
            Scroller::Page => &mut self.page_scroll,
            Scroller::Column => &mut self.column_scroll,
        }
    }

    fn scroll_to(&mut self, scroller: Scroller, scroll: f32, scene: &Scene) -> Effect {
        let overflow = if scroller == Scroller::Page { scene.page_overflow } else { scene.column_overflow };
        let place = self.scroller(scroller);
        let before = std::mem::replace(place, scroll.clamp(0.0, overflow));
        if *place == before { Effect::None } else { Effect::Draw }
    }

    // MARK: Keyboard and screen readers

    pub fn key(&mut self, key: Key, scene: &Scene) -> Effect {
        if self.rename.is_some() {
            return match key {
                Key::Escape => {
                    self.rename = None;
                    Effect::Draw
                }
                Key::Enter => self.end_rename(),
                Key::Tab { backwards } => self.rename_next(backwards, scene),
                _ => Effect::None,
            };
        }
        if key == Key::Escape {
            return if self.lifted.is_some() {
                self.interrupt()
            } else if self.list.take().is_some() {
                Effect::Draw
            } else {
                Effect::Close
            };
        }
        if self.grab.is_some() {
            return Effect::None;
        }
        self.shows_hint = false;
        self.shows_focus = true;
        let focused = self.focus.as_deref().and_then(|key| scene.find(key)).filter(|element| {
            // An open list takes the focus from what has opened it.
            element.can_focus() && (scene.list.is_none() || element.role == Role::Item)
        });
        let Some(element) = focused else {
            self.focus = scene.next_stop(None, matches!(key, Key::Tab { backwards: true }));
            return self.reveal(scene);
        };
        if let Role::Slider(most) = element.role {
            let step = match key {
                Key::Arrow(dx, dy) => (dx - dy) as i32,
                Key::PageUp => 10,
                Key::PageDown => -10,
                _ => 0,
            };
            if step != 0 {
                return Effect::Transparency(element.value.saturating_add_signed(step).min(most));
            }
        }
        match key {
            Key::Tab { .. } if self.list.is_some() => return Effect::None,
            Key::Tab { backwards } => self.focus = scene.next_stop(self.focus.as_deref(), backwards),
            Key::Arrow(dx, dy) => {
                if let Some(next) = scene.neighbor(&element.key, (dx, dy)) {
                    self.focus = Some(next);
                }
            }
            Key::Press | Key::Enter => return self.act(&element.act.clone()),
            Key::PageUp | Key::PageDown | Key::Escape => return Effect::Draw,
        }
        self.reveal(scene)
    }

    /// A character while the name of a fan is being changed.
    pub fn write(&mut self, sign: char) -> Effect {
        let Some(rename) = &mut self.rename else { return Effect::None };
        let is_old = std::mem::take(&mut rename.is_old);
        match sign {
            '\u{8}' if is_old => rename.name.clear(),
            '\u{8}' => {
                rename.name.pop();
            }
            // The space bar may just have chosen the fan.
            ' ' if is_old || rename.name.is_empty() => rename.is_old = is_old,
            sign if sign.is_control() => rename.is_old = is_old,
            sign => {
                if is_old {
                    rename.name.clear();
                }
                if rename.name.chars().count() < LONGEST_NAME {
                    rename.name.push(sign);
                }
            }
        }
        Effect::Draw
    }

    /// Stores the name.
    pub fn end_rename(&mut self) -> Effect {
        match self.rename.take() {
            Some(Rename { id, name, is_old: false }) => Effect::Perform(Action::RenameFan(id, name)),
            _ => Effect::Draw,
        }
    }

    /// Stores the name and goes on to that of the next fan.
    fn rename_next(&mut self, backwards: bool, scene: &Scene) -> Effect {
        let stored = self.end_rename();
        let Some(field) = scene.elements.iter().position(|element| element.key == pages::NEW_NAME) else { return stored };
        let is_name = |element: &&scene::Element| matches!(element.act, Act::Rename(..));
        let next = if backwards { scene.elements[..field].iter().rfind(is_name) } else { scene.elements[field..].iter().find(is_name) };
        if let Some(next) = next {
            self.act(&next.act.clone());
            self.reveal(scene);
        }
        stored
    }

    /// Scrolls until the focused element can be seen.
    fn reveal(&mut self, scene: &Scene) -> Effect {
        let Some(element) = self.focus.as_deref().and_then(|key| scene.find(key)) else { return Effect::Draw };
        let scrollers: &[_] = match element.clip {
            Some((Scroller::Column, _)) => &[(Scroller::Column, scene.column), (Scroller::Page, scene.page)],
            Some((Scroller::Page, _)) => &[(Scroller::Page, scene.page)],
            None => &[],
        };
        let mut area = element.area;
        for (scroller, visible) in scrollers {
            let above = (visible.top - area.top).max(0.0);
            let below = (area.bottom - visible.bottom).max(0.0);
            let from = *self.scroller(*scroller);
            self.scroll_to(*scroller, from + if above > 0.0 { -above } else { below }, scene);
            let moved = *self.scroller(*scroller) - from;
            area = Area { top: area.top - moved, bottom: area.bottom - moved, ..area };
        }
        Effect::Draw
    }

    fn act(&mut self, act: &Act) -> Effect {
        match act {
            Act::Perform(action) => {
                if self.list.take().is_some() {
                    self.focus = None;
                }
                return Effect::Perform(action.clone());
            }
            Act::Show(page) => {
                let page = if self.page == *page { Page::Device(self.device) } else { *page };
                if self.page != page {
                    self.show(page);
                }
            }
            Act::Open(list) => {
                self.list = if self.list == Some(*list) { None } else { Some(*list) };
            }
            Act::Gpu(id) => {
                self.gpu = Some(*id);
                self.list = None;
                self.focus = None;
            }
            Act::Rename(id, name) => {
                self.rename = Some(Rename { id: id.clone(), name: name.clone(), is_old: true });
                self.list = None;
                // The field takes the place of the name, which gets the focus back.
                self.focus = Some(format!("rename:{id}"));
            }
            Act::HiddenFans => self.shows_hidden_fans = !self.shows_hidden_fans,
            Act::Record => self.records = true,
            Act::Pin => return Effect::Pin,
            Act::Maximize => return Effect::Maximize,
            Act::None | Act::Slide | Act::Scroll(..) => {}
        }
        Effect::Draw
    }

    pub fn show(&mut self, page: Page) {
        self.page = page;
        if let Page::Device(device) = page {
            self.device = device;
        }
        self.list = None;
        self.records = false;
        self.rename = None;
        self.shows_hidden_fans = false;
        (self.page_scroll, self.column_scroll) = (0.0, 0.0);
    }

    /// For screen readers, which use elements without mouse and keyboard.
    pub fn use_element(&mut self, id: i32, scene: &Scene) -> Effect {
        let element = scene.elements.iter().find(|element| element.id() == id && element.enabled);
        element.map_or(Effect::None, |element| self.act(&element.act.clone()))
    }

    pub fn focus_element(&mut self, id: i32, scene: &Scene) -> Effect {
        let Some(element) = scene.elements.iter().find(|element| element.id() == id && element.can_focus()) else { return Effect::None };
        self.focus = Some(element.key.clone());
        self.shows_focus = true;
        self.reveal(scene)
    }
}

#[cfg(test)]
mod tests;
