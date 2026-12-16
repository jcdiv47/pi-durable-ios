//! The app's SSH host, an nshm of its own (`nsh.json` `"dependencies"`): what
//! the TS harness's `ssh.exec` / `ssh.job` host calls and Settings › SSH Hosts
//! use, imported from `pi-ssh`.
//!
//! Every command runs as a detached job on the remote machine, named after the
//! tool task, so a rerun after a crash finds the job it started instead of
//! running the command twice (see `script.rs`). Every connection checks the
//! server's host key against the one the user confirmed, before any login.

use nsh_core::prelude::*;

pub mod address;
pub mod conn;
pub mod keys;
pub mod script;

pub use script::Shell;

/// What `pi-ssh` exports to TSX.
#[native_module("pi-ssh")]
fn native(registry: &mut Registry) {
    registry.module::<Ssh>();
}

/// SSH to the user's machines: host keys, logins, and commands run as
/// detached jobs that survive the app being killed or suspended.
#[module]
pub struct Ssh;

/// One of the user's hosts, with its login, as the TS host passes it on each
/// call (it reads the secrets from secure storage; this module never keeps
/// or logs them).
#[derive(Clone, JsObject)]
pub struct HostConfig {
    /// The host's ID, what the model names it by; also the key of its cached
    /// connection.
    pub id: String,
    /// The host's name, for messages (the ID when left out).
    pub name: Option<String>,
    /// `user@host`, `user@host:port` or `user@[v6]:port`.
    pub address: String,
    /// The shell commands run in (the login shell when left out).
    #[prop(default)]
    pub shell: Shell,
    /// The host key the user confirmed, an OpenSSH public key line. Without
    /// it no connection is made.
    pub trusted_host_key: Option<String>,
    /// The password, for a password login.
    pub password: Option<String>,
    /// An OpenSSH private key (Ed25519 or ECDSA), for a key login; wins
    /// over `password`.
    pub private_key: Option<String>,
    /// The private key's passphrase, when it is encrypted.
    pub passphrase: Option<String>,
}

impl std::fmt::Debug for HostConfig {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("HostConfig")
            .field("id", &self.id)
            .field("address", &self.address)
            .field("shell", &self.shell)
            .finish_non_exhaustive()
    }
}

impl HostConfig {
    fn host(&self) -> Result<conn::Host, String> {
        let name = self.name.clone().filter(|n| !n.is_empty()).unwrap_or_else(|| self.id.clone());
        let login = match (&self.private_key, &self.password) {
            (Some(key), _) if !key.trim().is_empty() => conn::Login::Key {
                private_key: key.clone(),
                passphrase: self.passphrase.clone(),
            },
            (_, Some(password)) => conn::Login::Password(password.clone()),
            _ => return Err(format!("{name} has no saved password or key. Add it in Settings › SSH Hosts.")),
        };
        Ok(conn::Host {
            id: self.id.clone(),
            address: address::Address::parse(&self.address)?,
            shell: self.shell,
            pinned: self.trusted_host_key.clone(),
            login,
            name,
        })
    }
}

/// A job's state when Pi last checked: `SshJobResult` in `js/src/app/ssh.ts`.
#[derive(Debug, Clone, PartialEq, JsObject)]
pub struct SshJobResult {
    /// The host's ID.
    pub host: String,
    /// The job's ID.
    pub job: String,
    /// `done`, `running` (still going when the wait ended), `lost` (its start
    /// was cut off) or `missing` (no such job).
    pub state: JobState,
    /// The exit code, once done.
    #[prop(skip_none)]
    pub exit_code: Option<f64>,
    /// The job's process ID on the host.
    #[prop(skip_none)]
    pub pid: Option<f64>,
    /// Its stdout so far: all of it, or its start and its end.
    pub stdout: String,
    /// Its stderr so far: all of it, or its start and its end.
    pub stderr: String,
    /// The size of its whole stdout.
    pub stdout_bytes: f64,
    /// The size of its whole stderr.
    pub stderr_bytes: f64,
}

/// A job's state.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PropEnum)]
pub enum JobState {
    /// It finished.
    Done,
    /// Still going when the wait ended.
    Running,
    /// Its start was cut off: the command may not have run.
    Lost,
    /// No such job: it never started there, or its files were cleaned up.
    Missing,
}

impl From<conn::JobResult> for SshJobResult {
    fn from(result: conn::JobResult) -> Self {
        let c = result.collected;
        let state = match c.state.as_str() {
            "done" => JobState::Done,
            "running" => JobState::Running,
            "lost" => JobState::Lost,
            _ => JobState::Missing,
        };
        SshJobResult {
            host: result.host,
            job: result.job,
            state,
            exit_code: c.exit_code.map(|n| n as f64),
            pid: c.pid.map(|n| n as f64),
            stdout: c.stdout,
            stderr: result.stderr,
            stdout_bytes: c.stdout_bytes as f64,
            stderr_bytes: c.stderr_bytes as f64,
        }
    }
}

/// A server's host key, for the user to confirm.
#[derive(Debug, Clone, PartialEq, JsObject)]
pub struct HostKey {
    /// The key as an OpenSSH public key line (`ssh-ed25519 AAAA…`): what to
    /// pin as `trustedHostKey` once the user confirms it.
    pub host_key: String,
    /// `SHA256:…`, as `ssh-keygen -l` prints it.
    pub fingerprint: String,
    /// `ED25519`, `RSA`, `ECDSA`…
    pub algorithm: String,
}

/// What "Test connection" found on the machine.
#[derive(Debug, Clone, PartialEq, JsObject)]
pub struct About {
    /// `uname -sr`.
    pub system: Option<String>,
    /// The login shell, `$SHELL`.
    pub shell: Option<String>,
    /// `hostname`.
    pub hostname: Option<String>,
}

