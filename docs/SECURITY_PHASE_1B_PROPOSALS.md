# Ourly Phase 1B security proposals

These are design proposals only. Phase 1B does not deploy Cloudinary changes,
delete existing assets, or introduce end-to-end encryption.

## Cloudinary signed-upload migration

### Current risks

The Flutter client currently contains the Cloudinary cloud name and unsigned
upload preset. Those identifiers are not account secrets, but an unrestricted
unsigned preset can be reused outside Ourly. Returned delivery URLs are public,
and the app stores no `public_id`, so it cannot reliably delete replaced,
failed, or deleted media.

### Proposed design

1. Add a small authenticated upload-signing endpoint to the existing trusted
   backend. It must verify a fresh Firebase ID token and read Firestore to
   confirm that the caller is a current member of the requested couple.
2. The endpoint issues a short-lived Cloudinary signature for a server-chosen
   folder and public ID. Allow only the required resource type, file size,
   format, and transformation parameters. Never return the API secret.
3. Upload directly from the device with the signed parameters. Store the
   returned `secure_url`, `public_id`, resource type, bytes, owner UID, and
   couple ID in the Firestore content document.
4. Add an idempotent trusted deletion endpoint or deletion queue. It verifies
   current authorization, deletes by `public_id`, and records retryable
   failures. Firestore clients never receive deletion credentials.
5. Reconcile Firestore references with Cloudinary periodically so uploads that
   succeeded before a Firestore failure can be removed after a retention
   window.
6. Keep existing URL-only records readable. Do not disable the unsigned preset
   until signed uploads are released and older supported clients have been
   migrated. Existing assets must not be renamed or invalidated.
7. If link-level privacy is required, separately evaluate authenticated
   Cloudinary delivery or expiring signed delivery URLs. Signed upload alone
   does not make a `secure_url` private.

### Rollout gates

- Confirm Cloudinary plan support and avoid paid-only features.
- Add backend authorization, replay, size, format, and abuse tests.
- Release a client that can read both legacy URL-only and new asset metadata.
- Monitor signed uploads before preventing new unsigned uploads.
- Rotate or disable the unsigned preset only after the compatibility window.

## End-to-end encryption architecture proposal

### Security boundary

Firebase, notification services, Cloudinary, and application servers must not
receive message or attachment plaintext. Transport encryption and Firestore
rules remain required but are not substitutes for E2EE. Metadata such as
account IDs, couple membership, timestamps, ciphertext sizes, and delivery
events will remain visible unless separately minimized.

### Device and conversation keys

- Generate a distinct hardware-backed identity key on each enrolled device.
- Publish signed device public-key records with device ID, account UID, key
  version, creation time, and revocation state.
- Require an already trusted device or an explicit recovery ceremony to approve
  a new device. Do not silently trust a key merely because it appears in
  Firestore.
- Establish per-device-pair sessions using a reviewed protocol and library.
  Prefer a mature Double Ratchet implementation if multi-device operation and
  forward secrecy are required; do not invent a custom protocol.
- Display a safety number/QR code for partner verification and block or clearly
  warn on unexpected identity-key changes.

### Recovery and device changes

Choose one documented recovery policy before implementation:

1. No recovery: strongest server separation, but reinstalling or losing all
   devices permanently loses old messages.
2. User recovery secret: encrypt account key material with a high-entropy
   recovery key that the service never receives.
3. Partner-assisted recovery: a trusted partner device re-wraps conversation
   keys for the approved replacement device.

Recovery blobs must use a memory-hard password KDF where a human passphrase is
allowed, authenticated encryption, explicit versioning, and rollback
protection. Device revocation must prevent access to future keys but cannot
erase plaintext already obtained by a lost device.

### Message and attachment envelopes

- Store a versioned envelope containing algorithm identifiers, sender device,
  recipient device/key IDs, nonce, ciphertext, authenticated metadata, and
  protocol version.
- Encrypt reply previews and message bodies. Reactions and receipts need an
  explicit privacy decision rather than accidental plaintext retention.
- Encrypt attachments locally with a fresh random content key before upload.
  Cloudinary receives ciphertext. Wrap the content key to each authorized
  recipient device and authenticate the asset metadata.
- Push notifications contain only opaque routing identifiers by default.
  Decrypted previews, if offered, are generated on the recipient device.

### Legacy migration

1. Add versioned readers before encrypted writers. Existing plaintext records
   remain readable during the compatibility period.
2. Require both partners to have at least one compatible, approved device
   before enabling encrypted writes for their couple.
3. Mark the exact cutover message and prevent protocol downgrade after cutover.
4. Migrate historical plaintext only after explicit approval. A trusted client
   may read, encrypt, verify, and replace batches, with resumable checkpoints
   and an audit count. Never claim historical migration succeeded until the
   plaintext copies and notification bodies are addressed.
5. Preserve an export path and define what happens when a partner has no
   recoverable keys.

### Required review before implementation

- Threat model and metadata policy.
- Cryptographic protocol/library selection and independent review.
- Multi-device, recovery, revocation, and account-deletion behavior.
- Key-directory Firestore rules and anti-rollback controls.
- Backward-compatibility and emergency rollback behavior.
- Tests using published vectors, device-change scenarios, corrupted envelopes,
  replay attempts, and partial migrations.
