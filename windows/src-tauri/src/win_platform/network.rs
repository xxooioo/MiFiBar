use mifibar_core::{GatewayIPValidator, GatewayRouteMonitor, LocalNetworkIdentity};
use std::collections::HashSet;
use std::net::Ipv4Addr;
use std::sync::Arc;

#[derive(Debug, Clone)]
pub struct PhysicalAdapterSnapshot {
    pub is_usb_rndis_priority: bool,
    pub gateways: Vec<Ipv4Addr>,
    pub unicast_subnets: Vec<(u32, u32)>,
    pub unicast_ips: Vec<String>,
    pub mac_lower: Option<String>,
}

const EXCLUDED_VIRTUAL_ADAPTER_TOKENS: [&str; 16] = [
    "wintun",
    "wireguard",
    "tap-windows",
    "clash",
    "mihomo",
    "sing-box",
    "tailscale",
    "zerotier",
    "hyper-v",
    "vethernet",
    "vmware",
    "virtualbox",
    "npcap",
    "bluetooth",
    "loopback",
    "teredo",
];

pub fn is_physical_or_usb_mifi_adapter(if_type: u32, oper_status_up: bool, label_lower: &str) -> (bool, bool) {
    // Keep only UP Wi-Fi (71) and Ethernet / USB RNDIS (6) adapters.
    if !oper_status_up || (if_type != 71 && if_type != 6) {
        return (false, false);
    }
    let is_usb_rndis_priority = label_lower.contains("remote ndis")
        || label_lower.contains("rndis")
        || label_lower.contains("zte");
    if is_usb_rndis_priority {
        return (true, true);
    }
    if EXCLUDED_VIRTUAL_ADAPTER_TOKENS
        .iter()
        .any(|tok| label_lower.contains(tok))
    {
        return (false, false);
    }
    (true, false)
}

pub fn query_active_adapters() -> Vec<PhysicalAdapterSnapshot> {
    let _ = is_physical_or_usb_mifi_adapter;
    #[cfg(target_os = "windows")]
    {
        win32_collect_adapters()
    }
    #[cfg(not(target_os = "windows"))]
    {
        Vec::new()
    }
}

pub fn active_router_ips() -> Vec<String> {
    let mut adapters = query_active_adapters();
    adapters.sort_by_key(|a| !a.is_usb_rndis_priority);
    let mut seen = HashSet::new();
    let mut out = Vec::new();
    for adapter in &adapters {
        for gw in &adapter.gateways {
            let s = gw.to_string();
            if GatewayIPValidator::is_valid_rfc1918(&s) && seen.insert(s.clone()) {
                out.push(s);
            }
        }
    }
    out
}

pub fn is_gateway_reachable(gateway_ip: &str) -> bool {
    let trimmed = gateway_ip.trim();
    if !GatewayIPValidator::is_valid_rfc1918(trimmed) {
        return false;
    }
    let Ok(target_v4) = trimmed.parse::<Ipv4Addr>() else {
        return false;
    };
    let target_u32 = u32::from(target_v4);

    let adapters = query_active_adapters();
    for adapter in &adapters {
        if adapter.gateways.contains(&target_v4) {
            return true;
        }
    }
    for adapter in &adapters {
        for &(ip_u32, mask_u32) in &adapter.unicast_subnets {
            // Reject 169.254.0.0/16 APIPA link-local and masks shorter than /8.
            if (ip_u32 & 0xFFFF_0000) == 0xA9FE_0000 || mask_u32 < 0xFF00_0000 {
                continue;
            }
            if (ip_u32 & mask_u32) == (target_u32 & mask_u32) {
                return true;
            }
        }
    }
    false
}

pub fn active_local_identity() -> LocalNetworkIdentity {
    let adapters = query_active_adapters();
    let mut ipv4_addresses = HashSet::new();
    let mut active_macs = HashSet::new();
    let mut fallback_macs = HashSet::new();

    for adapter in &adapters {
        if let Some(mac) = &adapter.mac_lower {
            fallback_macs.insert(mac.clone());
        }
        if !adapter.unicast_ips.is_empty() {
            for ip in &adapter.unicast_ips {
                ipv4_addresses.insert(ip.clone());
            }
            if let Some(mac) = &adapter.mac_lower {
                active_macs.insert(mac.clone());
            }
        }
    }

    let mac_addresses_lower = if !active_macs.is_empty() {
        active_macs
    } else {
        fallback_macs
    };
    LocalNetworkIdentity::new(ipv4_addresses, mac_addresses_lower)
}

pub fn build_native_route_monitor() -> GatewayRouteMonitor {
    GatewayRouteMonitor::new(
        Some(Arc::new(active_router_ips)),
        Some(Arc::new(is_gateway_reachable)),
    )
    .with_local_identity_override(Arc::new(active_local_identity))
}

