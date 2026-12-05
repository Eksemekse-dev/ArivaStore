//! Rdzeń ArivaStore. Małe C ABI: wejście i wyjście to JSON.
//!
//! Każda odpowiedź ma postać `{"ok": ...}` albo `{"error": "..."}`.
//! Wszystkie funkcje blokują, więc wywołuj je poza głównym wątkiem.

mod device;

use std::{
    ffi::{CStr, CString, c_char, c_void},
    path::{Path, PathBuf},
    sync::OnceLock,
};

use isideload::{
    anisette::{AnisetteClientInfo, remote_v3::RemoteV3AnisetteProvider},
    auth::apple_account::{AppleAccount, TwoFactorCallbackParams, TwoFactorCallbackResponse},
    dev::{developer_session::DeveloperSession, devices::DevicesApi},
    sideload::{
        SideloaderBuilder, TeamSelection, builder::MaxCertsBehavior, sideloader::Sideloader,
    },
    util::{
        callbacks::{ExtensionsBehaviorCallbackBox, MaxCertsCallbackBox},
        fs_storage::FsStorage,
    },
};
use serde::Deserialize;
use serde_json::{Value, json};
use tokio::{runtime::Runtime, sync::Mutex};

type Store = Sideloader<MaxCertsCallbackBox, ExtensionsBehaviorCallbackBox>;

/// Zwraca JSON z odpowiedzią na pytanie o kod 2FA. Bufor należy do wywołującego
/// i musi być zaalokowany przez `malloc` (np. `strdup`).
pub type TwoFactorFn = extern "C" fn(ctx: *mut c_void, params: *const c_char) -> *mut c_char;
pub type ProgressFn = extern "C" fn(ctx: *mut c_void, fraction: f64);

unsafe extern "C" {
    fn free(ptr: *mut c_void);
}

#[derive(Clone, Copy)]
struct Ctx(*mut c_void);
// Swift gwarantuje, że kontekst żyje do końca wywołania i jest bezpieczny wątkowo.
unsafe impl Send for Ctx {}
unsafe impl Sync for Ctx {}
impl Ctx {
    fn ptr(self) -> *mut c_void {
        self.0
    }
}

#[derive(Deserialize)]
struct LoginRequest {
    data_dir: PathBuf,
    email: String,
    password: String,
    #[serde(default)]
    anisette_url: String,
    #[serde(default)]
    client_info: String,
    #[serde(default)]
    user_agent: String,
    #[serde(default)]
    allow_revoke: bool,
}

#[derive(Deserialize)]
struct DeviceRequest {
    pairing_path: PathBuf,
    device_ip: String,
    rp_port: u16,
    #[serde(default)]
    fallback_ips: Vec<String>,
}

#[derive(Deserialize)]
struct InstallRequest {
    ipa_path: PathBuf,
    #[serde(flatten)]
    device: DeviceRequest,
}

fn runtime() -> &'static Runtime {
    static RUNTIME: OnceLock<Runtime> = OnceLock::new();
    RUNTIME.get_or_init(|| {
        #[allow(deprecated)] // isideload używa tego samego dostawcy (ring)
        let _ = rustls::crypto::ring::default_provider().install_default();
        let _ = isideload::init();
        Runtime::new().expect("tokio runtime")
    })
}

fn session() -> &'static Mutex<Option<Store>> {
    static SESSION: OnceLock<Mutex<Option<Store>>> = OnceLock::new();
    SESSION.get_or_init(|| Mutex::new(None))
}

fn respond(result: Result<Value, String>) -> *mut c_char {
    let value = match result {
        Ok(v) => json!({ "ok": v }),
        Err(e) => json!({ "error": e }),
    };
    CString::new(value.to_string())
        .map(CString::into_raw)
        .unwrap_or(std::ptr::null_mut())
}

unsafe fn parse<T: for<'a> Deserialize<'a>>(input: *const c_char) -> Result<T, String> {
    if input.is_null() {
        return Err("puste żądanie".into());
    }
    let text = unsafe { CStr::from_ptr(input) }
        .to_str()
        .map_err(|e| e.to_string())?;
    serde_json::from_str(text).map_err(|e| format!("błędne żądanie: {e}"))
}

