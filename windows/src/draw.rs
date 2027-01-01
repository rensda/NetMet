//! Draws the display as text: an optional graph and columns of one or two lines. The designs with icons are in canvas.rs.

use crate::fans::{self, Fan, Kind};
use crate::gpu::Gpu;
use crate::icons::{Icon, IconSet};
use crate::language::{is_english, tr};
use crate::look::{Design, Font, Graph, Layout, Look, Section, VideoMemoryUnit, Weight};
use crate::measure::{
    BandwidthUnit, Battery, Formatter, LoadHistory, Memory, Power, Rate, RateHistory, TemperatureUnit, frame_rate, percent,
};
use crate::segments::{Segment, Slot};
use crate::sensors::Sensors;
use windows::Win32::Foundation::RECT;
use windows::Win32::Graphics::Direct2D::Common::*;
use windows::Win32::Graphics::Direct2D::*;
use windows::Win32::Graphics::DirectWrite::*;
use windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT_B8G8R8A8_UNORM;
use windows::Win32::Graphics::Gdi::*;
use windows::core::{HSTRING, Result, w};
use windows_numerics::{Matrix3x2, Vector2};

/// Everything measured in one refresh.
pub struct Readings {
    pub history: RateHistory,
    /// What is read from (download) and written to (upload) all drives.
    pub disk: RateHistory,
    /// Whether Windows counts what the drives do.
    pub has_disk: bool,
    pub cpu: Option<f64>,
    pub memory: Option<Memory>,
    /// The display shows the first one, the panel all.
    pub gpus: Vec<Gpu>,
    /// Whether the first one has ever reported a temperature.
    pub has_gpu_temperature: bool,
    /// None if the service for the temperature of CPU and memory is not set up.
    pub sensors: Option<Sensors>,
    /// None on a device without a battery.
    pub power: Option<Power>,
    /// Likewise.
    pub battery: Option<Battery>,
    /// Of the program in front. None while it draws nothing or the overlay does not show it.
    pub frame_rate: Option<f64>,
    /// From the pump to those of the case. Empty if none has been found.
    pub fans: Vec<Fan>,
    /// Those that the user has hidden. Only the panel can show them, to bring them back.
    pub hidden_fans: Vec<Fan>,
    pub loads: Loads,
}

/// For the curves: shares from 0 to 1, and the revolutions per minute of every fan at its `place`.
#[derive(Clone, Default)]
pub struct Loads {
    pub cpu: LoadHistory,
    pub memory: LoadHistory,
    pub gpu: LoadHistory,
    pub video_memory: LoadHistory,
    pub fans: Vec<LoadHistory>,
}

impl Readings {
    /// Adds the newest values to the curves.
    pub fn remember_loads(&mut self) {
        let gpu = self.gpus.first();
        self.loads.cpu.push(self.cpu);
        self.loads.memory.push(self.memory.map(|memory| memory.share()));
        self.loads.gpu.push(gpu.and_then(|gpu| gpu.load));
        self.loads.video_memory.push(gpu.and_then(|gpu| gpu.memory).map(|memory| memory.share()));
        for fan in self.fans.iter().chain(&self.hidden_fans) {
            if self.loads.fans.len() <= fan.place {
                self.loads.fans.resize(fan.place + 1, LoadHistory::default());
            }
            self.loads.fans[fan.place].push(fan.speed);
        }
    }

    /// The fans in the taskbar: the chosen ones, or else the pump and the fan of the CPU.
    pub fn shown_fans(&self, look: &Look) -> Vec<&Fan> {
        let chosen: Vec<_> = self.fans.iter().filter(|fan| look.fans.contains(&fan.id)).collect();
        if !chosen.is_empty() {
            return chosen;
        }
        let main = fans::main(&self.fans);
        let pump = self.fans.iter().find(|fan| fan.kind == Kind::Pump && Some(*fan) != main);
        pump.into_iter().chain(main).collect()
    }

    /// Whether this device can show the section.
    pub fn has(&self, section: Section) -> bool {
        match section {
            Section::Network | Section::Cpu | Section::Memory => true,
            Section::Disk => self.has_disk,
            Section::Gpu | Section::VideoMemory => !self.gpus.is_empty(),
            Section::GpuTemperature => self.has_gpu_temperature,
            Section::CpuTemperature => self.sensors.is_some(),
            Section::PackageTemperature => self.sensors.as_ref().is_some_and(|sensors| sensors.has_package),
            Section::FrameRate => self.sensors.as_ref().is_some_and(|sensors| sensors.counts_frames),
            Section::MemoryTemperature => self.sensors.as_ref().is_some_and(|sensors| !sensors.memory.is_empty()),
            Section::Fans => !self.fans.is_empty(),
            Section::Power => self.power.is_some(),
        }
    }
}

// All sizes are in units of 1/96 inch, as in the rest of Windows.
/// The height the designs with icons need. On a lower taskbar everything shrinks.
pub const HEIGHT: f32 = 40.0;
/// The height of the design with text only.
const TEXT_HEIGHT: f32 = 36.0;
/// The height texts may take while they are measured. More than any of them needs.
const LAYOUT_HEIGHT: f32 = 100.0;
/// Kept free above and below the text of a line, because Windows moves text to whole pixels.
pub const INK_MARGIN: f32 = 0.5;
const MARGIN: f32 = 8.0;
const GRAPH_WIDTH: f32 = 48.0;
const GAP: f32 = 8.0;
const COLUMN_GAP: f32 = 14.0;
const BAR_PITCH: f32 = 3.0;
/// Below this peak (100 kbit/s) the graph stops scaling up, so idle traffic stays flat.
pub const MINIMUM_SCALE: f64 = 12_500.0;

#[derive(Clone, Copy, PartialEq)]
enum Label {
    Text(&'static str),
    Bolt,
    Plug,
    Gauge,
}

struct Line {
    label: Label,
    text: String,
    color: u32,
}

struct Column {
    segments: Vec<Segment>,
    lines: Vec<Line>,
    /// The longest texts that can appear, so that the width never changes.
    samples: &'static [&'static str],
    size: f32,
}

/// Not every font has digits of equal width. Up to 199 °C or 299 °F, no temperature is wider than all of these.
const CELSIUS_SAMPLES: &[&str] = &["100 °C", "111 °C", "122 °C", "133 °C", "144 °C", "155 °C", "166 °C", "177 °C", "188 °C", "199 °C"];
const FAHRENHEIT_SAMPLES: &[&str] = &["200 °F", "211 °F", "222 °F", "233 °F", "244 °F", "255 °F", "266 °F", "277 °F", "288 °F", "299 °F"];
/// Negative while the battery helps out a power supply that is too weak.
const WATT_SAMPLES: &[&str] = &["-11,1 W", "-22,2 W", "-33,3 W", "-44,4 W", "-55,5 W", "-66,6 W", "-77,7 W", "-88,8 W", "-99,9 W"];

/// As wide as any rate below 1,000.
const FRAME_SAMPLES: &[&str] = &["111 FPS", "222 FPS", "333 FPS", "444 FPS", "555 FPS", "666 FPS", "777 FPS", "888 FPS", "999 FPS"];

