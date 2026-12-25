//! Draws the display as tiles: one per device, with an icon, its values and their recent course behind them.

use crate::draw::{Artist, HEIGHT, INK_MARGIN, Image, MINIMUM_SCALE, Readings, Style, rect};
use crate::icons::{Icon, Segment};
use crate::look::{Colors, Layout, Look, Section, VideoMemoryUnit, Weight};
use crate::measure::{Formatter, Power, Rate, RateHistory, TemperatureUnit, percent};
use std::mem::ManuallyDrop;
use windows::Win32::Graphics::Direct2D::Common::*;
use windows::Win32::Graphics::Direct2D::*;
use windows::Win32::Graphics::DirectWrite::DWRITE_LINE_METRICS;
use windows::core::{Interface, Result};
use windows_numerics::{Matrix3x2, Vector2};

// All sizes are in units of 1/96 inch.
const MARGIN: f32 = 4.0;
const PADDING: f32 = 7.0;
/// For tiles without a background.
const PLAIN_PADDING: f32 = 4.0;
const TILE_GAP: f32 = 4.0;
const ICON_GAP: f32 = 5.0;
const CELL_GAP: f32 = 4.0;
const RADIUS: f32 = 5.0;
// Relative to the size of the text.
const LARGE_ICON: f32 = 1.45;
const SMALL_ICON: f32 = 1.15;
const ARROW: f32 = 0.85;
const UNIT: f32 = 0.8;
/// Below this peak (1 MB/s) the curve of the disks stops scaling up.
const MINIMUM_DISK_SCALE: f64 = 1_000_000.0;
/// From these temperatures on, in degrees Celsius, the number changes its color.
const WARM: f64 = 80.0;
const HOT: f64 = 90.0;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Device {
    Network,
    Disk,
    Cpu,
    Gpu,
    Memory,
    Board,
    Power,
}

impl Device {
    /// None for tiles without a background.
    fn color(self, colors: Colors, dark: bool) -> Option<u32> {
        let pick = |on_light, on_dark| if dark { on_dark } else { on_light };
        let own = match self {
            Self::Network => pick(0x007D8A, 0x3FD9E0),
            Self::Disk => pick(0xB85300, 0xFFA94D),
            Self::Cpu => pick(0x0067C0, 0x4CC2FF),
            Self::Gpu => pick(0x0F7B0F, 0x5FD97A),
            Self::Memory => pick(0x8A2BC2, 0xC896FF),
            Self::Board | Self::Power => return None,
        };
        let (primary, secondary) = colors.pair(dark);
        Some(match (colors, self) {
            (Colors::Automatic, _) => own,
            (_, Self::Disk | Self::Gpu) => secondary,
            _ => primary,
        })
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
enum Heat {
    Normal,
    Warm,
    Hot,
}

impl Heat {
    fn color(self, dark: bool) -> u32 {
        match (self, dark) {
            (Self::Normal, dark) => text_color(dark),
            (Self::Warm, true) => 0xFFB43D,
            (Self::Warm, false) => 0xB45300,
            (Self::Hot, true) => 0xFF6B60,
            (Self::Hot, false) => 0xC42B1C,
        }
    }
}

fn text_color(dark: bool) -> u32 {
    if dark { 0xFFFFFF } else { 0x1A1A1A }
}

/// The longest texts that can appear, so that the width never changes.
struct Samples {
    numbers: &'static [&'static str],
    units: &'static [&'static str],
}

const RATE: Samples = Samples { numbers: &["99,9", "999"], units: &["kbit/s", "Mbit/s", "Gbit/s"] };
const DISK_RATE: Samples = Samples { numbers: &["99,9", "999"], units: &["kB/s", "MB/s", "GB/s"] };
const PERCENT: Samples = Samples { numbers: &["100"], units: &["%"] };
const GIGABYTES: Samples = Samples { numbers: &["99,9", "999"], units: &["GB"] };
const WATTS: Samples = Samples { numbers: &["99,9"], units: &["W"] };
/// Not every font has digits of equal width. Up to 199 °C or 299 °F, no temperature is wider than all of these.
const CELSIUS: Samples = Samples { numbers: &["100", "111", "122", "133", "144", "155", "166", "177", "188", "199"], units: &["°"] };
const FAHRENHEIT: Samples = Samples { numbers: &["200", "211", "222", "233", "244", "255", "266", "277", "288", "299"], units: &["°"] };

