//! The parts of the display that the mouse can drag to another place.

use crate::draw::Image;
use crate::look::List;

const ORDER: &str = "segmentOrder";

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Segment {
    Network,
    Disk,
    Cpu,
    Gpu,
    Memory,
    /// Only the design with text has a column for the temperatures of CPU, GPU and memory.
    Temperature,
    Board,
    Fans,
    Power,
    FrameRate,
}

impl Segment {
    /// In the order they have until the user changes it.
    const ALL: [(Self, &'static str); 10] = [
        (Self::Network, "network"),
        (Self::Disk, "disk"),
        (Self::Cpu, "cpu"),
        (Self::Gpu, "gpu"),
        (Self::Memory, "memory"),
        (Self::Temperature, "temperature"),
        (Self::Board, "board"),
        (Self::Fans, "fans"),
        (Self::Power, "power"),
        (Self::FrameRate, "frameRate"),
    ];
}

/// The order chosen by the user, with all segments. None leaves everything where the design puts it.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Order(Option<Vec<Segment>>);

impl Order {
    pub fn load() -> Self {
        Self::parse(&List::load(ORDER).0)
    }

    fn parse(names: &[String]) -> Self {
        let mut order = Vec::new();
        for name in names {
            if let Some((segment, _)) = Segment::ALL.iter().find(|segment| segment.1 == name)
                && !order.contains(segment)
            {
                order.push(*segment);
            }
        }
        // A newer version may know more segments than the one that stored the order.
        Self((!order.is_empty()).then(|| complete(order, &Segment::ALL.map(|segment| segment.0))))
    }

    pub fn save(&self) {
        let name = |segment: &Segment| Segment::ALL.iter().find(|other| other.0 == *segment).map(|other| other.1.to_string());
        List(self.0.iter().flatten().filter_map(name).collect()).save(ORDER);
    }

    pub fn is_chosen(&self) -> bool {
        self.0.is_some()
    }

    /// Something with several segments goes where the first of them belongs.
    pub fn sort<T>(&self, groups: &mut [T], segments: impl Fn(&T) -> &[Segment]) {
        if let Some(order) = &self.0 {
            groups.sort_by_key(|group| order.iter().position(|segment| segments(group).contains(segment)));
        }
    }

    /// These segments in this order.
    pub fn sorted(&self, mut segments: Vec<Segment>) -> Vec<Segment> {
        let all = Segment::ALL.map(|segment| segment.0);
        let order = self.0.as_deref().unwrap_or(&all);
        segments.sort_by_key(|segment| order.iter().position(|other| other == segment));
        segments
    }

    /// For tests: these segments first, then the others.
    #[cfg(test)]
    pub fn starting_with(segments: &[Segment]) -> Self {
        let others = Segment::ALL.iter().map(|segment| segment.0).filter(|segment| !segments.contains(segment));
        Self(Some(segments.iter().copied().chain(others).collect()))
    }

    /// The order after one of these single segments has moved to the place of another one. All others stay where they are.
    pub fn with_moved(&self, shown: &[Segment], from: usize, to: usize) -> Self {
        let mut order = self.0.clone().unwrap_or(Segment::ALL.map(|segment| segment.0).to_vec());
        if from != to {
            order.retain(|segment| *segment != shown[from]);
            let place = order.iter().position(|segment| *segment == shown[to]).unwrap_or(order.len());
            order.insert(if to > from { (place + 1).min(order.len()) } else { place }, shown[from]);
        }
        Self(Some(order))
    }

