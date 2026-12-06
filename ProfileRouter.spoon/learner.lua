-- Learn routing rules from manual moves. When the same site is moved to the
-- same profile `threshold` times (within `windowDays`), suggest a rule. A
-- suggestion that is ignored twice is not offered again for that site.
--
-- State is a small tab-separated file: host, profile, count, last move
-- (epoch seconds), times suggested. Hosts only: never paths or queries.

local learner = {}
learner.__index = learner

local DAY = 24 * 60 * 60

function learner.hostOf(url)
    if type(url) ~= "string" then return nil end
    local authority = url:lower():match("^https?://([^/?#]+)")
    if not authority then return nil end
    local host = authority:gsub("^.*@", ""):match("^([^:]+)")
    if not host or not host:find("%.") or host:match("^[%d%.]+$") then return nil end
    return (host:gsub("^www%.", ""))
end

function learner.new(opts)
    opts = opts or {}
    local self = setmetatable({
        file = opts.file,
        threshold = opts.threshold or 2,
        windowDays = opts.windowDays or 30,
        maxSuggestions = opts.maxSuggestions or 2,
        now = opts.now or os.time,
        entries = {},
    }, learner)
    self:load()
    return self
end

function learner:load()
    self.entries = {}
    if not self.file then return end
    local f = io.open(self.file, "r")
    if not f then return end
    for line in f:lines() do
        local host, profile, count, last, suggested =
            line:match("^([^\t]+)\t([^\t]+)\t(%d+)\t(%d+)\t(%d+)$")
        if host then
            self.entries[host] = {
                profile = profile, count = tonumber(count),
                last = tonumber(last), suggested = tonumber(suggested),
            }
        end
    end
    f:close()
end

function learner:save()
    if not self.file then return end
    local hosts = {}
    for host in pairs(self.entries) do hosts[#hosts + 1] = host end
    table.sort(hosts)
    local tmp = self.file .. ".tmp"
    local f = io.open(tmp, "w")
    if not f then return end
    for _, host in ipairs(hosts) do
        local e = self.entries[host]
        f:write(table.concat({ host, e.profile, e.count, e.last, e.suggested }, "\t"), "\n")
    end
    f:close()
    os.rename(tmp, self.file)
end

-- Record a manual move of `url` to `profileName`. `isRouted(url)` says whether
-- an existing rule already routes the URL (no suggestion is made then: either
-- it is redundant or it would contradict that rule). Returns the host to
-- suggest, or nil.
function learner:record(url, profileName, isRouted)
    local host = learner.hostOf(url)
    if not host then return nil end
    local now = self.now()
    local e = self.entries[host]
    if e and e.profile ~= profileName then
        e = nil
    elseif e and now - e.last > self.windowDays * DAY then
        e.count = 0
    end
    e = e or { profile = profileName, count = 0, suggested = 0 }
    e.count = e.count + 1
    e.last = now
    self.entries[host] = e

    local suggest = nil
    if e.count >= self.threshold and e.suggested < self.maxSuggestions
        and not (isRouted and isRouted(url)) then
        suggest = host
        e.suggested = e.suggested + 1
        e.count = 0
    end
    self:save()
    return suggest
end

-- The site now has a rule: stop tracking it.
function learner:forget(host)
    self.entries[host] = nil
    self:save()
end

-- Append `host` to a route file, under a heading for learned rules.
function learner.appendRule(path, host)
    local existing = ""
    local f = io.open(path, "r")
    if f then existing = f:read("*a"); f:close() end
    for line in existing:gmatch("[^\n]+") do
        if line:match("^%s*(.-)%s*$"):lower() == host then return true end
    end
    local out = {}
    if existing ~= "" and existing:sub(-1) ~= "\n" then out[#out + 1] = "\n" end
    if not existing:find("# Learned from Ctrl+S moves", 1, true) then
        out[#out + 1] = "\n# Learned from Ctrl+S moves\n"
    end
    out[#out + 1] = host .. "\n"
    f = io.open(path, "a")
    if not f then return false end
    f:write(table.concat(out))
    f:close()
    return true
end

return learner
