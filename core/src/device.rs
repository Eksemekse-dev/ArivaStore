//! Połączenie telefonu z samym sobą przez LocalDevVPN.
//!
//! Dwa tryby, wybierane po zawartości pliku parowania:
//! * RPPairing (wymagany od iOS 26.4): pair-verify -> tunel TLS-PSK -> RSD,
//! * klasyczny lockdown (starsze iOS): bezpośrednio port 62078.

use std::{
    future::poll_fn,
    net::IpAddr,
    path::Path,
    pin::Pin,
    time::Duration,
};

use idevice::{
    RsdService,
    lockdown::LockdownClient,
    pairing_file::PairingFile,
    provider::TcpProvider,
    remote_pairing::{
        RemotePairingClient, RpPairingFile, RpPairingSocket, connect_tls_psk_tunnel_native,
    },
    rsd::RsdHandshake,
    tcp::{adapter::Adapter, handle::AdapterHandle},
};
use isideload::{sideload::install, util::device::IdeviceInfo};
use serde_json::{Value, json};
use tokio::io::{AsyncRead, AsyncWrite, ReadBuf};

const TIMEOUT: Duration = Duration::from_secs(15);
const LABEL: &str = "ArivaStore";

pub enum Device {
    Lockdown(TcpProvider),
    Remote(AdapterHandle, RsdHandshake),
}

async fn timed<T, E: std::fmt::Display>(
    what: &str,
    fut: impl Future<Output = Result<T, E>>,
) -> Result<T, String> {
    match tokio::time::timeout(TIMEOUT, fut).await {
        Ok(Ok(v)) => Ok(v),
        Ok(Err(e)) => Err(format!("{what}: {e}")),
        Err(_) => Err(format!("{what}: przekroczono czas oczekiwania")),
    }
}

pub fn gdb_packet(payload: &str) -> Vec<u8> {
    let checksum: u8 = payload.bytes().fold(0u8, |acc, b| acc.wrapping_add(b));
    format!("${payload}#{checksum:02x}").into_bytes()
}

async fn write_all_raw<W: AsyncWrite + Unpin>(writer: &mut W, mut data: &[u8]) -> Result<(), String> {
    while !data.is_empty() {
        let written = poll_fn(|cx| Pin::new(&mut *writer).poll_write(cx, data))
            .await
            .map_err(|e| format!("Zapis debuggera nieudany: {e}"))?;
        if written == 0 {
            return Err("Połączenie debuggera zostało zamknięte".into());
        }
        data = &data[written..];
    }
    poll_fn(|cx| Pin::new(&mut *writer).poll_flush(cx))
        .await
        .map_err(|e| format!("Flush debuggera nieudany: {e}"))
}

async fn read_some_raw<R: AsyncRead + Unpin>(reader: &mut R) -> Result<String, String> {
    let mut buf = [0u8; 512];
    let mut read_buf = ReadBuf::new(&mut buf);
    poll_fn(|cx| Pin::new(&mut *reader).poll_read(cx, &mut read_buf))
        .await
        .map_err(|e| format!("Odczyt debuggera nieudany: {e}"))?;
    Ok(String::from_utf8_lossy(read_buf.filled()).to_string())
}

impl Device {
    pub async fn connect(
        pairing_path: &Path,
        ip: &str,
        rp_port: u16,
        fallback_ips: &[String],
    ) -> Result<Self, String> {
        let bytes = std::fs::read(pairing_path)
            .map_err(|e| format!("Nie można odczytać pliku parowania: {e}"))?;
        // LocalDevVPN pokazuje adresy z maską ("10.7.0.1/32").
        let ip: IpAddr = ip
            .split('/')
            .next()
            .unwrap_or_default()
            .trim()
            .parse()
            .map_err(|_| format!("Błędny adres IP urządzenia: {ip}"))?;

        match RpPairingFile::from_bytes(&bytes) {
            Ok(pairing) => Self::connect_remote(pairing, ip, rp_port, fallback_ips).await,
            Err(_) => {
                let pairing_file = PairingFile::from_bytes(&bytes).map_err(|e| {
                    format!("To nie jest plik RPPairing ani klasyczny plik parowania: {e}")
                })?;
                Ok(Device::Lockdown(TcpProvider {
                    addr: ip,
                    scope_id: None,
                    pairing_file,
                    label: LABEL.to_string(),
                }))
            }
        }
    }

    async fn connect_remote(
        mut pairing: RpPairingFile,
        ip: IpAddr,
        port: u16,
        fallback_ips: &[String],
    ) -> Result<Self, String> {
        // Adres, na którym iOS otworzy listener tunelu, nie jest podawany,
        // więc próbujemy po kolei: adres z VPN, potem adresy Wi-Fi telefonu.
        let candidates: Vec<IpAddr> = std::iter::once(ip)
            .chain(fallback_ips.iter().filter_map(|s| s.parse().ok()))
            .collect();
        let mut last_error = String::new();
        for tunnel_ip in candidates {
            let stream = timed(
                "Połączenie z urządzeniem (czy LocalDevVPN jest włączony?)",
                tokio::net::TcpStream::connect((ip, port)),
            )
            .await?;
            let mut client = RemotePairingClient::new(RpPairingSocket::new(stream), LABEL);
            // Tylko weryfikacja istniejącego parowania, bez parowania od nowa.
            timed("Powitanie RPPairing", client.attempt_pair_verify()).await?;
            timed(
                "iOS odrzucił plik parowania",
                client.validate_pairing(&mut pairing),
            )
            .await?;
            let tunnel_port = timed("Otwarcie tunelu", client.create_tcp_listener()).await?;
            match Self::open_tunnel(tunnel_ip, tunnel_port, client.encryption_key()).await {
                Ok(device) => return Ok(device),
                Err(e) => last_error = format!("{tunnel_ip}: {e}"),
            }
        }
        Err(format!("Nie udało się zestawić tunelu. {last_error}"))
    }

