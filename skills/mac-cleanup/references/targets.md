# Cleanup targets

Every target `clean.sh` knows, what removing it costs, and the manual steps for things the scripts will not delete. The allowlist itself is the table in `scripts/lib.sh`; this file explains it.

## Safe tier

Caches that rebuild themselves. Cleaning costs time on the next build, install or page load, and nothing else. `clean.sh --all-safe` covers all of them.

| Target | Location | After cleaning |
| --- | --- | --- |
| `xcode-derived-data` | `~/Library/Developer/Xcode/DerivedData` | Next Xcode build is a full rebuild and re-index. Skipped while Xcode is open. |
| `xcode-previews` | `~/Library/Developer/Xcode/UserData/Previews` | SwiftUI previews rebuild on first use. Skipped while Xcode is open. |
| `xcode-device-support` | `~/Library/Developer/Xcode/{iOS,watchOS,tvOS,visionOS} DeviceSupport` | Xcode copies symbols again the next time a device is connected (a few minutes). |
| `sim-caches` | `~/Library/Developer/CoreSimulator/Caches` | Rebuilt when a simulator next boots. |
| `sim-unavailable` | runs `xcrun simctl delete unavailable` | Removes simulators whose runtime is already gone. They could not be booted anyway. |
| `npm-cache` | `~/.npm/_cacache`, `_npx`, `_logs` | Packages download again on the next install; `npx` tools download again on next use. |
| `yarn-cache` | `~/Library/Caches/Yarn` | Packages download again. |
| `pnpm-store` | runs `pnpm store prune` | Removes only packages that no project links to. Existing projects keep working. |
| `bun-cache` | `~/.bun/install/cache` | Packages download again. |
| `pip-cache` | `~/Library/Caches/pip` | Wheels download or build again. |
| `uv-cache` | `~/.cache/uv` | Packages download again. Existing virtual environments keep working. |
| `homebrew-cache` | `~/Library/Caches/Homebrew` | Only downloaded installers go. Installed formulae and casks are untouched. |
| `cocoapods-cache` | `~/Library/Caches/CocoaPods` | Pods download again on the next `pod install`. |
| `go-build-cache` | `~/Library/Caches/go-build` | Next `go build` compiles everything again. |
| `gradle-cache` | `~/.gradle/caches` | Next build downloads dependencies again, which can take a while. Skipped while a Gradle daemon is running. |
| `cargo-cache` | `~/.cargo/registry/cache`, `~/.cargo/registry/src` | Crates download again on the next build. |
| `chrome-cache` | `~/Library/Caches/Google/Chrome` | Pages load a little slower at first. History, logins, bookmarks and extensions live elsewhere and are untouched. Skipped while Chrome is open. |
| `firefox-cache` | `~/Library/Caches/Firefox` | Same as Chrome. Skipped while Firefox is open. |
| `old-logs` | files in `~/Library/Logs` older than 7 days | Old app logs and crash reports are gone. Recent ones stay. |

## Review tier

These free real space but something is lost. Ask about each one separately.

| Target | Location | What is lost |
| --- | --- | --- |
| `trash` | `~/.Trash` | Everything in the Trash, permanently. Most terminals cannot read the Trash without Full Disk Access; emptying it from Finder is simpler. |
| `xcode-archives` | `~/Library/Developer/Xcode/Archives` | Archived app builds and their dSYMs. Without the dSYM for a released build, its crash reports cannot be symbolicated. Keep archives of versions still in users' hands. |
| `sim-data` | runs `xcrun simctl erase all` | Every simulator returns to factory state: installed apps, their data, and logins inside simulators are gone. The simulators themselves stay. |
| `cache:<name>` | `~/Library/Caches/<name>` | That one app's cache. Most apps rebuild it, but some keep offline content there (downloaded music, maps, previews) that must be downloaded again. Quit the app first. `com.apple.*` is always refused. |

## Manual tier

`scan.sh` reports these and `clean.sh` refuses them. Explain the trade-off and hand the user the steps.

### Simulator runtimes (`sim-runtimes`)

Each iOS, watchOS, tvOS or visionOS runtime is several GB.

```bash
xcrun simctl runtime list                 # what is installed, with identifiers
xcrun simctl runtime delete <identifier>  # remove one
```

Or in Xcode: Settings, then Components (Platforms in older versions). A deleted runtime can be downloaded again from the same screen.

### Docker (`docker`)

```bash
docker system df          # what is using space
docker system prune       # stopped containers, unused networks, dangling images
docker system prune -a    # also every image not used by a container
docker volume prune       # unused volumes: this is where database data lives
```

`prune -a` means images are pulled or built again. `volume prune` can destroy data that exists nowhere else, so never suggest it without saying so. Docker Desktop also keeps one growing disk image; Settings, Resources shows its size limit.

### Android emulators (`android-avd`, `android-system-images`)

Remove devices in Android Studio's Device Manager, and system images in SDK Manager, so the IDE's records stay consistent. From the command line: `avdmanager delete avd -n <name>`.

### iPhone and iPad backups (`ios-backups`)

Stored in `~/Library/Application Support/MobileSync/Backup`. Delete them in Finder: connect or select the device, General, Manage Backups. Or System Settings, General, Storage, iOS Files. A local backup may be the only copy of that device's data, so check that an iCloud backup or a newer local one exists first.

### Time Machine local snapshots (`tm-snapshots`)

macOS removes these on its own when space is needed, so they rarely need attention. To check: `tmutil listlocalsnapshots /`. Removing one by hand (`tmutil deletelocalsnapshots <date>`) is harmless to the backup disk but gives up that local restore point.

## Never touched

- Anything outside the home folder: `/Library`, `/System`, `/private/var`, `/Applications`.
- `~/Library/Application Support`, `Containers`, `Group Containers`, `Preferences`, `Keychains`, `Mail`, `Messages`, `Mobile Documents` (iCloud Drive), `CloudStorage`.
- Photo, Music and TV libraries.
- Apple's own caches (`~/Library/Caches/com.apple.*`). macOS manages these, and several are protected anyway.

## How the scripts stay safe

- Dry run is the default. Nothing changes without `--apply`.
- `clean.sh` takes target ids, never paths. The ids map to a fixed table in `lib.sh`.
- Before emptying a folder, the script checks that it is a real directory inside the home folder, owned by the current user, not a symlink and not reached through one.
- Folders are emptied, not removed, so their permissions and the apps that expect them are unaffected.
- The scripts refuse to run as root, and never call `sudo`.
- `trash.sh` moves, never deletes, and never overwrites something already in the Trash.
- `tests/run.sh` in the repository exercises each of these guards against a throwaway home directory.