/// As wide as any speed below 10,000 in the chosen language.
fn speed_samples() -> &'static [&'static str] {
    if is_english() { ENGLISH_SPEEDS } else { GERMAN_SPEEDS }
}

const GERMAN_SPEEDS: &[&str] = &[
    "1.111 U/min",
    "2.222 U/min",
    "3.333 U/min",
    "4.444 U/min",
    "5.555 U/min",
    "6.666 U/min",
    "7.777 U/min",
    "8.888 U/min",
    "9.999 U/min",
];
const ENGLISH_SPEEDS: &[&str] =
    &["1.111 rpm", "2.222 rpm", "3.333 rpm", "4.444 rpm", "5.555 rpm", "6.666 rpm", "7.777 rpm", "8.888 rpm", "9.999 rpm", "stopped"];

/// More do not answer on one bus.
const MODULES: [&str; 8] = ["RAM 1", "RAM 2", "RAM 3", "RAM 4", "RAM 5", "RAM 6", "RAM 7", "RAM 8"];

/// How all texts of one display are set, apart from their size.
#[derive(Clone, Copy)]
pub struct Style {
    pub font: Font,
    pub weight: Weight,
    /// Width and height of a symbol.
    pub symbol: f32,
}

/// An image with transparency, ready for a layered window.
pub struct Image {
    pub dc: HDC,
    bitmap: HBITMAP,
    pub width: i32,
    pub height: i32,
    /// Where the groups of the display are.
    pub slots: Vec<Slot>,
    bits: *mut u32,
    previous: HGDIOBJ,
}

impl Image {
    pub fn new(width: i32, height: i32) -> Result<Self> {
        let info = BITMAPINFO {
            bmiHeader: BITMAPINFOHEADER {
                biSize: size_of::<BITMAPINFOHEADER>() as u32,
                biWidth: width,
                biHeight: -height, // Top row first.
                biPlanes: 1,
                biBitCount: 32,
                biCompression: BI_RGB.0,
                ..Default::default()
            },
            ..Default::default()
        };
        let mut bits = std::ptr::null_mut();
        // SAFETY: `info` describes the bitmap, which lives as long as `Image`.
        unsafe {
            let dc = CreateCompatibleDC(None);
            let bitmap = CreateDIBSection(Some(dc), &info, DIB_RGB_COLORS, &mut bits, None, 0).inspect_err(|_| {
                let _ = DeleteDC(dc);
            })?;
            let previous = SelectObject(dc, bitmap.into());
            Ok(Self { dc, bitmap, width, height, slots: Vec::new(), bits: bits.cast(), previous })
        }
    }

    pub fn pixels(&mut self) -> &mut [u32] {
        // SAFETY: The bitmap has 32 bits per pixel and is not used elsewhere while `self` is borrowed.
        unsafe {
            let _ = GdiFlush();
            std::slice::from_raw_parts_mut(self.bits, (self.width * self.height) as usize)
        }
    }
}

impl Drop for Image {
    fn drop(&mut self) {
        // SAFETY: Both were created in `new`.
        unsafe {
            SelectObject(self.dc, self.previous);
            let _ = DeleteObject(self.bitmap.into());
            let _ = DeleteDC(self.dc);
        }
    }
}

pub struct Artist {
    pub factory: ID2D1Factory,
    text: IDWriteFactory,
    pub target: ID2D1DCRenderTarget,
    typography: IDWriteTypography,
}

