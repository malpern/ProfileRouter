local router = {}

router._cooldowns = {}
router._cooldownSeconds = 600

function router.isOnCooldown(url)
    local t = router._cooldowns[url]
    if not t then return false end
    if os.time() - t > router._cooldownSeconds then
        router._cooldowns[url] = nil
        return false
    end
    return true
end

function router.markRouted(url)
    router._cooldowns[url] = os.time()
end

function router.clearCooldown(url)
    router._cooldowns[url] = nil
end

-- Google Docs, Sheets, Slides and Drive answer a document the signed-in
-- account cannot open with a page titled "Access Denied" (seen in Dia's
-- history) or, in some layouts, "You need access".
router._deniedHosts = { ["docs.google.com"] = true, ["drive.google.com"] = true }
router._deniedTitles = { "Access Denied", "You need access" }

function router.isAccessDenied(url, title)
    if type(url) ~= "string" or type(title) ~= "string" then return false end
    local host = url:lower():match("^https?://([^/?#:]+)")
    if not host or not router._deniedHosts[host] then return false end
    for _, t in ipairs(router._deniedTitles) do
        if title:find(t, 1, true) then return true end
    end
    return false
end

function router.startCleanupTimer()
    return hs.timer.doEvery(300, function()
        local now = os.time()
        for url, t in pairs(router._cooldowns) do
            if now - t > router._cooldownSeconds then
                router._cooldowns[url] = nil
            end
        end
    end)
end

function router.startWatcher(browserMod, b, profilesMod, profileList, moverMod, opts)
    opts = opts or {}
    local flog = opts.flog or function() end
    local youtubeMod = opts.youtube

    local pending = {}
    local stopped = false
    local filter = hs.window.filter.new(false):setAppFilter(b.name)
    filter:subscribe(hs.window.filter.windowTitleChanged, function(win)
        if not win then return end

        local app = win:application()
        if not app or app:bundleID() ~= b.bundleID then return end

        local id = win:id()
        if pending[id] then pending[id]:stop() end
        pending[id] = hs.timer.doAfter(0.5, function()
            pending[id] = nil
            if stopped then return end
            local fw = hs.window.focusedWindow()
            if not fw or fw:id() ~= win:id() then return end

            local winIndex = moverMod.getWindowIndex(app, win, b, browserMod)
            if not winIndex then return end
            local url = browserMod.getURL(b, winIndex)
            if not url then return end

            flog("Title changed — URL: " .. url)

            local denied = router.isAccessDenied(url, win:title())
            local targetProfile = not denied and profilesMod.matchURL(url, profileList) or nil
            if not targetProfile and not denied then
                flog("No routing rule")
                return
            end

            local nativeName
            if b.bundleID == "company.thebrowser.dia" then
                nativeName = browserMod.getProfileName(b, winIndex)
                if not nativeName then return end
            end
            local currentProfile = profilesMod.detectCurrent(win:title(), profileList, nativeName)
            if denied then
                -- Google refused this document to the signed-in account here:
                -- try the next profile once. The cooldown stamped after the move
                -- stops it bouncing back if that profile is refused too.
                if not currentProfile or #profileList < 2 then return end
                targetProfile = profilesMod.findNext(currentProfile.name, profileList)
                flog("Google denied access in " .. currentProfile.name)
            end
            if currentProfile and currentProfile.name == targetProfile.name then
                flog("Already in correct profile (" .. currentProfile.name .. ")")
                return
            end

            if router.isOnCooldown(url) then
                flog("On cooldown, skipping")
                return
            end

            flog("=== Auto-routing to " .. targetProfile.name .. " ===")

            local movedURL = moverMod.moveTab(browserMod, b, app, profileList, targetProfile, {
                flog = flog,
                youtube = youtubeMod,
            })

            if movedURL then
                router.markRouted(movedURL)
                hs.notify.new(nil, {
                    title = (targetProfile.icon or "") .. "  Routed to " .. targetProfile.name,
                    informativeText = movedURL,
                    withdrawAfter = 2,
                }):send()
            end
        end)
    end)

    return { stop = function()
        stopped = true
        filter:unsubscribeAll()
        for _, timer in pairs(pending) do timer:stop() end
        pending = {}
    end }
end

return router
