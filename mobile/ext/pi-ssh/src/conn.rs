//! SSH connections to the user's hosts, kept open between commands and opened
//! again when the phone (or the network) closed them. Every connection checks
//! the host key against the pinned one before any login is offered.
//!
//! Everything here is plain tokio + russh, so it runs (and is tested) outside
//! NSH; `lib.rs` moves it off the engine thread with `background(..)`.
//! Secrets live only in the call's arguments and in russh's session while it
//! logs in: nothing here logs them or keeps them in the cache (which holds a
//! hash of them, to notice a changed login).

use std::collections::HashMap;
use std::sync::{Arc, Mutex, OnceLock};
use std::time::Duration;

use russh::client::{self, Handle};
use russh::keys::{HashAlg, PrivateKeyWithHashAlg, PublicKeyOrCertificate};
use russh::{ChannelMsg, Disconnect};

use crate::address::Address;
use crate::keys;
use crate::script::{self, Collected, Shell, Started};

/// How long a connection (TCP, key exchange and login) may take.
pub const CONNECT_TIMEOUT: Duration = Duration::from_secs(12);
/// The most output a script's run keeps, whatever the server sends (the
/// scripts cut theirs far below this).
const MAX_OUTPUT: usize = 1 << 20;

/// A host as one call sees it: where it is, its pinned key and its login.
#[derive(Clone)]
pub struct Host {
    pub id: String,
    /// For messages.
    pub name: String,
    pub address: Address,
    pub shell: Shell,
    /// The confirmed host key line; `None`: not confirmed, so no connection.
    pub pinned: Option<String>,
    pub login: Login,
}

/// How to log in.
#[derive(Clone)]
pub enum Login {
    Password(String),
    Key { private_key: String, passphrase: Option<String> },
}

impl std::fmt::Debug for Login {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(match self {
            Login::Password(_) => "Password(…)",
            Login::Key { .. } => "Key(…)",
        })
    }
}

/// A job's state and output, as `exec` and `job` return it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct JobResult {
    pub host: String,
    pub job: String,
    pub collected: Collected,
    pub stderr: String,
}

/// What Settings' "Test connection" found.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct About {
    pub shell: Option<String>,
    pub system: Option<String>,
    pub hostname: Option<String>,
}

/// The server's host key, read before any login.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Probed {
    /// The OpenSSH public key line, `type base64`.
    pub line: String,
    pub fingerprint: String,
    pub algorithm: String,
}

// MARK: Host keys

/// Checks the server's host key: with `pinned`, only that key; without, it
/// notes the key and refuses, so the connection ends before a login.
struct Checker {
    pinned: Option<String>,
    seen: Arc<Mutex<Option<String>>>,
}

impl client::Handler for Checker {
    type Error = russh::Error;

    async fn check_server_key(&mut self, key: &PublicKeyOrCertificate) -> Result<bool, Self::Error> {
        // A certificate is not a key the user confirmed.
        let PublicKeyOrCertificate::PublicKey { key, .. } = key else {
            return Ok(false);
        };
        let line = keys::line(key);
        let accepted = self.pinned.as_deref().is_some_and(|pinned| keys::same_key(pinned, &line));
        *self.seen.lock().unwrap() = Some(line);
        Ok(accepted)
    }
}

fn config() -> Arc<client::Config> {
    Arc::new(client::Config {
        // Notices a dead connection (Wi-Fi gone) between commands, so the next
        // one opens a new connection instead of waiting on this one.
        keepalive_interval: Some(Duration::from_secs(20)),
        keepalive_max: 3,
        nodelay: true,
        ..Default::default()
    })
}

