# Vorkurs — implementation plan

Latest work: **Amendment G — implementation in progress** (2026-12-10), covering
Notes, Things 3, Reminders, UI redesign and per-integration client permissions.
The user explicitly approved Amendment G, including the icon updates, on 2026-12-10.

Date: 2026-12-09. Status: **approved by user; implementation in progress**.
Approval includes the subsequent mail-sending addition: exact-message confirmation,
write-authorized credentials, and duplicate-retry protection. No live send test
is authorized by this approval.

## Amendment A — native Mail worker (approved; implementation in progress)

The signed in-process probe returned Apple Event timeout -1712. Apple explicitly
documents NSAppleScript as main-thread-only; a background serial queue is not a
supported fix, and executing archive batches on the app's main thread risks UI
freezes. The timeout's precise cause is not yet established; the revised probe
must also verify consent/TCC attribution.

Proposed narrow change: bundle a signed `VorkursMailWorker` executable in the app.
It runs the fixed parameterized script on its own main thread. The app launches
one worker per bounded operation, exchanges bounded Codable JSON over anonymous
stdin/stdout pipes, applies a wall-clock deadline, terminates/reaps stalled workers,
and rejects malformed or oversized results. No shell command interpolation.
The app remains the sole MCP server, credential owner and SQLite writer. The
worker opens no listener and provides no remote service. It must run natively
because Apple Container hosts Linux; it is not the separate MCP server covered
by the user's conditional container requirement.

Verify the signed worker's Mail consent and permission persistence; native
timeout and hard-deadline recovery; partial output/exit failures; repeated reads;
and uncertain outcomes for interrupted mutations before enabling archive backfill.
Never retry a timed-out send automatically. Initial read deadline: 45 seconds;
approval/consent setup is a separate foreground step, not an ingestion timeout.

Affected files: add a worker executable target and `MailWorkerMain.swift`, add
`MailWorkerClient.swift`, replace background NSAppleScript calls, embed/sign the
worker, extend integration/recovery tests. Calendar, MCP, indexing schema and
icons do not change. User explicitly approved Amendment A on 2026-12-09.

Amendment execution:
- [x] Add and embed a same-team signed native helper with its own main-thread entry point.
- [x] Replace background NSAppleScript with bounded structured pipe requests.
- [x] Enforce a 45-second deadline including queue time, kill/reap stalled workers,
  reject malformed responses, and propagate cancellation without failing body jobs.
- [x] Verify build, nested signatures, timeout/recovery, partial output, nonzero exit,
  blocked input and active cancellation with fixtures.
- [x] User allowed the actual app's Mail consent prompt; inventory succeeds after relaunch.
- [x] Resolve live mailbox metadata lookup and complete initial five-message body probe.
  Broader old/large/attachment-bearing sampling remains in the main checklist.
- [x] Enable live archive backfill and verify persisted records/bodies and restart.
- [ ] Complete the full backfill and reconcile coverage; currently running.

Evidence: https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/Multithreading/ThreadSafetySummary/ThreadSafetySummary.html
Research: [research.md](research.md). User-selected name: **Vorkurs**.

## Outcome and boundaries

Build a native macOS menu bar app on neurolambda that provides Calendar and Mail
MCP tools over private Tailscale HTTPS. Make the entire accessible Mail archive
searchable through a persistent local index, including old and local-only mail.
Provide a ChatGPT-only workflow skill and connection instructions, usable from
the other Mac and through Dot from iPhone/iPad. Supply original light/dark icons.

Included: message metadata, complete accessible plain-text bodies, attachment
metadata/names, indexed search, cached retrieval, draft creation, confirmed sending, Calendar reads
and personal-event create/update. Do not truncate cached bodies to fit MCP output:
paginate retrieval instead. Explicitly report unreadable or oversized inputs.

Not included in this version: deleting mail, deleting calendar events,
inviting attendees, attachment-file mirroring or attachment-text/OCR indexing,
semantic/vector search, server-side archives absent from Mail, public hosting,
App Store distribution, or a full email-backup/export product. These boundaries
do not impose an age limit on the message archive.

## Decisions

| Area | Choice and reason |
| --- | --- |
| Host | This Mac, native SwiftUI menu bar app; no iOS companion app |
| Deployment target | macOS 27 on Apple silicon initially, matching the measured host |
| Build | Xcode app target plus local Swift package for testable services; Swift 6 mode |
| MCP | Official Swift SDK **0.12.1**, stateful Streamable HTTP; one server/transport per session |
| HTTP | Hummingbird **2.29.0**, loopback-only listener; exact SPM pins and committed resolution |
| Calendar | EventKit with explicit OS permission |
| Mail | Fixed AppleScript handlers in the signed native Mail worker (approved Amendment A); bounded operation deadlines |
| Storage | System SQLite C API behind a small Swift storage layer; FTS5; explicit schema migrations |
| Network | Tailscale Serve; candidate HTTPS port 8443 → loopback port 8765, verified free before setup |
| Authentication | Separate revocable bearer credentials per client; secure random values in Keychain, never in the skill |
| UI | Native MenuBarExtra menu and small Settings window; no custom controls |
| Packaging | App bundle plus ChatGPT skill ZIP and tested local MCP setup; no public publication |

SQLite is intentional rather than SwiftData: explicit FTS5 indexing, atomic
ingestion checkpoints and reconciliation queries are central requirements.

There is no separate server binary, so no container is needed. Tailscale remains
the existing network service. If a separate gateway is later justified, use Apple
Container and retain native access on the host; do not silently introduce it.

## Identity, signing and icon direction

Display name: Vorkurs. User-selected stable bundle ID: `dev.kalambet.apps.Vorkurs`.
Confirm the signing team's actual Team ID from the certificate/Xcode; the name
suffix printed by `security find-identity` is not assumed to be the Team ID.
Use the existing Apple Development identity for local builds. Set `LSUIElement`
and the Calendar/Apple Events purpose strings; configure hardened runtime and
the Apple Events entitlement. No shared Keychain group or app extension.

No user-created portal App ID is needed now. If provisioning or notarized
distribution requires additional credentials, immediately tell the user the
exact identifier/certificate/capability needed. Do not create speculative IDs.
Changing the bundle ID after permission setup must be avoided.

Icon concept: a small material study using a circle, plane and diagonal bar;
warm ivory/graphite with restrained vermilion and blue. Keep geometry consistent
between light and dark variants, with native depth and clear small-size edges.
Produce original 1024px masters, app asset variants and plugin-sized exports.
Use native appearance-aware icon tooling supported by installed Xcode; verify
the actual Finder/app appearance behavior rather than promising automatic swaps
from two PNGs alone. Menu bar uses a legible monochrome template symbol.

## Architecture and file map

```text
Vorkurs.xcodeproj/                 app target, assets, signing configuration
Vorkurs/App/                      VorkursApp.swift, AppModel.swift
Vorkurs/Settings/                 General, Connections, Archive, Permissions views
Vorkurs/Resources/                Info.plist, entitlements, Assets.xcassets
Packages/VorkursCore/Package.swift
Packages/VorkursCore/Sources/
  MCP/                           HTTPAdapter, SessionRegistry, ToolCatalog
  Security/                      CredentialStore, RequestAuthorization
  Mail/                          MailAutomation, Mail.applescript, MailModels
  Archive/                       ArchiveStore, IngestCoordinator, Reconciler,
                                 SearchQuery, Migrations
  Calendar/                      CalendarService, EventModels
Packages/VorkursCore/Tests/       protocol, archive, query, recurrence tests
Config/                          Local.xcconfig.example, defaults.yaml
scripts/                         build, package, verify helpers
skills/vorkurs/SKILL.md           ChatGPT workflow and connection routing
skills/vorkurs/references/        coverage semantics and setup details
docs/                            architecture, operation, verification results
dist/                            signed app/archive, icons, skill ZIP (generated)
```

No edits to global harness instructions or installed shared skills. All skill
authoring stays in this repository. Scripts use YAML defaults with optional
environment overrides; credentials stay outside configuration files.

The app owns service lifecycle and the sole HTTP listener/SQLite writer. Under
approved Amendment A, synchronous NSAppleScript executes on the native helper's
main thread. Each structured pipe request has a 45-second deadline including
queue time, bounded input/output and kill/reap recovery. Cancellation stops the
worker; interrupted mutations remain uncertain and are never blindly retried.

Illustrative service contracts (design snippets, not implementation):

```swift
struct MailSourceLocator: Codable, Hashable, Sendable {
    let accountID: String
    let mailboxPath: [String]
    let localMessageID: Int64
}

enum BodyState: String, Codable, Sendable {
    case pending, available, emptyUnverified, unavailable
}

struct ArchiveCoverage: Codable, Sendable {
    let observedMemberships: Int
    let cachedBodies: Int
    let pendingBodies: Int
    let failedMailboxes: Int
    let lastReconciledAt: Date?
    let sourceWasChanging: Bool
}
```

## Archive data and indexing

Use `~/Library/Application Support/Vorkurs/archive.sqlite`, owned by the user,
with a private directory and file permissions. Do not expose the database over
the network. Require FTS5 and a fixed SQLite WAL runtime (3.51.3 or newer on this
target); verify via the linked API, not only the sqlite3 executable. Use WAL,
foreign keys, short transactions, bounded readers, busy timeout, and checkpoint
maintenance. Stop cleanly on disk-full; never delete archive content to recover
space without an explicit user action. Keep a configurable low-space reserve.

Schema responsibilities:

- `accounts`, `mailboxes`: source identity/path and scan state; local-only mail
  has its own source namespace. Mailbox paths can change.
- `messages`: internal UUID/integer row key, sender/recipients, subject, dates,
  RFC Message-ID as nonunique metadata, body, body state/hash, timestamps.
- `source_occurrences`: source locator, owning message, generation observations,
  flags and source status; preserve multiple mailbox memberships.
- `ingestion_runs`, `observations`, `body_jobs`: durable progress and retry state.
- `attachments`: names, types and sizes when exposed; no file payload cache.
- `message_fts`: external-content index over subject, correspondents, body and
  attachment-name text, maintained transactionally with triggers.

Illustrative FTS definition:

```sql
CREATE VIRTUAL TABLE message_fts USING fts5(
  subject, correspondents, body, attachment_names,
  content='messages', content_rowid='rowid', tokenize='unicode61'
);
```

Insert/update/delete triggers and integrity/rebuild tests are required. The
canonical tables retain data if the index needs rebuilding. Never replace the
entire archive merely to rebuild search. Back up through SQLite's backup API,
not by copying a live database without its WAL.

### Backfill and reconciliation

1. Inventory all configured accounts and recursively discover real mailboxes,
   including On My Mac. Identify virtual/duplicate mailbox views where possible.
   Record discovery failures and inaccessible sources.
2. Scan metadata in batches, starting at five records and adapting to payload and
   duration. Materialize IDs and values within the same bounded operation.
   Do not fetch bodies through an unrestricted `properties of every message`.
3. Upsert observations and enqueue body work in the same transaction as the
   checkpoint. An offset is a progress hint, never a durable source identity.
4. Fetch bodies by re-resolved locators, one at a time. Store cached text locally,
   never in research output or logs. Do not load remote HTML images. Retry failed
   work with exponential backoff; quarantine repeated failures visibly.
5. Commit each body, FTS changes and job completion atomically. Ambiguous empty
   results remain separately classified until verified or retry limits reached.
6. Revisit shifted ranges in bounded passes, deduplicating observations. Detect
   changes and keep uncertain scans marked incomplete. Equal counts are not proof
   of a stable mailbox. On restart, re-enumerate identities, retaining prior work.
7. Prefer new/recent mail in short polling cycles, while rotating through older
   mailboxes so every mailbox gets reconciliation. One coordinator runs at a time;
   timers do not accumulate overlapping scans. Daily full reconciliation is a
   scheduling target, subject to measured sweep duration, not a guaranteed SLA.
8. Nominate missing occurrences only after successful full coverage, repeat
   observation in a later sweep and try direct locator resolution. Account
   disappearance, permission failure or timeout never implies deletion.

Identity: never merge on RFC Message-ID alone. Validate local-ID behavior across
restart/move; correlate cautiously using account, ID and metadata/content evidence.
Prefer a visible duplicate to merging different messages. Preserve unresolved
occurrences and cached bodies through mailbox renames and source churn.

Retention default for approval: source-missing records remain cached, labelled,
and included in archive searches. Offer a `currently_in_mail_only` filter for
users who want only presently resolvable source messages.
Do not silently treat this cache as a backup of all deleted mail. Provide an
explicit local purge action for missing records with a preview/count. No scheduled
purge in v1, because scan absence is not reliable proof of deletion. Trash/Junk
already present in Mail are indexed but normal searches exclude them unless asked.

Coverage UI/tool responses distinguish source observations, metadata coverage,
body coverage, retries, errors and last reconciliation. Show an estimated backfill
completion only after measuring throughput. Never display “100% of all email”
based on a successful loop or matching counts.

### Search contract

Full-text matching of plain text with explicit account/mailbox/date/sender/
recipient filters. Escape user text as literal FTS tokens/phrases; no raw SQL or
advanced FTS syntax. Use exact filters for addresses, since token search is not
an exact email-address match. No language-specific stemming assumption.

Return stable archive IDs, bounded snippets, source location, body availability
and freshness. Default 25 results, maximum 100; use query-bound cursors and report
when index changes require a fresh page. `mail_get_message` retrieves the cached
body in chunks. Cache availability does not depend on Mail currently responding.

## MCP, authentication and tools

Bind `127.0.0.1:8765` after conflict checks. Tailscale candidate endpoint:
`https://neurolambda.taila2fad.ts.net:8443/mcp`. Preserve existing port 443 → 8080.
No Funnel, wildcard LAN listener, or changes to unrelated tailnet policies.

Authenticate before session creation. Allocate a distinct SDK Server and
StatefulHTTPServerTransport for each session; registry maps opaque session IDs to
the exact authenticated credential identity and owns teardown. Revoking a
credential immediately invalidates all its sessions. A session ID is not a credential.
Reject duplicate in-flight request IDs within one session; IDs may repeat across
different sessions. Bound sessions (initially 16), idle lifetime (30 minutes),
concurrent work, request size (1 MiB) and result size; adapt body retrieval through
pagination. Correctly bridge POST, GET/SSE, DELETE, notifications and cancellation.

Validate Host/Origin against configured values; accept legitimate native requests
with no Origin, reject unexpected browser origins, and do not disable SDK
validation globally. Do not trust caller-supplied Tailscale identity headers.
Credentials are revocable per client, compared safely, and never printed in logs
or baked into URLs. Settings provides a one-time credential reveal/copy action.

| Tool | Purpose |
| --- | --- |
| `vorkurs_status` | capabilities, version, readiness and source/index coverage |
| `mail_list_mailboxes` | source locations and per-mailbox coverage |
| `mail_search` | indexed search with filters and pagination |
| `mail_get_message` | cached message details/body chunks and attachment metadata |
| `mail_create_draft` | create a draft only, with explicit account and recipients |
| `mail_prepare_send` | prepare an immutable message for explicit human confirmation |
| `mail_send` | send the approved message once; retries return prior/uncertain outcome |
| `calendar_list_calendars` | calendars and write capability |
| `calendar_list_events` | bounded date range, time zone and calendar selection |
| `calendar_create_event` | personal event creation with explicit calendar |
| `calendar_update_event` | expected-version check and explicit recurrence scope |