fn ask_two_factor(
    callback: TwoFactorFn,
    ctx: Ctx,
    params: &TwoFactorCallbackParams,
) -> TwoFactorCallbackResponse {
    let Some(params) = serde_json::to_string(params)
        .ok()
        .and_then(|s| CString::new(s).ok())
    else {
        return TwoFactorCallbackResponse::Abort;
    };
    let reply = callback(ctx.ptr(), params.as_ptr());
    if reply.is_null() {
        return TwoFactorCallbackResponse::Abort;
    }
    let parsed = unsafe { CStr::from_ptr(reply) }
        .to_str()
        .ok()
        .and_then(|s| serde_json::from_str(s).ok());
    unsafe { free(reply.cast()) };
    parsed.unwrap_or(TwoFactorCallbackResponse::Abort)
}

async fn login(req: LoginRequest, callback: TwoFactorFn, ctx: Ctx) -> Result<Value, String> {
    std::fs::create_dir_all(&req.data_dir).map_err(|e| e.to_string())?;
    let storage = || Box::new(FsStorage::new(req.data_dir.clone()));

    let mut anisette = RemoteV3AnisetteProvider::default_provider()
        .map_err(|e| e.to_string())?
        .set_storage(storage());
    if !req.anisette_url.is_empty() {
        anisette = anisette.set_url(req.anisette_url.trim_end_matches('/'));
    }
    // Pozwala obejść kolejną zmianę po stronie Apple bez nowej wersji aplikacji.
    if !req.client_info.is_empty() && !req.user_agent.is_empty() {
        anisette = anisette.set_client_info_override(Some(AnisetteClientInfo {
            client_info: req.client_info.clone(),
            user_agent: req.user_agent.clone(),
        }));
    }

    let mut account = AppleAccount::builder(&req.email)
        .anisette_provider(anisette)
        .login(&req.password, move |params: TwoFactorCallbackParams| async move {
            // Czekanie na użytkownika nie może blokować wątków tokio.
            Ok(tokio::task::block_in_place(|| {
                ask_two_factor(callback, ctx, &params)
            }))
        })
        .await
        .map_err(|e| format!("Logowanie nieudane: {e}"))?;

    let developer = DeveloperSession::from_account(&mut account)
        .await
        .map_err(|e| format!("Brak sesji deweloperskiej: {e}"))?;

    let certs: MaxCertsBehavior<MaxCertsCallbackBox> = if req.allow_revoke {
        MaxCertsBehavior::Revoke
    } else {
        MaxCertsBehavior::Error
    };
    let mut store: Store = SideloaderBuilder::new(developer, req.email.clone())
        .team_selection(TeamSelection::First)
        .max_certs_behavior(certs)
        .storage(storage())
        .machine_name("ArivaStore".to_string())
        .build();

    let team = store
        .get_team()
        .await
        .map_err(|e| format!("Nie można pobrać zespołu: {e}"))?;
    let result = json!({ "team_id": team.team_id, "team_name": team.name });
    *session().lock().await = Some(store);
    Ok(result)
}

/// Odczytuje bundle id, wersję i datę wygaśnięcia z podpisanej aplikacji.
fn describe(app: &Path) -> Value {
    let info = plist::Value::from_file(app.join("Info.plist"))
        .ok()
        .and_then(plist::Value::into_dictionary)
        .unwrap_or_default();
    let text = |key: &str| info.get(key).and_then(plist::Value::as_string);
    json!({
        "bundle_id": text("CFBundleIdentifier"),
        "name": text("CFBundleDisplayName").or_else(|| text("CFBundleName")),
        "version": text("CFBundleShortVersionString"),
        "expires": std::fs::read(app.join("embedded.mobileprovision"))
            .ok()
            .and_then(|bytes| expiration(&bytes)),
    })
}

/// Profil to plist XML opakowany w CMS; wycinamy sam plist.
fn expiration(profile: &[u8]) -> Option<String> {
    let find = |needle: &[u8]| profile.windows(needle.len()).position(|w| w == needle);
    let start = find(b"<?xml")?;
    let end = find(b"</plist>")? + b"</plist>".len();
    let dict = plist::from_bytes::<plist::Dictionary>(profile.get(start..end)?).ok()?;
    Some(dict.get("ExpirationDate")?.as_date()?.to_xml_format())
}