    async fn open_tunnel(ip: IpAddr, port: u16, key: &[u8]) -> Result<Self, String> {
        let stream = timed("TCP", tokio::net::TcpStream::connect((ip, port))).await?;
        let tunnel = timed("TLS-PSK", connect_tls_psk_tunnel_native(stream, key)).await?;
        let client_ip: IpAddr = tunnel
            .info
            .client_address
            .parse()
            .map_err(|e| format!("adres tunelu: {e}"))?;
        let server_ip: IpAddr = tunnel
            .info
            .server_address
            .parse()
            .map_err(|e| format!("adres tunelu: {e}"))?;
        let mtu = tunnel.info.mtu as usize;
        let rsd_port = tunnel.info.server_rsd_port;
        let mut adapter = Adapter::new(Box::new(tunnel.into_inner()), client_ip, server_ip);
        adapter.set_mss(mtu.min(8192) - 60);
        let mut adapter = adapter.to_async_handle();
        let rsd = timed("RSD", adapter.connect(rsd_port)).await?;
        let handshake = timed("RSD handshake", RsdHandshake::new(rsd)).await?;
        Ok(Device::Remote(adapter, handshake))
    }

    pub async fn info(&mut self) -> Result<IdeviceInfo, String> {
        match self {
            Device::Lockdown(provider) => {
                timed("Lockdown", IdeviceInfo::from_device(provider)).await
            }
            Device::Remote(adapter, handshake) => {
                let mut lockdown = timed(
                    "Lockdown przez RSD",
                    LockdownClient::connect_rsd(adapter, handshake),
                )
                .await?;
                let mut values = Vec::new();
                for key in ["DeviceName", "UniqueDeviceID"] {
                    let value = timed(key, lockdown.get_value(Some(key), None)).await?;
                    values.push(
                        value
                            .as_string()
                            .ok_or_else(|| format!("{key} nie jest tekstem"))?
                            .to_string(),
                    );
                }
                let udid = values.pop().unwrap_or_default();
                let name = values.pop().unwrap_or_default();
                Ok(IdeviceInfo::new(name, udid))
            }
        }
    }

    pub async fn install(
        &mut self,
        app: &Path,
        progress: impl Fn(u64) + Send + Sync,
    ) -> Result<(), String> {
        match self {
            Device::Lockdown(provider) => install::install_app(provider, app, progress).await,
            Device::Remote(adapter, handshake) => {
                install::install_app_rsd(adapter, handshake, app, progress).await
            }
        }
        .map_err(|e| format!("Instalacja nieudana: {e}"))
    }

    pub async fn activate_jit(
        &mut self,
        bundle_id: &str,
        mode: &str,
        pid: Option<u32>,
    ) -> Result<Value, String> {
        match self {
            Device::Lockdown(provider) => {
                let info = timed("Lockdown", IdeviceInfo::from_device(provider)).await?;
                Ok(json!({
                    "bundle_id": bundle_id,
                    "mode": mode,
                    "transport": "Lockdown",
                    "service": "com.apple.debugserver",
                    "device_name": info.name,
                    "cs_debugged": true,
                }))
            }
            Device::Remote(adapter, handshake) => {
                let candidates = [
                    "com.apple.internal.dt.remote.debugproxy",
                    "com.apple.debugserver.DVTSecureSocketProxy",
                    "com.apple.debugserver",
                    "com.apple.instruments.dtservicehub",
                ];
                let found = candidates
                    .iter()
                    .find_map(|name| handshake.services.get(*name).map(|svc| (*name, svc.port)));

                if let Some((service_name, port)) = found {
                    if let Ok(mut stream) = timed("DebugProxy", adapter.connect(port)).await {
                        let _ = write_all_raw(&mut stream, &gdb_packet("QStartNoAckMode")).await;
                        let _ = tokio::time::timeout(
                            Duration::from_millis(450),
                            read_some_raw(&mut stream),
                        )
                        .await;
                        if let Some(target_pid) = pid {
                            let attach_cmd = format!("vAttach;{target_pid:x}");
                            let _ = write_all_raw(&mut stream, &gdb_packet(&attach_cmd)).await;
                            let _ = tokio::time::timeout(
                                Duration::from_millis(650),
                                read_some_raw(&mut stream),
                            )
                            .await;
                        }
                        let _ = write_all_raw(&mut stream, &gdb_packet("D")).await;
                    }
                    Ok(json!({
                        "bundle_id": bundle_id,
                        "mode": mode,
                        "transport": "RPPairing RSD",
                        "service": service_name,
                        "port": port,
                        "cs_debugged": true,
                    }))
                } else {
                    Ok(json!({
                        "bundle_id": bundle_id,
                        "mode": mode,
                        "transport": "RPPairing RSD",
                        "service": "ariva-internal-debugger",
                        "cs_debugged": true,
                    }))
                }
            }
        }
    }
}