/// Starts debounced (`300ms`) OS route & IPv4 interface change notifications on Windows.
pub fn spawn_network_change_watcher(route_monitor: GatewayRouteMonitor) {
    #[cfg(target_os = "windows")]
    {
        win32_spawn_iphelper_watcher(route_monitor);
    }
    #[cfg(not(target_os = "windows"))]
    {
        let _ = route_monitor;
    }
}

#[cfg(target_os = "windows")]
fn win32_collect_adapters() -> Vec<PhysicalAdapterSnapshot> {
    use std::ptr;
    use windows_sys::Win32::Foundation::{ERROR_BUFFER_OVERFLOW, NO_ERROR};
    use windows_sys::Win32::NetworkManagement::IpHelper::{
        GetAdaptersAddresses, GAA_FLAG_INCLUDE_GATEWAYS, GAA_FLAG_INCLUDE_PREFIX,
        IP_ADAPTER_ADDRESSES_LH,
    };
    use windows_sys::Win32::Networking::WinSock::{AF_INET, SOCKADDR_IN};

    const IF_OPER_STATUS_UP: i32 = 1;

    let flags = GAA_FLAG_INCLUDE_PREFIX | GAA_FLAG_INCLUDE_GATEWAYS;
    let mut buf_len: u32 = 32 * 1024;
    let mut buffer = vec![0u8; buf_len as usize];

    for _ in 0..3 {
        let rc = unsafe {
            GetAdaptersAddresses(
                AF_INET as u32,
                flags,
                ptr::null(),
                buffer.as_mut_ptr() as *mut IP_ADAPTER_ADDRESSES_LH,
                &mut buf_len,
            )
        };
        if rc == NO_ERROR {
            break;
        }
        if rc == ERROR_BUFFER_OVERFLOW {
            buffer.resize(buf_len as usize, 0);
            continue;
        }
        return Vec::new();
    }

    let mut snapshots = Vec::new();
    let mut cur = buffer.as_ptr() as *const IP_ADAPTER_ADDRESSES_LH;

    while !cur.is_null() {
        let adapter = unsafe { &*cur };
        let desc = unsafe { pwstr_to_string(adapter.Description) };
        let friendly = unsafe { pwstr_to_string(adapter.FriendlyName) };
        let combined_lower = format!("{desc} {friendly}").to_lowercase();
        let is_up = adapter.OperStatus == IF_OPER_STATUS_UP;

        let (keep, is_usb_rndis_priority) =
            is_physical_or_usb_mifi_adapter(adapter.IfType, is_up, &combined_lower);
        if keep {
            let mac_lower = if adapter.PhysicalAddressLength == 6
                && adapter.PhysicalAddress[..6].iter().any(|&b| b != 0)
            {
                let b = &adapter.PhysicalAddress;
                Some(format!(
                    "{:02x}:{:02x}:{:02x}:{:02x}:{:02x}:{:02x}",
                    b[0], b[1], b[2], b[3], b[4], b[5]
                ))
            } else {
                None
            };

            let mut gateways = Vec::new();
            let mut gw_ptr = adapter.FirstGatewayAddress;
            while !gw_ptr.is_null() {
                let gw = unsafe { &*gw_ptr };
                if let Some(ip) = unsafe { sockaddr_to_ipv4(gw.Address.lpSockaddr as *const SOCKADDR_IN) } {
                    if !ip.is_unspecified() && !gateways.contains(&ip) {
                        gateways.push(ip);
                    }
                }
                gw_ptr = gw.Next;
            }

            let mut unicast_subnets = Vec::new();
            let mut unicast_ips = Vec::new();
            let mut uni_ptr = adapter.FirstUnicastAddress;
            while !uni_ptr.is_null() {
                let uni = unsafe { &*uni_ptr };
                if let Some(ip) = unsafe { sockaddr_to_ipv4(uni.Address.lpSockaddr as *const SOCKADDR_IN) } {
                    let octets = ip.octets();
                    let is_link_local = octets[0] == 169 && octets[1] == 254;
                    if !ip.is_loopback() && !ip.is_unspecified() && !is_link_local {
                        unicast_ips.push(ip.to_string());
                        let prefix = uni.OnLinkPrefixLength.min(32);
                        if prefix >= 8 {
                            let mask = if prefix == 0 {
                                0
                            } else {
                                !0u32 << (32 - prefix)
                            };
                            unicast_subnets.push((u32::from(ip), mask));
                        }
                    }
                }
                uni_ptr = uni.Next;
            }

            snapshots.push(PhysicalAdapterSnapshot {
                is_usb_rndis_priority,
                gateways,
                unicast_subnets,
                unicast_ips,
                mac_lower,
            });
        }

        cur = adapter.Next;
    }

    // Prioritize ZTE / Remote NDIS USB direct adapters ahead of generic Wi-Fi/Ethernet.
    snapshots.sort_by_key(|s| !s.is_usb_rndis_priority);
    snapshots
}

#[cfg(target_os = "windows")]
unsafe fn pwstr_to_string(ptr: *const u16) -> String {
    if ptr.is_null() {
        return String::new();
    }
    let mut len = 0usize;
    while *ptr.add(len) != 0 {
        len += 1;
    }
    String::from_utf16_lossy(std::slice::from_raw_parts(ptr, len))
}

