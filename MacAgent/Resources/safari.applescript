-- Signed bundle resource. Only fixed commands, no arbitrary AppleScript input.
on dispatchCommand(operation, windowID, tabNumber, expectedURL, payload, expectedCount, identityScript)
    with timeout of 15 seconds
        tell application "Safari"
            if operation is "launch" then
                activate
                return true
            else if operation is "list" then
                set windowRows to {}
                repeat with w in every window
                    set tabRows to {}
                    repeat with t in every tab of w
                        set pageURL to URL of t
                        if pageURL is missing value then set pageURL to ""
                        set pageTitle to name of t
                        if pageTitle is missing value then set pageTitle to ""
                        set end of tabRows to {index of t, pageTitle, pageURL}
                    end repeat
                    set selectedIndex to 0
                    if (count of tabRows) > 0 then set selectedIndex to index of current tab of w
                    set end of windowRows to {id of w, selectedIndex, tabRows}
                end repeat
                return windowRows
            else if operation is "workspaceCreate" then
                set previousIDs to id of every window
                make new document with properties {URL:"about:blank"}
                set newIDs to {}
                repeat with w in every window
                    set candidateID to id of w
                    if candidateID is not in previousIDs then set end of newIDs to candidateID
                end repeat
                if (count of newIDs) is not 1 then error "Could not identify new workflow window."
                return item 1 of newIDs
            else if operation is "workspaceAppend" then
                set targetWindow to window id windowID
                if (count of tabs of targetWindow) is not expectedCount then error "Workflow window changed."
                set newTab to make new tab at end of tabs of targetWindow with properties {URL:payload}
                set current tab of targetWindow to newTab
                return index of newTab
            else if operation is "workspaceCloseAnchor" then
                set targetWindow to window id windowID
                if (count of tabs of targetWindow) is not 1 then error "Workflow window contains other tabs."
                set anchorURL to URL of tab 1 of targetWindow
                if anchorURL is missing value then set anchorURL to ""
                if anchorURL is not "" and anchorURL is not "about:blank" then error "Workflow anchor changed."
                close targetWindow
                return true
            else if operation is "newWindow" then
                make new document with properties {URL:payload}
                return id of front window
            else if operation is "open" then
                if windowID is 0 then
                    if (count of windows) is 0 then
                        make new document with properties {URL:payload}
                        return true
                    end if
                    set targetWindow to front window
                else
                    set targetWindow to window id windowID
                end if
                set newTab to make new tab at end of tabs of targetWindow with properties {URL:payload}
                set current tab of targetWindow to newTab
                return true
            else if operation is "restoreSelect" then
                set targetWindow to window id windowID
                set current tab of targetWindow to tab tabNumber of targetWindow
                return true
            else
                set targetWindow to window id windowID
                if expectedCount > 0 then
                    if (count of tabs of targetWindow) is not expectedCount then error "Workflow window changed."
                end if
                set targetTab to tab tabNumber of targetWindow
                -- Selecting can activate a suspended document and change its URL.
                -- Do it before validating the document, not after.
                if operation is "workspaceJavaScript" then
                    if index of current tab of targetWindow is not tabNumber then set current tab of targetWindow to targetTab
                end if
                set actualURL to URL of targetTab
                if actualURL is missing value then set actualURL to ""
                considering case
                    if actualURL is not expectedURL then
                        if expectedCount > 0 then error "MACAGENT_WORKSPACE_DOCUMENT_PENDING"
                        error "Tab changed. Refresh the list before continuing."
                    end if
                end considering
                if identityScript is not "" then
                    set verifiedIdentity to do JavaScript identityScript in targetTab
                    if verifiedIdentity is not "ok" then error ("MACAGENT_WORKSPACE_" & verifiedIdentity)
                    if (count of tabs of targetWindow) is not expectedCount then error "Workflow window changed."
                end if
                if operation is "select" then
                    set current tab of targetWindow to targetTab
                    set index of targetWindow to 1
                    activate
                    return true
                else if operation is "close" then
                    close targetTab
                    return true
                else if operation is "navigate" then
                    set URL of targetTab to payload
                    return true
                else if operation is "workspaceJavaScript" then
                    return do JavaScript payload in targetTab
                else if operation is "javascript" then
                    return do JavaScript payload in targetTab
                else
                    error "Unsupported Safari operation"
                end if
            end if
        end tell
    end timeout
end dispatchCommand