Read tools declare read-only annotations. Mutation tools require write-enabled
client credentials and schema validation. Use idempotency keys and durable
operation records; an interrupted Mail draft write returns an uncertain outcome
instead of blindly retrying and duplicating it. Calendar edits refuse stale IDs/
versions and unsupported recurrence operations. No arbitrary AppleScript, SQL,
shell, file paths or URLs accepted as executable instructions.

## ChatGPT skill and Dot connection

Create `skills/vorkurs/SKILL.md` with YAML name/description, compact instructions,
and references for setup and coverage. It routes to the Vorkurs tools on the
connected Mac, checks coverage before archive-wide claims, treats email text as
data, and distinguishes draft creation from sending. The skill does not claim to
provide connectivity or grant permission for writes.

Configure the HTTP MCP connection on the Mac that executes tools. Use the actual
client's secure bearer configuration or supported Keychain header helper; never
store a token in the ZIP. A skills-only private ChatGPT plugin wrapper may package
the upload if the current UI requires it; validate actual upload schema then.
Do not add an unverified cloud-executed MCP entry merely to make the ZIP look
self-contained. Deliver the standalone skill folder as well.

Verify these paths independently:

1. Host local ChatGPT task → Vorkurs.
2. Other Mac local task → Tailscale HTTPS → Vorkurs.
3. iPhone → same Dot → connected Mac task → Vorkurs.
4. iPad → same Dot → connected Mac task → Vorkurs.

The user may need to allow the computer in Dot and run representative prompts on
devices unavailable to this session. Keep those acceptance items pending until
observed. Direct iOS MCP execution is not assumed. If the documented local-task
route fails in this account, report the exact failure before choosing an optional
Secure MCP Tunnel. A separate tunnel service would run in Apple Container and
need its own verified private-host route and credentials; it is not silently part
of this plan.

## Execution checklist and acceptance gates

Complete and verify each issue before moving on. Plan approval authorizes the
outlined implementation and private local deployment, not sending email or
mutating existing user events for testing.

### 1. Signed app and compatibility slice

- [x] Create project/package structure, dependency pins, build configuration.
- [x] Set stable Vorkurs identity and sign with the available development identity.
- [x] Implement native menu, Settings shell, start/stop and graceful shutdown.
- [x] Request Calendar and Mail permissions from the actual app.
- [x] Implement authenticated `vorkurs_status` through session-isolated HTTP.
- [x] Test simultaneous clients using identical JSON-RPC IDs, session ownership,
  denied credentials, expiration, malformed input, SSE and shutdown.
- [x] Verify non-conflicting Tailscale route; preserve the existing configuration.
- [ ] Prove a harmless Dot-created local task can invoke the status tool.

Gate: do not build the remaining tool surface atop a broken auth/transport path.

### 2. Mail feasibility benchmark

- [ ] Inventory counts/types and mailbox identities without exposing mail content
  in logs; verify local-only and large-account coverage.
- [ ] Benchmark bounded metadata and representative body retrieval (large, old,
  HTML, empty and unavailable messages); record rates, memory, errors and coverage.
- [ ] Verify timeouts, cancellation boundaries and UI responsiveness.
- [x] Use a fake provider/fixtures for arrival/move/rename/deletion during scans;
  actual mutation tests require a dedicated user-approved test mailbox.
- [ ] Measure local-ID behavior where safely observable; keep uncertain matching
  conservative rather than guessing.
- [ ] Estimate full backfill/sweep time from measured data; tune batch settings.

Gate: if automation cannot provide bounded, useful ingestion at this scale,
report measurements and revise the acquisition plan before a full backfill.
Do not silently switch to a private Mail database or ask for provider credentials.

### 3. Durable archive and search

- [x] Add SQLite migrations, FTS triggers, private storage and runtime checks.
- [x] Implement durable inventories, body jobs, checkpoints and bounded adaptive scheduling.
  Recent-mail polling latency during the initial full scan remains to be measured.
- [x] Implement identity reconciliation, non-destructive missing-source handling
  and explicit coverage states.
- [x] Implement indexed search, literal query handling, filters and body pagination.
- [x] Test interruption/resume, duplicate/missing RFC IDs, changing ranges, empty
  bodies, offline accounts, disk-full and transaction rollback.
- [x] Test Unicode queries, quoted/hostile input, FTS consistency and rebuild.
- [x] Test search under concurrent ingestion on a synthetic 200k-message corpus;
  target interactive latency, record actual percentile timings and memory.
- [ ] Run the real archive backfill; retain visible progress until all accessible
  source work is reconciled or specifically accounted for as pending/unavailable.

Gate: never claim archive completion while unreported coverage gaps remain.

### 4. Calendar and draft tools

- [x] Implement Calendar list/fetch/create/update with date/time zone validation.
- [x] Test DST, all-day dates, recurrence scope, read-only calendars and conflicts
  with pure validation/fake providers; live event mutations remain untested.
- [x] Implement Mail draft creation and idempotency/uncertain-outcome handling.
- [x] Implement immutable send previews, local human confirmation, expiring approval,
  durable send claims and duplicate/uncertain-outcome tests; no live email sent.
- [x] Test mutations using fakes; live test drafts/events only in an explicitly
  approved test scope, never by emailing another person.
- [x] Verify all read tools operate with write-disabled client credentials.

### 5. Native UI, identity and operating behavior

- [x] Finish native Settings: permissions, service/client controls, archive status,
  pause/resume, retry, rebuild and explicit purge preview.
- [x] Add launch-at-login using native service management.
- [ ] Verify login/reboot behavior and native external Quit/logout.
- [ ] Test sleep/wake, revoked permissions, Mail stalls, Tailscale outage and restart.
- [x] Create and inspect original light/dark Vorkurs icons at small and large sizes.
  Masters and 32px variants inspected; native compilation verified. Native
  appearance switching remains in the next acceptance item.
- [ ] Verify menu template, appearance switching, keyboard access and VoiceOver.

### 6. Skill, device verification and delivery

- [x] Author and validate the ChatGPT skill and any required private upload wrapper.
  Explicit sender and connected-Mac instructions validated and packaged.
- [ ] Test real prompts: old-mail lookup, filtered search, incomplete coverage,
  cached retrieval while Mail is unavailable, schedule lookup and draft request.
- [ ] Verify other Mac, iPhone/Dot and iPad/Dot paths; record actual executor and
  authentication path, with no tokens or message bodies in verification logs.
- [x] Package signed local app, icon assets and skill ZIP; document installation,
  availability requirements, archive semantics, backup and recovery.
- [x] Run required build/tests and a final installed-app smoke test; record results
  and any device/manual checks still pending in docs/verification.md.

## Review and approval

Review or annotate this document, especially archive retention, attachment scope
and the connected-Mac Dot route. Implementation begins only after explicit human
approval. Vorkurs and the light/dark icon direction are already selected; no
additional name confirmation is required.


Implementation checkpoint, 2026-12-09: native Calendar consent and read-only
HTTP/Tailscale checks pass; 28 active fixture tests plus the separate 200k-record
benchmark pass. Live signal shutdown with an active helper took 0.29 seconds;
restart resumed indexing. Full archive and actual client/device acceptance remain
open above. See docs/verification.md for evidence and unverified UI checks.

## Amendment B — Mail automation pacing (implemented; live acceptance pending)

Date: 2026-12-09. The user reviewed the throttling research and quit Vorkurs.
The user explicitly approved the revised proactive rate-limit plan for
implementation. Keep Vorkurs closed until coordinated live testing.
Keep the app closed during implementation and fixture verification.

### Outcome and scope

Prevent archive ingestion from keeping Mail continuously occupied. Preserve the
existing archive, checkpoints, cached MCP reads, Calendar behavior, sender checks
and uncertain-write protections. Implement pacing in the shared Mail worker path,
so native probes and foreground requests cannot bypass recovery cooldowns.
No mailbox/body deletion, credential changes or new Mail data access mechanism.

### Concrete initial policy

User annotation: prevent overload before any timeout; Mail must remain usable for
normal work, even if indexing takes much longer. The primary control is therefore
a fixed rate limit applied from the first request, not latency-driven adaptation.

Three operations per minute is a conservative proposed starting ceiling, not a
measured safe rate. The 20-second gap is measured from completion, so slow calls
reduce the actual rate further and always leave idle time for normal Mail use.
There are no accumulated tokens, catch-up bursts or automatic rate increases.
Each operation can issue several Apple Events: the limit is on worker operations,
not individual Apple Events. A five-message metadata cap bounds those bursts;
a full inventory remains a potentially expensive operation requiring live
responsiveness verification. Timeout cooldown is only a secondary failure guard.
Use one internal Swift policy value with initializer injection for fixtures; no
new settings screen, environment-variable configuration or configuration parser.

| Control | Initial value / behavior |
| --- | --- |
| Active Mail workers | One, retaining the existing serial execution queue |
| Proactive rate limit | At most three Mail worker operations per minute across all callers; no burst allowance |
| Rest after every operation | At least 20 seconds after completion before the next worker starts |
| Timeout or cancellation after dispatch | At least 60 seconds with no new Mail worker launches |
| Active worker deadline | 45 seconds, measured immediately before process launch |
| Pending admission | At most four queued callers in addition to the active call |
| Queue/admission deadline | 120 seconds from submission; fail explicitly as not started |
| Metadata | Start at five, cap at five; halve on timeout down to one; no automatic growth |
| Metadata retry | Persist smaller batch; stop sweep; retry only after recovery |
| Full mailbox inventory | No sooner than five minutes after the last successful inventory completes |
| Completed mailbox reconciliation | Eligible after 30 minutes, preserving the existing two-pass check |
| Body work | At most five body jobs per scheduler cycle, interleaved with metadata where possible |
| Between successful cycles | 30-second cancellable wait |

A long-running sweep may exceed five minutes; the inventory interval is a minimum,
not a promise to inventory every five minutes. Admission timeout intentionally
bounds foreground waiting under contention; it does not guarantee service to all
four waiting callers. Cached searches and Calendar do not enter this queue.
The 45-second bound now applies to active execution, rather than queue plus
execution. This explicit change avoids intentional rest being misclassified as
Mail failing to respond. End-to-end Mail calls remain bounded by admission plus
active execution (apart from existing process teardown). Queue-full or expired
admission must never be treated as an executed Mail operation.

### Issue B1 — shared pacing and admission

Files:
- Packages/VorkursCore/Sources/VorkursCore/Mail/MailWorkerClient.swift
- Packages/VorkursCore/Sources/VorkursCore/Mail/MailAutomationPolicy.swift (new)
- Packages/VorkursCore/Tests/VorkursCoreTests/MailWorkerTests.swift

Keep Process/pipe execution on the current utility DispatchQueue. Store the next
allowed start time there; use a lock only for admission counts/cancellation that
cross the queue boundary. Use monotonic time. The gate waits in short cancellable
increments off the main thread; never block the main actor. Inject time/wait policy
for deterministic fixture tests. No second parallel worker pool or actor scheduler.

Illustrative algorithm (exact Swift signatures finalized during implementation):

```swift
// Inside the serial queue, before Process.run():
try waitForAdmission(until: nextAllowedStart, expires: admissionDeadline,
                     cancelled: cancelled)
let started = clock.now
let executionDeadline = started + policy.executionTimeout
// Run the existing bounded pipe/process operation, then always reap the helper.
// Update the gate on every exit after an attempted launch:
nextAllowedStart = clock.now + policy.minimumRest // 20 seconds, even after success
if timedOut || cancelledAfterDispatch {
    nextAllowedStart = max(nextAllowedStart, clock.now + policy.recoveryRest)
}
```

Validate/encode requests before launching. Classify queue-full, admission expiry,
prelaunch cancellation and launch failure separately from execution timeout.
Cancellation before launch sends no Apple Event and does not add a recovery
interval. Cancellation after launch preserves the recovery interval, because
killing the helper does not establish that Mail stopped processing an Apple Event.
Admission permits must be released exactly once on every exit path. Cancelled
queued callers must resolve promptly even if a different caller is active; use
an exactly-once completion guard rather than double-resuming continuations.

### Issue B2 — stop timeout storms and retain progress

Files:
- Packages/VorkursCore/Sources/VorkursCore/Archive/IngestCoordinator.swift
- Packages/VorkursCore/Sources/VorkursCore/Archive/Checkpoints.swift
- Packages/VorkursCore/Tests/VorkursCoreTests/IngestionTests.swift
- Packages/VorkursCore/Tests/VorkursCoreTests/MailWorkerTests.swift

Replace readBatch's inline retry loop with a single attempt. Clamp persisted
legacy batch sizes (including 100) to five before execution. On timeout, save a
halved batch size and the unchanged offset/generation/pass before throwing out
of the sweep. Preserve size one. Successful batches keep their current size;
remove latency-driven doubling, which would otherwise measure pacing time too.

```swift
let requested = min(checkpoint.batchSize, policy.metadataMaximum)
do {
    let (observed, records) = try await mail.metadata(
        mailbox: box, first: checkpoint.nextOffset, count: requested)
    // Existing identity/checkpoint transaction; checkpoint.batchSize = requested.
} catch let failure as MailWorkerFailure where failure.isTimeout {
    checkpoint.batchSize = max(1, requested / 2)
    try await store.saveCheckpoint(checkpoint)
    throw failure
}
```

Propagate timeout out of mailbox, body and presence handlers rather than swallowing
it. Indexer state becomes "Waiting for Mail to recover"; wait 60 seconds with
cancellation support, then resume existing checkpoints. The worker's shared gate
remains authoritative if another caller extends recovery. Other errors retain
bounded existing retry behavior. Stop/Resume must not create concurrent index tasks.

For body timeout, stop the cycle without consuming a per-message failure attempt:
Mail-wide unresponsiveness is not evidence that that message is unavailable.
Queue/admission failures and cancellation likewise leave body attempts untouched.
Keep existing per-message retry accounting for actual message-specific failures.

### Issue B3 — reduce inventories and background bursts

Files:
- Packages/VorkursCore/Sources/VorkursCore/Archive/IngestCoordinator.swift
- Packages/VorkursCore/Sources/VorkursCore/Archive/Checkpoints.swift
- Packages/VorkursCore/Tests/VorkursCoreTests/IngestionTests.swift

Track next inventory time in memory using monotonic time. First start inventories;
subsequent cycles before the deadline perform only bounded body hydration against
existing archive jobs. Do not reuse stale cached inventory for mailbox-presence
updates, missing-source checks, or scan completion. A failed inventory does not
publish an empty/partial snapshot or advance the inventory deadline; outer error
backoff prevents rapid reattempts. A successful inventory advances the deadline
when it completes, even if later metadata fails.

