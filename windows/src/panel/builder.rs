//! Puts marks and elements into a scene: texts, switches, groups of choices and so on, all in the look of the panel.

use super::State;
use super::scene::*;
use crate::Action;
use crate::canvas::Dash;
use crate::icons::{Icon, IconSet};
use crate::language::tr;

const DISABLED: f32 = 0.42;

/// One field of a group of choices.
pub struct Field {
    pub key: String,
    pub title: String,
    pub on: bool,
    pub enabled: bool,
    pub action: Action,
}

pub struct Builder<'a> {
    pub scene: Scene,
    pub measure: Measure<'a>,
    pub colors: &'static Palette,
    pub state: &'a State,
    /// The edges of the content.
    pub left: f32,
    pub right: f32,
    /// Everything added is this opaque.
    alpha: f32,
    clips: Vec<(Scroller, Area)>,
}

impl<'a> Builder<'a> {
    pub fn new(measure: Measure<'a>, colors: &'static Palette, state: &'a State, (left, right): (f32, f32)) -> Self {
        Self { scene: Scene::default(), measure, colors, state, left, right, alpha: 1.0, clips: Vec::new() }
    }

    /// Fades what `content` adds, unless it is enabled.
    pub fn enabled(&mut self, enabled: bool, content: impl FnOnce(&mut Self)) {
        let before = self.alpha;
        if !enabled {
            self.alpha *= DISABLED;
        }
        content(self);
        self.alpha = before;
    }

    /// A clip inside of another one is not cut here, because the outer one may still move the content. See `pages::move_up`.
    pub fn clipped(&mut self, scroller: Scroller, area: Area, content: impl FnOnce(&mut Self)) {
        self.scene.marks.push(Mark::Clip(area));
        self.clips.push((scroller, area));
        content(self);
        self.clips.pop();
        self.scene.marks.push(Mark::Unclip);
    }

    // MARK: Marks

    pub fn block(&mut self, area: Area, radius: f32, color: u32) {
        self.scene.marks.push(Mark::Block { area, radius, color, alpha: self.alpha });
    }

    pub fn frame(&mut self, area: Area, radius: f32, width: f32, color: u32) {
        self.scene.marks.push(Mark::Frame { area, radius, width, color, alpha: self.alpha });
    }

    pub fn shadow(&mut self, area: Area, radius: f32, alpha: f32) {
        self.scene.marks.push(Mark::Shadow { area, radius, offset: 8.0, blur: 20.0, alpha });
    }

    pub fn dot(&mut self, middle: (f32, f32), radius: f32, color: u32, ring: Option<(f32, u32)>) {
        self.scene.marks.push(Mark::Dot { middle, radius, color, ring, alpha: self.alpha });
    }

    pub fn halves(&mut self, middle: (f32, f32), radius: f32, colors: (u32, u32)) {
        self.scene.marks.push(Mark::Halves { middle, radius, colors, alpha: self.alpha });
    }

    pub fn curve(&mut self, points: Vec<(f32, f32)>, width: f32, dash: Dash, color: u32) {
        self.scene.marks.push(Mark::Curve { points, width, dash, color, alpha: self.alpha });
    }

    pub fn shape(&mut self, points: Vec<(f32, f32)>, color: u32, alpha: f32) {
        self.scene.marks.push(Mark::Shape { points, color, alpha: alpha * self.alpha });
    }

    pub fn picture(&mut self, picture: Picture, area: Area, alpha: f32) {
        self.scene.marks.push(Mark::Picture { picture, area, alpha: alpha * self.alpha });
    }

    /// `place` is the middle of the left edge.
    pub fn icon(&mut self, icon: Icon, size: f32, place: (f32, f32), color: u32) {
        self.icon_of(IconSet::Ssd, icon, size, place, color);
    }

    pub fn icon_of(&mut self, set: IconSet, icon: Icon, size: f32, place: (f32, f32), color: u32) {
        self.scene.marks.push(Mark::Icon { icon, set, size, place, color, alpha: self.alpha });
    }

    // MARK: Texts

    pub fn width(&self, text: &str, size: f32, bold: bool) -> f32 {
        (self.measure)(text, size, bold)
    }

    /// Returns its right edge.
    pub fn text(&mut self, text: &str, size: f32, bold: bool, place: (f32, f32), color: u32) -> f32 {
        self.halo_text(text, size, bold, place, color, None)
    }

    pub fn halo_text(&mut self, text: &str, size: f32, bold: bool, place: (f32, f32), color: u32, halo: Option<u32>) -> f32 {
        self.scene.marks.push(Mark::Text { text: text.into(), size, bold, place, color, alpha: self.alpha, halo });
        place.0 + self.width(text, size, bold)
    }

