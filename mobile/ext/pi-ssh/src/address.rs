//! Host addresses: what the user typed in Settings, and a host's
//! `user@host[:port]`.

/// What the user typed as the host, read the way they likely meant it: a
/// bare name or IP, `user@host`, `host:port`, `[v6]:port`, or a pasted URL
/// (`http://…`, `ssh://user@host:2222/`). `None` when no host is left.
/// Returns `(host, user, port)`; a port outside 1 ..= 65535 is left out.
pub fn parse(text: &str) -> Option<(String, Option<String>, Option<u16>)> {
    let mut rest = text.trim();
    if let Some(at) = rest.find("://") {
        rest = &rest[at + 3..];
    }
    if let Some(at) = rest.find(['/', '?', '#']) {
        rest = &rest[..at];
    }
    let mut user = None;
    if let Some(at) = rest.rfind('@') {
        user = Some(&rest[..at]);
        rest = &rest[at + 1..];
    }
    let mut port: Option<&str> = None;
    if let Some(bracketed) = rest.strip_prefix('[') {
        let close = bracketed.find(']')?;
        let after = &bracketed[close + 1..];
        port = after.strip_prefix(':');
        rest = &bracketed[..close];
    } else if rest.matches(':').count() == 1 {
        let (host, p) = rest.split_once(':').expect("one colon");
        port = Some(p);
        rest = host;
    }
    if rest.is_empty() || rest.chars().any(|c| c.is_whitespace() || c == '@') {
        return None;
    }
    let port = port.and_then(|p| p.parse::<u32>().ok()).filter(|p| (1..=65535).contains(p)).map(|p| p as u16);
    let user = user.filter(|u| !u.is_empty()).map(str::to_owned);
    Some((rest.to_owned(), user, port))
}

/// Where a configured host is: `user@host`, `user@host:port`, or
/// `user@[v6]:port`. The user is required; the port defaults to 22.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Address {
    pub user: String,
    pub host: String,
    pub port: u16,
}

impl Address {
    /// Reads a host's `address`.
    pub fn parse(text: &str) -> Result<Address, String> {
        match parse(text) {
            Some((host, Some(user), port)) => Ok(Address { user, host, port: port.unwrap_or(22) }),
            Some((_, None, _)) => Err(format!("The address {text} has no user name: write it as user@host.")),
            None => Err(format!("The address {text} isn't a host: write it as user@host or user@host:port.")),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn check(text: &str, host: &str, user: Option<&str>, port: Option<u16>) {
        let parsed = parse(text);
        assert_eq!(parsed, Some((host.to_owned(), user.map(str::to_owned), port)), "{text}");
    }

    #[test]
    fn pasted_urls_and_user_at_host_port() {
        check("192.168.2.144", "192.168.2.144", None, None);
        check(" http://192.168.2.144 ", "192.168.2.144", None, None);
        check("http://192.168.2.144/", "192.168.2.144", None, None);
        check("ssh://me@nas.local:2222", "nas.local", Some("me"), Some(2222));
        check("me@box", "box", Some("me"), None);
        check("box:22", "box", None, Some(22));
        check("[fd00::1]:2200", "fd00::1", None, Some(2200));
        check("fd00::1", "fd00::1", None, None);
        check("box:99999", "box", None, None);
        check("@box", "box", None, None);
        check("a@b@box", "box", Some("a@b"), None);
        assert_eq!(parse(""), None);
        assert_eq!(parse("http://"), None);
        assert_eq!(parse("a b"), None);
        assert_eq!(parse("[fd00::1"), None);
    }

    #[test]
    fn host_addresses() {
        assert_eq!(
            Address::parse("pi@nas.local").unwrap(),
            Address { user: "pi".into(), host: "nas.local".into(), port: 22 }
        );
        assert_eq!(Address::parse("pi@10.0.0.2:2222").unwrap().port, 2222);
        assert_eq!(Address::parse("pi@[fd00::1]:2200").unwrap().host, "fd00::1");
        assert!(Address::parse("nas.local").unwrap_err().contains("no user name"));
        assert!(Address::parse("pi@").is_err());
    }
}
