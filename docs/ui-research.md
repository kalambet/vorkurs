# Vorkurs UI/UX modernization research

2026-12-10. Research and design proposals only; no implementation approval.

## Product purpose

The user clarified the project goal: build an ultimate macOS MCP server that Dot
can use to access the important parts of the Mac and become a more capable
assistant. Vorkurs is the native place to connect those capabilities, control
access, inspect readiness and resolve problems. Dot remains the conversational
surface; Vorkurs need not duplicate Mail, Notes or task-management applications.

Current requested scope is Mail and Calendar already present, with Notes, Things
3 and Reminders under research. Broader purpose guides the architecture; it is
not blanket authorization to expose every local data source or add arbitrary
script execution. No new integrations beyond those requested are proposed here.

Design should answer three questions quickly:

1. What can Dot access and do?
2. What needs my attention before that works?
3. Did a requested action succeed, fail, or have an uncertain outcome?

## Evidence and limits

Inspected the installed `/Applications/Vorkurs.app` through CUA on 2026-12-10:
screenshots and accessibility trees for General, Connections, Archive and the
empty Send approvals tab. Restored the original Archive tab. No service state,
sync control, credential, permission or personal content was changed. This
supersedes earlier inability to acquire the window, but does not establish full
keyboard/VoiceOver or sheet correctness.

Source review covered `Vorkurs/App/VorkursApp.swift` and relevant operation state.
The previous `docs/ui-review.md` describes an older baseline and records its fixes;
its resolved findings must not be repeated as current failures. Current native
forms, typed lifecycle states, per-action busy guards, observable main-actor
state, explicit progress labels and window-reopening support are foundations to
retain. This is a modernization of a working app, not a reason to rewrite its
Mail indexer or transport.

## Current UI findings

### [HIGH] Information architecture: Mail details dominate the primary screen

**File:** `Vorkurs/App/VorkursApp.swift:486`, `:507`, `:559`.
**Rule:** Native hierarchy and progressive disclosure.

General mixes server address, launch behavior, permissions, extension packaging,
shared storage and reconciliation counters. The live screen confirms lengthy
grouped forms, with technical Mail detail taking substantial space. Archive is a
top-level peer of Connections while integrations have no common home.

**Fix:** Put operational work in a sidebar management window. Move archive,
arrivals, maintenance and reconciliation into Mail's detail page; disclose
technical diagnostics below a concise capability/health summary.

### [HIGH] Approval feedback: an expired request can appear approved

**File:** `Vorkurs/App/VorkursApp.swift:446`, `:603`;
`Packages/VorkursCore/Sources/VorkursCore/Archive/Operations.swift:26`.
**Rule:** Accurate action outcomes and explicit expiry.

An open selected approval can outlive its ten-minute validity. The persistence
method can affect zero rows without reporting failure while the UI dismisses the
sheet. Server-side sending still rejects expired approval; this is misleading
feedback, not evidence that an expired request can be sent.

**Fix:** Show exact expiry and requesting client, disable expired approval,
return whether approval was recorded, and keep an expired/error state visible
when it was not. Verify with a deterministic clock/fixture, not a real email send.

### [MEDIUM] Readiness conflates running service with usable client access

**File:** `Vorkurs/App/VorkursApp.swift:103`, `:154`, `:489`, `:541`.
**Rule:** Truthful, distinct availability states.

The menu primarily reports server lifecycle and cached message count. A credential
in Connections does not prove Dot authenticated or can reach the endpoint.

**Fix:** Separate local server state, endpoint verification, per-integration
readiness and last verified client activity. Include timestamps/scope for probes.
Never display "Dot connected" based on a credential label or localhost check.

### [MEDIUM] Errors lack ownership and reliable resolution

**File:** `Vorkurs/App/VorkursApp.swift:185`, `:350`, `:413`, `:590`.
**Rule:** Actionable contextual error handling.