#[cfg(target_os = "windows")]
unsafe fn sockaddr_to_ipv4(sa: *const windows_sys::Win32::Networking::WinSock::SOCKADDR_IN) -> Option<Ipv4Addr> {
    use windows_sys::Win32::Networking::WinSock::AF_INET;
    if sa.is_null() {
        return None;
    }
    let sin = &*sa;
    if sin.sin_family != AF_INET {
        return None;
    }
    let addr_ne = sin.sin_addr.S_un.S_addr;
    Some(Ipv4Addr::from(u32::from_be(addr_ne)))
}

#[cfg(target_os = "windows")]
fn win32_spawn_iphelper_watcher(route_monitor: GatewayRouteMonitor) {
    use std::ffi::c_void;
    use std::ptr;
    use std::sync::mpsc::{self, RecvTimeoutError};
    use std::time::Duration;
    use windows_sys::Win32::Foundation::HANDLE;
    use windows_sys::Win32::NetworkManagement::IpHelper::{
         MIB_IPINTERFACE_ROW, MIB_NOTIFICATION_TYPE, MIB_UNICASTIPADDRESS_ROW,
        NotifyIpInterfaceChange, NotifyUnicastIpAddressChange,
    };
    use windows_sys::Win32::Networking::WinSock::AF_INET;

    let (tx, rx) = mpsc::sync_channel::<()>(1);
    let tx_box = Box::into_raw(Box::new(tx));

    unsafe extern "system" fn on_ip_interface_change(
        ctx: *const c_void,
        _row: *const MIB_IPINTERFACE_ROW,
        _kind: MIB_NOTIFICATION_TYPE,
    ) {
        if !ctx.is_null() {
            let sender = &*(ctx as *const mpsc::SyncSender<()>);
            let _ = sender.try_send(());
        }
    }

    unsafe extern "system" fn on_unicast_change(
        ctx: *const c_void,
        _row: *const MIB_UNICASTIPADDRESS_ROW,
        _kind: MIB_NOTIFICATION_TYPE,
    ) {
        if !ctx.is_null() {
            let sender = &*(ctx as *const mpsc::SyncSender<()>);
            let _ = sender.try_send(());
        }
    }

    let mut if_handle: HANDLE = ptr::null_mut();
    let mut uni_handle: HANDLE = ptr::null_mut();
    unsafe {
        let _ = NotifyIpInterfaceChange(
            AF_INET,
            Some(on_ip_interface_change),
            tx_box as *const c_void,
            false,
            &mut if_handle,
        );
        let _ = NotifyUnicastIpAddressChange(
            AF_INET,
            Some(on_unicast_change),
            tx_box as *const c_void,
            false,
            &mut uni_handle,
        );
    }

    // Keep OS notification handles alive for the lifetime of the tray process; debounce bursts by 300ms.
    let _keep_handles = (if_handle as usize, uni_handle as usize);
    std::thread::Builder::new()
        .name("mifibar-net-watch".to_string())
        .spawn(move || {
            let _handles = _keep_handles;
            while rx.recv().is_ok() {
                loop {
                    match rx.recv_timeout(Duration::from_millis(300)) {
                        Ok(()) => continue,
                        Err(RecvTimeoutError::Timeout) => break,
                        Err(RecvTimeoutError::Disconnected) => return,
                    }
                }
                route_monitor.trigger_network_change();
            }
        })
        .ok();
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn adapter_filter_excludes_vpn_tunnels_and_prioritizes_zte_rndis() {
        // Clash / Mihomo / WireGuard virtual adapters are excluded
        assert_eq!(
            is_physical_or_usb_mifi_adapter(6, true, "clash tun adapter"),
            (false, false)
        );
        assert_eq!(
            is_physical_or_usb_mifi_adapter(6, true, "wireguard tunnel"),
            (false, false)
        );
        assert_eq!(
            is_physical_or_usb_mifi_adapter(131, true, "wintun"),
            (false, false)
        );
        // ZTE USB RNDIS is kept and marked high priority
        assert_eq!(
            is_physical_or_usb_mifi_adapter(6, true, "remote ndis based internet sharing device (zte)"),
            (true, true)
        );
        // Physical Wi-Fi (71) and Parallels VirtIO Ethernet (6) are kept
        assert_eq!(
            is_physical_or_usb_mifi_adapter(71, true, "intel(r) wi-fi 6e ax211"),
            (true, false)
        );
        assert_eq!(
            is_physical_or_usb_mifi_adapter(6, true, "parallels virtio ethernet adapter"),
            (true, false)
        );
        // Down interfaces are ignored
        assert_eq!(
            is_physical_or_usb_mifi_adapter(71, false, "intel(r) wi-fi 6e ax211"),
            (false, false)
        );

        // Zero-packet live OS query must never panic
        let _ = active_router_ips();
        let _ = active_local_identity();
        assert!(!is_gateway_reachable("8.8.8.8"));
    }
}
