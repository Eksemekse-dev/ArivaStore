//! Rdzeń ArivaStore. Małe C ABI: wejście i wyjście to JSON.
//!
//! Każda odpowiedź ma postać `{"ok": ...}` albo `{"error": "..."}`.
//! Wszystkie funkcje blokują, więc wywołuj je poza głównym wątkiem.

mod device;
mod macho;
mod mods;
mod pair;

use std::{
    ffi::{CStr, CString, c_char, c_void},
    path::{Path, PathBuf},
    sync::{Mutex as StdMutex, OnceLock},
};

use isideload::{
    anisette::{AnisetteClientInfo, remote_v3::RemoteV3AnisetteProvider},
    auth::apple_account::{AppleAccount, TwoFactorCallbackParams, TwoFactorCallbackResponse},
    dev::{
        certificates::DevelopmentCertificate, developer_session::DeveloperSession,
        devices::DevicesApi,
    },
    sideload::{
        SideloaderBuilder, TeamSelection, builder::MaxCertsBehavior,
        cert_identity::CertificateIdentity, sideloader::Sideloader,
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

/// Pytanie do użytkownika (kod 2FA albo wybór certyfikatu); zwraca JSON. Bufor należy do wywołującego
/// i musi być zaalokowany przez `malloc` (np. `strdup`).
pub type AskFn = extern "C" fn(ctx: *mut c_void, params: *const c_char) -> *mut c_char;
pub type ProgressEventFn = extern "C" fn(ctx: *mut c_void, event: *const c_char);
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
    #[serde(default)]
    mods: mods::Mods,
    #[serde(default)]
    increased_memory_limit: bool,
    /// Numer seryjny certyfikatu, którym aplikacja była podpisana przy instalacji.
    #[serde(default)]
    expected_cert: Option<String>,
    #[serde(flatten)]
    device: DeviceRequest,
}

#[derive(Deserialize)]
struct UnpackRequest {
    ipa_path: PathBuf,
    dest_dir: PathBuf,
}

#[derive(Clone)]
struct SessionMeta {
    data_dir: PathBuf,
    email: String,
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

fn session_meta() -> &'static Mutex<Option<SessionMeta>> {
    static META: OnceLock<Mutex<Option<SessionMeta>>> = OnceLock::new();
    META.get_or_init(|| Mutex::new(None))
}

fn respond(result: Result<Value, String>) -> *mut c_char {
    let value = match result {
        Ok(v) => json!({ "ok": v }),
        Err(e) => json!({ "error": readable(&e) }),
    };
    CString::new(value.to_string())
        .map(CString::into_raw)
        .unwrap_or(std::ptr::null_mut())
}

unsafe fn parse<T: for<'a> Deserialize<'a>>(input: *const c_char) -> Result<T, String> {
    if input.is_null() {
        return Err("Empty request".into());
    }
    let text = unsafe { CStr::from_ptr(input) }
        .to_str()
        .map_err(|e| e.to_string())?;
    serde_json::from_str(text).map_err(|e| format!("Invalid request: {e}"))
}

fn ask<T: for<'a> Deserialize<'a>>(
    callback: AskFn,
    ctx: Ctx,
    params: &impl serde::Serialize,
) -> Option<T> {
    let params = CString::new(serde_json::to_string(params).ok()?).ok()?;
    let reply = callback(ctx.ptr(), params.as_ptr());
    if reply.is_null() {
        return None;
    }
    let parsed = unsafe { CStr::from_ptr(reply) }
        .to_str()
        .ok()
        .and_then(|s| serde_json::from_str(s).ok());
    unsafe { free(reply.cast()) };
    parsed
}

/// Biblioteka pyta o certyfikaty przez callback zapisany przy logowaniu,
/// a okno w aplikacji jest dostępne tylko w trakcie instalacji.
fn certificate_prompt() -> &'static StdMutex<Option<(AskFn, Ctx)>> {
    static PROMPT: OnceLock<StdMutex<Option<(AskFn, Ctx)>>> = OnceLock::new();
    PROMPT.get_or_init(|| StdMutex::new(None))
}