A shared error string collects failures from multiple subsystems. Successful
actions do not consistently clear their errors; a successful Mail probe can
clear an unrelated error. This becomes more confusing with five integrations.

**Fix:** Give issues an integration/action, time, current/resolved state and
specific recovery action. Overview summarizes attention; detail/Activity carries
the explanation. Clear only the issue that the successful operation resolved.

### [MEDIUM] Credential controls need stronger context

**File:** `Vorkurs/App/VorkursApp.swift:532`, `:538`, `:553`, `:654`.
**Rule:** Clear access consequences and contextual accessible labels.

Creation accepts an empty name; Revoke acts immediately and repeated Revoke
buttons lack the client-specific accessible label already used by Edit. The live
Connections page prioritizes a new-credential form over the existing relationship.
The single "Allow writes" switch grows less informative as integrations expand.

**Fix:** Lead with existing clients and their access summary, with an explicit Add
client action. Validate names, label actions by client and give revocation a
targeted confirmation explaining the affected connection. Propose per-integration
grants as a real backend change, not decorative switches pretending to enforce it.

### [MEDIUM] Pending approvals are difficult to discover in a background app

**File:** `Vorkurs/App/VorkursApp.swift:99`, `:583`.
**Rule:** Timely, comprehensible attention cues.

Only the approval tab reveals waiting requests; the menu has no count or direct
route. The inspected empty state is a single sentence with no explanation of
what will appear there.

**Fix:** Add a textual waiting count and direct route from the menu/Overview.
Use a useful native empty state. Notifications are an optional later preference,
not an automatic new permission or a reason to steal keyboard focus.

**Source review summary:** HIGH 2, MEDIUM 4, CRITICAL 0. Research verdict:
REQUEST CHANGES for the proposed modernization. Findings are not a claim that the
installed app is unusable. Native VoiceOver behavior and measured contrast remain
unverified; grouped AX text merits testing but is not itself proof of a failure.

## Proposed information architecture

Use a normal, resizable native management window with a sidebar and toolbar.
Start around 900 × 620 points as a design hypothesis, then validate smaller
windows and large text. Keep a compact native MenuBarExtra menu for fast access.

| Destination | Primary content | Detail kept subordinate |
| --- | --- | --- |
| Overview | Server availability, client verification, integrations needing attention, pending approvals | Probe timestamps and reachability details |
| Integrations | Mail, Calendar, Notes, Things, Reminders | Permission repair, supported actions, limits, freshness/coverage, per-app diagnostics |
| Clients | Dot and other explicitly configured clients, access summary, credential lifecycle | Sessions/last authenticated activity when actually recorded |
| Activity | Recent operation types, client, integration, time and outcome | Diagnostic detail and uncertainty reconciliation |
| Approvals | Exact prepared messages and decision/expiry state | No generic approval added for every ordinary write |

Application Settings remains the place for infrequent preferences such as launch
at login and diagnostic retention. Command-comma opens Settings; Open Vorkurs
opens the management window. Preserve single-window reopening and attached-sheet
behavior while separating these roles. Preserve menu-based Start/Stop and Quit.
Stopping the server must clearly explain that it also pauses synchronization.

Each integration uses the same structure but truthful, different content:

- **Mail:** archive freshness/coverage and read failures; pause/resume and advanced
  maintenance; draft/write capability; local send-approval policy.
- **Calendar:** EventKit permission, available calendars and personal-event limits.
- **Notes:** Automation permission, read/create capabilities and the unresolved
  preservation boundary for existing-note append/replacement. Do not market
  unrestricted editing before the research gate is resolved.
- **Things:** installed/available state, Automation permission, supported task/
  project fields. URL enablement and Automation permission are distinct.
- **Reminders:** separate EventKit permission, list access, ordinary reminder
  operations and recurrence/advanced-feature exclusions.

