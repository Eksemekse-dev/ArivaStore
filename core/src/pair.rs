//! Parowanie z samym iPhonem (iOS 27+): udajemy komputer („pairable host”), telefon sam się
//! łączy z Ustawień → Tryb programisty, a my zapisujemy plik RPPairing.
//! Ogłoszenie Bonjour i przekazywanie połączeń na 127.0.0.1 robi Swift.

use std::{collections::BTreeMap, path::PathBuf, sync::Mutex, time::Duration};

use idevice::remote_pairing::{PairableHost, PairableHostInfo, RpPairingFile, RpPairingSocket};
use serde::Deserialize;
use serde_json::{Value, json};
use tokio::{net::TcpListener, sync::oneshot};

#[derive(Deserialize)]
pub struct PairRequest {
    out_path: PathBuf,
    name: String,
}

static CANCEL: Mutex<Option<oneshot::Sender<()>>> = Mutex::new(None);

pub fn cancel() {
    if let Ok(mut slot) = CANCEL.lock()
        && let Some(sender) = slot.take()
    {
        let _ = sender.send(());
    }
}

/// `event` dostaje `{"type":"ready",...}` (co ogłosić), a potem `{"type":"pin","pin":"123456"}`.
pub async fn pair(req: PairRequest, event: impl Fn(Value)) -> Result<Value, String> {
    let (sender, cancelled) = oneshot::channel();
    if let Ok(mut slot) = CANCEL.lock() {
        *slot = Some(sender);
    }
    tokio::select! {
        result = serve(req, event) => result,
        _ = cancelled => Err("Pairing cancelled".into()),
        _ = tokio::time::sleep(Duration::from_secs(300)) => Err("Pairing timed out".into()),
    }
}

async fn serve(req: PairRequest, event: impl Fn(Value)) -> Result<Value, String> {
    let listener = TcpListener::bind("127.0.0.1:0")
        .await
        .map_err(|e| format!("Cannot open the pairing port: {e}"))?;
    let port = listener.local_addr().map_err(|e| e.to_string())?.port();

    let mut file = RpPairingFile::generate(&req.name);
    let mut info = PairableHostInfo::generate(req.name.clone(), "Mac17,7");
    info.identifier = file.identifier().to_string();
    let txt: BTreeMap<String, String> = info
        .mdns_txt_records(file.identifier())
        .into_iter()
        .collect();
    event(json!({ "type": "ready", "service": file.identifier(), "port": port, "txt": txt }));

    loop {
        let (stream, _) = listener.accept().await.map_err(|e| e.to_string())?;
        let mut pin_shown = false;
        let result = PairableHost::new(RpPairingSocket::new_device(stream), info.clone())
            .accept(&mut file, |pin| {
                pin_shown = true;
                event(json!({ "type": "pin", "pin": pin }));
                async {}
            })
            .await;
        match result {
            Ok(_) => break,
            // Połączenie, które nie doszło do kodu (np. sprawdzenie portu), nie kończy parowania.
            Err(_) if !pin_shown => continue,
            Err(e) => return Err(format!("Pairing failed (wrong code?): {e:?}")),
        }
    }

    std::fs::write(&req.out_path, file.to_bytes())
        .map_err(|e| format!("Cannot save the pairing file: {e}"))?;
    Ok(json!({}))
}
