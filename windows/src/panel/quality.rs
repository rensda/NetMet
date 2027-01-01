//! How well each network adapter works, in place of the chart of the bandwidth.

use super::builder::Builder;
use super::chart::{self, Plot, Series};
use super::pages::{Facts, MISSING, PAGE_TOP, device_color, peak, short_name, small_curve};
use super::scene::*;
use crate::designs::Device;
use crate::history::{Excerpt, Sample};
use crate::language::{fill, tr};
use crate::links::LinkSample;
use crate::measure::Formatter;
use crate::sources::Adapter;

/// Between two adapters.
const GAP: f32 = 14.0;
/// Between two values of an adapter.
const CELL_GAP: f32 = 16.0;
const HEAD: f32 = 20.0;
/// The lines above and below a curve.
const LINE: f32 = 16.0;
/// The lowest height of an adapter at which its curves still show something.
const LOWEST: f32 = HEAD + 2.0 * LINE + 10.0;
/// Both ends of the scale for the signal, in dBm.
const WEAKEST: f64 = -90.0;
const STRONGEST: f64 = -30.0;

/// For example "0 %", "0,02 %" or "12,5 %". Little is not the same as nothing.
fn share_text(share: f64, formatter: &Formatter) -> String {
    let percent = share * 100.0;
    let text = match percent {
        percent if percent <= 0.0 => return "0 %".into(),
        percent if percent < 0.01 => return format!("< 0{}01 %", formatter.decimal),
        percent if percent < 9.995 => format!("{percent:.2}"),
        percent => format!("{percent:.1}"),
    };
    format!("{} %", text.replace('.', &formatter.decimal))
}

/// For example "12.345".
fn count_text(count: u64, formatter: &Formatter) -> String {
    let digits = count.to_string();
    let separator = if formatter.decimal == "," { '.' } else { ',' };
    let mut text = String::new();
    for (index, digit) in digits.chars().enumerate() {
        if index > 0 && (digits.len() - index).is_multiple_of(3) {
            text.push(separator);
        }
        text.push(digit);
    }
    text
}

fn signal_text(signal: f64) -> String {
    format!("{} dBm", signal_number(signal))
}

fn signal_number(signal: f64) -> String {
    format!("{:.0}", signal).replace('-', "−")
}

/// In bits per second, for example "2,5 Gbit/s".
fn speed_text(bits: u64, formatter: &Formatter) -> String {
    let megabits = bits as f64 / 1e6;
    let (value, unit) = if megabits < 999.95 { (megabits, "Mbit/s") } else { (megabits / 1e3, "Gbit/s") };
    format!("{} {unit}", chart::number((value * 10.0).round() / 10.0, formatter))
}

/// The speed that the adapter and its counterpart have agreed on. Wi-Fi has one for each direction.
fn link_text(adapter: &Adapter, formatter: &Formatter) -> Option<String> {
    let text = |bits| speed_text(bits, formatter);
    Some(match (adapter.receive_speed.map(text), adapter.send_speed.map(text)) {
        (Some(down), Some(up)) if down != up => format!("Link ↓ {down}  ↑ {up}"),
        (Some(speed), _) | (None, Some(speed)) => format!("Link {speed}"),
        (None, None) => return None,
    })
}

/// One value of an adapter.
struct Cell {
    key: &'static str,
    name: &'static str,
    /// What the name means.
    hint: &'static str,
    value: String,
    detail: String,
    series: Series,
}

