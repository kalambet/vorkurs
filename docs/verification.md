# Verification — 2026-12-09

Implementation is in progress. This is not a completion certificate.

- Signed Xcode debug app built using existing Apple Development identity, team
  6TAUQFD29R, bundle ID com.kalambet.vorkurs. No portal App ID created.
- Installed development build at /Applications/Vorkurs.app.
- Unauthenticated loopback MCP requests return HTTP 401.
- Tailscale private HTTPS route 8443 proxies localhost:8765; existing 443→8080
  configuration was inspected before/after and preserved. Funnel was not enabled.
- Session test verifies distinct authenticated clients, repeated JSON-RPC IDs
  across sessions, cross-client session rejection and revoked credentials.
- Archive tests verify duplicate RFC IDs are not collapsed, repeated ingestion,
  reopen/rebuild, Unicode search, literal FTS handling, exact address filters,
  pagination revision checks and transaction rollback.
- Send ledger tests verify approval required, principal binding, single claim,
  changed-payload rejection and uncertain recovery after interrupted execution.
  No email was sent and no real Calendar event was created or modified.
- Synthetic 200,000 metadata records: ingest 10.18 seconds, search p95 0.382 seconds
  over 20 searches, on this host. This does not measure live Mail throughput.
- Initial subject CRLF test found a grapheme-boundary bug; validation now checks
  Unicode control/newline character sets. Corrected suite passes: seven ordinary
  tests; the optional 200k benchmark also passed in its separate enabled run.
- Light/dark icon source renders inspected; native .icon compiled with actool into
  Assets.car and Vorkurs.icns. Finder appearance-switch verification remains pending.
- Signed in-process Mail probe timed out (-1712). Official NSAppleScript main-thread
  restriction invalidates the background queue design. Amendment A was approved and implemented as a signed, bundled native worker.
  Mailbox resolution now uses materialized collections and bulk name matching.
  A five-message metadata/body probe passed, then live backfill was enabled.
- Installed-app authenticated lifecycle checks succeeded through localhost and
  Tailscale HTTPS: initialize, initialized notification, tool discovery, status
  call, invalid-credential rejection and session deletion. The temporary test
  credential was revoked afterward. No secret was written to diagnostic output.
- Calendar consent, Dot/local-task
  visibility, other-Mac access, iPhone/iPad access, launch-at-login, sleep/wake and
  native UI/VoiceOver verification remain pending.
- Computer-use inspection identified a locked Mac; user unlocked it and allowed
  the Mail consent prompt. Mail reads succeed across signed-app relaunches.
- ChatGPT skill passes the installed skill validator. Private skill-plugin and
  standalone skill ZIPs were inspected; no credentials or AppleDouble metadata
  are included. Upload and actual Dot selection remain unverified.

- Native worker tests pass for structured replies, partial JSON, nonzero exits,
  AppleScript errors, hard timeout/reaping, subsequent recovery, blocked stdin,
  active cancellation and bounded output. Xcode build and deep signature checks pass.

- Installed native helper probe: 65 mailboxes, 186,780 observed memberships;
  inventory 7.05 seconds, five metadata rows 12.20 seconds, five bodies 14.34
  seconds. These are sample timings, not an archive-completion estimate.
- Initial batches of 25 exceeded the 45-second bound. Indexing now starts at five,
  adapts to measured batch latency, and halves timed-out read batches. Writes
  are never retried automatically. Adaptive shrinking has a fake-Mail test.
- Full backfill started after the successful probe. Completion/coverage remains
  pending; cached message memberships are not unique-message counts.

- Cached search and body retrieval succeeded through authenticated localhost and
  Tailscale MCP sessions. Probe records only booleans; temporary credentials were
  revoked. Cached records/bodies survived app restart and indexing resumed.
- User selected final bundle ID `dev.kalambet.apps.Vorkurs`; helper identifier is
  `dev.kalambet.apps.Vorkurs.MailWorker`. The archive path and Keychain service are
  intentionally stable. New identity build and nested signatures pass; installed and packaged.
  User approved both renewed Keychain and Mail permission prompts.
  Final native and authenticated network probes passed under the new identity.

- Queued cancellation prevents execution, but its caller may wait for the active
  worker to finish or reach its deadline; active-worker cancellation is prompt.

- Final identity probe: 65 mailboxes and 186,777 observed memberships (the live
  source changed during work); five metadata rows in 12.47 seconds, four bodies
  retrieved and one body read failed in the five-message sample. A message-level
  failure is reported separately; four successful reads establish working access.
  Backfill resumed automatically after this successful access check.
