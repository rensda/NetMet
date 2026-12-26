//! Measures and draws the designs with icons. What they consist of is in designs.rs.

use crate::designs::{Arrangement, Element, Group, Heat, Inside, SMALL_ICON, Value, groups, text_color};
use crate::draw::{Artist, HEIGHT, INK_MARGIN, Image, Readings, Style, rect};
use crate::icons::{Icon, Ink, Segment, segments};
use crate::look::{Design, Look, Weight};
use crate::measure::{Formatter, RateHistory};
use crate::segments::Slot;
use std::mem::ManuallyDrop;
use windows::Win32::Graphics::Direct2D::Common::*;
use windows::Win32::Graphics::Direct2D::*;
use windows::Win32::Graphics::DirectWrite::{DWRITE_LINE_METRICS, IDWriteTextLayout};
use windows::core::{Interface, Result};
use windows_numerics::{Matrix3x2, Vector2};

// Relative to the size of the text.
const ARROW: f32 = 0.85;
const UNIT: f32 = 0.8;
const UNIT_GAP: f32 = 0.12;
const RING: f32 = 2.45;
// In units of 1/96 inch.
const ARROW_GAP: f32 = 4.0;
const SEGMENTS: usize = 8;
const SEGMENT_WIDTH: f32 = 6.0;
const SEGMENT_HEIGHT: f32 = 3.0;
const SEGMENT_PITCH: f32 = 4.0;
const BAR_HEIGHT: f32 = 3.0;
const BAR_GAP: f32 = 3.0;
const CAPSULE_RADIUS: f32 = 8.0;
const GLASS_BAR_INSET: f32 = 6.0;

/// The widths of a value: arrow with its gap, number and unit.
struct Widths {
    arrow: f32,
    number: f32,
    unit: f32,
}

/// Everything that stays the same while one display is drawn.
struct Canvas<'a> {
    artist: &'a Artist,
    readings: &'a Readings,
    look: &'a Look,
    arrangement: Arrangement,
    style: Style,
    /// The size of text in two lines. Icons go by it as well.
    small: f32,
    dark: bool,
    /// Top and bottom of the space for the content.
    area: (f32, f32),
}

/// Where a part goes: its left edge and width, its middle, and the top and bottom of its line.
#[derive(Clone, Copy)]
struct Place {
    left: f32,
    width: f32,
    middle: f32,
    line: (f32, f32),
}

impl Artist {
    pub fn design(&self, readings: &Readings, look: &Look, formatter: &Formatter, scale: f32, dark: bool, solid: bool) -> Result<Image> {
        self.groups(groups(readings, look, formatter, dark), readings, look, scale, dark, solid)
    }

    /// A small example of a design: without units, and only as wide as its numbers.
    pub fn miniature(&self, readings: &Readings, look: &Look, formatter: &Formatter, scale: f32, dark: bool) -> Result<Image> {
        if look.design == Design::Text {
            return self.display(readings, look, formatter, scale, dark, false);
        }
        let mut groups = groups(readings, look, formatter, dark);
        groups.iter_mut().for_each(|group| group.content.shorten());
        self.groups(groups, readings, look, scale, dark, false)
    }

    fn groups(&self, groups: Vec<Group>, readings: &Readings, look: &Look, scale: f32, dark: bool, solid: bool) -> Result<Image> {
        let (small, large) = look.size.units();
        let style = Style { font: look.font, weight: self.weight(look.font, look.weight), symbol: small };
        let arrangement = Arrangement::new(look.design);
        let area = (arrangement.above, HEIGHT - arrangement.below);
        let canvas = Canvas { artist: self, readings, look, arrangement, style, small, dark, area };

        let mut x = arrangement.margin;
        let mut placed = Vec::new();
        for group in groups {
            let size = canvas.fit(group.lines, if group.lines == 1 { large } else { small })?;
            let width = (canvas.width(&group.content, size)? + 2.0 * group.padding).ceil();
            placed.push((group, x, width, size));
            x += width + arrangement.gap;
        }
        let width = x - arrangement.gap + arrangement.margin;
        let mut image = self.image(width, HEIGHT, scale, || {
            if solid {
                self.background(width, HEIGHT, dark)?;
            }
            if arrangement.capsule {
                canvas.capsule(width)?;
            }
            for (index, (group, x, width, size)) in placed.iter().enumerate() {
                if let Some(inset) = arrangement.divider.filter(|_| index > 0) {
                    let line = rect(x - 0.5, inset, x + 0.5, HEIGHT - inset);
                    // SAFETY: Drawing call between BeginDraw and EndDraw.
                    unsafe { self.target.FillRectangle(&line, &self.brush(text_color(dark), 0.16)?) };
                }
                canvas.group(group, *x, *width, *size)?;
            }
            Ok(())
        })?;
        image.slots = placed.iter().map(|(group, x, width, _)| Slot::new(&group.segments, *x, *width, scale)).collect();
        Ok(image)
    }
}