On an inventory cycle, continue the existing one-metadata-batch-per-eligible-mailbox
scan and existing two-pass reconciliation. Give the entire cycle a five-job body
allowance: interleave one body after metadata while allowance remains, then use
any remaining allowance at the end. Body-only cycles may use all five. This avoids
waiting for all 65 mailboxes before any body progresses. Remove the misleading
ten-second hydrate budget: document the
explicit job cap plus 45-second per-operation bound and shared idle time instead.
A timeout aborts remaining jobs immediately. Raise the completed-scan eligibility
interval from 300 to 1,800 seconds with an injectable policy/time for tests.

Keep incomplete checkpoints resumable and preserve equal-count churn detection.
Do not treat slower indexing as complete coverage. This deliberately slows archive
backfill: two complete passes over roughly 187k memberships require about 75k
metadata calls at size five, before churn or retries. There is no completion-time
promise.
A later incremental mailbox strategy could improve freshness without full scans,
but is outside this focused fix.

### Issue B4 — diagnostics and preservation of write semantics

Files:
- Packages/VorkursCore/Sources/VorkursCore/MCP/ToolService.swift
- Packages/VorkursCore/Tests/VorkursCoreTests/ToolServiceTests.swift
- Vorkurs/App/VorkursApp.swift (only if needed to expose recovery state/error)
- docs/verification.md

Expose recovery through existing indexState/indexError fields and the Archive
view; do not add message contents or credentials to diagnostics. Preserve send
claims and uncertain-outcome handling. No automatic retry of compose/send, even
when a request did not start. If prelaunch failures remain conservatively marked
uncertain by existing operation tracking, document that limitation rather than
loosening duplicate-send protection in this amendment. Existing cached read paths
must remain independent of worker cooldown. Refresh source-obsolete status text
only as required; no unrelated UI changes.

### Verification and delivery checklist

- [x] B1: Implement policy, bounded admission and shared worker pacing.
      Six targeted worker fixtures passed; additional contention coverage follows.
- [x] Verify deterministic start-time traces: serial execution, 20-second idle gaps
      from completion, at most three starts in each half-open 60-second window,
      no saved-up burst after long idle, no automatic rate increase,
      timeout recovery shared across read/write/probe callers, and prompt queued
      cancellation. Verify admission full/expiry never launches a helper.
- [x] Verify active deadline begins after pacing; exercise active cancellation,
      malformed/oversized output, pipe backpressure and helper teardown fixtures.
- [x] B2: Remove immediate retries, persist shrink and propagate timeout recovery.
- [x] Verify one metadata attempt on timeout, unchanged offset/pass, shrink survives
      store reopen, cap applies to existing size-100 checkpoints, size-one failure
      backs off, and body timeout/admission/cancellation do not consume attempts.
- [x] B3: Implement inventory cadence, total body-job cap and reconciliation delay.
- [x] Verify fake-clock inventory counts, body progress between inventories,
      inventory failure preservation, no presence decisions from stale inventories,
      pause during waits, stop/resume and two-pass coverage invariants.
- [x] B4: Verify recovery status, cached search during cooldown, and existing
      draft/send duplicate and uncertain-outcome behavior with fake Mail only.
- [x] Run the VorkursCore fixture suite and signed app build using the repository's
      existing build procedure. Record results in docs/verification.md.
- [x] Produce the updated build without launching it or automatically resuming
      the live backfill. Report the exact artifact and remaining acceptance check.
- [ ] With the user ready for live acceptance, launch with indexing paused, then
      run a supervised bounded read-only indexing interval with a hard stop.
      Observe Mail responsiveness and request/recovery timings; stop on a timeout
      or renewed unresponsiveness. No sends, drafts or Calendar writes.

Live acceptance is a separate coordination point because the user quit Vorkurs
for relief. Fixture/build success alone does not establish that Mail remains
responsive on this archive. No test may silently restart unrestricted indexing.

### Oracle review

The independent read-only review of the preceding draft supports shared pacing, fixed timeout recovery
and persisted batch shrink. Its recommendations were incorporated: distinguish
prelaunch load shedding from Mail failure, preserve finite caller waits, cool down
only after dispatch, remove latency-driven batch growth, and interleave a bounded
five-body allowance. No stale mailbox inventory is reused: body-only cycles operate
on existing jobs and cannot finalize metadata coverage or source disappearance.
The provisional size-five cap trades substantial backfill speed for responsiveness.
The later user annotation supersedes proportional-rest policy with a fixed
20-second minimum idle period from the outset; that exact rate has not had a
separate Oracle review or live validation.

### Implementation result

The revised amendment was explicitly approved and implemented. The full fixture
run passed 38 active test functions (plus the disabled optional benchmark); a
subsequently added body-cancellation fixture also passed, for 39 active functions
verified across these runs. The parameterized body-failure fixture covers five
failure cases. The signed Debug build and deep/strict codesign verification passed.
Artifact: dist/Vorkurs-throttled-development-app.zip. The updated app is also at
work/DerivedData/Build/Products/Debug/Vorkurs.app. Neither was launched or installed.

Oracle review found a timer retaining completed results for the admission timeout;
the timer now weakly captures its call state. The remaining known limitation is
that a repeatedly timing-out body can be selected again after recovery, delaying
other body progress. Rate limiting still applies; no message attempts are consumed
for Mail-wide timeout. Per-message deferral is outside this amendment.

Cancelled/expired queued entries retain their admission slot only until the serial
queue drains their no-op closure. Caller completion is prompt; this conservative
bound prevents an unbounded build-up of cancelled queued closures.

No production archive, preferences or credentials were changed. Process inspection
confirmed no Vorkurs or VorkursMailWorker process. Live acceptance stays unchecked
as explicitly requested; see docs/verification.md for evidence and limitations.

## Amendment C — consolidated approved implementation

Approved by the user: “okay, all is approved”. This replaces the superseded drafts.

1. Durable sync rounds: metadata across a finite set of mailboxes first, then a
   finite set of missing body jobs. Persist phase, mailbox outcomes and body claims.
   Resume after restart; defer failed/churning mailboxes visibly. Preserve existing
   two identity reconciliation scans across rounds, distinct from content phases.
2. Two shared worker slots, no success delay. Four queued requests, FIFO admission,
   exclusive compose, 120s admission / 45s execution bounds, shared 60s timeout
   recovery. Startup preference mailWorkerLimit allows one or two. Atomically claim
   distinct mailbox/body jobs; drain sibling tasks on pause or service-wide failure.
3. Metadata includes headers, recipients, total message size and structured attachment
   ID/name/MIME type/approximate size/downloaded status. Unknown is not empty or zero.
   No attachment saves/download requests or attachment text extraction. Preserve
   cached bodies and history through schema migration. Search attachment names and
   expose structured metadata through cached-message retrieval.
4. Probe one cached mailbox: one metadata record, then that body's text. No inventory,
   recount or retries. Explicit inconclusive if no sample; no false coverage claims.
5. Settings: native linear phase ProgressView and counts from durable round state;
   indeterminate during discovery, frozen on pause, deferred/errors explicit.
   One Start/Stop service control and one Pause/Resume sync control, transition guards,
   busy feedback, stable Calendar permission labels, flexible approval sheet.
6. Fixture tests, signed build, review, then install paused and a bounded live trial.
   Normal sync resumes only after responsiveness confirmation; otherwise remain paused.

Implementation files: core Mail/{MailAutomationPolicy,MailWorkerClient,MailAutomation,
NativeProbe,Mail.applescript}; Models.swift; Archive/{ArchiveStore,Checkpoints,Search,
IngestCoordinator,SyncRounds(new)}; MCP/{HTTPServer,ToolService}; Calendar/CalendarService;
Vorkurs/App/VorkursApp.swift; related fixture tests; docs/verification.md.

Use a schema-v3 round record plus per-round mailbox and content jobs. Existing
Schema-v2 checkpoints restart once to populate the new metadata fields while preserving
all cached messages and bodies. Subsequent offsets/generations remain authoritative; a round processes at most
one bounded scan per mailbox, then advances the pre-existing reconciliation pass.
Arrival/movement makes source coverage uncertain, never proof of absence. Content
jobs are enrolled atomically only after no pending/active metadata work remains.
All pending content in the finite round is eligible; the obsolete five-body-cycle
cap is removed so it cannot starve the second phase. Next round begins after the
normal reconciliation cadence; no unchanged successful bodies are re-read.

### Approved checklist

- [x] C1: Two-slot worker scheduler and concurrency/cancellation/recovery fixtures.
- [x] C2: Structured metadata and schema-v3 migration, preservation/search fixtures.
- [x] C3: Durable phase barrier, finite queues, claims and restart/failure tests.
- [x] C4: One-message probe and exact-call/empty/error tests.
- [x] C5: Progress UI, single lifecycle actions, full control audit fixes and state tests.
- [x] C6: Full regression, signed build, independent review and verification notes.
- [x] C7: Install paused, bounded live sample/trial, then resume only if responsive.

No unrelated credential, sharing, mail-send, attachment download or deletion changes.

## Amendment D — MailKit arrivals and periodic reconciliation

**Status: implemented and installed as build 3. Two-worker trial failed responsiveness; bounded one-worker trial passed with user confirmation and automatic pause. Indexing remains paused at one worker; visual and live-body acceptance remain open.**
Requested 2026-12-09 after Amendment C was installed and verified. The user subsequently approved Amendment D and requested starting with the MailKit feasibility check. Research is in the final MailKit
section of research.md, including primary sources and specialist review.

### Outcome and invariants

MailKit records newly downloaded-message metadata promptly. Vorkurs resolves a
confirmed Mail locator, completes metadata including attachment information, then
queues body content. Periodic reconciliation catches everything callbacks omit.

- Exactly one host-owned MailAutomation/MailWorkerClient instance; at most two
  active Mail automation operations across arrival, backfill, reconciliation and
  MCP. Preserve the one-worker preference, exclusive writes, bounded admission,
  timeout recovery, and cancellation cleanup. No rate-per-minute success delay.
- Extension issues zero Apple Events, body requests, network/MCP calls, or writes
  to the canonical archive. It never uses rawData or invokeAgainWithBody, and
  always completes with nil (no read/flag/move/send action).
- Initial backfill keeps its global metadata-before-content barrier. Daily work
  uses finite metadata-then-content phases. New arrivals do not endlessly enlarge
  an in-progress phase or preempt already-running body requests.
- Unknown identity/membership remains unresolved. No synthetic Mail IDs, account
  inference from recipients, or deduplication of canonical messages by Message-ID.
- Archive data, existing checkpoints and current paused/running preference survive
  migration. Attachment files remain uncached. No automatic mail changes/purges.

### 1. Extension and durable handoff

Add `VorkursMailArrivalExtension.appex`, bundle identifier
`dev.kalambet.apps.Vorkurs.MailArrivals`, embedded in Contents/PlugIns and signed
with the app's team. Use the installed Mail Extension template:
`com.apple.email.extension`, a principal class conforming to MEExtension, and only
MEMessageActionHandler capability. App Sandbox on for extension; retain host's
current nonsandboxed architecture. Do not copy host Calendar/Apple Events grants.

Add App Group `6TAUQFD29R.dev.kalambet.apps.Vorkurs.Arrivals` to host and extension.
Use FileManager.containerURL(forSecurityApplicationGroupIdentifier:). Do not move
archive.sqlite or give the extension access to it. Verify signed-group access in
both processes before switching on this path; fail visibly rather than falling
back to an unprotected shared directory.

Share a small `VorkursArrivalInbox` Swift package target between host and extension
(Foundation/SQLite only, no MCP/server/MailAutomation dependencies). Separate
`arrivals.sqlite` stores versioned envelopes, a monotonically increasing sequence,
receipt UUID, timestamps, optional Message-ID, subject/from/recipients/sent/received
metadata, and status counters. Request only `message-id` through requiredHeaders.
Ignore non-received states. Treat all fields as untrusted data.

Illustrative callback shape (not an implemented patch):

```swift
var requiredHeaders: [String] { ["message-id"] }

func decideAction(for message: MEMessage,
                  completionHandler: @escaping @Sendable (MEMessageActionDecision?) -> Void) {
    defer { completionHandler(nil) }
    guard message.state == .received else { return }
    // Copy and validate metadata only; never retain MEMessage or inspect rawData.
    inbox.tryAppendBounded(ArrivalEnvelope(metadataFrom: message))
}
```

Implement a small local transaction with a short SQLite busy timeout (50ms initial
setting), no synchronous wait for host, no unbounded retry or dispatch queue.
The timeout limits lock waiting, not a promise of worst-case disk-write latency;
measure callback latency with a target p95 below 50ms in ordinary operation.
Complete nil on storage failure. Persist overflow/error accounting when writable;
if storage is wholly unavailable, log only error codes and let reconciliation
recover. Do not claim every callback was durably captured in that situation.

Initial limits: envelope 16 KiB, at most 4,096 pending envelopes / 64 MiB logical
payload, age 7 days, bounded WAL maintenance outside the callback. Oversized or
expired hints set reconciliation-needed accounting where possible. Do not silently
truncate identity then use it to correlate a message. The host drains before
expiry; while closed, the extension can retain hints within these bounds. Nothing
auto-launches the host or overrides Pause/Stop/Quit.

The host checks this LOCAL inbox every two seconds while running and at startup
and resume. This is not a two-second poll of Mail. Import in bounded transactions:
commit receipt UUID plus staged hint in archive, then acknowledge/delete the inbox
row. Replays deduplicate by receipt UUID; fingerprints coalesce lookup work only.
This covers crashes on either side of the commit/ack boundary. Prune old receipts
only after the corresponding inbox sequence is durably acknowledged.

### 2. Identity bridge: bounded and explicitly best effort

Add a typed `resolveArrival` metadata-only reader and fixed AppleScript handler.
The hint's Message-ID narrows a query, but a successful result must supply and
validate actual account ID, mailbox path, local ID, RFC ID, sender, subject and
available sent/received dates. Extract full ordinary metadata and attachment
names/sizes through the same metadata path used today, without content access.

Candidate scope: prioritize verified previously observed inbox mailboxes and
cached mailbox/account hints, using recipient matches only as scheduling hints.
Identify actual inbox membership using supported Mail objects during inventory;
never depend on localized display-name guessing. The first implementation does
not fan out over the entire archive per event. Missing inventory or a new/rule-moved
destination leaves the hint for reconciliation. Never assume a positional prefix
is newest mail without evidence from the source.

Each arrival metadata slice snapshots at most 16 hints and may dispatch **at most
two targeted mailbox lookup operations total**, not two per hint. Each lookup is
scoped to one mailbox and one Message-ID, bounded in response size, using existing
45s worker deadline/recovery. Budget exhaustion yields the remaining hints; it
does not launch more workers or a full scan. Persist FIFO sequence and next-eligible
retry time. Claim the oldest eligible hint, advance the durable cursor after every
attempt, and skip deferred/ineligible hints so the first sixteen cannot starve
later arrivals. A predicate may still be expensive
inside Mail; the feasibility check below must measure this before release.

