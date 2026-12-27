//! Paints the marks of a scene.

use super::scene::*;
use crate::canvas::Dash;
use crate::draw::{Artist, Image, Style, rect};
use crate::icons::Segment;
use crate::look::{Design, Font, Weight};
use std::cell::RefCell;
use std::collections::HashMap;
use windows::Win32::Graphics::Direct2D::Common::*;
use windows::Win32::Graphics::Direct2D::*;
use windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT_B8G8R8A8_UNORM;
use windows::core::Result;
use windows_numerics::Vector2;

/// How far a halo reaches around the letters.
const HALO: f32 = 2.5;

fn style(bold: bool) -> Style {
    Style { font: Font::System, weight: if bold { Weight::Semibold } else { Weight::Standard }, symbol: 0.0 }
}

/// Knows how wide texts are. There are few different ones, and most of them stay.
#[derive(Default)]
pub struct Ruler(RefCell<HashMap<(String, u32, bool), f32>>);

impl Ruler {
    pub fn width(&self, artist: &Artist, text: &str, size: f32, bold: bool) -> f32 {
        const CAPACITY: usize = 1000;
        let key = (text.to_string(), size.to_bits(), bold);
        if let Some(width) = self.0.borrow().get(&key) {
            return *width;
        }
        let width = artist.text_layout(text, style(bold), size).map_or(0.0, |(_, width, _)| width);
        let mut known = self.0.borrow_mut();
        if known.len() >= CAPACITY {
            known.clear();
        }
        known.insert(key, width);
        width
    }
}

/// The images inside of the panel, all drawn beforehand.
pub struct Pictures<'a> {
    pub designs: &'a mut [(Design, Image)],
    pub overlay: Option<&'a mut Image>,
}

/// `scale` is the number of pixels per unit.
pub fn paint(artist: &Artist, scene: &Scene, (width, height): (f32, f32), scale: f32, mut pictures: Pictures) -> Result<Image> {
    artist.image(width, height, scale, || {
        let painter = Painter { artist, scale };
        for mark in &scene.marks {
            painter.mark(mark, &mut pictures)?;
        }
        Ok(())
    })
}

struct Painter<'a> {
    artist: &'a Artist,
    scale: f32,
}

