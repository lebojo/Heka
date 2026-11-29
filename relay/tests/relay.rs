use std::net::SocketAddr;
use std::time::Duration;

use heka_relay::{sign, Command, Relay};
use tokio::io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader};
use tokio::net::{TcpListener, TcpStream};
use tokio::time::timeout;

const PASSWORD: &str = "a-relay-password-for-tests";

async fn start() -> SocketAddr {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let address = listener.local_addr().unwrap();
    tokio::spawn(Relay::new(PASSWORD, 64).serve(listener));
    address
}

fn now() -> u64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_secs()
}

fn preamble_with(password: &str, command: Command, id: &str, timestamp: u64, nonce: &str) -> String {
    format!("{} {id} {timestamp} {nonce} {}\n", command.name(), sign(password.as_bytes(), command, id, timestamp, nonce))
}

fn preamble(command: Command, id: &str) -> String {
    preamble_with(PASSWORD, command, id, now(), &hex::encode(rand::random::<[u8; 16]>()))
}

async fn line(reader: &mut BufReader<TcpStream>) -> String {
    let mut line = String::new();
    timeout(Duration::from_secs(5), reader.read_line(&mut line)).await.unwrap().unwrap();
    line
}

async fn register(relay: SocketAddr, id: &str) -> BufReader<TcpStream> {
    let mut host = BufReader::new(TcpStream::connect(relay).await.unwrap());
    host.get_mut().write_all(preamble(Command::Hello, id).as_bytes()).await.unwrap();
    assert_eq!(line(&mut host).await, "OK\n");
    host
}

async fn closes(mut stream: TcpStream) -> bool {
    let mut buffer = [0u8; 16];
    matches!(timeout(Duration::from_secs(5), stream.read(&mut buffer)).await, Ok(Ok(0)) | Ok(Err(_)))
}

#[tokio::test]
async fn relays_bytes_between_phone_and_host() {
    let relay = start().await;
    let mut control = register(relay, "my-mac").await;

    let mut phone = TcpStream::connect(relay).await.unwrap();
    let mut first = preamble(Command::Connect, "my-mac").into_bytes();
    first.extend_from_slice(b"client hello");
    phone.write_all(&first).await.unwrap();

    let open = line(&mut control).await;
    let session = open.strip_prefix("OPEN ").unwrap().trim_end();
    let mut data = TcpStream::connect(relay).await.unwrap();
    data.write_all(preamble(Command::Join, session).as_bytes()).await.unwrap();

    let mut received = [0u8; 12];
    timeout(Duration::from_secs(5), data.read_exact(&mut received)).await.unwrap().unwrap();
    assert_eq!(&received, b"client hello");

    data.write_all(b"server hello").await.unwrap();
    let mut reply = [0u8; 12];
    timeout(Duration::from_secs(5), phone.read_exact(&mut reply)).await.unwrap().unwrap();
    assert_eq!(&reply, b"server hello");

    drop(data);
    assert!(closes(phone).await);
}

#[tokio::test]
async fn opens_one_session_per_phone_connection() {
    let relay = start().await;
    let mut control = register(relay, "my-mac").await;
    let mut phones = Vec::new();
    for _ in 0..3 {
        let mut phone = TcpStream::connect(relay).await.unwrap();
        phone.write_all(preamble(Command::Connect, "my-mac").as_bytes()).await.unwrap();
        phones.push(phone);
    }
    let mut sessions = Vec::new();
    for _ in 0..3 {
        sessions.push(line(&mut control).await);
    }
    sessions.sort();
    sessions.dedup();
    assert_eq!(sessions.len(), 3);
}

#[tokio::test]
async fn rejects_wrong_password() {
    let relay = start().await;
    let mut host = TcpStream::connect(relay).await.unwrap();
    let nonce = hex::encode(rand::random::<[u8; 16]>());
    host.write_all(preamble_with("not-the-password!!", Command::Hello, "my-mac", now(), &nonce).as_bytes()).await.unwrap();
    assert!(closes(host).await);
}

#[tokio::test]
async fn rejects_stale_and_replayed_preambles() {
    let relay = start().await;
    let nonce = hex::encode(rand::random::<[u8; 16]>());

    let mut stale = TcpStream::connect(relay).await.unwrap();
    stale.write_all(preamble_with(PASSWORD, Command::Hello, "my-mac", now() - 600, &nonce).as_bytes()).await.unwrap();
    assert!(closes(stale).await);

    let hello = preamble_with(PASSWORD, Command::Hello, "my-mac", now(), &nonce);
    let mut first = BufReader::new(TcpStream::connect(relay).await.unwrap());
    first.get_mut().write_all(hello.as_bytes()).await.unwrap();
    assert_eq!(line(&mut first).await, "OK\n");

    let mut replay = TcpStream::connect(relay).await.unwrap();
    replay.write_all(hello.as_bytes()).await.unwrap();
    assert!(closes(replay).await);
}

#[tokio::test]
async fn closes_phone_when_host_is_offline() {
    let relay = start().await;
    let mut phone = TcpStream::connect(relay).await.unwrap();
    phone.write_all(preamble(Command::Connect, "absent-mac").as_bytes()).await.unwrap();
    assert!(closes(phone).await);
}

#[tokio::test]
async fn newer_registration_replaces_older_one() {
    let relay = start().await;
    let old = register(relay, "my-mac").await;
    let mut new = register(relay, "my-mac").await;
    assert!(closes(old.into_inner()).await);

    let mut phone = TcpStream::connect(relay).await.unwrap();
    phone.write_all(preamble(Command::Connect, "my-mac").as_bytes()).await.unwrap();
    assert!(line(&mut new).await.starts_with("OPEN "));
}

#[tokio::test]
async fn blocks_an_address_after_repeated_failures() {
    let relay = start().await;
    for _ in 0..20 {
        let mut guess = TcpStream::connect(relay).await.unwrap();
        let nonce = hex::encode(rand::random::<[u8; 16]>());
        guess.write_all(preamble_with("not-the-password!!", Command::Hello, "my-mac", now(), &nonce).as_bytes()).await.unwrap();
        assert!(closes(guess).await);
    }
    let mut host = TcpStream::connect(relay).await.unwrap();
    host.write_all(preamble(Command::Hello, "my-mac").as_bytes()).await.unwrap();
    assert!(closes(host).await);
}
