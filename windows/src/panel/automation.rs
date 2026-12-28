//! Tells screen readers and other programs what is on the panel, and lets them use it.

// Names as in Windows.
#![allow(non_upper_case_globals)]

use super::scene::{Act, Element, Role};
use super::window::{FOCUS, Panel, SLIDE, USE, runtime_id};
use crate::with_app;
use std::cell::RefCell;
use windows::Win32::Foundation::*;
use windows::Win32::System::Com::SAFEARRAY;
use windows::Win32::System::Ole::{SafeArrayCreateVector, SafeArrayDestroy, SafeArrayPutElement};
use windows::Win32::System::Variant::{VARIANT, VT_I4};
use windows::Win32::UI::Accessibility::*;
use windows::Win32::UI::WindowsAndMessaging::{GetWindowRect, PostMessageW};
use windows::core::{BOOL, Error, IUnknown, IUnknownImpl, Interface, Result, implement};

/// What WM_GETOBJECT asks for.
pub const ROOT: i32 = -25;

/// The panel itself without a key, else one of its elements. It has no data of its own, because elements come and go.
#[implement(
    IRawElementProviderSimple,
    IRawElementProviderFragment,
    IRawElementProviderFragmentRoot,
    IInvokeProvider,
    IToggleProvider,
    ISelectionItemProvider,
    IRangeValueProvider,
    IExpandCollapseProvider,
    Agile = false
)]
struct Provider {
    /// A number, because the interfaces may in general be used by any thread.
    window: isize,
    key: Option<String>,
}

pub fn has_listeners() -> bool {
    // SAFETY: Plain call without arguments.
    unsafe { UiaClientsAreListening() }.as_bool()
}

pub fn answer(window: HWND, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    let provider: IRawElementProviderSimple = Provider::new(window, None).into();
    // SAFETY: The window belongs to this thread, and the provider is one of ours.
    unsafe { UiaReturnRawElementProvider(window, wparam, lparam, &provider) }
}

/// Lets Windows forget the elements of a window that is about to go.
pub fn end(window: HWND) {
    // SAFETY: The window belongs to this thread. These values are what Windows expects at the end.
    unsafe { UiaReturnRawElementProvider(window, WPARAM(0), LPARAM(0), None) };
}

/// Tells screen readers when the focus or the elements have changed.
pub fn announce(window: HWND) {
    thread_local! {
        static LAST: RefCell<(Option<String>, Vec<(String, bool)>)> = const { RefCell::new((None, Vec::new())) };
    }
    let now = with_app(|app| {
        let panel = app.panel.as_ref()?;
        let elements = panel.scene.elements.iter().map(|element| (element.key.clone(), element.on)).collect();
        Some((panel.state.focus.clone().filter(|_| panel.state.shows_focus), elements))
    });
    let Some(Some(now)) = now else { return };
    let before = LAST.replace(now.clone());
    let simple = |key: Option<String>| -> IRawElementProviderSimple { Provider::new(window, key).into() };
    // SAFETY: The providers are our own.
    unsafe {
        if before.1 != now.1 {
            let _ = UiaRaiseStructureChangedEvent(&simple(None), StructureChangeType_ChildrenInvalidated, std::ptr::null_mut(), 0);
        }
        if before.0 != now.0 && now.0.is_some() {
            let _ = UiaRaiseAutomationEvent(&simple(now.0), UIA_AutomationFocusChangedEventId);
        }
    }
}

/// The answer to questions that make no sense for an element.
fn nothing<T>() -> Result<T> {
    Err(Error::empty())
}

fn gone() -> Error {
    Error::from_hresult(windows::core::HRESULT(UIA_E_ELEMENTNOTAVAILABLE as i32))
}

impl Provider {
    fn new(window: HWND, key: Option<String>) -> Self {
        Self { window: window.0 as isize, key }
    }

    fn window(&self) -> HWND {
        HWND(self.window as *mut _)
    }