    /// Returns its left edge.
    pub fn text_to(&mut self, text: &str, size: f32, bold: bool, (right, baseline): (f32, f32), color: u32) -> f32 {
        let left = right - self.width(text, size, bold);
        self.text(text, size, bold, (left, baseline), color);
        left
    }

    pub fn centered(&mut self, text: &str, size: f32, bold: bool, area: Area, color: u32) {
        let left = area.middle().0 - self.width(text, size, bold) / 2.0;
        self.text(text, size, bold, (left, baseline(area.top, area.height(), size)), color);
    }

    /// The title of a column or group, 20 high.
    pub fn title(&mut self, german: &str, left: f32, top: f32) {
        let text = tr(german);
        self.text(text, NORMAL, true, (left, baseline(top, 20.0, NORMAL)), self.colors.text);
        self.info(&format!("title:{german}"), text, Area::new(left, top, self.width(text, NORMAL, true), 20.0));
    }

    // MARK: Elements

    pub fn element(&mut self, key: impl Into<String>, name: impl Into<String>, role: Role, area: Area, act: Act) -> &mut Element {
        let clip = self.clips.last().copied();
        let element = Element {
            key: key.into(),
            name: name.into(),
            role,
            area,
            frame: (area, 4.0),
            clip,
            act,
            on: false,
            enabled: true,
            group: None,
            hint: None,
            value: 0,
        };
        self.scene.elements.push(element);
        self.scene.elements.last_mut().expect("just added")
    }

    /// A text for screen readers.
    pub fn info(&mut self, key: &str, name: &str, area: Area) -> &mut Element {
        self.element(key, name, Role::Text, area, Act::None)
    }

    pub fn is_hovered(&self, key: &str) -> bool {
        self.state.hover.as_deref() == Some(key)
    }

    pub fn is_pressed(&self, key: &str) -> bool {
        self.state.pressed.as_deref() == Some(key)
    }

    /// The background of something that can be clicked.
    pub fn hover(&mut self, key: &str, area: Area) {
        if self.is_pressed(key) {
            self.block(area, 4.0, self.colors.pressed);
        } else if self.is_hovered(key) {
            self.block(area, 4.0, self.colors.hover);
        }
    }

    // MARK: Controls

    /// A name on the left, with something smaller behind it if there is room, and a switch on the right. 32 high.
    pub fn switch(&mut self, row: Area, key: &str, (name, detail): (&str, &str), on: bool, enabled: bool, action: Action) -> &mut Element {
        const WIDTH: f32 = 40.0;
        let line = baseline(row.top, row.height(), NORMAL);
        let space = row.width() - WIDTH - 8.0;
        let shown = fit(name, NORMAL, false, space, self.measure);
        let switch = Area::new(row.right - WIDTH, row.middle().1 - 10.0, WIDTH, 20.0);
        let colors = self.colors;
        let is_active = enabled && (self.is_hovered(key) || self.is_pressed(key));
        let right = self.text(&shown, NORMAL, false, (row.left, line), colors.text);
        if !detail.is_empty() && right + 6.0 + self.width(detail, SMALL, false) <= row.left + space {
            self.text(detail, SMALL, false, (right + 6.0, line), colors.dim);
        }
        self.enabled(enabled, |builder| {
            let middle = switch.middle().1;
            let grown = if is_active { 1.0 } else { 0.0 };
            if on {
                builder.block(switch, 10.0, colors.accent);
                builder.dot((switch.right - 10.0, middle), 6.0 + grown, colors.on_accent, None);
            } else {
                builder.frame(switch, 10.0, 1.0, colors.switch_border);
                builder.dot((switch.left + 10.0, middle), 6.0 + grown, colors.switch_dot, None);
            }
        });
        let element = self.element(key, name, Role::Switch, row, Act::Perform(action));
        (element.on, element.enabled, element.frame) = (on, enabled, (switch, 10.0));
        element.hint = (shown != name).then(|| name.into());
        element
    }

    /// Fields next to each other, or in several lines. `shares` are the widths of the columns, relative to each other.
    pub fn group(&mut self, area: Area, group: &'static str, fields: Vec<Field>, shares: &[f32], enabled: bool) {
        let colors = self.colors;
        let total: f32 = shares.iter().sum();
        let lines = fields.len().div_ceil(shares.len()) as f32;
        self.enabled(enabled, |builder| {
            builder.block(area, 5.0, colors.group);
            builder.frame(area, 5.0, 1.0, colors.group_border);
        });
        for (index, field) in fields.into_iter().enumerate() {
            let (line, column) = (index / shares.len(), index % shares.len());
            let left = area.left + area.width() * shares[..column].iter().sum::<f32>() / total;
            let height = area.height() / lines;
            let place = Area::new(left, area.top + height * line as f32, area.width() * shares[column] / total, height);
            let (on, usable) = (field.on && enabled, field.enabled && enabled);
            let is_active = usable && (self.is_hovered(&field.key) || self.is_pressed(&field.key));
            self.enabled(usable, |builder| {
                if on {
                    builder.block(place, 5.0, colors.group_chosen);
                    if !colors.dark {
                        builder.frame(place, 5.0, 1.0, colors.group_border);
                    }
                }
                let color = if on || is_active { colors.text } else { colors.dim };
                builder.centered(&field.title, SMALL, on, place, color);
            });
            let element = self.element(field.key, field.title, Role::Radio, place, Act::Perform(field.action));
            (element.on, element.enabled, element.group, element.frame) = (on, usable, Some(group), (place, 5.0));
        }
    }