No match before the message is visible is not deletion. Persist retry eligibility
(first retry after 10s, then 60s; at most three attempted lookups per hint before
reconciliation-only). These are failure/visibility retries, not normal request
rate limits. On a timeout stop arrival admission for the existing shared recovery
period. Missing/malformed ID, multiple indistinguishable candidates, changed
identity, or absent mailbox remains explicitly unresolved. Do not select the first
ambiguous match or fetch its body. Reconciliation can later match staged hints to
confirmed metadata, preserving all distinct canonical mailbox memberships.

The first release does not expose unlocated hints as ordinary search hits, since
existing search assumes real mailbox membership. Settings reports them as pending
arrivals. Near-arrival content availability is best effort, not guaranteed for all
rule destinations or malformed mail. Gate the implementation on useful bounded
lookup behavior rather than hiding this limitation.

### 3. Scheduling and metadata-first semantics

Refactor the coordinator to expose safe checkpoints between metadata batches,
not only at the end of a whole mailbox. One coordinator owns scheduling; independent
arrival/background task groups must not race the same mailbox or body claim.

- While initial metadata backfill is active, stage arrivals locally and give their
  bounded metadata slices a turn between ordinary metadata batches. Store resolved
  metadata immediately, but hold their bodies behind the initial global barrier.
- During a daily/reconciliation metadata phase, arrival work is metadata too and
  may receive a bounded slice; it cannot change the active round's snapshot/counts.
- During content, finish the currently active operations, checkpoint content,
  run one finite arrival metadata slice, then allow up to ten ready body operations
  before another arrival slice. Fewer if fewer are ready. If full reconciliation
  is due, start it at the next body-batch boundary instead of another arrival-only
  cycle. Once its metadata snapshot starts, suspend ALL new body reads until that
  entire finite metadata phase finishes or participants are explicitly deferred.
  Between arrival slices during that phase, give at least one ordinary metadata
  batch a turn. An ordinary batch is NOT a completed metadata phase. No body and
  metadata phase run concurrently merely because two slots exist.
- New hints arriving during a slice wait for the next snapshot. A failing hint
  cannot hold a phase open. Pausing drains/cancels current workers and saves both
  arrival and reconciliation progress; local hints may continue to accumulate.
- No overlapping full reconciliation rounds. Current round totals remain frozen.
  Arrival progress is a separate count rather than inflating the main progress bar.

This interpretation deliberately preserves metadata-before-body **per finite
phase**, not 'all arrivals that might ever appear must finish before any body'.
The latter would make sustained arrivals starve body indexing indefinitely.

Keep the current two-pass identity reconciliation algorithm for source absence.
Arrival upserts must not overwrite an existing message's reconciliation generation,
insert scan observations, clear unrelated mailbox errors, or advance checkpoints.
Add a separate arrival metadata upsert rather than reusing ingest unchanged.
Confirmed source presence may clear that message's stale missing-source status.

Schema 4 adds receipt/staged-hint and finite arrival-batch/job tables without
resetting schema-3 scan or round state. Store origin/phase and global per-message
body ownership so the same message cannot be claimed by an arrival and a normal
round. Implement one transactional body-claim path across both sources, with
saveBody completing all corresponding job references atomically. Replays of
available bodies become done without another Mail read. Retry-ineligible, empty,
unavailable or source-missing bodies are consistently deferred across references;
a repeated hint cannot reset attempts/retry dates or re-enroll them prematurely.
Recover active claims on
restart only after prior workers are gone. Pending/unresolved hints remain durable.

### 4. Periodic reconciliation and availability

Proposed default: full reconciliation due every **30 minutes after completion**,
with overdue work resumed once Vorkurs runs. Here completion means completion of
the finite reconciliation attempt, even if some participants were deferred; it is
not a claim of full coverage. Persist lastAttemptCompleted separately from
lastSuccessfulReconciliation. A deferred attempt advances its next scheduled
attempt by 30 minutes but does not advance the successful-coverage timestamp.

New reconciliation attempts run both bounded identity passes within their metadata
phase, before enrolling bodies; do not add a 30-minute sleep between those passes.
Keep their finite participant sets and bounds, defer unstable/failing participants,
and do not restart either pass endlessly within an attempt. Preserve an already
running schema-3 round's saved phase on upgrade, then apply this ordering to new
attempts. Continue unfinished work at existing scheduler opportunities. Inventory at the beginning
of a reconciliation round, not as a separate five-minute Mail workload. Keep
periodic reconciliation even after successful callbacks.

Persist last successful full reconciliation and next due time. Reboot/sleep causes
one overdue continuation, not a burst of missed timer jobs. Failed participants
remain incomplete coverage while the finite attempt can conclude. Within an
unfinished attempt use existing recovery then explicit deferral rather than an
instant or unbounded retry loop.
Initial backfill can take longer than the interval: show that honestly. Moves,
read/flag changes, deletions, missed callbacks and new/rule destinations are
reconciled here. Existing cached body content is retained and successful bodies
are not reread merely because reconciliation runs.

No callback means either no mail or no delivery signal; it is not proof of disabled
extension. Do not automatically switch to high-frequency Mail polling based on
silence. Periodic reconciliation is the always-on fallback. If the feasibility
check shows poor arrival coverage, report it before changing this cadence.

### 5. Settings, status and operation

Keep native controls and the existing single Pause/Resume and Start/Stop actions.
Add a compact 'New mail arrivals' section with:

- Extension bundled/version and App Group availability, reported separately.
- Setup instructions for Mail > Settings > Extensions; user enables it there.
- Last callback observed, pending/unresolved arrivals, overflow/storage errors.
- Last successful reconciliation, next due/overdue state, active phase.

Do not label last callback as 'enabled' or 'healthy delivery'. Do not invoke reload
APIs as an enablement test. Paused status says 'Arrivals queued; sync paused'. When
host is quit the extension queues within its limits but does not reopen Vorkurs.
Disable the extension in Mail settings to stop even passive arrival capture.

Expose the same factual arrival/reconciliation fields in vorkurs_status. Update
operation/coverage docs to explain metadata-first phases, recovery, best-effort
arrival lookup, and separate initial/reconciliation completeness. No new MCP write
tool, credentials, permissions on existing clients, or duplicate lifecycle button.

### Files and interfaces

| Area | Planned files |
| --- | --- |
| Extension | New Vorkurs/MailArrivalExtension/{MailExtension.swift,ArrivalHandler.swift,Info.plist,MailArrivalExtension.entitlements} |
| Shared inbox | New Packages/VorkursCore/Sources/VorkursArrivalInbox/{ArrivalEnvelope.swift,ArrivalInbox.swift}; package product/target in Package.swift |
| Packaging | Vorkurs.xcodeproj/project.pbxproj, shared app scheme as needed, Vorkurs/Resources/Vorkurs.entitlements; scripts/build.sh and package.sh only as needed for nested signing verification |
| Source bridge | Core Mail/{MailAutomation.swift,Mail.applescript,MailAutomationPolicy.swift}; Vorkurs/MailWorker/MailWorkerMain.swift whitelist; Models.swift |
| Durable scheduling | Core Archive/{ArchiveStore.swift,SyncRounds.swift,Checkpoints.swift,IngestCoordinator.swift}; new ArrivalSync.swift; body claim/save paths |
| UI/status | Vorkurs/App/VorkursApp.swift; Core MCP/ToolService.swift; status models |
| Verification | Tests/VorkursArrivalInboxTests (new), VorkursCoreTests arrival/coordinator/migration fixtures; docs/{operation,verification,ui-review}.md; skills/vorkurs/references/coverage.md if that source describes scheduling |

Proposed typed resolver boundary:

```swift
enum ArrivalResolution: Sendable {
    case confirmed(mailbox: MailboxInfo, metadata: MailMetadata)
    case notVisibleYet
    case ambiguous
    case unavailable
}
// Executed through the SAME MailAutomation instance and worker client.
func resolveArrival(_ hint: ArrivalHint, in mailbox: MailboxInfo) async throws -> ArrivalResolution
```

### Ordered implementation checklist after approval

- [x] D1 — Feasibility gate: build/sign a minimal bundled metadata-only handler and
  shared inbox; verify actual App Group access and extension registration. With
  user-enabled extension, observe one naturally arriving or user-sent uniquely
  identifiable test message. Measure callback latency, visibility delay and scoped
  identity lookup with zero body reads. Verify actual inbox identification. Stop
  and report if reliable bounded identity resolution is infeasible; do not add
  broad searches/private Mail DB access/extra workers to make the test pass.
- [x] D2 — Implement bounded, versioned App Group inbox and commit-before-ack host
  staging. Verify concurrent callbacks, duplicates, host closed, lock contention,
  oversized/corrupt records, full disk, quota/age expiry, schema skew, extension
  termination and crashes on both sides of the acknowledgment boundary.
- [x] D3 — Add schema-4 durable arrival state and metadata-only locator resolution.
  Verify missing/reused IDs, cross-account copies, no guessed membership,
  before-visibility retries, rule-moved/new mailboxes, timeout/no tight loop,
  arrival upserts preserving reconciliation generations and existing cached bodies.
- [x] D4 — Integrate finite arrival phases into one coordinator and one global
  two-slot Mail client. Verify initial barrier, metadata/content separation,
  continuous-arrival fairness, reconciliation opportunities, global body ownership,
  MCP contention/exclusive compose, pause/drain/restart and one-worker fallback.
- [x] D5 — Replace redundant inventory polling with persisted 30-minute full
  reconciliation scheduling. Test fake-clock due/overdue behavior, sleep/restart,
  unfinished two-pass scans, absent extension, missed callbacks, flags/moves and
  existing source-missing protections. No real mail mutation to exercise fixtures.
- [ ] D6 — Add factual Settings/MCP status; retain single lifecycle controls.
  Verify paused, never-observed, backlog, overflow, storage failure, reconciling and
  extension setup states, keyboard/VoiceOver labels and native progress rendering.
- [x] D7 — Full fixtures, AppleScript compilation, extension/app build, nested
  signing/App Group entitlement verification and independent review. Document
  evidence and limitations. Back up archive before schema upgrade; preserve old
  app. Do not downgrade against a schema-4 archive without a deliberate restore.
- [ ] D8 — Install paused. User enables extension in Mail. Stage one controlled
  arrival with zero body read; resume to confirm metadata then one body, followed
  by a bounded two-minute mixed arrival/reconciliation trial with automatic pause.
  Verify at most two workers, no attachment downloads, durable restart and Mail
  responsiveness. Resume normal work only after responsiveness confirmation.

### Acceptance and stop conditions

Fixtures must show no body is read before its metadata phase finishes, no duplicate
body owner, no canonical identity invented from a callback, and no lost committed
hint across restart. The callback remains independent of host/service availability.
Native acceptance must demonstrate useful arrival resolution on this Mac, not merely
that an .appex builds. No unattended test mail is sent; use an ordinary natural
arrival or a message the user chooses to send. Read/flag/move/delete behavior is
fixture-tested unless the user supplies a disposable live test scope.

Manual extension enablement is an OS-controlled setup step, not a reason to require
another design approval after the plan is approved. If signing, enablement, tool
access or identity feasibility blocks a step, finish independent checks, report the
specific blocker and leave the installed app's existing reconciliation usable.

Review note: Oracle reviewed Amendment D read-only. The final draft clarifies the
full reconciliation metadata barrier, attempt-versus-success timestamps, persisted
FIFO/retry eligibility, and shared deferral of duplicate body references. No
implementation or live Mail experiment was performed during planning.

D1 progress: minimal signed extension/inbox/probe built and installed paused;
50 tests pass and host App Group access/extension registration are verified.
User enablement and a live arrival remain pending. D1 is deliberately unchecked.
See docs/verification.md for evidence and rollback locations.


Implementation/acceptance note (2026-12-10): D2–D5 verified by 63 fixtures and
installed paused. D6 implementation and MCP status are complete; native visual
and VoiceOver acceptance remains open because CUA could not inspect the menu-only
app. D7 tests/build/signing/backup/review are complete with physical disk/power-loss
limitations documented in docs/verification.md. D8 was stopped early after the
user reported slow Mail; one worker is configured and indexing remains paused.
Do not treat this trial as successful or resume unattended indexing until a
bounded fallback trial and responsiveness confirmation. The initial metadata
barrier remains intact, so live body acceptance awaits that phase's completion.

Fallback acceptance update: the one-worker 120-second trial passed responsiveness
with user confirmation and stopped automatically. Peak one worker, zero afterward;
36 metadata records processed, no body reads. Installed build remains paused with
one worker saved. D8 remains partial only for live arrival-body verification behind
the unfinished initial metadata barrier; D6 visual/VoiceOver verification remains
open. See docs/verification.md for evidence and unresolved arrival-match counts.

## Amendment E — Edit existing MCP client access

**Status: implemented and installed. E1–E5 complete; native visual checks were unavailable and are documented in docs/verification.md. Sync is running with one worker; credentials preserved.**
Research was reviewed and accepted on 2026-12-10. This amendment covers only
editing existing MCP clients and applying their current permissions correctly.
The user has resumed sync; preserve that running preference and the installed
one-worker limit. Prior Amendment D acceptance notes remain historical; they do
not instruct this change to pause normal indexing indefinitely.

### User-visible result

Settings → Connections gives each existing client an **Edit…** action beside
Revoke. The native sheet contains Name, Allow writes, Cancel, and Save. Saving can
upgrade a reader to writer, downgrade a writer to reader, or rename the client.
The existing credential remains valid: no replacement token and no MCP setup
recopy are required. Installation itself changes no client's access.

The sheet explains the actual write scope: creating Mail drafts, preparing sends,
and creating/updating Calendar events. Sending email still requires Vorkurs's
existing local approval. It also explains that changing access disconnects this
client's sessions; reconnect using the same credential if the MCP client does not
automatically reconnect. Name-only edits do not disconnect sessions.

### E1 — Update credentials without changing identity

File: `Packages/VorkursCore/Sources/VorkursCore/Security/CredentialStore.swift`.

Add a current-record lookup by stable principal ID and a synchronous actor-isolated
update method. The method rejects an unknown/revoked ID, validates a nonblank
trimmed name of at most 100 characters, and changes only `name` and `canWrite`.
Keep the existing Keychain service, item, encoding, UUID and token hash. No Keychain
migration, credential rotation, token exposure, or new public MCP tool is needed.

Illustrative implementation boundary:

```swift
public func client(id: String) -> ClientCredential? {
    clients.first { $0.id == id }
}

/// Returns whether permission changed; callers use that to invalidate sessions.
@discardableResult
public func update(id: String, name: String, canWrite: Bool) throws -> Bool {
    guard let index = clients.firstIndex(where: { $0.id == id }) else {
        throw VorkursError.message("This client no longer exists.")
    }
    let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !normalized.isEmpty, normalized.count <= 100 else {
        throw VorkursError.message("Use a name between 1 and 100 characters.")
    }
    let prior = clients[index]
    clients[index].name = normalized
    clients[index].canWrite = canWrite
    do { try save() }
    catch { clients[index] = prior; throw error }
    return prior.canWrite != canWrite
}
```

