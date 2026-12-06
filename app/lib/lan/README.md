# LAN

Direct transfer between this person's own devices (PLAN §5.4–5.5).

- UDP multicast `224.0.0.179:18764` and broadcast, one socket per non-tunnel
  interface. A signed hello is ignored unless the device is already paired
  and the key matches.
- HTTP on the same port, no TLS. Session is `MBX1-lan` over a 32-byte nonce.
  Ciphertext is the same item format as the relay.
- Auto routing sends over LAN only when every other paired device is visible,
  so an offline device still gets the relay copy and nothing arrives twice.
  `lan.mode` in the local kv is `auto` (default), `lan`, or `relay`.
- mDNS (`_selfbox._tcp`) is specified and not wired yet. Manual IPv4 addresses
  cover a network that drops multicast.
