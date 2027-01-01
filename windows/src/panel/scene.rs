//! What the panel consists of: marks to paint and elements to use. It is all plain data, so that tests need no window.
//! All sizes are in units of 1/96 inch, from the upper left corner of the window.

use super::Page;
use crate::Action;
use crate::canvas::Dash;
use crate::designs::Heat;
use crate::gpu::Id;
use crate::icons::{Icon, IconSet};
use crate::look::Design;

/// Text sizes.
pub const LARGE: f32 = 20.0;
pub const NORMAL: f32 = 14.0;
pub const SMALL: f32 = 12.0;
/// Between a text and the "…" that replaces its end, there is no space.
const ELLIPSIS: &str = "…";

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Area {
    pub left: f32,
    pub top: f32,
    pub right: f32,
    pub bottom: f32,
}

impl Area {
    pub fn new(left: f32, top: f32, width: f32, height: f32) -> Self {
        Self { left, top, right: left + width, bottom: top + height }
    }

    pub fn width(&self) -> f32 {
        self.right - self.left
    }

    pub fn height(&self) -> f32 {
        self.bottom - self.top
    }

    pub fn middle(&self) -> (f32, f32) {
        ((self.left + self.right) / 2.0, (self.top + self.bottom) / 2.0)
    }

    pub fn grown(&self, by: f32) -> Self {
        Self { left: self.left - by, top: self.top - by, right: self.right + by, bottom: self.bottom + by }
    }

    pub fn contains(&self, (x, y): (f32, f32)) -> bool {
        (self.left..self.right).contains(&x) && (self.top..self.bottom).contains(&y)
    }

    /// The part in both areas. Without one, its size is not positive.
    pub fn cut(&self, other: &Self) -> Self {
        Self {
            left: self.left.max(other.left),
            top: self.top.max(other.top),
            right: self.right.min(other.right),
            bottom: self.bottom.min(other.bottom),
        }
    }

    pub fn is_empty(&self) -> bool {
        self.width() <= 0.0 || self.height() <= 0.0
    }
}

/// As 0xRRGGBB.
#[derive(Debug)]
pub struct Palette {
    pub dark: bool,
    pub panel: u32,
    /// Behind the chart and the chosen tab.
    pub well: u32,
    pub border: u32,
    pub text: u32,
    pub dim: u32,
    pub divider: u32,
    pub grid: u32,
    pub axis: u32,
    pub hover: u32,
    pub pressed: u32,
    /// Behind the open page's button and an open choice.
    pub active: u32,
    pub group: u32,
    pub group_border: u32,
    pub group_chosen: u32,
    pub button: u32,
    pub accent: u32,
    pub on_accent: u32,
    pub switch_border: u32,
    pub switch_dot: u32,
    pub list: u32,
    pub list_border: u32,
    pub list_hover: u32,
    pub tip_border: u32,
    pub lifted: u32,
    pub miniature: u32,
    pub track: u32,
    pub thumb_border: u32,
    pub warm: u32,
}

pub const DARK: Palette = Palette {
    dark: true,
    panel: 0x2B2B2B,
    well: 0x1F2123,
    border: 0x454545,
    text: 0xFFFFFF,
    dim: 0xB8B8B8,
    divider: 0x3E3E3E,
    grid: 0x303234,
    axis: 0x595B5C,
    hover: 0x3A3A3A,
    pressed: 0x333333,
    active: 0x444444,
    group: 0x383838,
    group_border: 0x494949,
    group_chosen: 0x565656,
    button: 0x3C3C3C,
    accent: 0x4CC2FF,
    on_accent: 0x001A26,
    switch_border: 0x9A9A9A,
    switch_dot: 0xCFCFCF,
    list: 0x303030,
    list_border: 0x555555,
    list_hover: 0x454545,
    tip_border: 0x5A5A5A,
    lifted: 0x383838,
    miniature: 0x1C1E20,
    track: 0x8F8F8F,
    thumb_border: 0x454545,
    warm: 0xFFB43D,
};

pub const LIGHT: Palette = Palette {
    dark: false,
    panel: 0xF7F7F8,
    well: 0xFFFFFF,
    border: 0xD3D3D6,
    text: 0x1A1A1A,
    dim: 0x5D5D63,
    divider: 0xE3E3E4,
    grid: 0xEDEDED,
    axis: 0xB2B2B2,
    hover: 0xEBEBEC,
    pressed: 0xE3E3E4,
    active: 0xE1E1E2,
    group: 0xE6E6E7,
    group_border: 0xD4D4D5,
    group_chosen: 0xFFFFFF,
    button: 0xFFFFFF,
    accent: 0x0067C0,
    on_accent: 0xFFFFFF,
    switch_border: 0x76767C,
    switch_dot: 0x5D5D63,
    list: 0xFFFFFF,
    list_border: 0xC8C8CC,
    list_hover: 0xF2F2F2,
    tip_border: 0xC8C8CC,
    lifted: 0xFFFFFF,
    miniature: 0xEEF1F4,
    track: 0x8A8A90,
    thumb_border: 0xFFFFFF,
    // Darker than in the taskbar, for enough contrast on white.
    warm: 0xA34A00,
};

