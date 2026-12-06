local helper = require("tests.test_helper")

describe("ProfileRouter init", function()
    local obj
    local logFile, learnFile

    before_each(function()
        hs.application.find = function() return nil end
        hs.osascript.applescript = function() return false, nil end
        package.loaded["tests.test_helper"] = nil
        _G.hs = require("tests.hs_mock")
        local spoonPath = debug.getinfo(1, "S").source:match("@(.*/)")
        spoonPath = spoonPath .. "../ProfileRouter.spoon/"
        hs.spoons.scriptPath = function() return spoonPath end
        obj = dofile(spoonPath .. "init.lua")
        -- Never write to the real ~/.hammerspoon log from a test.
        logFile = os.tmpname()
        obj.logFile = logFile
        learnFile = os.tmpname()
        obj.learnFile = learnFile
    end)

    after_each(function()
        os.remove(logFile)
        os.remove(logFile .. ".1")
        os.remove(learnFile)
        os.remove(learnFile .. ".tmp")
    end)

    describe("init", function()
        it("returns self", function()
            assert.equals(obj, obj:init())
        end)
    end)

    describe("metadata", function()
        it("has required fields", function()
            assert.equals("ProfileRouter", obj.name)
            assert.is_not_nil(obj.version)
            assert.is_not_nil(obj.author)
            assert.is_not_nil(obj.license)
        end)
    end)

    describe("defaults", function()
        it("has nil browser by default", function()
            assert.is_nil(obj.browser)
        end)

        it("has nil profiles by default", function()
            assert.is_nil(obj.profiles)
        end)

        it("has 600s cooldown", function()
            assert.equals(600, obj.cooldownSeconds)
        end)

        it("has debug enabled", function()
            assert.is_true(obj.debug)
        end)

        it("logs to ~/.hammerspoon/profile-router.log by default", function()
            local fresh = dofile(hs.spoons.scriptPath() .. "init.lua")
            assert.truthy(fresh.logFile:find("/.hammerspoon/profile%-router.log$"))
        end)

        it("routesDir points to ~/.hammerspoon/routes/", function()
            assert.truthy(obj.routesDir:find("/.hammerspoon/routes/$"))
        end)
    end)

    describe("start", function()
        it("returns self when no profiles found", function()
            local tmpDir = helper.tmpDir()
            obj.routesDir = tmpDir
            local result = obj:start()
            assert.equals(obj, result)
            helper.rmDir(tmpDir)
        end)

        it("sends notification when no profiles found", function()
            local notified = false
            hs.notify.new = function(_, opts)
                if opts and opts.informativeText and opts.informativeText:find("No route files") then
                    notified = true
                end
                return { send = function() end }
            end
            local tmpDir = helper.tmpDir()
            obj.routesDir = tmpDir
            obj:start()
            assert.is_true(notified)
            helper.rmDir(tmpDir)
        end)

        it("starts successfully with route files", function()
            local tmpDir = helper.tmpDir()
            helper.writeFile(tmpDir, "work.txt", "slack.com\n")
            helper.writeFile(tmpDir, "personal.txt", "youtube.com\n")
            obj.routesDir = tmpDir
            obj.debug = false
            local result = obj:start()
            assert.equals(obj, result)
            assert.is_not_nil(obj._profiles)
            assert.equals(2, #obj._profiles)
            obj:stop()
            helper.rmDir(tmpDir)
        end)

        it("uses explicit browser config", function()
            local tmpDir = helper.tmpDir()
            helper.writeFile(tmpDir, "work.txt", "slack.com\n")
            obj.routesDir = tmpDir
            obj.debug = false
            obj.browser = {
                name = "TestBrowser",
                bundleID = "com.test.browser",
                processName = "TestBrowser",
            }
            obj:start()
            assert.equals("TestBrowser", obj._browser.name)
            obj:stop()
            helper.rmDir(tmpDir)
        end)

        it("falls back to Dia when no browser detected", function()
            local tmpDir = helper.tmpDir()
            helper.writeFile(tmpDir, "work.txt", "slack.com\n")
            obj.routesDir = tmpDir
            obj.debug = false
            hs.application.find = function() return nil end
            obj:start()
            assert.equals("Dia", obj._browser.name)
            obj:stop()
            helper.rmDir(tmpDir)
        end)

        it("uses explicit profiles config", function()
            local tmpDir = helper.tmpDir()
            helper.writeFile(tmpDir, "w.txt", "slack.com\n")
            obj.routesDir = tmpDir
            obj.debug = false
            obj.profiles = {
                { name = "Alpha", routeFile = "w.txt" },
                { name = "Beta", isDefault = true },
            }
            obj:start()
            assert.equals(2, #obj._profiles)
            assert.equals("Alpha", obj._profiles[1].name)
            obj:stop()
            helper.rmDir(tmpDir)
        end)

        it("accepts custom cooldown setting", function()
            local tmpDir = helper.tmpDir()
            helper.writeFile(tmpDir, "work.txt", "slack.com\n")
            obj.routesDir = tmpDir
            obj.debug = false
            obj.cooldownSeconds = 120
            obj:start()
            assert.equals(120, obj.cooldownSeconds)
            obj:stop()
            helper.rmDir(tmpDir)
        end)
    end)

    describe("stop", function()
        it("cleans up watchers, timers, and hotkeys", function()
            local tmpDir = helper.tmpDir()
            helper.writeFile(tmpDir, "work.txt", "slack.com\n")
            obj.routesDir = tmpDir
            obj.debug = false
            obj:start()
            obj:bindHotkeys({ cycleTab = {{"ctrl"}, "s"} })
            obj:stop()

            local watcherCount = 0
            for _ in pairs(obj._watchers) do watcherCount = watcherCount + 1 end
            local timerCount = 0
            for _ in pairs(obj._timers) do timerCount = timerCount + 1 end
            local hotkeyCount = 0
            for _ in pairs(obj._hotkeys) do hotkeyCount = hotkeyCount + 1 end

            assert.equals(0, watcherCount)
            assert.equals(0, timerCount)
            assert.equals(0, hotkeyCount)
            helper.rmDir(tmpDir)
        end)

        it("returns self", function()
            assert.equals(obj, obj:stop())
        end)
    end)

    describe("bindHotkeys", function()
        it("registers cycleTab hotkey", function()
            obj:bindHotkeys({ cycleTab = {{"ctrl"}, "s"} })
            assert.is_not_nil(obj._hotkeys.cycleTab)
        end)

        it("registers cycleProfile hotkey", function()
            obj:bindHotkeys({ cycleProfile = {{"ctrl"}, "a"} })
            assert.is_not_nil(obj._hotkeys.cycleProfile)
        end)

        it("registers both hotkeys at once", function()
            obj:bindHotkeys({
                cycleTab = {{"ctrl"}, "s"},
                cycleProfile = {{"ctrl"}, "a"},
            })
            assert.is_not_nil(obj._hotkeys.cycleTab)
            assert.is_not_nil(obj._hotkeys.cycleProfile)
        end)

        it("returns self", function()
            local result = obj:bindHotkeys({ cycleTab = {{"ctrl"}, "s"} })
            assert.equals(obj, result)
        end)

        it("ignores unknown mappings", function()
            assert.has_no.errors(function()
                obj:bindHotkeys({ unknownAction = {{"ctrl"}, "x"} })
            end)
        end)
    end)

    describe("cycleTab", function()
        it("does nothing when browser not set", function()
            obj._browser = nil
            assert.has_no.errors(function()
                obj:cycleTab()
            end)
        end)

        it("does nothing when browser not frontmost", function()
            obj._browser = { bundleID = "com.test", name = "Test" }
            hs.application.frontmostApplication = function()
                return { bundleID = function() return "com.other" end }
            end
            assert.has_no.errors(function()
                obj:cycleTab()
            end)
        end)
    end)

    describe("learning from manual moves", function()
        local routesDir, notes, callbacks

        before_each(function()
            routesDir = helper.tmpDir()
            helper.writeFile(routesDir, "smirk.txt", "smirkhealth.com\n")
            helper.writeFile(routesDir, "personal.txt", "youtube.com\n")
            obj.routesDir = routesDir
            obj.debug = false
            obj:start()
            notes, callbacks = {}, {}
            hs.task.started = {}
            hs.notify.new = function(fn, opts)
                notes[#notes + 1] = opts
                callbacks[#callbacks + 1] = fn
                return { send = function() end }
            end
        end)

        after_each(function()
            obj:stop()
            helper.rmDir(routesDir)
        end)

        local function smirk()
            for _, p in ipairs(obj._profiles) do
                if p.name == "Smirk" then return p end
            end
        end

        it("offers a rule on the second move and adds it when accepted", function()
            assert.is_false(obj:_suggestRule("https://app.asana.com/0/1", smirk()))
            assert.is_true(obj:_suggestRule("https://app.asana.com/0/2", smirk()))
            assert.equals("Always", notes[1].actionButtonTitle)
            assert.truthy(notes[1].informativeText:find("app.asana.com", 1, true))
            callbacks[1]({ activationType = function() return hs.notify.activationTypes.actionButtonClicked end })
            local rules = helper.loadModule("profiles").loadRules(routesDir, "smirk.txt")
            assert.same({ "smirkhealth.com", "app.asana.com" }, rules.domains)
        end)

        it("commits and pushes the route file after adding a rule", function()
            obj:_suggestRule("https://app.asana.com/0/1", smirk())
            obj:_suggestRule("https://app.asana.com/0/2", smirk())
            callbacks[1]({ activationType = function() return hs.notify.activationTypes.actionButtonClicked end })
            local task = hs.task.started[#hs.task.started]
            assert.equals("/bin/sh", task.path)
            assert.truthy(task.args[1]:find("commit%-rule%.sh$"))
            assert.truthy(task.args[2]:find("/smirk.txt$"))
            assert.equals("ProfileRouter: open app.asana.com in Smirk", task.args[3])
            local before = #notes
            task._finish(0)
            assert.equals(before, #notes)
        end)

        it("warns when the learned rule could not be pushed", function()
            obj:_suggestRule("https://app.asana.com/0/1", smirk())
            obj:_suggestRule("https://app.asana.com/0/2", smirk())
            callbacks[1]({ activationType = function() return hs.notify.activationTypes.actionButtonClicked end })
            hs.task.started[#hs.task.started]._finish(4, "", "rejected")
            assert.equals("Learned rule not synced", notes[#notes].title)
            assert.truthy(notes[#notes].informativeText:find("not pushed", 1, true))
        end)

        it("stays quiet when the routes are not in a git repository", function()
            obj:_commitRouteFile(routesDir .. "smirk.txt", "msg")
            local before = #notes
            hs.task.started[#hs.task.started]._finish(3)
            assert.equals(before, #notes)
        end)

        it("does not commit when commitLearnedRules is off", function()
            obj.commitLearnedRules = false
            local before = #hs.task.started
            obj:_suggestRule("https://app.asana.com/0/1", smirk())
            obj:_suggestRule("https://app.asana.com/0/2", smirk())
            callbacks[1]({ activationType = function() return hs.notify.activationTypes.actionButtonClicked end })
            assert.equals(before, #hs.task.started)
        end)

        it("adds nothing when the suggestion is dismissed", function()
            obj:_suggestRule("https://app.asana.com/0/1", smirk())
            obj:_suggestRule("https://app.asana.com/0/2", smirk())
            callbacks[1]({ activationType = function() return 0 end })
            local rules = helper.loadModule("profiles").loadRules(routesDir, "smirk.txt")
            assert.same({ "smirkhealth.com" }, rules.domains)
        end)

        it("does not offer a site an existing rule routes", function()
            obj:_suggestRule("https://youtube.com/watch", smirk())
            assert.is_false(obj:_suggestRule("https://youtube.com/watch", smirk()))
        end)

        it("is off when learnFile is nil", function()
            obj:stop()
            obj.learnFile = nil
            obj:start()
            obj:_suggestRule("https://app.asana.com/0/1", smirk())
            assert.is_false(obj:_suggestRule("https://app.asana.com/0/2", smirk()))
        end)
    end)

    describe("cycleProfile", function()
        it("does nothing when browser not set", function()
            obj._browser = nil
            assert.has_no.errors(function()
                obj:cycleProfile()
            end)
        end)

        it("does nothing when browser not running", function()
            obj._browser = { bundleID = "com.test", name = "Test" }
            hs.application.get = function() return nil end
            assert.has_no.errors(function()
                obj:cycleProfile()
            end)
        end)

        it("focuses the next profile window", function()
            local focused = false
            local activated = false
            local personalWin = {
                title = function() return "My personal page" end,
                id = function() return 2 end,
                focus = function() focused = true end,
            }
            local mockApp = {
                bundleID = function() return "com.test" end,
                activate = function() activated = true end,
                allWindows = function()
                    return {
                        { title = function() return "Work: some page" end, id = function() return 1 end },
                        personalWin,
                    }
                end,
            }
            obj._browser = { bundleID = "com.test", name = "Test" }
            obj._profiles = {
                { name = "Work", titlePattern = "Work:", isDefault = false, rules = { domains = {}, paths = {} } },
                { name = "Personal", titlePattern = nil, isDefault = true, rules = { domains = {}, paths = {} } },
            }
            obj.debug = false
            hs.application.get = function() return mockApp end
            hs.application.frontmostApplication = function() return mockApp end
            hs.window.focusedWindow = function()
                return { title = function() return "Work: some page" end }
            end

            obj:cycleProfile()
            assert.is_true(focused)
            assert.is_true(activated)
        end)

        it("shows notification when target window not found", function()
            local notified = false
            hs.notify.new = function(_, opts)
                if opts and opts.title and opts.title:find("Profile Switch Failed") then
                    notified = true
                end
                return { send = function() end }
            end
            local mockApp = {
                bundleID = function() return "com.test" end,
                allWindows = function() return {} end,
            }
            obj._browser = { bundleID = "com.test", name = "Test" }
            obj._profiles = {
                { name = "Work", titlePattern = "Work:", isDefault = false, rules = { domains = {}, paths = {} } },
                { name = "Personal", titlePattern = nil, isDefault = true, rules = { domains = {}, paths = {} } },
            }
            obj.debug = false
            hs.application.get = function() return mockApp end
            hs.application.frontmostApplication = function() return mockApp end
            hs.window.focusedWindow = function()
                return { title = function() return "Work: some page" end }
            end

            obj:cycleProfile()
            assert.is_true(notified)
        end)
    end)
    describe("logging", function()
        local function readLog(path)
            local f = io.open(path, "r")
            if not f then return "" end
            local text = f:read("*a")
            f:close()
            return text
        end

        it("keeps only scheme and host of web addresses", function()
            assert.equals("URL: https://accounts.google.com",
                obj._redact("URL: https://accounts.google.com/signin/oauth?token=secret#x"))
            assert.equals("go https://github.com now",
                obj._redact("go https://github.com/malpern/repo?tab=1 now"))
            assert.equals("https://host.example",
                obj._redact("https://user:pass@host.example/path"))
            assert.equals("no address here", obj._redact("no address here"))
        end)

        it("writes dated, redacted lines to logFile only", function()
            local tmpDir = helper.tmpDir()
            obj.routesDir = tmpDir
            obj:start()
            obj:stop()
            helper.rmDir(tmpDir)
            local text = readLog(logFile)
            assert.truthy(text:find("^%d%d%d%d%-%d%d%-%d%d %d%d:%d%d:%d%d "))
        end)

        it("rotates the log to .1 when it reaches logMaxBytes", function()
            local f = io.open(logFile, "w")
            f:write(string.rep("x", 1000))
            f:close()
            obj.logMaxBytes = 1000
            local tmpDir = helper.tmpDir()
            obj.routesDir = tmpDir
            obj:start()
            obj:stop()
            helper.rmDir(tmpDir)
            assert.equals(string.rep("x", 1000), readLog(logFile .. ".1"))
            assert.is_nil(readLog(logFile):find("xxxx", 1, true))
        end)
    end)
end)
