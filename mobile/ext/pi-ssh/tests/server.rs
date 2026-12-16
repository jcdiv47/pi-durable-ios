//! Against an SSH server in the test process (russh's), whose exec requests
//! run in `/bin/sh` with `HOME` in a temporary directory, so the job scripts
//! run for real: host keys, logins, exec, job, replay and connection reuse.
#![cfg(unix)]

use std::collections::HashMap;
use std::path::PathBuf;
use std::process::Stdio;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};

use pi_ssh::address::Address;
use pi_ssh::conn::{self, Host, Login};
use pi_ssh::keys;
use pi_ssh::script::Shell;
use russh::keys::{PrivateKey, PublicKey};
use russh::server::{self, Auth, Msg, Server as _, Session, VerifiedPublicKey};
use russh::{Channel, ChannelId};
use tokio::io::AsyncWriteExt;
use tokio::process::ChildStdin;

struct TestServer {
    port: u16,
    home: PathBuf,
    host_key: String,
    user_key: (String, String),
    logins: Arc<AtomicUsize>,
}

impl TestServer {
    async fn start() -> TestServer {
        Self::start_with_keys(&[]).await
    }

    async fn start_with_keys(extra_user_keys: &[&str]) -> TestServer {
        let n = NEXT.fetch_add(1, Ordering::SeqCst);
        let home = std::env::temp_dir().join(format!("pi-ssh-server-{}-{n}", std::process::id()));
        let _ = std::fs::remove_dir_all(&home);
        std::fs::create_dir_all(&home).unwrap();
        let (host_private, host_key) = keys::generate("").unwrap();
        let user_key = keys::generate("pi@test").unwrap();
        let config = Arc::new(server::Config {
            keys: vec![PrivateKey::from_openssh(&host_private).unwrap()],
            auth_rejection_time: std::time::Duration::from_millis(10),
            auth_rejection_time_initial: Some(std::time::Duration::ZERO),
            ..Default::default()
        });
        let listener: &'static tokio::net::TcpListener =
            Box::leak(Box::new(tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap()));
        let port = listener.local_addr().unwrap().port();
        let logins = Arc::new(AtomicUsize::new(0));
        let factory: &'static mut Factory = Box::leak(Box::new(Factory {
            home: home.clone(),
            user_keys: std::iter::once(user_key.1.as_str())
                .chain(extra_user_keys.iter().copied())
                .map(|line| PublicKey::from_openssh(line.trim()).unwrap())
                .collect(),
            logins: logins.clone(),
        }));
        let running = factory.run_on_socket(config, listener);
        tokio::spawn(running);
        TestServer { port, home, host_key, user_key, logins }
    }

    fn logins(&self) -> usize {
        self.logins.load(Ordering::SeqCst)
    }

    fn host(&self, id: &str, login: Login, pinned: Option<&str>, shell: Shell) -> Host {
        Host {
            id: id.into(),
            name: "Test".into(),
            address: Address { user: "pi".into(), host: "127.0.0.1".into(), port: self.port },
            shell,
            pinned: Some(pinned.unwrap_or(&self.host_key).to_owned()),
            login,
        }
    }

    fn key_host(&self, id: &str) -> Host {
        let login = Login::Key { private_key: self.user_key.0.clone(), passphrase: None };
        self.host(id, login, None, Shell::Sh)
    }
}

impl Drop for TestServer {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.home);
    }
}

static NEXT: AtomicUsize = AtomicUsize::new(0);

#[derive(Clone)]
struct Factory {
    home: PathBuf,
    user_keys: Vec<PublicKey>,
    logins: Arc<AtomicUsize>,
}

impl server::Server for Factory {
    type Handler = Client;
    fn new_client(&mut self, _: Option<std::net::SocketAddr>) -> Client {
        Client { factory: self.clone(), stdin: Arc::new(Mutex::new(HashMap::new())) }
    }
}

struct Client {
    factory: Factory,
    stdin: Arc<Mutex<HashMap<ChannelId, ChildStdin>>>,
}

