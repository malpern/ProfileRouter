local youtube = {}

function youtube.isVideo(url)
    local host, path = url:lower():match("^https?://([^/?#:]+)([^?#]*)")
    return ((host == "youtube.com" or host == "www.youtube.com" or host == "m.youtube.com") and path == "/watch")
        or (host == "youtu.be" and path ~= "" and path ~= "/")
end

function youtube.getVideoState(browserMod, b, windowIndex)
    local result = browserMod.executeJS(b, windowIndex,
        "var v = document.querySelector('video'); " ..
        "v ? JSON.stringify({time: Math.floor(v.currentTime), paused: v.paused}) : 'novideo'"
    )
    if not result then return nil, false end
    local s = tostring(result)
    if s == "novideo" then return nil, false end

    local time = tonumber(s:match('"time":%s*(%d+)')) or tonumber(s:match('\\"time\\":%s*(%d+)'))
    local pausedStr = s:match('"paused":%s*(%a+)') or s:match('\\"paused\\":%s*(%a+)')
    local paused = pausedStr == "true"

    if time and time > 0 then
        return time, not paused
    end
    return nil, false
end

function youtube.appendTimestamp(url, seconds)
    if not seconds or seconds <= 0 then return url end
    local base, fragment = url:match("^([^#]*)(.*)$")
    local path, query = base:match("^([^?]*)%??(.*)$")
    local params = {}
    for param in query:gmatch("[^&]+") do
        if not param:match("^t=") then params[#params + 1] = param end
    end
    params[#params + 1] = "t=" .. math.floor(seconds) .. "s"
    return path .. "?" .. table.concat(params, "&") .. fragment
end

function youtube.autoPlay(browserMod, b, windowIndex, delay, expectedURL)
    return hs.timer.doAfter(delay or 3, function()
        local index = type(windowIndex) == "function" and windowIndex() or windowIndex
        if not index then return end
        if expectedURL and browserMod.getURL(b, index) ~= expectedURL then return end
        browserMod.executeJS(b, index,
            "var v = document.querySelector('video'); if (v && v.paused) v.play();"
        )
    end)
end

return youtube