impl Canvas<'_> {
    // MARK: Sizes

    /// A few fonts are too tall for two lines in the largest size. They get as large as fits.
    fn fit(&self, lines: usize, size: f32) -> Result<f32> {
        let (top, bottom) = self.artist.ink("0", self.style, size)?;
        let space = (self.area.1 - self.area.0) / lines as f32 - 2.0 * INK_MARGIN;
        Ok(size * (space / (bottom - top)).min(1.0))
    }

    fn icon_size(&self, size: f32) -> f32 {
        let line = (self.area.1 - self.area.0) / 2.0 - 2.0 * INK_MARGIN;
        if size <= SMALL_ICON { (self.small * size).min(line) } else { self.small * size }
    }

    fn ring_size(&self) -> f32 {
        (self.small * RING).min(self.area.1 - self.area.0 - 2.0)
    }

    /// Units are smaller than the number, except for the tiny degree sign.
    fn unit_size(value: &Value, size: f32) -> f32 {
        if value.unit == "°" { size } else { size * UNIT }
    }

    fn unit_style(&self) -> Style {
        let weight = if self.style.weight.value() > Weight::Standard.value() { Weight::Standard } else { self.style.weight };
        Style { weight, ..self.style }
    }

    fn widths(&self, value: &Value, size: f32) -> Result<Widths> {
        let widest = |text: &str, samples: &[&str], style, size| -> Result<f32> {
            let mut texts = samples.iter().copied().chain([text]);
            texts.try_fold(0f32, |widest, text| Ok(widest.max(self.artist.text_layout(text, style, size)?.1)))
        };
        Ok(Widths {
            arrow: if value.arrow.is_some() { size * ARROW + ARROW_GAP } else { 0.0 },
            number: widest(&value.number, value.samples.numbers, self.style, size)?,
            unit: widest(&value.unit, value.samples.units, self.unit_style(), Self::unit_size(value, size))? + size * UNIT_GAP,
        })
    }

    fn width(&self, element: &Element, size: f32) -> Result<f32> {
        Ok(match element {
            Element::Icon(_, icon, _) => self.icon_size(*icon),
            Element::Value(value) => {
                let widths = self.widths(value, size)?;
                widths.arrow + widths.number + widths.unit
            }
            Element::Graph { width, .. } => self.small * width.unwrap_or(0.0),
            Element::Ring { .. } => self.ring_size(),
            Element::Meter(_) => SEGMENT_WIDTH,
            Element::Row(parts, gap) => {
                let gaps = gap * parts.len().saturating_sub(1) as f32;
                parts.iter().try_fold(gaps, |width, part| Ok::<_, windows::core::Error>(width + self.width(part, size)?))?
            }
            Element::Column(lines, _) => {
                lines.iter().try_fold(0f32, |width, line| Ok::<_, windows::core::Error>(width.max(self.width(line, size)?)))?
            }
        })
    }

    // MARK: Drawing

    fn group(&self, group: &Group, x: f32, width: f32, size: f32) -> Result<()> {
        if let Some(color) = group.tint {
            self.tint(&group.curve, color, x, width)?;
        }
        let inner = (x + group.padding, width - 2.0 * group.padding);
        self.bars(group, (x, width))?;
        let place = Place { left: inner.0, width: inner.1, middle: (self.area.0 + self.area.1) / 2.0, line: self.area };
        self.element(&group.content, place, size)
    }

    fn element(&self, element: &Element, place: Place, size: f32) -> Result<()> {
        match element {
            Element::Icon(icon, relative, color) => self.icon(*icon, self.icon_size(*relative), place.left, place.middle, *color, 1.0),
            Element::Value(value) => self.value(value, place, size),
            Element::Graph { height, colors, .. } => {
                let half = self.icon_size(*height) / 2.0;
                let area = rect(place.left, place.middle - half, place.left + place.width, place.middle + half);
                self.artist.graph(self.readings, self.look, area, *colors)
            }
            Element::Ring { share, color, line, inside } => self.ring((*share, *color), self.small * line, inside, place),
            Element::Meter(share) => self.meter(*share, place),
            Element::Row(parts, gap) => {
                let mut left = place.left;
                for part in parts {
                    let width = self.width(part, size)?;
                    self.element(part, Place { left, width, ..place }, size)?;
                    left += width + gap;
                }
                Ok(())
            }
            Element::Column(lines, centered) => {
                let (top, bottom) = self.area;
                let count = lines.len() as f32;
                let height = (bottom - top) / count;
                let pitch = (size + 4.0).min(height);
                for (index, line) in lines.iter().enumerate() {
                    let index = index as f32;
                    // What has no width of its own fills the column.
                    let width = Some(self.width(line, size)?).filter(|width| *width > 0.0).unwrap_or(place.width);
                    let left = if *centered { place.left + (place.width - width) / 2.0 } else { place.left };
                    let middle = (top + bottom) / 2.0 + pitch * (index - (count - 1.0) / 2.0);
                    let line_area = (top + height * index, top + height * (index + 1.0));
                    self.element(line, Place { left, width, middle, line: line_area }, size)?;
                }
                Ok(())
            }
        }
    }

    fn value(&self, value: &Value, place: Place, size: f32) -> Result<()> {
        let widths = self.widths(value, size)?;
        let color = value.heat.color(self.dark);
        if let Some(arrow) = value.arrow {
            self.icon(arrow, size * ARROW, place.left, place.middle, color, 0.85)?;
        }
        let x = place.left + widths.arrow + widths.number;
        let (number, width, height) = self.artist.text_layout(&value.number, self.style, size)?;
        let (highest, lowest) = self.artist.ink("0", self.style, size)?;
        // At the largest size the text moves until it fits. All values move alike.
        let (top, bottom) = place.line;
        let y = (place.middle - height / 2.0).min(bottom - INK_MARGIN - lowest).max(top + INK_MARGIN - highest);
        let (unit, _, _) = self.artist.text_layout(&value.unit, self.unit_style(), Self::unit_size(value, size))?;
        let baseline = |layout: &IDWriteTextLayout| -> Result<f32> {
            let mut line = [DWRITE_LINE_METRICS::default()];
            let mut count = 0;
            // SAFETY: There is room for the only line.
            unsafe { layout.GetLineMetrics(Some(&mut line), &mut count) }?;
            Ok(line[0].baseline)
        };
        let unit_origin = Vector2 { x: x + size * UNIT_GAP, y: y + baseline(&number)? - baseline(&unit)? };
        // SAFETY: Drawing calls between BeginDraw and EndDraw.
        unsafe {
            let (target, options) = (&self.artist.target, D2D1_DRAW_TEXT_OPTIONS_NONE);
            target.DrawTextLayout(Vector2 { x: x - width, y }, &number, &self.artist.brush(color, 1.0)?, options);
            target.DrawTextLayout(unit_origin, &unit, &self.artist.brush(color, 0.85)?, options);
        }
        Ok(())
    }

    fn icon(&self, icon: Icon, size: f32, left: f32, middle: f32, color: u32, alpha: f32) -> Result<()> {
        self.artist.icon(icon.layers(self.look.icon_set), size, (left, middle), color, alpha)
    }

    /// Starts at the top and runs clockwise.
    fn ring(&self, (share, color): (f64, u32), line: f32, inside: &Inside, place: Place) -> Result<()> {
        let size = self.ring_size();
        let radius = (size - line) / 2.0;
        let (x, y) = (place.left + size / 2.0, place.middle);
        let circle = D2D1_ELLIPSE { point: Vector2 { x, y }, radiusX: radius, radiusY: radius };
        // SAFETY: Drawing call between BeginDraw and EndDraw.
        unsafe { self.artist.target.DrawEllipse(&circle, &self.artist.brush(text_color(self.dark), 0.2)?, line, None) };
        if share > 0.0 {
            self.artist.stroke(&arc((x, y), radius, share.min(1.0) as f32), color, 1.0, line)?;
        }
        match inside {
            Inside::Icon(icon, color) => {
                let icon_size = size * 0.5;
                self.icon(*icon, icon_size, x - icon_size / 2.0, y, *color, 1.0)
            }
            Inside::Number(text, relative) => {
                let wanted = self.small * relative;
                let width = self.artist.text_layout(text, self.style, wanted)?.1;
                // Wide digits get smaller until they fit.
                let (layout, width, height) =
                    self.artist.text_layout(text, self.style, wanted * ((size - 2.0 * line) * 0.86 / width).min(1.0))?;
                let origin = Vector2 { x: x - width / 2.0, y: y - height / 2.0 };
                let brush = self.artist.brush(text_color(self.dark), 1.0)?;
                // SAFETY: Drawing call between BeginDraw and EndDraw.
                unsafe { self.artist.target.DrawTextLayout(origin, &layout, &brush, D2D1_DRAW_TEXT_OPTIONS_NONE) };
                Ok(())
            }
        }
    }

    fn meter(&self, share: f64, place: Place) -> Result<()> {
        let lit = lit_segments(share);
        let bottom = place.middle + (SEGMENTS as f32 * SEGMENT_PITCH - (SEGMENT_PITCH - SEGMENT_HEIGHT)) / 2.0;
        for index in 0..SEGMENTS {
            let color = match index {
                0..5 => {
                    if self.dark {
                        0x4CD98A
                    } else {
                        0x12834A
                    }
                }
                5..7 => Heat::Warm.color(self.dark),
                _ => Heat::Hot.color(self.dark),
            };
            let (color, alpha) = if index < lit { (color, 1.0) } else { (text_color(self.dark), 0.17) };
            let bottom = bottom - index as f32 * SEGMENT_PITCH;
            self.artist.block(rect(place.left, bottom - SEGMENT_HEIGHT, place.left + SEGMENT_WIDTH, bottom), 0.8, color, alpha)?;
        }
        Ok(())
    }

    fn bars(&self, group: &Group, (x, width): (f32, f32)) -> Result<()> {
        if self.look.design == Design::Glass {
            // Along the bottom of the capsule, clear of its corners.
            return group.bars.iter().try_for_each(|(share, color)| {
                let (left, length) = (x + GLASS_BAR_INSET, width - 2.0 * GLASS_BAR_INSET);
                self.artist.block(rect(left, HEIGHT - 3.5, left + length * *share as f32, HEIGHT - 1.0), 0.0, *color, 1.0)
            });
        }
        let count = group.bars.len() as f32;
        let length = (width - BAR_GAP * (count - 1.0)) / count;
        for (index, (share, color)) in group.bars.iter().enumerate() {
            let left = x + index as f32 * (length + BAR_GAP);
            let bar = |length| rect(left, HEIGHT - 1.0 - BAR_HEIGHT, left + length, HEIGHT - 1.0);
            self.artist.block(bar(length), BAR_HEIGHT / 2.0, text_color(self.dark), 0.2)?;
            self.artist.block(bar((length * *share as f32).max(BAR_HEIGHT)), BAR_HEIGHT / 2.0, *color, 1.0)?;
        }
        Ok(())
    }

    fn capsule(&self, width: f32) -> Result<()> {
        let area = rect(0.5, 1.0, width - 0.5, HEIGHT - 1.0);
        let rounded = D2D1_ROUNDED_RECT { rect: area, radiusX: CAPSULE_RADIUS, radiusY: CAPSULE_RADIUS };
        let (base, light) = if self.dark { (0.055, 0.007) } else { (0.6, 0.11) };
        self.artist.block(area, CAPSULE_RADIUS, 0xFFFFFF, base)?;
        // Lighter towards the top, in steps too small to see.
        self.artist.clipped(area, CAPSULE_RADIUS, || {
            const STEPS: usize = 8;
            (1..=STEPS).try_for_each(|step| {
                let bottom = area.top + (area.bottom - area.top) * step as f32 / (STEPS + 1) as f32;
                self.artist.block(rect(area.left, area.top, area.right, bottom), 0.0, 0xFFFFFF, light)
            })
        })?;
        let border = if self.dark { self.artist.brush(0xFFFFFF, 0.12)? } else { self.artist.brush(0x000000, 0.1)? };
        // SAFETY: Drawing call between BeginDraw and EndDraw.
        unsafe { self.artist.target.DrawRoundedRectangle(&rounded, &border, 1.0, None) };
        Ok(())
    }

    /// The background of a group. The newest value of the curve is at the right edge.
    fn tint(&self, values: &[f64], color: u32, x: f32, width: f32) -> Result<()> {
        let (alpha, radius) = self.arrangement.tint;
        let area = rect(x, 0.0, x + width, HEIGHT);
        self.artist.block(area, radius, color, alpha)?;
        if values.len() < 2 {
            return Ok(());
        }
        let step = width / (RateHistory::CAPACITY - 1) as f32;
        let start = x + width - (values.len() - 1) as f32 * step;
        let height = |value: &f64| HEIGHT - 1.5 - value.clamp(0.0, 1.0) as f32 * (HEIGHT - 5.0);
        let points: Vec<_> = values.iter().enumerate().map(|(index, value)| (start + index as f32 * step, height(value))).collect();
        let mut line = vec![Segment::Move(points[0])];
        for pair in points.windows(2) {
            let middle = (pair[0].0 + pair[1].0) / 2.0;
            line.push(Segment::Curve((middle, pair[0].1), (middle, pair[1].1), pair[1]));
        }
        let mut fill = line.clone();
        fill.extend([Segment::Line((x + width, HEIGHT)), Segment::Line((start, HEIGHT)), Segment::Close]);
        self.artist.clipped(area, radius, || {
            self.artist.fill(&fill, color, 0.26)?;
            self.artist.stroke(&line, color, 0.45, 1.3)
        })
    }
}