impl server::Handler for Client {
    type Error = russh::Error;

    async fn auth_password(&mut self, user: &str, password: &str) -> Result<Auth, Self::Error> {
        self.factory.logins.fetch_add(1, Ordering::SeqCst);
        Ok(if user == "pi" && password == "secret" { Auth::Accept } else { Auth::reject() })
    }

    async fn auth_publickey(&mut self, user: &str, key: VerifiedPublicKey<'_>) -> Result<Auth, Self::Error> {
        self.factory.logins.fetch_add(1, Ordering::SeqCst);
        let ok = user == "pi" && self.factory.user_keys.iter().any(|k| k.key_data() == key.public_key.key_data());
        Ok(if ok { Auth::Accept } else { Auth::reject() })
    }

    async fn channel_open_session(
        &mut self,
        _channel: Channel<Msg>,
        reply: server::ChannelOpenHandle,
        _session: &mut Session,
    ) -> Result<(), Self::Error> {
        reply.accept().await;
        Ok(())
    }

    async fn exec_request(&mut self, channel: ChannelId, data: &[u8], session: &mut Session) -> Result<(), Self::Error> {
        assert_eq!(data, b"sh -s", "the scripts go to sh on stdin");
        let mut child = tokio::process::Command::new("/bin/sh")
            .arg("-s")
            .env_clear()
            .env("HOME", &self.factory.home)
            .env("SHELL", "/bin/sh")
            .env("PATH", "/usr/bin:/bin:/usr/sbin:/sbin")
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .unwrap();
        self.stdin.lock().unwrap().insert(channel, child.stdin.take().unwrap());
        session.channel_success(channel)?;
        let handle = session.handle();
        tokio::spawn(async move {
            let output = child.wait_with_output().await.unwrap();
            let _ = handle.data(channel, output.stdout).await;
            let _ = handle.extended_data(channel, 1, output.stderr).await;
            let _ = handle.exit_status_request(channel, output.status.code().unwrap_or(1) as u32).await;
            let _ = handle.eof(channel).await;
            let _ = handle.close(channel).await;
        });
        Ok(())
    }

    async fn data(&mut self, channel: ChannelId, data: &[u8], _session: &mut Session) -> Result<(), Self::Error> {
        let stdin = self.stdin.lock().unwrap().remove(&channel);
        if let Some(mut stdin) = stdin {
            stdin.write_all(data).await.unwrap();
            self.stdin.lock().unwrap().insert(channel, stdin);
        }
        Ok(())
    }