    /// As wide as the bold texts, so that nothing moves with the choice.
    pub fn group_widths(&self, fields: &[Field]) -> Vec<f32> {
        fields.iter().map(|field| (self.width(&field.title, SMALL, true) + 20.0).ceil().max(40.0)).collect()
    }

    /// A name on the left and a small group on the right, in a line 32 high.
    pub fn group_row(&mut self, row: Area, name: &str, group: &'static str, fields: Vec<Field>) {
        self.text(tr(name), NORMAL, false, (row.left, baseline(row.top, 32.0, NORMAL)), self.colors.text);
        let widths = self.group_widths(&fields);
        let width = widths.iter().sum();
        self.group(Area::new(row.right - width, row.top + 3.0, width, 26.0), group, fields, &widths, true);
    }

    /// A text with an arrow that opens a list.
    pub fn choice(&mut self, key: &str, name: &str, text: &str, icon: Option<Icon>, area: Area, list: List, color: u32) {
        let is_open = self.state.list == Some(list);
        if is_open {
            self.block(area, 4.0, self.colors.active);
        } else {
            self.hover(key, area);
        }
        let middle = area.middle().1;
        let mut left = area.left + 8.0;
        if let Some(icon) = icon {
            self.icon(icon, 16.0, (left, middle), self.colors.dim);
            left += 22.0;
        }
        let right = self.text(text, NORMAL, false, (left, baseline(area.top, area.height(), NORMAL)), color);
        self.icon(Icon::Chevron, 14.0, (right + 6.0, middle), self.colors.dim);
        let element = self.element(key, name, Role::Choice, area, Act::Open(list));
        element.on = is_open;
    }

    /// As wide as a choice with this text has to be.
    pub fn choice_width(&self, text: &str, icon: bool) -> f32 {
        // The arrow is a little closer to the edge, because its lines end before its border.
        self.width(text, NORMAL, false) + 8.0 + 6.0 + 14.0 - 3.0 + 8.0 + if icon { 22.0 } else { 0.0 }
    }

    /// A circle, a name and something smaller on the right. 32 high.
    pub fn radio(&mut self, row: Area, group: &'static str, field: Field, detail: &str) {
        let area = Area { left: row.left - 8.0, right: row.right + 8.0, ..row };
        self.hover(&field.key, area);
        let colors = self.colors;
        let middle = (row.left + 9.0, row.middle().1);
        if field.on {
            self.dot(middle, 9.0, colors.accent, None);
            self.dot(middle, 4.0, colors.on_accent, None);
        } else {
            self.frame(Area::new(row.left, middle.1 - 9.0, 18.0, 18.0), 9.0, 1.0, colors.switch_border);
        }
        let line = baseline(row.top, row.height(), NORMAL);
        self.text(&field.title, NORMAL, false, (row.left + 28.0, line), colors.text);
        self.text_to(detail, SMALL, false, (row.right, line), colors.dim);
        let name = if detail.is_empty() { field.title } else { format!("{} ({detail})", field.title) };
        let element = self.element(field.key, name, Role::Radio, area, Act::Perform(field.action));
        (element.on, element.group) = (field.on, Some(group));
    }

    /// 32 high, with its right edge at `right`.
    pub fn button(&mut self, key: &str, text: &str, (right, middle): (f32, f32), enabled: bool, act: Act) -> Area {
        let width = self.width(text, NORMAL, false) + 24.0;
        let area = Area::new(right - width, middle - 16.0, width, 32.0);
        let colors = self.colors;
        let color = if self.is_pressed(key) {
            colors.pressed
        } else if enabled && self.is_hovered(key) {
            if colors.dark { colors.active } else { colors.hover }
        } else {
            colors.button
        };
        self.enabled(enabled, |builder| {
            builder.block(area, 4.0, color);
            builder.frame(area, 4.0, 1.0, colors.group_border);
            builder.centered(text, NORMAL, false, area, colors.text);
        });
        self.element(key, text, Role::Button, area, act).enabled = enabled;
        area
    }
}
