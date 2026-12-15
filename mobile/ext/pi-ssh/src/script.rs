//! The POSIX sh scripts behind `exec` and `job`.
//!
//! Every command runs as a detached job in `~/.cache/pi-durable/ssh/<job>/` on
//! the remote machine: `cmd` (the command), `out`, `err`, `pid`, and `exit`
//! once it finished. The job ID comes from the tool task, so a tool call that
//! reruns after Pi was killed finds the job it started (`mkdir` decides,
//! atomically) and waits for it instead of running the command again. The job
//! also keeps running while the phone suspends Pi.
//!
//! The scripts go to `sh -s` on stdin, never in the exec request, so the
//! user's login shell (fish, say) never parses them; the command itself
//! reaches the remote side only inside a quoted heredoc.

use nsh_core::prelude::*;

/// Where the jobs live on the remote machine (a shell word, quoted).
pub const BASE: &str = r#""${HOME:-/tmp}/.cache/pi-durable/ssh""#;
/// Days a finished job's files are kept.
pub const KEEP_DAYS: u32 = 7;
/// Bytes of a job's stdout `collect` returns: its start and its end.
pub const OUT_LIMIT: usize = 24_000;
/// Bytes of a job's stderr `collect` returns.
pub const ERR_LIMIT: usize = 8_000;

/// The shell a host's commands run in.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, PropEnum)]
pub enum Shell {
    /// The user's login shell (`$SHELL`), as `ssh host command` would use.
    #[default]
    Login,
    /// `bash -l`.
    Bash,
    /// `zsh -l`.
    Zsh,
    /// `fish -l`.
    Fish,
    /// Plain `sh`.
    Sh,
}

impl Shell {
    /// The command that runs a command string, for the job script (POSIX sh,
    /// single-quote safe).
    pub fn invocation(self) -> &'static str {
        match self {
            Shell::Login => r#""${SHELL:-/bin/sh}" -l -c"#,
            Shell::Bash => "bash -l -c",
            Shell::Zsh => "zsh -l -c",
            Shell::Fish => "fish -l -c",
            Shell::Sh => "sh -c",
        }
    }
}

/// Job IDs are file names: ASCII letters, digits, `-` and `_`, at most 96.
pub fn valid_job(job: &str) -> bool {
    !job.is_empty()
        && job.chars().count() <= 96
        && job.chars().all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_')
}

/// A heredoc delimiter the command is unlikely to contain:
/// `PI_SSH_<32 random hex digits>`.
pub fn delimiter() -> String {
    use ring::rand::SecureRandom;
    let mut bytes = [0u8; 16];
    // A failing system RNG leaves zeros: still a valid (if guessable) delimiter.
    let _ = ring::rand::SystemRandom::new().fill(&mut bytes);
    let hex: String = bytes.iter().map(|b| format!("{b:02X}")).collect();
    format!("PI_SSH_{hex}")
}

/// Starts the job unless its directory exists; prints `pi-ssh:started` or
/// `pi-ssh:exists` (or `pi-ssh:error <why>`).
///
/// # Panics
///
/// On a job ID [`valid_job`] refuses.
pub fn start(job: &str, command: &str, shell: Shell, delimiter: &str) -> String {
    assert!(valid_job(job), "bad job ID");
    let invocation = shell.invocation();
    // Commands and their output are private to the account: other users on
    // the machine must not read them.
    format!(
        r#"umask 077
b={BASE}
d="$b/{job}"
mkdir -p "$b" 2>/dev/null || {{ echo "pi-ssh:error Can't create $b"; exit 0; }}
chmod 700 "$b" 2>/dev/null
find "$b" -mindepth 1 -maxdepth 1 -type d -mtime +{KEEP_DAYS} -exec rm -rf {{}} + 2>/dev/null
if mkdir "$d" 2>/dev/null; then
cat > "$d/cmd" <<'{delimiter}'
{command}
{delimiter}
cat > "$d/run" <<'PI_SSH_RUN'
cd "$HOME" 2>/dev/null
{invocation} "$(cat "$1/cmd")" > "$1/out" 2> "$1/err" < /dev/null
echo $? > "$1/exit.tmp"
mv "$1/exit.tmp" "$1/exit"
PI_SSH_RUN
if command -v setsid >/dev/null 2>&1; then
setsid nohup sh "$d/run" "$d" > /dev/null 2>&1 < /dev/null &
else
nohup sh "$d/run" "$d" > /dev/null 2>&1 < /dev/null &
fi
echo $! > "$d/pid"
echo "pi-ssh:started"
else
echo "pi-ssh:exists"
fi
exit 0
"#
    )
}

