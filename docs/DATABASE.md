# Database guide and audit

## Tables used by the app
| Table | Purpose | Created by |
|---|---|---|
| `profiles`, `couples`, `couple_members` | Accounts, the shared space, membership | **Your existing project** (not in this repo) |
| `notes`, `memories`, `plans` | Shared content (UUID ids, `couple_id`) | Existing; `memories.photo_path` added by migration 0003 |
| `messages`, `user_keys`, `message_receipts`, `message_reactions` | Encrypted chat | Existing (not in this repo) |
| `ourly_notifications`, `ourly_push_tokens`, `ourly_push_deliveries` | Alert inbox, FCM tokens, delivery ledger | Migration 0003 |
| `app_config` | One row (`id = 1`) used by the in-app update check | Migration 0004 |
| Storage bucket `ourly-memories` | Private memory photos (8 MiB, JPEG/PNG/WebP) | Migration 0003 |

Existing functions `create_couple(date)` and `join_couple(text)` must already exist
(migration 0002 builds on them). The repository never contained the original
table-creation SQL, so a full "from zero" install is **not** possible from these files
alone; keep a baseline dump of your live schema (`supabase db dump --schema public`) in
version control.

## Migration order
1. `202610170002_existing_couple_setup.sql` - `ourly_setup` RPC (transactional setup)
2. `202610170003_shared_features.sql` - content RPCs, photo storage policies, notifications
3. `202610180004_release_hardening.sql` - indexes + `app_config`

All are idempotent (safe to run twice) and transactional (all-or-nothing).

## Audit result (what could and could not be checked)
The live database was not accessible, so unused tables/columns cannot be deleted blindly.
Run **`supabase/audit_schema.sql`** in the SQL editor. It lists, read-only:
1. Tables the app does not use (removal candidates - export a backup first).
2. Tables without Row Level Security (**must be empty**).
3. RLS tables with no policy, 4. tables without a primary key,
5. foreign keys lacking an index, 6. SECURITY DEFINER functions without a pinned
`search_path`, 7. privileges granted to the signed-out `anon` role.

Do not drop any column the app reads: `notes(author_id, message)`,
`memories(author_id, caption, memory_date, photo_path)`,
`plans(created_by, title, details, plan_at, completed)`,
`messages(sender_id, ciphertext, nonce, algorithm, key_version, message_type, reply_to, created_at)`.

## What migration 0004 improves
- Indexes: membership lookups (`couple_members`), chat history `(couple_id, created_at desc)`,
  receipts/reactions by `message_id`, push tokens by user, partial index for unread alerts.
  Each is created only if the table and columns exist.
- `app_config` with RLS (public read-only), check constraints (`minimum_build <= latest_build`,
  HTTPS-only `update_url`).

## Security properties already in place
- Every write goes through membership-checked `SECURITY DEFINER` functions with a pinned
  `search_path`; clients cannot name arbitrary tables (fixed allow-list).
- Only the author can edit/delete notes, memories and plans; either partner can complete a plan.
- Photos: private bucket, path `couple_id/user_id/...`, readable only by couple members,
  writable only into your own folder, signed URLs only; restrictive policies block other roles.
- Notification, token and delivery tables are RLS-protected; deliveries are service-role only.

## Scalability notes
- Content is paged (30 rows, offset). For couples with tens of thousands of rows, switch to
  keyset paging on `(created_at, id)` - the supporting indexes already exist.
- Chat loads the newest 100 messages; add "load older" using the same index.
- Prune old data periodically: `delete from ourly_notifications where created_at < now() - interval '90 days';`
  and delivered rows cascade automatically.
- Supabase Free projects pause after inactivity and have no backups; use Pro (daily backups,
  optional point-in-time recovery) before public release.
- Possible future normalisation: move the `author_name` join in `ourly_content_page` to a view
  if profile data grows; keep `ourly_content_page` as the single read path.