impl Artist {
    pub fn new() -> Result<Self> {
        // SAFETY: Plain calls with valid arguments. All objects stay on this thread.
        unsafe {
            let factory: ID2D1Factory = D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, None)?;
            let text: IDWriteFactory = DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED)?;
            let target = Self::target(&factory)?;
            let typography = text.CreateTypography()?;
            // Digits of equal width keep the numbers from jittering.
            typography.AddFontFeature(DWRITE_FONT_FEATURE { nameTag: DWRITE_FONT_FEATURE_TAG_TABULAR_FIGURES, parameter: 1 })?;
            Ok(Self { factory, text, target, typography })
        }
    }

    /// Windows can take the target away at any time, for example when the graphics driver restarts. From then on, every
    /// drawing would fail. Nothing else depends on the target: brushes are made anew for each image.
    pub fn renew(&mut self) -> Result<()> {
        self.target = Self::target(&self.factory)?;
        Ok(())
    }

    fn target(factory: &ID2D1Factory) -> Result<ID2D1DCRenderTarget> {
        let properties = D2D1_RENDER_TARGET_PROPERTIES {
            // The processor draws this small image faster than the graphics card, and no driver gets loaded.
            r#type: D2D1_RENDER_TARGET_TYPE_SOFTWARE,
            pixelFormat: D2D1_PIXEL_FORMAT { format: DXGI_FORMAT_B8G8R8A8_UNORM, alphaMode: D2D1_ALPHA_MODE_PREMULTIPLIED },
            dpiX: 96.0,
            dpiY: 96.0,
            ..Default::default()
        };
        // SAFETY: Plain call with valid arguments.
        unsafe { factory.CreateDCRenderTarget(&properties) }
    }

    /// `scale` is the number of pixels per unit, `dark` the color of the taskbar.
    /// A `solid` background keeps the text readable in front of buttons.
    pub fn display(&self, readings: &Readings, look: &Look, formatter: &Formatter, scale: f32, dark: bool, solid: bool) -> Result<Image> {
        if look.design != Design::Text {
            return self.design(readings, look, formatter, scale, dark, solid);
        }
        let mut columns = columns(readings, look, formatter, dark);
        let small = look.size.units().0;
        let style = Style { font: look.font, weight: self.weight(look.font, look.weight), symbol: small };
        let line_height = (small + 4.0).min(TEXT_HEIGHT / 2.0);
        let graph = look.graph != Graph::Off && look.shows(Section::Network);
        let mut x = MARGIN;
        let mut graph_left = x;
        let mut placed = Vec::new();
        let mut slots = Vec::new();
        for column in &mut columns {
            column.size = self.fitting_size(column, style)?;
            let left = x;
            if graph && column.segments == [Segment::Network] {
                graph_left = x;
                x += GRAPH_WIDTH + GAP;
            }
            let width = self.column_width(column, style)?;
            slots.push(Slot::new(&column.segments, left, x + width - left, scale));
            placed.push((column, x, width));
            x += width + COLUMN_GAP;
        }
        let width = x - COLUMN_GAP + MARGIN;

        let mut image = self.image(width, TEXT_HEIGHT, scale, || {
            if solid {
                self.background(width, TEXT_HEIGHT, dark)?;
            }
            if graph {
                let area = rect(graph_left, 5.0, graph_left + GRAPH_WIDTH, TEXT_HEIGHT - 5.0);
                self.graph(readings, look, area, look.colors.pair(dark))?;
            }
            for (column, x, width) in &placed {
                let top = (TEXT_HEIGHT - line_height * column.lines.len() as f32) / 2.0;
                for (index, line) in column.lines.iter().enumerate() {
                    let row = TEXT_HEIGHT / column.lines.len() as f32;
                    let area = rect(*x, row * index as f32, x + width, row * (index as f32 + 1.0));
                    self.line(line, style, column.size, area, top + line_height * (index as f32 + 0.5))?;
                }
            }
            Ok(())
        })?;
        image.slots = slots;
        Ok(image)
    }

    pub fn background(&self, width: f32, height: f32, dark: bool) -> Result<()> {
        let area = D2D1_ROUNDED_RECT { rect: rect(0.0, 0.0, width, height), radiusX: 4.0, radiusY: 4.0 };
        // SAFETY: Drawing call between BeginDraw and EndDraw.
        unsafe { self.target.FillRoundedRectangle(&area, &self.brush(if dark { 0x202020 } else { 0xEEEEEE }, 1.0)?) };
        Ok(())
    }

    pub fn image(&self, width: f32, height: f32, scale: f32, draw: impl FnOnce() -> Result<()>) -> Result<Image> {
        let image = Image::new((width * scale).ceil() as i32, (height * scale).round() as i32)?;
        // SAFETY: The DC belongs to `image`, which outlives the drawing.
        unsafe {
            self.target.BindDC(image.dc, &RECT { left: 0, top: 0, right: image.width, bottom: image.height })?;
            self.target.BeginDraw();
            self.target.Clear(None);
            self.target.SetTransform(&Matrix3x2 { m11: scale, m12: 0.0, m21: 0.0, m22: scale, m31: 0.0, m32: 0.0 });
            // ClearType needs an opaque background.
            self.target.SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
            let result = draw();
            self.target.EndDraw(None, None)?;
            result?;
        }
        Ok(image)
    }

    pub fn brush(&self, color: u32, alpha: f32) -> Result<ID2D1SolidColorBrush> {
        let channel = |shift: u32| (color >> shift & 0xFF) as f32 / 255.0;
        let color = D2D1_COLOR_F { r: channel(16), g: channel(8), b: channel(0), a: alpha };
        // SAFETY: Plain call with valid arguments.
        unsafe { self.target.CreateSolidColorBrush(&color, None) }
    }

    // MARK: Text

    /// The weight a font is drawn in: the chosen one, or the standard if the font lacks it.
    pub fn weight(&self, font: Font, chosen: Weight) -> Weight {
        if self.has_weight(font, chosen) { chosen } else { Weight::Standard }
    }

    /// Whether a font really comes in this weight, rather than having Windows thicken it.
    pub fn has_weight(&self, font: Font, weight: Weight) -> bool {
        weight == Weight::Standard || self.find_weight(font, weight).unwrap_or(false)
    }

    fn find_weight(&self, font: Font, weight: Weight) -> Result<bool> {
        let wanted = DWRITE_FONT_WEIGHT(weight.value());
        // SAFETY: Plain calls with valid arguments.
        unsafe {
            let mut fonts = None;
            self.text.GetSystemFontCollection(&mut fonts, false)?;
            let Some(fonts) = fonts else { return Ok(false) };
            let (mut index, mut exists) = (0, false.into());
            fonts.FindFamilyName(&HSTRING::from(font.family()), &mut index, &mut exists)?;
            if !exists.as_bool() {
                return Ok(false);
            }
            let closest = fonts.GetFontFamily(index)?.GetFirstMatchingFont(wanted, DWRITE_FONT_STRETCH_NORMAL, DWRITE_FONT_STYLE_NORMAL)?;
            Ok(closest.GetWeight() == wanted && closest.GetSimulations() == DWRITE_FONT_SIMULATIONS_NONE)
        }
    }

    pub fn text_layout(&self, text: &str, style: Style, size: f32) -> Result<(IDWriteTextLayout, f32, f32)> {
        // Everything is one line. A disk could bring a line break in its name.
        let is_break = |sign: char| sign.is_control() || ['\u{2028}', '\u{2029}'].contains(&sign);
        let text: Vec<u16> = text.replace(is_break, " ").encode_utf16().collect();
        // SAFETY: Plain calls with valid arguments.
        unsafe {
            let format = self.text.CreateTextFormat(
                &HSTRING::from(style.font.family()),
                None,
                DWRITE_FONT_WEIGHT(style.weight.value()),
                DWRITE_FONT_STYLE_NORMAL,
                DWRITE_FONT_STRETCH_NORMAL,
                size,
                w!("de-DE"),
            )?;
            format.SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP)?;
            let layout = self.text.CreateTextLayout(&text, &format, 1000.0, LAYOUT_HEIGHT)?;
            layout.SetTypography(&self.typography, DWRITE_TEXT_RANGE { startPosition: 0, length: text.len() as u32 })?;
            let mut metrics = DWRITE_TEXT_METRICS::default();
            layout.GetMetrics(&mut metrics)?;
            Ok((layout, metrics.width, metrics.height))
        }
    }

    /// How far below its origin the visible part of a text starts and ends. The same for all values, so that they move alike.
    pub fn ink(&self, text: &str, style: Style, size: f32) -> Result<(f32, f32)> {
        let tallest = if text.starts_with(['↑', '↓', '↕']) { text } else { "Mbit/s,%" };
        // SAFETY: Plain call. The values say how far the ink reaches out of the layout's area.
        let overhang = unsafe { self.text_layout(tallest, style, size)?.0.GetOverhangMetrics() }?;
        Ok((-overhang.top, LAYOUT_HEIGHT + overhang.bottom))
    }

    /// The size of a column. A few fonts are too tall for the largest one and get as large as fits.
    fn fitting_size(&self, column: &Column, style: Style) -> Result<f32> {
        let space = TEXT_HEIGHT / column.lines.len() as f32 - 2.0 * INK_MARGIN;
        let mut share = 1f32;
        for line in &column.lines {
            let label = if let Label::Text(label) = line.label { label } else { "" };
            for text in [label, &line.text] {
                let (top, bottom) = self.ink(text, style, column.size)?;
                share = share.min(space / (bottom - top));
            }
        }
        Ok(column.size * share)
    }

    fn column_width(&self, column: &Column, style: Style) -> Result<f32> {
        let mut label = 0f32;
        let mut text = 0f32;
        for line in &column.lines {
            label = label.max(match line.label {
                Label::Text(text) => self.text_layout(text, style, column.size)?.1,
                Label::Bolt | Label::Plug | Label::Gauge => style.symbol,
            });
            text = text.max(self.text_layout(&line.text, style, column.size)?.1);
        }
        for sample in column.samples {
            text = text.max(self.text_layout(sample, style, column.size)?.1);
        }
        Ok((label + column.size / 2.0 + text).ceil())
    }

    fn line(&self, line: &Line, style: Style, size: f32, area: D2D_RECT_F, middle: f32) -> Result<()> {
        let (left, right) = (area.left, area.right);
        let brush = self.brush(line.color, 1.0)?;
        let draw = |text: &str, x: &dyn Fn(f32) -> f32| -> Result<()> {
            let (layout, width, height) = self.text_layout(text, style, size)?;
            // Fonts differ in line height. Centering keeps all of them in place. At the largest size, slashes and
            // arrows can then reach out of the line, so the text moves until they fit. All values move alike.
            let (top, bottom) = self.ink(text, style, size)?;
            let (highest, lowest) = (area.top + INK_MARGIN - top, area.bottom - INK_MARGIN - bottom);
            let y = (middle - height / 2.0).min(lowest).max(highest);
            let origin = Vector2 { x: x(width), y };
            // SAFETY: Drawing call between BeginDraw and EndDraw.
            unsafe { self.target.DrawTextLayout(origin, &layout, &brush, D2D1_DRAW_TEXT_OPTIONS_NONE) };
            Ok(())
        };
        draw(&line.text, &|width| right - width)?;
        let symbol = style.symbol;
        let top = middle - symbol / 2.0;
        let place = |points: &[(f32, f32)]| points.iter().map(|(x, y)| (left + x * symbol, top + y * symbol)).collect::<Vec<_>>();
        match line.label {
            Label::Text(text) => draw(text, &|_| left),
            Label::Bolt => self.polygon(&place(&[(0.62, 0.0), (0.16, 0.57), (0.46, 0.57), (0.36, 1.0), (0.84, 0.4), (0.53, 0.4)]), &brush),
            Label::Plug => {
                for (x, y, width, height) in [(0.28, 0.0, 0.12, 0.32), (0.6, 0.0, 0.12, 0.32), (0.44, 0.66, 0.12, 0.34)] {
                    self.polygon(&place(&[(x, y), (x + width, y), (x + width, y + height), (x, y + height)]), &brush)?;
                }
                self.polygon(&place(&[(0.14, 0.28), (0.86, 0.28), (0.86, 0.5), (0.68, 0.7), (0.32, 0.7), (0.14, 0.5)]), &brush)
            }
            Label::Gauge => self.icon(Icon::FrameRate.layers(IconSet::PhosphorFill), symbol, (left, middle), line.color, 1.0),
        }
    }

    // MARK: Graph, newest value on the right

    fn path(&self, points: &[(f32, f32)], closed: bool) -> Result<ID2D1PathGeometry> {
        let points: Vec<_> = points.iter().map(|&(x, y)| Vector2 { x, y }).collect();
        // SAFETY: Plain calls with valid arguments. The callers never pass an empty list.
        unsafe {
            let path = self.factory.CreatePathGeometry()?;
            let sink = path.Open()?;
            sink.BeginFigure(points[0], if closed { D2D1_FIGURE_BEGIN_FILLED } else { D2D1_FIGURE_BEGIN_HOLLOW });
            sink.AddLines(&points[1..]);
            sink.EndFigure(if closed { D2D1_FIGURE_END_CLOSED } else { D2D1_FIGURE_END_OPEN });
            sink.Close()?;
            Ok(path)
        }
    }

    fn polygon(&self, points: &[(f32, f32)], brush: &ID2D1SolidColorBrush) -> Result<()> {
        // SAFETY: Drawing call between BeginDraw and EndDraw.
        unsafe { self.target.FillGeometry(&self.path(points, true)?, brush, None) };
        Ok(())
    }

    /// The colors are those of download and upload.
    pub fn graph(&self, readings: &Readings, look: &Look, area: D2D_RECT_F, (primary, secondary): (u32, u32)) -> Result<()> {
        let D2D_RECT_F { left, top, right, bottom } = area;
        let (width, height, middle) = (right - left, bottom - top, (top + bottom) / 2.0);
        // The sum takes the place of the download. It has no second curve.
        let combined = look.layout == Layout::Combined;
        let rates = &readings.history.rates;
        let downloads: Vec<f64> = rates.iter().map(|rate| if combined { rate.total() } else { rate.download }).collect();
        let uploads: Vec<f64> = if combined { Vec::new() } else { rates.iter().map(|rate| rate.upload).collect() };
        let peak = downloads.iter().chain(&uploads).copied().fold(MINIMUM_SCALE, f64::max);

        let points = |values: &[f64], from: f32, height: f32| -> Vec<(f32, f32)> {
            let step = width / (RateHistory::CAPACITY - 1) as f32;
            let start = right - (values.len().max(1) - 1) as f32 * step;
            values.iter().enumerate().map(|(index, value)| (start + index as f32 * step, from - height * (value / peak) as f32)).collect()
        };
        // Upwards from `from`, or downwards with a negative height.
        let fill = |values: &[f64], from: f32, height: f32, color: u32, alpha: f32| -> Result<()> {
            let mut points = points(values, from, height);
            let (Some(first), Some(last)) = (points.first().copied(), points.last().copied()) else { return Ok(()) };
            points.extend([(last.0, from), (first.0, from)]);
            self.polygon(&points, &self.brush(color, alpha)?)
        };
        let stroke = |values: &[f64], color: u32, alpha: f32| -> Result<()> {
            let points = points(values, bottom, height);
            if points.len() > 1 {
                // SAFETY: Drawing call between BeginDraw and EndDraw.
                unsafe { self.target.DrawGeometry(&self.path(&points, false)?, &self.brush(color, alpha)?, 1.2, None) };
            }
            Ok(())
        };
        let block = |left: f32, top: f32, right: f32, bottom: f32, color: u32, alpha: f32| -> Result<()> {
            // SAFETY: Drawing call between BeginDraw and EndDraw.
            unsafe { self.target.FillRectangle(&rect(left, top, right, bottom), &self.brush(color, alpha)?) };
            Ok(())
        };

        let baseline = if look.graph == Graph::Mirrored { middle } else { bottom };
        block(left, baseline - 0.25, right, baseline + 0.25, primary, 0.4)?;
        match look.graph {
            Graph::Off => Ok(()),
            Graph::Area => {
                fill(&downloads, bottom, height, primary, 0.5)?;
                stroke(&uploads, secondary, 1.0)
            }
            Graph::Line => {
                stroke(&uploads, secondary, 0.55)?;
                stroke(&downloads, primary, 1.0)
            }
            Graph::Bars => {
                // One bar per refresh for as many as fit, upload stacked on download.
                let count = (width / BAR_PITCH) as usize;
                let skip = rates.len().saturating_sub(count);
                let bars: Vec<_> =
                    (skip..rates.len()).map(|index| (downloads[index], uploads.get(index).copied().unwrap_or(0.0))).collect();
                // Stacked bars can be higher than the peak of either direction.
                let peak = bars.iter().map(|bar| bar.0 + bar.1).fold(peak, f64::max);
                for (index, (download, upload)) in bars.iter().enumerate() {
                    let x = right - (bars.len() - index) as f32 * BAR_PITCH;
                    let split = bottom - height * (download / peak) as f32;
                    block(x, split, x + BAR_PITCH - 1.0, bottom, primary, 1.0)?;
                    block(x, split - height * (upload / peak) as f32, x + BAR_PITCH - 1.0, split, secondary, 0.6)?;
                }
                Ok(())
            }
            Graph::Mirrored => {
                // Upload grows upwards from the middle, download downwards. The sum grows both ways.
                if combined {
                    fill(&downloads, middle, height / 2.0, primary, 1.0)?;
                } else {
                    fill(&uploads, middle, height / 2.0, secondary, 0.6)?;
                }
                fill(&downloads, middle, -height / 2.0, primary, 1.0)
            }
        }
    }
}