struct Value {
    /// An arrow in front of it.
    arrow: Option<Icon>,
    number: String,
    unit: String,
    samples: &'static Samples,
    heat: Heat,
}

impl Value {
    /// Splits a text such as "34 kbit/s".
    fn new(text: String, samples: &'static Samples) -> Self {
        let (number, unit) = text.rsplit_once(' ').unwrap_or((&text, ""));
        Self { arrow: None, number: number.into(), unit: unit.into(), samples, heat: Heat::Normal }
    }

    /// Units are smaller than the number, except for the tiny degree sign.
    fn unit_size(&self, size: f32) -> f32 {
        if self.unit == "°" { size } else { size * UNIT }
    }
}

struct Tile {
    device: Device,
    icon: Option<Icon>,
    /// From top to bottom. If there is an icon above, there is just one.
    rows: Vec<Vec<Value>>,
    icon_is_above: bool,
    /// From 0 to 1, oldest first.
    curve: Vec<f64>,
}

fn tiles(readings: &Readings, look: &Look, formatter: &Formatter) -> Vec<Tile> {
    let shows = |section| look.shows(section) && readings.has(section);
    let mut tiles = Vec::new();
    let curve = |history: &RateHistory, minimum: f64| {
        let peak = history.rates.iter().map(Rate::total).fold(minimum, f64::max);
        history.rates.iter().map(|rate| rate.total() / peak).collect::<Vec<_>>()
    };

    // Without any section there would be nothing left to click, for example after the only one shown went away with its service.
    if shows(Section::Network) || !Section::ALL.iter().any(|section| shows(section.0)) {
        let row = |arrow, value: fn(&Rate) -> f64| {
            let text = formatter.rate(value(&readings.history.last()), readings.history.recent_peak(value));
            vec![Value { arrow: Some(arrow), ..Value::new(text, &RATE) }]
        };
        let rows = match look.layout {
            Layout::Separate => vec![row(Icon::Up, |rate| rate.upload), row(Icon::Down, |rate| rate.download)],
            Layout::Combined => vec![row(Icon::Both, Rate::total)],
        };
        let curve = curve(&readings.history, MINIMUM_SCALE);
        tiles.push(Tile { device: Device::Network, icon: None, rows, icon_is_above: false, curve });
    }

    if shows(Section::Disk) {
        // What is read comes out of the disk, what is written goes into it.
        let row = |arrow, value: fn(&Rate) -> f64| {
            let text = formatter.disk_rate(value(&readings.disk.last()), readings.disk.recent_peak(value));
            vec![Value { arrow: Some(arrow), ..Value::new(text, &DISK_RATE) }]
        };
        let rows = vec![row(Icon::Up, |rate| rate.download), row(Icon::Down, |rate| rate.upload)];
        let curve = curve(&readings.disk, MINIMUM_DISK_SCALE);
        tiles.push(Tile { device: Device::Disk, icon: Some(Icon::Disk), rows, icon_is_above: false, curve });
    }

    let share = |section, share: Option<f64>| shows(section).then(|| Value::new(share.map_or("– %".into(), percent), &PERCENT));
    let degrees = |section, celsius: Option<f64>| {
        let samples = if look.temperature == TemperatureUnit::Celsius { &CELSIUS } else { &FAHRENHEIT };
        let heat = match celsius {
            Some(celsius) if celsius.round() >= HOT => Heat::Hot,
            Some(celsius) if celsius.round() >= WARM => Heat::Warm,
            _ => Heat::Normal,
        };
        let text = celsius.map_or("– °".into(), |celsius| formatter.temperature(celsius, look.temperature));
        // The menu says whether it is Celsius or Fahrenheit.
        shows(section).then(|| Value { unit: "°".into(), heat, ..Value::new(text, samples) })
    };
    let sensors = readings.sensors.as_ref();
    let gpu = readings.gpus.first();
    // One value per row.
    let stack = |values: [Option<Value>; 2]| values.into_iter().flatten().map(|value| vec![value]).collect::<Vec<_>>();

    let rows = stack([share(Section::Cpu, readings.cpu), degrees(Section::CpuTemperature, sensors.and_then(|sensors| sensors.cpu))]);
    if !rows.is_empty() {
        let curve = if shows(Section::Cpu) { readings.loads.cpu.values() } else { Vec::new() };
        tiles.push(Tile { device: Device::Cpu, icon: Some(Icon::Cpu), rows, icon_is_above: false, curve });
    }

    let load = share(Section::Gpu, gpu.and_then(|gpu| gpu.load));
    let temperature = degrees(Section::GpuTemperature, gpu.and_then(|gpu| gpu.temperature));
    let video_memory = gpu.and_then(|gpu| gpu.memory);
    let video_memory = match look.video_memory {
        VideoMemoryUnit::Percent => share(Section::VideoMemory, video_memory.map(|memory| memory.share())),
        VideoMemoryUnit::Gigabytes => shows(Section::VideoMemory)
            .then(|| Value::new(video_memory.map_or("– GB".into(), |memory| formatter.gigabytes(memory.used)), &GIGABYTES)),
    };
    let rows = match video_memory {
        Some(video_memory) => {
            let first: Vec<_> = [load, temperature].into_iter().flatten().collect();
            [first, vec![video_memory]].into_iter().filter(|row| !row.is_empty()).collect()
        }
        None => stack([load, temperature]),
    };
    if !rows.is_empty() {
        let curve = if shows(Section::Gpu) {
            readings.loads.gpu.values()
        } else if shows(Section::VideoMemory) {
            readings.loads.video_memory.values()
        } else {
            Vec::new()
        };
        tiles.push(Tile { device: Device::Gpu, icon: Some(Icon::Gpu), rows, icon_is_above: false, curve });
    }

    let mut above = |device, icon, value: Option<Value>, curve| {
        if let Some(value) = value {
            tiles.push(Tile { device, icon: Some(icon), rows: vec![vec![value]], icon_is_above: true, curve });
        }
    };
    let memory = share(Section::Memory, readings.memory.map(|memory| memory.share()));
    above(Device::Memory, Icon::Memory, memory, readings.loads.memory.values());
    let board = degrees(Section::BoardTemperature, sensors.and_then(|sensors| sensors.board));
    above(Device::Board, Icon::Board, board, Vec::new());
    if let Some(power) = readings.power {
        let (icon, watts) = match power {
            Power::OnBattery(watts) => (Icon::Bolt, watts),
            Power::PluggedIn(watts) => (Icon::Plug, watts),
        };
        let text = watts.map_or("– W".into(), |watts| formatter.watts(watts));
        above(Device::Power, icon, shows(Section::Power).then(|| Value::new(text, &WATTS)), Vec::new());
    }
    tiles
}

