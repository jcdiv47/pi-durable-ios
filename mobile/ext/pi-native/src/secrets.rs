//! Secrets: provider API keys, MCP tokens and SSH logins, by name.
//!
//! On Apple platforms each is a generic-password Keychain item, readable after the first unlock and never synced or
//! backed up to another device. Elsewhere (Android, Linux) they are one JSON file in the app's private data directory,
//! readable by the app alone (mode 0600).
//!
//! The harness reads a key only at the moment a request needs it (`js/src/host/keys.ts`), so the values are cached
//! here, not in JS.

use std::collections::HashMap;
use std::sync::{Mutex, OnceLock};

use nsh_core::prelude::*;

const SERVICE: &str = "dev.jcdiv47.pi.secrets";

fn cache() -> &'static Mutex<HashMap<String, Option<String>>> {
    static CACHE: OnceLock<Mutex<HashMap<String, Option<String>>>> = OnceLock::new();
    CACHE.get_or_init(|| Mutex::new(HashMap::new()))
}

fn check(name: &str) -> Result<(), String> {
    if name.is_empty() || name.len() > 128 || !name.chars().all(|c| c.is_ascii_alphanumeric() || "-_.:".contains(c)) {
        return Err(format!("Not a secret name: {name:?}"));
    }
    Ok(())
}

/// Secrets the user saved (API keys, tokens, SSH logins), kept in the platform's secure storage.
#[module]
pub struct Secrets;

#[module]
impl Secrets {
    /// The secret saved as `name`, or null.
    pub fn get(name: String) -> Result<Option<String>, String> {
        check(&name)?;
        if let Some(value) = cache().lock().unwrap().get(&name) {
            return Ok(value.clone());
        }
        let value = store::get(&name)?;
        cache().lock().unwrap().insert(name, value.clone());
        Ok(value)
    }

    /// Whether a secret is saved as `name`.
    pub fn has(name: String) -> Result<bool, String> {
        Ok(Self::get(name)?.is_some_and(|value| !value.is_empty()))
    }

    /// Saves `value` as `name`; an empty value deletes it.
    pub fn set(name: String, value: String) -> Result<(), String> {
        check(&name)?;
        if value.is_empty() {
            store::delete(&name)?;
            cache().lock().unwrap().insert(name, None);
        } else {
            store::set(&name, &value)?;
            cache().lock().unwrap().insert(name, Some(value));
        }
        Ok(())
    }

    /// Deletes the secret saved as `name`, if any.
    pub fn delete(name: String) -> Result<(), String> {
        Self::set(name, String::new())
    }
}

#[cfg(any(target_os = "ios", target_os = "macos"))]
mod store {
    use security_framework::passwords::{
        PasswordOptions, delete_generic_password_options, generic_password, set_generic_password_options,
    };
    use security_framework_sys::base::errSecItemNotFound;

    use super::SERVICE;

    fn options(name: &str) -> PasswordOptions {
        #[allow(unused_mut)]
        let mut options = PasswordOptions::new_generic_password(SERVICE, name);
        // On iOS: the data protection keychain, readable after the first unlock (so a schedule can run while the
        // phone is locked), never leaving this device. A macOS development build without entitlements uses the
        // login keychain.
        #[cfg(target_os = "ios")]
        {
            use security_framework::access_control::{ProtectionMode, SecAccessControl};
            options.use_protected_keychain();
            if let Ok(access) =
                SecAccessControl::create_with_protection(Some(ProtectionMode::AccessibleAfterFirstUnlockThisDeviceOnly), 0)
            {
                options.set_access_control(access);
            }
        }
        options
    }

    pub fn get(name: &str) -> Result<Option<String>, String> {
        match generic_password(options(name)) {
            Ok(bytes) => String::from_utf8(bytes).map(Some).map_err(|e| e.to_string()),
            Err(error) if error.code() == errSecItemNotFound => Ok(None),
            Err(error) => Err(format!("Keychain: {error}")),
        }
    }

    pub fn set(name: &str, value: &str) -> Result<(), String> {
        set_generic_password_options(value.as_bytes(), options(name)).map_err(|e| format!("Keychain: {e}"))
    }

    pub fn delete(name: &str) -> Result<(), String> {
        match delete_generic_password_options(options(name)) {
            Ok(()) => Ok(()),
            Err(error) if error.code() == errSecItemNotFound => Ok(()),
            Err(error) => Err(format!("Keychain: {error}")),
        }
    }
}

#[cfg(not(any(target_os = "ios", target_os = "macos")))]
mod store {
    use std::collections::BTreeMap;
    use std::path::PathBuf;

    fn path() -> Result<PathBuf, String> {
        let dir = nsh_core::data_dir().ok_or("the app has no data directory")?;
        std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
        Ok(dir.join("secrets.json"))
    }

    fn read() -> Result<BTreeMap<String, String>, String> {
        match std::fs::read(path()?) {
            Ok(bytes) => serde_json::from_slice(&bytes).map_err(|e| e.to_string()),
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(BTreeMap::new()),
            Err(error) => Err(error.to_string()),
        }
    }

    fn write(all: &BTreeMap<String, String>) -> Result<(), String> {
        let path = path()?;
        let temp = path.with_extension("json.tmp");
        let bytes = serde_json::to_vec(all).map_err(|e| e.to_string())?;
        {
            use std::io::Write;
            let mut options = std::fs::OpenOptions::new();
            options.write(true).create(true).truncate(true);
            #[cfg(unix)]
            std::os::unix::fs::OpenOptionsExt::mode(&mut options, 0o600);
            let mut file = options.open(&temp).map_err(|e| e.to_string())?;
            file.write_all(&bytes).map_err(|e| e.to_string())?;
            file.sync_all().map_err(|e| e.to_string())?;
        }
        std::fs::rename(&temp, &path).map_err(|e| e.to_string())
    }

    pub fn get(name: &str) -> Result<Option<String>, String> {
        Ok(read()?.remove(name))
    }

    pub fn set(name: &str, value: &str) -> Result<(), String> {
        let mut all = read()?;
        all.insert(name.to_owned(), value.to_owned());
        write(&all)
    }

    pub fn delete(name: &str) -> Result<(), String> {
        let mut all = read()?;
        if all.remove(name).is_some() {
            write(&all)?;
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rejects_odd_names() {
        assert!(check("anthropic").is_ok());
        assert!(check("mcp-ha").is_ok());
        assert!(check("ssh:host1:password").is_ok());
        assert!(check("").is_err());
        assert!(check("a/b").is_err());
    }
}