pub fn rect(left: f32, top: f32, right: f32, bottom: f32) -> D2D_RECT_F {
    D2D_RECT_F { left, top, right, bottom }
}

fn rate_samples(unit: BandwidthUnit) -> &'static [&'static str] {
    match unit {
        BandwidthUnit::Automatic => &["99,9 Mbit/s", "99,9 Gbit/s", "999 kbit/s"],
        BandwidthUnit::AutomaticBytes => &["99,9 MB/s", "99,9 GB/s", "999 kB/s"],
        BandwidthUnit::Kilobits => &["999999 kbit/s"],
        BandwidthUnit::Megabits => &["99,9 Mbit/s", "9999 Mbit/s"],
        BandwidthUnit::Gigabits => &["99,9 Gbit/s"],
        BandwidthUnit::Kilobytes => &["99999 kB/s"],
        BandwidthUnit::Megabytes => &["99,9 MB/s", "9999 MB/s"],
        BandwidthUnit::Gigabytes => &["99,9 GB/s"],
    }
}

fn columns(readings: &Readings, look: &Look, formatter: &Formatter, dark: bool) -> Vec<Column> {
    let (primary, secondary) = look.colors.pair(dark);
    let shows = |section| look.shows(section) && readings.has(section);
    let mut columns = Vec::new();
    let column = |segments: &[Segment], lines: Vec<Line>, samples| {
        let (small, large) = look.size.units();
        let size = if lines.len() == 1 { large } else { small };
        Column { segments: segments.to_vec(), lines, samples, size }
    };

    // Without any section there would be nothing left to click, for example after the only one shown went away with its service.
    if shows(Section::Network) || !Section::ALL.iter().any(|section| shows(section.0)) {
        let line = |label, color, value: fn(&Rate) -> f64| Line {
            label: Label::Text(label),
            text: formatter.rate(value(&readings.history.last()), readings.history.recent_peak(value), look.bandwidth),
            color,
        };
        let lines = match look.layout {
            Layout::Separate => vec![line("↑", secondary, |rate| rate.upload), line("↓", primary, |rate| rate.download)],
            Layout::Combined => vec![line("↕", primary, Rate::total)],
        };
        columns.push(column(&[Segment::Network], lines, rate_samples(look.bandwidth)));
    }

    if shows(Section::Disk) {
        let line = |label, color, value: fn(&Rate) -> f64| Line {
            label: Label::Text(label),
            text: formatter.disk_rate(value(&readings.disk.last()), readings.disk.recent_peak(value)),
            color,
        };
        let lines = vec![line(tr("L"), secondary, |rate| rate.download), line(tr("S"), primary, |rate| rate.upload)];
        columns.push(column(&[Segment::Disk], lines, rate_samples(BandwidthUnit::AutomaticBytes)));
    }

    let line = |section, label, text, color| shows(section).then_some(Line { label: Label::Text(label), text, color });
    let share = |share: Option<f64>| share.map_or("– %".into(), percent);
    let used = |memory: Option<Memory>| share(memory.map(|memory| memory.share()));
    let gpu = readings.gpus.first();
    let video_memory = gpu.and_then(|gpu| gpu.memory);
    let in_gigabytes = look.video_memory == VideoMemoryUnit::Gigabytes;
    let video_memory =
        if in_gigabytes { video_memory.map_or("– GB".into(), |memory| formatter.gigabytes(memory.used)) } else { used(video_memory) };
    let gpu_samples: &[&str] = if in_gigabytes && shows(Section::VideoMemory) { &["100 %", "99,9 GB", "999 GB"] } else { &["100 %"] };
    let mut processor = Vec::new();
    if shows(Section::Cpu) {
        processor.push(Segment::Cpu);
    }
    if shows(Section::Memory) {
        processor.push(Segment::Memory);
    }
    for (segments, load, samples) in [
        (
            &processor[..],
            [line(Section::Cpu, "CPU", share(readings.cpu), secondary), line(Section::Memory, "RAM", used(readings.memory), primary)],
            &["100 %"][..],
        ),
        (
            &[Segment::Gpu],
            [
                line(Section::Gpu, "GPU", share(gpu.and_then(|gpu| gpu.load)), secondary),
                line(Section::VideoMemory, "VRAM", video_memory, primary),
            ],
            gpu_samples,
        ),
    ] {
        let lines: Vec<_> = load.into_iter().flatten().collect();
        if !lines.is_empty() {
            columns.push(column(segments, lines, samples));
        }
    }

    let degrees = |value: Option<f64>| match value {
        Some(celsius) => formatter.temperature(celsius, look.temperature),
        None => format!("– {}", if look.temperature == TemperatureUnit::Celsius { "°C" } else { "°F" }),
    };
    let samples: &[&str] = if look.temperature == TemperatureUnit::Celsius { CELSIUS_SAMPLES } else { FAHRENHEIT_SAMPLES };
    let sensors = readings.sensors.as_ref();
    let modules = sensors.map_or(&[][..], |sensors| &sensors.memory);
    let module_lines = modules.iter().enumerate().map(|(index, celsius)| {
        let label = if modules.len() == 1 { "RAM" } else { MODULES.get(index).copied().unwrap_or("RAM") };
        line(Section::MemoryTemperature, label, degrees(*celsius), secondary)
    });
    let mut temperatures: Vec<_> = [
        line(Section::CpuTemperature, "CPU", degrees(sensors.and_then(|sensors| sensors.cpu)), secondary),
        line(Section::PackageTemperature, "PKG", degrees(sensors.and_then(|sensors| sensors.package)), secondary),
        line(Section::GpuTemperature, "GPU", degrees(gpu.and_then(|gpu| gpu.temperature)), secondary),
    ]
    .into_iter()
    .chain(module_lines)
    .flatten()
    .collect();
    // Two fill a column. All columns have the same size.
    let (small, large) = look.size.units();
    let size = if temperatures.len() == 1 { large } else { small };
    while !temperatures.is_empty() {
        let mut lines: Vec<_> = temperatures.drain(..temperatures.len().min(2)).collect();
        if let Some(lower) = lines.get_mut(1) {
            lower.color = primary;
        }
        columns.push(Column { segments: vec![Segment::Temperature], lines, samples, size });
    }

    if shows(Section::Fans) {
        let fans = readings.shown_fans(look);
        for pair in fans.chunks(2) {
            let line = |(index, fan): (usize, &&Fan)| Line {
                label: Label::Text(if fan.kind == Kind::Pump { tr("Pumpe") } else { fans::one_fan() }),
                text: fan.speed.map_or_else(|| format!("– {}", tr("U/min")), |speed| formatter.speed(speed)),
                color: if index == 0 && pair.len() > 1 { secondary } else { primary },
            };
            let column = column(&[Segment::Fans], pair.iter().enumerate().map(line).collect(), speed_samples());
            columns.push(Column { size: if fans.len() > 1 { small } else { large }, ..column });
        }
    }

    if let Some(power) = readings.power
        && shows(Section::Power)
    {
        let (label, watts, color) = match power {
            Power::OnBattery(watts) => (Label::Bolt, watts, secondary),
            Power::PluggedIn(watts) => (Label::Plug, watts, primary),
        };
        let text = watts.map_or("– W".into(), |watts| formatter.watts(watts));
        columns.push(column(&[Segment::Power], vec![Line { label, text, color }], WATT_SAMPLES));
    }

    if shows(Section::FrameRate) {
        let text = readings.frame_rate.map_or("– FPS".into(), frame_rate);
        columns.push(column(&[Segment::FrameRate], vec![Line { label: Label::Gauge, text, color: primary }], FRAME_SAMPLES));
    }
    look.order.sort(&mut columns, |column| &column.segments);
    columns
}