/// A new key pair.
#[derive(Debug, Clone, PartialEq, JsObject)]
pub struct KeyPair {
    /// The OpenSSH private key, for secure storage.
    pub private_key: String,
    /// Its public key line, for the machine's `~/.ssh/authorized_keys`.
    pub public_key: String,
}

/// What an imported private key is.
#[derive(Debug, Clone, PartialEq, JsObject)]
pub struct KeyInfo {
    /// `ssh-ed25519`, `ssh-rsa`, `ecdsa-sha2-nistp256`…
    pub kind: String,
    /// Its public key line.
    pub public_key: String,
    /// Whether it needs a passphrase.
    pub encrypted: bool,
}

/// What the user typed as a host.
#[derive(Debug, Clone, PartialEq, JsObject)]
pub struct ParsedAddress {
    /// The host name or IP.
    pub host: String,
    /// The user, when one was typed.
    pub user: Option<String>,
    /// The port, when one was typed.
    pub port: Option<u16>,
}

/// Runs `work` off the engine thread, on the runtime's threads.
async fn off_thread<T: Send + 'static>(
    work: impl Future<Output = Result<T, String>> + Send + 'static,
) -> Result<T, String> {
    background(work).await.map_err(|e| format!("The SSH task failed: {e}"))?
}

#[module]
impl Ssh {
    /// Connects to `address` (`host`, `user@host:port`, a pasted URL…) only
    /// far enough to read its host key, and hangs up before logging in, so no
    /// password or key goes to a server the user hasn't confirmed. `port`
    /// wins over one in `address`; 22 when neither has one.
    pub async fn probe(address: String, port: Option<u16>) -> Result<HostKey, String> {
        let Some((host, _, typed)) = address::parse(&address) else {
            return Err(format!("{address} isn't a host name or address."));
        };
        let target = address::Address { user: String::new(), host, port: port.or(typed).unwrap_or(22) };
        let probed = off_thread(async move { conn::probe(&target).await }).await?;
        Ok(HostKey { host_key: probed.line, fingerprint: probed.fingerprint, algorithm: probed.algorithm })
    }

    /// Logs in with the confirmed host key and the login, on a new connection,
    /// and asks the machine about itself. Rejects with a message for the user:
    /// unreachable, a refused login, or a changed host key.
    pub async fn test(config: HostConfig) -> Result<About, String> {
        let host = config.host()?;
        let about = off_thread(async move { conn::test(&host).await }).await?;
        Ok(About { system: about.system, shell: about.shell, hostname: about.hostname })
    }

    /// Runs `command` in the host's shell as the detached job
    /// `idempotencyKey` (letters, digits, `-` and `_`; the TS host prefixes
    /// an install ID), unless that job exists already, then waits up to
    /// `timeoutSeconds` (0 to 600, default 60) for it. A rerun with the same
    /// key finds the job instead of running the command again.
    pub async fn exec(
        config: HostConfig,
        command: String,
        timeout_seconds: Option<f64>,
        idempotency_key: String,
    ) -> Result<SshJobResult, String> {
        let host = config.host()?;
        let wait = script::clamp_seconds(timeout_seconds, 60);
        let result = off_thread(async move { conn::exec_job(&command, &idempotency_key, &host, wait).await }).await?;
        Ok(result.into())
    }

    /// Waits up to `waitSeconds` (0 to 600, default 30) for job `job`, and
    /// returns its state and output so far.
    pub async fn job(config: HostConfig, job: String, wait_seconds: Option<f64>) -> Result<SshJobResult, String> {
        let host = config.host()?;
        let wait = script::clamp_seconds(wait_seconds, 30);
        let job = job.trim().to_owned();
        let result = off_thread(async move { conn::collect(&job, &host, wait).await }).await?;
        Ok(result.into())
    }

    /// Closes the host's kept connection (it changed or was removed); the
    /// next call opens a new one.
    pub fn disconnect(id: String) {
        conn::drop_connection(&id);
    }

    /// Closes every kept connection.
    pub fn disconnect_all() {
        conn::drop_all();
    }

    /// A new Ed25519 key pair; `comment` ends the public key line
    /// (`pi-durable@my-phone`, say).
    pub fn generate_key(comment: Option<String>) -> Result<KeyPair, String> {
        let (private_key, public_key) = keys::generate(comment.as_deref().unwrap_or(""))?;
        Ok(KeyPair { private_key, public_key })
    }

    /// Reads an OpenSSH private key's type and public key, without its
    /// passphrase. Throws, with a way out, for other formats.
    pub fn key_info(private_key: String) -> Result<KeyInfo, String> {
        let info = keys::info(&private_key)?;
        Ok(KeyInfo { kind: info.kind, public_key: info.public_key, encrypted: info.encrypted })
    }

    /// Checks that a private key can log in, decrypting it with
    /// `passphrase`; returns its public key line. Throws why not.
    pub fn check_key(private_key: String, passphrase: Option<String>) -> Result<String, String> {
        keys::check(&private_key, passphrase.as_deref())
    }

    /// `SHA256:…` of a public key line, as `ssh-keygen -l` prints it; `null`
    /// when it isn't one.
    pub fn fingerprint(public_key: String) -> Option<String> {
        keys::fingerprint(&public_key)
    }

    /// What the user typed as the host (a name, `user@host:port`, `[v6]:port`,
    /// a pasted `ssh://` URL), read as host, user and port; `null` when no
    /// host is left.
    pub fn parse_address(text: String) -> Option<ParsedAddress> {
        address::parse(&text).map(|(host, user, port)| ParsedAddress { host, user, port })
    }
}