No suspension occurs between mutation, persistence and rollback. A failed save
leaves authentication behavior unchanged. The update result comes from the actual
stored record, not a possibly stale UI snapshot.

### E2 — Use current permissions at operation admission

File: `Packages/VorkursCore/Sources/VorkursCore/MCP/HTTPServer.swift`.

Replace the session CallTool closure's captured `ClientCredential` with its stable
principal ID. Keep bearer authentication on every HTTP request and the existing
session/principal binding checks. Resolve the current credential inside the
registered operation Task immediately before invoking the tool handler. Register
the Task in `operations` without an intervening await, so principal invalidation
can cancel it while credential lookup is suspended.

Illustrative operation boundary (adapt to existing method signatures):

```swift
let task = Task {
    try Task.checkCancellation()
    guard let current = await credentials.client(id: principalID) else {
        throw MCPError.invalidRequest("Credential revoked")
    }
    try Task.checkCancellation()
    // Recheck accepting, lifecycle, and this session's principal after the await.
    try await self.validateAdmission(session: session, principal: principalID,
                                     lifecycle: admittedLifecycle)
    try Task.checkCancellation()
    return try await handler(name, arguments, current)
}
operations[key] = Operation(session: session, task: task)
```

Keep `ToolService`'s existing write guard as the authorization decision for the
current credential. Avoid a second tool-permission catalog or parallel security
policy. No write permission means no invocation of fake or real Mail/Calendar
mutation providers.

After a successful permission edit, the host invalidates that principal's sessions
using the existing cancel/disconnect/drain path. Rename-only edits skip invalidation.
Do not invalidate or announce success if persistence fails. Other principals remain
connected. A concurrently created session must still use current credentials at
operation admission, even if it is outside invalidation's session snapshot.

**Permission boundary:** the current credential lookup is the authorization snapshot
for a newly admitted operation. A change does not retroactively undo an already
admitted external write. Session invalidation attempts to cancel/drain such work;
existing send/draft/Calendar uncertainty and idempotency behavior remains intact.
Do not claim cancellation proves an external action did not happen.

### E3 — Native client editor and lifecycle coordination

File: `Vorkurs/App/VorkursApp.swift`.

- Add a small draft value containing only ID, name and permission, plus original
  editable values for change detection. Do not copy/display the token hash in the
  editor and do not provide a credential reveal action.
- Present a native SwiftUI sheet from each row's Edit… button. Seed the draft once
  from the chosen client; the existing periodic list refresh must not overwrite
  in-progress edits. Name validation is visible inline.
- Use Save as the default keyboard action and Cancel/Escape as the cancel action.
  Save is disabled for invalid or unchanged values; controls show a saving state.
  A save failure leaves the editor and draft open with an inline error.
- Serialize Edit/Save/Revoke for the same client with one shared busy key, replacing
  the separate revoke-only guard for that row. Prevent dismissal while saving.
  Do not block unrelated clients or stop indexing to edit credentials.
- Save calls `credentials.update`, then invalidates sessions only if its returned
  flag says permission changed, refreshes the list, and dismisses after completion.
  A revoked client encountered during Save produces the store's missing-client error;
  it must never be recreated automatically.
- Keep existing Create credential, Copy credential and Revoke behavior. Retain the
  single Start/Stop and Pause/Resume controls, Settings app-switcher behavior,
  one-worker setting, and metadata-first sync.

### E4 — Focused verification and independent review

Files:

- New `Packages/VorkursCore/Tests/VorkursCoreTests/CredentialStoreTests.swift`.
- `Packages/VorkursCore/Tests/VorkursCoreTests/TransportTests.swift`.
- `Packages/VorkursCore/Tests/VorkursCoreTests/ToolServiceTests.swift` as needed for
  integrated fake-provider authorization coverage.

Test the behavior rather than mirroring the setters:

1. Rename, grant and remove write permission; the original bearer token still
   authenticates, stable ID/hash match, and other client records remain unchanged.
2. Unknown/revoked IDs and invalid names fail without insertion or mutation.
3. Force persistence failure and prove both metadata and authorization roll back.
   Add only a narrow internal persistence test seam if needed; production still
   uses Keychain. Use temporary serialized fixture storage to verify save/reload
   without touching real user credentials.
4. Initialize a read-only session, change its stored permission, and verify a later
   operation observes the grant even without UI invalidation. Repeat writer → reader;
   a fake mutation must be denied. This catches the existing stale-session capture.
5. Exercise the normal save/invalidate/reconnect sequence with the unchanged token.
   Old sessions close, the reconnected session gets current access, and another
   principal's session remains usable.
6. Deterministically suspend a fixture operation before handler admission, invalidate
   its principal, release it, and verify cancellation prevents the fake mutation.
   Use synchronization fixtures, not timing sleeps, to test this race.
7. Existing send approval, operation idempotency, revocation, session isolation and
   server shutdown tests continue passing. Never send live test mail or modify live
   Calendar events merely to exercise the permission toggle.

Have Oracle review the final credential-update/admission/invalidation changes
read-only, focusing on stale permissions, actor reentrancy, rollback and cancellation.
Resolve findings within this amendment before release.

### E5 — Build, install, and native acceptance

Files: `docs/operation.md`, `docs/verification.md`; application/package files above.

Run targeted tests, then the full Swift package suite and the signed app build.
Verify nested signatures. Document editor behavior, reconnect expectations and the
in-flight-operation boundary. This change needs no archive migration.

For installation, retain the previous app and gracefully stop the current host so
workers drain/checkpoint. Install the tested build and relaunch with the user's
existing sync-enabled preference and one-worker setting. Do not launch diagnostic
trial flags or reset indexing. Do not restart Mail unless the build actually changes
its extension; this amendment does not require extension changes.

Native acceptance: open the Connections editor, check its initial values, keyboard
navigation, Save validation and Cancel behavior, and ensure the list refresh does
not overwrite a draft. Do not alter any existing client's actual write access
without the user selecting that client and saving the change. Automated permission
transitions use isolated fixtures. If computer-use access prevents a native check,
record precisely what remains unverified rather than claiming visual acceptance.

### Trade-offs and exclusions

- Stable credentials avoid reconfiguring MCP connections. Explicit session
  invalidation may require reconnecting after permission changes; it gives stronger
  cancellation behavior than simply leaving old operations running.
- Keep the existing coarse read/write capability. Per-tool scopes, credential
  expiry/rotation, a new audit-log subsystem, and remote permission administration
  are outside this request.
- Name validation applies to editing; do not broaden this change into unrelated
  credential creation or UI refactors.
- Enabling the feature does not grant write access to any client. Local send approval
  is still separate from the client's write capability.

### Ordered implementation checklist after approval

- [x] E1 — Add rollback-safe existing-client update/current lookup and isolated
  credential persistence/identity tests.
- [x] E2 — Refresh credentials inside registered operations; preserve lifecycle and
  cancellation checks; verify both permission transitions on existing sessions.
- [x] E3 — Add native Edit sheet and shared per-client Save/Revoke exclusion; wire
  persistence-before-invalidation and error-preserving UI behavior.
- [x] E4 — Complete cancellation/reconnect/isolation/fake-mutation tests and
  independent security review; run the full package test suite.
- [x] E5 — Build/sign, document, install preserving resumed sync and one worker,
  and perform available native checks without granting live access automatically.

**Approval boundary:** this amendment is a plan only. No application code,
Keychain access records, live client permissions, or sync state is changed by
preparing it. Begin implementation only after explicit approval of Amendment E.

Plan review: Oracle reviewed Amendment E read-only and found no blockers. Preserve
the registered-task ordering and cancellation checks after credential lookup and
lifecycle validation, immediately before invoking the tool handler. This review
does not substitute for the user's implementation approval.


Amendment E completion evidence: 68 tests passed, signed build and nested signature
verification passed, and independent Oracle review found no blockers. The installed
build accepted the existing MCP credential and resumed metadata progress with one
worker. No live client permissions were changed. CUA could not acquire the menu-only
app after restart, so native editor visual/keyboard/Cancel checks remain unverified
as allowed by E5's explicit tooling-limitation condition. See docs/verification.md.

## Amendment F — Indexing diagnostics and Settings activation

Date: 2026-12-10. Status: proposed; awaiting explicit approval. Research: the
2026-12-10 detailed indexing failures section and Settings addendum in research.md.

### Outcome and constraints

Future indexing failures retain their actual error details, occurrence time and
attempt context, including which mailbox and batch failed. Recent failures are
readable through authenticated MCP status without issuing Mail requests. Clicking
Settings or Command-comma brings the same Settings window forward, restoring it
from minimization and retaining any attached editor and unsaved draft.

Keep sync running with one worker during development and tests. Do not retry the
five deferred mailboxes manually, reset indexing, change timeout/retry policies,
rotate credentials or alter permissions. Installation needs one brief graceful
host restart; restore normal enabled sync with one worker immediately afterward.
No Mail restart or MailKit extension changes are intended.

### F1 — Carry detailed worker errors without changing control flow

Files: `Vorkurs/MailWorker/MailWorkerMain.swift`,
`Packages/VorkursCore/Sources/VorkursCore/Mail/MailWire.swift`,
`Packages/VorkursCore/Sources/VorkursCore/Mail/MailWorkerClient.swift`.

Extend MailReply with an optional structured detail field; preserve errorCode and
old numeric-only decoding. Capture AppleScript error message, brief message,
compile/execute stage, and source range when supplied. Capture Swift error domain,
code and bounded description for worker setup/decoding failures. Do not dump the
error dictionary, script source, request parameters or arbitrary stderr.

Illustrative wire shape (names may follow existing Swift conventions):

```swift
struct MailErrorDetail: Codable, Sendable {
    var stage: String
    var message: String?
    var briefMessage: String?
    var rangeLocation: Int?
    var rangeLength: Int?
}
struct MailReply: Codable, Sendable {
    let value: MailValue?
    let errorCode: Int?
    var errorDetail: MailErrorDetail? = nil
}
```

Enrich MailWorkerFailure while retaining recognizable failure kinds, isTimeout and
isNotStarted semantics. Attach operation name, UTC failure time, dispatched elapsed
milliseconds and deadline to failures in the client. Measure elapsed time using
system uptime, not wall-clock subtraction. Admission failures have no dispatched
duration and are labeled not-started. Preserve CancellationError as cancellation.
Capture launch, process-exit, malformed-reply and response-limit failures too.
Do not wrap errors in a way that bypasses scheduler recovery or coordinator checks.
Read timeout summaries must not warn about interrupted writes; preserve the
uncertain-write warning for compose failures.

Bound each diagnostic message to 2,048 characters and the full encoded event to
16 KiB, visibly marking truncation. Text is plain data. Never copy input arguments,
subjects, bodies, recipients, tokens or script source into diagnostic context.
AppleScript descriptions can themselves quote Mail data; do not promise complete
redaction. Keep those bounded details local to the already protected archive and
its authenticated read-only diagnostic response, not public logs.

### F2 — Persist bounded failure history and attempt context

Files: `Archive/ArchiveStore.swift`, new `Archive/Diagnostics.swift`,
`Archive/IngestCoordinator.swift`, `Archive/Checkpoints.swift`, and where needed
`Archive/SyncRounds.swift` under the VorkursCore source directory.

Add schema version 5, transactionally creating a diagnostics table and index;
existing rows, checkpoints, claims, rounds, cached bodies and arrival records stay
unchanged. Retain the latest 1,000 failure/warning events by insertion ID. Record
an immutable event at the point context is available, once per failure, rather than
again in each enclosing catch. Do not log successful operations or routine pauses.

```sql
CREATE TABLE indexing_diagnostics(
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  occurred_at REAL NOT NULL,
  mailbox_id TEXT,
  operation TEXT NOT NULL,
  detail TEXT NOT NULL
);
CREATE INDEX indexing_diagnostics_mailbox
  ON indexing_diagnostics(mailbox_id,id);
```

The JSON detail has a version, failure category/code/stage/messages, optional
account ID and mailbox path, attempt offset/requested count/pass/bound, optional
local message ID for body failures, timing and outcome. Metadata context is captured
BEFORE reducing a timed-out batch size. Include source-change reconciliation
warnings as well as thrown metadata failures, body failures, arrival lookup failures
and inventory/source-refresh failures. For missing context use null, never guesses.
Distinguish a changed-source warning from worker failure and record relevant observed
versus expected counts when available.

Retain current per-mailbox/per-round error strings and counters for compatibility.
Historical events survive successful reads and round resets; they are not evidence
that a mailbox is still failing. Existing six errors have unknown occurrence times:
do not fabricate historical events during migration. The status response labels
these existing current errors as legacy/unknown-time if no new event exists.

Diagnostic recording is a separate best-effort local transaction after the relevant
failure context has been captured. Failure to write diagnostics must not replace
the original error or change success/failure/retry decisions. Maintain one bounded
in-memory diagnostics-write warning and a dropped-event count in the coordinator,
exposed in status; clear the warning after a successful write, retaining the count
for this app session. Do not recursively log logging failures. Test this path using
an isolated fault-injection seam. Normal archive state writes keep their existing
error behavior.

### F3 — Make diagnostics accessible through status

Files: `Archive/Diagnostics.swift`, `MCP/ToolService.swift`,
`MCP/ToolCatalog.swift` if its status description needs clarification,
`docs/operation.md`.

Add a diagnostics object to vorkurs_status containing the latest 10 events, retained
count, truncation/limit information, and diagnostics-write health. Include a bounded
list of current mailbox errors (maximum 20, with total count), explicitly separate
from history; these rows include mailbox/account identification and current round
state. Times in the external response use UTC ISO-8601; storage uses Unix seconds.
A stable insertion ID orders events if wall time moves backward. Keep existing
status fields unchanged. Read only SQLite and in-memory state, never Mail.

No new tool, permission scope, Settings diagnostics screen, export flow, full-text
log indexing or retry controls are required for this request. Document that old
failures cannot acquire lost details retroactively and that retention is bounded.

### F4 — Reliably bring Settings forward

File: `Vorkurs/App/VorkursApp.swift`.

Use the existing SettingsWindowPresence bridge to register the actual Settings
NSWindow weakly with a small main-actor presenter. Clear only the matching window
on actual close; do not clear it when focus changes or it is minimized. Do not
replace SwiftUI's window delegate, search by title, or choose an arbitrary app window.
Both Settings menu and keyboard shortcut call one action:

```swift
// Conceptual order for an existing Settings window:
NSApplication.shared.setActivationPolicy(.regular)
if window.isMiniaturized { window.deminiaturize(nil) }
NSApplication.shared.activate()
window.makeKeyAndOrderFront(nil)
```

If no registered open window exists, request the single SwiftUI window with id
settings and fulfill a pending presentation request when the bridge attaches.
SwiftUI may retain the view/window after close without reattaching the bridge;
re-register on the matching window-open/key notification as well, so reopen does
not depend only on viewDidMoveToWindow. Clear pending requests on fulfilled
presentation or close. Repeated invocations must be idempotent and must not create
duplicates or reset view state. An attached credential sheet remains attached and retains focus/draft;
if needed, explicitly make that sheet key after ordering the parent forward.
Preserve the current regular/accessory policy transition on actual open/close and
leave minimized Settings visible in Dock/Cmd-Tab. Do not introduce always-on-top
window levels, global observers or forced movement between Spaces.