#[cfg(test)]
pub mod tests {
    use super::*;
    use crate::look::{Choice, Colors, Size};
    use crate::segments::Order;

    pub fn readings(power: Option<Power>) -> Readings {
        let mut history = RateHistory::new(1.0);
        for index in 0..RateHistory::CAPACITY {
            let x = index as f64;
            history.push(Rate {
                download: 2_500_000.0 * (1.0 + (x / 6.0).sin()) * (0.8 + 0.2 * (x * 1.7).sin()),
                upload: 700_000.0 * (1.1 + (x / 9.0).cos()),
            });
        }
        let mut disk = RateHistory::new(1.0);
        for index in 0..RateHistory::CAPACITY {
            let wave = (index as f64 / 3.0).cos().powi(4);
            disk.push(Rate { download: 12_300_000.0 * wave, upload: 4_500_000.0 });
        }
        let memory = |used: u64, total: u64| Some(Memory { used: used << 30, total: total << 30 });
        let mut loads = Loads::default();
        for index in 0..RateHistory::CAPACITY {
            let x = index as f64;
            loads.cpu.push(Some(0.25 + 0.15 * (x / 4.0).sin() + 0.08 * (x * 1.3).sin()));
            loads.memory.push(Some(0.62 + 0.03 * (x / 9.0).sin()));
            loads.gpu.push(Some(0.45 + 0.4 * (x / 7.0).cos()));
            loads.video_memory.push(Some(0.2));
            loads.fans.resize(6, LoadHistory::default());
            loads.fans.iter_mut().for_each(|fan| fan.push(Some(1180.0 + 150.0 * (x / 8.0).sin())));
        }
        let gpu = Gpu { load: Some(0.34), memory: memory(3, 16), temperature: Some(48.2), ..Default::default() };
        let sensors = Sensors {
            cpu: Some(61.5),
            package: Some(68.0),
            has_package: true,
            memory: vec![Some(41.3), Some(42.6)],
            fans: Vec::new(),
            counts_frames: true,
        };
        Readings {
            history,
            disk,
            has_disk: true,
            cpu: Some(0.12),
            memory: memory(10, 16),
            gpus: vec![gpu],
            has_gpu_temperature: true,
            sensors: Some(sensors),
            power,
            battery: None,
            frame_rate: Some(144.0),
            hidden_fans: Vec::new(),
            fans: crate::fans::tests::example(),
            loads,
        }
    }