// MARK: Shapes

/// The lengths of a line and the gap behind it.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Dash {
    None,
    Lines(f32, f32),
    /// With round ends.
    Dots(f32, f32),
}

impl Artist {
    /// `place` is the middle of the left edge.
    pub fn icon(&self, layers: &[(Ink, &str)], size: f32, place: (f32, f32), color: u32, alpha: f32) -> Result<()> {
        let scale = size / Icon::SIZE;
        let place = |(x, y): (f32, f32)| (place.0 + x * scale, place.1 - size / 2.0 + y * scale);
        for (ink, path) in layers {
            let segments: Vec<_> = segments(path)
                .into_iter()
                .map(|segment| match segment {
                    Segment::Move(point) => Segment::Move(place(point)),
                    Segment::Line(point) => Segment::Line(place(point)),
                    Segment::Curve(first, second, end) => Segment::Curve(place(first), place(second), place(end)),
                    Segment::Close => Segment::Close,
                })
                .collect();
            match ink {
                Ink::Line(width) => self.stroke(&segments, color, alpha, *width * scale)?,
                Ink::Fill => self.fill(&segments, color, alpha)?,
                Ink::Shade => self.fill(&segments, color, alpha * Ink::SHADE)?,
            }
        }
        Ok(())
    }

    pub fn clipped(&self, area: D2D_RECT_F, radius: f32, draw: impl FnOnce() -> Result<()>) -> Result<()> {
        let rounded = D2D1_ROUNDED_RECT { rect: area, radiusX: radius, radiusY: radius };
        // SAFETY: Drawing calls between BeginDraw and EndDraw. The mask is released after the layer has taken it.
        unsafe {
            let mask: ID2D1Geometry = self.factory.CreateRoundedRectangleGeometry(&rounded)?.cast()?;
            let mut layer = D2D1_LAYER_PARAMETERS {
                contentBounds: area,
                geometricMask: ManuallyDrop::new(Some(mask)),
                maskAntialiasMode: D2D1_ANTIALIAS_MODE_PER_PRIMITIVE,
                maskTransform: Matrix3x2::identity(),
                opacity: 1.0,
                ..Default::default()
            };
            self.target.PushLayer(&layer, None);
            ManuallyDrop::drop(&mut layer.geometricMask);
            let result = draw();
            self.target.PopLayer();
            result
        }
    }

