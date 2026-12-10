on ping()
    with timeout of 30 seconds
        tell application "Mail" to return count of accounts
    end timeout
end ping

on listAccounts()
    with timeout of 30 seconds
        tell application "Mail"
            set rows to {}
            repeat with acct in accounts
                set end of rows to {id of acct, name of acct, email addresses of acct}
            end repeat
            return rows
        end tell
    end timeout
end listAccounts

on inventory()
    with timeout of 30 seconds
        tell application "Mail"
            set rows to my walkBoxes(mailboxes, "local", {})
            repeat with acct in accounts
                set rows to rows & my walkBoxes(mailboxes of acct, id of acct, {})
            end repeat
            return rows
        end tell
    end timeout
end inventory

on walkBoxes(boxes, accountID, parentPath)
    set rows to {}
    tell application "Mail"
        repeat with boxRef in boxes
            set fullPath to parentPath & {name of boxRef}
            set end of rows to {accountID, fullPath, count of messages of boxRef}
            set rows to rows & my walkBoxes(mailboxes of boxRef, accountID, fullPath)
        end repeat
    end tell
    return rows
end walkBoxes

on resolveBox(accountID, pathParts)
    tell application "Mail"
        if accountID is "local" then
            set candidates to get every mailbox
            set candidateNames to get name of every mailbox
        else
            set accountList to get every account
            set accountIDs to get id of every account
            set matchedAccount to missing value
            repeat with i from 1 to count of accountIDs
                if (item i of accountIDs as text) is (accountID as text) then
                    set matchedAccount to item i of accountList
                    exit repeat
                end if
            end repeat
            if matchedAccount is missing value then error "Account not found" number -2803
            set candidates to get every mailbox of matchedAccount
            set candidateNames to get name of every mailbox of matchedAccount
        end if
        set pathCount to count of pathParts
        set matchedBox to missing value
        repeat with depth from 1 to pathCount
            set wantedName to item depth of pathParts as text
            set matchedBox to missing value
            repeat with i from 1 to count of candidateNames
                if (item i of candidateNames as text) is wantedName then
                    set matchedBox to item i of candidates
                    exit repeat
                end if
            end repeat
            if matchedBox is missing value then error "Mailbox path not found" number -2804
            if depth < pathCount then
                set candidates to get every mailbox of matchedBox
                set candidateNames to get name of every mailbox of matchedBox
            end if
        end repeat
        if matchedBox is missing value then error "Empty mailbox path" number -2805
        return matchedBox
    end tell
end resolveBox

on mailboxCount(accountID, pathParts)
    with timeout of 30 seconds
        set boxRef to my resolveBox(accountID, pathParts)
        tell application "Mail" to return count of messages of boxRef
    end timeout
end mailboxCount

