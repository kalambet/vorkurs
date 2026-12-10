# Amendment G integration fixtures

The live fixtures were cleaned up on 2026-12-10. The private Notes test folder
with four notes and the private iCloud Reminders test list with one reminder
were removed. The Things test project and its recorded tasks were verified in
Trash, including the repeating task and the task created outside the project.
The original Things ID had already disappeared during repeat conversion.

The separately signed fixture app was built under `work/integration-fixtures`. It
uses the Vorkurs and AutomationWorker signing identifiers, starts no MCP
listener, opens no Vorkurs archive, and reports only counts, test booleans and
disposable fixture IDs. The production helper excludes test commands. Use
`build.zsh` in that directory with the Apple Development signing identity.

| Check | Evidence |
| --- | --- |
| Notes signed readiness | Account count returned through the signed helper. |
| Things 3 signed readiness | Version 3.25 and list count returned through the same helper. |
| Reminders signed readiness | EventKit full access read ten lists, all writable. No writable local list was found. |
| Notes text writes | In the approved private iCloud fixture folder, creation, append and replacement passed on a new text note. Unicode, escaped punctuation and title changes survived readback. |
| Notes table, link and image | Adding a table and link changed the exported HTML and modification date. A generated image also changed both and appeared in the attachment inventory. |
| Notes native checklist | Converting the disposable note's body line in the native editor changed the exported HTML and modification date. The plaintext hash and zero attachment count were unchanged. |
| Notes native drawing | A Markup gesture added an embedded object in the open editor. The public snapshot changed its modification date and kept its exported HTML, plaintext hash and zero attachment count. The object did not survive reopening, so a saved drawing remains unverified. |
| Notes PDF attachments | The first PDF added to the rich note changed its modification date while exported HTML and attachment count stayed the same. In the rapid follow-ups, the first PDF on a new plain note changed HTML and plaintext with a one-second timestamp difference. Four distinct additions to the rich note each changed at least one of HTML, plaintext and attachment count. Three shared their preceding snapshot's modification timestamp. These checks do not establish that the modification timestamp alone catches external edits. |
| Notes production capture | The private disposable note was created. Its original account-collection lookup failed. The corrected account ownership check and note-ID lookup returned the expected title, full text and folder. |
| Things live writes | Updating the fixture project, explicitly assigning its task, setting dates, completing and reopening passed. Both attempts to clear the deadline failed. The observed AppleScript Inbox ID is `TMInboxListSource`, which resolves without using a list title in production. |
| Things production capture | With explicit project assignment, a new fixture task returned the expected title, notes and project ID. The earlier attempts exposed two ways that creation could return an ID without reliable placement. |
| Things native repeat conversion | Enabling Repeat After Completion on the existing disposable task changed its ID. The old ID no longer resolved and the same title resolved to a different ID in the same project. The native Repeating list confirmed the new schedule. The fixture still appeared in later readings after choosing Stop, so stopping the schedule remains unconfirmed. A client must not follow a stale ID by matching titles. A general repeat-state check and the managed-item update guard remain unverified. |
| Reminders live writes | A private iCloud list and disposable reminder were created. Date-only, floating time, completion/reopen and separate-store readback passed. The iCloud source is selected from writable Reminders lists, including EventKit's MobileMe source type. |
| Reminders time zone | A separate store read back the submitted Los Angeles instant as a local time with no zone identifier. Vorkurs rejects new zoned writes before saving to avoid losing the requested zone. |
| Reminders production write service | A separate EventKit store edited the disposable reminder. The production service rejected the stale version, preserved the existing title and external notes, and completed and reopened the reminder using fresh versions without changing its notes or due date. This exercised the provider directly and did not go through MCP. |

Run each write fixture once unless its output proves it did not create an item.
Do not act on a similarly named pre-existing folder, project or list. Preserve
IDs after any partial result. The signed fixture's local result file keeps the
disposable object IDs for reconciliation and cleanup. The corrected Notes
readback reused the original capture ID, and the Things resume check reused the
original project and task IDs.

## Acceptance gates

- **Notes:** verify text creation, append and replacement independently, with
  Unicode, special characters, blank lines and changes to the first line.
  Compare Notes' visible result, plaintext, exported body and modification time.
  The observations above include checklist conversion, tables, links, drawings,
  PDFs and images. The fixture observed repeated timestamps and incomplete rich
  exports. Verification of saved drawings, externally created plain notes and
  production rejection/preservation of unsupported content remains open for
  future append/replacement support. The approved release exposes only reading
  and plain-text creation for Notes.
- **Things:** verify Inbox by native ID, explicit project/area containment,
  creation, updates, dates, clearing, tags, completion/reopen and external edits.
  The Repeat After Completion conversion invalidated this task's original ID.
  Verify the managed-item guard and unsupported recurrence paths before
  enabling updates. Deadline clearing remains unresolved.
- **Reminders:** date-only, floating, completion, reopening and separate-store
  readback passed in the approved private list. Zoned writes fail preflight
  because the native list drops the zone. The stale-source check passed against
  the production service. MCP dispatch, operation replay and Dot access remain
  part of the end-to-end gate.
- **Dot:** use the selected client's real authenticated connection once the
  signed production build is ready. Test discovery, access denials and a
  fixture read or write for each new integration before claiming availability.