/// The widths of a value: arrow with its gap, number and unit.
struct Widths {
    arrow: f32,
    number: f32,
    unit: f32,
}

impl Widths {
    fn total(&self) -> f32 {
        self.arrow + self.number + self.unit
    }
}

impl Artist {
    pub fn tiles(&self, readings: &Readings, look: &Look, formatter: &Formatter, scale: f32, dark: bool, solid: bool) -> Result<Image> {
        let (small, large) = look.size.units();
        let weight = self.weight(look.font, look.weight);
        let style = Style { font: look.font, weight, symbol: small };
        let mut x = MARGIN;
        let mut placed = Vec::new();
        for tile in tiles(readings, look, formatter) {
            let size = self.fit(&tile, style, if tile.rows.len() == 1 && !tile.icon_is_above { large } else { small })?;
            let width = self.tile_width(&tile, style, small, size)?;
            placed.push((tile, x, width, size));
            x += width + TILE_GAP;
        }
        let width = x - TILE_GAP + MARGIN;
        self.image(width, HEIGHT, scale, || {
            if solid {
                self.background(width, HEIGHT, dark)?;
            }
            for (tile, x, width, size) in &placed {
                self.tile(tile, look.colors, style, small, *size, (*x, *width), dark)?;
            }
            Ok(())
        })
    }

    /// A few fonts are too tall for two lines in the largest size. They get as large as fits.
    fn fit(&self, tile: &Tile, style: Style, size: f32) -> Result<f32> {
        let rows = if tile.icon_is_above { 2 } else { tile.rows.len() };
        let (top, bottom) = self.ink("0", style, size)?;
        let space = HEIGHT / rows as f32 - 2.0 * INK_MARGIN;
        Ok(size * (space / (bottom - top)).min(1.0))
    }

    fn unit_style(style: Style) -> Style {
        Style { weight: if style.weight.value() > Weight::Standard.value() { Weight::Standard } else { style.weight }, ..style }
    }

