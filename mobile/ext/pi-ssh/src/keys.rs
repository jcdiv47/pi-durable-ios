//! Keys: generating the app's Ed25519 key pair, reading imported private keys
//! (OpenSSH Ed25519 and ECDSA, encrypted or not), and host key lines and
//! fingerprints. RSA keys are read (to say what they are) but not logged in
//! with: russh's RSA can't build beside NSH 0.9's QuickJS (see Cargo.toml).

use base64::Engine as _;
use base64::engine::general_purpose::{STANDARD, STANDARD_NO_PAD};
use russh::keys::ssh_key::{LineEnding, private::Ed25519Keypair};
use russh::keys::{PrivateKey, PublicKey};

const BEGIN: &str = "-----BEGIN OPENSSH PRIVATE KEY-----";
const END: &str = "-----END OPENSSH PRIVATE KEY-----";

/// A new Ed25519 key pair: the OpenSSH private key (for secure storage) and
/// its public key line (for `authorized_keys`).
pub fn generate(comment: &str) -> Result<(String, String), String> {
    use ring::rand::SecureRandom;
    let mut seed = [0u8; 32];
    ring::rand::SystemRandom::new()
        .fill(&mut seed)
        .map_err(|_| "The system has no random numbers for a key.".to_owned())?;
    let mut key = PrivateKey::from(Ed25519Keypair::from_seed(&seed));
    seed.fill(0);
    key.set_comment(comment);
    let private = key.to_openssh(LineEnding::LF).map_err(|e| format!("The key can't be written: {e}"))?;
    let public = key.public_key().to_openssh().map_err(|e| format!("The key can't be written: {e}"))?;
    Ok((private.to_string(), public))
}

/// What an imported private key is, read from the key file's header (which
/// is not encrypted, even when the key is).
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Info {
    /// `ssh-ed25519`, `ssh-rsa`, `ecdsa-sha2-nistp256`…
    pub kind: String,
    /// Its public key line, with the key's comment.
    pub public_key: String,
    pub encrypted: bool,
}

/// Reads an OpenSSH private key's header.
pub fn info(private_key: &str) -> Result<Info, String> {
    let trimmed = private_key.trim();
    if !(trimmed.starts_with(BEGIN) && trimmed.ends_with(END)) {
        if trimmed.starts_with("-----BEGIN") {
            return Err("This is not an OpenSSH key. Convert it with “ssh-keygen -p -f <key>”, or make a new one with “ssh-keygen -t ed25519”.".into());
        }
        return Err(format!("This doesn't look like a private key. It starts with “{BEGIN}”."));
    }
    let key = PrivateKey::from_openssh(trimmed).map_err(|_| "The key's text is damaged.".to_owned())?;
    let public_key = key.public_key().to_openssh().map_err(|_| "The key's text is damaged.".to_owned())?;
    Ok(Info {
        kind: key.algorithm().as_str().to_owned(),
        public_key,
        encrypted: key.is_encrypted(),
    })
}

/// The private key to log in with, decrypted with `passphrase` when it is
/// encrypted.
pub fn decode(private_key: &str, passphrase: Option<&str>) -> Result<PrivateKey, String> {
    let info = info(private_key)?;
    let passphrase = passphrase.filter(|p| !p.is_empty());
    if info.encrypted && passphrase.is_none() {
        return Err("This key is encrypted. Enter its passphrase.".into());
    }
    let pass = if info.encrypted { passphrase } else { None };
    let key = russh::keys::decode_secret_key(private_key.trim(), pass).map_err(|e| {
        if info.encrypted {
            "The passphrase is wrong, or the key's encryption isn't supported.".to_owned()
        } else {
            format!("The key can't be read: {e}")
        }
    })?;
    // DSA logins are refused by OpenSSH since 7.0.
    match key.algorithm().as_str() {
        "ssh-ed25519" | "ecdsa-sha2-nistp256" | "ecdsa-sha2-nistp384" | "ecdsa-sha2-nistp521" => Ok(key),
        other => Err(unsupported(other)),
    }
}

/// Why a key of type `kind` can't log in.
fn unsupported(kind: &str) -> String {
    let what = if kind == "ssh-rsa" { "an RSA key".to_owned() } else { kind.to_owned() };
    format!("Pi logs in with Ed25519 and ECDSA keys, and this is {what}. Make one with “ssh-keygen -t ed25519”, or let Pi make one.")
}

/// Checks that a private key can be used, decrypting it with `passphrase`;
/// returns its public key line.
pub fn check(private_key: &str, passphrase: Option<&str>) -> Result<String, String> {
    let key = decode(private_key, passphrase)?;
    let line = key.public_key().to_openssh().map_err(|e| format!("The key can't be read: {e}"))?;
    Ok(line)
}

/// An OpenSSH public key line (`type base64`, no comment) for a key the
/// server sent.
pub fn line(key: &PublicKey) -> String {
    let mut key = key.clone();
    key.set_comment("");
    key.to_openssh().map(|l| normalized(&l)).unwrap_or_default()
}

/// The key type and base64 blob of a public key line, without its comment.
pub fn normalized(line: &str) -> String {
    line.split_whitespace().take(2).collect::<Vec<_>>().join(" ")
}

/// Whether two public key lines are the same key (comments aside).
pub fn same_key(a: &str, b: &str) -> bool {
    let (a, b) = (normalized(a), normalized(b));
    !a.is_empty() && a.split(' ').count() == 2 && a == b
}