    async fn channel_eof(&mut self, channel: ChannelId, _session: &mut Session) -> Result<(), Self::Error> {
        // Closing the child's stdin ends the script.
        self.stdin.lock().unwrap().remove(&channel);
        Ok(())
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn reading_the_host_key_offers_no_login() {
    let server = TestServer::start().await;
    let address = Address { user: String::new(), host: "127.0.0.1".into(), port: server.port };
    let probed = conn::probe(&address).await.unwrap();
    assert!(keys::same_key(&probed.line, &server.host_key));
    assert_eq!(probed.algorithm, "ED25519");
    assert_eq!(Some(probed.fingerprint), keys::fingerprint(&server.host_key));
    assert_eq!(server.logins(), 0, "nothing was offered before the user confirmed the key");
}

#[tokio::test(flavor = "multi_thread")]
async fn passwords_log_in_only_with_the_pinned_key() {
    let server = TestServer::start().await;
    let wrong = server.host("pw-wrong", Login::Password("wrong".into()), None, Shell::Sh);
    let error = conn::test(&wrong).await.unwrap_err();
    assert!(error.contains("refused the user name or password"), "{error}");
    assert!(server.logins() > 0);

    let right = server.host("pw-right", Login::Password("secret".into()), None, Shell::Login);
    let about = conn::test(&right).await.unwrap();
    assert_eq!(about.shell.as_deref(), Some("/bin/sh"));
    assert!(about.system.is_some() && about.hostname.is_some(), "{about:?}");
}

#[tokio::test(flavor = "multi_thread")]
async fn a_changed_host_key_stops_the_connection_before_login() {
    let server = TestServer::start().await;
    let impostor = keys::generate("").unwrap().1;
    let host = server.host("changed", Login::Password("secret".into()), Some(&impostor), Shell::Sh);
    let error = conn::test(&host).await.unwrap_err();
    assert!(error.contains("host key changed"), "{error}");
    assert!(error.contains(&keys::fingerprint(&server.host_key).unwrap()), "names the new key: {error}");
    assert_eq!(server.logins(), 0);

    let mut unpinned = server.host("unpinned", Login::Password("secret".into()), None, Shell::Sh);
    unpinned.pinned = None;
    let error = conn::exec_job("true", "j", &unpinned, 1).await.unwrap_err();
    assert!(error.contains("isn't confirmed yet"), "{error}");
    unpinned.pinned = Some("  ".into());
    assert!(conn::exec_job("true", "j", &unpinned, 1).await.is_err());
    assert_eq!(server.logins(), 0);
}

#[tokio::test(flavor = "multi_thread")]
async fn a_command_keeps_exit_code_stdout_and_stderr_apart() {
    let server = TestServer::start().await;
    let host = server.key_host("cmd");
    let command = r#"printf '%s\n' "it's" 'a "b"' "$HOME" | sed 's/^/> /'
echo oops >&2
cat <<'EOF'
PI_SSH_RUN
EOF
exit 3"#;
    let result = conn::exec_job(command, "cmd-1", &host, 20).await.unwrap();
    let c = &result.collected;
    assert_eq!((c.state.as_str(), c.exit_code), ("done", Some(3)), "{result:?}");
    assert_eq!(c.stdout, format!("> it's\n> a \"b\"\n> {}\nPI_SSH_RUN\n", server.home.display()));
    assert_eq!((result.stderr.as_str(), c.stderr_bytes), ("oops\n", 5));
    assert_eq!((result.host.as_str(), result.job.as_str()), ("cmd", "cmd-1"));
    assert!(conn::exec_job("  \n", "cmd-2", &host, 1).await.unwrap_err().contains("empty"));
    assert!(conn::exec_job("ls", "../../etc", &host, 1).await.unwrap_err().contains("Bad job ID"));
    assert!(conn::collect("a b", &host, 0).await.unwrap_err().contains("Bad job ID"));
}

#[tokio::test(flavor = "multi_thread")]
async fn the_same_job_twice_runs_once() {
    let server = TestServer::start().await;
    let host = server.key_host("replay");
    let command = r#"echo run >> "$HOME/count"; wc -l < "$HOME/count" | tr -d ' '"#;
    let first = conn::exec_job(command, "replay-1", &host, 20).await.unwrap();
    // As after a relaunch: a new connection. (Not `drop_all`: the other
    // tests' connections are in the same cache.)
    conn::drop_connection("replay");
    let second = conn::exec_job(command, "replay-1", &host, 20).await.unwrap();
    assert_eq!(first.collected.stdout, "1\n");
    assert_eq!(second, first);
    let third = conn::exec_job(command, "replay-2", &host, 20).await.unwrap();
    assert_eq!(third.collected.stdout, "2\n");
}

#[tokio::test(flavor = "multi_thread")]
async fn a_slow_command_outlives_the_wait_and_the_connection() {
    let server = TestServer::start().await;
    let host = server.key_host("slow");
    let started = conn::exec_job("echo early; sleep 2; echo late", "slow-1", &host, 0).await.unwrap();
    let c = &started.collected;
    assert_eq!(c.state, "running", "{started:?}");
    assert!(c.pid.is_some() && c.exit_code.is_none());
    conn::drop_connection("slow");
    let finished = conn::collect("slow-1", &host, 10).await.unwrap();
    let c = &finished.collected;
    assert_eq!((c.state.as_str(), c.exit_code, c.stdout.as_str()), ("done", Some(0), "early\nlate\n"));
    assert_eq!(conn::collect("nope", &host, 0).await.unwrap().collected.state, "missing");
}

#[tokio::test(flavor = "multi_thread")]
async fn long_output_is_cut_to_its_start_and_end() {
    let server = TestServer::start().await;
    let result = conn::exec_job("seq 1 20000", "long-1", &server.key_host("long"), 20).await.unwrap();
    let c = &result.collected;
    assert_eq!(c.stdout_bytes, 108_894);
    assert!(c.stdout.starts_with("1\n2\n3\n") && c.stdout.ends_with("19999\n20000\n"));
    assert!(c.stdout.contains("bytes cut") && c.stdout.len() < 24_200);
}

#[tokio::test(flavor = "multi_thread")]
async fn connections_are_kept_and_replaced_when_the_login_changes() {
    let server = TestServer::start().await;
    let host = server.key_host("reuse");
    conn::exec_job("true", "reuse-1", &host, 5).await.unwrap();
    conn::exec_job("true", "reuse-2", &host, 5).await.unwrap();
    conn::collect("reuse-1", &host, 0).await.unwrap();
    assert_eq!(server.logins(), 1, "one login for three calls");
    // Another login for the same host ID: a new connection, and it must work.
    let password = server.host("reuse", Login::Password("secret".into()), None, Shell::Sh);
    conn::collect("reuse-1", &password, 0).await.unwrap();
    assert_eq!(server.logins(), 2);
    // A wrong one now fails instead of riding on the open connection.
    let wrong = server.host("reuse", Login::Password("nope".into()), None, Shell::Sh);
    assert!(conn::collect("reuse-1", &wrong, 0).await.is_err());
}

#[tokio::test(flavor = "multi_thread")]
async fn a_key_the_server_doesnt_know_is_refused() {
    let server = TestServer::start().await;
    let other = keys::generate("").unwrap().0;
    let host = server.host("otherkey", Login::Key { private_key: other, passphrase: None }, None, Shell::Sh);
    let error = conn::test(&host).await.unwrap_err();
    assert!(error.contains("refused the key"), "{error}");
}

fn keygen(kind: &str, passphrase: &str) -> (String, String) {
    let n = NEXT.fetch_add(1, Ordering::SeqCst);
    let dir = std::env::temp_dir().join(format!("pi-ssh-keygen-server-{}-{n}", std::process::id()));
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
    let status = cmd.status().expect("ssh-keygen must be installed to run server key tests");
    assert!(status.success(), "ssh-keygen -t {kind} failed: {status}");
    let private = std::fs::read_to_string(&path).unwrap();
    let public = std::fs::read_to_string(dir.join("key.pub")).unwrap();
    let _ = std::fs::remove_dir_all(&dir);
    (private, public)
}

#[tokio::test(flavor = "multi_thread")]
async fn ecdsa_and_encrypted_keys_log_in_and_rsa_keys_say_why_not() {
    let (rsa, rsa_pub) = keygen("rsa", "");
    let (ecdsa, ecdsa_pub) = keygen("ecdsa", "");
    let (enc, enc_pub) = keygen("ed25519", "pass phrase");
    let server = TestServer::start_with_keys(&[&rsa_pub, &ecdsa_pub, &enc_pub]).await;
    let login = Login::Key { private_key: rsa, passphrase: None };
    let error = conn::test(&server.host("rsa", login, None, Shell::Sh)).await.unwrap_err();
    assert!(error.contains("this is an RSA key"), "{error}");
    for (id, private_key, passphrase) in [
        ("ecdsa", ecdsa.as_str(), None),
        ("enc", enc.as_str(), Some("pass phrase")),
    ] {
        let login = Login::Key { private_key: private_key.into(), passphrase: passphrase.map(Into::into) };
        let about = conn::test(&server.host(id, login, None, Shell::Sh)).await;
        assert!(about.is_ok(), "{id}: {about:?}");
    }
    let login = Login::Key { private_key: enc, passphrase: None };
    let error = conn::test(&server.host("enc-nopass", login, None, Shell::Sh)).await.unwrap_err();
    assert!(error.contains("Enter its passphrase"), "{error}");
}