    fn widths(&self, value: &Value, style: Style, size: f32) -> Result<Widths> {
        let widest = |text: &str, samples: &[&str], style, size| -> Result<f32> {
            samples.iter().copied().chain([text]).try_fold(0f32, |widest, text| Ok(widest.max(self.text_layout(text, style, size)?.1)))
        };
        Ok(Widths {
            arrow: if value.arrow.is_some() { size * ARROW + CELL_GAP } else { 0.0 },
            number: widest(&value.number, value.samples.numbers, style, size)?,
            // A thin gap in front of the unit.
            unit: widest(&value.unit, value.samples.units, Self::unit_style(style), value.unit_size(size))? + size * 0.12,
        })
    }

    fn row_width(&self, row: &[Value], style: Style, size: f32) -> Result<f32> {
        let gaps = CELL_GAP * (row.len() - 1) as f32;
        row.iter().try_fold(gaps, |width, value| Ok(width + self.widths(value, style, size)?.total()))
    }

    fn tile_width(&self, tile: &Tile, style: Style, small: f32, size: f32) -> Result<f32> {
        let rows = tile.rows.iter().try_fold(0f32, |width, row| self.row_width(row, style, size).map(|row| width.max(row)))?;
        let content = match tile.icon {
            Some(_) if tile.icon_is_above => rows.max(small * SMALL_ICON),
            Some(_) => small * LARGE_ICON + ICON_GAP + rows,
            None => rows,
        };
        Ok((content + 2.0 * Self::padding(tile)).ceil())
    }

    fn padding(tile: &Tile) -> f32 {
        if matches!(tile.device, Device::Board | Device::Power) { PLAIN_PADDING } else { PADDING }
    }

    #[allow(clippy::too_many_arguments)]
    fn tile(&self, tile: &Tile, colors: Colors, style: Style, small: f32, size: f32, (x, width): (f32, f32), dark: bool) -> Result<()> {
        if let Some(color) = tile.device.color(colors, dark) {
            self.tile_background(&tile.curve, color, x, width)?;
        }
        let ink = text_color(dark);
        let mut left = x + Self::padding(tile);
        let line_height = (size + 4.0).min(HEIGHT / 2.0);
        if tile.icon_is_above {
            let icon = small * SMALL_ICON;
            let middle = HEIGHT / 2.0 - line_height / 2.0;
            if let Some(symbol) = tile.icon {
                self.icon(symbol, icon, x + (width - icon) / 2.0, middle, ink, 1.0)?;
            }
            for row in &tile.rows {
                let left = x + (width - self.row_width(row, style, size)?) / 2.0;
                self.row(row, style, size, left, middle + line_height, (HEIGHT / 2.0, HEIGHT), dark)?;
            }
            return Ok(());
        }
        if let Some(symbol) = tile.icon {
            let icon = small * LARGE_ICON;
            self.icon(symbol, icon, left, HEIGHT / 2.0, ink, 1.0)?;
            left += icon + ICON_GAP;
        }
        let count = tile.rows.len() as f32;
        for (index, row) in tile.rows.iter().enumerate() {
            let middle = HEIGHT / 2.0 + line_height * (index as f32 - (count - 1.0) / 2.0);
            let height = HEIGHT / count;
            self.row(row, style, size, left, middle, (height * index as f32, height * (index as f32 + 1.0)), dark)?;
        }
        Ok(())
    }

    #[allow(clippy::too_many_arguments)]
    fn row(&self, row: &[Value], style: Style, size: f32, left: f32, middle: f32, (top, bottom): (f32, f32), dark: bool) -> Result<()> {
        let mut x = left;
        for value in row {
            let widths = self.widths(value, style, size)?;
            let color = value.heat.color(dark);
            if let Some(arrow) = value.arrow {
                self.icon(arrow, size * ARROW, x, middle, color, 0.85)?;
            }
            x += widths.arrow + widths.number;
            let (number, width, height) = self.text_layout(&value.number, style, size)?;
            let (highest, lowest) = self.ink("0", style, size)?;
            // At the largest size the text moves until it fits. All values move alike.
            let y = (middle - height / 2.0).min(bottom - INK_MARGIN - lowest).max(top + INK_MARGIN - highest);
            let (unit, _, _) = self.text_layout(&value.unit, Self::unit_style(style), value.unit_size(size))?;
            let baseline = |layout: &_| -> Result<f32> {
                let layout: &windows::Win32::Graphics::DirectWrite::IDWriteTextLayout = layout;
                let mut line = [DWRITE_LINE_METRICS::default()];
                let mut count = 0;
                // SAFETY: There is room for the only line.
                unsafe { layout.GetLineMetrics(Some(&mut line), &mut count) }?;
                Ok(line[0].baseline)
            };
            let unit_y = y + baseline(&number)? - baseline(&unit)?;
            // SAFETY: Drawing calls between BeginDraw and EndDraw.
            unsafe {
                let options = D2D1_DRAW_TEXT_OPTIONS_NONE;
                self.target.DrawTextLayout(Vector2 { x: x - width, y }, &number, &self.brush(color, 1.0)?, options);
                let origin = Vector2 { x: x + size * 0.12, y: unit_y };
                self.target.DrawTextLayout(origin, &unit, &self.brush(color, 0.85)?, options);
            }
            x += widths.unit + CELL_GAP;
        }
        Ok(())
    }

