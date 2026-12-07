# mac-cleanup

An agent skill that frees disk space on macOS without putting your data at risk.

[한국어 README](README.ko.md)

Ask your coding agent "my Mac is full, help me free some space" and it will scan, show you what can go and what each item costs, and delete only what you approve. Built for [Claude Code](https://claude.com/claude-code) and any agent that supports the Agent Skills format. The scripts also work on their own from a terminal.

## What it does

- **Scans** about 60 known locations and sizes them:
  - Xcode DerivedData, device support, simulators, SwiftPM, CocoaPods
  - npm, pnpm, Yarn, Bun, Deno, pip, uv, Poetry, Go, Cargo, Gradle, Maven, Homebrew
  - Chrome, Edge, Brave, Arc and Firefox caches
  - Cache folders of VS Code, Cursor, Slack, Discord, Notion, Figma and other Electron apps
  - Playwright, Cypress and Puppeteer browsers, Adobe media cache, old logs, the Trash
  - Reported only: local AI models (Ollama, Hugging Face, LM Studio), old language versions, Docker, iPhone backups
- **Sorts everything into three tiers** so you know what you are agreeing to:

  | Tier | Meaning | Example |
  | --- | --- | --- |
  | safe | Rebuilds itself. Costs only a slower next build or download. | DerivedData, npm cache |
  | review | Frees space but loses something. Confirmed one by one. | Xcode archives, simulator app data |
  | manual | Reported only. You get the steps; the scripts never delete it. | AI models, iPhone backups, Docker volumes |

- **Suggests files you may not need**: large files, duplicate files, installers, screen recordings, old downloads, `node_modules` and other build folders in projects untouched for months, apps you have not opened in half a year.
- **Moves your own files to the Trash** instead of deleting them, so anything can be put back.

## Safety

The scripts are written so that a mistake by the agent, or by you, cannot reach your data:

- **Dry run by default.** Nothing changes without `--apply`.
- **Allowlist only.** `clean.sh` takes target names from a fixed table, never a path.
- **No sudo, no root.** The scripts refuse to run as root and stay inside your home folder.
- **Symlinks are never followed.** A cache folder that is a symlink, or reached through one, is skipped.
- **Apple's own caches are off limits**, along with Containers, Keychains, Mail, Messages and Photos.
- **App data is never touched.** Inside an app's folder only cache folders with known names (`Cache`, `Code Cache`, `GPUCache`, ...) are emptied, never settings, logins or databases.
- **Running apps are respected.** A cache is skipped while its app is open.
- **Tested.** `tests/run.sh` checks every guard against a throwaway home directory.

Details: [references/targets.md](skills/mac-cleanup/references/targets.md).

## Install

With the [skills CLI](https://github.com/vercel-labs/skills):

```bash
npx skills add jooyoungho/mac-cleanup-skill
```

Or copy it by hand:

```bash
git clone https://github.com/jooyoungho/mac-cleanup-skill.git
cp -R mac-cleanup-skill/skills/mac-cleanup ~/.claude/skills/
```

Then ask the agent to free up disk space, or type `/mac-cleanup` in Claude Code.

## Use the scripts directly

```bash
cd skills/mac-cleanup/scripts

./scan.sh                                   # what can be reclaimed (read-only)
./clean.sh --all-safe                       # preview cleaning every safe target
./clean.sh --apply --all-safe               # do it
./clean.sh --apply xcode-derived-data npm-cache
./clean.sh --apply cache:com.spotify.client # one app's cache folder

./suggest.sh                                # large, duplicate, old and unused files (read-only)
./suggest.sh --min-size 200 --days 180
./trash.sh --apply ~/Projects/old-app/node_modules
```

Example scan:

```
Disk: 228G total, 25.6G free (89% used)

TIER        SIZE  TARGET                 WHAT
safe        4.1G  xcode-derived-data     Xcode build products and indexes; rebuilt on the next build
safe        1.9G  chrome-cache           Chrome web cache (not history, logins or bookmarks) [Google Chrome is running; quit it before cleaning]
safe        518M  npm-cache              npm download cache; packages are fetched again when needed
review      2.3G  xcode-archives         Xcode archives; holds dSYMs needed to symbolicate crashes of shipped builds
manual         -  docker                 Docker images, containers and volumes [Docker found; measure with 'docker system df']

Reclaimable: safe 6.5G, review 2.3G (app caches above not included)
Nothing was deleted. Preview a cleanup with: clean.sh <target>...
```

## Requirements

- macOS, with the built-in bash 3.2. Nothing to install.
- Optional: Full Disk Access for your terminal if you want the Trash and iPhone backups measured. Everything else works without it.

## Limits

- "Unused" is a guess from sizes and dates. Check each suggestion before removing it.
- App last-opened dates come from Spotlight, which does not record them for every app.
- Simulator targets need full Xcode. With only the Command Line Tools they are skipped.

## Development

```bash
tests/run.sh                                   # safety tests, in a temporary fake home
shellcheck -x --severity=warning skills/mac-cleanup/scripts/*.sh tests/run.sh
```

To add a cleanup target, add one line to the table in `skills/mac-cleanup/scripts/lib.sh`, describe it in `references/targets.md`, and add a test. A target belongs in the safe tier only if the tool that owns it rebuilds it without user action.

## License

[MIT](LICENSE)