on metadataBatch(accountID, pathParts, firstIndex, batchSize)
    with timeout of 30 seconds
        try
            set boxRef to my resolveBox(accountID, pathParts)
        on error number code
            error "Mailbox resolution failed" number code
        end try
        tell application "Mail"
            try
                set total to count of messages of boxRef
            on error number code
                if code is -1728 then error "Metadata stage failed" number -2810
                error "Mail operation failed" number code
            end try
            if firstIndex > total then return {total, {}}
            set lastIndex to firstIndex + batchSize - 1
            if lastIndex > total then set lastIndex to total
            try
                set identifiers to id of messages firstIndex thru lastIndex of boxRef
            on error number code
                if code is -1728 then error "Metadata stage failed" number -2811
                error "Mail operation failed" number code
            end try
            try
                set rfcIDs to message id of messages firstIndex thru lastIndex of boxRef
            on error number code
                if code is -1728 then error "Metadata stage failed" number -2812
                error "Mail operation failed" number code
            end try
            try
                set subjects to subject of messages firstIndex thru lastIndex of boxRef
            on error number code
                if code is -1728 then error "Metadata stage failed" number -2813
                error "Mail operation failed" number code
            end try
            try
                set senders to sender of messages firstIndex thru lastIndex of boxRef
            on error number code
                if code is -1728 then error "Metadata stage failed" number -2814
                error "Mail operation failed" number code
            end try
            try
                set sentDates to date sent of messages firstIndex thru lastIndex of boxRef
            on error number code
                if code is -1728 then error "Metadata stage failed" number -2815
                error "Mail operation failed" number code
            end try
            try
                set receivedDates to date received of messages firstIndex thru lastIndex of boxRef
            on error number code
                if code is -1728 then error "Metadata stage failed" number -2816
                error "Mail operation failed" number code
            end try
            try
                set readFlags to read status of messages firstIndex thru lastIndex of boxRef
            on error number code
                if code is -1728 then error "Metadata stage failed" number -2817
                error "Mail operation failed" number code
            end try
            try
                set flags to flagged status of messages firstIndex thru lastIndex of boxRef
            on error number code
                if code is -1728 then error "Metadata stage failed" number -2818
                error "Mail operation failed" number code
            end try
            set headerRows to all headers of messages firstIndex thru lastIndex of boxRef
            set messageSizes to message size of messages firstIndex thru lastIndex of boxRef
            set checkIDs to id of messages firstIndex thru lastIndex of boxRef
            if identifiers is not equal to checkIDs then error "Mailbox changed during batch; retry" number -2700
            set rows to {}
            repeat with i from 1 to count of identifiers
                set messageIndex to firstIndex + i - 1
                set msg to message messageIndex of boxRef
                if id of msg is not (item i of identifiers) then error "Mailbox changed during batch; retry" number -2700
                set recipientAddresses to address of recipients of msg
                set attachmentRows to {}
                set attachmentsKnown to true
                try
                    repeat with attachedFile in mail attachments of msg
                        set approximateBytes to -1
                        try
                            set approximateBytes to file size of attachedFile
                        end try
                        set end of attachmentRows to {id of attachedFile, name of attachedFile, MIME type of attachedFile, approximateBytes, downloaded of attachedFile}
                    end repeat
                on error
                    set attachmentsKnown to false
                    set attachmentRows to {}
                end try
                set end of rows to {item i of identifiers, item i of rfcIDs, item i of subjects, item i of senders, item i of sentDates, item i of receivedDates, item i of readFlags, item i of flags, item i of headerRows, recipientAddresses, item i of messageSizes, attachmentRows, attachmentsKnown}
            end repeat
            set finalIDs to id of messages firstIndex thru lastIndex of boxRef
            if identifiers is not equal to finalIDs then error "Mailbox changed during batch; retry" number -2700
            return {total, rows}
        end tell
    end timeout
end metadataBatch

on readBody(accountID, pathParts, localID)
    with timeout of 30 seconds
        set boxRef to my resolveBox(accountID, pathParts)
        tell application "Mail"
            set msg to first message of boxRef whose id is localID
            set bodyText to content of msg
            set attachmentNames to name of mail attachments of msg
            set addresses to address of recipients of msg
            return {bodyText, attachmentNames, addresses, message id of msg, subject of msg, sender of msg}
        end tell
    end timeout
end readBody

on locateMessage(accountID, pathParts, localID)
    with timeout of 30 seconds
        set boxRef to my resolveBox(accountID, pathParts)
        tell application "Mail"
            try
                set msg to get first message of boxRef whose id is localID
            on error number code
                if code is -1728 then
                    set verifiedCount to count of messages of boxRef
                    return {false, "", "", ""}
                end if
                error "Mail lookup failed" number code
            end try
            return {true, message id of msg, subject of msg, sender of msg}
        end tell
    end timeout
end locateMessage

on resolveAccount(accountID)
    tell application "Mail"
        set accountList to get every account
        set accountIDs to get id of every account
        repeat with i from 1 to count of accountIDs
            if (item i of accountIDs as text) is (accountID as text) then return item i of accountList
        end repeat
        error "Account not found" number -2803
    end tell