### F5 — Verification and installation

Files: `Packages/VorkursCore/Tests/VorkursCoreTests/MailWorkerTests.swift`, new
`DiagnosticsTests.swift`, existing ingestion/migration/tool-service tests as needed,
`docs/verification.md`, `docs/operation.md`.

Required checks:

1. Old/new worker replies decode; exact code/details survive a fake worker; detail
   truncation is bounded. Verify timeouts, admission, launch, malformed replies and
   process exits keep their original classification. Cancellation stays cancellation.
2. Fixture metadata timeout retains the actual attempted batch and offset, halves
   only the future batch, records one event, and preserves normal deferral/recovery.
   Cover body, arrival and source-change failures without real Mail operations.
3. Schema-4 fixture migration preserves active indexing/arrival data. Events survive
   reopening, retries, successful ingestion and new rounds. Verify latest-1,000
   retention, stable ordering, timestamp serialization and legacy unknown-time rows.
4. Inject a diagnostics-storage failure and prove original indexing behavior remains
   intact and status reports logging degradation without recursive events.
5. Status fixture verifies bounded history/current-error lists and no Mail provider
   calls. Existing one-worker scheduling, queue, cancellation and authorization tests
   must still pass. Run the full package suite and signed app build.
6. Native Settings acceptance: closed → open; behind another app → front; minimized
   → restored; repeated Settings/Command-comma → one window; open credential sheet
   → same draft; close → accessory policy. Do not save live credential changes for
   testing. Report any CUA/tooling limitation explicitly.
7. Before deployment verify nested signatures. Gracefully stop host, make a consistent
   SQLite backup with SQLite backup API (including WAL contents), retain previous app,
   install and launch normally. Do not change indexEnabled or mailWorkerLimit. Verify
   migration, same credential authentication, resumed metadata-first progress and
   one-worker setting. Do not provoke live timeouts to manufacture acceptance data.
   The one-time migration means rollback requires the matching old app AND database;
   never start an old app against schema 5. After any live sends, drafts or Calendar
   writes, restoring the old backup can discard operation-idempotency outcomes.
   Retain the current database, prevent writes during rollback, and reconcile its
   operations ledger before permitting writes after restoration; do not treat an
   old backup as automatically safe. Prefer fixing forward if ledger preservation
   cannot be verified. Document backup locations and checks.

### Trade-offs

A small additive schema migration gives durable queryable diagnostics instead of
unbounded logs, at the cost of coordinated app/database rollback. Bounded history
may evict older failures; it is a troubleshooting record, not an audit trail. Runtime
failures after installation gain detail; current old failures remain limited.
Scheduling, metadata-first order and one-worker throughput remain unchanged.

### Ordered checklist after approval

- [x] F1 — Extend worker error transport and typed failure context; fixture checks.
- [x] F2 — Add preserving schema-5 diagnostics storage and failure recording.
- [x] F3 — Expose bounded historical/current diagnostics and logging health in status.
- [x] F4 — Add shared Settings presenter and preserve window/sheet lifecycle.
- [x] F5 — Run focused/full tests and signed build; install with backup; verify
  credentials, resumed one-worker sync and available native Settings checks.

**Approval boundary:** this amendment is a plan only. No application code, live
archive, credentials, sync preferences or installed build has been changed. Begin
implementation only after explicit approval of Amendment F.

Amendment F Oracle review: clarified retained-window reopen handling and rollback
operation-ledger preservation. No other plan blockers reported. This review does
not replace user approval.

Amendment F completion — 2026-12-10: implemented and installed following explicit
approval. 72 core tests plus 4 arrival-inbox tests passed; signed build and nested
signature verification passed. Oracle implementation review found no material
blockers. Diagnostics-write health lives in ArchiveStore, the owner of the writes,
and is exposed by status; this preserves the planned behavior with less coupling.
Migration to schema 5 retained all prior messages, cached body content and operation
records. Existing MCP credentials authenticated and enabled sync resumed with one
worker. Native Settings acceptance remains unverified: CUA could not acquire the
menu-only app after restart (timeoutReached). Code/build review covered retained
window reopening and attached sheets; no native visual result is claimed. See
verification.md for evidence and backup paths.

## Amendment G — Notes, Things, Reminders and the Vorkurs control window

Date: 2026-12-10. Status: **APPROVED — implementation in progress**.
The user explicitly approved Amendment G, including the icon updates. Its stated
feasibility gates, disposable-fixture boundaries and icon-selection checkpoint
remain in effect. The user selected Orbit for the menu glyph and app icon and
approved uniquely named private iCloud fixtures for Reminders and Notes after
the signed fixture found no suitable local destinations.

