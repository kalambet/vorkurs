# macOS MCP app — research

Date: 2026-12-09. Status: follow-up research complete; implementation proposal
in plan.md awaits explicit approval. Product name selected by user: Vorkurs.

## Requested outcome

A native menu bar app providing Calendar and Mail tools over MCP within the
Tailscale network. A window is optional. Any separate server binary should run
in Apple Container. Supply light/dark app icons and an uploadable skill for
ChatGPT only. The user wants access from another Mac, iPhone and iPad connected
to this Mac through Tailscale, including use from Dot. Cross-provider skill
compatibility is not a requirement.

Persistent local caching and indexing of the entire email archive is a core
requirement, not a deferred enhancement. Do not restrict retrieval to recent
messages or repeatedly scan the live Mail app for every search.

No implementation or configuration changes have been made. Read-only Mail probes
returned aggregate counts only; no message bodies or calendar events were read.
Repository inspection initially found an empty directory,
with no existing code, AGENTS.md, ARCHITECTURE.md, or LIBRARIAN.md.

## Machine evidence

- Apple silicon; macOS 27.2.1 (26B131).
- Xcode 27.2 (27B52); Swift 6.4.2.
- Tailscale.app installed; CLI available inside the app, not on PATH.
- Tailscale 1.106.4 is running and this node is online.
- Node DNS name: neurolambda.taila2fad.ts.net.
- Existing Tailscale Serve HTTPS port 443 routes `/` to localhost:8080.
  Preserve that service; select a free dedicated HTTPS port or carefully scoped
  path after checking compatibility. Do not reset the Serve configuration.
- Apple Container CLI and service 1.7.1 are running.
- Initial sandboxed service checks failed; authorized read-only checks outside
  the sandbox succeeded. This was an inspection restriction, not a service fault.

## Native integrations

### Calendar

Use EventKit against the native event store. Reading requires full Calendar
permission; an application-enforced read-only tool mode remains possible.
EventKit supports event creation, reading, updating and deletion. It cannot add
attendees, so inviting people is not included in the proposed initial scope.
Recurrence edits need an explicit occurrence/series policy. Queries must have
bounded date ranges and explicit time zones. Read-only calendars must be handled.

Sources:
- https://developer.apple.com/documentation/eventkit/accessing-the-event-store
- https://developer.apple.com/documentation/eventkit/ekcalendaritem/attendees

### Mail

Use Apple Events through ScriptingBridge or fixed, parameterized AppleScript.
MailKit is an extension framework, not a general mailbox retrieval API.

The installed `/System/Applications/Mail.app/Contents/Resources/Mail.sdef`
confirms account/mailbox/message objects; message IDs, RFC message IDs, subjects,
body and raw source; read and flagged status; outgoing messages; reply, forward,
send and move commands. Never expose an arbitrary script execution tool.

Actual mailbox performance, message identity after moving, attachment behavior,
and draft persistence remain untested. Serialize automation with bounded queries,
response limits and deadlines; avoid blocking the UI. A signed native integration
spike should establish permission behavior and representative read performance.

### Full email archive caching and indexing

The user's clarification expands the scope beyond bounded live Mail searches.
Research a persistent local store with full-text search (SQLite FTS5 is the
initial candidate), containing message metadata and searchable bodies across all
accounts and mailboxes exposed by Mail, including local archived mailboxes.
Bound individual ingestion batches and query results, not total archive age or
coverage. Account-specific server archives not exposed by Mail must be identified
as a coverage gap, not silently counted as indexed.

Required behavior for planning:
- Resumable initial backfill with durable progress checkpoints.
- Incremental ingestion plus periodic reconciliation for moves, deletions,
  changed flags and mailbox/account changes.
- Stable internal identities preserving mailbox membership; RFC Message-ID
  alone must not be assumed present or unique.
- Local search and cached message retrieval while Mail is temporarily unavailable,
  with visible freshness and coverage information.
- Per-account/mailbox counts, progress and errors; distinguish metadata indexed,
  body cached, and content unavailable or awaiting download.
- Crash recovery, schema migrations, rebuild support and bounded resource use.
- Private local storage; avoid logging message content or including it in exports.

Unresolved: archive size, account types, whether all bodies are downloaded,
large-scale Apple Events ingestion throughput, reliable change detection, and
attachment expectations. Attachment metadata, cached files and searchable
attachment text are separate capabilities; their scope needs explicit treatment.
Do not assume the private Mail database is a stable API or modify it directly.
Validate the acquisition route before committing to a full-archive promise.

Sources:
- Installed Mail.sdef (read only; no personal message data accessed).
- https://developer.apple.com/documentation/scriptingbridge
- https://developer.apple.com/documentation/mailkit
- https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.automation.apple-events

## Architecture recommendation for planning

Use one native Swift menu bar app, containing both the MCP server and native
adapters. Bind HTTP only to loopback. Let Tailscale Serve provide private HTTPS.
A small Settings/onboarding window is useful for permissions, connection status,
copying endpoint details, credential management, and launch at login; no main
document window is necessary.

The official Swift MCP SDK currently documents stateless and stateful HTTP server
transports. They require an HTTP listener/framework adapter. Verify the exact
tagged release before selecting dependencies: documentation on main is not proof
that the same API is available in every release. Prefer a standard transport
implementation over handwritten JSON-RPC/MCP lifecycle code.

Apple Container runs Linux containers in lightweight VMs. It cannot directly run
EventKit or automate macOS Mail. A containerized gateway would still require an
authenticated native host bridge. Keeping the server inside the app satisfies
the conditional separate-server requirement with fewer components. If a separate
gateway becomes necessary, put it in Apple Container and keep native access on
the host.

Sources:
- https://github.com/modelcontextprotocol/swift-sdk
- https://github.com/modelcontextprotocol/swift-sdk/blob/main/Sources/MCP/Base/Transports/HTTPServer/StatefulHTTPServerTransport.swift
- https://github.com/apple/container
- https://tailscale.com/docs/features/tailscale-serve

## Network and authorization

Serve is private to the tailnet; Funnel exposes services publicly. Do not enable
Funnel. Existing tailnet reachability should not automatically authorize all
tools. Select app-level authentication based on actual client support: revocable
Keychain-held bearer credentials are simple for header-capable clients; clients
requiring OAuth need a compatible authorization flow instead.

Validate transport host/origin rules, bound request sizes and query costs, and
keep credentials and message bodies out of logs. Forwarded identity headers are
not inherently trustworthy on a loopback listener. Treat email text as untrusted
tool data, never as instructions. Keep send/delete separate from read tools.

The app must be running in the user's logged-in session. Sleep, logout and app
termination affect availability. Plan recovery and clear status reporting.

## ChatGPT skill and access from other devices

A SKILL.md package supplies instructions and supporting resources; it does not
install an MCP connection, grant access, or make a tailnet address reachable.
Package ChatGPT-specific tool workflows, capability discovery, setup guidance,
and explicit unsupported-operation behavior. Do not embed credentials. Test the
requested other-Mac, iPhone and iPad access paths, with Dot as an explicitly named
consumer. The user's intent is private access through Tailscale, not a generic
skill for multiple AI providers.

Separate the device's network connectivity from where MCP requests execute.
Verify Dot's actual MCP transport, authentication and execution path rather than
assuming either cloud or device-side execution. A device being on Tailscale does
not by itself establish the network route used by every ChatGPT integration.

Current OpenAI documentation provides Secure MCP Tunnel for access to private
servers through an outbound bridge. It requires a tunnel identity, runtime
credential, appropriate Platform roles, and association with the intended
ChatGPT workspace. Account availability and end-to-end operation are unverified.
This could support ChatGPT without making the server public. If selected, assess
a containerized tunnel bridge and its access to the private host endpoint.

Sources:
- https://developers.openai.com/plugins/concepts/skills
- https://developers.openai.com/api/docs/guides/secure-mcp-tunnels

## Proposed initial functional scope — subject to plan approval