impl Palette {
    pub fn heat(&self, heat: Heat) -> u32 {
        match heat {
            Heat::Normal => self.text,
            Heat::Warm => self.warm,
            Heat::Hot => Heat::Hot.color(self.dark),
        }
    }
}

/// Something to paint.
#[derive(Clone, Debug)]
pub enum Mark {
    /// Without a radius, the edges move to whole pixels.
    Block {
        area: Area,
        radius: f32,
        color: u32,
        alpha: f32,
    },
    /// A line along the inside of the edges.
    Frame {
        area: Area,
        radius: f32,
        width: f32,
        color: u32,
        alpha: f32,
    },
    Shadow {
        area: Area,
        radius: f32,
        offset: f32,
        blur: f32,
        alpha: f32,
    },
    /// `place` is where the baseline starts. A halo keeps it readable on top of curves.
    Text {
        text: String,
        size: f32,
        bold: bool,
        place: (f32, f32),
        color: u32,
        alpha: f32,
        halo: Option<u32>,
    },
    /// `place` is the middle of the left edge.
    Icon {
        icon: Icon,
        set: IconSet,
        size: f32,
        place: (f32, f32),
        color: u32,
        alpha: f32,
    },
    /// The ring lies outside of the dot.
    Dot {
        middle: (f32, f32),
        radius: f32,
        color: u32,
        ring: Option<(f32, u32)>,
        alpha: f32,
    },
    /// A dot in two colors, cut from the lower left to the upper right.
    Halves {
        middle: (f32, f32),
        radius: f32,
        colors: (u32, u32),
        alpha: f32,
    },
    Curve {
        points: Vec<(f32, f32)>,
        width: f32,
        dash: Dash,
        color: u32,
        alpha: f32,
    },
    Shape {
        points: Vec<(f32, f32)>,
        color: u32,
        alpha: f32,
    },
    Picture {
        picture: Picture,
        area: Area,
        alpha: f32,
    },
    Clip(Area),
    Unclip,
}

/// Drawn by the same code as the display.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Picture {
    Design(Design),
    Overlay,
}

/// What an element is for screen readers.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Role {
    Button,
    /// Opens a list.
    Choice,
    Tab,
    Switch,
    Radio,
    Item,
    /// From 0 to the number.
    Slider(u32),
    Text,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum List {
    Unit,
    Range,
    Refresh,
    Gpu,
}

/// Parts whose content can be higher than they are.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Scroller {
    Page,
    Column,
}

/// What a click does.
#[derive(Clone, Debug)]
pub enum Act {
    None,
    Perform(Action),
    /// A device tab or a page. A second click on the button of a page leads back to the device.
    Show(Page),
    Open(List),
    Gpu(Id),
    /// Starts to change the name of a fan, which has this one.
    Rename(String, String),
    /// Opens or closes the list of hidden fans.
    HiddenFans,
    /// Waits for new keys for the overlay.
    Record,
    /// Keeps the panel open, or lets it close again with a click elsewhere.
    Pin,
    /// Fills the screen, or goes back to the size before.
    Maximize,
    Slide,
    /// The bar of a scroller, with the number of units it moves per unit of the mouse.
    Scroll(Scroller, f32),
}

#[derive(Clone, Debug)]
pub struct Element {
    /// Stays the same as long as the element means the same.
    pub key: String,
    pub name: String,
    pub role: Role,
    /// Where it can be clicked.
    pub area: Area,
    /// What the focus frame surrounds, and its corners.
    pub frame: (Area, f32),
    /// The visible part of the scroller it is in.
    pub clip: Option<(Scroller, Area)>,
    pub act: Act,
    /// Switched on or chosen.
    pub on: bool,
    pub enabled: bool,
    /// The arrow keys move inside of a group, the tab key from group to group.
    pub group: Option<&'static str>,
    pub hint: Option<String>,
    pub value: u32,
}

impl Element {
    /// The part that can be seen.
    pub fn visible(&self) -> Area {
        self.clip.map_or(self.area, |(_, clip)| self.area.cut(&clip))
    }