/// `SHA256:<base64 without padding>`, as `ssh-keygen -l` and `ssh` print it.
pub fn fingerprint(line: &str) -> Option<String> {
    let blob = line.split_whitespace().nth(1)?;
    let blob = STANDARD.decode(blob).ok()?;
    let digest = ring::digest::digest(&ring::digest::SHA256, &blob);
    Some(format!("SHA256:{}", STANDARD_NO_PAD.encode(digest.as_ref())))
}

/// The key type a public key line starts with, for display: `ssh-ed25519` →
/// `ED25519`.
pub fn type_name(line: &str) -> String {
    match line.split_whitespace().next() {
        Some("ssh-ed25519") => "ED25519".into(),
        Some("ssh-rsa") => "RSA".into(),
        Some(t) if t.starts_with("ecdsa-sha2-") => "ECDSA".into(),
        Some(t) => t.into(),
        None => "?".into(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Generates a throwaway OpenSSH key pair with `ssh-keygen` in a temp dir
    /// so no private keys are checked into the repository.
    fn keygen(kind: &str, passphrase: &str) -> (String, String) {
        static NEXT: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);
        let dir = std::env::temp_dir().join(format!(
            "pi-ssh-keygen-keys-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, std::sync::atomic::Ordering::Relaxed)
        ));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("key");
        let mut cmd = std::process::Command::new("ssh-keygen");
        cmd.args(["-q", "-t", kind, "-N", passphrase, "-C", "test@pi-ssh", "-f"]).arg(&path);
        match kind {
            "rsa" => {
                cmd.args(["-b", "2048"]);
            }
            "ecdsa" => {
                cmd.args(["-b", "256"]);
            }
            _ => {}
        }
        let status = cmd.status().expect("ssh-keygen must be installed to run key tests");
        assert!(status.success(), "ssh-keygen -t {kind} failed: {status}");
        let private = std::fs::read_to_string(&path).unwrap();
        let public = std::fs::read_to_string(dir.join("key.pub")).unwrap();
        let _ = std::fs::remove_dir_all(&dir);
        (private, public)
    }

    #[test]
    fn a_generated_key_reads_back() {
        let (private, public) = generate("pi@phone").unwrap();
        assert!(public.starts_with("ssh-ed25519 AAAAC3NzaC1lZDI1NTE5") && public.ends_with(" pi@phone"), "{public}");
        let info = info(&private).unwrap();
        assert_eq!(info.kind, "ssh-ed25519");
        assert!(!info.encrypted);
        assert_eq!(normalized(&info.public_key), normalized(&public));
        assert_eq!(normalized(&check(&format!("\n{private}\n"), None).unwrap()), normalized(&public));
        let fp = fingerprint(&public).unwrap();
        assert!(fp.starts_with("SHA256:") && fp.len() == 50 && !fp.contains('='), "{fp}");
        assert_ne!(generate("").unwrap().1, public);
    }

    #[test]
    fn fingerprints_match_ssh_keygen() {
        // `ssh-keygen -lf` of this line prints this fingerprint.
        let known = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl a comment";
        assert_eq!(fingerprint(known).as_deref(), Some("SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU"));
        assert_eq!(fingerprint("ssh-ed25519"), None);
        assert_eq!(fingerprint("ssh-ed25519 !!!"), None);
    }

    #[test]
    fn lines_compare_without_comments() {
        let a = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl";
        assert!(same_key(a, &format!("  {a}  host@x\n")));
        assert!(!same_key(a, "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHeLC1lWiCYrXsf/85O/pkbUFZ6OGIt49PX3nw8iRoXE"));
        assert!(!same_key("", ""));
        assert!(!same_key("ssh-ed25519", "ssh-ed25519"));
        assert_eq!(type_name(a), "ED25519");
        assert_eq!(type_name("ecdsa-sha2-nistp256 AAAA"), "ECDSA");
        assert_eq!(type_name("ssh-rsa AAAA"), "RSA");
    }

    #[test]
    fn encrypted_keys_need_their_passphrase() {
        let (encrypted, encrypted_pub) = keygen("ed25519", "pass phrase");
        let info = info(&encrypted).unwrap();
        assert!(info.encrypted && info.kind == "ssh-ed25519");
        assert!(decode(&encrypted, None).unwrap_err().contains("Enter its passphrase"));
        assert!(decode(&encrypted, Some("wrong")).unwrap_err().contains("passphrase is wrong"));
        let public = check(&encrypted, Some("pass phrase")).unwrap();
        assert!(same_key(&public, &info.public_key) && same_key(&public, &encrypted_pub));
    }

    #[test]
    fn ecdsa_keys_read_and_rsa_keys_are_named() {
        let (ecdsa, ecdsa_pub) = keygen("ecdsa", "");
        let info = info(&ecdsa).unwrap();
        assert_eq!(info.kind, "ecdsa-sha2-nistp256");
        assert!(same_key(&check(&ecdsa, None).unwrap(), &ecdsa_pub));
        let (rsa, rsa_pub) = keygen("rsa", "");
        let rsa_info = super::info(&rsa).unwrap();
        assert!(rsa_info.kind == "ssh-rsa" && same_key(&rsa_info.public_key, &rsa_pub));
        assert!(check(&rsa, None).unwrap_err().contains("this is an RSA key"));
    }

    #[test]
    fn other_formats_are_refused_with_a_way_out() {
        assert!(info("-----BEGIN RSA PRIVATE KEY-----\nMIIE\n-----END RSA PRIVATE KEY-----").unwrap_err().contains("ssh-keygen -p"));
        assert!(info("hunter2").unwrap_err().contains("doesn't look like a private key"));
        assert!(info("-----BEGIN OPENSSH PRIVATE KEY-----\nAAAA\n-----END OPENSSH PRIVATE KEY-----").unwrap_err().contains("damaged"));
    }
}