    fn panel<T>(&self, action: impl FnOnce(&Panel) -> Option<T>) -> Result<T> {
        let answer = with_app(|app| app.panel.as_ref().filter(|panel| panel.window == self.window()).and_then(action));
        answer.flatten().ok_or_else(gone)
    }

    fn element<T>(&self, action: impl FnOnce(&Element, &Panel) -> T) -> Result<T> {
        let key = self.key.as_deref().ok_or_else(gone)?;
        self.panel(|panel| panel.scene.find(key).map(|element| action(element, panel)))
    }

    fn fragment(&self, key: Option<String>) -> IRawElementProviderFragment {
        Provider::new(self.window(), key).into()
    }

    fn send(&self, message: u32, number: usize) -> Result<()> {
        // SAFETY: Accepts a window that is gone. The panel answers once this call is over.
        unsafe { PostMessageW(Some(self.window()), message, WPARAM(number), LPARAM(0)) }
    }

    fn use_it(&self) -> Result<()> {
        if !self.element(|element, _| element.enabled)? {
            return Err(Error::from_hresult(windows::core::HRESULT(UIA_E_ELEMENTNOTENABLED as i32)));
        }
        self.send(USE, runtime_id(self.key.as_deref().unwrap_or_default()) as usize)
    }
}

impl IRawElementProviderSimple_Impl for Provider_Impl {
    fn ProviderOptions(&self) -> Result<ProviderOptions> {
        Ok(ProviderOptions_ServerSideProvider | ProviderOptions_UseComThreading)
    }

    fn GetPatternProvider(&self, pattern: UIA_PATTERN_ID) -> Result<IUnknown> {
        let Ok(role) = self.element(|element, _| element.role) else { return nothing() };
        let fits = match role {
            Role::Button => pattern == UIA_InvokePatternId,
            Role::Choice => pattern == UIA_ExpandCollapsePatternId,
            Role::Switch => pattern == UIA_TogglePatternId,
            Role::Tab | Role::Radio | Role::Item => pattern == UIA_SelectionItemPatternId,
            Role::Slider(_) => pattern == UIA_RangeValuePatternId,
            Role::Text => false,
        };
        if fits { self.to_interface::<IRawElementProviderSimple>().cast() } else { nothing() }
    }

    fn GetPropertyValue(&self, property: UIA_PROPERTY_ID) -> Result<VARIANT> {
        if self.key.is_none() {
            return Ok(match property {
                UIA_NamePropertyId => VARIANT::from("NetMet"),
                UIA_AutomationIdPropertyId => VARIANT::from("panel"),
                UIA_ControlTypePropertyId => VARIANT::from(UIA_PaneControlTypeId.0),
                _ => VARIANT::default(),
            });
        }
        self.element(|element, panel| match property {
            UIA_NamePropertyId => VARIANT::from(element.name.as_str()),
            UIA_AutomationIdPropertyId => VARIANT::from(element.key.as_str()),
            UIA_ControlTypePropertyId => VARIANT::from(
                match element.role {
                    Role::Button => UIA_ButtonControlTypeId,
                    Role::Choice => UIA_ComboBoxControlTypeId,
                    Role::Tab => UIA_TabItemControlTypeId,
                    // There is no type for switches. Windows itself uses this one.
                    Role::Switch => UIA_CheckBoxControlTypeId,
                    Role::Radio => UIA_RadioButtonControlTypeId,
                    Role::Item => UIA_ListItemControlTypeId,
                    Role::Slider(_) => UIA_SliderControlTypeId,
                    Role::Text => UIA_TextControlTypeId,
                }
                .0,
            ),
            UIA_IsEnabledPropertyId => VARIANT::from(element.enabled),
            UIA_IsKeyboardFocusablePropertyId => VARIANT::from(element.can_focus()),
            UIA_HasKeyboardFocusPropertyId => VARIANT::from(panel.state.focus.as_ref() == Some(&element.key)),
            UIA_IsOffscreenPropertyId => VARIANT::from(element.visible().is_empty()),
            UIA_HelpTextPropertyId => element.hint.as_deref().map(VARIANT::from).unwrap_or_default(),
            // Scroll bars say nothing that the elements do not.
            UIA_IsControlElementPropertyId | UIA_IsContentElementPropertyId => VARIANT::from(!matches!(element.act, Act::Scroll(..))),
            _ => VARIANT::default(),
        })
    }