    /// The newest value is at the right edge.
    fn tile_background(&self, values: &[f64], color: u32, x: f32, width: f32) -> Result<()> {
        let area = rect(x, 0.0, x + width, HEIGHT);
        let rounded = D2D1_ROUNDED_RECT { rect: area, radiusX: RADIUS, radiusY: RADIUS };
        // SAFETY: Drawing calls between BeginDraw and EndDraw.
        unsafe { self.target.FillRoundedRectangle(&rounded, &self.brush(color, 0.1)?) };
        if values.len() < 2 {
            return Ok(());
        }
        let step = width / (RateHistory::CAPACITY - 1) as f32;
        let start = x + width - (values.len() - 1) as f32 * step;
        let points: Vec<_> = values
            .iter()
            .enumerate()
            .map(|(index, value)| (start + index as f32 * step, HEIGHT - 1.5 - value.clamp(0.0, 1.0) as f32 * (HEIGHT - 5.0)))
            .collect();
        let mut line = vec![Segment::Move(points[0])];
        for pair in points.windows(2) {
            let middle = (pair[0].0 + pair[1].0) / 2.0;
            line.push(Segment::Curve((middle, pair[0].1), (middle, pair[1].1), pair[1]));
        }
        let mut fill = line.clone();
        fill.extend([Segment::Line((x + width, HEIGHT)), Segment::Line((start, HEIGHT)), Segment::Close]);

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
            let result = self.outline(&fill, true).and_then(|geometry| {
                self.target.FillGeometry(&geometry, &self.brush(color, 0.26)?, None);
                self.target.DrawGeometry(&self.outline(&line, false)?, &self.brush(color, 0.45)?, 1.3, None);
                Ok(())
            });
            self.target.PopLayer();
            result
        }
    }

    fn icon(&self, icon: Icon, size: f32, left: f32, middle: f32, color: u32, alpha: f32) -> Result<()> {
        let round = D2D1_STROKE_STYLE_PROPERTIES {
            startCap: D2D1_CAP_STYLE_ROUND,
            endCap: D2D1_CAP_STYLE_ROUND,
            lineJoin: D2D1_LINE_JOIN_ROUND,
            miterLimit: 1.0,
            ..Default::default()
        };
        let scale = size / Icon::SIZE;
        let place = |(x, y): (f32, f32)| (left + x * scale, middle - size / 2.0 + y * scale);
        let segments: Vec<_> = icon
            .segments()
            .into_iter()
            .map(|segment| match segment {
                Segment::Move(point) => Segment::Move(place(point)),
                Segment::Line(point) => Segment::Line(place(point)),
                Segment::Curve(first, second, end) => Segment::Curve(place(first), place(second), place(end)),
                Segment::Close => Segment::Close,
            })
            .collect();
        // SAFETY: Drawing call between BeginDraw and EndDraw.
        unsafe {
            let round = self.factory.CreateStrokeStyle(&round, None)?;
            let geometry = self.outline(&segments, false)?;
            self.target.DrawGeometry(&geometry, &self.brush(color, alpha)?, icon.stroke() * scale, &round);
        }
        Ok(())
    }

    fn outline(&self, segments: &[Segment], filled: bool) -> Result<ID2D1PathGeometry> {
        let point = |(x, y)| Vector2 { x, y };
        let begin = if filled { D2D1_FIGURE_BEGIN_FILLED } else { D2D1_FIGURE_BEGIN_HOLLOW };
        // SAFETY: Plain calls with valid arguments. Every outline starts with a move.
        unsafe {
            let path = self.factory.CreatePathGeometry()?;
            let sink = path.Open()?;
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

#[cfg(test)]
mod tests {
    use super::*;
    use crate::draw::tests::{look, readings};
    use crate::gpu::Gpu;
    use crate::sensors::Sensors;

    /// Device, numbers with their units, and whether there is a curve.
    fn shown(readings: &Readings, look: &Look) -> Vec<(Device, Vec<Vec<String>>, bool)> {
        let row = |row: &Vec<Value>| row.iter().map(|value| format!("{}{}", value.number, value.unit)).collect();
        let tiles = tiles(readings, look, &Formatter { decimal: ",".into() });
        tiles.iter().map(|tile| (tile.device, tile.rows.iter().map(row).collect(), !tile.curve.is_empty())).collect()
    }

    fn rows(rows: &[&[&str]]) -> Vec<Vec<String>> {
        rows.iter().map(|row| row.iter().map(|text| text.to_string()).collect()).collect()
    }

    #[test]
    fn every_device_has_one_tile() {
        let all = look(Section::ALL.iter().map(|section| section.0).collect());
        let shown = shown(&readings(Some(Power::OnBattery(Some(8.4)))), &all);
        use Device::{Board, Cpu, Disk, Gpu, Memory, Network};
        assert_eq!(shown.iter().map(|tile| tile.0).collect::<Vec<_>>(), [Network, Disk, Cpu, Gpu, Memory, Board, Device::Power]);
        assert_eq!(shown[2], (Cpu, rows(&[&["12%"], &["62°"]]), true));
        assert_eq!(shown[3], (Gpu, rows(&[&["34%", "48°"], &["3,0GB"]]), true));
        assert_eq!(shown[4], (Memory, rows(&[&["63%"]]), true));
        assert_eq!(shown[5], (Board, rows(&[&["34°"]]), false));
        assert_eq!(shown[6], (Device::Power, rows(&[&["8,4W"]]), false));
    }

    #[test]
    fn a_tile_shows_only_what_is_switched_on_and_measured() {
        let mut readings = readings(None);
        assert_eq!(shown(&readings, &look(vec![Section::CpuTemperature])), [(Device::Cpu, rows(&[&["62°"]]), false)]);
        let gpu = look(vec![Section::Gpu, Section::GpuTemperature]);
        assert_eq!(shown(&readings, &gpu), [(Device::Gpu, rows(&[&["34%"], &["48°"]]), true)]);
        assert_eq!(shown(&readings, &look(vec![Section::VideoMemory])), [(Device::Gpu, rows(&[&["3,0GB"]]), true)]);
        readings.gpus = vec![Gpu::default()];
        assert_eq!(shown(&readings, &gpu), [(Device::Gpu, rows(&[&["–%"], &["–°"]]), true)]);
        readings.sensors = None;
        // Never an empty display.
        assert_eq!(shown(&readings, &look(vec![Section::CpuTemperature]))[0].0, Device::Network);
    }

    #[test]
    fn high_temperatures_stand_out_in_both_units() {
        for temperature in [TemperatureUnit::Celsius, TemperatureUnit::Fahrenheit] {
            for (celsius, heat) in [(79.4, Heat::Normal), (79.5, Heat::Warm), (89.4, Heat::Warm), (89.5, Heat::Hot)] {
                let mut readings = readings(None);
                readings.sensors = Some(Sensors { cpu: Some(celsius), ..Default::default() });
                let look = Look { temperature, ..look(vec![Section::CpuTemperature]) };
                let tiles = tiles(&readings, &look, &Formatter { decimal: ",".into() });
                assert_eq!(tiles[0].rows[0][0].heat, heat, "{celsius}");
            }
        }
    }

    #[test]
    fn curves_stay_flat_while_idle_and_never_leave_the_tile() {
        let formatter = Formatter { decimal: ",".into() };
        let curve = |readings: &Readings| tiles(readings, &look(vec![Section::Network]), &formatter).remove(0).curve;
        let busy = curve(&readings(None));
        assert_eq!(busy.iter().copied().fold(0.0, f64::max), 1.0);
        let mut idle = readings(None);
        idle.history = RateHistory::new(1.0);
        idle.history.push(Rate { download: 125.0, upload: 0.0 });
        assert_eq!(curve(&idle), [0.01]);
    }
}