/// Pytamy o jeden certyfikat naraz; `None` oznacza rezygnację.
fn choose_certificate(certs: Vec<DevelopmentCertificate>) -> Option<Vec<String>> {
    let (callback, ctx) = (*certificate_prompt().lock().ok()?)?;
    let list: Vec<Value> = certs
        .iter()
        .filter_map(|c| {
            Some(json!({
                "serial": c.serial_number.as_ref()?,
                "name": c.name,
                "machine": c.machine_name,
            }))
        })
        .collect();
    ask::<String>(callback, ctx, &list).map(|serial| vec![serial])
}

/// Usuwa z raportu błędu ścieżki do plików źródłowych z maszyny budującej.
fn readable(error: &str) -> String {
    let lines: Vec<&str> = error
        .lines()
        .filter(|line| !line.contains(".rs:"))
        .map(|line| line.trim_matches(|c: char| " ●│├╰─|".contains(c)))
        .filter(|line| !line.is_empty())
        .collect();
    lines.join("\n")
}

async fn login(req: LoginRequest, callback: AskFn, ctx: Ctx) -> Result<Value, String> {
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

    let ani_desc = if req.anisette_url.trim().is_empty() {
        "default"
    } else {
        req.anisette_url.trim()
    };
    let client_desc = if !req.client_info.is_empty() && !req.user_agent.is_empty() {
        "override"
    } else {
        "default"
    };
    let email = req.email.trim().to_lowercase();
    let mut account = AppleAccount::builder(&email)
        .anisette_provider(anisette)
        .login(&req.password, move |params: TwoFactorCallbackParams| async move {
            // Czekanie na użytkownika nie może blokować wątków tokio.
            Ok(tokio::task::block_in_place(|| {
                ask(callback, ctx, &params).unwrap_or(TwoFactorCallbackResponse::Abort)
            }))
        })
        .await
        .map_err(|e| format!("Sign-in failed: {e}\n[isideload=1.0.2-ariva, anisette={ani_desc}, client={client_desc}]"))?;

    let developer = DeveloperSession::from_account(&mut account)
        .await
        .map_err(|e| format!("Missing developer session: {e}"))?;

    let certs: MaxCertsBehavior<MaxCertsCallbackBox> =
        MaxCertsBehavior::Prompt(Box::new(|certs| {
            Box::pin(async move {
                Ok(tokio::task::block_in_place(|| choose_certificate(certs)))
            })
        }));
    let mut store: Store = SideloaderBuilder::new(developer, email.clone())
        .team_selection(TeamSelection::First)
        .max_certs_behavior(certs)
        .storage(storage())
        .machine_name("ArivaStore".to_string())
        .build();

    let team = store
        .get_team()
        .await
        .map_err(|e| format!("Failed to fetch team: {e}"))?;
    let result = json!({ "team_id": team.team_id, "team_name": team.name });
    *session().lock().await = Some(store);
    *session_meta().lock().await = Some(SessionMeta {
        data_dir: req.data_dir,
        email,
    });
    Ok(result)
}

fn first_url_scheme(info: &plist::Dictionary) -> Option<String> {
    info.get("CFBundleURLTypes")?
        .as_array()?
        .iter()
        .filter_map(plist::Value::as_dictionary)
        .filter_map(|dict| dict.get("CFBundleURLSchemes")?.as_array())
        .flat_map(|arr| arr.iter())
        .filter_map(plist::Value::as_string)
        .map(str::to_string)
        .next()
}

/// Odczytuje dane podpisanej aplikacji i jej profilu.
fn describe(app: &Path) -> Value {
    let info = plist::Value::from_file(app.join("Info.plist"))
        .ok()
        .and_then(plist::Value::into_dictionary)
        .unwrap_or_default();
    let text = |key: &str| info.get(key).and_then(plist::Value::as_string);
    let profile = std::fs::read(app.join("embedded.mobileprovision"))
        .ok()
        .and_then(|bytes| parse_profile(&bytes));
    json!({
        "bundle_id": text("CFBundleIdentifier"),
        "name": text("CFBundleDisplayName").or_else(|| text("CFBundleName")),
        "version": text("CFBundleShortVersionString"),
        "expires": profile
            .as_ref()
            .and_then(|p| p.get("ExpirationDate")?.as_date())
            .map(|date| date.to_xml_format()),
        // Sprawdzamy w profilu, czy Apple naprawdę przyznało uprawnienie.
        "memory_limit": profile.as_ref().is_some_and(has_memory_limit),
        "url_scheme": first_url_scheme(&info),
    })
}