    pub fn look(sections: Vec<Section>) -> Look {
        Look {
            design: Design::Text,
            icon_set: IconSet::Ssd,
            layout: Layout::Separate,
            bandwidth: BandwidthUnit::Automatic,
            graph: Graph::Area,
            colors: Colors::Automatic,
            font: Font::System,
            size: Size::Standard,
            weight: Weight::Standard,
            temperature: TemperatureUnit::Celsius,
            video_memory: VideoMemoryUnit::Gigabytes,
            sections,
            fans: Default::default(),
            order: Default::default(),
        }
    }

    fn texts(readings: &Readings, look: &Look) -> Vec<Vec<String>> {
        let columns = columns(readings, look, &Formatter { decimal: ",".into() }, true);
        columns.into_iter().map(|column| column.lines.into_iter().map(|line| line.text).collect()).collect()
    }

    #[test]
    fn temperatures_fill_columns_of_two() {
        use Section::*;
        let readings = readings(None);
        assert_eq!(
            texts(&readings, &look(vec![CpuTemperature, PackageTemperature, GpuTemperature])),
            [vec!["62 °C", "68 °C"], vec!["48 °C"]]
        );
        assert_eq!(texts(&readings, &look(vec![CpuTemperature, GpuTemperature])), [["62 °C", "48 °C"]]);
        // One line for each memory module.
        assert_eq!(
            texts(&readings, &look(vec![CpuTemperature, GpuTemperature, MemoryTemperature])),
            [["62 °C", "48 °C"], ["41 °C", "43 °C"]]
        );
        let fahrenheit = Look { temperature: TemperatureUnit::Fahrenheit, ..look(vec![GpuTemperature]) };
        assert_eq!(texts(&readings, &fahrenheit), [["119 °F"]]);
    }

    #[test]
    fn the_frame_rate_has_a_column_of_its_own() {
        let mut readings = readings(None);
        let look = look(vec![Section::Cpu, Section::FrameRate]);
        assert_eq!(texts(&readings, &look), [["12 %"], ["144 FPS"]]);
        readings.frame_rate = None;
        assert_eq!(texts(&readings, &look), [["12 %"], ["– FPS"]]);
        readings.sensors = Some(Sensors::default());
        assert_eq!(texts(&readings, &look), [["12 %"]], "an older service does not count frames");
    }

    #[test]
    fn text_follows_the_bandwidth_unit_and_disks_stay_in_bytes() {
        let mut readings = readings(None);
        readings.history = RateHistory::new(1.0);
        readings.history.push(Rate { download: 1_250_000.0, upload: 4_250.0 });
        let shown = |bandwidth| texts(&readings, &Look { bandwidth, ..look(vec![Section::Network, Section::Disk]) });
        let automatic = shown(BandwidthUnit::Automatic);
        assert_eq!(automatic[0], ["34 kbit/s", "10,0 Mbit/s"]);
        for (unit, expected) in [
            (BandwidthUnit::AutomaticBytes, ["4 kB/s", "1,2 MB/s"]),
            (BandwidthUnit::Megabits, ["0,03 Mbit/s", "10,0 Mbit/s"]),
            (BandwidthUnit::Megabytes, ["0,00 MB/s", "1,25 MB/s"]),
        ] {
            let texts = shown(unit);
            assert_eq!(texts[0], expected);
            assert_eq!(texts[1], automatic[1]);
        }
    }

    #[test]
    fn video_memory_follows_the_unit() {
        let mut readings = readings(None);
        let gigabytes = look(vec![Section::Gpu, Section::VideoMemory]);
        let percent = Look { video_memory: VideoMemoryUnit::Percent, ..gigabytes.clone() };
        assert_eq!(texts(&readings, &gigabytes), [["34 %", "3,0 GB"]]);
        assert_eq!(texts(&readings, &percent), [["34 %", "19 %"]]);
        readings.gpus = vec![Gpu::default()];
        assert_eq!(texts(&readings, &gigabytes), [["– %", "– GB"]]);
        assert_eq!(texts(&readings, &percent), [["– %", "– %"]]);
    }