    fn HostRawElementProvider(&self) -> Result<IRawElementProviderSimple> {
        if self.key.is_some() {
            return nothing();
        }
        // SAFETY: Accepts a window that is gone.
        unsafe { UiaHostProviderFromHwnd(self.window()) }
    }
}

impl IRawElementProviderFragment_Impl for Provider_Impl {
    fn Navigate(&self, direction: NavigateDirection) -> Result<IRawElementProviderFragment> {
        let next = self.panel(|panel| {
            let elements = &panel.scene.elements;
            let index = self.key.as_ref().map(|key| elements.iter().position(|element| element.key == *key));
            let element = match (index, direction) {
                (None, NavigateDirection_FirstChild) => elements.first(),
                (None, NavigateDirection_LastChild) => elements.last(),
                (Some(_), NavigateDirection_Parent) => return Some(None),
                (Some(index), NavigateDirection_NextSibling) => elements.get(index? + 1),
                (Some(index), NavigateDirection_PreviousSibling) => elements.get(index?.wrapping_sub(1)),
                _ => None,
            };
            Some(Some(element.map(|element| element.key.clone())))
        })?;
        match next {
            None => Ok(self.fragment(None)),
            Some(Some(key)) => Ok(self.fragment(Some(key))),
            Some(None) => nothing(),
        }
    }

    fn GetRuntimeId(&self) -> Result<*mut SAFEARRAY> {
        // The window has an id of its own.
        let Some(key) = &self.key else { return Ok(std::ptr::null_mut()) };
        // SAFETY: The array has two numbers. The caller releases it.
        unsafe {
            let array = SafeArrayCreateVector(VT_I4, 0, 2);
            for (index, number) in [UiaAppendRuntimeId as i32, runtime_id(key)].into_iter().enumerate() {
                SafeArrayPutElement(array, &(index as i32), (&raw const number).cast()).inspect_err(|_| {
                    let _ = SafeArrayDestroy(array);
                })?;
            }
            Ok(array)
        }
    }

    fn BoundingRectangle(&self) -> Result<UiaRect> {
        let mut place = RECT::default();
        // SAFETY: `place` is valid.
        unsafe { GetWindowRect(self.window(), &mut place)? };
        let (left, top) = (f64::from(place.left), f64::from(place.top));
        if self.key.is_none() {
            return Ok(UiaRect { left, top, width: f64::from(place.right) - left, height: f64::from(place.bottom) - top });
        }
        self.element(|element, panel| {
            let (area, scale) = (element.visible(), f64::from(panel.scale));
            if area.is_empty() {
                return UiaRect::default();
            }
            UiaRect {
                left: left + f64::from(area.left) * scale,
                top: top + f64::from(area.top) * scale,
                width: f64::from(area.width()) * scale,
                height: f64::from(area.height()) * scale,
            }
        })
    }

    fn GetEmbeddedFragmentRoots(&self) -> Result<*mut SAFEARRAY> {
        Ok(std::ptr::null_mut())
    }

    fn SetFocus(&self) -> Result<()> {
        self.key.as_ref().map_or(Ok(()), |key| self.send(FOCUS, runtime_id(key) as usize))
    }

    fn FragmentRoot(&self) -> Result<IRawElementProviderFragmentRoot> {
        Ok(Provider::new(self.window(), None).into())
    }
}