- Final regression run: 13 tests reported passing (includes one disabled optional
  benchmark). The oversized-output fixture specifically verifies the byte-limit
  error. A probe parsing test covers the SDK's empty SSE priming event.
- SQLite quick_check returned ok after the restart test. Native menu inspection
  still times out through computer-use tooling; no new UI verification claimed.


## Remaining-plan implementation verification — 2026-12-09

- Installed signed app uses `dev.kalambet.apps.Vorkurs`, with a separately signed
  native Mail helper. Calendar hardened-runtime entitlement added to the main
  app only. User granted Calendar access. Native read probe found nine calendars,
  seven writable calendars and six events in the next seven days.
- Authenticated localhost and private Tailscale probes both passed initialization,
  tool listing/status, cached search/body retrieval and Calendar reads. Invalid
  credentials were rejected. Probe credentials were revoked; reports contain
  counts/booleans only. These probes are not actual ChatGPT/Dot acceptance.
- Database migrated from version 1 to 2 with a consistent pre-migration SQLite
  backup (1,841 records/64 bodies). Durable per-mailbox paired-pass checkpoints,
  exact observation-set comparison, fair batch rotation, interleaved body work,
  throttled source checks and retained missing-source cache are implemented.
  Latest snapshot: 2,706 metadata records, 91 cached bodies; quick_check: ok.
  Indexing continues. This is a small fraction of roughly 186,777 observed
  memberships; full archive coverage and completion are not established.
- Regression suite reports 29 tests including one disabled optional benchmark:
  28 active tests passed. Fixtures cover migration, interrupted scans, churn,
  missing identities, offline sources, empty bodies, low space/rollback,
  backup/purge guards, read-only authorization, idempotent fake mutations,
  DST/all-day/recurrence validation, session isolation/expiry/SSE, worker limits
  and cancellation. No real mail was sent or real event mutated.
- Optional benchmark passed separately: 200,000 synthetic records ingested in
  9.81 seconds; 20 searches during 10,000 additional writes had p95 0.342 seconds.
  Peak process memory was 49,741,824 bytes. This measures SQLite, not Mail throughput.
- Graceful shutdown originally deadlocked inside AppKit termination when called
  from the main dispatch queue. Signal and menu Quit now complete one shared
  cleanup task before entering AppKit termination. Live SIGTERM with an active
  Mail worker exited in 0.29 seconds, left no worker, and restart/read probes passed.
  External logout/Quit's terminateLater path still needs separate UI acceptance.
- Settings implements service/client controls, archive pause/resume/retry/rebuild,
  backup, revision-checked purge preview, launch-at-login and exact-message send
  approval with explicit sender. A single-instance lock prevents concurrent
  archive coordinators. Native UI automation still times out, so appearance,
  keyboard/VoiceOver, Login Items and reboot behavior are not claimed verified.
- Skill validation passed; sender and connected-Mac instructions are packaged.
  Nested code signatures verify. Light/dark 1024px and 32px icons inspected;
  native icon compilation passes. Packages are development-signed, not notarized.

### Still pending

Actual ChatGPT connection and representative prompts; other-Mac, iPhone/Dot and
 iPad/Dot execution; full archive reconciliation; broad large/old/HTML/attachment
body sampling; recent-mail latency during backfill; native UI accessibility and
appearance; sleep/wake, revoked-permission and Tailscale-outage acceptance;
launch-at-login/reboot. Computer-use access to ChatGPT was explicitly blocked,
so connection setup was not bypassed through configuration edits. Device setup
instructions are included with the skill. Live write testing needs a dedicated
approved test scope, as specified by the plan.

## Mail pacing amendment — 2026-12-09

Implemented the explicitly approved revised Amendment B without launching Vorkurs
or issuing Apple Events to Mail. Production archive/preferences/credentials and
/Applications/Vorkurs.app were not modified.

- Shared worker queue now leaves at least 20 seconds after completion before the
  next launch: at most three operations in a half-open 60-second window, without
  tokens, bursts or automatic acceleration. Individual operations can issue
  multiple Apple Events; full inventory remains an expensive operation.
- Four pending callers plus one executing/admitted caller; a 120-second admission
  bound is distinct from the 45-second active worker deadline. Prelaunch rejection
  does not consume body failure attempts. Cancellation during active execution
  completes after helper teardown; pending cancellation completes promptly.
