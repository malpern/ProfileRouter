local helper = require('tests.test_helper')

describe('routing reliability', function()
    local savedHS
    before_each(function()
        savedHS = hs
        hs = dofile('tests/hs_mock.lua')
        _G.hs = hs
    end)
    after_each(function() hs = savedHS; _G.hs = savedHS end)

    it('resolves Dia window indices by UUID rather than accessibility order', function()
        local browser = helper.loadModule('browser')
        hs.axuielement = { windowElement = function()
            return { attributeValue = function() return 'bigBrowserWindow_test-uuid' end }
        end }
        hs.osascript.applescript = function(script)
            assert.truthy(script:find('id of window i is "test-uuid"', 1, true))
            return true, 3
        end
        assert.equals(3, browser.getWindowIndex(browser.KNOWN[1], {}))
        hs.osascript.applescript = function() return false end
        assert.is_nil(browser.getWindowIndex(browser.KNOWN[1], {}))
    end)

    it('uses the native profile name even when the page title suggests another profile', function()
        local profiles = helper.loadModule('profiles')
        local list = helper.makeProfiles({name='Personal'}, {name='Smirk', isDefault=true})
        assert.equals(list[1], profiles.detectCurrent('Smirk: misleading title', list, 'Personal'))
        assert.is_nil(profiles.detectCurrent('Smirk: title', list, 'Unknown'))
    end)

    it('handles query-only URLs and respects path boundaries', function()
        local profiles = helper.loadModule('profiles')
        local list = helper.makeProfiles({name='Work', rules={domains={'slack.com'}, paths={'github.com/myorg'}}})
        assert.equals(list[1], profiles.matchURL('https://slack.com?foo=1', list))
        assert.equals(list[1], profiles.matchURL('https://slack.com#foo', list))
        assert.is_nil(profiles.matchURL('https://github.com/myorg-imposter/repo', list))
        assert.is_nil(profiles.matchURL('https://slack.com@evil.test/', list))
        assert.equals(list[1], profiles.matchURL('https://github.com/myorg/repo', list))
    end)

    it('preserves timestamp query parameters and fragments without matching fake YouTube hosts', function()
        local youtube = helper.loadModule('youtube')
        assert.is_false(youtube.isVideo('https://fakeyoutube.com/watch?v=1'))
        assert.is_false(youtube.isVideo('https://evil.test/youtu.be/123'))
        assert.equals('https://youtube.com/watch?v=1&t=42s#part',
            youtube.appendTimestamp('https://youtube.com/watch?t=30s&v=1#part', 42))
    end)

    it('never closes the source when the Chrome destination is absent or fails', function()
        local mover = helper.loadModule('mover')
        local source = {id=function() return 1 end, title=function() return 'Work: tab' end}
        hs.window.focusedWindow = function() return source end
        local windows = {source}
        local app = {allWindows=function() return windows end}
        local api = {
            getURL=function() return 'https://example.com' end,
            closeActiveTab=function() error('source must remain intact') end,
            openTab=function() return false end,
        }
        local target = {name='Personal', titlePattern='Personal:'}
        assert.is_nil(mover.moveTab(api, {bundleID='com.google.Chrome'}, app, {target}, target))
        windows[2] = {id=function() return 2 end, title=function() return 'Personal: tab' end}
        assert.is_nil(mover.moveTab(api, {bundleID='com.google.Chrome'}, app, {target}, target))
    end)

    it('routes external Dia links in the current window and restores the prior handler', function()
        local handler = helper.loadModule('urlhandler')
        local prior = function() end
        hs.urlevent.httpCallback = prior
        hs.application.find = function() return {allWindows=function() return {{}} end, activate=function() end} end
        local opened
        local api = {openInProfile=function(_, name, url) opened={name,url}; return true end}
        handler.register(api, {bundleID='company.thebrowser.dia'}, {matchURL=function() end}, {{name='Personal',isDefault=true}}, {})
        hs.urlevent.httpCallback('https','example.com',{},'https://example.com')
        assert.same({'Personal','https://example.com'},opened)
        handler.unregister()
        assert.equals(prior, hs.urlevent.httpCallback)
    end)

    it('does not block Hammerspoon while waiting for Dia to launch, and cancels retries on stop', function()
        local handler = helper.loadModule('urlhandler')
        local deferred, stopped
        hs.timer.doAfter = function(_, fn)
            deferred=fn
            return {stop=function() stopped=true end}
        end
        hs.application.launchBundleID = function() end
        handler.register({}, {bundleID='company.thebrowser.dia'}, {matchURL=function() end}, {{name='Personal'}}, {})
        hs.urlevent.httpCallback('https','example.com',{},'https://example.com')
        assert.is_function(deferred)
        handler.unregister()
        assert.is_true(stopped)
        deferred() -- A stale callback must not restart work.
    end)

    it('does not stamp a cooldown on a failed automatic move and cancels debounced checks', function()
        local router = helper.loadModule('router')
        local event, deferred, cancelled
        hs.window.filter.new = function()
            return {
                setAppFilter=function(self) return self end,
                subscribe=function(_, _, fn) event=fn end,
                unsubscribeAll=function() end,
            }
        end
        hs.timer.doAfter = function(_, fn)
            deferred=fn
            return {stop=function() cancelled=true end}
        end
        local app={bundleID=function() return 'test' end}
        local win={id=function() return 1 end, application=function() return app end,title=function() return '' end}
        hs.window.focusedWindow=function() return win end
        local target={name='Work'}
        local watcher=router.startWatcher({getURL=function() return 'https://example.com' end}, {name='Test',bundleID='test'},
            {matchURL=function() return target end,detectCurrent=function() return {name='Personal'} end}, {},
            {getWindowIndex=function() return 1 end,moveTab=function() return nil end})
        event(win)
        deferred()
        assert.is_false(router.isOnCooldown('https://example.com'))
        event(win)
        watcher:stop()
        assert.is_true(cancelled)
        deferred()
    end)
end)