/// Profil to plist XML opakowany w CMS; wycinamy sam plist.
fn parse_profile(profile: &[u8]) -> Option<plist::Dictionary> {
    let find = |needle: &[u8]| profile.windows(needle.len()).position(|w| w == needle);
    let start = find(b"<?xml")?;
    let end = find(b"</plist>")? + b"</plist>".len();
    plist::from_bytes(profile.get(start..end)?).ok()
}

fn has_memory_limit(profile: &plist::Dictionary) -> bool {
    profile
        .get("Entitlements")
        .and_then(plist::Value::as_dictionary)
        .and_then(|e| e.get("com.apple.developer.kernel.increased-memory-limit"))
        .and_then(plist::Value::as_boolean)
        .unwrap_or(false)
}

/// Podpisuje IPA; `isideload` 1.0+ automatycznie odczytuje uprawnienia z pliku Mach-O.
async fn sign_with_fallback<F, Fut>(
    store: &mut Store,
    team: &isideload::dev::teams::DeveloperTeam,
    udid: &str,
    req: &InstallRequest,
    work: &Path,
    report: Option<F>,
) -> Result<(PathBuf, bool), String>
where
    F: Fn(f32) -> Fut + Clone,
    Fut: std::future::Future<Output = ()>,
{
    let source = mods::prepare(&req.ipa_path, work, &req.mods)?;
    let (app, _) = store
        .sign_app(
            source,
            Some(team.clone()),
            report,
            None,
            Some(udid),
        )
        .await
        .map_err(|e| format!("Signing failed: {e}"))?;
    Ok((app, req.increased_memory_limit))
}

async fn install(req: InstallRequest, progress: ProgressFn, ctx: Ctx) -> Result<Value, String> {
    let mut guard = session().lock().await;
    let store = guard.as_mut().ok_or("Sign in with your Apple ID first")?;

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
        .map_err(|e| format!("Device registration failed: {e}"))?;

    let report = move |p: f32| async move { progress(ctx.ptr(), 0.05 + f64::from(p) * 0.55) };
    let work = std::env::temp_dir().join("ariva-work");
    let (app, _) = sign_with_fallback(store, &team, &info.udid, &req, &work, Some(report)).await?;

    let mut description = describe(&app);
    description["cert"] = json!(
        current_identity(store, &team)
            .await
            .map(|i| i.certificate.tbs_certificate.serial_number.to_string())
            .unwrap_or_default()
    );
    // Stara kopia z innym ID (np. podpisana innym kontem) nie zostanie zastąpiona i zajęłaby
    // kolejny z 3 slotów darmowego konta. Usuwamy ją, żeby nowa wersja stanęła na jej miejscu.
    let new_id = description["bundle_id"].as_str().unwrap_or_default().to_string();
    let base = mods::without_team_suffix(&new_id).to_string();
    // Przy przepisywaniu samego ArivaStore (katalog) niczego nie usuwamy: to działająca aplikacja.
    if !base.is_empty() && !req.ipa_path.is_dir() {
        let apps = device.list_apps().await.unwrap_or_default();
        for (id, _) in apps {
            if id != new_id && mods::without_team_suffix(&id) == base {
                device.uninstall(&id).await?;
            }
        }
    }
    let result = device
        .install(&app, move |percent| {
            progress(ctx.ptr(), 0.6 + percent as f64 * 0.004)
        })
        .await;
    let _ = std::fs::remove_dir_all(&app);
    let _ = std::fs::remove_dir_all(&work);
    result.map(|()| description)
}

/// # Safety
/// `request` to poprawny napis C, a `callback` i `ctx` żyją do powrotu funkcji.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ariva_login(
    request: *const c_char,
    callback: AskFn,
    ctx: *mut c_void,
) -> *mut c_char {
    let ctx = Ctx(ctx);
    respond(unsafe { parse(request) }.and_then(|req| runtime().block_on(login(req, callback, ctx))))
}

