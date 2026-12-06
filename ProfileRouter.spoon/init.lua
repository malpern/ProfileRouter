--- === ProfileRouter ===
---
--- Route browser tabs between profiles automatically.
--- Supports Dia and Google Chrome with any number of profiles.
--- [Homepage](https://github.com/malpern/ProfileRouter)

local obj = {}
obj.__index = obj

obj.name = "ProfileRouter"
obj.version = "1.0"
obj.author = "Micah Alpern <malpern@gmail.com>"
obj.license = "MIT - https://opensource.org/licenses/MIT"
obj.homepage = "https://github.com/malpern/ProfileRouter"

local spoonPath = hs.spoons.scriptPath()
local browserMod = dofile(spoonPath .. "browser.lua")
local profilesMod = dofile(spoonPath .. "profiles.lua")
local moverMod = dofile(spoonPath .. "mover.lua")
local routerMod = dofile(spoonPath .. "router.lua")
local youtubeMod = dofile(spoonPath .. "youtube.lua")
local urlhandlerMod = dofile(spoonPath .. "urlhandler.lua")
local learnerMod = dofile(spoonPath .. "learner.lua")

--- ProfileRouter.browser
--- Variable
--- Browser config table with keys: name (string), bundleID (string), processName (string).
--- Auto-detected from running applications if nil. Checks Dia first, then Google Chrome.
obj.browser = nil

--- ProfileRouter.profiles
--- Variable
--- List of profile tables, each with keys: name (string), titlePattern (string or nil),
--- routeFile (string), icon (string), isDefault (boolean).
--- Auto-discovered from route files in `routesDir` if nil. Profile names are derived from
--- filenames (e.g., `work.txt` becomes "Work"). The default profile is detected automatically
--- by scanning browser window titles at start time.
obj.profiles = nil

--- ProfileRouter.routesDir
--- Variable
--- Directory containing route text files. Each `.txt` file defines a profile.
--- Default: `~/.hammerspoon/routes/`
obj.routesDir = os.getenv("HOME") .. "/.hammerspoon/routes/"

--- ProfileRouter.cooldownSeconds
--- Variable
--- Seconds before a manually-moved URL can be auto-routed again. Default: 600 (10 minutes).
obj.cooldownSeconds = 600

--- ProfileRouter.debug
--- Variable
--- When true, log activity to `ProfileRouter.logFile`. Default: true.
obj.debug = true

--- ProfileRouter.logFile
--- Variable
--- Path of the activity log. Default: `~/.hammerspoon/profile-router.log`.
--- Web addresses are logged as scheme and host only, never path or query.
obj.logFile = os.getenv("HOME") .. "/.hammerspoon/profile-router.log"

--- ProfileRouter.logMaxBytes
--- Variable
--- When the log grows past this size it is renamed to `<logFile>.1`, replacing
--- any older copy, and a new log is started. Default: 1048576 (1 MB).
obj.logMaxBytes = 1024 * 1024

--- ProfileRouter.learnFile
--- Variable
--- Where manual moves are counted, to suggest rules. Holds site names only.
--- Default: `~/.hammerspoon/profile-router-learned.tsv`. Set to nil to turn learning off.
obj.learnFile = os.getenv("HOME") .. "/.hammerspoon/profile-router-learned.tsv"

--- ProfileRouter.learnThreshold
--- Variable
--- After this many Ctrl+S moves of one site to the same profile within 30 days,
--- offer to add a rule for it. Default: 2.
obj.learnThreshold = 2

--- ProfileRouter.commitLearnedRules
--- Variable
--- When the routes folder is in a git repository, commit and push the route file
--- after a learned rule is added (only that file). Default: true.
obj.commitLearnedRules = true

obj._browser = nil
obj._profiles = nil
obj._watchers = {}
obj._timers = {}
obj._hotkeys = {}

-- Reduce every web address in a log message to scheme://host, dropping any
-- user name, password, path, query and fragment. Sign-in pages carry tokens
-- in the query string, and paths can identify private documents.
function obj._redact(msg)
    return (msg:gsub("(%a[%w%+%.%-]*)://([^%s]*)", function(scheme, rest)
        local authority = rest:match("^[^/?#]*") or ""
        local host = authority:match("@([^@]*)$") or authority
        return scheme .. "://" .. host
    end))
end

local function flog(msg)
    if not obj.debug then return end
    local path = obj.logFile
    local f = io.open(path, "a")
    if not f then return end
    local size = f:seek("end") or 0
    if obj.logMaxBytes and size >= obj.logMaxBytes then
        f:close()
        os.remove(path .. ".1")
        os.rename(path, path .. ".1")
        f = io.open(path, "a")
        if not f then return end
    end
    f:write(os.date("%Y-%m-%d %H:%M:%S") .. " " .. obj._redact(msg) .. "\n")
    f:close()
end

--- ProfileRouter:init()
--- Method
--- Initialize the Spoon. Called automatically by `hs.loadSpoon`.
---
--- Parameters:
---  * None
---
--- Returns:
---  * The ProfileRouter object
function obj:init()
    return self
end

--- ProfileRouter:start()
--- Method
--- Start watching for tabs and routing them. Detects the browser, discovers profiles
--- from route files, starts the window title watcher, route file watcher, cooldown timer,
--- and external URL handler.
---
--- Parameters:
---  * None
---
--- Returns:
---  * The ProfileRouter object
function obj:start()
    if self._started then return self end
    self._generation = (self._generation or 0) + 1
    local generation = self._generation
    self._browser = self.browser or browserMod.detect()
    if self.browser then
        local config = {}
        for _, known in ipairs(browserMod.KNOWN) do
            if known.bundleID == self.browser.bundleID then
                for key, value in pairs(known) do config[key] = value end
                break
            end
        end
        for key, value in pairs(self.browser) do config[key] = value end
        self._browser = config
    end
    if not self._browser then
        flog("WARN: No supported browser detected, using Dia as default")
        self._browser = browserMod.KNOWN[1]
    end
    flog("Browser: " .. self._browser.name)

    self._profiles = profilesMod.resolve(self.profiles, self.routesDir)
    if #self._profiles == 0 then
        flog("WARN: No profiles found. Create route files in " .. self.routesDir)
        hs.notify.new(nil, {
            title = "ProfileRouter",
            informativeText = "No route files found in " .. self.routesDir,
            withdrawAfter = 5,
        }):send()
        return self
    end

    if not self.profiles and self._browser.bundleID ~= "company.thebrowser.dia" then
        profilesMod.detectDefaultFromWindows(self._profiles, self._browser.bundleID)
    end
    profilesMod.loadAllRules(self._profiles, self.routesDir)
    local profileNames = {}
    for _, p in ipairs(self._profiles) do
        profileNames[#profileNames + 1] = p.name .. (p.isDefault and " (default)" or "")
    end
    flog("Profiles: " .. table.concat(profileNames, ", "))

    routerMod._cooldownSeconds = self.cooldownSeconds
    self._learner = self.learnFile and learnerMod.new({
        file = self.learnFile, threshold = self.learnThreshold,
    }) or nil

    self._watchers.titleFilter = routerMod.startWatcher(
        browserMod, self._browser, profilesMod, self._profiles, moverMod,
        { flog = flog, youtube = youtubeMod }
    )

    self._watchers.routeFiles = hs.pathwatcher.new(self.routesDir, function()
        profilesMod.loadAllRules(self._profiles, self.routesDir)
        local total = 0
        for _, p in ipairs(self._profiles) do
            total = total + #p.rules.domains + #p.rules.paths + #(p.rules.accounts or {})
        end
        flog("Routes reloaded: " .. total .. " rules")
        hs.notify.new(nil, {
            title = "Routes reloaded",
            informativeText = total .. " rules across " .. #self._profiles .. " profiles",
            withdrawAfter = 2,
        }):send()
    end):start()

    self._timers.cooldownCleanup = routerMod.startCleanupTimer()

    urlhandlerMod.register(
        browserMod, self._browser, profilesMod, self._profiles, moverMod,
        { flog = flog }
    )

    self._watchers.appWatcher = hs.application.watcher.new(function(name, event, app)
        if not app or app:bundleID() ~= self._browser.bundleID then return end
        if event ~= hs.application.watcher.launched then return end
        if self._timers.jsCheck then self._timers.jsCheck:stop() end
        self._timers.jsCheck = hs.timer.doAfter(8, function()
            if self._generation ~= generation then return end
            if not browserMod.checkJSSupport(self._browser) then
                flog("WARN: Browser launched without JS support")
                hs.notify.new(nil, {
                    title = "ProfileRouter",
                    informativeText = self._browser.jsWarning,
                    withdrawAfter = 5,
                }):send()
            end
        end)
    end)
    self._watchers.appWatcher:start()

    self._started = true
    flog("=== ProfileRouter started ===")
    return self
end

--- ProfileRouter:stop()
--- Method
--- Stop all watchers, timers, and hotkeys. Unregisters the external URL handler.
---
--- Parameters:
---  * None
---
--- Returns:
---  * The ProfileRouter object
function obj:stop()
    self._generation = (self._generation or 0) + 1
    for k, w in pairs(self._watchers) do
        if type(w.stop) == "function" then w:stop()
        elseif type(w.unsubscribeAll) == "function" then w:unsubscribeAll()
        end
        self._watchers[k] = nil
    end
    for k, t in pairs(self._timers) do
        t:stop()
        self._timers[k] = nil
    end
    for k, h in pairs(self._hotkeys) do
        h:delete()
        self._hotkeys[k] = nil
    end
    urlhandlerMod.unregister()
    self._started = false
    flog("=== ProfileRouter stopped ===")
    return self
end

--- ProfileRouter:bindHotkeys(mapping)
--- Method
--- Bind hotkeys for ProfileRouter actions.
---
--- Parameters:
---  * mapping - A table with action names mapped to hotkey specs: `{modifiers, key}`.
---    Supported actions: `cycleTab`, `cycleProfile`.
---    Example: `{cycleTab = {{"ctrl"}, "s"}, cycleProfile = {{"ctrl"}, "a"}}`
---
--- Returns:
---  * The ProfileRouter object
function obj:bindHotkeys(mapping)
    if mapping.cycleTab then
        local mods, key = mapping.cycleTab[1], mapping.cycleTab[2]
        if self._hotkeys.cycleTab then self._hotkeys.cycleTab:delete() end
        self._hotkeys.cycleTab = hs.hotkey.bind(mods, key, function()
            self:cycleTab()
        end)
    end
    if mapping.cycleProfile then
        local mods, key = mapping.cycleProfile[1], mapping.cycleProfile[2]
        if self._hotkeys.cycleProfile then self._hotkeys.cycleProfile:delete() end
        self._hotkeys.cycleProfile = hs.hotkey.bind(mods, key, function()
            self:cycleProfile()
        end)
    end
    return self
end

--- ProfileRouter:cycleTab()
--- Method
--- Move the current tab to the next profile. With 2 profiles this toggles;
--- with 3+ it advances to the next and wraps around. Marks the URL on cooldown
--- so the auto-router won't move it back. Shows a notification with an Undo button.
---
--- Parameters:
---  * None
---
--- Returns:
---  * None
function obj:cycleTab()
    flog("=== Cycle triggered ===")
    local b = self._browser
    if not b then return end

    local app = hs.application.frontmostApplication()
    if not app or app:bundleID() ~= b.bundleID then
        flog("WARN: Browser not frontmost")
        return
    end

    local win = hs.window.focusedWindow()
    if not win then return end

    local nativeName
    if b.bundleID == "company.thebrowser.dia" then
        nativeName = browserMod.getProfileName(b, moverMod.getWindowIndex(app, win, b, browserMod))
        if not nativeName then return end
    end
    local currentProfile = profilesMod.detectCurrent(win:title(), self._profiles, nativeName)
    if not currentProfile then return end

    local targetProfile = profilesMod.findNext(currentProfile.name, self._profiles)
    flog("Cycling: " .. currentProfile.name .. " -> " .. targetProfile.name)

    local url = moverMod.moveTab(browserMod, b, app, self._profiles, targetProfile, {
        flog = flog,
        youtube = youtubeMod,
    })

    if url then
        routerMod.markRouted(url)
        if self:_suggestRule(url, targetProfile) then
            flog("=== Cycle done ===")
            return
        end

        local n = hs.notify.new(function(notification)
            if notification:activationType() == hs.notify.activationTypes.actionButtonClicked then
                routerMod.clearCooldown(url)
                flog("Cooldown cancelled for: " .. url)
                hs.notify.new(nil, {
                    title = "Cooldown cancelled",
                    informativeText = "Auto-routing re-enabled for this URL",
                    withdrawAfter = 2,
                }):send()
            end
        end, {
            title = (targetProfile.icon or "") .. "  Moved to " .. targetProfile.name,
            informativeText = url,
            actionButtonTitle = "Undo Cooldown",
            hasActionButton = true,
            withdrawAfter = 5,
        })
        n:send()
    end

    flog("=== Cycle done ===")
end

-- Count a manual move and, once a site has been moved to the same profile
-- often enough, offer to add a rule for it. Returns true if it offered.
function obj:_suggestRule(url, targetProfile)
    if not self._learner then return false end
    local profiles = self._profiles
    local host = self._learner:record(url, targetProfile.name, function(u)
        return profilesMod.matchURL(u, profiles) ~= nil
    end)
    if not host then return false end
    flog("Suggesting rule: " .. host .. " -> " .. targetProfile.name)
    local n = hs.notify.new(function(notification)
        if notification:activationType() == hs.notify.activationTypes.actionButtonClicked then
            self:_addLearnedRule(host, targetProfile)
        end
    end, {
        title = (targetProfile.icon or "") .. "  Moved to " .. targetProfile.name,
        informativeText = "Always open " .. host .. " in " .. targetProfile.name .. "?",
        actionButtonTitle = "Always",
        hasActionButton = true,
        withdrawAfter = 20,
    })
    n:send()
    return true
end

function obj:_addLearnedRule(host, targetProfile)
    local dir = self.routesDir:gsub("/*$", "")
    local ok = learnerMod.appendRule(dir .. "/" .. targetProfile.routeFile, host)
    if ok then
        self._learner:forget(host)
        flog("Learned rule: " .. host .. " -> " .. targetProfile.name)
        if self.commitLearnedRules then
            self:_commitRouteFile(dir .. "/" .. targetProfile.routeFile,
                "ProfileRouter: open " .. host .. " in " .. targetProfile.name)
        end
    else
        flog("WARN: could not add rule " .. host .. " to " .. targetProfile.routeFile)
    end
    hs.notify.new(nil, {
        title = ok and ("Rule added: " .. host) or "Could not add rule",
        informativeText = ok and ("Opens in " .. targetProfile.name .. " from now on")
            or ("Add " .. host .. " to " .. targetProfile.routeFile .. " by hand"),
        withdrawAfter = 3,
    }):send()
    return ok
end

-- Exit codes of commit-rule.sh, and what to tell the user about each.
local COMMIT_PROBLEMS = {
    [1] = "The rule works here, but it could not be committed.",
    [2] = "The rule works here, but its route file could not be found to commit.",
    [4] = "The rule was committed but not pushed, so your other Macs do not have it yet. Push the routes repository by hand.",
}

function obj:_commitRouteFile(path, message)
    local task = hs.task.new("/bin/sh", function(code, stdout, stderr)
        if code == 0 then
            flog("Committed and pushed " .. path)
        elseif code == 3 then
            flog("Routes are not in a git repository; nothing to commit")
        else
            flog("WARN: commit-rule.sh exited " .. tostring(code) .. ": "
                .. ((stderr or "") .. (stdout or "")):gsub("%s+", " "))
            hs.notify.new(nil, {
                title = "Learned rule not synced",
                informativeText = COMMIT_PROBLEMS[code] or COMMIT_PROBLEMS[1],
                withdrawAfter = 10,
            }):send()
        end
        self._commitTask = nil
        return true
    end, { spoonPath .. "commit-rule.sh", path, message })
    self._commitTask = task
    task:start()
    return task
end

--- ProfileRouter:cycleProfile()
--- Method
--- Switch Dia's current window to the next profile, or focus Chrome's next profile window.
--- With 2 profiles this toggles; with 3+ it advances and wraps.
---
--- Parameters:
---  * None
---
--- Returns:
---  * None
function obj:cycleProfile()
    flog("=== CycleProfile triggered ===")
    local b = self._browser
    if not b then return end

    local app = hs.application.get(b.bundleID)
    if not app then
        flog("WARN: Browser not running")
        return
    end

    local frontWin = hs.window.focusedWindow()
    local currentProfile
    local frontApp = hs.application.frontmostApplication()
    if frontWin and frontApp and app:bundleID() == frontApp:bundleID() then
        local nativeName
        if b.bundleID == "company.thebrowser.dia" then
            nativeName = browserMod.getProfileName(b, moverMod.getWindowIndex(app, frontWin, b, browserMod))
            if not nativeName then return end
        end
        currentProfile = profilesMod.detectCurrent(frontWin:title(), self._profiles, nativeName)
    end
    if not currentProfile then
        currentProfile = self._profiles[#self._profiles]
    end

    local targetProfile = profilesMod.findNext(currentProfile.name, self._profiles)
    flog("CycleProfile: " .. currentProfile.name .. " -> " .. targetProfile.name)

    if b.bundleID == "company.thebrowser.dia" then
        if browserMod.focusProfile(b, 1, targetProfile.name) then
            app:activate()
        else
            flog("WARN: Could not focus Dia profile " .. targetProfile.name)
        end
        return
    end

    local targetWin = moverMod.findProfileWindow(app, targetProfile, self._profiles)
    if not targetWin then
        flog("WARN: Could not find " .. targetProfile.name .. " window")
        hs.notify.new(nil, {
            title = "Profile Switch Failed",
            informativeText = "Could not find " .. targetProfile.name .. " window",
            withdrawAfter = 3,
        }):send()
        return
    end

    targetWin:focus()
    app:activate()
    flog("=== CycleProfile done ===")
end

return obj
