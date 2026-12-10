# Operating Vorkurs

The Amendment G development build moves everyday controls into **Open Vorkurs**.
Use **Integrations** for access checks and Mail archive maintenance, **Clients**
for per-integration permissions, **Activity** for recent tool results, and
**Approvals** for Mail sends. **Launch at login** is under **Overview → Service**.
Earlier builds expose it in **Settings**.

The schema-6 upgrade takes a SQLite-consistent backup before adding integration
metadata. Credential migration retains tokens and existing Mail and Calendar
rights. New integrations start disabled and each existing client's new grants
start Off. Changing grants disconnects the affected client, which reconnects
with the same credential. Use the local editor to grant the intended Dot client.
The prior build cannot open the migrated archive or credential envelope. Use the
new build for repairs and preserve the post-upgrade operation ledger.

OS permissions and client grants are separate. Check Notes and Things access in
the corresponding integration pane. Reminders requires its own System Settings
permission. Search results can be incomplete. The approved release includes Notes
read and plain-text creation, Things read and basic task/project creation, and
ordinary Reminders writes with date-only or floating dates. Existing Notes and
Things modification tools are deferred. Consult the
[integration fixture evidence](integration-fixtures.md) for the exact limits.

Vorkurs runs as a native menu-bar app. A slash through the Orbit icon indicates
the service is stopped or failed. Closing the management window leaves the
server and index running. Quit waits for indexing and the HTTP service to stop.
Use Settings → Archive to pause/resume indexing, retry unavailable bodies,
rebuild search, create a backup, or review source-missing records for removal.

## Archive coverage

Each mailbox has a durable generation, pass and next-offset checkpoint. A round
collects metadata for its finite mailbox snapshot before any body-work slice.
New reconciliation attempts run both identity passes during this metadata phase.
Restart resumes committed work. Offsets are hints: a second full pass must agree
on the exact identity set and observed count before reconciliation is accepted.
Premature empty batches, changing counts and differing identity sets leave
coverage incomplete. Offline/disappeared mailboxes never cause automatic purging.

A missing-source label requires repeated complete scans plus a direct locator
check. Uncertain failures remain unresolved. Cached bodies remain searchable.
`currentlyInMailOnly` filters to last-observed mailboxes and records without
absence evidence; it is not a fresh provider-wide consistency guarantee.

The initial live sample measured five metadata rows in about 12 seconds and four
successful bodies plus one failed body in about 51 seconds. At this scale, the
first backfill is a multi-day operation. These small samples are not a reliable
completion ETA. Coverage counts distinguish records, bodies, pending jobs and
unavailable bodies. Mailbox memberships are not unique-message counts.

## Backups and recovery

“Back up archive” uses SQLite's backup API, including committed WAL data, and
creates a private snapshot under Application Support/Vorkurs/Backups. “Show
backup in Finder” locates the result. Backups contain private email; protect them
like the original archive. No backup is automatically uploaded.

A search-index problem can be repaired with “Rebuild search index”; this retains
canonical records. Failed/empty body reads can be retried separately. For disk
pressure, pause indexing and free space; Vorkurs does not delete mail to recover
space. The current reserve is 2 GiB.

Do not overwrite a running database or restore only its main file while leaving
an unrelated WAL. Before any manual restoration, quit Vorkurs and retain a copy
of the entire current archive directory. Preserve the current operations ledger:
an older backup does not know about newer sends, drafts or Calendar writes.
Reconcile those outcomes before enabling writes or retrying operations. There is
no automatic restore or automatic purge in this version.

Purge previews count only records verified missing from Mail. Confirmation
removes cached records and FTS entries, not anything in Mail. If indexing changed
the archive since the preview, Vorkurs refuses it and asks for a fresh preview.

## Mail and Calendar changes

Use `mail_list_accounts` to select both account ID and an explicit configured
`senderAddress`. The sender, recipients, subject and body are immutable once a
send is prepared. Approval occurs locally, expires after ten minutes, and allows
one durable send claim. A timeout is uncertain, not proof the message was not
sent. Check Mail Sent/Outbox before taking further action.

Calendar tools create personal events. Updates require the fetched version and
explicit recurring-occurrence scope. Events with attendees are rejected to
avoid sending invitations or meeting updates. Dates use explicit offsets and
IANA zones; all-day end dates are exclusive.

## Connected clients

See the packaged skill's connection guide for ChatGPT/Dot setup. Use separate
credentials per executing Mac, beginning with read-only scope. The phone/iPad
route delegates to an online connected Mac. Keep Tailscale private; do not enable
Funnel or paste credentials into chat or skill files.

The app is locally development-signed. Its signing certificate expires; rebuild
with a valid local certificate when needed. This package is not a notarized
public release. Reboot and login behavior have a separate acceptance check.

## New mail arrivals and reconciliation

