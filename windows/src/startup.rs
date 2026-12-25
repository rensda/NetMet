//! Starting NetMet when the user signs in.

use crate::look::SETTINGS;
use windows_registry::CURRENT_USER;

const RUN: &str = r"Software\Microsoft\Windows\CurrentVersion\Run";
/// Where Windows remembers what was switched off in the Task Manager or in the settings.
const APPROVED: &str = r"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run";
const NAME: &str = "NetMet";
const WANTED: &str = "startAtLogin";

#[derive(Clone, Copy, PartialEq)]
pub enum Status {
    Off,
    On,
    /// Switched off in Windows. Only the user can switch it back on there.
    Blocked,
}

pub fn status() -> Status {
    let blocked = CURRENT_USER.open(APPROVED).and_then(|key| key.get_value(NAME)).is_ok_and(|value| is_blocked(&value));
    match CURRENT_USER.open(RUN).and_then(|key| key.get_string(NAME)) {
        Err(_) => Status::Off,
        Ok(_) if blocked => Status::Blocked,
        Ok(_) => Status::On,
    }
}

/// An odd first byte means switched off.
fn is_blocked(value: &[u8]) -> bool {
    value.first().is_some_and(|byte| byte % 2 == 1)
}

/// On by default, but only for an installed NetMet: other copies usually get moved or deleted.
/// The entry is written again on every start in case it points to an old place.
pub fn register_if_wanted() {
    let flag = |name| CURRENT_USER.open(SETTINGS).and_then(|key| key.get_u32(name)).ok();
    if flag("Installed") == Some(1) && flag(WANTED) != Some(0) {
        let _ = set(true);
    }
}

pub fn choose(on: bool) -> windows_registry::Result<()> {
    set(on)?;
    CURRENT_USER.create(SETTINGS)?.set_u32(WANTED, on.into())
}

fn set(on: bool) -> windows_registry::Result<()> {
    let key = CURRENT_USER.create(RUN)?;
    if on {
        let exe = std::env::current_exe().unwrap_or_default();
        key.set_string(NAME, format!("\"{}\"", exe.display()))
    } else {
        key.remove_value(NAME)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_odd_first_byte_means_switched_off() {
        assert!(is_blocked(&[3, 0, 0, 0]));
        assert!(!is_blocked(&[2, 0, 0, 0]));
        assert!(!is_blocked(&[]));
    }
}
