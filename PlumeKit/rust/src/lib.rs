//! C API over `plume_core` (claration/Impactor) for Feather.
//!
//! Every call is blocking: call it from a background thread. Parameters and results
//! travel as JSON strings, so the C surface stays tiny and the Swift side decodes
//! with `Codable`. Every returned string must be released with `plume_string_free`.
//!
//! Result envelope: `{"ok":true,"data":...}` or `{"ok":false,"error":"..."}`.

use std::{
    ffi::{CStr, CString, c_char, c_void},
    path::PathBuf,
    sync::OnceLock,
    time::{SystemTime, UNIX_EPOCH},
};

use plume_core::{
    AnisetteConfiguration, CertificateIdentity, MachO, MobileProvision,
    auth::{Account, TwoFactorAction, TwoFactorMethod, TwoFactorRequest},
    developer::DeveloperSession,
};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

/// Opaque handle to a signed-in developer session.
pub struct PlumeSession {
    inner: DeveloperSession,
}

/// Called when Apple asks for a 2FA code. Receives a JSON request
/// (`{"method":"device"|"sms","phones":[{"id":1,"number":"+33 •• •• •• 12"}]}`) and
/// returns a string allocated with `malloc`/`strdup` (Rust frees it with `free`):
/// `{"code":"123456"}`, `{"sms":<phone id>}` to ask for a code by SMS, or NULL to cancel.
/// It runs on the calling thread and may block while the user types the code.
pub type PlumeTwoFactorCallback =
    Option<unsafe extern "C" fn(ctx: *mut c_void, request_json: *const c_char) -> *mut c_char>;

fn runtime() -> &'static tokio::runtime::Runtime {
    static RT: OnceLock<tokio::runtime::Runtime> = OnceLock::new();
    RT.get_or_init(|| {
        // Both rustls backends end up in the dependency tree, so rustls cannot pick one
        // by itself and panics on the first TLS connection. Impactor does the same.
        let _ = rustls::crypto::ring::default_provider().install_default();
        tokio::runtime::Builder::new_multi_thread()
            .enable_all()
            .build()
            .expect("tokio runtime")
    })
}

// MARK: - JSON helpers

fn ok(data: Value) -> *mut c_char {
    to_c(json!({ "ok": true, "data": data }))
}

fn err(message: impl ToString) -> *mut c_char {
    to_c(json!({ "ok": false, "error": message.to_string() }))
}

fn to_c(value: Value) -> *mut c_char {
    CString::new(value.to_string())
        .unwrap_or_else(|_| CString::new(r#"{"ok":false,"error":"invalid string"}"#).unwrap())
        .into_raw()
}

unsafe fn parse<T: for<'de> Deserialize<'de>>(ptr: *const c_char) -> Result<T, String> {
    if ptr.is_null() {
        return Err("null parameters".into());
    }
    let s = unsafe { CStr::from_ptr(ptr) }
        .to_str()
        .map_err(|e| e.to_string())?;
    serde_json::from_str(s).map_err(|e| format!("invalid parameters: {e}"))
}

fn anisette_config(config_dir: &str) -> AnisetteConfiguration {
    // The remote anisette v3 server is omnisette's default (mac-ani.jkcoxson.com):
    // that version of omnisette has no setter for it.
    AnisetteConfiguration::default().set_configuration_path(PathBuf::from(config_dir).join("anisette"))
}

fn unix(time: SystemTime) -> u64 {
    time.duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0)
}

// MARK: - Sign in

#[derive(Deserialize)]
struct LoginParams {
    email: String,
    password: String,
    /// Writable directory for anisette state and signing keys (Application Support).
    config_dir: String,
}

#[derive(Serialize)]
struct SessionInfo {
    adsid: String,
    token: String,
}

struct TfaContext {
    callback: unsafe extern "C" fn(*mut c_void, *const c_char) -> *mut c_char,
    ctx: *mut c_void,
}

impl TfaContext {
    fn ask(&self, request: TwoFactorRequest) -> Result<TwoFactorAction, String> {
        let phones: Vec<Value> = request
            .trusted_phone_numbers
            .iter()
            .map(|p| json!({ "id": p.id, "number": p.number_with_dial_code }))
            .collect();
        let method = match request.method {
            TwoFactorMethod::Device => "device",
            TwoFactorMethod::Sms => "sms",
        };
        let req = CString::new(json!({ "method": method, "phones": phones }).to_string())
            .map_err(|e| e.to_string())?;

        let reply = unsafe { (self.callback)(self.ctx, req.as_ptr()) };
        if reply.is_null() {
            return Err("2FA cancelled".into());
        }
        let text = unsafe { CStr::from_ptr(reply) }.to_string_lossy().into_owned();
        unsafe { libc::free(reply as *mut c_void) };

        let value: Value = serde_json::from_str(&text).map_err(|e| e.to_string())?;
        if let Some(code) = value.get("code").and_then(Value::as_str) {
            Ok(TwoFactorAction::SubmitCode(code.to_string()))
        } else if let Some(id) = value.get("sms").and_then(Value::as_u64) {
            Ok(TwoFactorAction::SendSms(id as u32))
        } else {
            Err("invalid 2FA reply".into())
        }
    }
}

/// Signs in with an Apple ID. On success `*out_session` receives a handle, and the
/// result carries `adsid` and `token`: store them (Keychain) to restore the session
/// later with `plume_session_restore`, without asking for the password again.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn plume_login(
    params_json: *const c_char,
    two_factor: PlumeTwoFactorCallback,
    ctx: *mut c_void,
    out_session: *mut *mut PlumeSession,
) -> *mut c_char {
    let params: LoginParams = match unsafe { parse(params_json) } {
        Ok(p) => p,
        Err(e) => return err(e),
    };
    let Some(callback) = two_factor else {
        return err("missing 2FA callback");
    };
    let tfa = TfaContext { callback, ctx };
    let config = anisette_config(&params.config_dir);
    let (email, password) = (params.email, params.password);

    let result = runtime().block_on(async {
        let account = Account::login(
            || Ok((email.clone(), password.clone())),
            |request| tfa.ask(request),
            config,
        )
        .await?;
        DeveloperSession::using_account(account).await
    });

    match result {
        Ok(session) => store_session(session, out_session),
        Err(e) => err(e),
    }
}