    #[test]
    fn values_this_device_lacks_leave_no_gap_and_never_an_empty_display() {
        let mut readings = readings(None);
        (readings.has_gpu_temperature, readings.sensors) = (false, None);
        assert_eq!(texts(&readings, &look(vec![Section::Gpu, Section::GpuTemperature, Section::CpuTemperature])), [["34 %"]]);
        (readings.gpus, readings.has_disk) = (Vec::new(), false);
        assert_eq!(texts(&readings, &look(vec![Section::Cpu, Section::Disk, Section::Gpu])), [["12 %"]]);
        assert_eq!(texts(&readings, &look(vec![Section::CpuTemperature])), texts(&readings, &look(vec![Section::Network])));
    }

    /// Nothing but thin lines may touch the upper and lower edge.
    fn edges_are_clear(width: i32, pixels: &[u32]) -> bool {
        let width = width as usize;
        pixels[..width].iter().chain(&pixels[pixels.len() - width..]).all(|pixel| pixel >> 24 < 128)
    }

    /// At two pixels per unit, because at one pixel a text can touch the edge without being cut off.
    #[test]
    fn no_font_is_cut_off_in_any_design() {
        let artist = Artist::new().unwrap();
        let formatter = Formatter { decimal: ",".into() };
        let readings = readings(Some(Power::PluggedIn(Some(36.2))));
        let sections: Vec<_> = Section::ALL.iter().map(|section| section.0).collect();
        for (design, _, _) in Design::ALL {
            for (font, _, _) in Font::ALL {
                let look = Look { design: *design, font: *font, size: Size::Largest, weight: Weight::Bold, ..look(sections.clone()) };
                let mut image = artist.display(&readings, &look, &formatter, 2.0, true, false).unwrap();
                let width = image.width;
                assert!(edges_are_clear(width, image.pixels()), "{look:?}");
            }
        }
    }

    /// Draws every look on a dark and a light taskbar. With NETMET_LOOKS_FILE set, saves them as a BMP.
    #[test]
    fn every_look_can_be_drawn() {
        let artist = Artist::new().unwrap();
        let formatter = Formatter { decimal: ",".into() };
        let standard = look(vec![Section::Network, Section::Cpu, Section::Memory, Section::Power]);
        let mut looks = Vec::new();
        for layout in Layout::ALL {
            looks.extend(Graph::ALL.iter().map(|graph| (Look { layout: layout.0, graph: graph.0, ..standard.clone() }, None)));
        }
        let graphs = looks.len();
        looks.extend(Colors::ALL.iter().map(|colors| (Look { colors: colors.0, ..standard.clone() }, Some(Power::OnBattery(Some(8.4))))));
        looks.extend(Font::ALL.iter().map(|font| (Look { font: font.0, ..standard.clone() }, Some(Power::PluggedIn(Some(36.2))))));
        let everything = look(Section::ALL.iter().map(|section| section.0).collect());
        let temperatures = [Section::CpuTemperature, Section::PackageTemperature, Section::GpuTemperature, Section::MemoryTemperature];
        let power = Some(Power::OnBattery(Some(8.4)));
        for temperature in [TemperatureUnit::Celsius, TemperatureUnit::Fahrenheit] {
            for colors in [Colors::Automatic, Colors::BlueOrange] {
                let video_memory =
                    if temperature == TemperatureUnit::Celsius { VideoMemoryUnit::Gigabytes } else { VideoMemoryUnit::Percent };
                looks.push((Look { temperature, video_memory, colors, ..everything.clone() }, power));
            }
            looks.extend((1..=temperatures.len()).map(|count| (Look { temperature, ..look(temperatures[..count].to_vec()) }, None)));
        }
        looks.push((look(vec![Section::Disk, Section::Gpu]), None));
        looks.extend(Size::ALL.iter().map(|size| (Look { size: size.0, ..everything.clone() }, power)));
        looks.extend(Weight::ALL.iter().map(|weight| (Look { weight: weight.0, ..everything.clone() }, power)));
        let largest = Look { size: Size::Largest, weight: Weight::Bold, ..everything.clone() };
        looks.extend(Font::ALL.iter().map(|font| (Look { font: font.0, ..largest.clone() }, power)));
        looks.push((Look { layout: Layout::Combined, ..largest.clone() }, power));
        looks.push((look(vec![Section::Cpu]), None));

        // The designs with icons: the first one like the text, then all with their own colors, a chosen scheme and every graph.
        let texts = looks[graphs..].to_vec();
        looks.extend(texts.into_iter().map(|(look, power)| (Look { design: Design::Tiles, ..look }, power)));
        for (design, _, _) in Design::ALL.iter().filter(|design| design.0 != Design::Text) {
            let look = Look { design: *design, ..everything.clone() };
            looks.push((Look { colors: Colors::BlueOrange, ..look.clone() }, power));
            looks.push((Look { layout: Layout::Combined, size: Size::Large, ..look.clone() }, power));
            looks.extend(Graph::ALL.iter().map(|graph| (Look { graph: graph.0, ..look.clone() }, power)));
        }
        looks.extend(IconSet::ALL.iter().map(|set| (Look { design: Design::Icons, icon_set: set.0, ..everything.clone() }, power)));

        let (scale, row) = (2.0, 96);
        let mut images = Vec::new();
        for (look, power) in &looks {
            images.push([true, false].map(|dark| artist.display(&readings(*power), look, &formatter, scale, dark, false).unwrap()));
        }
        // One half for each taskbar.
        let width = 2 * images.iter().flatten().map(|image| image.width as usize).max().unwrap();
        let mut canvas = vec![0u32; width * row * looks.len()];
        for (index, ((look, _), images)) in looks.iter().zip(&mut images).enumerate() {
            for (image, (background, left)) in images.iter_mut().zip([(0x20, 0), (0xEE, width / 2)]) {
                let (w, h) = (image.width as usize, image.height as usize);
                assert!(h <= row, "{h}");
                let pixels = image.pixels();
                assert!(pixels.iter().any(|pixel| pixel >> 24 == 255), "nothing drawn");
                assert!(edges_are_clear(w as i32, pixels), "cut off: {look:?}");
                for y in 0..row {
                    for x in 0..width / 2 {
                        let top = (row - h) / 2;
                        let pixel = if y >= top && y < top + h && x < w { pixels[(y - top) * w + x] } else { 0 };
                        let blend = |shift: u32| (pixel >> shift & 0xFF) + background * (255 - (pixel >> 24)) / 255;
                        canvas[(index * row + y) * width + left + x] = blend(16) << 16 | blend(8) << 8 | blend(0);
                    }
                }
            }
        }
        if let Ok(file) = std::env::var("NETMET_LOOKS_FILE") {
            let size = canvas.len() as u32 * 4;
            let mut data = b"BM".to_vec();
            for value in [size + 54, 0, 54, 40, width as u32, (-((row * looks.len()) as i32)) as u32, 0x0020_0001, 0, size, 0, 0, 0, 0] {
                data.extend(value.to_le_bytes());
            }
            canvas.iter().for_each(|pixel| data.extend(pixel.to_le_bytes()));
            std::fs::write(file, data).unwrap();
        }
    }