- Timeouts and active cancellation impose a shared 60-second recovery interval.
  Metadata timeouts persist a smaller batch and abort the sweep. Existing
  size-100 checkpoints are clamped to five; successful batches no longer grow.
- Inventory no more frequently than 300 seconds; body-only cycles do not reuse
  old inventory for source-presence or coverage decisions. At most five body jobs
  per cycle, interleaved with metadata. Completed reconciliation waits 30 minutes.
- Existing cached MCP reads, Calendar calls and uncertain-write/idempotency logic
  remain independent of live Mail availability. Conservative handling may still
  label an unstarted draft uncertain; duplicate retries remain blocked.

Validation:
- Six initial worker fixtures passed, then seven targeted ingestion functions
  passed (including five parameterized body-failure cases).
- Full `swift test --package-path Packages/VorkursCore` passed: 38 active test
  functions and one disabled optional 200k-message benchmark (39 reported).
- Added `cancelledBodyDoesNotConsumeAttempts` subsequently; its targeted run passed.
  Total active functions verified across the final full and targeted runs: 39.
- Tests use temporary archives, synthetic workers and fake Mail providers; no
  application launch, real message read, draft, send or Calendar mutation.
- `scripts/build.sh` succeeded. Existing app capture warning, signed-helper
  stripping warning and no-AppIntents extraction warning remain unrelated.
- `codesign --verify --deep --strict` passed outside the restricted sandbox. The
  sandbox initially reported CSSMERR_TP_NOT_TRUSTED; unrestricted verification
  succeeded against the system trust store.
- Oracle reviewed worker/admission/cancellation behavior and ingestion. Fixed its
  finding that the admission timer retained completed response data by switching
  to a weak capture. No remaining blocking findings were reported.
- `pgrep -x Vorkurs` and `pgrep -x VorkursMailWorker` returned no processes.

Built artifact: `dist/Vorkurs-throttled-development-app.zip`; unpacked app:
`work/DerivedData/Build/Products/Debug/Vorkurs.app`. Not installed or launched.
Logs for this run: `/tmp/vorkurs-full-tests.log`, `/tmp/vorkurs-cancel-test.log`,
`/tmp/vorkurs-throttled-build.log` (temporary evidence, not durable artifacts).

Limitations / next acceptance:
- The user explicitly requested leaving Vorkurs closed. Coordinate a bounded live
  read-only trial with indexing initially paused; observe Mail responsiveness and
  stop on renewed unresponsiveness/timeouts. Do not silently resume full backfill.
- Three worker operations/minute is a provisional conservative ceiling, not a
  guarantee of Mail UI responsiveness. Source-level fixtures cannot establish it.
- A repeatedly timing-out body remains eligible after recovery and can delay
  other body jobs. The rate/cooldown limits hold; per-message deferral without
  consuming attempts is a possible separate refinement.
- Admission expiry is deliberate load shedding under contention. Cancelled or
  expired queue entries keep slots until drained, preventing cancelled closure
  accumulation. No guarantee that all queued foreground work completes.

## Installed build and supervised attempt — 2026-12-09

User authorized installation and a two-minute indexing trial, initially paused.
Installed the verified signed build at /Applications/Vorkurs.app and preserved the
previous app at /private/tmp/Vorkurs-before-throttle-1796838233.app. Launched with
indexEnabled=false. User confirmed Mail was responsive at baseline.

The first bounded attempt did not start indexing: probePassed was false, so
resumeIndex correctly refused. Stopped the timer early after 50.7 seconds; no Mail
workers were observed and archive counts did not change. User's responsive-Mail
report during that attempt therefore does not validate responsiveness under load.

Ran the built-in read-only access check with indexing disabled and a 330-second
hard limit. It includes ping, inventory, count, metadata and five sampled body
reads, all through the throttled worker. Observed worker intervals (seconds from
preflight launch; approximate one-second sampling): inventory 21.6–39.2, count
58.8–62.9, metadata 82.5–94.9, bodies 114.5–116.5, 136.1–138.2 and 157.8–190.0.
Normal gaps were approximately 20 seconds. The third body read took 32.2 seconds,
followed by more than 40 seconds without another worker. This is consistent with
the shared 60-second timeout recovery path; exact Apple Event error was not
persisted by NativeProbe, which catches individual body failures. No confirmed
UI-unresponsiveness observation was obtained during that slow read. Mail CPU was
0% in the subsequent sample; CPU alone does not establish UI responsiveness.

