<p align="center">
  <img src="icon/AppIcon-1024.png" alt="Claude Profiles app icon" width="160">
</p>

# Claude Profiles

Menu bar app that runs one Claude Desktop per account, side by side. Each profile has its own data folder (`--user-data-dir`), so each stays signed in. Nothing is signed out, swapped or copied.

## Use
- Menu bar icon (two people) → click a profile to open it, or bring it forward if it's already open. A check mark means it's running.
- Hotkeys: ⌃⌥⌘1 = Work, ⌃⌥⌘2 = Personal (by order in profiles.json).
- Manage → Edit Profiles… opens `~/Library/Application Support/ClaudeProfiles/profiles.json`. `dataDir` left out = Claude's normal folder.
- Optional `chromeProfile` (for example `"Profile 2"`, the last part of Profile Path in `chrome://version`): when Claude Profiles starts that Claude copy, it also opens a window in that Chrome profile, so Claude in Chrome has its own signed-in browser for each account. Manage → profile → Open Chrome Profile reopens it.
- CLI (for Raycast, scripts): `"~/Applications/Claude Profiles.app/Contents/MacOS/ClaudeProfiles" --open Personal` or `--list`.

## First-time sign-in for a new profile
Claude sends the browser sign-in back to whichever copy started first (anthropics/claude-code#98549). Two ways around it:
1. **Manage → Personal → Sign In…** quits the other copies, opens only Personal, and you sign in. Then reopen Work. Work stays signed in. Quitting Work stops any running Code sessions, but you can resume them.
2. **Finish Sign-In from Copied Link** (not tested yet): start sign-in in Personal, then on the browser's "Finish sign-in in the Claude app" page right-click **Open Claude** → Copy Link, then pick this. The link goes only to Personal's process, so Work stays open.

You only sign in once per profile.

## Build
`./build.sh --install` (needs Xcode command line tools). Unsigned local build, ad-hoc codesigned.

## Known limits
- Both copies use the same Dock icon. Tell them apart by the menu bar check mark, or with ⌃⌥⌘1/2.
- Claude Code in both profiles shares `~/.claude` (settings, memory, skills).
- If Claude auto-updates and relaunches the Personal copy, it may come back on the default folder. Quit it and reopen it from the menu.
- Each profile sets up its own Cowork VM (~1–2 GB) the first time you use Cowork there.

## Startup and Spotlight
- **Stay signed in:** each profile keeps its own login on disk, so restarts don't sign you out.
- **After a restart:** turn on Launch at Login (menu, or `ClaudeProfiles --launch-at-login on`). With **Open All Profiles at Startup** on (the default), every profile opens by itself, already signed in.
- **Spotlight:** open Claude Profiles from Spotlight and the switcher menu drops down. Use the arrow keys and Return to pick a profile.
- **Make it Spotlight's top hit for "claude":** Spotlight learns from what you pick. Choose Claude Profiles from the results 2–3 times and it moves to the top. To be sure, hide Claude itself: System Settings → Spotlight → Search Privacy → add `/Applications/Claude.app`.

## Icon
`swift icon/make-icon.swift icon` redraws `icon/AppIcon.icns`.

## Where chats live (so nothing gets lost)
- Chat history (transcripts): `~/.claude/projects/…`, shared by every profile. Never touched by this app.
- Sidebar list: `<profile folder>/claude-code-sessions/<org>/<account>/local_*.json`. Each profile only lists the entries in its own folder, for the account signed in there.
- To show a chat in another profile, copy its `local_*.json` into the same path in that profile's folder, with that profile quit.

## License
MIT. See [LICENSE](LICENSE).