/// Waits up to `seconds` for the job, then prints its state lines,
/// `pi-ssh:stdout`, and its stdout (cut to `out_limit` bytes: the first third
/// and the rest from the end); its stderr (cut to `err_limit`: the first
/// quarter and the rest from the end) goes to stderr.
///
/// # Panics
///
/// On a job ID [`valid_job`] refuses.
pub fn collect(job: &str, seconds: u64, out_limit: usize, err_limit: usize) -> String {
    assert!(valid_job(job), "bad job ID");
    let (out_head, err_head) = (out_limit / 3, err_limit / 4);
    format!(
        r#"d={BASE}/{job}
[ -d "$d" ] || {{ echo "pi-ssh:missing"; exit 0; }}
end=$(( $(date +%s) + {seconds} ))
while [ ! -f "$d/exit" ] && [ "$(date +%s)" -lt "$end" ]; do sleep 0.2 2>/dev/null || sleep 1; done
pid=$(cat "$d/pid" 2>/dev/null)
if [ -f "$d/exit" ]; then echo "pi-ssh:done $(cat "$d/exit") $pid"
elif [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then echo "pi-ssh:running 0 $pid"
elif [ -f "$d/exit" ]; then echo "pi-ssh:done $(cat "$d/exit") $pid"
else echo "pi-ssh:lost 0 $pid"; fi
size() {{ if [ -f "$1" ]; then wc -c < "$1" | tr -d ' '; else echo 0; fi; }}
so=$(size "$d/out"); se=$(size "$d/err")
echo "pi-ssh:size $so $se"
clip() {{
if [ "$2" -le "$3" ]; then cat "$1" 2>/dev/null
else head -c "$4" "$1"; printf '\n[… %s bytes cut …]\n' $(( $2 - $3 )); tail -c $(( $3 - $4 )) "$1"; fi
}}
echo "pi-ssh:stdout"
clip "$d/out" "$so" {out_limit} {out_head}
clip "$d/err" "$se" {err_limit} {err_head} >&2
exit 0
"#
    )
}

/// A short look at the machine, for Settings' "Test connection".
pub const ABOUT: &str = r#"echo "pi-ssh:shell ${SHELL:-}"
echo "pi-ssh:system $(uname -sr 2>/dev/null)"
echo "pi-ssh:host $(hostname 2>/dev/null)"
exit 0
"#;

/// What the start script printed.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Started {
    /// The job started now.
    Started,
    /// The job's directory was there: an earlier call started it.
    Exists,
    /// The script could not start it.
    Error(String),
    /// Neither: the start was cut off, or the shell is not POSIX.
    Unknown,
}

/// Reads the start script's output.
pub fn parse_started(stdout: &str) -> Started {
    if let Some(line) = stdout.lines().find(|l| l.starts_with("pi-ssh:error")) {
        let message = line.strip_prefix("pi-ssh:error").unwrap_or(line).trim_start();
        return Started::Error(message.to_owned());
    }
    if stdout.contains("pi-ssh:started") {
        Started::Started
    } else if stdout.contains("pi-ssh:exists") {
        Started::Exists
    } else {
        Started::Unknown
    }
}

/// What `collect` printed.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Collected {
    /// `done`, `running`, `lost` or `missing`.
    pub state: String,
    pub exit_code: Option<i64>,
    pub pid: Option<i64>,
    pub stdout_bytes: u64,
    pub stderr_bytes: u64,
    pub stdout: String,
}

/// Reads `collect`'s stdout: state lines, then everything after the first
/// `pi-ssh:stdout` line is the job's stdout.
pub fn parse(stdout: &str) -> Collected {
    let mut collected = Collected {
        state: "missing".into(),
        ..Default::default()
    };
    let (head, body) = split(stdout);
    for line in head.split('\n').filter(|l| !l.is_empty()) {
        let fields: Vec<&str> = line.split(' ').filter(|f| !f.is_empty()).collect();
        match fields.first().copied() {
            Some(tag @ ("pi-ssh:done" | "pi-ssh:running" | "pi-ssh:lost")) => {
                collected.state = tag["pi-ssh:".len()..].to_owned();
                collected.exit_code = if collected.state == "done" {
                    fields.get(1).and_then(|f| f.parse().ok())
                } else {
                    None
                };
                collected.pid = fields.get(2).and_then(|f| f.parse().ok());
            }
            Some("pi-ssh:missing") => collected.state = "missing".into(),
            Some("pi-ssh:size") => {
                collected.stdout_bytes = fields.get(1).and_then(|f| f.parse().ok()).unwrap_or(0);
                collected.stderr_bytes = fields.get(2).and_then(|f| f.parse().ok()).unwrap_or(0);
            }
            _ => {}
        }
    }
    collected.stdout = body.to_owned();
    collected
}