Every page should distinguish Disabled, Not set up, Permission needed, Ready,
Unavailable and Degraded. Show user intent, OS permission and client access as
separate concepts. "Ready" needs a defined evidence threshold and timestamp;
"Not checked" is preferable to inferred success.

## Access model aligned with the larger goal

Oracle recommendation: evolve the current `canWrite` flag toward per-integration
Off/Read/Read & write grants, plus a separate Mail-send capability/policy. Keep
the number of permissions understandable; do not make a switch for every method.

Migration proposal: retain existing Mail/Calendar rights without rotating tokens;
new Notes/Things/Reminders grants start Off. Adding a provider must not silently
expand what previously issued credentials can read. Show a migration summary and
allow the user to grant Dot the requested additions explicitly. This is a proposal
for the eventual plan, not an access change made during research.

The server must enforce current grants at invocation and test downgrades/revocation.
Filtered tool discovery improves clarity but is not authorization. Revocation
cannot undo actions already accepted by another app. Status and diagnostics also
need filtering so integration metadata does not escape its access boundary.

Activity should explain succeeded, rejected, pending and uncertain outcomes with
reconciliation guidance. Reuse operation records where possible; do not create a
second copy of message/note/task bodies or secret URLs to fill a feed. Read-request
history and last-client-use evidence are new backend capabilities if selected;
the present operation ledger does not already provide a complete activity audit.

## Visual references: Basic Apple Guy

The user confirmed **Basic Apple Guy**. Reviewed primary posts via Librarian and
visually inspected the supplied source images through the browser. The following
are our design interpretations, not a claim that the artist prescribes app UI.

