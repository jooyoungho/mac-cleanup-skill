---
name: mac-cleanup
description: Safely free up disk space on macOS. Scans caches, Xcode and simulator data, package-manager caches, browser and desktop-app caches, local AI models, the Trash, and finds large, duplicate, old or unused files, then cleans only what the user approves, always with a dry run first. Use when the user says their Mac is full or low on storage, asks to clear caches, DerivedData, simulators or node_modules, or wants to know what is safe to delete. Also triggers on Korean requests such as 맥 용량 확보, 디스크 정리, 저장 공간 부족, 캐시 삭제, 시뮬레이터 정리.
---

# mac-cleanup

Free disk space on a Mac without putting the user's data at risk. All deletion goes through the bundled scripts, which only touch an allowlist of caches that macOS and developer tools rebuild on their own.

The scripts live in `scripts/` next to this file. Run them by absolute path. They need no installation and no sudo.

| Script | What it does | Changes anything? |
| --- | --- | --- |
| `scripts/scan.sh` | Sizes every known cleanup target, grouped by tier | No |
| `scripts/suggest.sh` | Lists large files, duplicates, installers, screen recordings, old downloads, stale build folders, unused apps | No |
| `scripts/clean.sh` | Empties allowlisted cache folders | Only with `--apply` |
| `scripts/trash.sh` | Moves a file or folder to the Trash (recoverable) | Only with `--apply` |

## Rules

These hold for the whole session, whatever the user says about being in a hurry.

1. **Delete only through `clean.sh` and `trash.sh`.** Never run `rm`, `find -delete`, or `sudo` yourself, and never edit the scripts to widen what they accept. If the scripts refuse something, that refusal is the answer: tell the user why and, if they still want it gone, tell them how to remove it by hand.
2. **Dry run first, then ask.** Run `clean.sh` or `trash.sh` without `--apply`, show the user what would go and how much space it frees, and add `--apply` only after they say yes to that list.
3. **Approval covers what was shown.** A yes to the safe tier is not a yes to the review tier, and a yes to one file is not a yes to the folder it sits in.
4. **Never delete user content permanently.** Documents, downloads, projects, photos and apps go to the Trash through `trash.sh`, so the user can put them back. Only regenerable caches are deleted outright.
5. **Report what happened, not what was planned.** After cleaning, quote the freed-space line the script printed. If items were skipped, say which and why.

## Workflow

### 1. Scan

Run `scripts/scan.sh`. It takes a few seconds and prints one line per target:

```
TIER        SIZE  TARGET                 WHAT
safe        4.1G  xcode-derived-data     Xcode build products and indexes; rebuilt on the next build
review      2.3G  xcode-archives         Xcode archives; holds dSYMs needed to symbolicate crashes ...
manual         -  docker                 Docker images, containers and volumes [Docker found; ...]
```

Show the result to the user as a short table in their language, largest first, grouped by tier. Explain each tier in one line:

- **safe**: caches that rebuild themselves. The only cost is a slower next build, install or page load.
- **review**: frees space but loses something (Trash contents, old Xcode archives, simulator app data, another app's cache). Ask about each one separately.
- **manual**: reported only. The scripts never delete these. Give the user the command or steps from [references/targets.md](references/targets.md) and let them decide. This tier is often where the most space is: local AI models, old language versions, Docker.

A note in square brackets matters. "X is running; quit it before cleaning" means `clean.sh` will skip that target until the app is closed. "cannot be measured without Full Disk Access" means the terminal lacks permission; offer the Finder route instead (for the Trash: right-click the Trash icon, Empty Trash).

### 2. Ask what to clean

Ask the user which targets to clean. Offer "all safe targets" as the default choice, then the review targets one by one with what each costs. If the scan found very little, say so plainly and move on to step 4 rather than cleaning trivia.

### 3. Clean

```bash
scripts/clean.sh --all-safe                       # dry run of every safe target
scripts/clean.sh xcode-derived-data npm-cache     # dry run of chosen targets
scripts/clean.sh cache:com.spotify.client         # one app's folder in ~/Library/Caches
scripts/clean.sh --apply <same targets>           # delete, after the user approved the dry run
```

`clean.sh` accepts only target ids printed by `scan.sh` and `cache:<name>` entries. It never takes a path. When a target is skipped because its app is running, ask the user to quit the app and run it again. Do not reach for `--force` unless the user asks for it knowing the app may misbehave until restarted.

### 4. Suggest files the user may not need

When the caches are not enough, or the user asks what else they could remove, run `scripts/suggest.sh`. It can take a minute on a large home folder, and macOS may ask the user to allow the terminal to read Desktop, Documents or Downloads.

It reports large files, duplicate files, installers, screenshots and screen recordings, old downloads, build folders in projects nobody has touched for 90 days, the biggest hidden tool folders, and apps not opened for 180 days. Useful options: `--min-size 200` (MB), `--dup-min-size 20`, `--days 180`, `--root ~/Projects`.

These are guesses from sizes and dates. Present them as candidates, not as junk:

- Group them by kind and lead with the biggest wins.
- Never recommend removing something only because it is large or old. Say what it appears to be and let the user judge. If you cannot tell what a file is, say that.
- Build and dependency folders (`node_modules`, `.venv`, `target`, `Pods`, `build`) are the safest picks: they come back with one install or build command. Name that command.
- For duplicates, ask which copy to keep; never choose for the user. Copies made in Finder can share storage with the original, so say that the saving is an upper bound.
- The hidden-folder list is there to explain where space went. Never trash one of those folders. Point to the matching `clean.sh` target or the tool's own cleanup command instead.
- For apps, tell the user to uninstall the app themselves (drag it to the Trash, or use the vendor's uninstaller). Do not trash application bundles for them.
- Large files inside hidden tool folders (for example `~/.ollama` or `~/.cache/huggingface`) should be removed with that tool's own command, not by hand.

### 5. Move approved items to the Trash

```bash
scripts/trash.sh <path>...            # dry run
scripts/trash.sh --apply <path>...    # move to the Trash
```

Pass only the exact paths the user approved. The first run may show a macOS prompt asking to let the terminal control Finder; that is what gives the items a working "Put Back". Remind the user that space is freed only when they empty the Trash, and that emptying is their call.

### 6. Report

Finish with: free space before and after (from the `clean.sh` output), what was cleaned, what was moved to the Trash and is still recoverable, what was skipped and why, and any manual-tier items worth their attention.

## What is off limits

`clean.sh` and `trash.sh` enforce these, and you should not look for a way around them:

- Anything outside the user's home folder, and anything that needs sudo.
- `~/Library` apart from the allowlisted caches: no Containers, Group Containers, Preferences, Keychains, Mail, Messages or Photos data. Inside `Application Support`, only the named cache folders of the listed apps (`Cache`, `Code Cache`, `GPUCache` and the like), never an app's settings, logins or databases.
- Apple's own caches (`com.apple.*`) and system temp folders under `/private/var`.
- Symlinks: a cache folder that is a symlink, or reached through one, is skipped rather than followed.
- AI models, language versions, iPhone backups, Docker data, simulator runtimes, Android images and Time Machine snapshots: report and explain only.

For the full target list, what each one costs, and the manual commands, read [references/targets.md](references/targets.md).