/// Connects (TCP and key exchange) with `pinned` as the only key accepted.
/// Returns the handle, or the error with the key the server showed.
async fn connect(
    address: &Address,
    pinned: Option<String>,
) -> (Result<Handle<Checker>, String>, Option<String>) {
    let seen = Arc::new(Mutex::new(None));
    let checker = Checker { pinned, seen: seen.clone() };
    let target = (address.host.clone(), address.port);
    let result = tokio::time::timeout(CONNECT_TIMEOUT, client::connect(config(), target, checker)).await;
    let seen = seen.lock().unwrap().clone();
    let result = match result {
        Ok(Ok(handle)) => Ok(handle),
        Ok(Err(error)) => Err(reach(&address.host, &error)),
        Err(_) => Err(format!("Can't reach {}: no answer in {} s.", address.host, CONNECT_TIMEOUT.as_secs())),
    };
    (result, seen)
}

fn reach(host: &str, error: &russh::Error) -> String {
    match error {
        russh::Error::IO(e) => format!("Can't reach {host}: {e}"),
        russh::Error::ConnectionTimeout | russh::Error::KeepaliveTimeout | russh::Error::InactivityTimeout => {
            format!("Can't reach {host}: {error}")
        }
        russh::Error::Disconnect | russh::Error::HUP => format!("Can't reach {host}: the connection closed."),
        other => format!("SSH to {host} failed: {other}"),
    }
}

/// Connects only far enough to read the server's host key, and hangs up
/// before logging in, so no password or key is offered to a server the user
/// hasn't confirmed.
pub async fn probe(address: &Address) -> Result<Probed, String> {
    let (result, seen) = connect(address, None).await;
    let error = match result {
        // Only a server that sent no key gets here; hang up all the same.
        Ok(handle) => {
            let _ = handle.disconnect(Disconnect::ByApplication, "", "en").await;
            format!("{} sent no host key.", address.host)
        }
        Err(error) => error,
    };
    match seen {
        Some(line) => Ok(Probed {
            fingerprint: keys::fingerprint(&line).unwrap_or_default(),
            algorithm: keys::type_name(&line),
            line,
        }),
        None => Err(error),
    }
}

// MARK: Connections

struct Open {
    handle: Arc<Handle<Checker>>,
    /// What the connection was made with (hashed); another value means the
    /// host or its login changed in Settings.
    signature: Vec<u8>,
}

fn open() -> &'static Mutex<HashMap<String, Open>> {
    static OPEN: OnceLock<Mutex<HashMap<String, Open>>> = OnceLock::new();
    OPEN.get_or_init(Default::default)
}

fn signature(host: &Host, pinned: &str) -> Vec<u8> {
    let mut context = ring::digest::Context::new(&ring::digest::SHA256);
    let (secret, extra) = match &host.login {
        Login::Password(p) => (p.as_str(), ""),
        Login::Key { private_key, passphrase } => (private_key.as_str(), passphrase.as_deref().unwrap_or("")),
    };
    for part in [
        host.address.host.as_str(),
        &host.address.port.to_string(),
        host.address.user.as_str(),
        &keys::normalized(pinned),
        match host.login {
            Login::Password(_) => "password",
            Login::Key { .. } => "key",
        },
        secret,
        extra,
    ] {
        context.update(&(part.len() as u64).to_be_bytes());
        context.update(part.as_bytes());
    }
    context.finish().as_ref().to_vec()
}

/// Closes the host's connection (it changed or was removed).
pub fn drop_connection(id: &str) {
    let removed = open().lock().unwrap().remove(id);
    if let Some(open) = removed {
        hang_up(open.handle);
    }
}

/// Closes every connection.
pub fn drop_all() {
    let all: Vec<Open> = open().lock().unwrap().drain().map(|(_, o)| o).collect();
    for open in all {
        hang_up(open.handle);
    }
}

fn hang_up(handle: Arc<Handle<Checker>>) {
    // Dropping the last handle ends the session too; this says goodbye first
    // when there is a runtime to say it on.
    if let Ok(runtime) = tokio::runtime::Handle::try_current() {
        runtime.spawn(async move {
            let _ = handle.disconnect(Disconnect::ByApplication, "", "en").await;
        });
    }
}