end resolveAccount

on compose(accountID, senderAddress, toAddresses, ccAddresses, bccAddresses, subjectText, bodyText, shouldSend)
    with timeout of 30 seconds
        tell application "Mail"
            set acct to my resolveAccount(accountID)
            if senderAddress is not in (email addresses of acct) then error "Sender is not configured for this account" number -2702
            set msg to make new outgoing message with properties {subject:subjectText, content:bodyText, sender:senderAddress, visible:false}
            tell msg
                repeat with addr in toAddresses
                    make new to recipient at end of to recipients with properties {address:contents of addr}
                end repeat
                repeat with addr in ccAddresses
                    make new cc recipient at end of cc recipients with properties {address:contents of addr}
                end repeat
                repeat with addr in bccAddresses
                    make new bcc recipient at end of bcc recipients with properties {address:contents of addr}
                end repeat
                save
            end tell
            set resultID to id of msg
            if shouldSend then
                set sentResult to send msg
                if sentResult is false then error "Mail did not accept the send request" number -2701
            end if
            return resultID
        end tell
    end timeout
end compose


-- Metadata-only feasibility handlers. All calls still use the host's shared worker client.
on listInboxes()
    with timeout of 30 seconds
        tell application "Mail"
            set rows to {}
            set boxes to mailboxes of inbox
            repeat with boxRef in boxes
                set location to my mailboxLocation(boxRef)
                set end of rows to location
            end repeat
            return rows
        end tell
    end timeout
end listInboxes

on mailboxLocation(boxRef)
    tell application "Mail"
        set accountID to id of account of boxRef
        set parts to {name of boxRef}
        set currentBox to boxRef
        repeat 16 times
            try
                set parentBox to container of currentBox
                if parentBox is missing value then return {accountID, parts}
                if (id of account of parentBox) is not accountID then return {accountID, parts}
                set parts to {name of parentBox} & parts
                set currentBox to parentBox
            on error number code
                if code is -1728 then return {accountID, parts}
                error "Mailbox parent resolution failed" number code
            end try
        end repeat
        error "Mailbox nesting exceeds supported bounds" number -2805
    end tell
end mailboxLocation

on resolveArrival(accountID, pathParts, wantedID)
    with timeout of 30 seconds
        set boxRef to my resolveBox(accountID, pathParts)
        tell application "Mail"
            set matches to (messages of boxRef whose message id is wantedID)
            if (count of matches) is 0 then return {"notVisibleYet", {}}
            if (count of matches) is not 1 then return {"ambiguous", {}}
            set msg to item 1 of matches
            set localID to id of msg
            set messageID to message id of msg
            set subjectText to subject of msg
            set senderText to sender of msg
            set sentDate to date sent of msg
            set receivedDate to date received of msg
            set readFlag to read status of msg
            set flag to flagged status of msg
            set headersText to all headers of msg
            set addresses to address of recipients of msg
            set bytes to message size of msg
            set attachmentRows to {}
            set attachmentsKnown to true
            try
                repeat with attachedFile in mail attachments of msg
                    set approximateBytes to -1
                    try
                        set approximateBytes to file size of attachedFile
                    end try
                    set end of attachmentRows to {id of attachedFile, name of attachedFile, MIME type of attachedFile, approximateBytes, downloaded of attachedFile}
                end repeat
            on error
                set attachmentsKnown to false
                set attachmentRows to {}
            end try
            if (id of msg) is not localID or (message id of msg) is not messageID then error "Arrival identity changed" number -2700
            set actualLocation to my mailboxLocation(mailbox of msg)
            if (item 1 of actualLocation) is not accountID or (item 2 of actualLocation) is not pathParts then error "Arrival mailbox changed" number -2700
            return {"confirmed", {localID, messageID, subjectText, senderText, sentDate, receivedDate, readFlag, flag, headersText, addresses, bytes, attachmentRows, attachmentsKnown}}
        end tell
    end timeout
end resolveArrival