#[derive(Deserialize)]
struct RestoreParams {
    adsid: String,
    token: String,
    config_dir: String,
}

/// Restores a session from a stored `adsid` + `token`. Fails if Apple expired the token:
/// then sign in again with `plume_login`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn plume_session_restore(
    params_json: *const c_char,
    out_session: *mut *mut PlumeSession,
) -> *mut c_char {
    let params: RestoreParams = match unsafe { parse(params_json) } {
        Ok(p) => p,
        Err(e) => return err(e),
    };
    let config = anisette_config(&params.config_dir);
    let result = runtime()
        .block_on(DeveloperSession::new(params.adsid, params.token, config));

    match result {
        Ok(session) => store_session(session, out_session),
        Err(e) => err(e),
    }
}

fn store_session(session: DeveloperSession, out_session: *mut *mut PlumeSession) -> *mut c_char {
    if out_session.is_null() {
        return err("null out_session");
    }
    let info = SessionInfo {
        adsid: session.adsid().clone(),
        token: session.xcode_gs_token().clone(),
    };
    unsafe { *out_session = Box::into_raw(Box::new(PlumeSession { inner: session })) };
    ok(serde_json::to_value(info).unwrap_or(Value::Null))
}

// MARK: - Teams

/// Lists the account's teams: `[{"team_id","name","type"}]`. A free account has one
/// "Personal Team".
#[unsafe(no_mangle)]
pub unsafe extern "C" fn plume_list_teams(session: *const PlumeSession) -> *mut c_char {
    let Some(session) = (unsafe { session.as_ref() }) else {
        return err("null session");
    };
    match runtime().block_on(session.inner.qh_list_teams()) {
        Ok(res) => ok(Value::Array(
            res.teams
                .into_iter()
                .map(|t| json!({ "team_id": t.team_id, "name": t.name, "type": t._type }))
                .collect(),
        )),
        Err(e) => err(e),
    }
}

// MARK: - Provisioning

#[derive(Deserialize)]
struct ProvisionParams {
    team_id: String,
    /// Bundle identifier to register. With a free account it must be unique to the
    /// team, so callers usually suffix it with the team ID.
    bundle_id: String,
    app_name: String,
    /// The app's main executable, to request the capabilities its entitlements need.
    executable_path: Option<String>,
    /// The device the app will run on (registered in the team if needed).
    device_udid: String,
    device_name: String,
    config_dir: String,
    /// Where `certificate.p12` and `profile.mobileprovision` are written.
    output_dir: String,
    /// Free accounts may hold only a few certificates: allow revoking an old one
    /// (it stops apps signed with it, including other sideloading tools).
    #[serde(default)]
    allow_certificate_reset: bool,
    #[serde(default)]
    is_refresh: bool,
}

/// Registers the device and the App ID, gets (or creates) the signing certificate and
/// downloads the provisioning profile. Writes `certificate.p12` (no password) and
/// `profile.mobileprovision` into `output_dir`, ready to import in Feather.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn plume_provision(
    session: *const PlumeSession,
    params_json: *const c_char,
) -> *mut c_char {
    let Some(session) = (unsafe { session.as_ref() }) else {
        return err("null session");
    };
    let params: ProvisionParams = match unsafe { parse(params_json) } {
        Ok(p) => p,
        Err(e) => return err(e),
    };
    match runtime().block_on(provision(&session.inner, params)) {
        Ok(data) => ok(data),
        Err(e) => err(e),
    }
}