/// The host's open connection, or a new one; `true` when new.
async fn client(host: &Host) -> Result<(Arc<Handle<Checker>>, bool), String> {
    let Some(pinned) = host.pinned.as_deref().filter(|p| !p.trim().is_empty()) else {
        return Err(format!(
            "{}'s host key isn't confirmed yet. Confirm it in Settings › SSH Hosts.",
            host.name
        ));
    };
    let signature = signature(host, pinned);
    {
        let open = open().lock().unwrap();
        if let Some(cached) = open.get(&host.id)
            && cached.signature == signature
            && !cached.handle.is_closed()
        {
            return Ok((cached.handle.clone(), false));
        }
    }
    drop_connection(&host.id);
    // Read the key before connecting: a bad key fails without a connection.
    let key = match &host.login {
        Login::Key { private_key, passphrase } => Some(keys::decode(private_key, passphrase.as_deref())?),
        Login::Password(_) => None,
    };
    let (result, seen) = connect(&host.address, Some(pinned.to_owned())).await;
    let mut handle = match result {
        Ok(handle) => handle,
        Err(error) => {
            if let Some(seen) = seen
                && !keys::same_key(&seen, pinned)
            {
                return Err(format!(
                    "{}'s host key changed (now {}). Someone may be in the way, or the machine was reinstalled. Pi won't connect until you confirm the new key in Settings › SSH Hosts.",
                    host.name,
                    keys::fingerprint(&seen).unwrap_or_else(|| "?".into())
                ));
            }
            return Err(error);
        }
    };
    let user = host.address.user.clone();
    let login = async {
        match (&host.login, key) {
            (Login::Password(password), _) => handle.authenticate_password(user, password.clone()).await,
            (Login::Key { .. }, Some(key)) => {
                // RSA signs with SHA-2 (OpenSSH 8.8 refuses SHA-1); a server
                // that doesn't say what it takes gets rsa-sha2-256.
                let hash = if key.algorithm().is_rsa() {
                    match handle.best_supported_rsa_hash().await {
                        Ok(Some(hash)) => hash,
                        _ => Some(HashAlg::Sha256),
                    }
                } else {
                    None
                };
                handle.authenticate_publickey(user, PrivateKeyWithHashAlg::new(Arc::new(key), hash)).await
            }
            (Login::Key { .. }, None) => unreachable!("the key was read above"),
        }
    };
    let outcome = tokio::time::timeout(CONNECT_TIMEOUT, login)
        .await
        .map_err(|_| format!("{} stopped answering while logging in.", host.name))?
        .map_err(|e| reach(&host.address.host, &e))?;
    if !outcome.success() {
        return Err(match host.login {
            Login::Password(_) => format!("{} refused the user name or password.", host.address.host),
            Login::Key { .. } => format!(
                "{} refused the key. Is its public key in ~/.ssh/authorized_keys?",
                host.address.host
            ),
        });
    }
    let handle = Arc::new(handle);
    open().lock().unwrap().insert(host.id.clone(), Open { handle: handle.clone(), signature });
    Ok((handle, true))
}

/// A failure of the channel, which a fresh connection may not have.
enum RunError {
    /// The command took longer than allowed: not retried.
    Timeout(String),
    /// The connection failed under it: retried once on a new one.
    Connection(String),
}

/// Runs `script` with `sh -s` and returns its stdout and stderr. A cached
/// connection that turns out to be dead is replaced once.
pub async fn run(script: &str, host: &Host, timeout: Duration) -> Result<(String, String), String> {
    let (handle, fresh) = client(host).await?;
    match exec(&handle, script, timeout, host).await {
        Ok(output) => Ok(output),
        Err(RunError::Timeout(e)) => Err(e),
        Err(RunError::Connection(e)) => {
            drop_connection(&host.id);
            if fresh {
                return Err(e);
            }
            let (handle, _) = client(host).await?;
            match exec(&handle, script, timeout, host).await {
                Ok(output) => Ok(output),
                Err(RunError::Timeout(e)) => Err(e),
                Err(RunError::Connection(e)) => {
                    drop_connection(&host.id);
                    Err(e)
                }
            }
        }
    }
}

