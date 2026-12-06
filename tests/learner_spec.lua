local helper = require("tests.test_helper")
local learner = helper.loadModule("learner")

describe("learner", function()
    local dir, file, clock

    local function make(opts)
        opts = opts or {}
        opts.file = file
        opts.now = function() return clock end
        return learner.new(opts)
    end

    before_each(function()
        dir = helper.tmpDir()
        file = dir .. "learned.tsv"
        clock = 1000000
    end)

    after_each(function()
        helper.rmDir(dir)
    end)

    describe("hostOf", function()
        it("reduces a URL to its host without www", function()
            assert.equals("asana.com", learner.hostOf("https://www.Asana.com/0/123?x=1"))
            assert.equals("app.asana.com", learner.hostOf("https://user@app.asana.com:443/x"))
        end)

        it("ignores non-web, local and bare-IP addresses", function()
            assert.is_nil(learner.hostOf("file:///tmp/x.html"))
            assert.is_nil(learner.hostOf("http://localhost:3000/"))
            assert.is_nil(learner.hostOf("http://192.168.1.10/"))
            assert.is_nil(learner.hostOf(nil))
        end)
    end)

    describe("record", function()
        it("suggests a rule on the second move to the same profile", function()
            local l = make()
            assert.is_nil(l:record("https://app.asana.com/0/1", "Smirk"))
            assert.equals("app.asana.com", l:record("https://app.asana.com/0/2", "Smirk"))
        end)

        it("starts over when the site is moved to a different profile", function()
            local l = make()
            l:record("https://x.example.com/", "Smirk")
            assert.is_nil(l:record("https://x.example.com/", "Personal"))
            assert.equals("x.example.com", l:record("https://x.example.com/", "Personal"))
        end)

        it("forgets moves older than the window", function()
            local l = make({ windowDays = 30 })
            l:record("https://x.example.com/", "Smirk")
            clock = clock + 31 * 24 * 3600
            assert.is_nil(l:record("https://x.example.com/", "Smirk"))
        end)

        it("does not suggest a site an existing rule already routes", function()
            local l = make()
            local routed = function() return true end
            l:record("https://x.example.com/", "Smirk", routed)
            assert.is_nil(l:record("https://x.example.com/", "Smirk", routed))
        end)

        it("stops offering a site after it was suggested twice", function()
            local l = make()
            for _ = 1, 2 do
                l:record("https://x.example.com/", "Smirk")
                assert.equals("x.example.com", l:record("https://x.example.com/", "Smirk"))
            end
            l:record("https://x.example.com/", "Smirk")
            assert.is_nil(l:record("https://x.example.com/", "Smirk"))
        end)

        it("persists across restarts and stores hosts only", function()
            make():record("https://x.example.com/secret/path?token=abc", "Smirk")
            assert.equals("x.example.com", make():record("https://x.example.com/", "Smirk"))
            local f = io.open(file, "r"); local data = f:read("*a"); f:close()
            assert.is_nil(data:find("secret", 1, true))
            assert.is_nil(data:find("token", 1, true))
        end)

        it("forget drops a site", function()
            local l = make()
            l:record("https://x.example.com/", "Smirk")
            l:forget("x.example.com")
            assert.is_nil(make():record("https://x.example.com/", "Smirk"))
        end)

        it("works without a state file", function()
            local l = learner.new({ now = function() return clock end })
            l:record("https://x.example.com/", "Smirk")
            assert.equals("x.example.com", l:record("https://x.example.com/", "Smirk"))
        end)
    end)

    describe("appendRule", function()
        it("adds the host under a learned heading once", function()
            helper.writeFile(dir, "smirk.txt", "smirkhealth.com")
            assert.is_true(learner.appendRule(dir .. "smirk.txt", "app.asana.com"))
            assert.is_true(learner.appendRule(dir .. "smirk.txt", "linear.app"))
            assert.is_true(learner.appendRule(dir .. "smirk.txt", "linear.app"))
            local f = io.open(dir .. "smirk.txt"); local data = f:read("*a"); f:close()
            assert.equals("smirkhealth.com\n\n# Learned from Ctrl+S moves\napp.asana.com\nlinear.app\n", data)
        end)

        it("the result loads as domain rules", function()
            helper.writeFile(dir, "smirk.txt", "# Smirk\n")
            learner.appendRule(dir .. "smirk.txt", "app.asana.com")
            local rules = helper.loadModule("profiles").loadRules(dir, "smirk.txt")
            assert.same({ "app.asana.com" }, rules.domains)
        end)
    end)
end)