    pub fn can_focus(&self) -> bool {
        self.enabled && !matches!(self.act, Act::None | Act::Scroll(..))
    }

    /// Changes with the key only. For Windows, which wants numbers.
    pub fn id(&self) -> i32 {
        id(&self.key)
    }
}

pub fn id(key: &str) -> i32 {
    key.bytes().fold(0x811C_9DC5u32, |hash, byte| (hash ^ u32::from(byte)).wrapping_mul(0x0100_0193)) as i32 & i32::MAX
}

#[derive(Default)]
pub struct Scene {
    pub width: f32,
    pub marks: Vec<Mark>,
    /// In reading order. Later ones lie on top.
    pub elements: Vec<Element>,
    /// How far the scrollers can move.
    pub page_overflow: f32,
    pub column_overflow: f32,
    /// Where the scrollers are. The page may hide a part of the column.
    pub page: Area,
    pub column: Area,
    /// Where the curves are, if there are any.
    pub plot: Option<Area>,
    /// The area of the open list. Everything outside closes it.
    pub list: Option<Area>,
}

impl Scene {
    pub fn find(&self, key: &str) -> Option<&Element> {
        self.elements.iter().rev().find(|element| element.key == key)
    }

    /// What the mouse would click, or show a hint for.
    pub fn at(&self, point: (f32, f32)) -> Option<&Element> {
        // An open list covers everything below it, also where it has no entry.
        let in_list = self.list.is_some_and(|list| list.contains(point));
        let is_hit = |element: &&Element| {
            element.visible().contains(point)
                && (element.hint.is_some() || !matches!(element.act, Act::None))
                && (!in_list || element.role == Role::Item)
        };
        self.elements.iter().rev().find(is_hit)
    }

    /// The groups and single elements that the tab key visits. While a list is open, there is only the list.
    fn stops(&self) -> Vec<&Element> {
        let mut stops: Vec<&Element> = Vec::new();
        for element in self.elements.iter().filter(|element| element.can_focus() && (self.list.is_none() || element.role == Role::Item)) {
            match stops.iter_mut().find(|other| element.group.is_some() && other.group == element.group) {
                Some(stop) if element.on && !stop.on => *stop = element,
                Some(_) => {}
                None => stops.push(element),
            }
        }
        stops
    }

    pub fn next_stop(&self, focus: Option<&str>, backwards: bool) -> Option<String> {
        let stops = self.stops();
        let focused = focus.and_then(|key| self.find(key));
        let is_current = |stop: &&Element| {
            focused.is_some_and(|focused| stop.key == focused.key || focused.group.is_some() && stop.group == focused.group)
        };
        let count = stops.len();
        let next = match (stops.iter().position(|stop| is_current(stop)), backwards) {
            (Some(index), false) => (index + 1) % count,
            (Some(index), true) => (index + count - 1) % count,
            (None, false) => 0,
            (None, true) => count.checked_sub(1)?,
        };
        stops.get(next).map(|stop| stop.key.clone())
    }

    /// The closest member of the same group in this direction. Left and right also lead to the next line.
    pub fn neighbor(&self, focus: &str, (dx, dy): (f32, f32)) -> Option<String> {
        let focused = self.find(focus)?;
        let group = focused.group?;
        let from = focused.area.middle();
        let others: Vec<_> = self.elements.iter().filter(|other| other.group == Some(group) && other.can_focus()).collect();
        let distance = |other: &Element| {
            let to = other.area.middle();
            let (x, y) = (to.0 - from.0, to.1 - from.1);
            let (along, across) = (x * dx + y * dy, (x * dy + y * dx).abs());
            (along > 1.0).then_some(along + 4.0 * across)
        };
        let closest = others.iter().filter_map(|other| Some((distance(other)?, other))).min_by(|a, b| a.0.total_cmp(&b.0));
        let line = |other: &&Element| (other.area.middle().1 - from.1).abs() < 1.0;
        let in_line = closest.filter(|(_, other)| dx == 0.0 || line(other)).map(|(_, other)| other.key.clone());
        in_line.or_else(|| {
            let index = others.iter().position(|other| other.key == focus)?;
            let next = if dx > 0.0 { index + 1 } else { index.checked_sub(1).filter(|_| dx < 0.0)? };
            others.get(next).map(|other| other.key.clone())
        })
    }
}

/// How wide a text is, with its size and whether it is bold.
pub type Measure<'a> = &'a dyn Fn(&str, f32, bool) -> f32;