fn cells(facts: &Facts, adapter: &Adapter, marked: Option<&Sample>) -> Vec<Cell> {
    let Facts { history, formatter, .. } = facts;
    let all = history.link(&adapter.id);
    let shown = match marked {
        Some(sample) => sample.link(&adapter.id).cloned(),
        None => all.clone(),
    };
    let series = |value: &dyn Fn(&LinkSample) -> Option<f64>, lowest: f64| {
        let value = |sample: &Sample| sample.link(&adapter.id).and_then(value);
        Series { width: 1.5, ..Series::new("", history, value, peak(history, value).max(lowest)) }
    };
    let text = |value: Option<String>| value.unwrap_or(MISSING.into());
    let share = |share: f64| share_text(share, formatter);
    let count = |count| count_text(count, formatter);
    let packets = &adapter.packets;
    let mut cells = vec![
        Cell {
            key: "loss",
            name: "Paketverlust",
            hint: "Anteil der Pakete, die der Adapter verworfen hat",
            value: text(shown.as_ref().map(|link| share(link.loss()))),
            detail: format!("↓ {}  ↑ {}", count(packets.received_lost), count(packets.sent_lost)),
            series: series(&|link| Some(link.loss()), 0.01),
        },
        Cell {
            key: "errors",
            name: "Fehler",
            hint: "Pakete, die beschädigt waren oder sich nicht senden ließen",
            value: text(shown.as_ref().map(|link| count(link.errors.into()))),
            detail: format!("↓ {}  ↑ {}", count(packets.received_errors), count(packets.sent_errors)),
            series: series(&|link| Some(link.errors.into()), 5.0),
        },
    ];
    if let Some(wifi) = &adapter.wifi {
        cells.push(Cell {
            key: "repeated",
            name: "Wiederholt",
            hint: "Anteil der WLAN-Pakete, die mehr als einen Versuch brauchten",
            value: text(shown.as_ref().and_then(LinkSample::repetition).map(share)),
            detail: wifi.frames.map_or(tr("nicht gemeldet").into(), |frames| format!("↑ {}", count(frames.repeated))),
            series: series(&LinkSample::repetition, 0.2),
        });
        let signal = match marked {
            Some(_) => shown.as_ref().and_then(|link| link.signal).map(f64::from),
            None => wifi.signal,
        };
        cells.push(Cell {
            key: "signal",
            name: "Signal",
            hint: "Empfangsstärke: je näher an 0, desto besser",
            value: text(signal.map(signal_text)),
            detail: signal_range(history, &adapter.id).unwrap_or_default(),
            series: {
                let place = |signal: f32| (f64::from(signal) - WEAKEST) / (STRONGEST - WEAKEST);
                let value = |sample: &Sample| sample.link(&adapter.id).and_then(|link| link.signal).map(place);
                Series { width: 1.5, ..Series::new("", history, value, 1.0) }
            },
        });
    }
    cells
}

/// The weakest and the strongest signal of the chosen time, for example "−71 bis −55".
fn signal_range(history: &Excerpt, id: &str) -> Option<String> {
    let start = history.now() - history.range.seconds();
    let samples = history.samples.iter().filter(|sample| sample.time >= start);
    let signals: Vec<_> = samples.filter_map(|sample| sample.link(id)?.signal).collect();
    let weakest = signals.iter().copied().reduce(f32::min)?;
    let strongest = signals.iter().copied().reduce(f32::max)?;
    let (weakest, strongest) = (signal_number(weakest.into()), signal_number(strongest.into()));
    Some(if weakest == strongest { fill("immer {}", &[&weakest]) } else { fill("{} bis {}", &[&weakest, &strongest]) })
}