impl Painter<'_> {
    /// The closest place between two pixels.
    fn snap(&self, value: f32) -> f32 {
        (value * self.scale).round() / self.scale
    }

    /// The same for all edges. Lines never vanish.
    fn snapped(&self, area: &Area) -> Area {
        let (left, top) = (self.snap(area.left), self.snap(area.top));
        let pixel = 1.0 / self.scale;
        // Thin lines keep the same width everywhere.
        let end = |start: f32, end: f32, length: f32| {
            if length <= 3.0 { start + self.snap(length).max(pixel) } else { self.snap(end).max(start + pixel) }
        };
        Area { left, top, right: end(left, area.right, area.width()), bottom: end(top, area.bottom, area.height()) }
    }

    fn mark(&self, mark: &Mark, pictures: &mut Pictures) -> Result<()> {
        let (artist, target) = (self.artist, &self.artist.target);
        // SAFETY of all blocks: drawing calls between BeginDraw and EndDraw with valid arguments.
        match mark {
            Mark::Block { area, radius, color, alpha } if *radius == 0.0 => {
                let area = self.snapped(area);
                unsafe { target.FillRectangle(&area.rect(), &artist.brush(*color, *alpha)?) };
            }
            Mark::Block { area, radius, color, alpha } => artist.block(self.snapped(area).rect(), *radius, *color, *alpha)?,
            Mark::Frame { area, radius, width, color, alpha } => {
                let width = self.snap(*width).max(1.0 / self.scale);
                let inside = self.snapped(area).grown(-width / 2.0);
                let radius = (radius - width / 2.0).max(0.0);
                let shape = D2D1_ROUNDED_RECT { rect: inside.rect(), radiusX: radius, radiusY: radius };
                unsafe { target.DrawRoundedRectangle(&shape, &artist.brush(*color, *alpha)?, width, None) };
            }
            Mark::Shadow { area, radius, offset, blur, alpha } => self.shadow(area, *radius, *offset, *blur, *alpha)?,
            Mark::Text { text, size, bold, place, color, alpha, halo } => {
                let (layout, ..) = artist.text_layout(text, style(*bold), *size)?;
                let mut line = [Default::default()];
                let mut count = 0;
                unsafe { layout.GetLineMetrics(Some(&mut line), &mut count)? };
                let draw = |dx: f32, dy: f32, color: u32, alpha: f32| -> Result<()> {
                    let origin = Vector2 { x: place.0 + dx, y: place.1 - line[0].baseline + dy };
                    unsafe { target.DrawTextLayout(origin, &layout, &artist.brush(color, alpha)?, D2D1_DRAW_TEXT_OPTIONS_NONE) };
                    Ok(())
                };
                if let Some(halo) = halo {
                    for radius in [HALO, HALO / 2.0] {
                        for step in 0..12 {
                            let angle = step as f32 * std::f32::consts::TAU / 12.0;
                            draw(radius * angle.cos(), radius * angle.sin(), *halo, 1.0)?;
                        }
                    }
                }
                draw(0.0, 0.0, *color, *alpha)?;
            }
            Mark::Icon { icon, set, size, place, color, alpha } => artist.icon(icon.layers(*set), *size, *place, *color, *alpha)?,
            Mark::Dot { middle, radius, color, ring, alpha } => {
                let circle = |radius: f32| D2D1_ELLIPSE { point: Vector2 { x: middle.0, y: middle.1 }, radiusX: radius, radiusY: radius };
                if let Some((width, color)) = ring {
                    unsafe { target.FillEllipse(&circle(radius + width), &artist.brush(*color, *alpha)?) };
                }
                unsafe { target.FillEllipse(&circle(*radius), &artist.brush(*color, *alpha)?) };
            }
            Mark::Halves { middle: (x, y), radius, colors, alpha } => {
                // The first color is on the upper left side of the line from the lower left to the upper right.
                let point = |degrees: f32| {
                    let angle = degrees.to_radians();
                    (x + radius * angle.cos(), y + radius * angle.sin())
                };
                let half = |start: u32| {
                    let mut outline = line((0..=36).map(|step| point((start + step * 5) as f32)));
                    outline.push(Segment::Close);
                    outline
                };
                if colors.0 == colors.1 {
                    // Two halves would leave a fine line between them.
                    let circle = D2D1_ELLIPSE { point: Vector2 { x: *x, y: *y }, radiusX: *radius, radiusY: *radius };
                    unsafe { target.FillEllipse(&circle, &artist.brush(colors.0, *alpha)?) };
                } else {
                    artist.fill(&half(135), colors.0, *alpha)?;
                    artist.fill(&half(315), colors.1, *alpha)?;
                }
            }
            Mark::Curve { points, width, dash, color, alpha } => {
                // A line without a slope looks sharper and keeps its full strength on whole pixels.
                let is_flat = points.iter().all(|point| point.1 == points[0].1) && *dash == Dash::None && points.len() == 2;
                let points = points.iter().map(|(x, y)| (*x, if is_flat { self.snap(*y) } else { *y }));
                artist.stroke_dashed(&line(points), *color, *alpha, *width, dash)?;
            }
            Mark::Shape { points, color, alpha } => {
                let outline: Vec<_> = line(points.iter().copied()).into_iter().chain([Segment::Close]).collect();
                artist.fill(&outline, *color, *alpha)?;
            }
            Mark::Picture { picture, area, alpha } => {
                let image = match picture {
                    Picture::Design(design) => pictures.designs.iter_mut().find(|image| image.0 == *design).map(|image| &mut image.1),
                    Picture::Overlay => pictures.overlay.as_deref_mut(),
                };
                if let Some(image) = image {
                    self.picture(image, area, *alpha)?;
                }
            }
            Mark::Clip(area) => unsafe { target.PushAxisAlignedClip(&self.snapped(area).rect(), D2D1_ANTIALIAS_MODE_ALIASED) },
            Mark::Unclip => unsafe { target.PopAxisAlignedClip() },
        }
        Ok(())
    }

    /// Direct2D blurs only with the graphics card. Many faint layers on top of each other look the same.
    fn shadow(&self, area: &Area, radius: f32, offset: f32, blur: f32, alpha: f32) -> Result<()> {
        const STEPS: i32 = 24;
        let area = Area { top: area.top + offset, bottom: area.bottom + offset, ..*area };
        let mut above = 0.0;
        for step in 0..STEPS {
            // From outside to inside, `reach` is the distance to the edge, and the blur is a normal distribution.
            let reach = blur * (1.0 - 2.0 * (step as f32 + 0.5) / STEPS as f32);
            let wanted = alpha / (1.0 + (reach * 3.4 / blur).exp());
            let layer = (wanted - above) / (1.0 - above);
            above = wanted;
            let area = area.grown(reach);
            if !area.is_empty() {
                self.artist.block(area.rect(), (radius + reach).max(1.0), 0, layer)?;
            }
        }
        Ok(())
    }

    /// In the middle of the area, on whole pixels. Larger ones shrink.
    fn picture(&self, image: &mut Image, area: &Area, alpha: f32) -> Result<()> {
        let size = D2D_SIZE_U { width: image.width as u32, height: image.height as u32 };
        let (width, height) = (image.width as f32 / self.scale, image.height as f32 / self.scale);
        let factor = ((area.width() - 8.0) / width).min(area.height() / height).min(1.0);
        let (width, height) = (width * factor, height * factor);
        let (x, y) = area.middle();
        let (left, top) = (self.snap(x - width / 2.0), self.snap(y - height / 2.0));
        let properties = D2D1_BITMAP_PROPERTIES {
            pixelFormat: D2D1_PIXEL_FORMAT { format: DXGI_FORMAT_B8G8R8A8_UNORM, alphaMode: D2D1_ALPHA_MODE_PREMULTIPLIED },
            dpiX: 96.0,
            dpiY: 96.0,
        };
        // SAFETY: The pixels are as many as the size says. Drawing call between BeginDraw and EndDraw.
        unsafe {
            let pixels = image.pixels();
            let bitmap = self.artist.target.CreateBitmap(size, Some(pixels.as_ptr().cast()), size.width * 4, &properties)?;
            let place = rect(left, top, left + width, top + height);
            self.artist.target.DrawBitmap(&bitmap, Some(&place), alpha, D2D1_BITMAP_INTERPOLATION_MODE_LINEAR, None);
        }
        Ok(())
    }
}

fn line(points: impl Iterator<Item = (f32, f32)>) -> Vec<Segment> {
    points.enumerate().map(|(index, point)| if index == 0 { Segment::Move(point) } else { Segment::Line(point) }).collect()
}

impl Area {
    fn rect(&self) -> D2D_RECT_F {
        rect(self.left, self.top, self.right, self.bottom)
    }
}