async fn install(req: InstallRequest, progress: ProgressFn, ctx: Ctx) -> Result<Value, String> {
    let mut guard = session().lock().await;
    let store = guard.as_mut().ok_or("Najpierw zaloguj się na Apple ID")?;

    let d = &req.device;
    let mut device =
        device::Device::connect(&d.pairing_path, &d.device_ip, d.rp_port, &d.fallback_ips).await?;
    let info = device.info().await?;
    progress(ctx.ptr(), 0.05);

    let team = store.get_team().await.map_err(|e| e.to_string())?;
    store
        .get_dev_session()
        .ensure_device_registered(&team, &info.name, &info.udid, None)
        .await
        .map_err(|e| format!("Rejestracja urządzenia nieudana: {e}"))?;

    let report = move |p: f32| async move { progress(ctx.ptr(), 0.05 + f64::from(p) * 0.55) };
    let (app, _) = store
        .sign_app(
            req.ipa_path.clone(),
            Some(team),
            false,
            Some(report),
            None,
            Some(&info.udid),
        )
        .await
        .map_err(|e| format!("Podpisywanie nieudane: {e}"))?;

    let description = describe(&app);
    let result = device
        .install(&app, move |percent| {
            progress(ctx.ptr(), 0.6 + percent as f64 * 0.004)
        })
        .await;
    let _ = std::fs::remove_dir_all(&app);
    result.map(|()| description)
}

/// # Safety
/// `request` to poprawny napis C, a `callback` i `ctx` żyją do powrotu funkcji.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ariva_login(
    request: *const c_char,
    callback: TwoFactorFn,
    ctx: *mut c_void,
) -> *mut c_char {
    let ctx = Ctx(ctx);
    respond(unsafe { parse(request) }.and_then(|req| runtime().block_on(login(req, callback, ctx))))
}

#[unsafe(no_mangle)]
pub extern "C" fn ariva_logout() {
    runtime().block_on(async { *session().lock().await = None });
}

/// # Safety
/// `request` to poprawny napis C.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ariva_check_device(request: *const c_char) -> *mut c_char {
    respond(unsafe { parse::<DeviceRequest>(request) }.and_then(|d| {
        runtime().block_on(async {
            let mut device = device::Device::connect(
                &d.pairing_path,
                &d.device_ip,
                d.rp_port,
                &d.fallback_ips,
            )
            .await?;
            let info = device.info().await?;
            Ok(json!({ "name": info.name, "udid": info.udid }))
        })
    }))
}

/// # Safety
/// `request` to poprawny napis C, a `progress` i `ctx` żyją do powrotu funkcji.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ariva_install(
    request: *const c_char,
    progress: ProgressFn,
    ctx: *mut c_void,
) -> *mut c_char {
    let ctx = Ctx(ctx);
    respond(
        unsafe { parse(request) }
            .and_then(|req| runtime().block_on(install(req, progress, ctx))),
    )
}

/// # Safety
/// `value` pochodzi z funkcji `ariva_*` i nie został jeszcze zwolniony.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ariva_free(value: *mut c_char) {
    if !value.is_null() {
        drop(unsafe { CString::from_raw(value) });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn expiration_is_read_from_wrapped_profile() {
        let profile = b"\x30\x82junk<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>ExpirationDate</key><date>2026-12-12T10:00:00Z</date></dict></plist>junk";
        assert_eq!(expiration(profile).as_deref(), Some("2026-12-12T10:00:00Z"));
        assert_eq!(expiration(b"nothing"), None);
    }

    #[test]
    fn two_factor_replies_match_swift_encoding() {
        for (text, ok) in [
            (r#"{"SubmitCode":"123456"}"#, true),
            (r#"{"SendSms":1}"#, true),
            (r#""SendToDevices""#, true),
            (r#""ResendCode""#, true),
            (r#""Abort""#, true),
            (r#"{"Nope":1}"#, false),
        ] {
            assert_eq!(serde_json::from_str::<TwoFactorCallbackResponse>(text).is_ok(), ok, "{text}");
        }
    }

    #[test]
    fn requests_without_session_or_input_fail_cleanly() {
        let out = unsafe { ariva_check_device(std::ptr::null()) };
        let text = unsafe { CStr::from_ptr(out) }.to_str().unwrap().to_string();
        unsafe { ariva_free(out) };
        assert!(text.contains("error"));
    }
}