/// Where the baseline of a text lies whose line starts at `top`. Fits Segoe UI.
pub fn baseline(top: f32, height: f32, size: f32) -> f32 {
    top + height / 2.0 + 0.414 * size
}

/// Shortens a text with "…" until it fits.
pub fn fit(text: &str, size: f32, bold: bool, width: f32, measure: Measure) -> String {
    if measure(text, size, bold) <= width {
        return text.into();
    }
    let ends: Vec<_> = text.char_indices().map(|(index, _)| index).collect();
    let shortened = |end: usize| format!("{}{ELLIPSIS}", text[..end].trim_end());
    let count = ends.partition_point(|end| measure(&shortened(*end), size, bold) <= width);
    shortened(ends[count.saturating_sub(1)])
}

#[cfg(test)]
mod tests {
    use super::*;

    fn element(key: &str, group: Option<&'static str>, left: f32, top: f32) -> Element {
        let area = Area::new(left, top, 10.0, 10.0);
        Element {
            key: key.into(),
            name: key.into(),
            role: Role::Button,
            area,
            frame: (area, 4.0),
            clip: None,
            act: Act::Slide,
            on: false,
            enabled: true,
            group,
            hint: None,
            value: 0,
        }
    }

    #[test]
    fn texts_are_shortened_until_they_fit() {
        let measure = |text: &str, _, _| text.chars().count() as f32;
        assert_eq!(fit("Ethernet", 14.0, false, 8.0, &measure), "Ethernet");
        assert_eq!(fit("Ethernet", 14.0, false, 7.0, &measure), "Ethern…");
        assert_eq!(fit("Größe ändern", 14.0, false, 7.0, &measure), "Größe…", "no space before the dots");
        assert_eq!(fit("Ethernet", 14.0, false, 0.0, &measure), "…");
    }

    #[test]
    fn the_tab_key_visits_each_group_once_at_its_chosen_member() {
        let mut elements = vec![element("a", None, 0.0, 0.0)];
        elements.extend(["b", "c", "d"].iter().enumerate().map(|(index, key)| element(key, Some("group"), 20.0 * index as f32, 20.0)));
        elements.push(element("e", None, 0.0, 40.0));
        elements[2].on = true;
        elements.insert(1, Element { enabled: false, ..element("off", None, 50.0, 0.0) });
        let scene = Scene { elements, ..Default::default() };
        let mut keys = Vec::new();
        let mut focus = None;
        for _ in 0..4 {
            focus = scene.next_stop(focus.as_deref(), false);
            keys.push(focus.clone().unwrap());
        }
        assert_eq!(keys, ["a", "c", "e", "a"]);
        assert_eq!(scene.next_stop(Some("d"), true).unwrap(), "a", "from another member of the group");
        assert_eq!(scene.next_stop(None, true).unwrap(), "e");
        assert_eq!(Scene::default().next_stop(None, true), None);
    }

    #[test]
    fn arrow_keys_move_inside_a_group() {
        let places = [("a", 0.0, 0.0), ("b", 20.0, 0.0), ("c", 0.0, 20.0), ("d", 20.0, 20.0)];
        let mut elements: Vec<_> = places.iter().map(|(key, left, top)| element(key, Some("grid"), *left, *top)).collect();
        elements.push(element("other", None, 40.0, 0.0));
        let scene = Scene { elements, ..Default::default() };
        let go = |from, direction| scene.neighbor(from, direction);
        assert_eq!(go("a", (1.0, 0.0)).as_deref(), Some("b"));
        assert_eq!(go("a", (0.0, 1.0)).as_deref(), Some("c"));
        assert_eq!(go("b", (1.0, 0.0)).as_deref(), Some("c"), "on to the next line");
        assert_eq!(go("d", (0.0, -1.0)).as_deref(), Some("b"));
        assert_eq!(go("a", (0.0, -1.0)), None);
        assert_eq!(go("d", (1.0, 0.0)), None);
        assert_eq!(go("other", (-1.0, 0.0)), None);
    }

    #[test]
    fn the_topmost_visible_element_gets_the_click() {
        let mut above = element("above", None, 5.0, 0.0);
        above.clip = Some((Scroller::Column, Area::new(0.0, 0.0, 8.0, 10.0)));
        let label = Element { act: Act::None, ..element("label", None, 0.0, 0.0) };
        let scene = Scene { elements: vec![element("below", None, 0.0, 0.0), above, label], ..Default::default() };
        let at = |x| scene.at((x, 5.0)).map(|element| element.key.as_str());
        assert_eq!([2.0, 6.0, 9.0, 12.0].map(at), [Some("below"), Some("above"), Some("below"), None]);
    }
}
