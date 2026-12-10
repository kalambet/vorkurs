# Vorkurs Settings and menu review

2026-12-09. Source audit of all user-facing views in Vorkurs/App/VorkursApp.swift,
plus server, Calendar and ingestion state providers. Findings below describe the pre-change baseline.
Native visual/VoiceOver verification is pending; prior CUA inspection timed out.
This review follows the apple-reviewer skill's native-control and state-correctness
standards, adapted to macOS (not iOS touch-target rules).

### [HIGH] Controls: Opposing lifecycle actions remain simultaneously enabled

**File:** `Vorkurs/App/VorkursApp.swift:28`
**Rule:** SwiftUI review standards — single source of truth and concurrency correctness.

The menu always shows Start server and Stop server; Archive always shows Resume
indexing and Pause indexing (lines 290–291). Neither pair reflects transition state.
Repeated clicks can start overlapping model-level tasks even where underlying
actors guard some operations.

**Fix:** One Start/Stop service menu item and one Pause/Resume sync button, derived
from typed backend state. During transition show Starting…, Stopping…, Pausing…
or Resuming… and disable that control. Guard actions in the model as well as UI.
Keep service availability and sync activity distinct: pausing sync must preserve
cached search and Calendar service. Explain that stopping the service also stops sync.

### [HIGH] Progress: No phase progress or durable counts

**File:** `Vorkurs/App/VorkursApp.swift:281`
**Rule:** Native progress controls; truthful loading, paused, empty and error states.

Archive shows status strings and aggregate cache counts but cannot show progress
through a finite metadata/content sync round. Strings cannot safely drive the new
phase bar or lifecycle control.

**Fix:** Native linear ProgressView with “Step 1 of 2 — Metadata” / “Step 2 of 2 —
Message content”, completed/total work and a concise current activity. During
inventory discovery show indeterminate progress. Metadata can show completed
mailboxes out of round participants plus the number of messages inventoried;
content shows completed bodies out of the round's eligible jobs. Label estimated
message totals as estimates. Never treat deferred work as successfully imported or
invent a combined time-weighted percentage. Keep durable progress visible when
paused, and display deferred/error counts when a round finishes incompletely.

### [HIGH] Permissions: Calendar display relies on unstable string formatting

**File:** `Vorkurs/App/VorkursApp.swift:88`
**Rule:** Explicit state modeling; comprehensible error/permission states.

The UI expects strings such as fullAccess, but CalendarService.permission uses
String(describing:) for EKAuthorizationStatus. Actual status calls have returned
EKAuthorizationStatus(rawValue: 3). The UI can display this implementation detail
and cannot reliably determine whether Grant Calendar access is useful.

**Fix:** Map the enum explicitly to stable permission values and user-facing labels.
Show the grant action only when requesting permission is meaningful. For denied
access, show the supported route to system settings; for granted access, show the
status instead of an unnecessary grant button. Preserve MCP status compatibility.

### [MEDIUM] Actions: Long operations have no busy-state protection

**File:** `Vorkurs/App/VorkursApp.swift:257`
**Rule:** Task lifecycle, feedback, and prevention of duplicate work.

Mail check, credential creation, backup, rebuild and retry actions launch tasks
without UI busy indicators or model-level reentry guards. For example, another
credential can replace the displayed one-time token before it is copied.

**Fix:** Audit each action's valid states. Show Checking…, Backing up…, Rebuilding…
where appropriate and disable repeat activation while that action is running.
Keep Create disabled while an uncopied credential is displayed; retain distinct
Copy and Revoke semantics. Make Mail check mutually exclusive with active sync.
Do not show Retry unavailable bodies as actionable when none exist. Clear resolved
errors after successful retries without erasing unrelated failures.

### [MEDIUM] Approval sheet: Fixed dimensions constrain long header text

**File:** `Vorkurs/App/VorkursApp.swift:329`
**Rule:** SwiftUI layout standards — flexible content and accessible reading.

The approval sheet has a fixed 620×520 frame and only the message body scrolls.
Long recipient lists and subjects can consume the available space and hide other
message details or actions.

**Fix:** Use a resizable/minimum-size native sheet with a scrollable message-detail
region and persistent approval actions. Verify keyboard focus and VoiceOver; keep
Approve and Deny as separate choices, not a toggling state control.

## Control inventory

| Surface | Audit disposition |
| --- | --- |
| Menu Settings / Quit | Keep distinct navigation/application actions |
| Menu Start / Stop | Replace with one state-driven action |
| Launch at login | Already one native Toggle; preserve approval-needed feedback |
| Calendar permission | State-dependent status/action |
| Mail access check | Rename for one-message scope; one action with busy state |
| Credential Create / Copy / Revoke | Distinct actions; retain, with appropriate state guards |
| Archive Resume / Pause | Replace with one state-driven action |
| Retry bodies / Rebuild / Backup / Show in Finder | Distinct maintenance actions; retain with valid/busy states |
| Review missing records / Confirm removal / Cancel | Keep native two-step review and destructive confirmation |
| Send approval list / Approve / Deny | Distinct decisions; retain, prevent repeat submissions |

## Review Summary

HIGH: 3; MEDIUM: 2; CRITICAL: 0; LOW: 0. Verdict: REQUEST CHANGES.
First establish typed service/sync states and durable phase progress so the controls
and progress bar accurately represent the running work.

## Approved implementation follow-up

All five source findings addressed: typed single lifecycle actions, durable native
phase progress, explicit Calendar authorization mapping, per-action busy guards,
and scrolling approval details with persistent actions. Maintenance operations
require fully paused sync; resume excludes ongoing maintenance. Native visual and
VoiceOver checks remain pending until the installed build is inspected.
