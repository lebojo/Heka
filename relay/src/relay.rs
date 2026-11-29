use std::collections::HashMap;
use std::io;
use std::net::{IpAddr, SocketAddr};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant};

use tokio::io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader};
use tokio::net::{TcpListener, TcpStream};
use tokio::sync::{mpsc, oneshot, Semaphore};
use tokio::time::{interval, timeout, MissedTickBehavior};

use crate::auth::{unix_now, Command, NonceCache, Preamble};

const MAX_LINE: u64 = 512;
const PREAMBLE_TIMEOUT: Duration = Duration::from_secs(10);
const JOIN_TIMEOUT: Duration = Duration::from_secs(10);
const WRITE_TIMEOUT: Duration = Duration::from_secs(10);
const PING_INTERVAL: Duration = Duration::from_secs(20);
const MAX_SILENCE: Duration = Duration::from_secs(65);
const MAX_PENDING: usize = 256;
const KEEPALIVE_IDLE: Duration = Duration::from_secs(15);
const KEEPALIVE_INTERVAL: Duration = Duration::from_secs(5);
const KEEPALIVE_RETRIES: u32 = 3;
const MAX_FAILURES: u32 = 20;
const FAILURE_WINDOW: Duration = Duration::from_secs(600);

type Peer = BufReader<TcpStream>;

struct Host {
    generation: u64,
    open: mpsc::Sender<String>,
}

struct Failures {
    count: u32,
    since: Instant,
    blocked_until: Option<Instant>,
}

struct State {
    password: Vec<u8>,
    hosts: Mutex<HashMap<String, Host>>,
    pending: Mutex<HashMap<String, oneshot::Sender<Peer>>>,
    nonces: Mutex<NonceCache>,
    failures: Mutex<HashMap<IpAddr, Failures>>,
    generation: AtomicU64,
}

fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
}

impl State {
    fn is_blocked(&self, ip: IpAddr) -> bool {
        let now = Instant::now();
        lock(&self.failures)
            .get(&ip)
            .and_then(|failures| failures.blocked_until)
            .is_some_and(|until| now < until)
    }

    fn record_failure(&self, ip: IpAddr) {
        let now = Instant::now();
        let fresh = Failures { count: 0, since: now, blocked_until: None };
        let mut failures = lock(&self.failures);
        if failures.len() > 10_000 {
            failures.retain(|_, entry| {
                now.duration_since(entry.since) < FAILURE_WINDOW || entry.blocked_until.is_some_and(|until| now < until)
            });
        }
        let entry = failures.entry(ip).or_insert(fresh);
        let blocked = entry.blocked_until.is_some_and(|until| now < until);
        if !blocked && now.duration_since(entry.since) >= FAILURE_WINDOW {
            *entry = Failures { count: 0, since: now, blocked_until: None };
        }
        entry.count += 1;
        if entry.count == MAX_FAILURES {
            entry.blocked_until = Some(now + FAILURE_WINDOW);
            eprintln!("blocking {ip} for {} minutes after {MAX_FAILURES} failed attempts", FAILURE_WINDOW.as_secs() / 60);
        }
    }

    fn authorize(&self, preamble: &Preamble) -> bool {
        preamble.is_fresh(unix_now())
            && preamble.is_signed_with(&self.password)
            && lock(&self.nonces).insert(&preamble.nonce, Instant::now())
    }
}

pub struct Relay {
    state: Arc<State>,
    connections: Arc<Semaphore>,
}

impl Relay {
    pub fn new(password: impl Into<Vec<u8>>, max_connections: usize) -> Self {
        Relay {
            state: Arc::new(State {
                password: password.into(),
                hosts: Mutex::default(),
                pending: Mutex::default(),
                nonces: Mutex::default(),
                failures: Mutex::default(),
                generation: AtomicU64::new(0),
            }),
            connections: Arc::new(Semaphore::new(max_connections)),
        }
    }

    pub async fn serve(self, listener: TcpListener) {
        loop {
            let (stream, address) = match listener.accept().await {
                Ok(accepted) => accepted,
                Err(error) => {
                    eprintln!("accept failed: {error}");
                    tokio::time::sleep(Duration::from_millis(100)).await;
                    continue;
                }
            };
            let Ok(permit) = self.connections.clone().try_acquire_owned() else { continue };
            let state = self.state.clone();
            tokio::spawn(async move {
                let _permit = permit;
                if let Err(error) = handle(state, stream, address).await {
                    if error.kind() != io::ErrorKind::ConnectionReset {
                        eprintln!("{address}: {error}");
                    }
                }
            });
        }
    }
}