    /// The order after one of the shown groups has moved to the place of another one.
    fn moved(&self, slots: &[Slot], from: usize, to: usize) -> Self {
        let mut groups: Vec<_> = slots.iter().map(|slot| &slot.segments).collect();
        let group = groups.remove(from);
        groups.insert(to, group);
        let before = self.0.clone().unwrap_or(Segment::ALL.map(|segment| segment.0).to_vec());
        Self(Some(complete(groups.into_iter().flatten().copied().collect(), &before)))
    }
}

/// Adds what is missing in `order`, each behind the segment that it follows in `before`.
fn complete(mut order: Vec<Segment>, before: &[Segment]) -> Vec<Segment> {
    for (index, segment) in before.iter().enumerate() {
        if !order.contains(segment) {
            let previous = index.checked_sub(1).and_then(|index| order.iter().position(|other| *other == before[index]));
            order.insert(previous.map_or(0, |previous| previous + 1), *segment);
        }
    }
    order
}

/// Where a group stands in an image, in pixels.
#[derive(Clone, Debug)]
pub struct Slot {
    pub segments: Vec<Segment>,
    pub left: i32,
    pub right: i32,
}

impl Slot {
    pub fn new(segments: &[Segment], left: f32, width: f32, scale: f32) -> Self {
        Self { segments: segments.to_vec(), left: (left * scale).round() as i32, right: ((left + width) * scale).round() as i32 }
    }
}

/// The place where a dragged group is closest to `left`, where the mouse holds its left edge. It only depends on the
/// mouse and the widths, so groups of different widths do not jump back and forth.
fn target(slots: &[Slot], dragged: usize, left: i32) -> usize {
    let gap = slots.get(1).map_or(0, |second| second.left - slots[0].right);
    let mut start = slots[0].left;
    let mut starts = vec![start];
    for (_, slot) in slots.iter().enumerate().filter(|(index, _)| *index != dragged) {
        start += slot.right - slot.left + gap;
        starts.push(start);
    }
    (0..starts.len()).min_by_key(|index| (starts[*index] - left).abs()).unwrap_or(dragged)
}

/// The left mouse button is down on the display.
pub struct Drag {
    segment: Segment,
    /// Where the mouse was at first, and how far that is from the left edge of the group.
    start: i32,
    grip: i32,
    has_moved: bool,
    /// Comes back if Windows interrupts the drag.
    pub before: Order,
}

impl Drag {
    /// None if there is nothing to rearrange.
    pub fn new(slots: &[Slot], x: i32, order: &Order) -> Option<Self> {
        let distance = |slot: &&Slot| (slot.left - x).max(x - slot.right).max(0);
        let slot = slots.iter().min_by_key(distance).filter(|_| slots.len() > 1)?;
        Some(Self { segment: *slot.segments.first()?, start: x, grip: x - slot.left, has_moved: false, before: order.clone() })
    }

    /// False while it may still become a click.
    pub fn has_moved(&self) -> bool {
        self.has_moved
    }

    fn slot(&self, slots: &[Slot]) -> Option<usize> {
        slots.iter().position(|slot| slot.segments.contains(&self.segment))
    }

    /// Follows the mouse. Returns whether the display has to be drawn again. `threshold` is how far a click may slip.
    pub fn follow(&mut self, x: i32, slots: &[Slot], order: &mut Order, threshold: i32) -> bool {
        let begins = !self.has_moved && (x - self.start).abs() >= threshold;
        self.has_moved |= begins;
        let Some(from) = self.slot(slots).filter(|_| self.has_moved) else { return begins };
        let to = target(slots, from, x - self.grip);
        if from != to {
            *order = order.moved(slots, from, to);
        }
        begins || from != to
    }

    /// Fades everything but the dragged group.
    pub fn highlight(&self, image: &mut Image) {
        let Some(slot) = self.slot(&image.slots).filter(|_| self.has_moved) else { return };
        let bright = image.slots[slot].left as usize..image.slots[slot].right as usize;
        let width = image.width as usize;
        for row in image.pixels().chunks_exact_mut(width) {
            for (_, pixel) in row.iter_mut().enumerate().filter(|(x, _)| !bright.contains(x)) {
                *pixel = faded(*pixel);
            }
        }
    }
}

/// The colors are already multiplied with the opacity, so all four channels shrink alike.
fn faded(pixel: u32) -> u32 {
    [0, 8, 16, 24].iter().map(|shift| ((pixel >> shift & 0xFF) * 45 / 100) << shift).sum()
}

#[cfg(test)]
mod tests {
    use super::Segment::*;
    use super::*;

    /// Groups of these widths, 10 pixels apart.
    fn slots(groups: &[(&[Segment], i32)]) -> Vec<Slot> {
        let mut left = 4;
        let mut slots = Vec::new();
        for (segments, width) in groups {
            slots.push(Slot { segments: segments.to_vec(), left, right: left + width });
            left += width + 10;
        }
        slots
    }

    fn names(names: &[&str]) -> Vec<String> {
        names.iter().map(|name| name.to_string()).collect()
    }

    /// The groups in their order.
    fn sorted(order: &Order, groups: &[&[Segment]]) -> Vec<Vec<Segment>> {
        let mut groups: Vec<_> = groups.iter().map(|group| group.to_vec()).collect();
        order.sort(&mut groups, |group| group);
        groups
    }

    #[test]
    fn without_a_choice_everything_stays() {
        let groups: [&[Segment]; 3] = [&[Cpu, Memory], &[Gpu], &[Network]];
        assert_eq!(sorted(&Order::parse(&[]), &groups), groups);
        assert_eq!(Order::parse(&names(&["unknown"])), Order::default());
    }

    #[test]
    fn stored_names_may_be_unknown_repeated_or_missing() {
        let order = Order::parse(&names(&["cpu", "future", "memory", "cpu", "network"]));
        assert_eq!(order.0.unwrap(), [Cpu, Gpu, Memory, Temperature, Board, Fans, Power, FrameRate, Network, Disk]);
    }