Stopped preflight early after 248.5 seconds and relaunched Vorkurs with indexing
disabled. The access check remained incomplete. No full two-minute indexing trial
was performed; live acceptance remains open. Do not mark the rate as validated.
Native UI inspection was unavailable (CUA timeout), so user feedback remains
necessary for responsiveness acceptance. Temporary aggregate reports are at
/private/tmp/vorkurs-supervised-trial.json and
/private/tmp/vorkurs-access-check-result.json; interrupted-run reason strings
were corrected to distinguish early stop from natural timer expiry.

## Normal-operation resume attempt — 2026-12-09

User requested normal operation resume. The Vorkurs MCP connector is now available;
vorkurs_status successfully returned the paused index and existing archive coverage.
The app requires probePassed before enabling indexing. Ran its normal native-check
followed by start-index entry points under the approved throttle, with a ten-minute
outer bound. Inventory/count completed, but metadata failed with:
"Metadata: Mail worker exceeded its deadline; interrupted writes have uncertain outcomes."
This was a read-only metadata request, not a write. The app correctly did not enable
indexing. Cleanup restored indexEnabled=false and relaunched the installed app for
ordinary cached-MCP and Calendar service. No credential or readiness gate bypass.
Normal background indexing is blocked by this observed Mail read failure; the
requested resume is not claimed complete. App log: /private/tmp/vorkurs-resume-app.log.

## Amendment C — two-pass sync and Settings controls (2026-12-09)

- 43 regression tests passed (`/tmp/vorkurs-all.log`), including two-slot and
  exclusive-write scheduling, cancellation, timeout recovery, strict metadata/body
  ordering, distinct durable claims, restart recovery, finite churn handling,
  schema-1/2 migration, preserved body cache and attachment-name search.
- Oracle review identified old metadata checkpoints skipping new fields and an
  empty-body crash window. Migration resets metadata checkpoints only; cached
  messages/bodies are preserved. Body results and round outcomes now commit together.
  Deferred mailboxes do not enroll content jobs until metadata succeeds.
- Fixed AppleScript compiled with `osacompile` without executing Mail commands.
- Xcode build passed (`/tmp/vorkurs-ui-build.log`); deep/strict codesign passed.
  Artifact: `dist/Vorkurs-two-pass-development-app.zip`.
- Installed paused after a SQLite backup at
  `~/Library/Application Support/Vorkurs/Backups/before-two-pass-1796848119.sqlite`.
  Previous app: `/private/tmp/Vorkurs-before-two-pass.app`.
- Schema migrated from 2 to 3; 5,037 metadata records and 433 available bodies
  preserved. No attachment files saved and no messages sent or modified.
- New one-item native check succeeded: metadata 0.613s, body 0.570s; exactly one
  metadata record and one body, no global inventory/recount/retries.
- Native UI inspection could not complete: CUA app inspection timed out. Source
  review and compilation verify controls/layout wiring; visual/VoiceOver acceptance
  is not claimed. A two-minute supervised trial is in progress with automatic pause.

The user confirmed Mail remained responsive during the two-minute trial. MCP
status stayed available, but two large-mailbox metadata jobs hit their deadline.
Follow-up removes a mailbox-wide identity lookup per message in favor of bounded
position plus identity checks, and orders finite mailbox work by size. Regression
suite (43 tests), AppleScript compile, Xcode build and signature verification passed
again. The periodic trial worker counter used the wrong helper path; its zero
values are invalid. A separate direct process observation confirmed two concurrent
workers under Contents/Helpers. Live follow-up remains pending.

Follow-up live status after the bounded-lookup fix: 46/65 metadata mailbox jobs
completed, 182 metadata records processed, two deferred from the earlier trial,
and zero body jobs admitted while metadata remains outstanding. Direct helper
observations show two workers. Cached bodies remain 433 as expected in phase 1.

The follow-up automatically paused after one minute. MCP verified Paused with
saved progress: 50/65 metadata mailbox jobs completed, 434 records processed,
2 deferred, and no content jobs admitted. Normal two-worker sync was then resumed
following the user's explicit responsiveness confirmation. Initial archive coverage
remains incomplete; deferred large-mailbox work is retried in subsequent rounds.

## Amendment D — D1 MailKit feasibility build (2026-12-09)

D1 is in progress, not passed. The approved implementation stops at its feasibility
gate before changing the archive schema or enabling arrival/body scheduling.