    #[test]
    fn every_design_follows_the_chosen_order() {
        use Segment::{Cpu, Disk, Memory, Network};
        let artist = Artist::new().unwrap();
        let formatter = Formatter { decimal: ",".into() };
        let readings = readings(Some(Power::OnBattery(Some(8.4))));
        let everything = look(Section::ALL.iter().map(|section| section.0).collect());
        for (design, _, title) in Design::ALL {
            let standard = Look { design: *design, ..everything.clone() };
            let chosen = Look { order: Order::starting_with(&[Cpu, Memory, Network]), ..standard.clone() };
            let draw = |look| artist.display(&readings, look, &formatter, 1.5, true, false).unwrap();
            let (mut before, mut after) = (draw(&standard), draw(&chosen));
            let first = |image: &Image| image.slots.iter().map(|slot| slot.segments[0]).collect::<Vec<_>>();
            assert_eq!(first(&before)[..3], [Network, Disk, Cpu], "{title}");
            // The design with text has CPU and memory in one column.
            let expected: &[Segment] = if *design == Design::Text { &[Cpu, Network, Disk] } else { &[Cpu, Memory, Network] };
            assert_eq!(first(&after)[..3], *expected, "{title}");
            assert_eq!(before.width, after.width, "{title}");
            for image in [&before, &after] {
                assert!(image.slots.windows(2).all(|pair| pair[0].left < pair[0].right && pair[0].right <= pair[1].left), "{title}");
                assert!(image.slots[0].left >= 0 && image.slots.last().unwrap().right <= image.width, "{title}");
            }
            // The network, with its graph, looks the same in both places.
            let mut network = [&mut before, &mut after].map(|image| {
                let slot = image.slots.iter().find(|slot| slot.segments == [Network]).unwrap().clone();
                let width = image.width as usize;
                let ink = image.pixels().chunks_exact(width).flat_map(|row| row[slot.left as usize..slot.right as usize].to_vec());
                (slot.right - slot.left, ink.filter(|pixel| pixel >> 24 > 128).count() as i32)
            });
            network.sort();
            let [(narrow, less), (wide, more)] = network;
            assert!(wide - narrow <= 1 && less > 0 && more - less <= more / 5, "{title}: {network:?}");
        }
    }

    #[test]
    fn a_new_target_draws_the_same() {
        let mut artist = Artist::new().unwrap();
        let formatter = Formatter { decimal: ",".into() };
        let look = look(vec![Section::Network, Section::Cpu]);
        let draw = |artist: &Artist| artist.display(&readings(None), &look, &formatter, 1.0, true, false).unwrap().pixels().to_vec();
        let before = draw(&artist);
        artist.renew().unwrap();
        assert!(draw(&artist) == before);
    }

    /// Also when the power supply is too weak and the battery helps out.
    #[test]
    fn the_width_does_not_depend_on_the_power() {
        let artist = Artist::new().unwrap();
        let formatter = Formatter { decimal: ",".into() };
        for (design, _, _) in Design::ALL {
            for (font, _, title) in Font::ALL {
                let look = Look { design: *design, font: *font, ..look(vec![Section::Power]) };
                let width = |watts| {
                    let readings = readings(Some(Power::PluggedIn(watts)));
                    artist.display(&readings, &look, &formatter, 1.0, true, false).unwrap().width
                };
                let widths = [None, Some(0.0), Some(36.2), Some(-5.0), Some(-88.8), Some(-120.0)].map(width);
                assert!(widths.iter().all(|width| *width == widths[0]), "{title}, {design:?}: {widths:?}");
            }
        }
    }

    #[test]
    fn the_width_does_not_depend_on_the_traffic_in_any_unit() {
        let artist = Artist::new().unwrap();
        let formatter = Formatter { decimal: ",".into() };
        for (design, _, _) in Design::ALL {
            for (bandwidth, _, _) in BandwidthUnit::ALL {
                let look = Look { design: *design, bandwidth: *bandwidth, graph: Graph::Off, ..look(vec![Section::Network]) };
                // From nothing to 400 Mbit/s.
                let widths = [0.0, 4_250.0, 1_200_000.0, 12_000_000.0, 50_000_000.0].map(|rate| {
                    let mut readings = readings(None);
                    readings.history = RateHistory::new(1.0);
                    readings.history.push(Rate { download: rate, upload: rate / 10.0 });
                    artist.display(&readings, &look, &formatter, 1.0, true, false).unwrap().width
                });
                assert!(widths.iter().all(|width| *width == widths[0]), "{design:?}, {bandwidth:?}: {widths:?}");
            }
        }
    }

    #[test]
    fn missing_weights_fall_back_to_the_standard() {
        let artist = Artist::new().unwrap();
        for (weight, _, _) in Weight::ALL {
            assert!(artist.has_weight(Font::System, *weight), "{weight:?}");
        }
        for (font, _, _) in Font::ALL {
            assert!(artist.has_weight(*font, Weight::Standard));
        }
        // Courier New only comes in regular and bold.
        assert_eq!(artist.weight(Font::Typewriter, Weight::Light), Weight::Standard);
        assert_eq!(artist.weight(Font::Typewriter, Weight::Bold), Weight::Bold);
    }

    #[test]
    fn the_width_does_not_depend_on_the_values() {
        let artist = Artist::new().unwrap();
        let formatter = Formatter { decimal: ",".into() };
        let mut idle = readings(None);
        (idle.history, idle.disk) = (RateHistory::new(1.0), RateHistory::new(1.0));
        // The number of memory modules and of temperatures of the CPU stays known, see `sensors::read`.
        let sensors = Sensors { has_package: true, memory: vec![None; 2], counts_frames: true, ..Default::default() };
        (idle.cpu, idle.memory, idle.sensors) = (None, None, Some(sensors));
        idle.gpus = vec![Gpu::default()];
        idle.frame_rate = None;
        idle.fans.iter_mut().for_each(|fan| fan.speed = None);
        for (font, _, title) in Font::ALL {
            for (temperature, _, _) in TemperatureUnit::ALL {
                let all: Vec<_> = Section::ALL.iter().map(|section| section.0).collect();
                let largest = Look { size: Size::Largest, weight: Weight::Bold, ..look(all.clone()) };
                let single = all.iter().map(|section| look(vec![*section]));
                let percent = Look { video_memory: VideoMemoryUnit::Percent, ..look(all.clone()) };
                let looks: Vec<_> = single.chain([look(all.clone()), largest, percent]).collect();
                let designs = Design::ALL.iter().flat_map(|design| looks.iter().map(|look| Look { design: design.0, ..look.clone() }));
                for look in designs {
                    let look = Look { graph: Graph::Off, font: *font, temperature: *temperature, ..look };
                    let width = |readings: &Readings| artist.display(readings, &look, &formatter, 1.0, true, false).unwrap().width;
                    assert_eq!(
                        width(&idle),
                        width(&readings(None)),
                        "{title}, {temperature:?}, {:?}, {:?}, {:?}",
                        look.design,
                        look.size,
                        look.sections
                    );
                }
            }
        }
    }
}
