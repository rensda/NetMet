//! German and English. The German texts stand in the code, and a table that NetMet for the Mac uses as well has the English ones.

use crate::look::Choice;
use std::cell::Cell;
use std::collections::HashMap;
use std::fmt::Display;
use std::sync::LazyLock;
use windows::Win32::Globalization::GetUserDefaultUILanguage;

const TABLE: &str = include_str!("../../Sources/NetMetCore/English.txt");

static ENGLISH: LazyLock<HashMap<&str, &str>> = LazyLock::new(|| entries().collect());

fn entries() -> impl Iterator<Item = (&'static str, &'static str)> {
    TABLE.lines().filter(|line| !line.starts_with('#')).filter_map(|line| line.split_once(" = "))
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Language {
    /// As Windows itself: German, or English for everyone else.
    Automatic,
    German,
    English,
}

impl Choice for Language {
    const KEY: &'static str = "language";
    /// The languages have their own names in both of them.
    const ALL: &'static [(Self, &'static str, &'static str)] =
        &[(Self::Automatic, "automatic", "Automatisch"), (Self::German, "german", "Deutsch"), (Self::English, "english", "English")];
}

thread_local! {
    /// All texts come from the main thread. Tests have threads of their own, which start in German.
    static IS_ENGLISH: Cell<bool> = const { Cell::new(false) };
}

impl Language {
    pub fn apply(self) {
        IS_ENGLISH.set(match self {
            // SAFETY: Plain call without arguments.
            Self::Automatic => !is_german(unsafe { GetUserDefaultUILanguage() }),
            Self::German => false,
            Self::English => true,
        });
    }
}

/// Of any country. The lower ten bits are the language.
fn is_german(language: u16) -> bool {
    const LANG_GERMAN: u16 = 0x07;
    language & 0x3FF == LANG_GERMAN
}

pub fn is_english() -> bool {
    IS_ENGLISH.get()
}

/// A text in the chosen language. What is not in the table stays as it is, also a text that is already English.
pub fn tr(german: &str) -> &str {
    if is_english() { ENGLISH.get(german).copied().unwrap_or(german) } else { german }
}

/// The same with a value for each "{}".
pub fn fill(german: &str, values: &[&dyn Display]) -> String {
    let mut values = values.iter();
    let mut parts = tr(german).split("{}");
    let first = parts.next().unwrap_or_default().to_string();
    parts.fold(first, |text, part| match values.next() {
        Some(value) => format!("{text}{value}{part}"),
        None => text + part,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn texts_come_in_the_chosen_language() {
        assert_eq!((tr("Netzwerk"), fill("{} und {}", &[&"{}", &1])), ("Netzwerk", "{} und 1".into()));
        Language::English.apply();
        assert_eq!((tr("Netzwerk"), fill("{} und {}", &[&"{}", &1])), ("Network", "{} and 1".into()));
        assert_eq!((tr("Ethernet"), tr("Network")), ("Ethernet", "Network"));
        Language::German.apply();
        assert_eq!(tr("Netzwerk"), "Netzwerk");
    }

    #[test]
    fn german_is_known_from_every_country() {
        assert!([0x0407, 0x0807, 0x0C07].into_iter().all(is_german), "Germany, Switzerland and Austria");
        assert!(![0x0409, 0x0413, 0x040C].into_iter().any(is_german), "English, Dutch and French");
    }

    #[test]
    fn the_table_is_complete() {
        for line in TABLE.lines().filter(|line| !line.is_empty() && !line.starts_with('#')) {
            let (german, english) = line.split_once(" = ").unwrap_or_else(|| panic!("no translation: {line}"));
            assert_eq!(german.matches("{}").count(), english.matches("{}").count(), "{line}");
            assert!(!english.trim().is_empty() && german == german.trim() && english == english.trim(), "{line}");
            // So it does no harm to translate a text twice.
            assert!(ENGLISH.get(english).is_none_or(|other| *other == english), "{line}");
        }
        assert_eq!(entries().count(), ENGLISH.len(), "a text is there twice");
    }
}