async fn exec(
    handle: &Handle<Checker>,
    script: &str,
    timeout: Duration,
    host: &Host,
) -> Result<(String, String), RunError> {
    let work = async {
        let mut channel = handle.channel_open_session().await?;
        channel.exec(true, "sh -s").await?;
        channel.data_bytes(script.as_bytes().to_vec()).await?;
        channel.eof().await?;
        let (mut stdout, mut stderr) = (Vec::new(), Vec::new());
        // The script ended (rather than the connection under it) once the
        // server sent its exit status or the end of its output.
        let mut ended = false;
        while let Some(message) = channel.wait().await {
            match message {
                ChannelMsg::Data { data } => append(&mut stdout, &data),
                ChannelMsg::ExtendedData { data, ext: 1 } => append(&mut stderr, &data),
                ChannelMsg::ExitStatus { .. } | ChannelMsg::ExitSignal { .. } | ChannelMsg::Eof => ended = true,
                ChannelMsg::Close => break,
                _ => {}
            }
        }
        if !ended {
            return Err(russh::Error::Disconnect);
        }
        Ok::<_, russh::Error>((
            String::from_utf8_lossy(&stdout).into_owned(),
            String::from_utf8_lossy(&stderr).into_owned(),
        ))
    };
    match tokio::time::timeout(timeout, work).await {
        Ok(Ok(output)) => Ok(output),
        Ok(Err(error)) => Err(RunError::Connection(reach(&host.address.host, &error))),
        Err(_) => Err(RunError::Timeout(format!("{} stopped answering.", host.name))),
    }
}

fn append(buffer: &mut Vec<u8>, data: &[u8]) {
    let room = MAX_OUTPUT.saturating_sub(buffer.len());
    buffer.extend_from_slice(&data[..data.len().min(room)]);
}

// MARK: Calls

/// Logs in with the pinned key and the login, and asks the machine about
/// itself. Starts from a new connection, as a test should.
pub async fn test(host: &Host) -> Result<About, String> {
    drop_connection(&host.id);
    let (stdout, _) = run(script::ABOUT, host, Duration::from_secs(20)).await?;
    let (shell, system, hostname) = script::parse_about(&stdout);
    Ok(About { shell, system, hostname })
}

/// Starts `command` as job `job` unless it already exists, then waits up to
/// `wait` seconds for it.
pub async fn exec_job(command: &str, job: &str, host: &Host, wait: u64) -> Result<JobResult, String> {
    if command.trim().is_empty() {
        return Err("The command is empty.".into());
    }
    if !script::valid_job(job) {
        return Err(format!("Bad job ID {job}."));
    }
    let start = script::start(job, command, host.shell, &script::delimiter());
    let (started, _) = run(&start, host, Duration::from_secs(30)).await?;
    match script::parse_started(&started) {
        Started::Started | Started::Exists => {}
        Started::Error(message) => return Err(message),
        Started::Unknown => {
            let head: String = started.chars().take(500).collect();
            return Err(format!("The job didn't start on {}: {head}", host.name));
        }
    }
    collect(job, host, wait).await
}

/// Waits up to `wait` seconds for job `job` and returns its state and output
/// so far.
pub async fn collect(job: &str, host: &Host, wait: u64) -> Result<JobResult, String> {
    if !script::valid_job(job) {
        return Err(format!("Bad job ID {job}."));
    }
    let script = script::collect(job, wait, script::OUT_LIMIT, script::ERR_LIMIT);
    let (stdout, stderr) = run(&script, host, Duration::from_secs(wait + 30)).await?;
    Ok(JobResult {
        host: host.id.clone(),
        job: job.to_owned(),
        collected: script::parse(&stdout),
        stderr,
    })
}
