local urlhandler = {}
local previousCallback
local registeredCallback
local pending = {}
local generation = 0

function urlhandler.register(browserMod, b, profilesMod, profileList, moverMod, opts)
    opts = opts or {}
    local flog = opts.flog or function() end
    urlhandler.unregister()
    previousCallback = hs.urlevent.httpCallback
    local currentGeneration = generation

    local function fail(message)
        flog("WARN: " .. message)
        hs.notify.new(nil, {
            title = "Link Open Failed",
            informativeText = message,
            withdrawAfter = 5,
        }):send()
    end

    registeredCallback = function(scheme, host, params, fullURL)
        if #profileList == 0 or type(fullURL) ~= "string" then return end
        flog("=== External URL: " .. fullURL .. " ===")
        local targetProfile = profilesMod.matchURL(fullURL, profileList)
        if not targetProfile then
            for _, p in ipairs(profileList) do
                if p.isDefault then targetProfile = p; break end
            end
            targetProfile = targetProfile or profileList[1]
        end
        flog("Routing to " .. targetProfile.name)

        local function openURL(attempt)
            if generation ~= currentGeneration then return end
            local app = hs.application.find(b.bundleID)
            if not app or #app:allWindows() == 0 then
                if attempt == 0 then hs.application.launchBundleID(b.bundleID) end
                if attempt < 10 then
                    local ticket = {}
                    pending[ticket] = hs.timer.doAfter(0.5, function()
                        pending[ticket] = nil
                        openURL(attempt + 1)
                    end)
                else
                    fail("Browser has no available window for " .. fullURL)
                end
                return
            end

            if b.bundleID == "company.thebrowser.dia" then
                if not browserMod.openInProfile(b, targetProfile.name, fullURL) then
                    fail("Could not open in Dia profile " .. targetProfile.name)
                end
            else
                local targetWin = moverMod.findProfileWindow(app, targetProfile, profileList)
                local targetIndex = targetWin and moverMod.getWindowIndex(app, targetWin)
                if not targetIndex then
                    fail("Open a " .. targetProfile.name .. " window first")
                    return
                end
                if browserMod.openTab(b, targetIndex, fullURL) == false then
                    fail("Could not open in " .. targetProfile.name)
                    return
                end
                targetWin:focus()
            end
            app:activate()
        end
        openURL(0)
    end
    hs.urlevent.httpCallback = registeredCallback
end

function urlhandler.unregister()
    generation = generation + 1
    for _, timer in pairs(pending) do timer:stop() end
    pending = {}
    if registeredCallback and hs.urlevent.httpCallback == registeredCallback then
        hs.urlevent.httpCallback = previousCallback
    end
    registeredCallback = nil
    previousCallback = nil
end

return urlhandler