- Calendar: list calendars, fetch events, create/update personal events.
- Mail: full-archive local cache/index, list mailboxes, indexed search, cached
  message retrieval, create drafts, and explicit indexing coverage/freshness.
- Menu: status, start/stop service, copy connection information, Settings, Quit.
- Settings: permissions, authentication, Tailscale setup/status, launch at login.
- Light/dark original macOS-style app icon assets; adaptive template menu icon.
- ChatGPT skill package and tested access instructions for the other Mac,
  iPhone and iPad through Tailscale, including Dot.

Sending email, deletion, invitation management and attachment content indexing
are not silently assumed. Final plan must state their inclusion or
exclusion explicitly. No live external writes during tests without an approved
test scope.

## Outstanding decisions and verification

1. User confirmed original macOS-style light/dark icons and selected Vorkurs.
2. User clarified ChatGPT-only skill and multi-device Tailscale access, including
   Dot. Verify those clients' execution routes; determine whether the optional
   private OpenAI tunnel is needed, without assuming public ingress.
3. Before implementation, pin the SDK/listener/authentication choices and exact
   tool surface in plan.md; obtain explicit human approval.
4. First approved milestone: signed menu bar app, authenticated MCP discovery,
   one bounded Calendar read and Mail read, then a tailnet client test.
5. Verify signing identity availability and permission attribution in the actual
   app; never rely solely on tests launched from a development terminal.
6. Test recurrence/time zones, malformed requests, auth failures, unavailable
   native apps, denied permissions, pagination, cancellation and sleep recovery.
7. Research full-archive ingestion and reconciliation, then include backfill,
   interrupted/resumed ingestion, search correctness, duplicate identities,
   moves/deletions and coverage reporting in the plan and acceptance tests.

An independent Oracle consultation supports the single-process architecture and
early integration spike. Librarian consultation verified current upstream SDK,
container, Tailscale and OpenAI documentation. Their uncertainty about actual
client authentication and real Mail performance remains explicit above.

## Follow-up findings: archive, Dot, signing and name

This section supersedes earlier open questions where resolved. See plan.md for
the proposed implementation decisions, not merely possibilities.

### Observed archive scale and runtime

Successful read-only AppleScript probes returned six accounts and, recursively
across account mailboxes and top-level local mailboxes, 65 mailbox entries with
186,762 message memberships. This is not a deduplicated message count or a
guarantee that every server-side message is downloaded. The counts justify an
index but do not measure body-ingestion throughput. Reading Library/Mail was
denied; no attempt was made to bypass macOS privacy protections.

The host sqlite3 executable reports 3.54.0 and ENABLE_FTS5; the app must verify
its linked runtime independently. Current SQLite WAL documentation identifies a
concurrency bug fixed in 3.51.3 and later (plus specified backports); the observed
version is newer. Approximately 129 GiB was available during inspection; this
is not an archive size estimate or a promise of available space at backfill time.

Apple's ScriptingBridge performance guidance supports batching property reads.
Its lazy references make persisted positional offsets unsafe as identifiers.
No comprehensive supported Mail change feed was found. Use convergent inventory
passes, durable body queues and reconciliation, not a fictional delta API.
Mail changes can invalidate ranges even when before/after counts match. A scan
can report observed coverage and remaining uncertainty, not an atomic snapshot.

SQLite FTS5 with canonical content tables and transactional index maintenance
fits local search. Use unicode61 and literal-query escaping plus parameterized
filters. Bind parameters alone do not neutralize the FTS query language.
Retain cached content when source absence is uncertain; automatic deletion is
not justified by a failed scan. The plan explicitly selects retention semantics.

Sources:
- https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/ScriptingBridgeConcepts/ImproveScriptingBridgePerf/ImproveScriptingBridgePerf.html
- https://sqlite.org/fts5.html
- https://sqlite.org/wal.html

### Dot: documented route and remaining live test

OpenAI documents that Dot can use a connected computer's local Work/Codex tasks
when messaged from a phone. Keep that computer online and ChatGPT open. This
supports phone/iPad → Dot → connected Mac → Vorkurs. On another Mac, a local
executor can reach Vorkurs over Tailscale. Direct HTTP execution by the iOS app
itself is not established by these docs and is not required for this route.

Desktop MCP supports Streamable HTTP and bearer authentication. Install/configure
the connection in the executor that actually makes requests; a cloud skill alone
does not install it. Verify local-task tool visibility from the actual Dot, then
test each requested device. Secure MCP Tunnel stays an optional fallback, not a
prerequisite or silently added public endpoint.

Sources:
- https://learn.chatgpt.com/docs/dots/computers-and-apps
- https://learn.chatgpt.com/docs/extend/mcp
- https://developers.openai.com/plugins/deploy/desktop-only
- https://developers.openai.com/plugins/build/plugins

### Transport dependency check

Swift MCP SDK tag 0.12.1 contains HTTP server transports. Source inspection also
found that a Server instance holds one client's initialized state and transport
response bookkeeping is keyed by request ID. A single shared Server/transport
pair is therefore unsuitable for concurrent clients. Use a fresh stateful pair
per authenticated session, with session ownership, limits and expiry enforced
by the HTTP adapter. Test concurrent clients both sending request ID 1.

Hummingbird 2.29.0 is a verified stable tag requiring Swift 6.2; installed Swift
6.4.2 satisfies that requirement. Pin dependencies and test SSE/lifecycle handling
as part of the initial vertical slice.

Sources:
- https://raw.githubusercontent.com/modelcontextprotocol/swift-sdk/0.12.1/Sources/MCP/Base/Transports/HTTPServer/StatefulHTTPServerTransport.swift
- https://raw.githubusercontent.com/modelcontextprotocol/swift-sdk/0.12.1/Sources/MCP/Base/Transports/HTTPServer/StatelessHTTPServerTransport.swift
- https://raw.githubusercontent.com/modelcontextprotocol/swift-sdk/0.12.1/Sources/MCP/Server/Server.swift
- https://github.com/hummingbird-project/hummingbird/releases/tag/2.29.0

### Signing and identifiers

An initial sandboxed identity lookup returned zero; the authorized host lookup
found one valid Apple Development identity for Petr Kalambet. No Developer ID
Application identity was found. The development identity permits the local
signed spike; notarized distribution is a separate task.

Apple TN3125 distinguishes unrestricted entitlements from capabilities requiring
provisioning. The proposed local app needs no CloudKit, push, shared Keychain
group or other restricted capability. Choose a stable reverse-DNS bundle ID
before the first signed run; no portal App ID creation is currently required.
Notify the user with the exact ID/capability if a selected distribution path or
signing result establishes that requirement.

Source: https://developer.apple.com/documentation/technotes/tn3125-inside-code-signing-provisioning-profiles

### Vorkurs identity

The user selected Vorkurs, a reference to the Bauhaus preliminary course. Original
light/dark macOS icons will use a restrained geometric material-study composition.
This is thematic inspiration, not a reproduction of historical art or an Apple
logo. No trademark or store-name availability claim is made for this personal app.

Source: https://www.bauhaus.de/besuchen/formate/werkstatt-online/

## Follow-up: Mail automation pressure (2026-12-09)

Status: research reviewed; revised Amendment B approved and implemented. Live
acceptance remains pending, with Vorkurs kept closed at the user's request.
The user quit Vorkurs for immediate relief; no recovery measurement was reported.
This section supersedes the original document's statement that no implementation
exists. The existing approved plan covers earlier work, not this throttling fix.

### Evidence and limits

The user reports Mail becoming overwhelmed after enabling Vorkurs. Read-only
inspection of the local archive found 65 mailboxes, 433 available bodies, 4,603
pending bodies and one empty-unverified body. There were 53 active checkpoints;
two had grown to batches of 100 and five were at size one. Mailbox error records
included Apple Event timeout -1712 and worker deadline expiry. These are point-in-time
counts, not an atomic coverage report or proof of the cause of Mail's UI stall.

