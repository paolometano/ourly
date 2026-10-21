# Encrypted chat protocol (v1)

Source of truth: `lib/services/chat_encryption_service.dart`.

## Primitives
- Key agreement: **X25519** between the two partners' key pairs.
- Key derivation: **HKDF-SHA256**, 32-byte output.
  - Salt: UTF-8 `our-app-chat/v1/hkdf-salt`.
  - Info: JSON `{"protocol":"our-app-chat/v1","couple_id":C,"members":[A,B],"key_version":1}`
    with the two member IDs sorted lexicographically.
- Encryption: **ChaCha20-Poly1305** (AEAD), fresh random 12-byte nonce per message.
- Associated data (authenticated, not secret):
  `{"protocol":"our-app-chat/v1","couple_id":C,"sender_id":S,"key_version":1,"algorithm":"ChaCha20-Poly1305","message_type":"text"}`.

## Stored message (table `messages`)
| Column | Content |
|---|---|
| `ciphertext` | base64(ciphertext ‖ 16-byte tag) |
| `nonce` | base64(12-byte nonce) |
| `key_version` | `1` |
| `algorithm` | `ChaCha20-Poly1305` |
| `message_type` | `text` |

The server never receives plaintext or private keys.

## Keys
- Each phone generates an X25519 identity once and stores the **private key only in
  secure storage** (Android Keystore-backed). Only the public key is uploaded to `user_keys`.
- The partner's public key is trusted on first use and pinned per account/couple/peer.
  If it later changes, chat is blocked rather than silently accepted.
- Compare the **safety code** (lock icon in the chat) on both phones in person or by a trusted
  channel when first connecting; this defeats a malicious server swapping keys.

## Limits (by design)
Text only; newest 100 messages loaded; one device per account; **no key recovery** (clearing
app data or reinstalling loses history); no forward secrecy. Reactions and read receipts are not
encrypted. Notes, plans and photos are protected by access rules and private storage, not E2E.