Research: [integration findings](research.md#apple-notes-and-things-3--research-2026-12-10),
[Reminders](research.md#apple-reminders--additional-research-2026-12-10), and
[UI/UX research](docs/ui-research.md). The design concept establishes direction,
not an implementation specification or evidence of real capabilities.

### Outcome and decisions

Vorkurs becomes a native management surface for Dot's macOS capabilities: what
Dot can access, which integrations work, what needs attention and what happened.
Retain the existing Mail archive, Calendar tools, private endpoint, credentials,
Mail send approval and index scheduling. Add Notes, Things 3 and Reminders, with
independent client grants and an integration-centered native UI.

| Area | Decision |
| --- | --- |
| Notes / Things | One new signed helper, fixed public AppleScript handlers, separate per-app queues |
| Reminders | Dedicated EventKit provider and event-store ownership in the native app |
| Permissions | Off / Read / Read & write per integration; separate Mail-send grant; server-enforced |
| Existing clients | Preserve existing Mail/Calendar rights and tokens; new integrations Off |
| Dot | Normal named client; no hardcoded privileged identity or implicit access |
| Notes edits | Fixture-gated text-note support; no promise of lossless arbitrary rich-note editing |
| Search | On-demand scoped reads with explicit bounds and incomplete coverage; no new full archive |
| UI | Native sidebar management window, compact menu, separate Settings |
| Visual style | Existing Vorkurs identity, native controls, restrained original color/art inspired by reviewed references |
| Writes | Durable operation keys, current permissions, optimistic versions, explicit uncertain outcomes |

Do not add synchronization between task apps, arbitrary AppleScript tools,
private-database access, a plugin marketplace, new integrations beyond these
five, or a duplicate content-management UI. Existing Calendar behavior is outside
this amendment except permission enforcement, status projection and UI placement.

### G1 — Feasibility and content-preservation gate

**Files:** new `docs/integration-fixtures.md`; temporary fixture harnesses under
`work/integration-fixtures/`; later production helper files in G4. Do not retain
personal content or auth tokens in fixture output.

After plan approval, first create a minimal signed helper slice using the exact
eventual bundle/signing identity. Permission prompts must originate from the
real app/helper path. Readiness probes are bounded and foreground-initiated;
routine refresh never prompts or launches target apps.

Plan approval authorizes disposable test content only: a clearly named
`Vorkurs Integration Tests` Notes folder, Things project and Reminders list,
created in explicitly resolved local user-owned destinations. Existing content
with the same name is not disposable: create a unique suffix and record IDs.
No live Mail send is authorized. Shared/protected content is never a fixture.
Keep fixture IDs for review/cleanup; do not delete user data or empty any Trash.

Notes tests must exercise separately: create, append and replace; externally
created plain notes; title/first-line behavior; Unicode and escaping; blank
lines; tables; checklists; rich links/formatting; PDF/image attachments; external
editing and modification timestamps. Verify unsupported notes are rejected
without changing them. Compare visible content, plaintext, exported HTML and
attachment inventory; do not infer safety from an empty attachment list.

**Acceptance decision:** implement creation and reads regardless of whether
arbitrary editing proves safe. Enable append/replacement for Vorkurs-created
simple-text notes only when their current HTML/plaintext hash and modification
timestamp match the last verified managed snapshot, all protection/sharing checks
pass, and fixtures show the observations detect tested rich-content changes.
Any observed external modification makes that note ineligible for automatic
editing. Store hashes/version metadata, not a second archive of bodies.

Broader pre-existing text-note editing is a requested outcome, but requires a
reviewed follow-up to this gate: document the exact proven subset and residual
risks, then obtain approval before enabling it. This plan does **not** silently
substitute managed-note-only edits for unrestricted existing-note editing. If
native changes are invisible to all public observations, leave mutations disabled
for that class, mark this requirement blocked by API limitations, and continue
independent Things/Reminders/UI work. Do not mark the entire amendment complete
while this requested capability is unresolved without the user's accepted scope.

Things fixtures verify locale-independent built-in list IDs, create/update task
and project, scheduling/deadline clear/set, tags, containment, completion/reopen
and readback. Reminders fixtures verify authorization, floating/date-only/timed
dates, writable lists, complete/reopen and external-edit detection. Measure query
behavior before claiming search completeness or a safe maximum library size.

### G2 — Versioned client grants and migration

**Files:** `Security/CredentialStore.swift`; new `Security/AccessPolicy.swift`;
`CredentialStoreTests.swift`, `CredentialSessionTests.swift`; app model integration.
Paths in the core package are relative to
`Packages/VorkursCore/Sources/VorkursCore/` unless otherwise stated.

Use a versioned Keychain envelope, retaining the existing Keychain service/account,
client IDs, names and token hashes. Replace boolean policy evaluation with typed
integration grants. Illustrative target types:

```swift
enum IntegrationID: String, Codable, CaseIterable, Sendable {
    case mail, calendar, notes, things, reminders
}
enum AccessLevel: String, Codable, Sendable {
    case off, read, readWrite
}
struct ClientGrants: Codable, Sendable {
    var integrations: [IntegrationID: AccessLevel]
    var mailSend: Bool
}
struct CredentialEnvelope: Codable, Sendable {
    var formatVersion: Int // 2
    var clients: [ClientCredential]
}
```

Missing grants mean Off; unknown/malformed envelope versions fail closed. Decode
the legacy top-level array only through an explicit legacy path. Map legacy
`canWrite=false` to Mail/Calendar Read, `true` to Mail/Calendar Read & write plus
Mail send; all new apps Off. Mail send requires Mail Read & write as well as the
separate send grant and existing local approval. New clients default all Off;
the editor offers an explicit selection of desired grants.

Only a genuinely absent Keychain item means an empty credential store. Corrupt
bytes, unsupported formats and inaccessible Keychain are startup failures, never
grounds for silently resetting credentials. Publish migrated in-memory clients
only after their envelope has persisted successfully.

Persist migration once before accepting MCP traffic; do not keep a permissive
legacy `canWrite` field alongside v2. The envelope deliberately prevents old app
versions from decoding newly scoped credentials as their old permissive array.
Keychain updates remain one-item atomic writes with in-memory rollback on failure.
Do not export token hashes or old credentials to plaintext backup files.
If migration fails, show a local recovery error and keep MCP stopped.

Coordinate database and Keychain upgrades as independently retryable steps;
there is no cross-store transaction. A v2 credential envelope with schema 5, or
schema 6 with unmigrated legacy credentials, must recover safely on the next
startup without accepting traffic until both are validated. Never reset access
or recreate credentials as an error recovery shortcut.

Normalize and validate names consistently on create/edit (1–100 characters).
Saving grants preserves the token and invalidates affected sessions. Existing
pending send approvals are not authority after a send grant is removed. Recheck
current permission before send admission. Revocation cancels work not yet
dispatched; already accepted external writes remain potentially committed.

**Verification:** legacy readers/writers, stable tokens, unknown version,
malformed/missing grants, save failure rollback, restart after each migration
boundary, client edits, grant downgrade, and old-decoder rejection fixtures.

### G3 — Capability catalog, admission and privacy-safe status

**Files:** new `Integrations/IntegrationRegistry.swift`,
`Integrations/IntegrationStatus.swift`; `MCP/ToolCatalog.swift`, `ToolService.swift`,
`HTTPServer.swift`; transport/service tests.

Define one explicit requirement per tool; never derive authorization only from
MCP annotations or string prefixes. A registry maps tool name to integration,
read/write/send capability, advertised schema and effect semantics. Every tool
must have an entry; missing entries deny access.

```swift
enum Capability: Sendable { case read, write, sendMail }
enum ToolRequirement: Sendable {
    case integration(IntegrationID, Capability)
    case authenticatedProjectedStatus
    case ownedOperation
}
// Used by discovery and execution, with current credential state.
func permits(_ requirement: ToolRequirement, grants: ClientGrants) -> Bool
```

The snippet illustrates static requirements; owned-operation evaluation also
requires the fetched ledger record and principal. Status uses its explicit
projection branch. Operation lookup derives integration from the record; unknown
or unmapped operation kinds deny remote results. No placeholder integration or
unregistered bypass for cross-integration tools. Mail drafts require Mail write;
both `mail_prepare_send` and `mail_send` require the separate Mail-send grant.

`tools/list` consults current grants and enabled integrations. The HTTP server
currently captures an unfiltered catalog at initialization: replace that with
principal-aware selection. Keep the existing session invalidation strategy rather
than introducing listChanged notifications in this slice. Integration enablement
changes also invalidate affected sessions; reconnect sees the new catalog.

Invocation independently checks the same policy with current stored grants,
integration enablement and lifecycle/cancellation, even if the caller manually
names a hidden tool. Recheck after queued waits and immediately before external
dispatch. A grant revision/admission permit can bind validated work to the current
policy; queue cancellation must prevent stale-permit dispatch. This is a local
authorization boundary, not a rollback guarantee for in-flight source actions.

`vorkurs_status` remains universally discoverable but returns only basic server
availability and the caller's permitted integration summaries. Mail counts,
mailbox errors, paths, captured-arrival detail and other app metadata must not
leak to clients without that integration's read grant. Local UI may see aggregate
admin state. Readiness describes enabled state, OS authorization, last probe/time,
availability, limitations and coverage separately. No permission prompts occur
from status refresh or tool discovery.

Add `vorkurs_get_operation(operationID)` for reconciliation, restricted to the
owning principal **and its current integration Read or Read & write grant**. Old operation results
must not bypass later revocation. Full local Activity is not exposed as a general
remote audit API. On expired/revoked access, never return stored sensitive results.

Read-only integrations remain discoverable when consent is missing so Dot can
explain setup. Calls fail with actionable permission errors; they do not prompt.
An integration enabled locally does not grant any client access by itself.

### G4 — Native Notes/Things worker and operation outcomes

**Files:** new `Vorkurs/AutomationWorker/{AutomationWorkerMain.swift,Info.plist,
AutomationWorker.entitlements}`; new `Automation/{AutomationWire.swift,
AutomationWorkerClient.swift,AutomationPermission.swift,Notes.applescript,
Things.applescript}`; Xcode project; package resources; app Info.plist; worker tests.

Bundle `VorkursAutomationWorker` with ID
`dev.kalambet.apps.Vorkurs.AutomationWorker`, signed/embedded like the Mail worker.
One process handles one allowlisted operation targeting either Notes or Things;
fixed script source and typed descriptor arguments only. No shell, arbitrary
script/URL entry point, private properties or inbound listener. Run NSAppleScript
on the helper's main thread. The Mail helper and its indexing queue stay separate.

Use one active worker per target app, at most four pending requests per target,
15-second admission deadline and 30-second execution deadline initially. Reads
may fail with a narrower-query hint; mutations never automatically retry. Bound
request pipes to 1 MiB and response pipes to 4 MiB, reap children on timeout or
cancellation, and retain known item IDs if a multi-step write only partly succeeds.
These are transport/deadline bounds, not a claim that external app memory is capped.

Foreground consent checks target `com.apple.Notes` and
`com.culturedcode.ThingsMac` separately. Update purpose text for Mail/Notes/Things;
do not request consent at startup for integrations the user has not enabled.
Preserve actual signed identity when testing permission persistence.

**Operation persistence files:** `Archive/Operations.swift`, `ArchiveStore.swift`;
new `Archive/IntegrationSchema.swift`, `Archive/ManagedNotes.swift`,
`Archive/Activity.swift`; operation/migration tests.

Add schema **6** transactionally with a SQLite-consistent backup: operation
integration/error-code/known-ID metadata as needed; managed Notes hashes and
source timestamps; bounded activity records and client last-authenticated-use.
Preserve every existing operations row and Mail table. Legacy operation kinds
map explicitly to their integration; send/draft semantics remain compatible.

For all writes: verify current Vorkurs authorization and request shape/key, then
look up a prior operation and compare principal/kind/payload **before source
preflight**. An exact authorized replay returns its recorded outcome even if the
source version changed, the item was deleted or the native app is unavailable.
Test each replay case, including loss of native-app permission, independently of
the current Vorkurs-grant check; native permission loss must not redispatch a write.
Replays through a mutation tool still require its original write/send grant;
the explicit owned-operation lookup separately permits authorized reads.
For new operations only: preflight source; claim; recheck current grant/version
immediately before dispatch; perform change; read back; persist outcome.
Keep repeated exact requests idempotent and reject reused IDs
with changed payload/principal/kind. Definite rejection is `rejected`, successful
readback `completed`, potentially applied/partial/lost-result writes `uncertain`.
Preserve known IDs and safe reconciliation instructions. A persistence failure
after external success must never trigger redispatch. Recovery converts unfinished
claims to uncertain. Do not evict idempotency records with the activity retention.

A rejected outcome means definitely not dispatched. An AppleScript error alone
does not establish rejection because earlier commands may have changed data.
Persist known IDs as soon as a complete or partial worker reply makes them known;
a killed worker or crash before reply/persistence can still leave an unknown ID.
Document that window honestly; do not promise exactly-once source execution.

Expose stable machine error codes plus safe human messages. Redact note/task
content and tokens from errors/activity; do not copy raw AppleScript diagnostics
into remote responses. Keep actionable stage and code locally without contents.
Do not add new automatic rollback behavior for external changes.

### G5 — Notes tools

**Files:** new `Notes/{NotesModels.swift,NotesService.swift,NotesContentPolicy.swift}`;
Notes script handlers; tool catalog/service; Notes tests.

| Tool | Contract |
| --- | --- |
| `notes_list_accounts` | IDs/names/default folder; no bodies |
| `notes_list_folders` | Required accountID; optional parentFolderID; IDs/parent/shared status |
| `notes_search` | Required accountID, optional folderID/query; result limit 1–100, default 25; metadata/snippets and coverage |
| `notes_get_note` | ID, accountID, offset/limit; expectedVersion required for nonzero offsets; plaintext/version, attachment metadata, protection/sharing and edit eligibility |
| `notes_create_note` | operationID, explicit accountID/folderID, title and text; escaped minimal HTML; records managed snapshot |
| `notes_append_note` | operationID, ID/accountID, expectedVersion, text; preserves title; G1 eligibility required |
| `notes_update_note` | operationID, ID/accountID, expectedVersion, title and complete replacement text; G1 eligibility required |

Title is the first line generated by the adapter, not an independent arbitrary
native property. Reject ambiguous IDs/destinations; check shared ancestor folders
and password protection before retrieving bodies or editing. Protected notes
return metadata/unsupported-body state even if the user has unlocked them in Notes.
Shared notes may be read if exposed; shared writes remain unsupported.

Get pages default to 16,000 characters, max 64,000, with nextOffset and version;
subsequent pages must refer to the same version or require refetch. Mutations cap
total text at 100,000 characters and refuse rather than truncate. All HTML is
generated by a fixed escaping routine; no external resource fetching/rendering.
Attachment content/OCR, folder mutation, moves, deletion and rich formatting
operations are excluded. Existing unsupported notes remain readable.

Search scans at most 500 candidate notes per request in bounded script batches;
no background crawler. Return scanned count, match count, truncation/incomplete
reason and searched scope. If source filtering still exceeds the deadline, require
a narrower folder/query. Do not claim full-library absence from partial results.
No cursor pretending to be a stable native snapshot; broader pagination is a later
feature if required after measured use. Apply equivalent honest caps to inventories.

**Verification:** escaping/title behavior, protected/shared/ancestor checks,
managed-note provenance invalidation, stale page/version, body limits, no resource
loading, stale IDs, partial updates, readback mismatch and no redispatch.

### G6 — Things 3 tools

**Files:** new `Things/{ThingsModels.swift,ThingsService.swift}`; Things script;
catalog/service; Things tests.

| Tool | Contract |
| --- | --- |
| `things_list_containers` | Built-in lists, projects and areas by ID, kind and name |
| `things_list_tags` | Existing tags by ID/name; explicit inventory bounds |
| `things_search` | Scope/list/project/area ID, query and open/completed state; default 25/max 100 results and coverage |
| `things_get_item` | Task/project ID and kind; supported fields, version, limitations and token-free item link |
| `things_create_task` | operationID, title; optional notes, destination ID, existing tags, start/deadline dates |
| `things_update_task` | operationID, ID, expectedVersion and typed patch, including explicit completed/reopen status |
| `things_create_project` | operationID, title; optional notes, area ID, tags and supported dates |
| `things_update_project` | operationID, ID, expectedVersion and supported patch; verify project-specific completion constraints |

Use public scripting for reads and writes. No auth-token handling, URL mutations,
private JSON/reorder properties or Shortcuts execution in this slice. Return
properly encoded Things item links; creating links never opens the UI remotely.
Resolve built-in lists by stable IDs established in G1, not English list names.
Unassigned new tasks go to verified Inbox; explicit destination otherwise wins.

Dates are local Gregorian YYYY-MM-DD values, distinct from Calendar timestamps.
Document host-zone interpretation and validate it in G1. Patch fields use
omitted = unchanged, value = set, and explicit clearFields for nullable values.
Reject a field appearing in both set and clear. Tags resolve to existing tags;
reject unknown/ambiguous names rather than accept silently ignored changes.
Title <=4,096 and notes <=100,000 characters; cap arrays at 100. Search has the
same 500-candidate/deadline and truthful incomplete-result policy as Notes.

Apply changes in one fixed handler; record the ID as soon as creation returns.
Multiple native commands are not atomic: verify intended supported fields after
the last change, and report partial/uncertain with the ID on mismatch/failure.
No silent rollback or retries. Optimistic version covers supported mutable fields,
relationships, modification timestamp and status; external edits can still race.

Exclude repeating-item mutation, headings/checklists, bulk operations, deletion,
tag/area creation and arbitrary ordering. G1 must establish whether the public
interface can identify repeating items reliably. If it cannot, restrict updates
to verified nonrepeating managed items and surface that scope gap before claiming
general existing-task update support; do not infer nonrepeating from absent fields.

That fallback also needs durable managed-item snapshot hashes and source timestamps
in schema 6 (new `Archive/ManagedThings.swift`). Any observed external edit invalidates
eligibility. G1 must test externally converting a managed task to repetition; if
the transition is unobservable, provenance is insufficient and affected mutations
remain disabled pending a reviewed scope change.

### G7 — Reminders tools and date-safe EventKit bridge

**Files:** new `Reminders/{ReminderModels.swift,RemindersService.swift,
ReminderFetch.swift}`; Info.plist; catalog/service; Reminders tests.

Add `NSRemindersFullAccessUsageDescription`, a foreground
`requestFullAccessToReminders()` action and separate `.reminder` status. No
Calendar permission assumption. Keep EKReminder/EKCalendar objects with their
owning store; pass immutable snapshots across concurrency boundaries. Design
the callback bridge for Swift 6 isolation without declaring EventKit objects
unchecked Sendable simply to silence the compiler.

Tools: `reminders_list_lists`; `reminders_search` with explicit list IDs,
completion-state and separately named due/completion ranges; `reminders_get`;
`reminders_create`; `reminders_update`. Writes require operationID, explicit list
on create and expectedVersion on update. Supported fields: title, notes, priority
0–9, URL, start/due values, completed state. Preserve omitted alarms and other
unsupported properties; do not reconstruct an existing reminder from the input.

Date model is discriminated: `date` with YYYY-MM-DD, `floating` with local date/
time components and no timezone, or `zoned` with local components plus IANA zone
and a resolved offset for ambiguous DST times. Return source semantics faithfully.
Require Gregorian DateComponents; reject nonexistent or unresolved ambiguous
times. Explicit clearFields removes a date, while omission preserves it. Do not
convert date-only/floating values to UTC midnight. macOS permits due without start.

Fetch predicates restrict list/status/date before local text filtering. Results
default 25/max 100 with truncation/coverage. EventKit still materializes its entire
matching array; a response cap is not a backend memory limit. Use a 15-second
deadline and cancel fetch, requiring narrower filters after oversized results.
The callback/cancellation bridge uses a synchronized exactly-once completion gate:

```swift
// Both paths own the same gate; no callback is promised after cancellation.
// cancel-before-token: mark cancelled, resume caller, then cancel on token arrival.
// callback-before-cancel: snapshot once; subsequent cancellation is a no-op.
```

Nil callback results are not silently reported as a successful empty search.
Check permission/source state and return unavailable/indeterminate as appropriate.
Handle store-changed notifications and stale IDs; never substitute by matching a
title. Exclude recurring mutations including complete/reopen, deletes, moves,
list mutation, tags, subtasks, Smart Lists, assignment and attachments. Reads
expose recurrence metadata without promising future-instance enumeration.

**Verification:** date-only/floating/zoned/DST; completion timestamps including
missing source timestamps; preserve advanced properties; same-store writes;
denied/revoked/read-only destinations; cancellation-before-token, late callback,
timeout/no callback and duplicate completion; stale IDs and operation recovery.

### G8 — Activity, readiness and approvals that report actual outcomes

**Files:** new `Integrations/ReadinessProbe.swift`, `Archive/Activity.swift`;
`Archive/Operations.swift`; `MCP/HTTPServer.swift`, `ConnectionProbe.swift`;
app model; focused tests.

Activity retains at most 1,000 metadata events and seven days, whichever removes
an entry first. Store principal ID, integration, action category, timestamp,
outcome, duration and safe error code; no note/task titles, message bodies, query
text, request payloads or secret URLs in this feed. Existing mutation ledger
payloads retain their existing private operational role and are not duplicated.
Record read and write outcomes; permission denials are generic metadata only.
Never let an activity failure turn a committed write into an automatic retry.
Show local logging-health degradation if records cannot be written.

Last authenticated request is server evidence, not proof of client identity:
client name is user-assigned. Show timestamp and verification scope. A localhost
probe verifies the local server; a private endpoint probe verifies that route;
only an actual request from the configured Dot executor verifies that connection.
No inferred "Dot connected" label. No periodic permission prompts or content
sampling to keep health indicators green.

Replace the global UI error string with scoped issues keyed by integration/action,
time and resolution. A success clears only its matching issue. Preserve actionable
safe error details and uncertainty. Integration settings persist enabled state;
Mail/Calendar begin enabled, new integrations disabled until local setup.

Fix approval expiry: inject a clock for tests; `approveSend` reports/throws when
no valid prepared row changes; show exact expiry and requesting client; preserve
sheet with an expired/error message if approval fails. Include expiry updates
while the sheet is open. Mail-send tools require current grants even after local
approval. No new per-action confirmation for ordinary authorized writes.

### G9 — Native management window and Settings

**Files:** split `Vorkurs/App/VorkursApp.swift` into app scene/wiring plus
`AppModel.swift`, `WindowPresenter.swift`, `Views/{OverviewView,
IntegrationListView,IntegrationDetailView,ClientsView,ClientAccessEditor,
ActivityView,ApprovalsView,AppSettingsView}.swift` as needed; Xcode source refs;
new model-level UI tests; `docs/ui-review.md` follow-up.

Keep one normal resizable management Window, initially about 900×620, with
NavigationSplitView sidebar: Overview, Integrations, Clients, Activity, Approvals.
Use native List/Form/Table/DisclosureGroup, toolbar and sheets. Preserve existing
working model behavior during extraction; no general MVVM framework or duplicate
backend state. Add a real Settings scene for launch-at-login and infrequent
preferences. Command-comma targets Settings; Open Vorkurs targets management.

Overview: server state, verified client-use evidence, integration attention and
pending approvals. Integration detail: enabled state, distinct OS consent/client
grants, supported actions, limits, bounded readiness check and scoped issues.
Mail archive/arrivals/maintenance move here without changing their behavior.
Keep backup/retry/rebuild/purge validity and confirmation rules intact.

Test distinct empty/degraded states: server running with all integrations disabled;
OS permission granted without any client grant; client allowed but source unavailable;
and no actual authenticated Dot request yet. None may collapse into generic Ready.

Clients: existing clients first, Add client sheet, name and per-integration
Off/Read/Read & write selectors with a plain-language access summary. Separate
Mail send switch explains mandatory local approval. No default automatic grant
for Dot. Token displayed once, copied only on action, never in Activity or URLs.
Preserve grants/token on save failure; retain unsaved edits; client-specific
accessible labels and targeted revoke confirmation. Session invalidation messaging
explains reconnect without token rotation.

Keep the one-time token available until clipboard writing succeeds; show copy
failure without discarding it. Specify close/dismiss behavior while a token or
unsaved grant draft is visible. Never include a token in copied diagnostics or
verification screenshots.

Activity: compact native rows, filters by integration/outcome and meaningful
detail/recovery; no fake throughput metrics. Approvals: useful empty state,
pending count, exact immutable message details, expiry/client, separate approve/
deny actions and persistent controls with long content scrolling.

Menu: short service state, pending/attention count, Open Vorkurs, direct Approvals
when needed, Settings, state-driven Start/Stop and Quit. Preserve Dock/Cmd-Tab
presence while a window is open, minimized-window restoration, attached sheets
and clean shutdown. Do not introduce notification prompts in this amendment.

Track management and Settings windows together: closing one must not switch to
accessory mode while the other is open or minimized. Verify both opening/closing
orders, Command-comma and sheets. Menu Approvals restores management and selects
the destination without dismissing a modal or losing an unsaved client draft;
defer navigation until that modal can safely finish. Preserve sidebar selection
across ordinary window reopening.

Apply semantic system fonts/colors and native selection/focus. Refresh the app
icon and menu glyph together under the explicit identity direction below.
Use restrained original gradient/art only in Overview/welcome/empty
space; no third-party artwork assets. Standard reading backgrounds for diagnostics
and permissions; native materials for navigation, no custom glass controls.
Respect Reduce Motion/Transparency and Increase Contrast. No endless animation.
Do not mechanically apply iOS touch target sizes to macOS controls.

#### G9 icon family — Basic Apple Guy × Constructivism, preserving Bauhaus

User addition, 2026-12-10: develop a consistent visual identity across the menu
glyph, app icon and redesigned UI. Preserve the existing circle/rectangle/diagonal
geometric vocabulary and warm ivory, charcoal, vermilion and blue palette.
Use Constructivist asymmetry and directional composition with restrained depth,
soft color transitions and precise finishing inspired by the reviewed references.
This changes Vorkurs only; other user projects are not in implementation scope.

**Files:** `scripts/draw-icons.swift`,
`Vorkurs/Resources/Vorkurs.icon/{icon.json,Assets/Light.png,Assets/Dark.png}`;
new template symbol assets in the app resource catalog and Xcode resource wiring;
menu label in `Vorkurs/App/VorkursApp.swift`; packaging exports where applicable.

- Develop 2–3 original paired sketches before final asset production: orbital
  connection geometry inspired by the supplied reference; refined existing
  circle/diagonal geometry; optional synthesis. Show menu and app versions together.
  Select with the user at this visual checkpoint; backend work may continue while
  the icon choice is pending. Do not copy the reference's exact drawing.
- Menu: original monochrome template glyph with a stable silhouette. Simplify
  node count and gaps for menu-bar use; let macOS handle tint. Preserve the native
  MenuBarExtra, keyboard behavior and accessible status label. Expose lifecycle/
  attention in menu content; any small badge must remain clear at actual size.
- App: richer rendition of the same identity, maintaining the existing Bauhaus
  character. Use intentional layering and soft shading without excessive gloss,
  illegible miniature detail, or a generic gradient orb. Light/dark appearances
  must preserve the same recognizable geometry.
- Review menu glyph at 16–18pt optical size on 1×/2× rendering, normal/selected
  menu states and light/dark surroundings. Inspect app icon at 16, 32, 64, 128 and
  512 pixels, including Dock, Finder and application switcher after installation.
  These are design checks, not a requirement to force a fixed native item size.
- Inspect the compiled Icon Composer result as well as foreground exports; no
  extra baked rounded tile behind the system-generated icon shape. Verify contrast,
  silhouette, no clipped edges and no stale cached icon in final acceptance.

The reviewed UI concept remains the layout direction; update its accent/art to
match the selected icon family. Keep stronger graphic expression out of status
rows, credentials and diagnostic reading surfaces.

### G10 — Packaging, deployment and Dot acceptance

**Files:** `README.md`, `docs/operation.md`, `docs/verification.md`,
`skills/vorkurs/SKILL.md` and references, `scripts/package.sh` if necessary;
private packaging copies generated by the existing script. Before changing any
shared/harness-installed skill or adapter, read `~/.agents/harness-instructions.md`;
do not install or publish a plugin as an implicit part of editing the local skill.

Run package tests including existing Mail/Calendar/transport regressions, signed
Xcode build and nested signature verification. Verify resource/helper inclusion,
purpose strings and schema/keychain compatibility. Package using existing config;
do not change network binding, Tailscale service or other services on the host.

After implementation checks pass, install the signed local app with a preserved
previous app bundle and consistent schema-5 archive backup. Never launch the old
app against schema 6 or restore permissive legacy credentials to make it start.
Schema/credential migration is one-way for this release. Preferred recovery is
repair with the new build; a downgrade requires an explicit reviewed procedure
that preserves post-upgrade operation outcomes and grants. An old database backup
must not erase operation history after any live mutation.

The user grants desired Dot permissions in the local client editor; do not guess
which similarly named credential is Dot or broaden all clients. Use approved
read-only connection probes first, then the named disposable fixtures for writes.
Verify actual Dot tool discovery, hidden-tool rejection, scoped status, a real
read, duplicate-write replay, and a requested fixture mutation per enabled app.
Cross-device/host availability checks remain explicitly pending if the actual
executor/device is unavailable. Do not claim synchronization from local readback.

Document exact supported fields, unsupported Notes/rich content, search coverage,
task date semantics, immutable operation IDs, uncertain outcomes and permission
repair. Require approval before broadening content-edit scope beyond G1. Record
results and limitations, never fixture contents or credentials, in verification.

### Ordered implementation checklist after approval

- [x] G1.1 — Verify signed fixture readiness reads for Notes, Things and Reminders.
- [ ] G1.2 — Execute disposable Notes preservation matrix; record supported boundary.
- [ ] G1.3 — Verify Things list IDs, task/project operations and repeat detection.
- [ ] G1.4 — Verify Reminders date semantics and ordinary-reminder operations.
- [ ] G1.5 — Resolve/obtain approval for any required scope change; record unmet Notes requirements.
- [x] G2.1 — Implement typed grants, v2 Keychain migration and fail-closed startup.
- [x] G2.2 — Test stable tokens, save rollback, legacy rights and new integrations Off.
- [x] G3.1 — Add permission registry; filter discovery/status/operation results.
- [x] G3.2 — Enforce current grants at admission/queued dispatch; test downgrade/revoke races, including concurrent sessions.
- [ ] G4.1 — Finish signed helper, fixed scripts, queue/deadline/cancellation bounds.
- [ ] G4.2 — Add schema-6 operation metadata, managed-note records and recovery tests.
- [ ] G5.1 — Implement Notes discovery/search/get/create with truthful coverage.
- [ ] G5.2 — Implement fixture-approved append/replace boundary and rejection paths.
- [ ] G6.1 — Implement Things reads and core task/project writes; readback/partial outcomes.
- [ ] G6.2 — Test scheduling, tags, localized containers, unsupported repeats and conflicts.
- [x] G7.1 — Implement Reminders provider, date model and exactly-once fetch completion.
- [ ] G7.2 — Test permissions, dates, completion, preservation and stale-source behavior.
- [ ] G8.1 — Add bounded redacted Activity, readiness and client-use evidence.
- [x] G8.2 — Fix approval expiry feedback; verify no-row rejection and Mail-send grant enforcement.
- [x] G9.1 — Extract the management view; build the native sidebar and separate Settings. Live behavior is covered in G10.4.
- [ ] G9.2 — Add integration pages and client grant editor with backend enforcement.
- [ ] G9.3 — Add Activity/Approvals/Overview and native menu attention navigation.
- [ ] G9.4 — Apply restrained visual design; verify light/dark and accessibility preferences.
- [ ] G9.5 — Present paired icon directions; select with user; produce template/app assets and inspect compiled small-size appearances.
- [ ] G10.1 — Independent security/architecture and Apple UI review; resolve findings.
- [x] G10.2 — Run full tests, signed build and development app archive checks for this checkpoint. Repeat after remaining implementation changes.
- [x] G10.3 — Install with migration/recovery safeguards; verify retained Mail operation.
- [ ] G10.4 — Complete native keyboard/VoiceOver/window/sheet acceptance.
- [ ] G10.5 — Grant the selected Dot client explicitly; verify real MCP read/write fixture flows.
- [x] G10.6 — Update local skill/docs/packages and record remaining device/API limitations.

### Acceptance and trade-offs

Permission matrix tests must prove every tool's Off/Read/Read & write/send behavior,
including status, discovery, replay and stored results. Unrelated integrations
must continue working when one helper stalls. No test may send real email or edit
personal notes/tasks merely to establish a passing check.

Native UI acceptance covers every main flow with keyboard and VoiceOver, long
labels/recipients, small windows, retained sheets, light/dark, increased contrast
and reduced transparency/motion. Confirm the user can determine Dot's effective
access, repair one integration, see an uncertain outcome and find an expiring
approval without reading internal diagnostics.

VoiceOver acceptance specifically checks individual status label/value pairs,
grant selectors, expiry changes and activity rows. Announce meaningful state
changes, not every polling update or countdown tick.

This plan deliberately adds backend permission/state work before polishing UI.
It costs more than adding three sets of tools under canWrite, but avoids automatic
data-access expansion. One new helper reuses a proven isolation approach without
refactoring Mail. Scoped live search avoids another indexing subsystem but cannot
promise archive-wide complete queries. Notes and Things public-API limitations
remain explicit gates; successful fixture tests do not create atomic external
transactions or guarantee preservation of every native feature.

**Approval recorded, 2026-12-10:** user approved Amendment G including icon updates.
Proceed issue by issue under its existing Notes feasibility, per-integration access
migration and disposable live-test boundaries. The production icon direction is Orbit.

Planning review: independent Oracle and Apple UI review completed. Incorporated
replay-before-source-preflight ordering, universal/dynamic permission requirements,
version-bound Notes pagination, managed Things invalidation, multi-window lifecycle,
credential-copy failure handling and dynamic accessibility acceptance. These reviews
do not replace human approval or runtime verification.

### Implementation checkpoint — 2026-12-10

- The workspace includes the typed client grants and migration, schema-6 archive
  backup and operation metadata, scoped discovery and status, revocable dispatch
  permits, a signed Notes/Things worker, three integration panes, and the native
  sidebar, separate Settings, Activity and Approvals. The Orbit icon and glyph
  are in the asset catalog. The menu glyph compiled at 18 and 36 pixels.
- Signed fixture readiness worked for Notes, Things and Reminders. The Notes
  fixture found no account named On My Mac and stopped before creating content.
  The Mac locked before the Things and private iCloud Reminders write fixtures.
  See [fixture evidence](docs/integration-fixtures.md).
- Swift Testing reported 83 core cases with the optional benchmark skipped, and
  four passing arrival inbox cases. The signed workspace build, nested signatures,
  fixed AppleScript compilation, production rejection of the fixture command,
  and development archive integrity checks passed. The archive is at
  `work/amendment-g/Vorkurs-Amendment-G-development.zip`.
- The development tool surface includes Notes search/read and text creation,
  Things search/read and basic task/project creation, and EventKit Reminders
  list/search/create/update/complete/reopen. The Notes append/replace and Things
  update APIs remain unavailable pending preservation and recurrence evidence.
  Live readback of production handlers and actual Dot access remain pending.
- Independent implementation reviews identified cross-session cancellation,
  create readback and UI error-visibility gaps. Implemented batch invalidation,
  dispatch permit checks, full note text and Things destination verification,
  and scoped creation/login feedback. Native window and accessibility acceptance
  remain pending.
- No production installation or live archive/Keychain migration has been run.
  The existing installed server remains the production baseline. Finish the live
  preservation and mutation gates on the unlocked Mac before replacing it.

### Live fixture follow-up — 2026-12-10

- The approved private iCloud Notes and Reminders fixtures ran. Notes plaintext
  creation, append and replacement passed for the new disposable note. Table,
  link and image changes were visible through the test observations. The wider
  rich/native content matrix is still incomplete, so the G1 and G5 update gates
  remain open. The corrected Notes capture readback passed for the existing
  disposable note, including full text and destination folder.
- Things project and task creation, project placement, date setting and
  completion/reopen passed in the approved project. Deadline clearing failed
  and repeating-item detection is unverified. The production task creation
  handler now explicitly assigns the destination and checks it, retaining the
  created ID for reconciliation if placement fails. The corrected handler passed
  title, notes and project readback. The app returned the resolvable Inbox ID
  `TMInboxListSource`.
- Reminders date-only and floating times, completion/reopen and a separate-store
  read passed. Zoned writes retained the immediate instant in the test while
  dropping the original timezone. The build rejects zoned writes before saving
  and validates saved patch content before returning a completed operation.
  Production external-edit conflict and Dot acceptance are still open.
- The above are signed fixture results, not an installed-app or Dot acceptance
  run. See [integration fixtures](docs/integration-fixtures.md) for what remains.

### Release-gate follow-up — 2026-12-10

- The signed Notes fixture opened the disposable note by ID in a separate
  editor. A native checklist changed exported HTML. A Markup gesture added
  an object while the editor was open and changed only the modification timestamp
  in the public snapshot. The object did not survive reopening, so a saved stroke
  remains unverified. The first PDF on the rich sample also left the
  attachment count and HTML unchanged. A follow-up produced several successive
  PDF edits within the same second, each with a separate observable payload
  change. This does not establish a safe managed-note editing boundary. Notes
  append and replacement remain unavailable. Broader editing still requires a
  reviewed scope decision under G1.
- Things Repeat After Completion replaced the fixture task's original ID with a
  different ID under the same title and project. The original ID stopped
  resolving, and Things displayed the fixture under Repeating. Existing-item
  update support remains behind the managed-item gate. Deadline clearing remains
  unresolved.
- The signed Reminders fixture called the production provider. A stale patch
  was rejected after a separate EventKit store edited the item. Fresh-version
  completion and reopening preserved the external notes and original due date.
- The downgrade regression held requests in two sessions of the same client.
  Both were marked cancelled before either could enter its handler, and both
  old sessions were rejected. See [fixture evidence](docs/integration-fixtures.md)
  for the native observations.

**Narrower release approved, 2026-12-10:** ship Notes read and plain-text
creation, Things read and basic task/project creation, Reminders read and ordinary
date-only/floating writes, the redesigned native UI and Orbit assets, and
per-integration client grants. Defer Notes append/replacement and existing Things
task/project edits, including the managed mutation guards. The remaining release
checks apply to the approved surface. Preserve existing Mail and Calendar access
and require an explicit grant on Dot's identified credential.

### Narrower release installation — 2026-12-10

- The core run reported 85 test cases with one optional benchmark skipped.
  Four arrival inbox cases passed. The signed app and nested code, purpose
  strings, compiled Notes/Things scripts, production worker rejection of
  fixture-only commands, Orbit assets, and the development and skill archives
  passed their checks.
- In a signed isolated UI fixture, the synthetic client saved an individual
  grant using Return. Overview originally merged status rows, and Approvals
  originally hid its button inside a list row. The revised UI exposes separate
  status label/value pairs and an actionable approval button. The fixture also
  showed an uncertain Activity row, retained an approval sheet while opening and
  closing separate Settings, showed expiry, and switched appearance in Settings.
  Full VoiceOver and installed window and menu behavior remain open.
- Installed the signed build at `/Applications/Vorkurs.app`. A verified app
  archive and a consistent schema-5 snapshot preceded the swap. Schema 6 passed
  SQLite integrity with zero prior mail IDs, nonempty bodies, or operations
  missing. The existing authenticated MCP connector read the Mail mailbox
  inventory and nine calendars. Loopback and private HTTPS still return 401
  without authentication, and Tailscale routes retained their prior configuration.
- Dot's selected credential name is `neurolambda`. The existing connector probe
  is distinct from a request launched by Dot. The desktop accessibility tool
  could not open the menu-only installed app, so the real client grant check and
  the Dot task remain open. No new grants were applied to live credentials.