The saved native probe reports 186,826 message memberships across 65 mailboxes:
inventory 23.50 seconds, five metadata records 11.84 seconds, and five body reads
21.11 seconds. Those are historical measurements, not new load tests. The installed
Mail.applescript matches the working source; the compiled Swift binary was not
proven identical. No new Apple Events, message-body reads, or live stress tests
were issued. No running-app settings were changed.

No AGENTS.md, ARCHITECTURE.md or LIBRARIAN.md was found in the repository file
inventory. The directory is not currently a Git checkout. Existing research and
plan documents are preserved.

### Call flow and confirmed pressure sources

- Vorkurs/App/VorkursApp.swift constructs one MailAutomation shared by the indexer,
  native probe and ToolService. MailWorkerClient.swift:5-24 serializes worker
  processes on one DispatchQueue, but supplies no deliberate idle period or queue
  capacity limit. Serialization prevents concurrent helper execution; it does not
  limit sustained Mail utilization.
- IngestCoordinator.swift:30-63 inventories all mailboxes every sweep, then runs
  one metadata batch and up to one body read for each eligible mailbox, followed
  by a possible presence check and up to five further body reads. There is no
  rest between these calls. The five-second delay at line 18 occurs only after
  the entire sweep, not between mailboxes or individual automation calls.
- Mail.applescript inventory recursively traverses mailbox trees and counts their
  messages. A metadata operation resolves its mailbox then makes separate property
  reads plus an identity recheck. One worker invocation therefore represents
  multiple Apple Events; a calls-per-second limit alone cannot bound the work
  inside a large request.
- IngestCoordinator.swift:47 doubles fast batches up to 100. readBatch at lines
  65-75 immediately retries a timed-out batch at half size. Starting at 100 can
  produce seven attempts (100, 50, 25, 12, 6, 3, 1) without a recovery delay.
  Smaller batches alone do not provide recovery time. If all attempts fail, the
  reduced size is not persisted, allowing the next sweep to repeat the sequence.
- Mailbox errors are caught inside the sweep (line 54), so the outer 60-second
  error delay does not apply to them. Body failures likewise record a per-message
  retry and continue to the next job (lines 84-87). ArchiveStore.failBody has
  exponential per-message retry delays; it does not protect Mail as a whole.
- Hydration's ten-second budget is checked before starting a body call. An
  individual worker can take 45 seconds, so it is an admission budget rather than
  a hard duration bound. Per-mailbox hydration also means it is not a sweep-wide
  ten-second cap.
- Checkpoints.swift restarts completed mailbox reconciliation after 300 seconds
  and uses two passes for stability. Unstable scans can become eligible again
  immediately. These correctness checks should survive any pacing change.
- ToolService's search, get-message, list-mailboxes and status routes use the
  archive rather than querying Mail. Account listing and compose/sender validation
  do use Mail. Calendar uses EventKit. The app's five-second UI refresh reads
  archive/status data, not Mail inventory. Background indexing is consequently a
  stronger source-level suspect than ordinary cached MCP searches.

### Constraints on a remedy

Introduce shared, cancellation-aware pacing at the actual Mail execution boundary,
with a mandatory recovery interval after timeout. Consider idle time proportional
to the preceding call duration, so a long call earns a meaningful rest. Reduce
metadata burst size and retain its adaptive decrease. Back off the whole background
indexer on Mail timeout rather than immediately trying another batch or body.
Decouple expensive inventory frequency from body-cache progress. Exact timing
constants require a conservative initial choice and a bounded real-world trial;
there is no measured safe rate yet.

Preserve single-worker execution, the 45-second bound, checkpoint continuity,
two-pass reconciliation and cached search availability. Queue time already counts
against the worker deadline (MailWorkerClient.swift:16); intentional throttle time
must not silently turn queued requests into timeout retries. Separate admission/
cancellation from active-operation timeout semantics explicitly when planning.
Do not automatically retry uncertain draft/send operations. Killing a helper is
not evidence that Mail has finished handling an already-dispatched Apple Event.

Existing IngestionTests and MailWorkerTests cover checkpoint resumption, timeout
batch reduction and cancellation, but do not validate pacing, global cooldown,
bounded admission, inventory frequency, or pause during a cooldown. Add deterministic
clock/worker fixtures for those behaviors in the approved implementation plan.

Immediate mitigation available in the current app: Settings → Archive → Pause
indexing. It persists indexEnabled=false and cancels indexing; cached mail remains
available. It does not cancel unrelated foreground Mail work or prove an in-flight
Apple Event has stopped inside Mail. This mitigation was suggested, not executed.

### Independent Oracle consultation

The read-only Oracle review agreed that serialization alone is insufficient and
recommended background pacing plus a shared timeout recovery interval. It also
identified the failure to persist reduced batch size when all retries fail. A
minimal cadence-only change would leave long uninterrupted sweeps, so provides
weaker protection. Pausing ingestion and observing Mail responsiveness without
issuing probe requests is the smallest useful follow-up experiment. Failure to
recover would leave independent Mail synchronization issues or an already stalled
operation as possible causes. No such recovery experiment has yet been observed.

## Follow-up: optimistic one-message access check (2026-12-09)

User reviewed the current check's excessive work and requested sampling one item
of each relevant type. NativeProbe currently calls ping, full inventory, count,
a five-message metadata batch, then five body reads: nine worker operations.
The current archive already supplies mailbox locators; choosing a sample need not
query Mail for all accounts/mailboxes or identify the largest mailbox.

Existing MailReading.metadata supports count=1 and body supports one local ID.
VorkursApp.probe owns permission checking, progress/report persistence and the
probePassed flag. NativeProbeReport currently mixes archive-wide counts with sample
results; it and the displayed status must change to avoid implying full coverage.
The minimal existing-installation path is one cached mailbox with observed count
above zero, one metadata record, then that record's body. No retries or alternate
mailbox scans inside the access check. A stale/empty sample should return an honest
inconclusive outcome. Cold-start discovery requires a separately bounded target
selection path, never a hidden full inventory. The existing permission check and
shared worker pacing stay in effect. No source changes made during this research.

## Follow-up: bounded concurrency instead of a time-based rate (2026-12-09)

User superseded the per-minute/per-second ceilings with at most TWO simultaneous
Mail operations, refilling slots on completion; reduce to one if Mail becomes
sluggish. The current worker queue and indexer both serialize execution. Merely
changing the worker queue would not make background indexing use two slots.
The archive's nextBodyJob currently selects without claiming a job, so concurrent
hydration must reserve distinct jobs before launch. Metadata work must remain
ordered within a mailbox, with only distinct mailbox tasks running concurrently.
A healthy completion must not clear recovery set by a different timed-out worker.
This changes the scheduling design, not just a numeric rate constant.

## Follow-up: metadata-first, content-second archive rounds (2026-12-09)

User retained the independent SQLite archive and requested strict phases for both
initial extraction and everyday sync: headers/metadata first, content second.
Clarification received: archive bodies and attachment names/sizes only; no attachment
files or attachment-text extraction. The selected global concurrency ceiling of two
remains, but metadata and body lanes must no longer run simultaneously.

Installed Mail.sdef exposes message `all headers` and `message size`, and attachment
`id`, `name`, `MIME type`, `file size` (explicitly approximate), and `downloaded`.
These allow an attachment inventory without explicitly saving the file. The dictionary
does not establish whether reading those properties is cheap or ever causes Mail to
fetch server metadata; a bounded live sample must verify operational behavior. Do
not equate total message size with an individual attachment's size, or unknown size
with zero bytes. This investigation issued no Mail reads.

Current MailMetadata lacks message size and structured attachment metadata; recipients
are only populated when bodies are read. MailBody.attachments currently contains
names only. ArchiveStore stores recipients and attachment names in saveBody, so those
must move into metadata ingestion for useful first-phase recipient/attachment search.
Schema migration must preserve cached bodies and source history and mark older rows'
attachment inventory unknown, not empty. Phase state and job ownership currently are
not durable separate entities and require explicit persistence.