    pub fn block(&self, area: D2D_RECT_F, radius: f32, color: u32, alpha: f32) -> Result<()> {
        let rounded = D2D1_ROUNDED_RECT { rect: area, radiusX: radius, radiusY: radius };
        // SAFETY: Drawing call between BeginDraw and EndDraw.
        unsafe { self.target.FillRoundedRectangle(&rounded, &self.brush(color, alpha)?) };
        Ok(())
    }

    pub fn fill(&self, segments: &[Segment], color: u32, alpha: f32) -> Result<()> {
        let outline = self.outline(segments, true)?;
        // SAFETY: Drawing call between BeginDraw and EndDraw.
        unsafe { self.target.FillGeometry(&outline, &self.brush(color, alpha)?, None) };
        Ok(())
    }

    /// With round ends.
    pub fn stroke(&self, segments: &[Segment], color: u32, alpha: f32, width: f32) -> Result<()> {
        self.stroke_dashed(segments, color, alpha, width, &Dash::None)
    }

    pub fn stroke_dashed(&self, segments: &[Segment], color: u32, alpha: f32, width: f32, dash: &Dash) -> Result<()> {
        let (cap, lengths) = match dash {
            Dash::None => (D2D1_CAP_STYLE_ROUND, None),
            Dash::Lines(line, gap) => (D2D1_CAP_STYLE_FLAT, Some([line / width, gap / width])),
            Dash::Dots(line, gap) => (D2D1_CAP_STYLE_ROUND, Some([line / width, gap / width])),
        };
        let style = D2D1_STROKE_STYLE_PROPERTIES {
            startCap: cap,
            endCap: cap,
            dashCap: cap,
            lineJoin: D2D1_LINE_JOIN_ROUND,
            miterLimit: 1.0,
            dashStyle: if lengths.is_some() { D2D1_DASH_STYLE_CUSTOM } else { D2D1_DASH_STYLE_SOLID },
            ..Default::default()
        };
        let outline = self.outline(segments, false)?;
        // SAFETY: Drawing call between BeginDraw and EndDraw.
        unsafe {
            let style = self.factory.CreateStrokeStyle(&style, lengths.as_ref().map(|lengths| &lengths[..]))?;
            self.target.DrawGeometry(&outline, &self.brush(color, alpha)?, width, &style);
        }
        Ok(())
    }