fn split(text: &str) -> (&str, &str) {
    const MARKER: &str = "pi-ssh:stdout\n";
    if let Some(body) = text.strip_prefix(MARKER) {
        return ("", body);
    }
    match text.find(&format!("\n{MARKER}")) {
        Some(at) => (&text[..at], &text[at + 1 + MARKER.len()..]),
        None => (text, ""),
    }
}

/// What the `ABOUT` script printed: `(shell, system, hostname)`, each `None`
/// when empty.
pub fn parse_about(stdout: &str) -> (Option<String>, Option<String>, Option<String>) {
    let mut shell = None;
    let mut system = None;
    let mut host = None;
    for line in stdout.split('\n') {
        let Some(rest) = line.strip_prefix("pi-ssh:") else { continue };
        let (key, value) = rest.split_once(' ').unwrap_or((rest, ""));
        let value = (!value.is_empty()).then(|| value.to_owned());
        match key {
            "shell" => shell = value,
            "system" => system = value,
            "host" => host = value,
            _ => {}
        }
    }
    (shell, system, host)
}

/// A wait in seconds as the tools take it: `default` when left out, rounded,
/// and within 0 ..= [`MAX_WAIT`].
pub fn clamp_seconds(seconds: Option<f64>, default: u64) -> u64 {
    match seconds {
        Some(s) if s.is_finite() => s.round().clamp(0.0, MAX_WAIT as f64) as u64,
        _ => default.min(MAX_WAIT),
    }
}