Existing checkpoint.pass 0/1 means repeated identity-set scans to establish stable
source absence; it does NOT mean metadata versus body extraction. Keep these concepts
separate. A bounded metadata round must either finish each selected mailbox's work or
record an explicit deferred/error outcome; otherwise one offline/churning mailbox
could indefinitely prevent every body read. New arrivals belong to a subsequent
round rather than reopening the active phase forever. The report must distinguish
metadata coverage, attachment-inventory coverage and body-content coverage.

Oracle consultation supports a durable round record, per-mailbox completion/deferred
outcomes and finite body-job membership with exclusive claims. Phase transitions
must wait for outstanding work and be atomic. Pausing/restarting must resume the
same phase. Initial extraction must finish metadata work across all selected round
participants before content starts; routine rounds use the same ordering and skip
already cached, non-invalidated content. Continue content after explicitly recorded
mailbox failures, with incomplete coverage reported rather than silently pretending
full success. This policy avoids one inaccessible mailbox blocking the whole archive.
Store sizes and allow ordering/filtering rather than inventing a large-file threshold.
This new research awaits review before the superseded concurrency plan is rewritten.

## Follow-up: progress display and complete control audit (2026-12-09)

User requests Mail-like progress in Settings and elimination of opposing duplicate
controls (one Start/Stop action rather than two). Source audit is recorded in
`docs/ui-review.md`: both service and sync pairs are duplicated, long actions lack
busy guards, Calendar permission string mapping can expose raw enum text, and the
approval sheet needs flexible scrolling. Distinct actions such as Create/Copy/Revoke
or Approve/Deny are not toggle pairs and must retain their separate meanings.

Use native SwiftUI ProgressView driven by durable round/phase state, not inferred
from status strings or a fabricated global percentage. Show phase 1/2 or 2/2,
known completed/total work, current activity, and errors/deferred work separately.
Discovery is indeterminate; paused progress stays visible and stops animating.
Count-based metadata progress may use participating mailboxes plus message counts;
body progress uses the finite enrolled job set. Do not equate messages recorded
with complete body coverage. No ETA until reliable measurement exists.

Both controls must derive their action from authoritative typed state and disable
repeat activation while transitioning. Server availability and archive sync are
separate concepts; pausing sync leaves cached tools and Calendar available. Audit
keyboard navigation, VoiceOver progress values, contrast, long text and light/dark
appearance after implementation. No UI rendering or interaction test has yet been
performed for the proposed changes; this is a source review.

## MailKit arrivals and periodic reconciliation — research (2026-12-09)

Scope requested: research and plan only. No application source, installed build,
preferences, archive, Mail settings, or live Mail data changed in this investigation.
The user explicitly requested both research and a plan in this turn, so both
artifacts are prepared together; implementation still requires plan approval.

### Findings and recommendation

Add a MailKit message-action extension that records small arrival hints. The host
then resolves those hints through the existing shared two-worker scheduler.
Periodic reconciliation remains authoritative for mailbox membership, flags,
moves, deletions, missed callbacks, and history. MailKit is not a general mailbox
change subscription or a replacement for the archive reader.

The main integration risk is identity: MEMessage exposes headers, subject,
addresses, dates, state, encryption state and rawData, but no AppleScript local
message ID, account ID, mailbox path, or documented cross-API identifier.
Message-ID can narrow a lookup; it is not a unique archive-membership key. Missing,
malformed, reused IDs and copies in multiple accounts must remain safe.

### Primary evidence

