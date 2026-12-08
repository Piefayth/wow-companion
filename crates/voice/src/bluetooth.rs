//! The Bluetooth voice link's reconnect, as Sound settings' Connect does it.

use std::io;

use cpal::traits::DeviceTrait;

use crate::mic::find_input;

/// Ask the mic's audio endpoint (`endpoint`, its Windows endpoint ID) to reconnect
/// its Bluetooth link, the way the Sound control panel's "Connect" does:
/// KSPROPERTY_ONESHOT_RECONNECT on the endpoint's topology part. An endpoint that
/// is not Bluetooth refuses it. Needs no admin. Err says which step refused.
#[cfg(windows)]
pub(crate) fn reconnect_bluetooth_audio(endpoint: &str) -> Result<(), String> {
    use windows::{
        core::HSTRING,
        Win32::{
            Media::{
                Audio::{IDeviceTopology, IMMDeviceEnumerator, MMDeviceEnumerator},
                KernelStreaming::{
                    IKsControl, KSIDENTIFIER, KSIDENTIFIER_0, KSIDENTIFIER_0_0, KSPROPERTY_ONESHOT_RECONNECT,
                    KSPROPERTY_TYPE_GET, KSPROPSETID_BtAudio,
                },
            },
            System::Com::{CoCreateInstance, CoInitializeEx, CLSCTX_ALL, COINIT_MULTITHREADED},
        },
    };
    let step = |what: &str, err: windows::core::Error| format!("{what}: {err}");
    unsafe {
        // already initialised on this thread is fine
        let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        let enumerator: IMMDeviceEnumerator =
            CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL).map_err(|e| step("enumerator", e))?;
        let device = enumerator.GetDevice(&HSTRING::from(endpoint)).map_err(|e| step("endpoint", e))?;
        let topology: IDeviceTopology = device.Activate(CLSCTX_ALL, None).map_err(|e| step("topology", e))?;
        let connector = topology.GetConnector(0).map_err(|e| step("connector", e))?;
        // the device on the far side of the endpoint's connector is the
        // Bluetooth audio filter; IKsControl lives on it, not on its parts
        let filter_id = connector.GetDeviceIdConnectedTo().map_err(|e| step("filter id", e))?;
        let filter = enumerator.GetDevice(windows::core::PCWSTR(filter_id.0)).map_err(|e| step("filter", e))?;
        let control: IKsControl = filter.Activate(CLSCTX_ALL, None).map_err(|e| step("ks control", e))?;
        let property = KSIDENTIFIER {
            Anonymous: KSIDENTIFIER_0 {
                Anonymous: KSIDENTIFIER_0_0 {
                    Set: KSPROPSETID_BtAudio,
                    Id: KSPROPERTY_ONESHOT_RECONNECT.0 as u32,
                    Flags: KSPROPERTY_TYPE_GET,
                },
            },
        };
        let mut returned = 0u32;
        control
            .KsProperty(&property, std::mem::size_of::<KSIDENTIFIER>() as u32, std::ptr::null_mut(), 0, &mut returned)
            .map_err(|e| step("reconnect", e))
    }
}

#[cfg(not(windows))]
pub(crate) fn reconnect_bluetooth_audio(_endpoint: &str) -> Result<(), String> {
    Err("only on Windows".into())
}

/// `wow-companion reconnect [mic]`: the reconnect by hand, on the mic `wanted` names
/// (a fragment of its name; None is Windows' default input), or on a Windows endpoint
/// ID (`{0.0.1.00000000}.{...}`) given as is: a headset that is off or with another
/// device is no input Windows lists, but its endpoint is still there, unplugged, and
/// takes the request as Sound settings' Connect sends it.
pub fn reconnect(wanted: Option<&str>) -> io::Result<()> {
    let id = match wanted.filter(|w| w.starts_with("{0.0.")) {
        Some(id) => id.to_string(),
        None => find_input(wanted)?.id().map_err(|err| io::Error::other(err.to_string()))?.id().to_string(),
    };
    match reconnect_bluetooth_audio(&id) {
        Ok(()) => println!("reconnect accepted by {id}"),
        Err(why) => println!("reconnect refused by {id}: {why}"),
    }
    Ok(())
}