impl IRawElementProviderFragmentRoot_Impl for Provider_Impl {
    fn ElementProviderFromPoint(&self, x: f64, y: f64) -> Result<IRawElementProviderFragment> {
        let mut place = RECT::default();
        // SAFETY: `place` is valid.
        unsafe { GetWindowRect(self.window(), &mut place)? };
        let key = self.panel(|panel| {
            let units = |value: f64, start: i32| (value - f64::from(start)) as f32 / panel.scale;
            let point = (units(x, place.left), units(y, place.top));
            // Texts have no meaning for the mouse, but for screen readers.
            let element = panel.scene.elements.iter().rev().find(|element| element.visible().contains(point));
            Some(element.map(|element| element.key.clone()))
        })?;
        Ok(self.fragment(key))
    }

    fn GetFocus(&self) -> Result<IRawElementProviderFragment> {
        match self.panel(|panel| Some(panel.state.focus.clone().filter(|key| panel.scene.find(key).is_some())))? {
            Some(key) => Ok(self.fragment(Some(key))),
            None => nothing(),
        }
    }
}

impl IInvokeProvider_Impl for Provider_Impl {
    fn Invoke(&self) -> Result<()> {
        self.use_it()
    }
}

impl IToggleProvider_Impl for Provider_Impl {
    fn Toggle(&self) -> Result<()> {
        self.use_it()
    }

    fn ToggleState(&self) -> Result<ToggleState> {
        self.element(|element, _| if element.on { ToggleState_On } else { ToggleState_Off })
    }
}

impl ISelectionItemProvider_Impl for Provider_Impl {
    fn Select(&self) -> Result<()> {
        // A second click on some of them would switch them off.
        if self.element(|element, _| element.on)? { Ok(()) } else { self.use_it() }
    }

    fn AddToSelection(&self) -> Result<()> {
        self.Select()
    }

    fn RemoveFromSelection(&self) -> Result<()> {
        Err(Error::from_hresult(windows::core::HRESULT(UIA_E_INVALIDOPERATION as i32)))
    }

    fn IsSelected(&self) -> Result<BOOL> {
        self.element(|element, _| element.on.into())
    }

    fn SelectionContainer(&self) -> Result<IRawElementProviderSimple> {
        nothing()
    }
}

impl IExpandCollapseProvider_Impl for Provider_Impl {
    fn Expand(&self) -> Result<()> {
        if self.element(|element, _| element.on)? { Ok(()) } else { self.use_it() }
    }

    fn Collapse(&self) -> Result<()> {
        if self.element(|element, _| element.on)? { self.use_it() } else { Ok(()) }
    }

    fn ExpandCollapseState(&self) -> Result<ExpandCollapseState> {
        self.element(|element, _| if element.on { ExpandCollapseState_Expanded } else { ExpandCollapseState_Collapsed })
    }
}

impl IRangeValueProvider_Impl for Provider_Impl {
    fn SetValue(&self, value: f64) -> Result<()> {
        if self.IsReadOnly()?.as_bool() {
            return Err(Error::from_hresult(windows::core::HRESULT(UIA_E_ELEMENTNOTENABLED as i32)));
        }
        self.send(SLIDE, value.clamp(0.0, self.Maximum()?).round() as usize)
    }

    fn Value(&self) -> Result<f64> {
        self.element(|element, _| f64::from(element.value))
    }

    fn IsReadOnly(&self) -> Result<BOOL> {
        self.element(|element, _| (!element.enabled).into())
    }

    fn Maximum(&self) -> Result<f64> {
        self.element(|element, _| if let Role::Slider(most) = element.role { f64::from(most) } else { 0.0 })
    }

    fn Minimum(&self) -> Result<f64> {
        Ok(0.0)
    }

    fn LargeChange(&self) -> Result<f64> {
        Ok(10.0)
    }

    fn SmallChange(&self) -> Result<f64> {
        Ok(1.0)
    }
}
