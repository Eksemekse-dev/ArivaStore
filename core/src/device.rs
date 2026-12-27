//! Połączenie telefonu z samym sobą przez LocalDevVPN.
//!
//! Dwa tryby, wybierane po zawartości pliku parowania:
//! * RPPairing (wymagany od iOS 26.4): pair-verify -> tunel TLS-PSK -> RSD,
//! * klasyczny lockdown (starsze iOS): bezpośrednio port 62078.

use std::{future::Future, net::IpAddr, path::Path, time::Duration};

use idevice::{
    IdeviceService, RsdService,
    services::{installation_proxy::InstallationProxyClient, misagent::MisagentClient},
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
                let product_version = lockdown.get_value(Some("ProductVersion"), None).await
                    .ok().and_then(|v| v.as_string().map(String::from)).unwrap_or_else(|| "18.0".to_string());
                Ok(IdeviceInfo::new(name, udid, product_version))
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

    /// Aplikacje zainstalowane przez użytkownika: (bundle id, plist z opisem).
    pub async fn list_apps(&mut self) -> Result<Vec<(String, plist::Value)>, String> {
        let apps = match self {
            Device::Lockdown(provider) => {
                let mut client = timed(
                    "Usługa instalacji",
                    InstallationProxyClient::connect(provider),
                )
                .await?;
                timed("Lista aplikacji", client.get_apps(Some("User"), None)).await?
            }
            Device::Remote(adapter, handshake) => {
                let mut client = timed(
                    "Usługa instalacji przez RSD",
                    InstallationProxyClient::connect_rsd(adapter, handshake),
                )
                .await?;
                timed("Lista aplikacji", client.get_apps(Some("User"), None)).await?
            }
        };
        Ok(apps.into_iter().collect())
    }

    /// Odinstalowuje aplikację (razem z jej danymi).
    pub async fn uninstall(&mut self, bundle_id: &str) -> Result<(), String> {
        match self {
            Device::Lockdown(provider) => {
                let mut client = timed(
                    "Usługa instalacji",
                    InstallationProxyClient::connect(provider),
                )
                .await?;
                client.uninstall(bundle_id, None).await
            }
            Device::Remote(adapter, handshake) => {
                let mut client = timed(
                    "Usługa instalacji przez RSD",
                    InstallationProxyClient::connect_rsd(adapter, handshake),
                )
                .await?;
                client.uninstall(bundle_id, None).await
            }
        }
        .map_err(|e| format!("Odinstalowanie starej wersji nieudane: {e}"))
    }

    /// Instaluje same profile (bez ponownej instalacji aplikacji): to jest odświeżenie.
    pub async fn install_profiles(&mut self, profiles: Vec<Vec<u8>>) -> Result<(), String> {
        match self {
            Device::Lockdown(provider) => {
                let mut client =
                    timed("Usługa profili", MisagentClient::connect(provider)).await?;
                for profile in profiles {
                    timed("Instalacja profilu", client.install(profile)).await?;
                }
            }
            Device::Remote(adapter, handshake) => {
                let mut client = timed(
                    "Usługa profili przez RSD",
                    MisagentClient::connect_rsd(adapter, handshake),
                )
                .await?;
                for profile in profiles {
                    timed("Instalacja profilu", client.install(profile)).await?;
                }
            }
        }
        Ok(())
    }
}