Implemented the signed, sandboxed Vorkurs Arrivals extension and a separate App
Group metadata inbox. The extension requests only Message-ID, copies bounded
metadata, returns nil, and has no Apple Events/network entitlement or body/raw-data
access. Host and extension share the same team-scoped App Group. The main archive
remains schema 3 and host-only. A manually triggered metadata-only probe uses the
existing MailAutomation instance: inbox discovery, account enumeration, and at most
two scoped Message-ID lookups (four worker operations total, never over two active).

Verification so far:
- 46 core tests and 4 inbox tests passed; log `/tmp/vorkurs-mailkit-d1-tests.log`.
- Xcode build passed; log `/tmp/vorkurs-mailkit-d1-build.log`.
- Fixed AppleScript compiled without executing Mail commands.
- Deep/strict signature verification passed; extension has App Sandbox + App Group
  (and development get-task-allow), no automation/network/calendar entitlements.
- Oracle review found cached initialization failures and unbounded quota-error WAL
  writes. Initialization retries after 60s; repeated rejection reporting coalesces
  behind a reconciliation-needed latch. A fixture verifies no WAL growth across
  100 additional over-quota callbacks. Rejected count is a lower bound, not a
  complete delivery-loss count. Corrupt-row quarantine/host commit-before-ack are D2.
- Installed paused. Backup:
  `~/Library/Application Support/Vorkurs/Backups/before-mailkit-d1-1796854260.sqlite`.
  Previous app: `/private/tmp/Vorkurs-before-mailkit-d1.app`.
  Pre-install cache: 8,655 metadata records, 433 cached bodies, schema 3.
- `pluginkit -m -v -i dev.kalambet.apps.Vorkurs.MailArrivals` lists the installed
  /Applications/Vorkurs.app/Contents/PlugIns extension. Registration is not proof
  of enablement or callback delivery.
- Host created/read the App Group inbox; arrival-status.json reports zero pending
  and no rejection. Extension-side access and callbacks await user enablement in
  Mail Settings, followed by a natural or user-sent arrival. No email was sent.

Do not mark D1 complete until actual callback capture, scoped source identity and
lookup timing have been observed. The installed app remains paused for that check.

### D1 callback startup correction (2026-12-10)

User enabled the extension and sent a test message, confirmed visible in Mail.
Mail attempted the action callback, but extension build 1 trapped before capture.
Crash evidence: `VorkursMailArrivalExtension-2026-12-10-093846.ips`, background
`com.apple.NSXPCConnection.user.endpoint`, Swift executor assertion in the
Objective-C MailExtension initializer. Installed SDK MEExtension.h declares
NS_SWIFT_UI_ACTOR, whereas Mail constructed the principal on its XPC queue.

Made the principal and action handler explicitly nonisolated, retaining their
existing storage locks. No runtime isolation checks were disabled globally and
no synchronous Mail callback was redirected to the main queue. Oracle confirmed
the SDK annotation and reviewed the minimal correction.

A native harness at Vorkurs/MailArrivalExtension/Tests/PrincipalIsolationProbe.swift
now invokes Objective-C initialization and the handler factory on a background
queue. It passed without contacting Mail. Xcode build and nested signature checks
passed (`/tmp/vorkurs-mailkit-isolation-build.log`). Installed build 2; pluginkit
shows the replacement extension selected. Indexing remains paused. A fresh arrival
is required to establish actual callback capture; D1 remains incomplete.

The second user-sent message reached Mail, but PlugInKit rejected build 2 with
Code 16, 'other version in use', retaining build 1's old plugin UUID despite the
replacement being registered and selected. No new extension crash report appeared.
Restarted Mail normally through its UI (Quit, then reopen); PID changed from 943
to 90945. Vorkurs indexing remains paused. A fresh incoming callback is pending;
previously downloaded messages are not assumed to be replayed by MailKit.

D1 PASSED after the normal Mail restart. Extension-side App Group write and host
read observed: one captured arrival, zero rejected, no reconciliation-needed flag.
Callback log reports 1.469458ms (one sample, not a p95 measurement). The signed host
probe identified six account inboxes, performed two scoped lookups, confirmed one
matching source identity, and read zero bodies. Total worker operations: four
(inbox discovery + accounts + two lookups), sequential through the same globally
limited client. Elapsed2.341872s; callback was21.867251s old at probe start, so this
establishes visibility by then, not a measured earliest-visibility latency.
The report is arrival-probe.json in Application Support/Vorkurs. D2 implementation
can proceed; indexing remains paused and the captured hint remains unacknowledged.

## MailKit durable synchronization — 2026-12-10

