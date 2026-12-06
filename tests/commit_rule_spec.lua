local helper = require("tests.test_helper")

local script = debug.getinfo(1, "S").source:match("@(.*/)") .. "../ProfileRouter.spoon/commit-rule.sh"

-- Keep the user's global and system git settings (hooks, credentials,
-- identity) out of these throwaway repositories.
local ENV = "GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 "

local function sh(cmd)
    local p = io.popen("export " .. ENV .. "; " .. cmd .. " 2>&1; echo \"rc=$?\"")
    local out = p:read("*a")
    p:close()
    local rc = tonumber(out:match("rc=(%d+)%s*$"))
    return rc, out
end

local function q(s) return "'" .. s:gsub("'", "'\\''") .. "'" end

describe("commit-rule.sh", function()
    local root, remote, clone, other

    local function git(dir, args)
        return sh("git -C " .. q(dir) .. " -c user.name=T -c user.email=t@example.com " .. args)
    end

    before_each(function()
        root = helper.tmpDir()
        remote, clone, other = root .. "remote.git", root .. "clone", root .. "other"
        sh("git init -q --bare -b main " .. q(remote))
        sh("git clone -q " .. q(remote) .. " " .. q(clone))
        for _, dir in ipairs({ clone }) do
            sh("git -C " .. q(dir) .. " config user.name T && git -C " .. q(dir) .. " config user.email t@example.com")
        end
        sh("mkdir -p " .. q(clone .. "/routes"))
        helper.writeFile(clone .. "/routes/", "smirk.txt", "smirkhealth.com\n")
        helper.writeFile(clone .. "/", "notes.txt", "draft\n")
        git(clone, "add -A")
        git(clone, "commit -qm init")
        git(clone, "push -q -u origin main")
    end)

    after_each(function()
        helper.rmDir(root)
    end)

    it("commits only the route file and pushes it", function()
        helper.writeFile(clone .. "/routes/", "smirk.txt", "smirkhealth.com\nasana.com\n")
        helper.writeFile(clone .. "/", "notes.txt", "unsaved edit\n")
        local rc = sh(q(script) .. " " .. q(clone .. "/routes/smirk.txt") .. " 'learn asana.com'")
        assert.equals(0, rc)
        local _, log = sh("git --git-dir=" .. q(remote) .. " log -1 --format=%s --name-only")
        assert.truthy(log:find("learn asana.com", 1, true))
        assert.truthy(log:find("routes/smirk.txt", 1, true))
        assert.is_nil(log:find("notes.txt", 1, true))
        local _, status = git(clone, "status --short")
        assert.truthy(status:find("notes.txt", 1, true))
    end)

    it("follows a symlinked routes folder into the repository", function()
        sh("ln -s " .. q(clone .. "/routes") .. " " .. q(root .. "linked"))
        helper.writeFile(clone .. "/routes/", "smirk.txt", "smirkhealth.com\nlinear.app\n")
        assert.equals(0, (sh(q(script) .. " " .. q(root .. "linked/smirk.txt") .. " 'learn linear.app'")))
    end)

    it("catches up with the remote before committing", function()
        sh("git clone -q " .. q(remote) .. " " .. q(other))
        helper.writeFile(other .. "/", "notes.txt", "from elsewhere\n")
        git(other, "commit -qam elsewhere")
        git(other, "push -q")
        helper.writeFile(clone .. "/routes/", "smirk.txt", "smirkhealth.com\nasana.com\n")
        assert.equals(0, (sh(q(script) .. " " .. q(clone .. "/routes/smirk.txt") .. " 'learn asana.com'")))
        local _, log = sh("git --git-dir=" .. q(remote) .. " log --format=%s")
        assert.truthy(log:find("learn asana.com\nelsewhere", 1, true))
    end)

    it("reports committed-but-not-pushed when the push is refused", function()
        sh("git clone -q " .. q(remote) .. " " .. q(other))
        helper.writeFile(other .. "/routes/", "smirk.txt", "smirkhealth.com\nconflict.com\n")
        git(other, "commit -qam conflicting")
        git(other, "push -q")
        helper.writeFile(clone .. "/routes/", "smirk.txt", "smirkhealth.com\nasana.com\n")
        assert.equals(4, (sh(q(script) .. " " .. q(clone .. "/routes/smirk.txt") .. " 'learn asana.com'")))
        local _, log = git(clone, "log -1 --format=%s")
        assert.truthy(log:find("learn asana.com", 1, true))
    end)

    it("does nothing outside a git repository", function()
        local plain = root .. "plain/"
        sh("mkdir -p " .. q(plain))
        helper.writeFile(plain, "smirk.txt", "x.com\n")
        assert.equals(3, (sh(q(script) .. " " .. q(plain .. "smirk.txt") .. " msg")))
    end)

    it("refuses a missing file", function()
        assert.equals(2, (sh(q(script) .. " " .. q(root .. "nope.txt") .. " msg")))
    end)
end)
