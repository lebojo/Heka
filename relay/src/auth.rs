use std::collections::HashMap;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use hmac::{Hmac, Mac};
use sha2::Sha256;

pub const CLOCK_SKEW: u64 = 120;
const PROTOCOL: &str = "heka-relay/1";

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Command {
    Hello,
    Connect,
    Join,
}

impl Command {
    pub fn name(self) -> &'static str {
        match self {
            Command::Hello => "HELLO",
            Command::Connect => "CONNECT",
            Command::Join => "JOIN",
        }
    }

    fn parse(value: &str) -> Option<Self> {
        match value {
            "HELLO" => Some(Command::Hello),
            "CONNECT" => Some(Command::Connect),
            "JOIN" => Some(Command::Join),
            _ => None,
        }
    }
}

#[derive(Debug, PartialEq, Eq)]
pub struct Preamble {
    pub command: Command,
    pub id: String,
    pub timestamp: u64,
    pub nonce: String,
    pub signature: String,
}

impl Preamble {
    pub fn parse(line: &str) -> Option<Self> {
        let mut parts = line.trim_end_matches(['\r', '\n']).split(' ');
        let command = Command::parse(parts.next()?)?;
        let id = parts.next()?;
        let timestamp = parts.next()?.parse().ok()?;
        let nonce = parts.next()?;
        let signature = parts.next()?;
        let valid_id = (1..=64).contains(&id.len())
            && id.bytes().all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'-' | b'_' | b'.'));
        let valid_nonce = (16..=64).contains(&nonce.len()) && nonce.bytes().all(|byte| byte.is_ascii_hexdigit());
        let valid_signature = signature.len() == 64 && signature.bytes().all(|byte| byte.is_ascii_hexdigit());
        if parts.next().is_some() || !valid_id || !valid_nonce || !valid_signature {
            return None;
        }
        Some(Preamble {
            command,
            id: id.to_owned(),
            timestamp,
            nonce: nonce.to_owned(),
            signature: signature.to_owned(),
        })
    }

    pub fn is_signed_with(&self, password: &[u8]) -> bool {
        let Ok(signature) = hex::decode(&self.signature) else { return false };
        mac(password, self.command, &self.id, self.timestamp, &self.nonce).verify_slice(&signature).is_ok()
    }

    pub fn is_fresh(&self, now: u64) -> bool {
        now.abs_diff(self.timestamp) <= CLOCK_SKEW
    }
}

fn mac(password: &[u8], command: Command, id: &str, timestamp: u64, nonce: &str) -> Hmac<Sha256> {
    let mut mac = Hmac::<Sha256>::new_from_slice(password).expect("HMAC accepts any key length");
    mac.update(format!("{PROTOCOL} {} {id} {timestamp} {nonce}", command.name()).as_bytes());
    mac
}

pub fn sign(password: &[u8], command: Command, id: &str, timestamp: u64, nonce: &str) -> String {
    hex::encode(mac(password, command, id, timestamp, nonce).finalize().into_bytes())
}

pub fn unix_now() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|elapsed| elapsed.as_secs()).unwrap_or(0)
}

#[derive(Default)]
pub struct NonceCache {
    seen: HashMap<String, Instant>,
    pruned: Option<Instant>,
}

impl NonceCache {
    pub fn insert(&mut self, nonce: &str, now: Instant) -> bool {
        let lifetime = Duration::from_secs(CLOCK_SKEW * 2 + 1);
        if self.pruned.is_none_or(|pruned| now.duration_since(pruned) > Duration::from_secs(30)) {
            self.seen.retain(|_, seen| now.duration_since(*seen) <= lifetime);
            self.pruned = Some(now);
        }
        if self.seen.contains_key(nonce) {
            return false;
        }
        self.seen.insert(nonce.to_owned(), now);
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const PASSWORD: &[u8] = b"correct horse battery";
    const NONCE: &str = "00112233445566778899aabbccddeeff";

    fn line(command: Command, id: &str, timestamp: u64) -> String {
        format!("{} {id} {timestamp} {NONCE} {}\n", command.name(), sign(PASSWORD, command, id, timestamp, NONCE))
    }

    #[test]
    fn accepts_signed_preamble() {
        let preamble = Preamble::parse(&line(Command::Hello, "my-mac", 1_000)).unwrap();
        assert_eq!(preamble.command, Command::Hello);
        assert!(preamble.is_signed_with(PASSWORD));
        assert!(!preamble.is_signed_with(b"wrong password"));
    }

    #[test]
    fn signature_covers_command_and_id() {
        let signature = sign(PASSWORD, Command::Hello, "my-mac", 1_000, NONCE);
        let forged = Preamble::parse(&format!("CONNECT my-mac 1000 {NONCE} {signature}")).unwrap();
        assert!(!forged.is_signed_with(PASSWORD));
        let renamed = Preamble::parse(&format!("HELLO other-mac 1000 {NONCE} {signature}")).unwrap();
        assert!(!renamed.is_signed_with(PASSWORD));
    }

    #[test]
    fn rejects_malformed_preambles() {
        for bad in ["", "HELLO", "PING my-mac 1 0011223344556677 aa", "HELLO my mac 1 0011223344556677 aa",
                    &format!("{} extra", line(Command::Join, "id", 1).trim_end())] {
            assert!(Preamble::parse(bad).is_none(), "{bad:?}");
        }
    }

    #[test]
    fn matches_heka_app_signature() {
        assert_eq!(
            sign(b"a-relay-password-for-tests", Command::Hello, "my-mac", 1000, NONCE),
            "b21e5401f1969787766f3fd87483403933cae0cd0d3cb8c866b0eef8bbb87ca4"
        );
    }

    #[test]
    fn checks_freshness() {
        let preamble = Preamble::parse(&line(Command::Hello, "my-mac", 1_000)).unwrap();
        assert!(preamble.is_fresh(1_000 + CLOCK_SKEW));
        assert!(preamble.is_fresh(1_000 - CLOCK_SKEW));
        assert!(!preamble.is_fresh(1_001 + CLOCK_SKEW));
    }

    #[test]
    fn rejects_replayed_nonce() {
        let mut cache = NonceCache::default();
        let now = Instant::now();
        assert!(cache.insert(NONCE, now));
        assert!(!cache.insert(NONCE, now));
        assert!(cache.insert(NONCE, now + Duration::from_secs(CLOCK_SKEW * 3)));
    }
}