Implemented schema-4 commit-before-ack arrival staging, finite metadata slices,
shared body ownership, and persisted reconciliation scheduling. The installed
schema-3 round's phase/checkpoints are retained. New rounds perform both identity
passes before content. Arrival lookups use the same host MailAutomation instance;
no extra worker pool or attachment-file downloads were added.

Verification: 59 core tests plus 4 inbox tests passed in
`/tmp/vorkurs-d7-final-tests2.log`. Coverage includes replay across both ack crash
windows, simulated archive write rejection, concurrent accepted callbacks,
50ms SQLite lock contention, quota/age/corrupt data, future schema rejection,
metadata generation/body preservation, distinct account copies, persisted slice
budgets, shared body claims, empty-body deferral, one/two-worker phase ordering,
and fake-clock due/overdue attempts. Physical disk exhaustion, actual power loss,
and a complete VoiceOver interaction pass were not performed; transaction-failure
and reopen fixtures exercise their relevant persistence paths.

The independent Oracle review found premature cross-receipt resolution and
batch-local ambiguity checking. Fixed by resolving only the claimed receipt and
checking reconciliation matches only after the whole successful metadata phase.
Loss accounting now tracks transport instance plus cumulative loss count, with
commit/ack ordering and round-start loss generation. Snapshot budgets persist
across restart. Corrupt-row cleanup finalizes the SELECT before writing.

Build 3 passed `scripts/build.sh`, nested `codesign --verify --deep --strict`, and
AppleScript compilation. Extension entitlements contain App Sandbox and the App
Group (plus development signing entitlement), with no network or Apple Events
grant. Logs: `/tmp/vorkurs-d7-final-build.log`.

Installed paused after archive backup:
`~/Library/Application Support/Vorkurs/Backups/before-mailkit-schema4-1796893777.sqlite`.
Previous app: `/private/tmp/Vorkurs-before-mailkit-schema4.app`. Initial restart
missed the old process's `--arrival-check` argument; corrected the process matcher
and verified the actual restarted host reports schema 4 and extension build 3.
Mail was quit/reopened normally to reload the replaced extension. PlugInKit shows
one enabled installed extension. Four hints were imported while paused, with
canonical records unchanged at 8,655 and cached bodies unchanged at 433.

The live trial used `--index-trial` with automatic pause after 120 seconds and an
independent worker-count monitor. The user reported Mail slow/unresponsive, so the
trial was stopped early instead of waiting for its timer. The host was gracefully
stopped, `indexEnabled=false` and `mailWorkerLimit=1` were persisted, and the host
was relaunched paused. Verified no active Mail workers, mailbox claims, or body
claims remain. Trial progress: 10 ordinary metadata records plus one resolved
arrival; archive 8,666 records, still 433 cached bodies; one arrival lookup returned
AppleScript -2700 and remains retryable, two hints remain unattempted. The error
indicates changed identity/membership or an AppleScript assertion; it is not proof
of timeout or the cause of the responsiveness issue.

D8 is NOT accepted: two-worker responsiveness failed, and the one-worker fallback
has not yet been live-tested. The initial metadata backfill still gates bodies;
no live arrival-body read was forced past it. Native Settings inspection through
CUA timed out for the menu-only app; source/build and MCP fields are verified, but
full visual/VoiceOver acceptance remains open. Awaiting confirmation that Mail
has recovered before another bounded trial.

### One-worker fallback acceptance

The user confirmed Mail recovered after the early stop. A second bounded trial
then ran with `mailWorkerLimit=1`; the user confirmed Mail remained responsive.
The 130-second observation window (120-second indexing timer plus stop margin)
recorded peak one worker and final zero, with `indexEnabled=0`. Evidence:
`/tmp/vorkurs-d8-one-worker-monitor.json`. The earlier two-worker monitor observed
peak two and its last active sample at 53.18 seconds before the manual early stop.

Fallback trial completed 36 metadata records (7,950 → 7,986), advanced completed
mailboxes 57 → 58, and canonical records 8,666 → 8,695. Cached bodies stayed 433.
All four imported hints survived restart: one resolved, two deferred after bounded
lookup attempts, one pending. Generic AppleScript -2700 remains visible; no locator
was invented for those unresolved hints. They await bounded retry/reconciliation.
The installed app is left paused with the one-worker preference saved.

Responsiveness acceptance therefore passes for ONE worker only. Live arrival-body
acceptance remains gated by unfinished initial metadata backfill. D6 visual and
VoiceOver checks remain outstanding as described above; do not describe them as
performed. No automatic normal-work resume was performed after the promised pause.

