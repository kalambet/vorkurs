on readiness()
    with timeout of 15 seconds
        tell application id "com.culturedcode.ThingsMac"
            return {version as text, (count lists) as text}
        end tell
    end timeout
end readiness

on listcontainers()
    with timeout of 15 seconds
        tell application id "com.culturedcode.ThingsMac"
            set outputRows to {}
            repeat with member in lists
                set outputRows to outputRows & {id of member, name of member, "list"}
                if (count outputRows) ≥ 300 then exit repeat
            end repeat
            repeat with member in projects
                set outputRows to outputRows & {id of member, name of member, "project"}
                if (count outputRows) ≥ 600 then exit repeat
            end repeat
            repeat with member in areas
                set outputRows to outputRows & {id of member, name of member, "area"}
                if (count outputRows) ≥ 900 then exit repeat
            end repeat
            return outputRows
        end tell
    end timeout
end listcontainers

on listtags()
    with timeout of 15 seconds
        tell application id "com.culturedcode.ThingsMac"
            set outputRows to {}
            repeat with member in tags
                set outputRows to outputRows & {id of member, name of member}
                if (count outputRows) ≥ 200 then exit repeat
            end repeat
            return outputRows
        end tell
    end timeout
end listtags

on searchitems(scopeID, scopeKind, needle, stateFilter, rawLimit)
    set resultLimit to rawLimit as integer
    with timeout of 22 seconds
        tell application id "com.culturedcode.ThingsMac"
            if scopeKind is "project" then
                set chosenScope to project id scopeID
            else if scopeKind is "area" then
                set chosenScope to area id scopeID
            else
                set chosenScope to list id scopeID
            end if
            set candidates to to dos of chosenScope
            set total to count candidates
            set scanned to 0
            set hits to 0
            set resultRows to {}
            repeat with member in candidates
                if scanned ≥ 500 then exit repeat
                set scanned to scanned + 1
                set stateValue to my statusName(status of member)
                if stateFilter is "all" or stateValue is stateFilter then
                    set nameValue to name of member
                    if needle is "" or nameValue contains needle or notes of member contains needle then
                        set hits to hits + 1
                        if hits ≤ resultLimit then
                            set itemKind to "task"
                            if class of member is project then set itemKind to "project"
                            set resultRows to resultRows & {id of member, nameValue, stateValue, itemKind}
                        end if
                    end if
                end if
            end repeat
            return {total as text, scanned as text, hits as text} & resultRows
        end tell
    end timeout
end searchitems

on getitem(itemID, itemKind)
    with timeout of 15 seconds
        tell application id "com.culturedcode.ThingsMac"
            if itemKind is "project" then
                set targetItem to project id itemID
            else
                set targetItem to to do id itemID
            end if
            set titleValue to name of targetItem
            set notesValue to notes of targetItem
            if notesValue is missing value then set notesValue to ""
            if (length of notesValue) > 100000 then error number -2700
            set statusValue to my statusName(status of targetItem)
            set tagValue to tag names of targetItem
            if tagValue is missing value then set tagValue to ""
            set dueValue to my dayValue(due date of targetItem)
            set startValue to my dayValue(activation date of targetItem)
            set modifiedValue to modification date of targetItem
            if modifiedValue is missing value then set modifiedValue to ""
            set projectID to ""
            set areaID to ""
            set inInbox to false
            try
                set projectID to id of project of targetItem
            end try
            try
                set areaID to id of area of targetItem
            end try
            try
                set inInbox to exists (to do id itemID of list id "TMInboxListSource")
            end try
            return {id of targetItem, titleValue, notesValue, statusValue, tagValue, startValue, dueValue, modifiedValue as text, projectID, areaID, inInbox as text}
        end tell
    end timeout
end getitem

on statusName(nativeStatus)
    using terms from application id "com.culturedcode.ThingsMac"
        if nativeStatus is completed then return "completed"
        if nativeStatus is canceled then return "canceled"
        if nativeStatus is open then return "open"
    end using terms from
    return "unknown"
end statusName

on dayValue(sourceDate)
    if sourceDate is missing value then return ""
    set textMonth to text -2 thru -1 of ("0" & ((month of sourceDate) as integer))
    set textDay to text -2 thru -1 of ("0" & (day of sourceDate))
    return (year of sourceDate as text) & "-" & textMonth & "-" & textDay
end dayValue

on createtask(titleValue, notesValue, scopeKind, scopeID)
    with timeout of 15 seconds
        tell application id "com.culturedcode.ThingsMac"
            if scopeKind is "inbox" then
                if not (exists list id "TMInboxListSource") then return {"rejected", "Inbox could not be resolved by ID."}
                set targetList to list id "TMInboxListSource"
            else if scopeKind is "project" then
                set targetList to project id scopeID
            else
                set targetList to area id scopeID
            end if
            set targetItem to make new to do with properties {name:titleValue, notes:notesValue} at beginning of targetList
            set createdID to id of targetItem
            try
                set actualItem to to do id createdID
                if scopeKind is "project" then
                    set project of actualItem to targetList
                else if scopeKind is "area" then
                    set area of actualItem to targetList
                else if not (exists to do id createdID of targetList) then
                    move actualItem to targetList
                end if
                if not (exists to do id createdID of targetList) then return {"partial", createdID}
            on error
                return {"partial", createdID}
            end try
            return {"created", createdID}
        end tell
    end timeout
end createtask

on createproject(titleValue, notesValue, areaID)
    with timeout of 15 seconds
        tell application id "com.culturedcode.ThingsMac"
            if areaID is "" then
                set targetItem to make new project with properties {name:titleValue, notes:notesValue}
            else
                set targetArea to area id areaID
                set targetItem to make new project with properties {name:titleValue, notes:notesValue, area:targetArea}
            end if
            return {"created", id of targetItem}
        end tell
    end timeout
end createproject