    /// Where parts of a filled outline overlap, they cut holes.
    fn outline(&self, segments: &[Segment], filled: bool) -> Result<ID2D1PathGeometry> {
        let point = |(x, y)| Vector2 { x, y };
        let begin = if filled { D2D1_FIGURE_BEGIN_FILLED } else { D2D1_FIGURE_BEGIN_HOLLOW };
        // SAFETY: Plain calls with valid arguments. Every outline starts with a move.
        unsafe {
            let path = self.factory.CreatePathGeometry()?;
            let sink = path.Open()?;
            sink.SetFillMode(D2D1_FILL_MODE_ALTERNATE);
            let mut is_open = false;
            for segment in segments {
                match *segment {
                    Segment::Move(start) => {
                        if is_open {
                            sink.EndFigure(D2D1_FIGURE_END_OPEN);
                        }
                        sink.BeginFigure(point(start), begin);
                        is_open = true;
                    }
                    Segment::Line(end) => sink.AddLine(point(end)),
                    Segment::Curve(first, second, end) => {
                        sink.AddBezier(&D2D1_BEZIER_SEGMENT { point1: point(first), point2: point(second), point3: point(end) })
                    }
                    Segment::Close => {
                        sink.EndFigure(D2D1_FIGURE_END_CLOSED);
                        is_open = false;
                    }
                }
            }
            if is_open {
                sink.EndFigure(D2D1_FIGURE_END_OPEN);
            }
            sink.Close()?;
            Ok(path)
        }
    }
}