## Settings application-switcher presence — 2026-12-10

Opening Settings promotes NSApplication to regular activation policy; the native
window's close notification returns it to accessory mode. Window-scoped observers
are attached through an NSViewRepresentable without replacing SwiftUI's window
delegate. Minimize, focus loss, and tab switches do not demote the app. A key-window
notification also covers reopening a retained window. LSUIElement remains true
for menu-only startup. The native policy also shows the Dock icon while open.

Librarian checked Apple's activation-policy and NSWindow notification APIs.
The signed app build and nested signature verification passed; installed update
preserves the paused, one-worker indexing preference. Build log:
`/tmp/vorkurs-settings-switcher-build.log`. The embedded MailKit executable hash
is unchanged, so no Mail restart was needed. CUA read the old open Settings window,
but could not acquire the menu-only app after restarting it; live Cmd-Tab,
minimize/close/reopen verification remains manual. No automated test was added
for this localized UI lifecycle change.

## Amendment E — Editing existing MCP clients — 2026-12-10

Implemented native per-client Edit sheet with Name, Allow writes, Cancel/Save,
validation, unchanged-value disabling, and inline save errors. Updates preserve
credential UUID/hash, persist before invalidating sessions, and serialize against
Revoke using the same client busy key. The session CallTool closure now captures
only principal ID. Registered operation tasks fetch current credentials, check
cancellation and session/lifecycle, then invoke the existing ToolService guard.

Verification: 64 core tests plus 4 inbox tests passed in
`/tmp/vorkurs-e4-tests.log`. New fixtures cover save/reload preserving the token,
rollback on storage failure, unknown/revoked IDs, both permission transitions on
an already initialized session, same-token reconnect, another principal remaining
connected, deterministic cancellation before handler admission, and denial of fake
Mail/Calendar mutations after downgrade. Existing send-approval and idempotency
fixtures still pass. Test persistence/admission hooks are internal and production
uses the original Keychain service. No live client was granted write access.

Oracle independently reviewed the implementation and found no blockers. The signed
app build passed (`/tmp/vorkurs-e3-build.log`), followed by nested strict signature
verification. Installed after graceful host shutdown/checkpoint; previous app is
`/private/tmp/Vorkurs-before-client-edit-1796896316.app`. No archive migration or
credential regeneration occurred. The MailKit executable hash is unchanged, so
Mail was not restarted.

Post-install verification: the existing connected MCP credential successfully
called vorkurs_status; indexState is Collecting headers and attachment information,
indexEnabled=1, mailWorkerLimit=1, and one live Mail worker was observed. Metadata
progress increased from 8,266 before install to 8,306 after verification. Normal
sync continues. No real Mail or Calendar writes were used for authorization tests.

Native UI limitation: CUA timed out acquiring the menu-only Vorkurs app after the
restart; Finder access did not expose its status-menu icon. No live Save/Cancel,
keyboard, or visual layout check is claimed for the new sheet. These remain manual
checks; fixture/build/security verification above is complete. The user can open
Settings → Connections → Edit… and choose whether to save any permission change.

## Connections layout and service-state icon — 2026-12-10

Connections now uses separate native grouped sections: Existing credentials above
Create credential, with an explicit empty-list state. Existing Edit/Revoke and
creation behavior are unchanged. The menu-bar label observes service lifecycle:
running uses square.stack.3d.up, stopped uses stop.circle, starting/stopping use
hourglass, and failed uses exclamationmark.triangle. Accessible label and help text
include the service status. Index pause alone does not show the stopped-service icon.

The signed app build passed (`/tmp/vorkurs-connection-layout-build.log`), and nested
strict signature verification passed before/after installation. Running sync and
mailWorkerLimit=1 were preserved. Previous app:
`/private/tmp/Vorkurs-before-connection-layout-1796896581.app`.
The existing MCP credential continued authenticating after installation. No new
unit tests were added for this local presentation-only change; live stopped-icon
verification was not performed, to leave the user's service and sync running.

### Creation-first layout and slashed stopped icon — 2026-12-10

Following UI feedback, Create credential now precedes Existing credentials so a
growing list cannot push the creation form down. The stopped icon now uses
`square.stack.3d.up.slash`, the native diagonal-slash version of the running icon.
AppKit symbol lookup confirmed this symbol is available on the installed macOS.

