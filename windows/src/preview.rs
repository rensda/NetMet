//! Small examples of all designs for the menu.

use crate::draw::{Artist, Image, Loads, Readings};
use crate::look::{Choice, Design, Look, Section};
use crate::measure::{Formatter, Rate, RateHistory};
use windows::core::Result;

/// Made up, so that every design has something to show, even right after the start.
fn example() -> Readings {
    let mut history = RateHistory::new(1.0);
    let mut loads = Loads::default();
    for index in 0..RateHistory::CAPACITY {
        let x = index as f64;
        history.push(Rate { download: 1_500_000.0 * (1.2 + (x / 6.0).sin()), upload: 500_000.0 * (1.2 + (x / 9.0).cos()) });
        loads.cpu.push(Some(0.45 + 0.2 * (x / 5.0).sin()));
    }
    Readings {
        history,
        disk: RateHistory::new(1.0),
        has_disk: false,
        cpu: Some(0.6),
        memory: None,
        gpus: Vec::new(),
        has_gpu_temperature: false,
        sensors: None,
        power: None,
        loads,
    }
}

/// Kept free on the left for the check mark, in units of 1/96 inch.
const MARK_WIDTH: f32 = 20.0;

impl Artist {
    /// One image for each design in the order of the menu, with the fonts, colors and icons of `look`.
    /// All are equally wide, so that the titles next to them line up. The design in use has a check mark,
    /// because Windows does not show its own next to an image.
    pub fn previews(&self, look: &Look, formatter: &Formatter, scale: f32, dark: bool) -> Result<Vec<Image>> {
        let readings = example();
        let draw = |design| {
            let look = Look { design, sections: vec![Section::Network, Section::Cpu], ..look.clone() };
            self.display(&readings, &look, formatter, scale, dark, false)
        };
        let images = Design::ALL.iter().map(|design| draw(design.0)).collect::<Result<Vec<_>>>()?;
        let left = (MARK_WIDTH * scale).round() as i32;
        let width = left + images.iter().map(|image| image.width).max().unwrap_or(0);
        let with_mark = |(mut image, (design, _, _)): (Image, &(Design, _, _))| {
            let mut wide = Image::new(width, image.height)?;
            wide.place(&mut image, left, 0);
            if *design == look.design {
                let mut mark = self.check_mark(scale, dark)?;
                let top = (wide.height - mark.height) / 2;
                wide.place(&mut mark, 0, top);
            }
            Ok(wide)
        };
        images.into_iter().zip(Design::ALL).map(with_mark).collect()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::draw::tests::look;
    use crate::look::{Colors, Font, Graph, Layout, Size, Weight};

    fn formatter() -> Formatter {
        Formatter { decimal: ",".into() }
    }

    #[test]
    fn every_design_has_a_preview_of_the_same_width() {
        let artist = Artist::new().unwrap();
        let standard = look(vec![Section::Power]);
        let largest = Look { size: Size::Largest, weight: Weight::Bold, font: Font::Verdana, ..standard.clone() };
        let combined = Look { layout: Layout::Combined, graph: Graph::Mirrored, colors: Colors::TealPink, ..standard.clone() };
        for look in [standard, largest, combined] {
            for scale in [1.0, 1.25, 2.0] {
                let mut images = artist.previews(&look, &formatter(), scale, true).unwrap();
                assert_eq!(images.len(), Design::ALL.len());
                let width = images[0].width;
                for (image, (design, _, _)) in images.iter_mut().zip(Design::ALL) {
                    let height = image.height as usize;
                    assert_eq!(image.width, width, "{design:?}");
                    let pixels = image.pixels();
                    assert_eq!(pixels.len(), width as usize * height);
                    assert!(pixels.iter().any(|pixel| pixel >> 24 == 255), "nothing drawn: {design:?}");
                    // The design is complete if its right edge, or the space added there, is empty or just background.
                    let is_clear = |x: usize| (0..height).all(|y| pixels[y * width as usize + x] >> 24 < 128);
                    assert!(is_clear(0) && is_clear(width as usize - 1), "cut off: {design:?}");
                }
            }
        }
    }

    #[test]
    fn only_the_design_in_use_has_a_check_mark() {
        let artist = Artist::new().unwrap();
        for (current, _, _) in Design::ALL {
            let look = Look { design: *current, ..look(Vec::new()) };
            for (mut image, (design, _, _)) in artist.previews(&look, &formatter(), 1.0, true).unwrap().into_iter().zip(Design::ALL) {
                let width = image.width as usize;
                let is_marked = image.pixels().chunks_exact(width).any(|row| row[..MARK_WIDTH as usize].iter().any(|pixel| *pixel != 0));
                assert_eq!(is_marked, design == current, "{design:?}");
            }
        }
    }

    /// Whatever the display shows, the previews show the same values.
    #[test]
    fn previews_do_not_depend_on_the_sections() {
        let artist = Artist::new().unwrap();
        let pixels = |sections| {
            let mut images = artist.previews(&look(sections), &formatter(), 1.0, false).unwrap();
            images.iter_mut().map(|image| image.pixels().to_vec()).collect::<Vec<_>>()
        };
        assert!(pixels(vec![Section::Power]) == pixels(vec![Section::Network, Section::Disk]));
    }

    /// With NETMET_PREVIEWS_FILE set, saves the previews on dark and light as a BMP.
    #[test]
    fn previews_can_be_saved() {
        let Ok(file) = std::env::var("NETMET_PREVIEWS_FILE") else { return };
        let artist = Artist::new().unwrap();
        let mut canvas = Vec::new();
        let mut width = 0;
        for (dark, background) in [(true, 0x2C), (false, 0xF9)] {
            for mut image in artist.previews(&look(Vec::new()), &formatter(), 2.0, dark).unwrap() {
                width = image.width;
                canvas.extend(image.pixels().iter().map(|pixel| {
                    let blend = |shift: u32| (pixel >> shift & 0xFF) + background * (255 - (pixel >> 24)) / 255;
                    blend(16) << 16 | blend(8) << 8 | blend(0)
                }));
            }
        }
        let (size, height) = (canvas.len() as u32 * 4, canvas.len() as i32 / width);
        let mut data = b"BM".to_vec();
        for value in [size + 54, 0, 54, 40, width as u32, -height as u32, 0x0020_0001, 0, size, 0, 0, 0, 0] {
            data.extend(value.to_le_bytes());
        }
        canvas.iter().for_each(|pixel| data.extend(pixel.to_le_bytes()));
        std::fs::write(file, data).unwrap();
    }
}