#[unsafe(no_mangle)]
pub extern "C" fn ariva_logout() {
    runtime().block_on(async {
        *session().lock().await = None;
        *session_meta().lock().await = None;
    });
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

/// Odświeża aplikację: podpisuje ją tym samym certyfikatem i instaluje wyłącznie nowe profile.
/// Aplikacja nie jest instalowana ponownie, więc zostają jej dane.
async fn refresh(req: InstallRequest, progress: ProgressFn, ctx: Ctx) -> Result<Value, String> {
    let mut guard = session().lock().await;
    let store = guard.as_mut().ok_or("Sign in with your Apple ID first")?;

    let d = &req.device;
    let mut device =
        device::Device::connect(&d.pairing_path, &d.device_ip, d.rp_port, &d.fallback_ips).await?;
    let info = device.info().await?;
    progress(ctx.ptr(), 0.05);

    let team = store.get_team().await.map_err(|e| e.to_string())?;
    let report = move |p: f32| async move { progress(ctx.ptr(), 0.05 + f64::from(p) * 0.8) };
    let work = std::env::temp_dir().join("ariva-work-refresh");
    let (app, _) = sign_with_fallback(store, &team, &info.udid, &req, &work, Some(report)).await?;

    let mut profiles = Vec::new();
    let mut folders = vec![app.clone()];
    for sub in ["PlugIns", "Extensions"] {
        if let Ok(entries) = std::fs::read_dir(app.join(sub)) {
            folders.extend(entries.filter_map(Result::ok).map(|e| e.path()));
        }
    }
    for folder in folders {
        if let Ok(bytes) = std::fs::read(folder.join("embedded.mobileprovision")) {
            profiles.push(bytes);
        }
    }
    let mut description = describe(&app);
    let cert = current_identity(store, &team)
        .await
        .map(|i| i.certificate.tbs_certificate.serial_number.to_string())
        .unwrap_or_default();
    // Sam profil wystarcza tylko wtedy, gdy certyfikat się nie zmienił. W przeciwnym razie
    // stary podpis aplikacji nie pasowałby do nowego profilu, więc instalujemy ją od nowa.
    let same_cert = req.expected_cert.as_deref() == Some(cert.as_str()) && !cert.is_empty();
    let result = if same_cert {
        if profiles.is_empty() {
            Err("No provisioning profile found after signing".to_string())
        } else {
            device.install_profiles(profiles).await
        }
    } else {
        device
            .install(&app, move |percent| progress(ctx.ptr(), 0.85 + percent as f64 * 0.0015))
            .await
    };
    let _ = std::fs::remove_dir_all(&app);
    let _ = std::fs::remove_dir_all(&work);
    result?;
    progress(ctx.ptr(), 1.0);
    description["cert"] = json!(cert);
    description["reinstalled"] = json!(!same_cert);
    Ok(description)
}

/// # Safety
/// Jak `ariva_install`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ariva_refresh(
    request: *const c_char,
    progress: ProgressFn,
    choose: AskFn,
    ctx: *mut c_void,
) -> *mut c_char {
    let ctx = Ctx(ctx);
    if let Ok(mut prompt) = certificate_prompt().lock() {
        *prompt = Some((choose, ctx));
    }
    let response = respond(
        unsafe { parse(request) }
            .and_then(|req| runtime().block_on(refresh(req, progress, ctx))),
    );
    if let Ok(mut prompt) = certificate_prompt().lock() {
        *prompt = None;
    }
    response
}

/// Aplikacje z iPhone'a, które można debugować (mają `get-task-allow`).
async fn list_apps(d: DeviceRequest) -> Result<Value, String> {
    let mut device =
        device::Device::connect(&d.pairing_path, &d.device_ip, d.rp_port, &d.fallback_ips).await?;
    let mut apps = Vec::new();
    for (bundle_id, value) in device.list_apps().await? {
        let Some(info) = value.as_dictionary() else {
            continue;
        };
        let text = |key: &str| info.get(key).and_then(plist::Value::as_string);
        let debuggable = info
            .get("Entitlements")
            .and_then(plist::Value::as_dictionary)
            .and_then(|e| e.get("get-task-allow"))
            .and_then(plist::Value::as_boolean)
            .unwrap_or(false);
        apps.push(json!({
            "bundle_id": bundle_id,
            "name": text("CFBundleDisplayName").or_else(|| text("CFBundleName")).unwrap_or(&bundle_id),
            "version": text("CFBundleShortVersionString"),
            "debuggable": debuggable,
        }));
    }
    apps.sort_by_key(|a| a["name"].as_str().unwrap_or_default().to_lowercase());
    Ok(Value::Array(apps))
}