async fn provision(session: &DeveloperSession, p: ProvisionParams) -> Result<Value, String> {
    let s = |e: plume_core::Error| e.to_string();
    let team = &p.team_id;

    session
        .qh_ensure_device(team, &p.device_name, &p.device_udid)
        .await
        .map_err(s)?;

    let identity = certificate_identity(session, &p).await?;
    let p12 = identity
        .p12_data
        .clone()
        .ok_or("failed to build the .p12")?;

    session
        .qh_ensure_app_id(team, &p.app_name, &p.bundle_id)
        .await
        .map_err(s)?;
    let app_id = session
        .qh_get_app_id(team, &p.bundle_id)
        .await
        .map_err(s)?
        .ok_or("App ID not found after registration")?;

    if let Some(path) = &p.executable_path {
        let macho = MachO::new(path).map_err(s)?;
        if let Some(entitlements) = macho.entitlements() {
            session
                .v1_request_capabilities_for_entitlements(team, &p.bundle_id, entitlements)
                .await
                .map_err(s)?;
        }
        // Same app group handling as Impactor's `register_bundle`.
        if let Some(groups) = macho.app_groups_for_entitlements() {
            let mut group_ids = Vec::new();
            for group in groups.iter().filter(|g| g.starts_with("group.")) {
                let name = if p.is_refresh { group.clone() } else { format!("{group}.{team}") };
                let g = session.qh_ensure_app_group(team, &name, &name).await.map_err(s)?;
                group_ids.push(g.application_group);
            }
            let default_group = format!("group.{}.{}", p.bundle_id, team);
            if !group_ids.contains(&default_group) {
                let g = session
                    .qh_ensure_app_group(team, &default_group, &default_group)
                    .await
                    .map_err(s)?;
                group_ids.push(g.application_group);
            }
            session
                .qh_assign_app_group(team, &app_id.app_id_id, &group_ids)
                .await
                .map_err(s)?;
        }
    }

    let profile = session
        .qh_get_profile(team, &app_id.app_id_id)
        .await
        .map_err(s)?;
    let profile_bytes: Vec<u8> = profile.provisioning_profile.encoded_profile.as_ref().to_vec();
    let provision = MobileProvision::load_with_bytes(profile_bytes.clone()).map_err(s)?;
    let expiration: SystemTime = provision.expiration_date().clone().into();

    let out = PathBuf::from(&p.output_dir);
    std::fs::create_dir_all(&out).map_err(|e| e.to_string())?;
    let p12_path = out.join("certificate.p12");
    let profile_path = out.join("profile.mobileprovision");
    std::fs::write(&p12_path, p12).map_err(|e| e.to_string())?;
    std::fs::write(&profile_path, &profile_bytes).map_err(|e| e.to_string())?;

    Ok(json!({
        "p12_path": p12_path,
        "profile_path": profile_path,
        "bundle_id": p.bundle_id,
        "expiration": unix(expiration),
        "new_certificate": identity.new,
    }))
}

// MARK: - Memory

