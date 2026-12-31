# Live text sync

`LiveLink` pairs **two online clients**. It does not read or write a clipboard. Only text explicitly passed to `send` while paired is eligible. There is no automatic upload of existing clips, local or relay history, store-and-forward delivery, automatic reconnect, or delivery receipt. Leaving ends the room for both peers.

The app defaults to explicit **Send to device**. After pairing, **Sync manual pastes** can be enabled independently on either side. It submits new workspace text-paste actions, including the workspace paste shortcut, while enabled. Text matching common sensitive patterns is skipped for that mode, not guaranteed to be detected. Do not use this mode for sensitive information. A banner provides a stop control and consent expires with the connection. Neither mode syncs background monitoring, images, incoming clips, editor changes or Android sharing automatically. Only the text is transmitted, not title, tags or folder.

## Run a private relay

From the repository root with Dart 3.14 on PATH:

```sh
dart server/relay.dart
```

The server is silent. It uses only `dart:io` and other SDK libraries. Default endpoint: `ws://127.0.0.1:8787/live` (also accepts `/`). Optional arguments are **port then bind address**, for example `dart server/relay.dart 9000 127.0.0.1`. Stop with Ctrl+C. Restarting cannot restore any rooms. Loopback refers to the device running the client, not another device on the LAN.

For two devices, keep the Dart process on loopback behind a TLS reverse proxy. For example, with Caddy on the same machine, replace the example domain with a name you control and configure DNS and trusted TLS:

```caddyfile
sync.example.org {
    reverse_proxy /live 127.0.0.1:8787
}
```

Use `wss://sync.example.org/live` on both devices. Forward WebSocket upgrades to **one process**, without redirects, caching, request dumps or access logging. Account for idle timeouts (relay pings every 30 seconds). The client rejects plain `ws://` except for `localhost`, `127.0.0.1` and `[::1]`. Do not put credentials, queries, fragments or invite material in the URL.

**Keep the relay private.** This is not an authenticated hosting service. Restrict access at the network boundary, e.g. to your VPN. Any reachable client can consume slots. The Dart WebSocket implementation assembles an incoming message before application length checks; the relay limits below are not hard pre-allocation limits. For untrusted traffic, also enforce connection/rate, aggregate WebSocket message (including fragmented messages), and process resource limits upstream. TLS termination alone does not provide those controls.

## Client API

1. Generate a fresh `LiveLink.newKey()` for each pairing. Transfer it through a trusted private channel, e.g. an in-person QR exchange. Never derive invites from passwords or expose them to the relay. The key is 32 secure random bytes encoded as 43 unpadded base64url characters.
2. On each device create `LiveLink()`, set `onText` to a `void Function(String)` and subscribe to `ChangeNotifier` changes. Call `await link.connect(endpoint, key)` on both. `active` includes connecting, waiting and verifying. `connect` submits the join or reports failure via `status`; it does **not** await the other device. `status` is a human-readable label, not a protocol state to parse.
3. Wait for `paired`. `await link.send(text)` returns `true` if handed to the live socket, not proof of receipt. `false` includes unpaired, empty, oversized, overloaded, interrupted or failed sends. No offline retry. `onText` receives authenticated text only, never confirmations. Do not automatically feed received text back to `send`.
4. Call `disconnect()` to stop immediately and `dispose()` when done. A new `connect` replaces the previous session; stale asynchronous completions cannot deliver to the new one. A third join cannot displace the pair.

## Protocol and privacy limits

- Binary WebSocket messages. Join is byte `1` + 32-byte room ID + fresh random 32-byte local challenge. ID = HMAC-SHA-256 keyed by the invite over ASCII `ClipVault/live/1/room`. The relay passes each side byte `2` + the opposite challenge, or sends byte `3` for an occupied room. Equal challenges are rejected.
- For each direction derive a separate 32-byte key using HKDF-SHA-256, invite as input key material, sender challenge followed by receiver challenge as salt, ASCII `ClipVault/live/1/aes256gcm` as info. The client uses the `cryptography` library for HMAC, HKDF and AES-256-GCM.
- A record is byte `4` + ciphertext + 16-byte authentication tag. Ordered WebSockets let both ends track the nonce implicitly: 8 zero bytes + a big-endian 32-bit sequence number per direction, never wrapping. Record zero encrypts ASCII `ClipVault/live/1/confirm`. A client must verify this proof before reporting `paired` or accepting clips. Subsequent records encrypt UTF-8 text. Duplicate, missing (when followed by a later record), reordered or altered records fail authentication and close the session. Fresh challenges separate sessions even if an invite is reused.
- The relay keeps only transient connections, routing state, challenges while waiting, counters and timers. It neither logs nor stores messages; ordinary transport and in-flight crypto buffers still exist. These components do not persist keys or clips. This is not a guarantee of memory erasure, protection from OS swap/crash reports, or control over recipients, callers, proxies or infrastructure logs.
- Key possession authenticates a peer, **not their identity**. Anyone with the invite can pair. There is no forward secrecy: later invite compromise can expose recorded traffic with its handshake. Reusing a key also repeats the room ID. The relay can see addresses, room membership, challenges, sizes and timing and can delay, drop or disconnect traffic. Live-only means no application backlog, not guaranteed freshness against a delaying relay.

## Bounds

- Nonempty text up to 65,536 UTF-8 bytes per clip. Maximum encrypted record: 65,553 bytes. Client allows eight in-flight operations per direction; inbound overflow ends the session. Outbound overflow returns `false`.
- Client socket setup and peer verification each time out after 12 seconds. Relay: 64 sockets including pending upgrades, 10 seconds to join, 5 minutes waiting for a second device, 1 hour maximum after matching. Each side may forward 16 records per one-second window and 4 MiB of framed records total, including confirmation. Exceeding relay traffic limits closes the pair. No WebSocket compression.

## Verify locally

With app dependencies already resolved, from the repository root:

```sh
cd apps/clipvault
flutter test test/live_test.dart --no-pub
```

The tests bind ephemeral loopback ports and use generated data in memory. They exercise the actual Dart relay, duplex Unicode text, bounds, room teardown and reuse, plus controlled WebSocket exchanges for mismatched keys and repeated records within and across sessions. No clipboard, persistent test fixture or remote relay is required.
