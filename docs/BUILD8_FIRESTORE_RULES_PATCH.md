# Build 8 Firestore Rules Patch

This is a review artifact only. It has not been deployed.

The repository baseline is commit `8e6d92f` (`Backup stable Ourly before V2 upgrades`). The patch is additive to the existing authenticated-member protections. It must be merged with any already-approved V2 Rules additions before production deployment; it must not replace the full Rules file blindly.

## Client document shapes

The unread client writes `users/{uid}/contentReads/current` with one or more of:

```text
{ chat: Timestamp }
{ plans: Timestamp }
{ notes: Timestamp }
{ memories: Timestamp }
```

The typing client writes `couples/{coupleId}/typing/{uid}`:

```text
{
  uid: authenticated UID,
  isTyping: boolean,
  updatedAt: server timestamp,
}
```

No draft text is written.

## Minimal Rules additions

Add these validators inside the database match:

```rules
function validContentRead(data) {
  return data.keys().hasOnly(['chat', 'plans', 'notes', 'memories']) &&
    (!('chat' in data) || (data.chat is timestamp && data.chat <= request.time)) &&
    (!('plans' in data) || (data.plans is timestamp && data.plans <= request.time)) &&
    (!('notes' in data) || (data.notes is timestamp && data.notes <= request.time)) &&
    (!('memories' in data) || (data.memories is timestamp && data.memories <= request.time));
}

function validContentReadUpdate() {
  return validContentRead(request.resource.data) &&
    (!('chat' in resource.data) || request.resource.data.chat >= resource.data.chat) &&
    (!('plans' in resource.data) || request.resource.data.plans >= resource.data.plans) &&
    (!('notes' in resource.data) || request.resource.data.notes >= resource.data.notes) &&
    (!('memories' in resource.data) || request.resource.data.memories >= resource.data.memories);
}

function validTyping(data, uid) {
  return data.keys().hasAll(['uid', 'isTyping', 'updatedAt']) &&
    data.keys().hasOnly(['uid', 'isTyping', 'updatedAt']) &&
    data.uid == uid && data.isTyping is bool &&
    data.updatedAt is timestamp && data.updatedAt == request.time;
}
```

Inside `match /users/{uid}` add:

```rules
match /contentReads/{readId} {
  allow read: if signedIn() && request.auth.uid == uid && readId == 'current';
  allow create: if signedIn() && request.auth.uid == uid &&
    readId == 'current' && validContentRead(request.resource.data);
  allow update: if signedIn() && request.auth.uid == uid &&
    readId == 'current' && validContentReadUpdate();
  allow delete: if false;
}
```

Inside `match /couples/{cid}` add:

```rules
match /typing/{uid} {
  allow read: if member(cid);
  allow create: if member(cid) && request.auth.uid == uid &&
    validTyping(request.resource.data, uid);
  allow update: if member(cid) && request.auth.uid == uid &&
    validTyping(request.resource.data, uid);
  allow delete: if member(cid) && request.auth.uid == uid;
}
```

For the current Build 8 media writer, the existing message validator must also accept the optional `mediaKind` and `mediaPublicId` fields. `mediaKind` must be restricted to image messages:

```rules
data.keys().hasOnly([
  'text', 'senderId', 'createdAt', 'type', 'mediaUrl',
  'mediaPublicId', 'mediaKind', 'reply'
]) &&
(!('mediaPublicId' in data) ||
  (data.get('type', 'text') in ['image', 'video', 'audio'] &&
    data.mediaPublicId is string && data.mediaPublicId.size() <= 512 &&
    data.mediaPublicId.matches('ourly/chat/[A-Za-z0-9_/-]+'))) &&
(!('mediaKind' in data) ||
  (data.get('type', 'text') == 'image' &&
    data.mediaKind in ['gif', 'sticker']))
```

## Required emulator checks

Run the emulator on port 8085 with this Rules file loaded, then run:

```powershell
$env:FIRESTORE_EMULATOR_HOST = '127.0.0.1:8085'
node tools/test_content_read_rules.mjs
node tools/test_chat_rules.mjs
```

The checks must cover owner reads/writes, malformed fields, backwards timestamps, partner and outsider typing reads, cross-user typing writes, and valid GIF/sticker metadata.

No production Rules or backend deployment is authorized by this document.