The signed build passed (`/tmp/vorkurs-creation-first-build.log`); nested strict
signature verification passed before and after installation. Preferences remained
`indexEnabled=1` and `mailWorkerLimit=1`. The existing MCP credential authenticated
after restart, and status confirmed active metadata indexing with no current index
error. Native stopped-icon visual verification was not performed. Previous app:
`/private/tmp/Vorkurs-before-creation-first-1796896943.app`.

## Amendment F — detailed diagnostics and Settings activation — 2026-12-10

Implemented the approved worker error transport, preserving numeric-only reply
compatibility, timeout/not-started classification and cancellation semantics.
Added schema-5 bounded failure history, actual attempted metadata batch context,
source-change warnings, body/arrival/inventory diagnostics and authenticated status
output. History persists across retries/restarts; old errors remain unknown-time.
Settings uses the actual weakly registered window, restores minimization, activates
and orders the same window and attached sheet forward, and re-registers on key
notification after retained-window reopening.

Verification:

- `swift test --package-path Packages/VorkursCore`: 72 core + 4 inbox tests passed
  (`/tmp/vorkurs-f-full-tests.log`). Includes fake-worker detail/launch tests,
  deadline/cancellation/concurrency tests, diagnostics retention/size/migration,
  original attempted batch, injected logging failure, arrival/body/source-change
  recording, and status independence from live Mail.
- `zsh scripts/build.sh`: succeeded (`/tmp/vorkurs-f-build.log`). Nested strict
  signature verification passed with access to macOS trust services. The sandboxed
  verification attempt lacked trust-service access; the unsandboxed check passed.
- Oracle implementation review found no material blockers. Store-owned logging
  health keeps failure recording and its status in one actor.
- Installed `/Applications/Vorkurs.app`; preferences before/after were
  indexEnabled=1 and mailWorkerLimit=1. Existing MCP credential authenticated.
- Schema 5 verified live. Read-only comparison with consistent pre-upgrade backup:
  zero prior messages missing, zero prior cached bodies changed, zero prior operation
  rows missing/changed. Metadata progress continued (9,491 records at preservation
  check), with the same 58 completed/5 deferred mailboxes. No old failures were
  retried or assigned invented timestamps; initial history was empty and dropped
  event count zero.
- MailKit extension executable hash unchanged; Mail was not restarted.
- Native Settings close/reopen, minimization, ordering and attached-sheet acceptance
  could not be exercised: `cua.getApp("Vorkurs")` returned timeoutReached for the
  menu-only app after restart. These remain unverified; no live credential edits
  were made. User can check by opening Settings, minimizing or placing it behind
  another app, and choosing Settings again.

Backups:
- App: `/private/tmp/Vorkurs-before-diagnostics-1796899776.app`
- Archive (SQLite backup API, includes WAL):
  `~/Library/Application Support/Vorkurs/Backups/before-diagnostics-schema5-1796899776.sqlite`

Rollback must preserve any newer operation outcomes before writes are permitted;
do not restore the old ledger blindly. No credentials were generated or rotated.

## Amendment G limited release — 2026-12-10

- Installed the signed `dev.kalambet.apps.Vorkurs` build with the same designated
  requirement as the previous build. Verified the installed executable library
  against the staged build and validated nested signatures.
- A consistent, stopped schema-5 snapshot and a verified archive of the previous
  app are in `~/Library/Application Support/Vorkurs/Backups/`, named
  `pre-amendment-g-stopped-20261210-150906.sqlite` and
  `pre-amendment-g-app-20261210-150906.zip`. The new app also created its own
  pre-migration archive snapshot. SQLite schema 6 `quick_check` passed, with
  zero prior mail IDs, nonempty cached bodies or operation rows missing.
- Both the local and private HTTPS MCP endpoints rejected an unauthenticated
  request. The 443 and 8443 tailnet routes retained their prior targets.
  The existing authenticated connector read 65 cached Mail mailboxes and nine
  calendars after migration. No mail was sent.
- Checked native UI behavior with a signed, isolated fixture and synthetic
  clients. Individual permissions, keyboard save, separate Overview label/value
  pairs, actionable approval reviews, expiry, Settings and appearance switching,
  and an uncertain Activity row were observed. Spoken VoiceOver behavior and the
  installed management window and menu-bar flows remain pending.
- The approved narrower scope is Notes and Things read and basic creation and
  ordinary Reminders updates. The updated local skill and both skill archive
  formats validated. See the [integration fixture evidence](integration-fixtures.md)
  for the content and recurrence limits. Dot's credential was identified by name.
  Its grants and an actual Dot request remain pending until the installed
  management window is accessible.
