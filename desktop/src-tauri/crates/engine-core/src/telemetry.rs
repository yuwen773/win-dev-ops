use serde::Serialize;

#[derive(Default, Serialize)]
pub struct LiveMetrics {
    pub memory_total_bytes: Option<u64>,
    pub memory_available_bytes: Option<u64>,
    pub commit_bytes: Option<u64>,
    pub commit_limit_bytes: Option<u64>,
    pub nonpaged_bytes: Option<u64>,
    pub disk_drive: Option<String>,
    pub disk_available_bytes: Option<u64>,
    pub disk_total_bytes: Option<u64>,
    pub active_tunnel_interfaces: Option<usize>,
    pub power_overlay_guid: Option<String>,
}

#[cfg(not(windows))]
pub fn sample() -> LiveMetrics {
    LiveMetrics::default()
}

#[cfg(windows)]
pub use windows::sample;

#[cfg(windows)]
mod windows {
    use std::{mem, ptr, sync::OnceLock};

    use windows_sys::{
        core::GUID,
        Win32::{
            NetworkManagement::{
                IpHelper::{FreeMibTable, GetIfTable2, IF_TYPE_TUNNEL, MIB_IF_ROW2, MIB_IF_TABLE2},
                Ndis::IfOperStatusUp,
            },
            Storage::FileSystem::GetDiskFreeSpaceExW,
            System::{
                LibraryLoader::{GetProcAddress, LoadLibraryExW, LOAD_LIBRARY_SEARCH_SYSTEM32},
                ProcessStatus::{GetPerformanceInfo, PERFORMANCE_INFORMATION},
            },
        },
    };

    use super::LiveMetrics;

    type PowerOverlay = unsafe extern "system" fn(*mut GUID) -> u32;

    pub fn sample() -> LiveMetrics {
        let mut sample = LiveMetrics::default();
        let mut memory = PERFORMANCE_INFORMATION::default();
        if unsafe {
            GetPerformanceInfo(
                &mut memory,
                mem::size_of::<PERFORMANCE_INFORMATION>() as u32,
            )
        } != 0
        {
            let bytes = |pages: usize| (pages as u64).saturating_mul(memory.PageSize as u64);
            sample.memory_total_bytes = Some(bytes(memory.PhysicalTotal));
            sample.memory_available_bytes = Some(bytes(memory.PhysicalAvailable));
            sample.commit_bytes = Some(bytes(memory.CommitTotal));
            sample.commit_limit_bytes = Some(bytes(memory.CommitLimit));
            sample.nonpaged_bytes = Some(bytes(memory.KernelNonpaged));
        }
        if let Ok(drive) = std::env::var("SystemDrive") {
            let root: Vec<_> = format!("{drive}\\\0").encode_utf16().collect();
            let (mut available, mut total) = (0, 0);
            if unsafe {
                GetDiskFreeSpaceExW(root.as_ptr(), &mut available, &mut total, ptr::null_mut())
            } != 0
            {
                sample.disk_drive = Some(drive);
                sample.disk_available_bytes = Some(available);
                sample.disk_total_bytes = Some(total);
            }
        }
        sample.active_tunnel_interfaces = active_tunnel_count();
        sample.power_overlay_guid = effective_overlay();
        sample
    }

    fn active_tunnel_count() -> Option<usize> {
        let mut table: *mut MIB_IF_TABLE2 = ptr::null_mut();
        if unsafe { GetIfTable2(&mut table) } != 0 || table.is_null() {
            return None;
        }
        // The system owns the variable-length row array until FreeMibTable.
        unsafe {
            let rows = std::slice::from_raw_parts(
                ptr::addr_of!((*table).Table).cast::<MIB_IF_ROW2>(),
                (*table).NumEntries as usize,
            );
            let count = rows
                .iter()
                .filter(|row| row.OperStatus == IfOperStatusUp && row.Type == IF_TYPE_TUNNEL)
                .count();
            FreeMibTable(table.cast());
            Some(count)
        }
    }

    fn effective_overlay() -> Option<String> {
        static LOOKUP: OnceLock<Option<PowerOverlay>> = OnceLock::new();
        // Keep PowrProf loaded for the lifetime of the cached function pointer.
        let read = (*LOOKUP.get_or_init(|| unsafe {
            let library = LoadLibraryExW(
                windows_sys::w!("PowrProf.dll"),
                ptr::null_mut(),
                LOAD_LIBRARY_SEARCH_SYSTEM32,
            );
            if library.is_null() {
                return None;
            }
            let address =
                GetProcAddress(library, windows_sys::s!("PowerGetEffectiveOverlayScheme"))?;
            Some(mem::transmute::<
                unsafe extern "system" fn() -> isize,
                PowerOverlay,
            >(address))
        }))?;
        let mut guid = GUID::default();
        if unsafe { read(&mut guid) } != 0 {
            return None;
        }
        let [a, b, c, d, e, f, g, h] = guid.data4;
        Some(format!(
            "{:08x}-{:04x}-{:04x}-{a:02x}{b:02x}-{c:02x}{d:02x}{e:02x}{f:02x}{g:02x}{h:02x}",
            guid.data1, guid.data2, guid.data3
        ))
    }
}
