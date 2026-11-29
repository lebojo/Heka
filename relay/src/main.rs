use std::net::SocketAddr;
use std::process::ExitCode;

use heka_relay::Relay;
use tokio::net::TcpListener;

const DEFAULT_LISTEN: &str = "0.0.0.0:7443";
const MIN_PASSWORD: usize = 16;

const HELP: &str = "\
heka-relay: lets the Heka iPhone app reach its Mac from anywhere.

Usage:
  heka-relay [--listen ADDRESS] [--password-file PATH]
  heka-relay generate-password

Options:
  --listen ADDRESS       Address and port to listen on (default 0.0.0.0:7443, env HEKA_RELAY_LISTEN)
  --password-file PATH   File holding the relay password (env HEKA_RELAY_PASSWORD_FILE)
  --max-connections N    Maximum simultaneous connections (default 1024)
  -h, --help             Show this help
  -V, --version          Show the version

The password can also be given with the HEKA_RELAY_PASSWORD environment variable.
It must be at least 16 characters. Traffic between the iPhone and the Mac stays
end-to-end encrypted with the Heka pairing code: the relay only forwards it.";

struct Options {
    listen: String,
    password: String,
    max_connections: usize,
}

fn parse() -> Result<Option<Options>, String> {
    let mut listen = std::env::var("HEKA_RELAY_LISTEN").unwrap_or_else(|_| DEFAULT_LISTEN.to_owned());
    let mut password_file = std::env::var("HEKA_RELAY_PASSWORD_FILE").ok();
    let mut max_connections = 1024;
    let mut arguments = std::env::args().skip(1);
    while let Some(argument) = arguments.next() {
        let mut value = |name: &str| arguments.next().ok_or(format!("{name} needs a value"));
        match argument.as_str() {
            "-h" | "--help" => {
                println!("{HELP}");
                return Ok(None);
            }
            "-V" | "--version" => {
                println!("heka-relay {}", env!("CARGO_PKG_VERSION"));
                return Ok(None);
            }
            "generate-password" => {
                println!("{}", hex::encode(rand::random::<[u8; 24]>()));
                return Ok(None);
            }
            "--listen" => listen = value("--listen")?,
            "--password-file" => password_file = Some(value("--password-file")?),
            "--max-connections" => {
                max_connections = value("--max-connections")?.parse().map_err(|_| "invalid --max-connections")?
            }
            other => return Err(format!("unknown argument {other}, see --help")),
        }
    }
    let password = match password_file {
        Some(path) => std::fs::read_to_string(&path).map_err(|error| format!("can't read {path}: {error}"))?,
        None => std::env::var("HEKA_RELAY_PASSWORD")
            .map_err(|_| "no password: set HEKA_RELAY_PASSWORD or --password-file, see --help".to_owned())?,
    };
    let password = password.trim().to_owned();
    if password.chars().count() < MIN_PASSWORD {
        return Err(format!("the password must be at least {MIN_PASSWORD} characters"));
    }
    Ok(Some(Options { listen, password, max_connections }))
}

#[tokio::main]
async fn main() -> ExitCode {
    let options = match parse() {
        Ok(Some(options)) => options,
        Ok(None) => return ExitCode::SUCCESS,
        Err(message) => {
            eprintln!("heka-relay: {message}");
            return ExitCode::FAILURE;
        }
    };
    let listener = match options.listen.parse::<SocketAddr>() {
        Ok(address) => TcpListener::bind(address).await,
        Err(_) => TcpListener::bind(&options.listen).await,
    };
    let listener = match listener {
        Ok(listener) => listener,
        Err(error) => {
            eprintln!("heka-relay: can't listen on {}: {error}", options.listen);
            return ExitCode::FAILURE;
        }
    };
    eprintln!("heka-relay {} listening on {}", env!("CARGO_PKG_VERSION"), options.listen);
    let relay = Relay::new(options.password.into_bytes(), options.max_connections);
    tokio::select! {
        _ = relay.serve(listener) => {}
        _ = shutdown() => eprintln!("heka-relay: stopping"),
    }
    ExitCode::SUCCESS
}

async fn shutdown() {
    #[cfg(unix)]
    {
        let mut terminate = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate()).expect("SIGTERM handler");
        tokio::select! {
            _ = tokio::signal::ctrl_c() => {}
            _ = terminate.recv() => {}
        }
    }
    #[cfg(not(unix))]
    let _ = tokio::signal::ctrl_c().await;
}