Enable the bundled Vorkurs Arrivals extension in Mail → Settings → Extensions.
The extension copies only delivery metadata into its App Group inbox and returns
no Mail action. It never requests message bodies, attachment files, Apple Events,
or network access. Disabling it stops passive capture; quitting Vorkurs does not
stop the enabled extension or cause Vorkurs to reopen.

While Vorkurs runs, it imports the local queue every two seconds, even when sync
is paused. This local check does not query Mail. Import commits before deleting
the transport receipt, so restart safely replays interrupted imports. Storage is
bounded to 4,096 transport envelopes, 16 KiB each, retained for up to seven days.
Capture-loss counts are lower bounds; a busy or unavailable store may only log
failure. Reconciliation remains necessary even after successful callbacks.

When sync runs, each arrival slice snapshots up to 16 hints and dispatches at
most two scoped metadata lookups through the same shared two-worker client.
A Message-ID is a lookup hint, not a canonical identity. Missing, ambiguous, or
rule-moved messages remain unresolved for reconciliation. Separate receipts are
not marked resolved merely because their metadata fingerprints match. Confirmed
actual mailbox memberships remain distinct, including copies across accounts.
Visibility retries wait 10 seconds, then 60 seconds, with at most three attempts.

Arrival metadata receives turns between ordinary metadata batches. The initial
metadata barrier and any active reconciliation metadata phase block all new body
reads. Content work drains after at most ten operations before another arrival
slice. Bodies and attachment names/sizes are cached; attachment files are not.
A message shared by arrival and reconciliation queues has one durable body owner.

Full reconciliation is due 30 minutes after the previous finite attempt ends,
including deferred attempts. There is no separate five-minute inventory poll.
Sleep/restart resumes unfinished work or one overdue attempt. Settings and MCP
report last attempt and last successful reconciliation separately; callback
silence does not prove that the extension is disabled. Neither status claims
atomic or complete provider-wide coverage.

Schema 4 preserves schema-3 scan checkpoints and the current phase. A backup is
required before upgrading an existing archive. Older builds cannot open schema 4;
a downgrade requires deliberately restoring a compatible backup while stopped.

## Editing MCP client access

In Settings → Connections, choose Edit… beside an existing client. Change its name
or Allow writes setting, then Save. Cancel discards the draft. The credential itself
stays unchanged, so there is no replacement token to copy into the MCP setup.

Changing read/write access disconnects that client's sessions and attempts to
cancel their pending work. Reconnect using the same credential if your MCP client
does not reconnect automatically. Renaming alone does not disconnect sessions.
Each admitted tool operation reads the client's current permissions; it does not
retain the permissions from initial connection. Already accepted Mail or Calendar
changes cannot be undone by removing write access.

Write access permits draft creation, send preparation, and Calendar event creation
or updates. Sending email continues to require separate local approval in Vorkurs.
Installing an update does not automatically grant any client write access.

## Indexing diagnostics (schema 5)

`vorkurs_status` includes `diagnostics`: the latest 10 timestamped failures/warnings,
up to 20 current mailbox errors, total counts, retention limits, and logging health.
It reads the archive and does not ask Mail for additional data. History retains the
latest 1,000 events across restarts, successful retries and reconciliation rounds.
Current errors and history are separate: an old event does not imply a mailbox is
still failing. Pre-upgrade mailbox errors have unknown occurrence times and cannot
recover details that were previously discarded.

New records include UTC time, operation, failure code/category, bounded AppleScript
messages/stage/range when available, dispatched elapsed time and deadline, and the
mailbox/batch context. The attempted batch is recorded before timeout backoff halves
its next size. Source-change warnings are distinct from worker failures. Normal
cancellation is not a failure. `writeWarning` and `droppedEvents` expose failure to
persist diagnostics; the count is scoped to the app session and the warning clears
after a successful diagnostic write. That failure does not alter indexing outcomes.

Descriptions are plain untrusted Mail data. No request arguments, message bodies,
subjects, credentials or script source are intentionally copied into diagnostics;
AppleScript's own descriptions can quote Mail data. Details remain in the protected
local archive and are available through existing authenticated read-only status.
Messages are capped at 2,048 characters and encoded events at 16 KiB, with visible
truncation. There are no extra Mail probes or changes to concurrency/retry policy.

**Open Vorkurs** brings the management window forward, including after it has
been minimized, hidden or closed. An attached editor keeps its draft. Closing
the window returns the app to menu-bar-only operation. Minimizing preserves its
Dock and Command–Tab presence.

Before schema-5 installation retain a consistent SQLite backup and the prior app.
Older apps reject schema 5. Rollback must preserve the current database, and any
operation outcomes recorded since the backup must be reconciled before permitting
writes against a restored database. Never blindly restore an old operation ledger;
fix forward if safe reconciliation cannot be established.
