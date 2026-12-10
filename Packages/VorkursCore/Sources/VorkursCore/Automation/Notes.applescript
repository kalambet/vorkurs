on readiness()
    with timeout of 15 seconds
        tell application id "com.apple.Notes"
            return {(count accounts) as text}
        end tell
    end timeout
end readiness

on listaccounts()
    with timeout of 15 seconds
        tell application id "com.apple.Notes"
            set outputRows to {}
            repeat with candidate in accounts
                set end of outputRows to id of candidate
                set end of outputRows to name of candidate
                set end of outputRows to id of default folder of candidate
                if (count outputRows) is 300 then exit repeat
            end repeat
            return outputRows
        end tell
    end timeout
end listaccounts

on listfolders(accountID, parentID)
    with timeout of 15 seconds
        tell application id "com.apple.Notes"
            set chosenAccount to first account whose id is accountID
            if parentID is "" then
                set members to folders of chosenAccount
            else
                set parentFolder to first folder of chosenAccount whose id is parentID
                set members to folders of parentFolder
            end if
            set outputRows to {(count members) as text}
            repeat with member in members
                set outputRows to outputRows & {id of member, name of member, ((shared of member) as text)}
                if (count outputRows) ≥ 301 then exit repeat
            end repeat
            return outputRows
        end tell
    end timeout
end listfolders

on searchnotes(accountID, folderID, needle, rawLimit)
    set resultLimit to rawLimit as integer
    with timeout of 22 seconds
        tell application id "com.apple.Notes"
            set chosenAccount to first account whose id is accountID
            if folderID is "" then
                set candidates to notes of chosenAccount
            else
                set chosenFolder to first folder of chosenAccount whose id is folderID
                set candidates to notes of chosenFolder
            end if
            set total to count candidates
            set scanned to 0
            set omittedProtected to 0
            set hits to 0
            set resultRows to {}
            repeat with candidate in candidates
                if scanned ≥ 500 then exit repeat
                set scanned to scanned + 1
                set isProtected to password protected of candidate
                set nameValue to name of candidate
                set hit to (needle is "" or nameValue contains needle)
                if not hit then
                    if isProtected then
                        set omittedProtected to omittedProtected + 1
                    else
                        set hit to (plaintext of candidate contains needle)
                    end if
                end if
                if hit then
                    set hits to hits + 1
                    if hits ≤ resultLimit then
                        set resultRows to resultRows & {id of candidate, id of container of candidate, nameValue, isProtected as text, (shared of candidate) as text}
                    end if
                end if
            end repeat
            return {total as text, scanned as text, hits as text, omittedProtected as text} & resultRows
        end tell
    end timeout
end searchnotes

on getnote(accountID, noteID)
    with timeout of 15 seconds
        tell application id "com.apple.Notes"
            set chosenAccount to first account whose id is accountID
            if not (exists note id noteID of chosenAccount) then error number -1728
            set candidate to note id noteID
            set noteFolder to container of candidate
            set folderID to id of noteFolder
            set titleValue to name of candidate
            set isProtected to password protected of candidate
            set isShared to shared of candidate
            set modifiedValue to modification date of candidate
            set basics to {noteID, folderID, titleValue, isProtected as text, isShared as text, modifiedValue as text}
            if isProtected then return basics
            set bodyText to plaintext of candidate
            set htmlText to body of candidate
            if (length of bodyText) > 250000 or (length of htmlText) > 400000 then error number -2700
            set attachmentCount to count attachments of candidate
            set outputRows to basics & {bodyText, htmlText, attachmentCount as text}
            repeat with i from 1 to attachmentCount
                set member to attachment i of candidate
                set outputRows to outputRows & {id of member, name of member}
                if (count outputRows) ≥ 69 then exit repeat
            end repeat
            return outputRows
        end tell
    end timeout
end getnote

on createnote(accountID, folderID, escapedHTML)
    with timeout of 15 seconds
        tell application id "com.apple.Notes"
            set chosenAccount to first account whose id is accountID
            set chosenFolder to first folder of chosenAccount whose id is folderID
            set ancestor to chosenFolder
            repeat 32 times
                if class of ancestor is account then exit repeat
                if shared of ancestor then return {"rejected", "Shared folders cannot be changed through Vorkurs."}
                set ancestor to container of ancestor
            end repeat
            if class of ancestor is not account then return {"rejected", "Cannot verify the folder's ancestors."}
            set createdNote to make new note at end of notes of chosenFolder with properties {body:escapedHTML}
            return {"created", id of createdNote}
        end tell
    end timeout
end createnote