/// A line of small charts for every adapter that counts and is connected.
pub fn charts(b: &mut Builder, facts: &Facts, mouse: Option<(f32, f32)>, bottom: f32) {
    let colors = b.colors;
    let Facts { history, formatter, .. } = facts;
    let area = Area { left: b.left, top: PAGE_TOP + 52.0, right: b.right, bottom };
    let mut adapters: Vec<_> =
        facts.adapters.iter().filter(|adapter| adapter.is_connected && !facts.hidden_adapters.contains(&adapter.id)).collect();
    adapters.sort_by_key(|adapter| adapter.name.to_lowercase());
    if adapters.is_empty() {
        let nothing = tr("Kein Netzwerkadapter verbunden");
        b.centered(nothing, NORMAL, false, area, colors.dim);
        b.info("no-link", nothing, area);
        return;
    }
    b.scene.plot = Some(area);
    let room = ((area.height() + GAP) / (LOWEST + GAP)).floor().max(1.0) as usize;
    let missing = adapters.len().saturating_sub(room);
    adapters.truncate(room);

    let height = (area.height() + GAP) / adapters.len() as f32 - GAP;
    let block = |index: usize| Area::new(area.left, area.top + index as f32 * (height + GAP), area.width(), height);
    let places = |index: usize| {
        let block = block(index);
        let count = if adapters[index].wifi.is_some() { 4 } else { 2 };
        let width = (block.width() + CELL_GAP) / count as f32 - CELL_GAP;
        let cell = move |cell: usize| Area {
            top: block.top + HEAD,
            ..Area::new(block.left + cell as f32 * (width + CELL_GAP), block.top, width, height)
        };
        (0..count).map(cell).collect::<Vec<_>>()
    };
    let plot = |cell: &Area| {
        let area = Area { top: cell.top + LINE, bottom: cell.bottom - LINE, ..*cell };
        Plot { area, is_mirrored: false, span: history.range.seconds() }
    };
    let marked = mouse.and_then(|mouse| {
        let plots = (0..adapters.len()).flat_map(places).map(|cell| plot(&cell));
        let plot = plots.into_iter().find(|plot| plot.area.contains(mouse))?;
        Some(&history.samples[chart::nearest(history, &plot, mouse.0)?])
    });

    for (index, adapter) in adapters.iter().enumerate() {
        let Adapter { id, name, description, .. } = *adapter;
        let head = Area { bottom: block(index).top + HEAD, ..block(index) };
        let line = baseline(head.top, 16.0, NORMAL);
        let link = link_text(adapter, formatter);
        let end = link.as_ref().map_or(head.right, |link| b.text_to(link, SMALL, false, (head.right, line), colors.text) - 12.0);
        let shown = fit(name, NORMAL, true, end - head.left, b.measure);
        let right = b.text(&shown, NORMAL, true, (head.left, line), colors.text) + 8.0;
        let detail = short_name(description, name);
        if end - right > 40.0 {
            b.text(&fit(&detail, SMALL, false, end - right, b.measure), SMALL, false, (right, line), colors.dim);
        }
        let spoken = link.map_or(name.clone(), |link| format!("{name}: {link}"));
        b.info(&format!("link:{id}"), &spoken, head).hint = Some(format!("{name} ({description})"));

        for (cell, place) in cells(facts, adapter, marked).iter().zip(places(index)) {
            let line = baseline(place.top, LINE, SMALL);
            let left =
                b.text_to(&cell.value, SMALL, true, (place.right, line), if cell.value == MISSING { colors.dim } else { colors.text });
            b.text(&fit(tr(cell.name), SMALL, false, left - place.left - 4.0, b.measure), SMALL, false, (place.left, line), colors.dim);
            let plot = plot(&place);
            b.frame(plot.area, 0.0, 1.0, colors.grid);
            small_curve(b, history, &plot, &cell.series, device_color(Device::Network, colors), marked);
            let detail = fit(&cell.detail, SMALL, false, place.width(), b.measure);
            b.text(&detail, SMALL, false, (place.left, baseline(place.bottom - LINE + 1.0, LINE, SMALL)), colors.dim);
            let key = format!("link:{id}:{}", cell.key);
            let detail = if cell.detail.is_empty() { String::new() } else { format!(", {}", cell.detail) };
            let spoken = format!("{}: {}{detail}", tr(cell.name), cell.value);
            b.info(&key, &spoken, place).hint = Some(tr(cell.hint).into());
        }
    }

    let times = chart::times(history.range);
    let line = area.bottom + 20.0;
    b.text(&times[0], SMALL, false, (area.left, line), colors.dim);
    b.text_to(&times[times.len() - 1], SMALL, false, (area.right, line), colors.dim);
    let middle = match marked {
        Some(sample) => fill("Werte {}", &[&chart::age_text(history.now() - sample.time, history.range, formatter)]),
        None if missing > 0 => fill("{} weitere bei größerem Fenster", &[&missing]),
        None => tr("↓ ↑ Zählerstand insgesamt").into(),
    };
    b.text(&middle, SMALL, false, (area.middle().0 - b.width(&middle, SMALL, false) / 2.0, line), colors.dim);
}

#[cfg(test)]
mod tests {
    use super::*;

    fn german() -> Formatter {
        Formatter { decimal: ",".into() }
    }

    #[test]
    fn few_lost_packets_are_not_none() {
        let texts = [0.0, 0.00001, 0.0002, 0.0999, 0.125, 1.0].map(|share| share_text(share, &german()));
        assert_eq!(texts, ["0 %", "< 0,01 %", "0,02 %", "9,99 %", "12,5 %", "100,0 %"]);
        assert_eq!([0, 999, 1000, 1_234_567].map(|count| count_text(count, &german())), ["0", "999", "1.000", "1.234.567"]);
        assert_eq!(signal_text(-58.4), "−58 dBm");
    }

    #[test]
    fn both_directions_only_if_they_differ() {
        let link = |down, up| link_text(&Adapter { receive_speed: down, send_speed: up, ..Default::default() }, &german());
        assert_eq!(link(Some(2_500_000_000), Some(2_500_000_000)).as_deref(), Some("Link 2,5 Gbit/s"));
        assert_eq!(link(Some(1_000_000_000), None).as_deref(), Some("Link 1 Gbit/s"));
        assert_eq!(link(Some(1_201_000_000), Some(866_700_000)).as_deref(), Some("Link ↓ 1,2 Gbit/s  ↑ 866,7 Mbit/s"));
        assert_eq!(link(None, None), None);
    }
}
