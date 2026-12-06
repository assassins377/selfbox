/// MBX v1 protocol constants. Mirror of `docs/protocol.md` §1 and of the Go
/// relay (`server/internal/config`). Change only together with the spec.
library;

/// Protocol major version.
const int kProtoVersion = 1;

/// LAN HTTP + UDP discovery port (not 53317, to avoid clashing with LocalSend).
const int kLanPort = 18764;

/// IPv4 multicast group for discovery (must be inside 224.0.0.0/24).
const String kMulticastGroup = '224.0.0.179';

/// mDNS service type.
const String kMdnsType = '_selfbox._tcp';

/// Default ciphertext chunk size (1 MiB); allowed 256 KiB..4 MiB on clients.
const int kDefaultChunkSize = 1 << 20;
const int kMinChunkSize = 256 << 10;
const int kMaxClientChunkSize = 4 << 20;

/// Relay hard limit for a single chunk body.
const int kRelayMaxChunkBytes = 8 << 20;

/// Max inline (unchunked) text ciphertext stored in the manifest.
const int kMaxInlineBytes = 4 << 10;

/// Max encrypted meta envelope (version + nonce + padded JSON + tag).
/// Mirror of the relay `MaxMetaBytes` (64 KiB). Longer text is a file.
const int kMaxMetaBytes = 64 << 10;

/// Default relay path prefix (production should use a secret slug).
const String kDefaultRelayPrefix = '/mbx/v1';

/// Pairing link scheme: `lsbox://join?...`.
const String kPairingScheme = 'lsbox';

/// Signature domain-separation prefixes.
const String kSigAuth = 'MBX1-auth';
const String kSigHello = 'MBX1-hello';
const String kSigLan = 'MBX1-lan';

/// Default TTL of an item on the relay (seconds).
const int kDefaultRelayTtlS = 7 * 24 * 3600;