/// # Safety
/// `request` to poprawny napis C.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ariva_list_apps(request: *const c_char) -> *mut c_char {
    respond(
        unsafe { parse::<DeviceRequest>(request) }
            .and_then(|d| runtime().block_on(list_apps(d))),
    )
}

/// # Safety
/// `request` to poprawny napis C, a `progress` i `ctx` żyją do powrotu funkcji.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ariva_install(
    request: *const c_char,
    progress: ProgressFn,
    choose: AskFn,
    ctx: *mut c_void,
) -> *mut c_char {
    let ctx = Ctx(ctx);
    if let Ok(mut prompt) = certificate_prompt().lock() {
        *prompt = Some((choose, ctx));
    }
    let response = respond(
        unsafe { parse(request) }
            .and_then(|req| runtime().block_on(install(req, progress, ctx))),
    );
    if let Ok(mut prompt) = certificate_prompt().lock() {
        *prompt = None;
    }
    response
}

fn unpack_ipa(req: UnpackRequest) -> Result<Value, String> {
    let _ = std::fs::remove_dir_all(&req.dest_dir);
    std::fs::create_dir_all(&req.dest_dir).map_err(|e| format!("Cannot create directory: {e}"))?;
    let file = std::fs::File::open(&req.ipa_path)
        .map_err(|e| format!("Cannot open IPA file: {e}"))?;
    zip::ZipArchive::new(file)
        .and_then(|mut archive| archive.extract(&req.dest_dir))
        .map_err(|e| format!("Cannot extract IPA: {e}"))?;

    let app = std::fs::read_dir(req.dest_dir.join("Payload"))
        .map_err(|_| "IPA is missing the Payload folder")?
        .filter_map(Result::ok)
        .map(|entry| entry.path())
        .find(|path| path.is_dir() && path.extension().is_some_and(|e| e == "app"))
        .ok_or("No .app bundle found in IPA")?;

    let mut info = plist::Value::from_file(app.join("Info.plist"))
        .ok()
        .and_then(plist::Value::into_dictionary)
        .unwrap_or_default();
    if let Some(exe_name) = info.get("CFBundleExecutable").and_then(plist::Value::as_string).map(str::to_string) {
        if let Ok(Some(entry_offset)) = macho::convert_to_dylib(&app.join(&exe_name)) {
            info.insert(
                "ArivaEntryOffset".to_string(),
                plist::Value::Integer((entry_offset as i64).into()),
            );
            let _ = plist::Value::Dictionary(info.clone()).to_file_binary(app.join("Info.plist"));
        }
    }
    let text = |key: &str| info.get(key).and_then(plist::Value::as_string);

    Ok(json!({
        "bundle_id": text("CFBundleIdentifier"),
        "name": text("CFBundleDisplayName").or_else(|| text("CFBundleName")),
        "version": text("CFBundleShortVersionString"),
        "executable": text("CFBundleExecutable"),
        "app_path": app.to_string_lossy(),
        "url_scheme": first_url_scheme(&info),
    }))
}

/// Certyfikat podpisujący tej sesji (ten sam, którego używa `sign_app`).
async fn current_identity(store: &mut Store, team: &isideload::dev::teams::DeveloperTeam) -> Result<CertificateIdentity, String> {
    let meta = session_meta()
        .lock()
        .await
        .clone()
        .ok_or("Missing sign-in session. Please sign in again in Settings.")?;
    let storage = FsStorage::new(meta.data_dir);
    let max_certs: MaxCertsBehavior<MaxCertsCallbackBox> =
        MaxCertsBehavior::Prompt(Box::new(|certs| {
            Box::pin(async move {
                Ok(tokio::task::block_in_place(|| choose_certificate(certs)))
            })
        }));
    CertificateIdentity::retrieve(
        "ArivaStore",
        &meta.email,
        store.get_dev_session(),
        team,
        &storage,
        &max_certs,
    )
    .await
    .map_err(|e| format!("Cannot fetch signing certificate: {e}"))
}