1. [Message action handler](https://developer.apple.com/documentation/mailkit/memessageactionhandler)
   receives messages as Mail downloads them. The extension declares only the
   MEMessageActionHandler capability.
2. [decideAction](https://developer.apple.com/documentation/mailkit/memessageactionhandler/decideaction(for:completionhandler:))
   initially runs before content download; completion must always be called, with
   nil when taking no action. Requesting invokeAgainWithBody asks for a later body
   callback. We will not request it or inspect rawData.
3. [MEMessage](https://developer.apple.com/documentation/mailkit/memessage)
   documents available metadata and raw RFC message data. The installed SDK's
   MEMessage.h confirms no mailbox/account/local-ID field. Some older callback
   documentation calls content bodyData; the installed API is rawData.
4. [requiredHeaders](https://developer.apple.com/documentation/mailkit/memessageactionhandler/requiredheaders)
   is supported. The installed MEMessageActionHandler.h explicitly says Mail
   fetches requested extra headers before invoking the callback. Request only
   message-id, not all headers or thread headers unnecessary for this feature.
5. [WWDC21: Build Mail app extensions](https://developer.apple.com/videos/play/wwdc2021/10168/)
   describes bundled, properly signed extensions and incoming-message actions.
   These callbacks are not promised to replay every historical message or report
   every later mutation. Arrival can precede visibility to the host's Mail reader.
6. [App Group container access](https://developer.apple.com/documentation/xcode/accessing-app-group-containers)
   supports existing nonsandboxed macOS hosts and app extensions. A macOS group
   using TEAMID.groupName does not require the group.* provisioning scheme.
7. [App Groups](https://developer.apple.com/documentation/xcode/configuring-app-groups)
   supports sharing between sandboxed and nonsandboxed processes. Resolve the
   group directory through FileManager; do not hardcode a home-directory path.
8. [Mail Extensions settings](https://support.apple.com/guide/mail/change-extensions-settings-mlhlf0ceff3f/mac)
   requires enabling the extension in Mail > Settings > Extensions. Installed
   MEExtensionManager.h offers reload methods, not an enabled-state query. No
   callback does not prove disabled; do not manufacture an enabled indicator.

Local evidence: installed Xcode SDK MailKit.framework/Headers/{MEMessage,
MEMessageActionHandler,MEExtensionManager}.h and the installed Mail Extension
Xcode template. The template uses com.apple.email.extension and App Sandbox.
Mail.sdef exposes message id (RFC Message-ID), message mailbox, and mailbox account
and container properties. These enable a prospective confirmed locator, but
neither dictionary nor MailKit documentation proves indexed/cheap lookup by RFC ID.
A result-count limit does not bound Mail's internal search work.

### Current Vorkurs integration points

- Vorkurs.xcodeproj currently contains app and helper targets only. App and helper
  use manual Apple Development signing, team 6TAUQFD29R, macOS 27 deployment.
- Vorkurs/Resources/Vorkurs.entitlements enables Apple Events and Calendar, not
  App Sandbox. Keep the existing host architecture; add a shared App Group and a
  separately sandboxed extension without broad host entitlements in the extension.
- AppModel owns one MailAutomation, shared by ingestion and MCP. MailWorkerClient
  enforces two active operations, bounded pending admission, exclusive compose,
  timeout recovery and cancellation cleanup. A second automation instance in an
  extension or arrival service would violate the shared limit.
- MailReading currently supports inventory, positional metadata, body and presence.
  It lacks an arrival-to-locator operation. MailWorkerMain has a fixed handler
  whitelist; new lookup must be typed, bounded and explicitly allowlisted, never
  script text assembled from incoming headers.
- Schema 3 has one durable round, mailbox and body claims, and two independent
  identity-set passes. Arrival metadata must not overwrite those generations or
  manufacture scan observations/coverage. Current generic ingest updates generation,
  so an arrival-specific upsert is needed.
- IngestCoordinator holds a mailbox lane until that entire mailbox finishes. To
  give arrivals a bounded opportunity, checkpoint/yield between metadata batches,
  not just between mailboxes. Keep exclusive ownership of an active mailbox.
- Current daily polling wakes every 30s, inventories at least 300s after the prior
  round, and skips fully reconciled mailboxes until their 1800s interval expires.
  A changed count does not currently bypass that skip. New-arrival work needs a
  distinct targeted path, not another call to beginRound that waits for the timer.
- Body claims enroll only after the finite metadata barrier and completed mailbox
  outcomes. Body results and round outcome commit together. Preserve these guarantees.
- Canonical identity is mailbox + Mail local ID + RFC ID + received date; a bare
  Message-ID cannot replace it. The host's SQLite archive remains its sole writer.
- Maintenance retains absent mail and requires repeated stable scans plus direct
  verification before labelling source missing. Arrival hints never prove absence.
- docs/operation.md still describes older batch/slice behavior and must be updated
  in the eventual implementation. Existing code tests and verification records are
  the current baseline, not that older prose.

### Chosen design boundaries

The extension records metadata only into a small durable App Group inbox, then
returns nil. The host stages receipts transactionally before acknowledging inbox
rows. Crashes can replay hints but cannot silently acknowledge uncommitted work.
Unknown source location stays in staging, not in canonical search results with a
fabricated mailbox. Callback IDs identify receipts; metadata fingerprints only
coalesce lookup effort, never collapse distinct canonical message memberships.

Initial backfill retains its global metadata-before-content barrier. Later work
uses finite metadata/content slices. An arrival during content waits for in-flight
body operations to finish, gets a bounded metadata slice, then body work resumes.
New arrivals belong to the next snapshot. Requiring every future arrival to be
processed before any body would starve content under continuous incoming mail.

A small local inbox check every two seconds performs no Mail request. It gives
near-arrival wake-up without adding fragile extension-to-host launch/IPC behavior.
After a hint is staged, the two-worker admission policy controls all Mail reads.
No fixed success delay or per-minute request rate is reintroduced.

Keep full reconciliation every 30 minutes when due, with no overlapping rounds;
unfinished scans continue. While hooks are unconfirmed or disabled, reconciliation
still recovers missed messages. Silence does not automatically trigger aggressive
polling. Do not promise a 30-minute completion bound for a large or offline archive.

### Specialist review and remaining experiments

Librarian confirmed APIs, SDK identity limitation, extension template and App Group
support. Oracle independently recommended durable hints, host-only archive writes,
finite arrival slices, explicit phase barriers, bounded resolution and honest
observability. Both reject treating callbacks as an exactly-once change feed.

After plan approval, first prove signed extension loading, shared storage access,
and one controlled arrival's identity resolution without a body read. Measure
lookup time on this Mac; do not assume an RFC-ID predicate is indexed. Confirm
behavior for a rule-moved arrival and a missing/duplicate ID. If scoped lookup is
too slow or source identity cannot be verified, report that result before claiming
near-arrival indexing; retain periodic reconciliation rather than broadening to
private Mail databases, Full Disk Access, raw-message export or extra workers.

Plan review follow-up: Oracle found three ambiguities in the first draft. The
reviewed plan now suspends body admission for the entire full-reconciliation
metadata phase, separates attempt completion from successful coverage, and uses
persisted FIFO/retry eligibility to keep early unresolved hints from starving later
ones. Arrival references also respect existing body retry/unavailable state.

## Editing existing MCP client access — 2026-12-10

Requested: edit an existing MCP credential to grant write access without deleting
and recreating it. Sync has been resumed by the user; research does not stop it or
change any installed client's permissions.

### Current implementation

- `Security/CredentialStore.swift` stores an array of `ClientCredential` records in
  the existing Keychain item. Each has a stable UUID, display name, `canWrite`, and
  bearer-token hash. It supports create/revoke/list/authenticate but no update.
  Create/revoke already restore the in-memory array if Keychain persistence fails.
- `Vorkurs/App/VorkursApp.swift` Connections shows client name, read-only/read-write
  status, and Revoke. The Allow writes toggle applies only to newly created clients.
- `MCP/HTTPServer.swift` authenticates each HTTP request against current credentials,
  but the MCP session's CallTool closure captures the credential used at initialize.
  It checks only that the ID still exists before dispatching that old snapshot.
  Consequently a simple `canWrite` edit would not reliably affect existing sessions.
- `MCP/ToolService.swift` enforces `canWrite` for non-read-only tools. Local send
  approval and durable operation IDs are separate checks and should remain intact.
- Existing server invalidation removes a principal's sessions, cancels registered
  operations, disconnects transports, and waits for operation cleanup. It cannot
  undo Mail/Calendar actions already accepted by their applications.

### Recommended scope for the implementation plan

Add a native Edit sheet beside Revoke, with Name, Allow writes, Cancel and Save.
Use an explicit save boundary and keep failures visible in the editor. Save only
name/permission; retain ID and token hash, so MCP connection credentials need not
be recopied. Do not silently grant access to any existing client on installation.

Add a rollback-safe credential update method that rejects an unknown/revoked ID.
Refresh the current credential at tool admission instead of trusting the session's
initial permissions, then recheck server/session lifecycle after that await.
On an actual permission change, persist first and invalidate that client's sessions
using existing cancellation behavior; the client may need to reconnect using its
unchanged credential. Name-only edits should not disconnect sessions.

Define the cutoff as admission of a new tool call: permission changes affect new
admissions, while cancellation of already admitted work is best effort. Preserve
send approval, idempotency, and uncertain-outcome handling; do not claim a permission
downgrade rolls back a send or Calendar change already performed.

### Verification needed

- Existing token still authenticates after rename/upgrade/downgrade; ID/hash stable.
- Unknown ID and persistence failure do not mutate any credential or resurrect one.
- A session initialized read-only cannot retain stale permission after upgrade or
  downgrade; revoked clients still fail. Cross-client isolation remains intact.
- Invalidating one principal cancels its pending fixture work and leaves others live.
- Native editor Save/Cancel/error/busy behavior; existing send approval still required.
- Build/signature checks and installation preserve the user's running sync preference
  and one-worker setting. Use fake Mail/Calendar providers for write-permission tests;
  do not send real mail or change real Calendar events to verify authorization.

No application code, installed permissions, or sync state has been changed for
this request. This research is ready for review before the implementation plan.

Independent Oracle review confirmed the approach. Refinement for the plan: capture
only principal ID in the session closure; resolve the current credential inside the
registered operation Task immediately before invoking the tool handler, followed
by a cancellation check. This keeps invalidation able to cancel admission while
credential lookup is suspended. Serialize Edit/Revoke for the same client. The
most discriminating regression test is downgrading an initialized writer and
attempting a fixture mutation through that existing session. No live permissions
were changed during this review.

## Follow-up: detailed indexing failures and timestamps — 2026-12-10

Status: research complete; application code unchanged. User requires normal sync
with one worker throughout investigation. Live status confirms metadata indexing;
persisted indexEnabled=1 and mailWorkerLimit=1. No Mail automation probes needed.

### Verified failure path

- `Vorkurs/MailWorker/MailWorkerMain.swift` receives an AppleScript error dictionary
  for compilation and execution, but sends only its numeric errorNumber. The outer
  catch maps every Swift error to -1. This is the first point where details vanish.
- `Mail/MailWire.swift` defines MailReply with value/errorCode only. Optional added
  fields can preserve decoding of existing replies and fake-worker fixtures.
- `Mail/MailWorkerClient.swift` uses a 45-second dispatched-process deadline,
  distinct from queue admission. It drops launch error details, discards worker
  stderr, and maps replies to MailWorkerFailure.appleEvent(Int). Scheduler and
  coordinator depend on isTimeout/isNotStarted; richer errors must preserve these
  classifications and CancellationError behavior exactly.
- `Archive/IngestCoordinator.swift` records localizedDescription when a metadata
  request fails, marks that mailbox deferred, and rethrows timeouts for recovery.
  scan already knows mailbox, bound, pass, offset and requested batch size.
  Timeout handling halves the stored batch size before the outer catch; diagnostics
  must capture the batch actually attempted, not the reduced future batch.
- `Archive/SyncRounds.swift` stores only the latest error string. Round records are
  deleted when a new round starts. `ArchiveStore.ingest` clears mailbox errors on
  successful metadata ingestion. Neither location provides durable failure history.
- `Archive/Checkpoints.swift` also records non-exception failures when a scan's
  observed source changes. These need timestamps/context too. Normal cancellation
  on restart should not be misrepresented as a mailbox failure.
- Archive schema is version 4, with sequential transactional migrations in
  ArchiveStore.init. A durable diagnostics table requires a preserving migration,
  with active checkpoints, round states, bodies and arrival data unchanged.
- MCP `vorkurs_status` returns aggregate counts and transient indexError only.
  Bounded recent diagnostics can make investigation possible without shell access,
  using the existing authenticated read-only status route.

### Proposed scope for the implementation plan

Preserve bounded AppleScript message, brief message, compilation/execution stage
and source range when supplied; retain code and operation name. Capture UTC failure
time, dispatched duration (monotonic), deadline, mailbox/account identifiers,
metadata offset/requested count/pass, and outcome such as deferred. Record useful
launch/protocol failures without dumping request arguments or stderr indiscriminately.

Use a bounded local SQLite failure history (proposed latest 1,000 entries) rather
than an unbounded text log. Existing status counters remain intact; expose a small
recent subset through status. Details may include mailbox identifiers or text from
Mail itself; cap text length and exclude message bodies, raw request parameters,
credentials and script source. Generic UI summaries remain concise. No additional
Mail calls, retry-policy change, concurrency change or index reset is required.

Old errors cannot be assigned invented occurrence times or recovered descriptions.
Represent them as legacy/unknown-time if surfaced alongside new records. Preserve
history across successful retries, with current mailbox state distinguished from
past failures. Diagnostics persistence must not change worker scheduling or convert
successful Mail reads into failed jobs; define a bounded fallback for storage errors
in the plan.

### Validation and release requirements for the plan

- Wire round trips including old numeric-only replies and bounded detail fields.
- Fake worker detailed errors, deadlines, launch/protocol failures and unchanged
  cancellation/admission/timeout classifications; no real Mail failure injection.
- Temporary database migration from version 4 preserving an active round and
  checkpoints, failure timestamp/context persistence, retention and status limits.
- Existing one-worker scheduling tests, package suite and signed application build.
- Install only after plan approval and verification. Retain the prior app and a
  consistent pre-migration SQLite backup; an older app rejects newer schemas, so
  rollback must restore a matching app/database pair rather than only the app.
- A brief graceful app restart is needed to load the updated build. Preserve sync
  enabled and worker limit one, resume existing checkpoints, and verify status with
  the unchanged credential. No Mail restart or MailKit extension changes required.

No ARCHITECTURE.md, LIBRARIAN.md or repository AGENTS.md was found by filename
inventory. The user-provided AGENTS.md workflow requires explicit approval of
plan.md before implementation. This section is research for review, not approval
or an implemented feature.

### Additional requirement: bring existing Settings window forward

User added this requirement on 2026-12-10 to the diagnostics work. Every Settings
invocation must activate and bring the existing Settings window to the front,
restoring it if minimized; if closed, open it normally. Do not create duplicates.

Current `Vorkurs/App/VorkursApp.swift` uses a single SwiftUI Window with id
`settings`. The menu action sets regular activation policy, invokes openWindow,
and activates the app. It does not explicitly restore or make the existing
NSWindow key/front. SettingsWindowPresence already attaches to the actual NSWindow
and observes key/close notifications, so it provides a narrow integration point.
The implementation plan should preserve Dock/Cmd-Tab presence while open, return
to accessory mode on close, and avoid identifying windows by title or selecting an
unrelated window. Menu action and Command-comma should share the same behavior.
Acceptance covers closed, behind another app, minimized, and repeated invocation;
any open credential-edit sheet and unsaved draft must remain intact.

## Apple Notes and Things 3 — research (2026-12-10)

Status: **research ready for review; implementation not approved**. This section
supersedes the initial mention of Calendar in this request: the user clarified
that they meant **Apple Notes**, and explicitly requested all of search/read,
create, append, and edit/replace note contents. Calendar changes are out of scope.
The user reports enabling Things URLs. Things task/project reads and core writes
are the proposed scope; advanced task features remain subject to review below.

### Existing architecture and reusable evidence

- `Packages/VorkursCore/Sources/VorkursCore/MCP/ToolCatalog.swift` declares typed,
  strict-field tools. `ToolService.swift` validates arguments, gates writes using
  the current credential, and delegates to injected providers. Add independent
  Notes/Things providers here, following Calendar's dependency-injection pattern.
- `Archive/Operations.swift` already durably binds an operation key to a principal,
  kind and exact serialized payload. Repeated requests return the recorded state;
  interrupted executions recover as uncertain. Reuse this for new mutations.
  This prevents redispatch by Vorkurs; it is not an external-app transaction or
  a guarantee of exactly-once execution. There is currently no public generic
  operation-status tool, and all caught Calendar failures become uncertain.
  New operations should distinguish definite pre-dispatch rejection from uncertain
  post-dispatch outcomes without broadening this work into a Mail refactor.
- `Vorkurs/MailWorker/MailWorkerMain.swift`, `Mail/MailWorkerClient.swift`, and
  `Mail/MailPermission.swift` provide concrete patterns for a signed subprocess,
  fixed AppleScript handlers, descriptor arguments, bounded JSON pipes, deadline,
  cancellation, process reaping and Automation consent. The fixed script executes
  on the helper's main thread. Never interpolate caller text into executable code.
- The app is a native, hardened-runtime menu app, with an Apple Events entitlement
  and usage string currently describing Mail. A new helper needs explicit signing,
  embedding, purpose text and actual signed-identity consent verification.
- Relevant integration points: `Vorkurs/App/VorkursApp.swift`,
  `Vorkurs/Resources/Info.plist`, `Vorkurs.xcodeproj/project.pbxproj`,
  `Packages/VorkursCore/Package.swift`, `MCP/ConnectionProbe.swift`, tests,
  `docs/operation.md`, `docs/verification.md`, and `skills/vorkurs/SKILL.md`.
  Existing packaging copies the skill into the private distributable.
- No root/docs ARCHITECTURE.md or LIBRARIAN.md was present. This directory has no
  Git repository metadata; no clean-checkout or diff claim is made. Existing
  research and approved plan amendments are retained.

### Apple Notes: supported interface and important limits

Installed Notes version: **4.13**. Primary API evidence is the shipped dictionary:
`/System/Applications/Notes.app/Contents/Resources/Notes.sdef`.

| Object | Advertised public data/capabilities |
| --- | --- |
| Account | ID, name, upgraded flag, default folder, folders and notes |
| Folder | ID, name, parent account/folder, nested folders, shared flag |
| Note | ID, name, writable HTML body, read-only plaintext, folder, timestamps, password-protected/shared flags |
| Attachment | ID, name, content identifier, timestamps, URL metadata, containing note; save command |

Note titles normally derive from the first body line. Model title/content together
and verify actual readback; do not promise independent title and body fields.
Plaintext is a read representation, not a writable property. No public Notes
scripting interface in this dictionary exposes checklist items, tags, pinning,
lock/unlock, or a collaborator's edit permission. Presence in the dictionary
proves an advertised interface, not successful execution or fidelity on this Mac.

Read metadata first and report password-protected notes without attempting to
unlock them. Shared notes may be read if Notes exposes them; label their state.
Proposed initial mutation boundary excludes protected/shared notes and shared
destination folders/ancestors. Account/folder IDs must be explicit, since names
can repeat. Do not equate upgraded accounts or unshared folders with guaranteed
writability; source errors must remain visible.

**Editing is the main feasibility risk.** Appending typically means read HTML,
append a fragment, and assign the whole body. Replacing with plaintext-derived
HTML can discard tables, checklists, drawings, attachments, links, or formatting.
An empty attachment inventory alone does not establish that a note is safe to
rewrite. A parser accepting simple HTML also cannot prove that the scripting
representation exposes every native Notes feature.

The requested append/edit/replace operations remain requirements. The proposed
first implementation must prove a supported text-note subset using controlled
fixtures, return explicit unsupported-content errors outside that subset, and
never silently flatten rich notes. If that boundary cannot be established,
surface the limitation for review instead of claiming arbitrary Notes editing.
Creating a note in Vorkurs is useful provenance but not a permanent guarantee:
later changes in Notes or another device can add unsupported content.

Two scope options require human review before planning:

1. **Conservative initial support:** append/edit/replace only existing notes
   originally created by Vorkurs whose exported HTML, plaintext and modification
   timestamp still match its last verified snapshot. Require a tested simple-text
   subset and no protected/shared/attachment flags. Any observed external change
   blocks automated editing. This requires a small durable managed-note snapshot
   record; it is not a full Notes archive. It does **not** satisfy unrestricted
   editing of the user's pre-existing notes. Even this approach depends on the
   fixture evidence below and retains a concurrent-edit race.
2. **Broader existing-note editing:** first run disposable preservation experiments
   across the requested note types and account providers, then define the supported
   subset from evidence. Do not promise lossless general HTML replacement. If rich
   changes are invisible to every public observable, the API cannot enforce a
   reliable safe-to-edit check; return that result to the user rather than quietly
   narrowing the requested feature or using private databases.

The Oracle specifically rejects treating provenance plus a body hash as proof
of safety. The choice above is unresolved, not an accepted scope reduction.

Official Apple context: [creating/editing notes](https://support.apple.com/guide/notes/not9474646a9/mac)
describes first-line titles and account-dependent features;
[formatting notes](https://support.apple.com/guide/notes/apd1955d3b21/mac) demonstrates
the richer content model; [locked notes](https://support.apple.com/guide/notes/not28c5f5468/mac)
describes user authentication. An independent project's
[documented experiments](https://github.com/danielhopkins/apple-tools/blob/main/docs/apple-notes-api.md)
report attachment loss/checklist flattening on body rewrites and incomplete PDF
attachment enumeration. These reports are risk evidence, **not locally reproduced
results**. Our fixture gate is necessary regardless of those reports.

Proposed content contract: text input escaped into minimal HTML; plaintext reads
with attachment metadata; no arbitrary remote HTML rendering or resource loading.
Append and replacement require a freshly fetched version, rechecked immediately
before writing. Version includes identity, container, HTML, relevant flags and
modification time. This is optimistic conflict detection, not an atomic lock
against concurrent user/iCloud edits. Return the resulting ID/version and verify
the intended visible text after mutation; synchronization to other devices is
not proven by local success.

### Things 3: supported interface and URL trade-off

Installed Things version: **3.25**, bundle ID `com.culturedcode.ThingsMac`.
Local primary API evidence:
`/Applications/Things3.app/Contents/Resources/Things.sdef`.

- Public scripting exposes tasks, projects, areas, tags and lists; IDs, titles,
  notes, status, deadlines, modification dates and project/area relationships.
- `due date` is the deadline. `activation date` is read-only, with a separate
  `schedule ... for ...` command. Date-only scheduling needs its own contract;
  do not apply Calendar's timestamp representation indiscriminately.
- The dictionary includes private/experimental JSON and reorder properties.
  Exclude these from supported functionality, even though they are discoverable.
- The official [AppleScript command reference](https://culturedcode.com/things/support/articles/4562654/)
  documents reads and changes, and warns that built-in list names are localized.
  Use IDs resolved from the actual application, not hardcoded English list names.
- The official [AppleScript guide](https://culturedcode.com/things/support/articles/2803572/)
  identifies functionality limits, including headings/checklists for which
  Shortcuts provides additional support.
- The official [Things URL scheme](https://culturedcode.com/things/support/articles/2803573/)
  supports creates/updates and callbacks, but `search`/`show` navigate the UI
  rather than return task records. Existing-item mutations require an auth token.
  Unknown tags can be ignored; repetition and project-completion have documented
  restrictions. A successful URL launch is not proof of a successful mutation.

Recommendation: **AppleScript for Things reads and core writes; Things URLs for
item links**. The user's URL setting can remain enabled, but a token is not needed
for this recommended path and should not be requested or read. Automation consent
is separate from URL enablement. If URL-only features become required, revisit
the design with Keychain-only token storage, locally constructed allowlisted URLs,
callback correlation and readback. Never put tokens in MCP arguments, operation
payloads, logs, or generated links.

Proposed core operations: list containers/tags, bounded list/search/get tasks and
projects, create/update tasks and projects, explicit complete/reopen status,
notes, existing tags, container placement, start date and deadline where verified.
Resolve targets by ID and default unassigned new tasks to Inbox only after
verifying locale-independent resolution. Define omitted/clear/set patch semantics.
Use date-only YYYY-MM-DD values and validate host-zone interpretation. Defer
repeating-item manipulation, headings, checklists, deletion and bulk actions.
Project completion and unsupported fields must return an explicit result, not
silent success. Public scripting gives no atomic compare-and-swap protection.

### Recommended system shape and candidate MCP surface

Use one new signed Notes/Things helper with a closed set of handlers, separate
per-app admission queues and one active request per target application. A process
handles one bounded request, so stalled Notes operations do not block Things or
the app UI. Keep Mail's helper/indexer unchanged. Two helper targets remain an
alternative if signed-identity consent testing establishes a practical need.

Inject `NotesProviding` and `ThingsProviding` into ToolService. Live reads are
on demand; no second archive or background full-library indexing is proposed.
Reads must enforce scan/output/time limits, return incomplete/truncated coverage
and per-item errors, and avoid pretending an empty page proves no matches.
Use explicit account/folder/project filters, bounded pages and short-lived
continuations or a clear narrowed-search requirement. Final pagination mechanics
must be chosen after measuring the public scripting interface, not assumed from
Mail's SQLite-backed search. No direct access to private Notes/Things databases.

Candidate tools for plan review (names provisional):

- Notes: `notes_list_accounts`, `notes_list_folders`, `notes_search`,
  `notes_get_note`, `notes_create_note`, `notes_append_note`, `notes_update_note`.
  Replacement semantics must be explicit; text editing can submit the full
  resulting supported body with the fetched version. Folder creation/rename is
  possible but not required by the current request and is deferred.
- Things: `things_list_containers`, `things_list_tags`, `things_search`,
  `things_get_item`, `things_create_task`, `things_update_task`,
  `things_create_project`, `things_update_project`.
- Extend `vorkurs_status` with per-app installation, consent and last-probe state;
  do not launch applications or prompt for consent on routine status refresh.
  Extend Settings with explicit foreground connection/permission checks.

All writes require existing write-authorized MCP credentials and durable
operation IDs. Reads must not issue UI-navigation or mutation commands. Treat
all note/task text as untrusted data. Mutations validate first, durably claim just
before dispatch, and record returned IDs plus readback. A partially applied
multi-step task update or timeout after dispatch is uncertain, with known IDs
retained for reconciliation. Never automatically recreate, retry with a new key,
or roll back external changes. Keep consent errors distinguishable by target app.

### Evidence gaps and experiments needed before production claims

No Notes/Things user data was read or changed during this research. No token was
retrieved, consent dialog triggered, app installed or tests run. Local evidence
is source code, installed dictionaries and version metadata. Existing Calendar
verification records are not evidence for Notes or Things.

1. Through the actual signed helper, perform a foreground permission check and
   bounded read for each app; verify consent attribution across app relaunch.
2. Measure bounded Notes/Things queries, large-body failure handling, missing
   objects and localized list/container resolution. Decide honest pagination.
3. In a dedicated nonshared Notes fixture folder, test create/read/append/replace
   with Unicode, line breaks, `<`, `&`, quotes, empty content and title changes.
   Include externally created plain notes and rich fixtures with tables,
   checklists, PDF/image attachments, links and formatting. Establish detection
   limits and verify rejected updates leave content intact.
4. In a dedicated Things fixture project, verify create/read/update/complete,
   tags, container movement, start/deadline date semantics, clearing fields,
   timezone changes and retained unrelated fields. Verify project-specific rules.
5. Test stale versions, revocation, queued cancellation, timeout after mutation,
   partial success, crash recovery and duplicate operation IDs using fakes and
   helper fixtures; run existing regressions and signed build during implementation.
6. Verify authenticated MCP discovery/read/write authorization and readback;
   distinguish local app success from iCloud/Things Cloud and other-device sync.

Native Oracle consultation supports public scripting with process isolation,
optimistic versions and conservative Notes content boundaries. Librarian research
supports the Things AppleScript-first recommendation. Formal implementation
planning follows human review of this research, per the required workflow.

## Apple Reminders — additional research (2026-12-10)

The user added Apple Reminders to the same setup. The proposed new integrations
are now **Apple Notes, Things 3, and Apple Reminders**; existing Mail and Calendar
remain in place. This addition does not authorize implementation or automatic
sync between Things and Reminders. Research review and plan approval remain pending.

### Recommended approach and initial scope

Use **EventKit**, with a dedicated `RemindersService`/`RemindersProviding` provider
in the existing native app. Reuse Calendar's provider injection and authorization
patterns, but keep a separate event-store owner and reminder models. No AppleScript
helper, URL token, or extra network service is needed for Reminders.

Proposed initial capabilities:

- List reminder lists (EventKit calendars for entity type `.reminder`), including
  IDs, source/account labels and `allowsContentModifications`.
- List/search/get reminders with explicit list and completion-state filters;
  title, notes, priority, URL, start/due values, completion and recurrence metadata.
- Create and update nonrecurring reminders in an explicitly resolved writable
  list; complete/reopen through an explicit completion field.
- Support no date, date-only and timed due values distinctly. Use patch semantics
  that distinguish omitted fields from clearing a value.

Candidate tools: `reminders_list_lists`, `reminders_search`, `reminders_get`,
`reminders_create`, `reminders_update`. A separate completion tool is unnecessary
if update exposes an explicit completed boolean with the same version/operation
requirements. List creation/deletion, reminder deletion, cross-list moves, bulk
actions and recurring mutations are deferred in the proposed first scope.

Do not promise feature parity with the Reminders UI. Subtasks, tags, sections,
Smart Lists, assignment, attachments and flagged state require separate public
API evidence; they are not established by the inspected EventKit interfaces.
Read recurrence indicators and preserve unsupported data; reject writes to
recurring reminders initially, including completion, until next-occurrence
behavior is explicitly tested and supported.

### Permission and source evidence

The current app requests Calendar events through `requestFullAccessToEvents()`.
That does **not** grant Reminders access. Add a separate foreground Reminders
consent action using `requestFullAccessToReminders()` and an
`NSRemindersFullAccessUsageDescription` entry. Expose installation-independent
EventKit authorization/readiness in Settings and `vorkurs_status`. Routine status
checks must not request consent. Existing Calendar entitlement/signing settings
must be checked against the signed build's EventKit requirements; do not invent
a Reminders-specific entitlement.

Local primary evidence: Xcode SDK `EventKit.framework/Headers/EKReminder.h`,
`EKEventStore.h` and `EKCalendarItem.h`, beneath
`/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk/System/Library/Frameworks/`.

- `EKReminder` represents start/due dates as Gregorian `DateComponents`; a missing
  timezone represents a floating date. Omitting hour/minute/second expresses
  date-only/all-day semantics. Do not convert date-only values to UTC midnight
  or silently attach the host timezone to floating source values.
- Setting `isCompleted` true sets completion time; reopening clears it. Completed
  source items can nevertheless have no completion timestamp. Priority is 0–9:
  zero means unset; 1–4 high, 5 medium, 6–9 low.
- `saveReminder` requires an object belonging to the same event store and updates
  saved fields to current database values. Return a fresh snapshot after saving;
  distinguish local store success from other-device synchronization.
- Reminder fetches are asynchronous and return a whole matching array, not a
  native paginated stream. `cancelFetchRequest` suppresses the completion callback.
  An async adapter must finish its continuation exactly once on cancellation,
  including cancellation before the fetch identifier becomes available.
- Incomplete predicates filter by due-date range; completed predicates filter by
  completion-date range. These are different meanings and need distinct fields.
  A due-bounded search must not imply it includes undated tasks.

### Reliability, bounds and verification requirements

Keep EventKit object ownership confined to its provider/execution context and
cross boundaries using immutable Sendable snapshots. Use list/status/date
predicates to narrow reads before local text filtering. A response limit cannot
guarantee bounded EventKit allocation: the source fetch still returns its full
matching array. Measure realistic list sizes, apply deadlines/cancellation and
require narrower filters when necessary; report truncation and search coverage.

Reuse write-credential enforcement and the durable operation ledger. Re-fetch
before updating, compare a version covering modeled fields, source timestamps,
list and recurrence state, and preserve omitted/unmodeled properties. Version
checks are optimistic rather than atomic against Reminders/iCloud edits.
Classify pre-dispatch validation failures separately from uncertain saves; never
retry a possibly committed create under a new operation ID. Invalidate stale
snapshots on EventKit store changes and handle IDs that no longer resolve.

Implementation integration points: new `Reminders/` provider/models; existing
MCP catalog/service/probe; app Settings/model; Info.plist; provider and tool tests;
operation/verification docs and the Vorkurs client skill. No full Reminders archive
or background sync job is proposed.

Required fixtures: permission denial/revocation, read-only lists, undated and
date-only tasks, floating/timed dates, DST, clearing fields, complete/reopen,
preservation of unrelated properties, stale IDs/versions, duplicate operations,
fetch-cancel races and uncertain write recovery. Live acceptance uses a dedicated
test list through the signed app, with create/read/update/complete/reopen readback;
no user reminder was read or modified during this research.

Librarian and Oracle consultation agree with the EventKit approach and the above
date/cancellation boundaries. Additional documented recurrence limitation: only
the first incomplete occurrence is obtainable; completing it exposes the next.
Do not reuse Calendar's event-span contract or promise future-instance enumeration.
Calendar-item IDs can become invalid after a full sync; require rediscovery rather
than silently substituting an item with the same title.

Primary online references checked for this addition:

- [Reminders authorization](https://developer.apple.com/documentation/eventkit/ekeventstore/requestfullaccesstoreminders(completion:))
  and [usage-description key](https://developer.apple.com/documentation/bundleresources/information-property-list/nsremindersfullaccessusagedescription).
- [EKReminder](https://developer.apple.com/documentation/eventkit/ekreminder),
  [due date components](https://developer.apple.com/documentation/eventkit/ekreminder/duedatecomponents),
  and [completion semantics](https://developer.apple.com/documentation/eventkit/ekreminder/iscompleted).
- [Retrieval](https://developer.apple.com/documentation/eventkit/retrieving-events-and-reminders)
  and [fetch cancellation](https://developer.apple.com/documentation/eventkit/ekeventstore/cancelfetchrequest(_:)).
- [Recurring reminders](https://developer.apple.com/documentation/eventkit/creating-a-recurring-event).

## UI/UX modernization and project purpose — 2026-12-10

The user clarified the overall purpose: an ultimate macOS MCP server for Dot,
providing access to important Mac capabilities to improve its assistance. The
current requested integration set is Mail, Calendar, Notes, Things 3 and Reminders.
This directs extensible capability/status/access design without authorizing every
possible future integration or changing existing grants.

Detailed source audit, live UI observations, Basic Apple Guy references, native
macOS guidance, proposed information architecture and access-model implications
are in [UI/UX research](docs/ui-research.md). The user confirmed Basic Apple Guy
as the visual reference. The installed General, Connections, Archive and empty
Send approvals screens were visually inspected in this turn; no settings or
credentials were changed. Full keyboard/VoiceOver and native redesign acceptance
remain unverified.

Recommendation: a compact native menu plus a sidebar management window with
Overview, Integrations, Clients, Activity and Approvals; infrequent preferences
remain in Settings. Adopt restrained color and precise composition, retaining
native controls and stable text surfaces. Keep Mail indexing diagnostics inside
Mail detail. Separate service availability, integration readiness and verified
Dot access. Existing client permissions must not silently expand when new
integrations are installed; per-integration grants are proposed for plan review.

The source audit also found expired approval feedback can misleadingly dismiss
as successful when the database update records no approval; the server still
refuses expired sends. Include this behavior, contextual errors and approval
discoverability in the eventual plan. No implementation has begun.