| Reference | Observed/author-described quality | Appropriate translation |
| --- | --- | --- |
| [Commander](https://basicappleguy.com/basicappleblog/command) | Detailed hardware silhouettes form one recognizable command symbol; restrained stone/navy and light/dark alternatives | A precise original emblem or onboarding illustration; quiet everyday controls |
| [Gradients of April 2025](https://basicappleguy.com/basicappleblog/gradients-april-2025-edition) | The inspected April03 composition has diffuse warm amber/russet, powder blue and deep indigo; the post emphasizes calm minimalism | A small static gradient field on Overview or welcome/empty artwork, separated from operational text |
| [M2 MacBook Air Schematic](https://basicappleguy.com/basicappleblog/m2-macbook-air-schematic) | Detailed components, symmetry and selective highlighting; inspected image combines subdued hardware with amber/violet | Precision, alignment and detail on demand; a simple assistant → Vorkurs → apps explanation, not a schematic dashboard |

Recommended direction: **quiet native macOS, with restrained expressive color**.
Use the existing Vorkurs/Bauhaus identity as a starting point instead of replacing
it by default. Keep system typography and control behavior; reserve brand color
for a small original illustration, accent or icon. Use stone/neutral reading
surfaces, muted indigo/blue and a modest warm accent. Meaningful status uses text
and symbols, never color alone. No third-party artwork is bundled or copied into
the app or concept. Attribution/permission would need separate consideration if
the user later requests actual reuse.

Avoid full-window wallpaper, rainbow integration cards, glowing status labels,
perpetual animation or low-contrast glass behind diagnostics. The influence is
composition and craft, not imitation of a particular wallpaper.

## Native design and accessibility constraints

Apple's current [menu-bar guidance](https://developer.apple.com/design/human-interface-guidelines/the-menu-bar)
supports a compact menu with a template symbol and another route into the app.
Its [sidebar guidance](https://developer.apple.com/design/human-interface-guidelines/sidebars)
supports stable top-level navigation, while [Settings guidance](https://developer.apple.com/design/human-interface-guidelines/settings)
keeps infrequent preferences apart from everyday tasks.

[Materials guidance](https://developer.apple.com/design/human-interface-guidelines/materials)
places Liquid Glass in navigation/controls rather than content cards. Prefer
native system adoption; `.ultraThinMaterial` is not a synonym for the Liquid
Glass API. Keep text-heavy content on stable reading surfaces. Do not custom-build
native toggles, menus, focus behavior or window chrome for the visual theme.

Use [Apple accessibility guidance](https://developer.apple.com/design/human-interface-guidelines/accessibility)
for light/dark contrast, non-color cues, semantic type and system preferences.
Acceptance must cover keyboard-only navigation, VoiceOver rows/actions, focus
restoration, long client names/recipients, narrow windows, large text, Reduce
Motion, Reduce Transparency and Increase Contrast. Apply macOS-native control
metrics rather than copying iOS touch-target rules to desktop controls.

## Research concept and next decisions

An in-conversation concept illustrates the sidebar, Overview, Notes detail,
client access editor, Activity and approval empty state. Every state is labeled
illustrative, and all interactions are local presentation only. It is not a
SwiftUI implementation, screenshot of future functionality, or proof of native
layout/accessibility. The proposed permissions and readiness evidence require
backend work. Header color intensity is adjustable for visual comparison.

Recommended sequence for the future plan:

1. Settle the integration/capability/permission state contract and access migration.
2. Resolve Notes editing preservation experiments and integration feasibility.
3. Fix approval expiry feedback and contextual error ownership.
4. Introduce the native sidebar with Overview and integration details, retaining
   working services and the existing menu lifecycle.
5. Add Clients/Activity evidence and polish typography, spacing and original art.
6. Verify real native behavior and Dot's authenticated end-to-end use, keeping
   live-write fixtures separate from personal data.

Open review choices: accept this information architecture and restrained color
direction; choose the Notes existing-content preservation scope; decide whether
per-integration client grants belong in the same initial implementation or a
required preceding slice. A plugin marketplace, generic automation engine,
cross-app task sync and integrations beyond the requested five are not proposed.

This document records research. The required Research → Plan → Annotate →
Implement review gates remain in force; no application code was changed.

## Visual identity refinement — user direction, 2026-12-10

The user wants their work to share a mix of **Basic Apple Guy and Constructivism**,
while preserving Vorkurs's Bauhaus theme. Apply that direction to this project's
UI and icon family. It is not authorization to modify their other projects.

The supplied menu-bar reference is a monochrome orbital/network-like mark: an
open circular outline and a few small circular nodes. It is useful as a reference
for simplicity and connected capabilities, not a requirement to trace its exact
paths or assume its original identity. At menu-bar size, its smallest loops and
gaps could lose clarity; compare simpler original variants at actual size.

Inspected the current foreground app-icon asset and generator: a red circle,
blue rectangle, warm ivory plane and strong dark diagonal. Those already provide
the geometric foundation worth preserving. The foreground asset alone is not the
final rendered app icon; Icon Composer supplies its background/appearance.

Recommendation: **Constructivist composition, Bauhaus geometry, and the subtle
color/material finish seen in the selected Basic Apple Guy references.** Use
asymmetry, a purposeful diagonal and a small set of circles/planes; retain
ivory/charcoal, vermilion and restrained blue. Develop soft shading and careful
depth inside the icon rather than replacing it with a generic multicolor orb.
Keep operational UI native, calm and legible; the strongest expression belongs
in the app icon and original overview/onboarding art.

Design the menu glyph and app icon as siblings with one recognizable underlying
silhouette. The menu glyph is an optical reduction, not a tiny full-color app
icon: monochrome template rendering, simplified negative space, no gradients or
tiny schematic details. Status belongs in the menu's text/symbols and accessible
label; avoid changing the brand silhouette into unrelated symbols for each state.

The next icon pass should compare 2–3 original paired directions: an orbital
connection mark like the reference, a simplified version of the existing
circle/diagonal composition, and a synthesis if useful. Select on recognition at
small size and relationship to the existing icon, not just large artwork appeal.
No assets were generated or replaced in this research update.