/// Certyfikat ArivaStore (z kluczem) jako .p12 dla silnika LiveContainer.
async fn export_certificate() -> Result<Value, String> {
    let mut guard = session().lock().await;
    let store = guard.as_mut().ok_or("Sign in with your Apple ID in Settings.")?;
    let team = store.get_team().await.map_err(|e| e.to_string())?;
    let identity = current_identity(store, &team).await?;

    let password = "ariva";
    let p12 = identity
        .as_p12(password)
        .await
        .map_err(|e| format!("Failed to export .p12 certificate: {e}"))?;
    let p12_hex: String = p12.iter().map(|b| format!("{b:02x}")).collect();

    Ok(json!({
        "team_id": team.team_id,
        "p12_hex": p12_hex,
        "password": password,
    }))
}

/// # Safety
/// `choose` musi być poprawną funkcją, a `ctx` żyć do końca wywołania.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ariva_export_certificate(choose: AskFn, ctx: *mut c_void) -> *mut c_char {
    if let Ok(mut prompt) = certificate_prompt().lock() {
        *prompt = Some((choose, Ctx(ctx)));
    }
    let response = respond(runtime().block_on(export_certificate()));
    if let Ok(mut prompt) = certificate_prompt().lock() {
        *prompt = None;
    }
    response
}

/// # Safety
/// `request` to poprawny napis C.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ariva_unpack_ipa(request: *const c_char) -> *mut c_char {
    respond(unsafe { parse::<UnpackRequest>(request) }.and_then(unpack_ipa))
}

/// Zapisuje ikonę aplikacji z pliku IPA do `out`.
///
/// # Safety
/// `ipa` i `out` to poprawne napisy C.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ariva_ipa_icon(ipa: *const c_char, out: *const c_char) -> bool {
    if ipa.is_null() || out.is_null() {
        return false;
    }
    let path = |p: *const c_char| unsafe { std::ffi::CStr::from_ptr(p) }.to_string_lossy().into_owned();
    mods::extract_icon(path(ipa).as_ref(), path(out).as_ref()).is_ok()
}

/// # Safety
/// `value` pochodzi z funkcji `ariva_*` i nie został jeszcze zwolniony.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ariva_free(value: *mut c_char) {
    if !value.is_null() {
        drop(unsafe { CString::from_raw(value) });
    }
}

/// Parowanie na samym iPhonie. Blokuje do końca parowania; `event` dostaje JSON ze stanem.
///
/// # Safety
/// `request` to ważny napis C, a `ctx` żyje do powrotu z funkcji.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ariva_pair_host(
    request: *const c_char,
    event: ProgressEventFn,
    ctx: *mut c_void,
) -> *mut c_char {
    let ctx = Ctx(ctx);
    respond(unsafe { parse::<pair::PairRequest>(request) }.and_then(|req| {
        runtime().block_on(pair::pair(req, move |value| {
            if let Ok(text) = CString::new(value.to_string()) {
                event(ctx.ptr(), text.as_ptr());
            }
        }))
    }))
}

#[unsafe(no_mangle)]
pub extern "C" fn ariva_pair_cancel() {
    pair::cancel();
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn wrapped_profile_is_read() {
        let profile = b"\x30\x82junk<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>Entitlements</key><dict><key>com.apple.developer.kernel.increased-memory-limit</key><true/></dict></dict></plist>junk";
        assert!(has_memory_limit(&parse_profile(profile).unwrap()));
        assert!(!has_memory_limit(&plist::Dictionary::new()));
        assert!(parse_profile(b"nothing").is_none());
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
    fn build_paths_are_removed_from_errors() {
        let report = " ● Failed to retrieve certificate identity\n ├ /Users/runner/x/sideloader.rs:101\n │\n ● Developer error 7460: Maximum number of certificates reached\n ╰ /Users/runner/x/cert_identity.rs:410\n";
        assert_eq!(
            readable(report),
            "Failed to retrieve certificate identity\nDeveloper error 7460: Maximum number of certificates reached"
        );
        assert_eq!(readable("Zwykły błąd"), "Zwykły błąd");
    }

    #[test]
    fn requests_without_session_or_input_fail_cleanly() {
        let out = unsafe { ariva_check_device(std::ptr::null()) };
        let text = unsafe { CStr::from_ptr(out) }.to_str().unwrap().to_string();
        unsafe { ariva_free(out) };
        assert!(text.contains("error"));
    }
}