async fn read_line(reader: &mut Peer) -> io::Result<Option<String>> {
    let mut line = Vec::new();
    (&mut *reader).take(MAX_LINE).read_until(b'\n', &mut line).await?;
    if !line.ends_with(b"\n") {
        return Ok(None);
    }
    Ok(String::from_utf8(line).ok())
}

async fn handle(state: Arc<State>, stream: TcpStream, address: SocketAddr) -> io::Result<()> {
    let ip = address.ip();
    if state.is_blocked(ip) {
        return Ok(());
    }
    stream.set_nodelay(true)?;
    let keepalive = socket2::TcpKeepalive::new()
        .with_time(KEEPALIVE_IDLE)
        .with_interval(KEEPALIVE_INTERVAL)
        .with_retries(KEEPALIVE_RETRIES);
    socket2::SockRef::from(&stream).set_tcp_keepalive(&keepalive)?;
    let mut peer = BufReader::new(stream);
    let line = timeout(PREAMBLE_TIMEOUT, read_line(&mut peer)).await.ok().and_then(Result::ok).flatten();
    let Some(preamble) = line.as_deref().and_then(Preamble::parse).filter(|preamble| state.authorize(preamble)) else {
        state.record_failure(ip);
        return Ok(());
    };
    match preamble.command {
        Command::Hello => serve_host(state, peer, preamble.id).await,
        Command::Connect => serve_phone(state, peer, &preamble.id).await,
        Command::Join => {
            if let Some(waiting) = lock(&state.pending).remove(&preamble.id) {
                let _ = waiting.send(peer);
            }
            Ok(())
        }
    }
}

async fn write(stream: &mut (impl AsyncWriteExt + Unpin), bytes: &[u8]) -> io::Result<()> {
    timeout(WRITE_TIMEOUT, stream.write_all(bytes))
        .await
        .unwrap_or_else(|_| Err(io::ErrorKind::TimedOut.into()))
}

async fn serve_host(state: Arc<State>, peer: Peer, id: String) -> io::Result<()> {
    let (open, mut requests) = mpsc::channel(64);
    let generation = state.generation.fetch_add(1, Ordering::Relaxed);
    lock(&state.hosts).insert(id.clone(), Host { generation, open });
    eprintln!("host {id} online");
    let result = relay_requests(peer, &mut requests).await;
    let mut hosts = lock(&state.hosts);
    if hosts.get(&id).is_some_and(|host| host.generation == generation) {
        hosts.remove(&id);
        eprintln!("host {id} offline");
    }
    result
}

async fn relay_requests(peer: Peer, requests: &mut mpsc::Receiver<String>) -> io::Result<()> {
    let (mut reader, mut writer) = peer.into_inner().into_split();
    write(&mut writer, b"OK\n").await?;
    let mut ping = interval(PING_INTERVAL);
    ping.set_missed_tick_behavior(MissedTickBehavior::Delay);
    ping.tick().await;
    let mut heard = Instant::now();
    let mut incoming = [0u8; 256];
    loop {
        tokio::select! {
            request = requests.recv() => match request {
                Some(line) => write(&mut writer, line.as_bytes()).await?,
                None => return Ok(()),
            },
            _ = ping.tick() => {
                if heard.elapsed() > MAX_SILENCE {
                    return Ok(());
                }
                write(&mut writer, b"PING\n").await?;
            }
            read = reader.read(&mut incoming) => {
                if read? == 0 {
                    return Ok(());
                }
                heard = Instant::now();
            }
        }
    }
}

async fn serve_phone(state: Arc<State>, mut phone: Peer, id: &str) -> io::Result<()> {
    let Some(open) = lock(&state.hosts).get(id).map(|host| host.open.clone()) else { return Ok(()) };
    let session = hex::encode(rand::random::<[u8; 16]>());
    let (joined, waiting) = oneshot::channel();
    {
        let mut pending = lock(&state.pending);
        if pending.len() >= MAX_PENDING {
            return Ok(());
        }
        pending.insert(session.clone(), joined);
    }
    let host = match open.try_send(format!("OPEN {session}\n")) {
        Ok(()) => timeout(JOIN_TIMEOUT, waiting).await.ok().and_then(Result::ok),
        Err(_) => None,
    };
    lock(&state.pending).remove(&session);
    let Some(mut host) = host else { return Ok(()) };
    tokio::io::copy_bidirectional(&mut phone, &mut host).await?;
    Ok(())
}
