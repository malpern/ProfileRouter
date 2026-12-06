local browser = {}

browser.KNOWN = {
    {
        name = "Dia",
        bundleID = "company.thebrowser.dia",
        processName = "Dia",
        -- jsCapable=false: Dia 1.36.0's AppleScript-JS bridge CRASHES the browser
        -- (stack-overflow / EXC_BAD_ACCESS) when --enable-applescript-javascript is
        -- set and `execute javascript` is called. We never invoke the JS bridge on
        -- Dia. Native tab moves preserve the tab without this bridge.
        -- Flip to true to re-test once The Browser Company fixes the crash.
        jsCapable = false,
        jsWarning = "Launch Dia with --enable-applescript-javascript for YouTube features",
    },
    {
        name = "Google Chrome",
        bundleID = "com.google.Chrome",
        processName = "Google Chrome",
        jsCapable = true,
        jsWarning = "Enable 'Allow JavaScript from Apple Events' in Chrome > View > Developer",
    },
}

function browser.detect()
    for _, b in ipairs(browser.KNOWN) do
        if hs.application.find(b.bundleID) then
            return b
        end
    end
    return nil
end

local function escape(s)
    return s:gsub('\\', '\\\\'):gsub('"', '\\"'):gsub('\r', '\\r'):gsub('\n', '\\n')
end

-- Hammerspoon's window order need not match Dia's scripting window order.
-- Resolve the stable UUID exposed by both interfaces instead.
function browser.getWindowIndex(b, win)
    if b.bundleID ~= "company.thebrowser.dia" then return nil end
    local element = hs.axuielement.windowElement(win)
    if not element then return nil end
    local identifier = element:attributeValue("AXIdentifier")
    local id = identifier and identifier:match("^bigBrowserWindow_(.+)$")
    if not id then return nil end
    local ok, index = hs.osascript.applescript(string.format(
        [[tell application "Dia"
            repeat with i from 1 to count of windows
                if id of window i is "%s" then return i
            end repeat
            return 0
        end tell]], escape(id)))
    if ok and tonumber(index) and tonumber(index) > 0 then return tonumber(index) end
    return nil
end

function browser.getProfileName(b, windowIndex)
    if not windowIndex then return nil end
    local ok, name = hs.osascript.applescript(string.format(
        'tell application "Dia" to return name of active profile of window %d', windowIndex))
    if ok and type(name) == "string" then return name end
    return nil
end

function browser.focusProfile(b, windowIndex, profileName)
    if not windowIndex then return false end
    local ok, result = hs.osascript.applescript(string.format([[
        tell application "Dia"
            focus (first profile of window %d whose name is "%s")
            return true
        end tell
    ]], windowIndex, escape(profileName)))
    return ok and result == true
end

function browser.getURL(b, windowIndex)
    local ok, url = hs.osascript.applescript(string.format(
        'tell application "%s" to return URL of active tab of window %d',
        b.name, windowIndex or 1
    ))
    if ok and url and tostring(url):match("^https?://") then
        return tostring(url)
    end
    return nil
end

function browser.closeActiveTab(b, windowIndex)
    return hs.osascript.applescript(string.format(
        'tell application "%s" to close active tab of window %d',
        b.name, windowIndex or 1
    ))
end

function browser.openTab(b, windowIndex, url)
    return hs.osascript.applescript(string.format(
        'tell application "%s" to make new tab in window %d with properties {URL:"%s"}',
        b.name, windowIndex or 1, escape(url)
    ))
end

-- Dia profiles belong to each window; move the actual tab instead of reopening
-- its URL in a different window (which also loses navigation history).
function browser.moveToProfile(b, windowIndex, profileName)
    local ok, result = hs.osascript.applescript(string.format([[
        tell application "Dia"
            set sourceWindow to window %d
            set targetProfile to first profile of sourceWindow whose name is "%s"
            if name of active profile of sourceWindow is "%s" then return true
            set previousTabIDs to id of every tab of targetProfile
            move (active tab of sourceWindow) to targetProfile
            focus targetProfile
            -- Dia assigns a new UUID when moving a tab between profiles.
            repeat 20 times
                repeat with candidate in tabs of targetProfile
                    if id of candidate is not in previousTabIDs then
                        -- Resolve by UUID: the loop variable is a live collection
                        -- reference, and Dia may still be finishing its profile switch.
                        set movedTabID to id of candidate
                        repeat 20 times
                            focus (first tab of targetProfile whose id is movedTabID)
                            delay 0.05
                            if id of active tab of sourceWindow is movedTabID then return true
                        end repeat
                        return false
                    end if
                end repeat
                delay 0.05
            end repeat
            return false
        end tell
    ]], windowIndex or 1, escape(profileName), escape(profileName)))
    return ok and result == true
end

function browser.openInProfile(b, profileName, url)
    local ok, result = hs.osascript.applescript(string.format([[
        tell application "Dia"
            set targetWindow to window 1
            set targetProfile to first profile of targetWindow whose name is "%s"
            focus targetProfile
            set newTab to make new tab at end of tabs of targetWindow with properties {URL:"%s"}
            set newTabID to id of newTab
            repeat 20 times
                focus (first tab of targetProfile whose id is newTabID)
                delay 0.05
                if id of active tab of targetWindow is newTabID then return true
            end repeat
            return false
        end tell
    ]], escape(profileName), escape(url)))
    return ok and result == true
end

function browser.executeJS(b, windowIndex, js)
    -- Never drive the JS bridge on a browser whose engine crashes on it (see Dia).
    if b.jsCapable == false then return nil end
    local ok, result = hs.osascript.applescript(string.format(
        'tell application "%s" to tell active tab of window %d to execute javascript "%s"',
        b.name, windowIndex or 1, escape(js)
    ))
    if ok then return result end
    return nil
end

function browser.checkJSSupport(b)
    -- Browsers flagged jsCapable=false have no working/safe JS bridge; report
    -- "supported" so the launch watcher stays quiet (the feature is just off).
    if b.jsCapable == false then return true end
    local ok, _ = hs.osascript.applescript(string.format(
        'tell application "%s" to tell active tab of window 1 to execute javascript "true"',
        b.name
    ))
    return ok
end

function browser.sendKeystroke(b, key, mods)
    local modStr = ""
    if mods and #mods > 0 then
        local parts = {}
        for _, m in ipairs(mods) do
            parts[#parts + 1] = m .. " down"
        end
        modStr = "{" .. table.concat(parts, ", ") .. "}"
    end
    if modStr ~= "" then
        hs.osascript.applescript(string.format([[
            tell application "System Events"
                tell process "%s"
                    keystroke "%s" using %s
                end tell
            end tell
        ]], b.processName, key, modStr))
    else
        hs.osascript.applescript(string.format([[
            tell application "System Events"
                tell process "%s"
                    keystroke "%s"
                end tell
            end tell
        ]], b.processName, key))
    end
end

return browser