/// The longest a call waits; the job keeps running after that and `job`
/// waits again.
pub const MAX_WAIT: u64 = 600;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn job_ids_are_plain_file_names() {
        assert!(valid_job("a1b2c3-t42"));
        assert!(valid_job("A_b-9"));
        for bad in ["", "../x", "a b", "a/b", "$(x)", &"a".repeat(97), "é", "a\nb", "a;b"] {
            assert!(!valid_job(bad), "{bad:?}");
        }
        assert!(valid_job(&"a".repeat(96)));
    }

    #[test]
    fn collect_output_parses() {
        let parsed = parse("pi-ssh:done 3 123\npi-ssh:size 3 4\npi-ssh:stdout\nhi\npi-ssh:stdout\n");
        assert_eq!(
            parsed,
            Collected {
                state: "done".into(),
                exit_code: Some(3),
                pid: Some(123),
                stdout_bytes: 3,
                stderr_bytes: 4,
                stdout: "hi\npi-ssh:stdout\n".into(),
            }
        );
        let running = parse("pi-ssh:running 0 9\npi-ssh:size 0 0\npi-ssh:stdout\n");
        assert_eq!((running.state.as_str(), running.exit_code, running.pid), ("running", None, Some(9)));
        let lost = parse("pi-ssh:lost 0 \npi-ssh:size 0 0\npi-ssh:stdout\n");
        assert_eq!((lost.state.as_str(), lost.exit_code, lost.pid), ("lost", None, None));
        assert_eq!(parse("pi-ssh:missing\n").state, "missing");
        // Nothing at all (a cut-off connection's output) reads as missing.
        assert_eq!(parse("").state, "missing");
        // A job whose output starts with the marker keeps it.
        assert_eq!(parse("pi-ssh:stdout\npi-ssh:done 1 1\n").stdout, "pi-ssh:done 1 1\n");
    }

    #[test]
    fn start_output_parses() {
        assert_eq!(parse_started("pi-ssh:started\n"), Started::Started);
        assert_eq!(parse_started("motd\npi-ssh:exists\n"), Started::Exists);
        assert_eq!(
            parse_started("pi-ssh:error Can't create /x\n"),
            Started::Error("Can't create /x".into())
        );
        assert_eq!(parse_started("fish: Unknown command\n"), Started::Unknown);
    }

    #[test]
    fn about_parses() {
        let (shell, system, host) = parse_about("pi-ssh:shell /bin/zsh\npi-ssh:system Darwin 25.0\npi-ssh:host \n");
        assert_eq!(shell.as_deref(), Some("/bin/zsh"));
        assert_eq!(system.as_deref(), Some("Darwin 25.0"));
        assert_eq!(host, None);
    }

    #[test]
    fn start_script_quotes_the_command_in_a_heredoc() {
        let script = start("job-1", "echo 'hi' \"$HOME\"\nexit 3", Shell::Fish, "PI_SSH_X");
        assert!(script.contains("cat > \"$d/cmd\" <<'PI_SSH_X'\necho 'hi' \"$HOME\"\nexit 3\nPI_SSH_X\n"));
        assert!(script.contains("fish -l -c \"$(cat \"$1/cmd\")\""));
        assert!(script.contains(r#"d="$b/job-1""#));
        assert!(script.starts_with("umask 077\n"));
        assert!(script.contains("-mtime +7 "));
        let login = start("j", "true", Shell::Login, "D");
        assert!(login.contains(r#""${SHELL:-/bin/sh}" -l -c "$(cat"#));
    }

    #[test]
    fn collect_script_has_the_limits() {
        let script = collect("job-1", 30, OUT_LIMIT, ERR_LIMIT);
        assert!(script.contains("clip \"$d/out\" \"$so\" 24000 8000\n"));
        assert!(script.contains("clip \"$d/err\" \"$se\" 8000 2000 >&2\n"));
        assert!(script.contains("+ 30 ))"));
        assert!(script.contains(r"printf '\n[… %s bytes cut …]\n'"));
    }

    #[test]
    #[should_panic]
    fn scripts_refuse_bad_job_ids() {
        collect("../etc", 0, OUT_LIMIT, ERR_LIMIT);
    }

    #[test]
    fn delimiters_differ() {
        let (a, b) = (delimiter(), delimiter());
        assert!(a.starts_with("PI_SSH_") && a.len() == 7 + 32 && a != b);
    }

    #[test]
    fn waits_are_clamped() {
        assert_eq!(clamp_seconds(None, 60), 60);
        assert_eq!(clamp_seconds(Some(-5.0), 60), 0);
        assert_eq!(clamp_seconds(Some(9999.0), 60), 600);
        assert_eq!(clamp_seconds(Some(2.6), 60), 3);
        assert_eq!(clamp_seconds(Some(f64::NAN), 30), 30);
    }

    /// Runs the real scripts in `/bin/sh` with `HOME` in a temporary
    /// directory: the job's states, replay, and the cut of long output.
    #[test]
    fn scripts_run_in_sh() {
        use std::process::{Command, Stdio};
        use std::io::Write;
        let home = std::env::temp_dir().join(format!("pi-ssh-script-{}", std::process::id()));
        std::fs::create_dir_all(&home).unwrap();
        let sh = |script: &str| {
            let mut child = Command::new("/bin/sh")
                .arg("-s")
                .env("HOME", &home)
                .stdin(Stdio::piped())
                .stdout(Stdio::piped())
                .stderr(Stdio::piped())
                .spawn()
                .unwrap();
            child.stdin.take().unwrap().write_all(script.as_bytes()).unwrap();
            let out = child.wait_with_output().unwrap();
            (String::from_utf8_lossy(&out.stdout).into_owned(), String::from_utf8_lossy(&out.stderr).into_owned())
        };
        let command = r#"echo run >> "$HOME/count"; seq 1 20000; echo oops >&2; exit 4"#;
        let (started, _) = sh(&start("long-1", command, Shell::Sh, &delimiter()));
        assert_eq!(parse_started(&started), Started::Started);
        let (out, err) = sh(&collect("long-1", 20, OUT_LIMIT, ERR_LIMIT));
        let collected = parse(&out);
        assert_eq!(collected.state, "done", "{out}");
        assert_eq!(collected.exit_code, Some(4));
        assert!(collected.pid.is_some());
        assert_eq!(collected.stdout_bytes, 108_894);
        assert!(collected.stdout.starts_with("1\n2\n3\n") && collected.stdout.ends_with("19999\n20000\n"));
        assert!(collected.stdout.contains("bytes cut") && collected.stdout.len() < 24_200);
        assert_eq!((err.as_str(), collected.stderr_bytes), ("oops\n", 5));
        // Again with the same ID: found, not run twice.
        let (again, _) = sh(&start("long-1", command, Shell::Sh, &delimiter()));
        assert_eq!(parse_started(&again), Started::Exists);
        assert_eq!(std::fs::read_to_string(home.join("count")).unwrap(), "run\n");
        assert_eq!(parse(&sh(&collect("nope", 0, OUT_LIMIT, ERR_LIMIT)).0).state, "missing");
        // A slow job is running when the wait ends.
        sh(&start("slow-1", "sleep 3", Shell::Sh, &delimiter()));
        let running = parse(&sh(&collect("slow-1", 0, OUT_LIMIT, ERR_LIMIT)).0);
        assert_eq!(running.state, "running");
        assert!(running.pid.is_some() && running.exit_code.is_none());
        // Its files are the account's own.
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let jobs = home.join(".cache/pi-durable/ssh");
            let mode = |p: &std::path::Path| std::fs::metadata(p).unwrap().permissions().mode() & 0o777;
            assert_eq!(mode(&jobs), 0o700);
            assert_eq!(mode(&jobs.join("long-1")), 0o700);
            assert_eq!(mode(&jobs.join("long-1/out")), 0o600);
        }
        let _ = std::fs::remove_dir_all(&home);
    }
}