#[unsafe(no_mangle)]
pub unsafe extern "C" fn plume_session_free(session: *mut PlumeSession) {
    if !session.is_null() {
        drop(unsafe { Box::from_raw(session) });
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn plume_string_free(s: *mut c_char) {
    if !s.is_null() {
        drop(unsafe { CString::from_raw(s) });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    unsafe extern "C" fn no_2fa(_: *mut c_void, _: *const c_char) -> *mut c_char {
        std::ptr::null_mut()
    }

    /// Network test (run with `cargo test -- --ignored`): fetches anisette and sends
    /// a sign-in with a fake account. Apple must answer with an authentication error,
    /// which proves the anisette + SRP path works end to end.
    #[test]
    #[ignore]
    fn login_with_fake_account_reaches_apple() {
        let dir = std::env::temp_dir().join("plume_ffi_test");
        let params = CString::new(
            json!({ "email": "plume-ffi-test@example.com", "password": "not-a-password", "config_dir": dir })
                .to_string(),
        )
        .unwrap();
        let mut session: *mut PlumeSession = std::ptr::null_mut();
        let raw = unsafe { plume_login(params.as_ptr(), Some(no_2fa), std::ptr::null_mut(), &mut session) };
        let text = unsafe { CStr::from_ptr(raw) }.to_string_lossy().into_owned();
        unsafe { plume_string_free(raw) };
        println!("{text}");

        let value: Value = serde_json::from_str(&text).unwrap();
        assert_eq!(value["ok"], false);
        assert!(session.is_null());
        let error = value["error"].as_str().unwrap();
        assert!(error.contains("Authentication"), "unexpected error: {error}");
    }
}

// MARK: - Certificate

/// Name sent to Apple with each certificate this app creates. It tells Feather's own
/// certificates apart from Xcode's (the Mac's name) and AltStore/SideStore's ("AltStore").
const MACHINE_NAME: &str = "Feather";

/// Prefix of the error returned when the account has no certificate left: the Swift side
/// parses the JSON list that follows to tell the user which certificates exist.
const CERTIFICATE_LIMIT: &str = "certificate_limit:";

async fn new_identity(
    session: &DeveloperSession,
    config_dir: &str,
    team: &String,
) -> Result<CertificateIdentity, plume_core::Error> {
    // Never let plume_core revoke by itself: it would pick the first certificate of the
    // list, which may be Xcode's and stop every app signed with it, Feather included.
    let mut refuse = || false;
    CertificateIdentity::new_with_session(
        session,
        PathBuf::from(config_dir),
        Some(MACHINE_NAME.to_string()),
        team,
        true, // export mode: the .p12 has no password
        Some(&mut refuse),
    )
    .await
}

/// Gets this app's certificate. When the account has reached its certificate limit, revokes
/// only certificates Feather created earlier (their key is lost, e.g. after a reinstall),
/// and only if the user allowed it.
async fn certificate_identity(
    session: &DeveloperSession,
    p: &ProvisionParams,
) -> Result<CertificateIdentity, String> {
    let team = &p.team_id;
    let mut revoked = 0;
    loop {
        let error = match new_identity(session, &p.config_dir, team).await {
            Ok(identity) => return Ok(identity),
            Err(e) => e.to_string(),
        };
        if !error.contains("Certificate reset cancelled") {
            return Err(error);
        }

        let certs = session
            .qh_list_certs(team)
            .await
            .map_err(|e| e.to_string())?
            .certificates;
        let own = certs
            .iter()
            .find(|c| c.machine_name.as_deref() == Some(MACHINE_NAME));

        match own {
            Some(cert) if p.allow_certificate_reset && revoked < 3 => {
                session
                    .qh_revoke_cert(team, &cert.serial_number)
                    .await
                    .map_err(|e| e.to_string())?;
                revoked += 1;
            }
            _ => {
                let list: Vec<Value> = certs
                    .iter()
                    .map(|c| cert_json(&c.name, &c.serial_number, c.machine_name.as_deref(), c.expiration_date))
                    .collect();
                return Err(format!("{CERTIFICATE_LIMIT}{}", Value::Array(list)));
            }
        }
    }
}

fn cert_json(name: &str, serial: &str, machine_name: Option<&str>, expiration: plist::Date) -> Value {
    let expiration = std::time::SystemTime::from(expiration)
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);
    json!({
        "name": name,
        "serial_number": serial,
        "machine_name": machine_name,
        "expiration": expiration,
        "is_feather": machine_name == Some(MACHINE_NAME),
    })
}

#[derive(Deserialize)]
struct CertificateParams {
    team_id: String,
    serial_number: Option<String>,
}

/// Lists the team's development certificates, whatever tool created them:
/// `[{"name","serial_number","machine_name","expiration","is_feather"}]`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn plume_list_certificates(
    session: *const PlumeSession,
    params_json: *const c_char,
) -> *mut c_char {
    let Some(session) = (unsafe { session.as_ref() }) else {
        return err("null session");
    };
    let params: CertificateParams = match unsafe { parse(params_json) } {
        Ok(p) => p,
        Err(e) => return err(e),
    };
    match runtime().block_on(session.inner.qh_list_certs(&params.team_id)) {
        Ok(res) => ok(Value::Array(
            res.certificates
                .iter()
                .map(|c| cert_json(&c.name, &c.serial_number, c.machine_name.as_deref(), c.expiration_date))
                .collect(),
        )),
        Err(e) => err(e),
    }
}

/// Revokes one certificate, chosen by the user. Apps signed with it stop opening.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn plume_revoke_certificate(
    session: *const PlumeSession,
    params_json: *const c_char,
) -> *mut c_char {
    let Some(session) = (unsafe { session.as_ref() }) else {
        return err("null session");
    };
    let params: CertificateParams = match unsafe { parse(params_json) } {
        Ok(p) => p,
        Err(e) => return err(e),
    };
    let Some(serial) = params.serial_number else {
        return err("missing serial_number");
    };
    match runtime().block_on(session.inner.qh_revoke_cert(&params.team_id, &serial)) {
        Ok(_) => ok(Value::Bool(true)),
        Err(e) => err(e),
    }
}
