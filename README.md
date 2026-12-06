# ProfileRouter.spoon

A Hammerspoon Spoon that routes browser tabs between profiles automatically. Press one key to move a tab, or let it route itself based on domain rules.

Supports **Dia** and **Google Chrome**. Works with any number of profiles.

## What it does

- **Ctrl+S** cycles the current tab to the next browser profile (under a second)
- **Auto-routing** moves tabs to the correct profile based on domain/path rules
- **YouTube** videos keep their playback position and resume playing after the move
- **External URLs** route to the right profile when Hammerspoon is your default browser
- **Cooldowns** prevent the auto-router from fighting you when you override it
- **Live-reload** — edit a route file, save, done

## Quick start (2 profiles)

### 1. Install Hammerspoon

```
brew install hammerspoon
```

### 2. Install the Spoon

Copy `ProfileRouter.spoon/` to `~/.hammerspoon/Spoons/`:

```
cp -r ProfileRouter.spoon ~/.hammerspoon/Spoons/
```

### 3. Create route files

Create `~/.hammerspoon/routes/` and add one text file per profile. The filename becomes the profile name.

```
mkdir -p ~/.hammerspoon/routes
```

**~/.hammerspoon/routes/work.txt**
```
slack.com
figma.com
linear.app
path:github.com/your-org
```

**~/.hammerspoon/routes/personal.txt**
```
youtube.com
reddit.com
amazon.com
path:github.com/yourusername
```

### 4. Load the Spoon

Add to `~/.hammerspoon/init.lua`:

```lua
hs.loadSpoon("ProfileRouter")
spoon.ProfileRouter:start()
spoon.ProfileRouter:bindHotkeys({ cycleTab = {{"ctrl"}, "s"} })
```

Reload your Hammerspoon config. That's it.

## How it works

**Profile detection:** Dia reports its active profile directly, and its window UUID
keeps routing attached to the correct window. Route filenames must match profile
names (`smirk.txt` → `Smirk`). Chrome uses window title patterns. The last route
alphabetically is the fallback for unmatched external URLs unless an explicit
configuration sets `isDefault`. Explicit configuration is never rewritten from
whichever windows happen to be open.

**Route files:** One domain per line. Lines starting with `#` are comments. Use `path:` for path-based matching:

```
# Domain rule — matches domain and all subdomains
slack.com

# Path rule — matches URLs starting with this path
path:github.com/your-org

# Google account rule — matches Google links that name an account by email
account:your-company.com
account:you@gmail.com
```

**Google accounts:** Google links can name the account they belong to, as
`?authuser=you@your-company.com` or `/u/you@your-company.com/`. An `account:` rule
matches that email (a domain covers every address at it and its subdomains) and
outranks domain and path rules. Account numbers such as `/u/0/` or `authuser=1`
are ignored: each Dia profile has its own Google sign-ins, so the same number is a
different account in each profile. Links without an email are routed by the other
rules, if any.

**Google "Access Denied":** If Google Docs, Sheets, Slides or Drive shows its
"Access Denied" page, the document belongs to an account signed in to another
profile, so ProfileRouter moves the tab to the next profile once. The usual
10-minute cooldown stops it bouncing back if that profile is refused too.

**Ctrl+S:** Cycles through profiles in order. With 2 profiles it toggles. With 3+ it advances to the next and wraps around.

**Learning from Ctrl+S:** When you move the same site to the same profile twice
within 30 days, the notification asks "Always open example.com in Smirk?". Click
**Always** and the site is added to that profile's route file, under
`# Learned from Ctrl+S moves`. A site an existing rule already routes is never
offered, and a site you ignore twice is not offered again. Counts are kept in
`~/.hammerspoon/profile-router-learned.tsv` (site names only); set
`learnThreshold` to change the count, or `learnFile = nil` to turn this off.
If the routes folder is in a git repository (for example a dotfiles repo it is
symlinked to), the route file is then committed and pushed on its own, so your other
Macs get the rule; other changes in that repository are left alone. A notification
says so if the push fails. Set `commitLearnedRules = false` to skip this.

**Auto-routing:** Watches for page loads (via window title changes), checks the URL against all route files, and moves the tab if it's in the wrong profile.

**Cooldowns:** When you manually move a tab with Ctrl+S, the URL goes on a 10-minute cooldown so the auto-router won't move it back. The notification includes an "Undo Cooldown" button.

## Browser-specific setup

### Dia

Dia uses its native profile commands to move the existing tab and switch profiles
in the current window. External links also open in the target profile of the
front window. No second profile window is required. This requires a Dia version
whose scripting dictionary includes tab `move` and profile `focus` commands.

Dia's JavaScript bridge is disabled because of a known crash; the router does
not launch Dia with `--enable-applescript-javascript`.

### Google Chrome

For YouTube features, enable JavaScript execution:

1. Open Chrome
2. Go to **View > Developer > Allow JavaScript from Apple Events**

## Explicit configuration

For Chrome, 3+ profiles, or custom title patterns, set config before calling `:start()`:

```lua
hs.loadSpoon("ProfileRouter")

spoon.ProfileRouter.browser = {
    name = "Google Chrome",
    bundleID = "com.google.Chrome",
    processName = "Google Chrome",
}

spoon.ProfileRouter.profiles = {
    { name = "Work",     titlePattern = "Work:",  routeFile = "work.txt",     icon = "💼" },
    { name = "School",   titlePattern = "School:", routeFile = "school.txt",  icon = "🎓" },
    { name = "Personal", titlePattern = nil,       routeFile = "personal.txt", icon = "🏠", isDefault = true },
}

spoon.ProfileRouter:start()
spoon.ProfileRouter:bindHotkeys({ cycleTab = {{"ctrl"}, "s"} })
```

## Configuration reference

| Property | Default | Description |
|----------|---------|-------------|
| `browser` | auto-detected | `{name, bundleID, processName}` |
| `profiles` | auto-discovered | List of profile tables |
| `routesDir` | `~/.hammerspoon/routes/` | Directory containing route files |
| `cooldownSeconds` | `600` | Cooldown duration after manual move |
| `debug` | `true` | Log to `~/.hammerspoon/profile-router.log` |

## Troubleshooting

**Check the log:** `tail -f ~/.hammerspoon/profile-router.log`

**No route files found:** Create at least one `.txt` file in `~/.hammerspoon/routes/`.

**Tabs not auto-routing:** Check that the domain is in a route file and the profile window title matches the expected pattern (`ProfileName: Page Title`).

**YouTube position not preserved:** Ensure the browser has JavaScript execution enabled (see browser-specific setup above).

## License

MIT

## Reliability and tests

Routing failures leave the source tab intact and do not start a cooldown. Dia
moves tabs natively; Chrome opens the destination successfully before closing the
source. Pending routing and browser-launch checks are cancelled on stop. Repeated
`start()` calls and hotkey bindings do not duplicate watchers or shortcuts.
External links wait asynchronously for a browser window, and report a failure
rather than opening in the wrong profile.

The activity log (`ProfileRouter.logFile`, default
`~/.hammerspoon/profile-router.log`) records web addresses as scheme and host
only, dates every line, and moves itself to `<logFile>.1` once it reaches
`ProfileRouter.logMaxBytes` (1 MB). Set `ProfileRouter.debug = false` to turn it off.

Run the test suite with `busted --shuffle` (Lua 5.1/LuaJIT, including
LuaFileSystem). Tests write their log to a temporary file, never to your own.
The standalone Dia move regression can also run with
`luajit tests/dia_routing_regression.lua`.
