-- Run with luajit tests/dia_routing_regression.lua.
local notifications = 0
hs = {
    window = {},
    notify = { new = function() return { send = function() notifications = notifications + 1 end } end },
    osascript = {},
}
local mover = dofile('ProfileRouter.spoon/mover.lua')
local browser = dofile('ProfileRouter.spoon/browser.lua')
local win = { id = function() return 42 end, focus = function() end }
hs.window.focusedWindow = function() return win end
local app = { allWindows = function() return {win} end, activate = function() end }
local b = browser.KNOWN[1]
for _, destination in ipairs({'Personal', 'Smirk'}) do
    local calls = 0
    local api = {
        getWindowIndex = function() return 1 end,
        getURL = function() return 'https://example.com/' end,
        moveToProfile = function(_, index, profile)
            assert(index == 1 and profile == destination)
            calls = calls + 1
            return true
        end,
        closeActiveTab = function() error('Dia must not close/recreate a tab') end,
        openTab = function() error('Dia must not open a different window') end,
    }
    assert(mover.moveTab(api, b, app, {}, {name = destination}) == 'https://example.com/')
    assert(calls == 1)
    api.moveToProfile = function() return false end
    assert(mover.moveTab(api, b, app, {}, {name = destination}) == nil)
end
assert(notifications == 2)
hs.osascript.applescript = function(script)
    assert(script:find('set previousTabIDs to id of every tab', 1, true))
    assert(script:find('id of candidate is not in previousTabIDs', 1, true))
    assert(script:find('first tab of targetProfile whose id is movedTabID', 1, true))
    assert(script:find('if id of active tab of sourceWindow is movedTabID then return true', 1, true))
    assert(not script:find('close', 1, true))
    return true, true
end
assert(browser.moveToProfile(b, 1, 'Personal'))
hs.osascript.applescript = function(script)
    assert(script:find('if id of active tab of targetWindow is newTabID then return true', 1, true))
    return true, true
end
assert(browser.openInProfile(b, 'Personal', 'https://example.com/'))
hs.osascript.applescript = function() return true, false end
assert(not browser.moveToProfile(b, 1, 'Personal'))
assert(not browser.openInProfile(b, 'Personal', 'https://example.com/'))
hs.osascript.applescript = function() return false, nil end
assert(not browser.moveToProfile(b, 1, 'Missing'))
print('Dia routing regression checks passed')