/// How many segments of a meter light up. Any load at all lights the first one.
fn lit_segments(share: f64) -> usize {
    let lit = (share * SEGMENTS as f64).round() as usize;
    if share > 0.0 { lit.clamp(1, SEGMENTS) } else { 0 }
}

/// A part of a circle, clockwise from the top, made of curves of at most a quarter.
fn arc((x, y): (f32, f32), radius: f32, share: f32) -> Vec<Segment> {
    let count = (share * 4.0).ceil().max(1.0);
    let step = share * std::f32::consts::TAU / count;
    let pull = 4.0 / 3.0 * (step / 4.0).tan();
    let at = |angle: f32, pull: f32| {
        let (sin, cos) = angle.sin_cos();
        (x + radius * (sin + pull * cos), y - radius * (cos - pull * sin))
    };
    let mut segments = vec![Segment::Move(at(0.0, 0.0))];
    segments.extend((0..count as usize).map(|index| {
        let (start, end) = (index as f32 * step, (index + 1) as f32 * step);
        Segment::Curve(at(start, pull), at(end, -pull), at(end, 0.0))
    }));
    segments
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_meter_shows_even_little_load() {
        let lit = [0.0, 0.01, 0.1, 0.5, 0.76, 0.93, 0.95, 1.0, 1.2].map(lit_segments);
        assert_eq!(lit, [0, 1, 1, 4, 6, 7, 8, 8, 8]);
    }

    #[test]
    fn an_arc_runs_clockwise_from_the_top() {
        let end = |share| match arc((10.0, 10.0), 5.0, share).last() {
            Some(Segment::Curve(_, _, end)) => (end.0.round(), end.1.round()),
            _ => panic!("no curve"),
        };
        assert_eq!([0.25, 0.5, 0.75, 1.0].map(end), [(15.0, 10.0), (10.0, 15.0), (5.0, 10.0), (10.0, 5.0)]);
        assert_eq!(arc((0.0, 0.0), 1.0, 0.3).len(), 3);
    }
}