    #[test]
    fn a_moved_group_takes_its_segments_along_and_hidden_ones_keep_their_neighbor() {
        let shown = slots(&[(&[Network], 100), (&[Cpu, Memory], 50), (&[Power], 40)]);
        let order = Order::default().moved(&shown, 1, 0);
        assert_eq!(order.0.as_ref().unwrap(), &[Cpu, Gpu, Memory, Temperature, Board, Fans, Network, Disk, Power, FrameRate]);
        assert_eq!(sorted(&order, &[&[Network], &[Memory], &[Power], &[Cpu]]), [[Cpu], [Memory], [Network], [Power]]);
        let shown = slots(&[(&[Disk], 100), (&[Power], 40)]);
        assert_eq!(
            Order::default().moved(&shown, 0, 1).0.unwrap(),
            [Network, Power, FrameRate, Disk, Cpu, Gpu, Memory, Temperature, Board, Fans]
        );
    }

    #[test]
    fn a_moved_tab_leaves_everything_else_in_place() {
        let shown = [Network, Disk, Cpu, Memory];
        let order = Order::default().with_moved(&shown, 2, 0);
        assert_eq!(order.0.as_ref().unwrap(), &[Cpu, Network, Disk, Gpu, Memory, Temperature, Board, Fans, Power, FrameRate]);
        let order = order.with_moved(&[Cpu, Network, Disk, Memory], 0, 3);
        assert_eq!(order.0.as_ref().unwrap(), &[Network, Disk, Gpu, Memory, Cpu, Temperature, Board, Fans, Power, FrameRate]);
        assert_eq!(order.with_moved(&shown, 1, 1), order);
    }

    #[test]
    fn the_target_is_where_the_group_fits_best() {
        let shown = slots(&[(&[Network], 100), (&[Cpu], 30), (&[Memory], 30)]);
        // The network group would start at 4, 44 or 84.
        for (left, place) in [(-500, 0), (4, 0), (23, 0), (25, 1), (63, 1), (65, 2), (900, 2)] {
            assert_eq!(target(&shown, 0, left), place, "{left}");
        }
    }

    #[test]
    fn groups_do_not_jump_back_and_forth() {
        let widths = |segment: &[Segment]| if segment == [Network] { 100 } else { 30 };
        let groups: [&[Segment]; 3] = [&[Network], &[Cpu], &[Memory]];
        let place = |order: &Order| slots(&sorted(order, &groups).iter().map(|group| (&group[..], widths(group))).collect::<Vec<_>>());
        for (grabbed, target) in [(20, 200), (120, 10), (160, 5)] {
            let mut order = Order::default();
            let mut drag = Drag::new(&place(&order), grabbed, &order).unwrap();
            let mut changes = 0;
            for step in 0..=100 {
                let x = grabbed + (target - grabbed) * step / 100;
                let before = order.clone();
                drag.follow(x, &place(&order), &mut order, 4);
                changes += (order != before) as usize;
                // The same mouse position again changes nothing.
                assert!(!drag.follow(x, &place(&order), &mut order, 4));
            }
            assert!((1..=2).contains(&changes), "{grabbed}: {changes}");
        }
    }

    #[test]
    fn a_click_may_slip_a_little() {
        let shown = slots(&[(&[Network], 100), (&[Cpu], 30)]);
        let mut order = Order::default();
        let mut drag = Drag::new(&shown, 110, &order).unwrap();
        assert!(!drag.follow(107, &shown, &mut order, 4) && !drag.has_moved());
        assert!(drag.follow(20, &shown, &mut order, 4) && drag.has_moved());
        assert_eq!(sorted(&order, &[&[Network], &[Cpu]]), [[Cpu], [Network]]);
        // A single group has nowhere to go.
        assert!(Drag::new(&shown[..1], 10, &order).is_none());
    }

    #[test]
    fn only_the_dragged_group_stays_bright() {
        let mut image = Image::new(4, 2).unwrap();
        image.pixels().fill(0xFF64_C800);
        image.slots = vec![Slot { segments: vec![Network], left: 0, right: 1 }, Slot { segments: vec![Cpu], left: 2, right: 4 }];
        let mut drag = Drag::new(&image.slots, 3, &Order::default()).unwrap();
        drag.highlight(&mut image);
        assert!(image.pixels().iter().all(|pixel| *pixel == 0xFF64_C800), "not dragged yet");
        drag.has_moved = true;
        drag.highlight(&mut image);
        assert_eq!(image.pixels()[4..], [0x722D_5A00, 0x722D_5A00, 0xFF64_C800, 0xFF64_C800]);
    }
}
