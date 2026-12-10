# Archive coverage

Vorkurs caches metadata and accessible message bodies from Mail's configured
accounts and local mailboxes, without a date cutoff. It does not establish that
all server-side email has been downloaded into Mail. The archive is not an atomic
snapshot while Mail changes during scanning.

Distinguish metadata records, cached bodies, pending/unavailable bodies, observed
mailbox memberships, failed/unscanned mailboxes and last reconciliation. Membership
counts are not unique-message counts. A message can have metadata without a body.

Empty body results can be ambiguous and are not automatically declared complete.
Source disappearance does not immediately delete cached content. Preserved history
is labelled source-missing when confirmed as no longer resolvable; it can still be
searched. Mailbox/account access failures must not be described as deletion.

Search cursors are bound to a query and archive revision. Restart the search if
indexing invalidates a cursor. Search has bounded pages; body retrieval has character
offsets. Do not confuse pagination limits with an archive-age restriction.

Cached attachment names are metadata only. Attachment bytes/OCR and semantic
embeddings are not part of this version. A cached archive is not a guaranteed
backup of email that was deleted before it was indexed.
