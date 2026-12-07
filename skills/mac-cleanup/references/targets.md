# Cleanup targets

Every target `clean.sh` knows, what removing it costs, and the manual steps for things the scripts will not delete. The allowlist itself is the table in `scripts/lib.sh`; this file explains it.

## Safe tier

Caches that rebuild themselves. Cleaning costs time on the next build, install, launch or page load, and nothing else. `clean.sh --all-safe` covers all of them.

### Xcode and simulators

| Target | Location | After cleaning |
| --- | --- | --- |
| `xcode-derived-data` | `~/Library/Developer/Xcode/DerivedData` | Next Xcode build is a full rebuild and re-index. Skipped while Xcode is open. |
| `xcode-previews` | `~/Library/Developer/Xcode/UserData/Previews` | SwiftUI previews rebuild on first use. Skipped while Xcode is open. |
| `xcode-device-support` | `~/Library/Developer/Xcode/{iOS,watchOS,tvOS,visionOS} DeviceSupport` | Xcode copies symbols again the next time a device is connected (a few minutes). |
| `sim-caches` | `~/Library/Developer/CoreSimulator/Caches` | Rebuilt when a simulator next boots. |
| `sim-unavailable` | runs `xcrun simctl delete unavailable` | Removes simulators whose runtime is already gone. They could not be booted anyway. |
| `swiftpm-cache` | `~/Library/Caches/org.swift.swiftpm` | Swift packages download again on the next resolve. |
| `carthage-cache` | `~/Library/Caches/org.carthage.CarthageKit` | Dependencies download again on the next `carthage update`. |
| `cocoapods-cache` | `~/Library/Caches/CocoaPods` | Pods download again on the next `pod install`. |
| `ios-updates` | `~/Library/iTunes/{iPhone,iPad} Software Updates` | Downloaded iOS installers (several GB each). Downloaded again only if a device restore needs one. |

### JavaScript

| Target | Location | After cleaning |
| --- | --- | --- |
| `npm-cache` | `~/.npm/_cacache`, `_npx`, `_logs` | Packages download again on the next install; `npx` tools download again on next use. |
| `yarn-cache` | `~/Library/Caches/Yarn` | Packages download again. |
| `pnpm-store` | runs `pnpm store prune` | Removes only packages that no project links to. Existing projects keep working. |
| `pnpm-cache` | `~/Library/Caches/pnpm` | Registry metadata is fetched again. |
| `bun-cache` | `~/.bun/install/cache` | Packages download again. |
| `deno-cache` | `~/Library/Caches/deno` | Modules download and compile again. |
| `node-tool-caches` | `~/Library/Caches/{node-gyp,electron,electron-builder,typescript}` | Node headers, Electron binaries and type definitions download again when a build needs them. |

### Python, Go, Rust, JVM, Android

| Target | Location | After cleaning |
| --- | --- | --- |
| `pip-cache` | `~/Library/Caches/pip` | Wheels download or build again. |
| `uv-cache` | `~/.cache/uv` | Packages download again. Existing virtual environments keep working. |
| `poetry-cache` | `~/Library/Caches/pypoetry/artifacts`, `cache` | Packages download again. Poetry's virtualenvs, which live in the same parent folder, are not touched. |
| `precommit-cache` | `~/.cache/pre-commit` | Hook environments are rebuilt on the next commit. |
| `go-build-cache` | `~/Library/Caches/go-build` | Next `go build` compiles everything again. |
| `go-mod-cache` | runs `go clean -modcache` | Modules download again on the next build. |
| `cargo-cache` | `~/.cargo/registry/{cache,src}`, `~/.cargo/git/{checkouts,db}` | Crates download again on the next build. |
| `gradle-cache` | `~/.gradle/caches` | Next build downloads dependencies again, which can take a while. Skipped while a Gradle daemon is running. |
| `gradle-wrapper` | `~/.gradle/wrapper/dists` | `gradlew` downloads the Gradle version a project needs again. Skipped while a Gradle daemon is running. |
| `android-cache` | `~/.android/cache`, `~/.android/build-cache` | SDK tool metadata is fetched again. |
| `homebrew-cache` | `~/Library/Caches/Homebrew` | Only downloaded installers go. Installed formulae and casks are untouched. |

### Browsers

History, logins, bookmarks, extensions, cookies and open tabs live elsewhere in the profile and are untouched. Pages load a little slower at first. Each is skipped while the browser is open.

| Target | Location |
| --- | --- |
| `chrome-cache` | `~/Library/Caches/Google/Chrome`, plus cache folders in `~/Library/Application Support/Google/Chrome` |
| `edge-cache` | `~/Library/Caches/Microsoft Edge`, plus cache folders in `~/Library/Application Support/Microsoft Edge` |
| `brave-cache` | `~/Library/Caches/BraveSoftware/Brave-Browser`, plus cache folders in `~/Library/Application Support/BraveSoftware/Brave-Browser` |
| `arc-cache` | `~/Library/Caches/Arc`, plus cache folders in `~/Library/Application Support/Arc/User Data` |
| `firefox-cache` | `~/Library/Caches/Firefox` |

Safari keeps its cache inside a protected container, so there is no target for it. In Safari: Settings, Advanced, enable "Show features for web developers", then Develop, Empty Caches.

### Desktop apps built on Electron

`vscode-cache`, `cursor-cache`, `slack-cache`, `discord-cache`, `notion-cache`, `figma-cache`, `claude-desktop-cache`, `postman-cache`, `obsidian-cache`.

These apps store everything under `~/Library/Application Support/<App>`: settings, logins and local databases next to plain caches. The targets empty only folders with these exact names, at the top of the app's folder, one level down (a profile), or inside `Partitions/<name>`:

`Cache`, `Code Cache`, `GPUCache`, `DawnCache`, `DawnGraphiteCache`, `DawnWebGPUCache`, `GrShaderCache`, `GraphiteDawnCache`, `ShaderCache`, `CachedData`, `CachedExtensionVSIXs`, `CachedProfilesData`, `logs`

Nothing else in the app's folder is read or changed. The app starts a little slower once while it rebuilds the caches. Each target is skipped while its app is running. The App Store version of an app keeps its data in a sandbox container instead, where these targets find nothing.

### Other

| Target | Location | After cleaning |
| --- | --- | --- |
| `adobe-media-cache` | `~/Library/Application Support/Adobe/Common/{Media Cache Files,Media Cache,Peak Files}` | Premiere, After Effects and Audition rebuild previews and waveforms when a project is opened. Skipped while one of them is running. |
| `old-logs` | files in `~/Library/Logs` older than 7 days | Old app logs and crash reports are gone. Recent ones stay. |

## Review tier

These free real space but something is lost, or something must be run by hand to get it back. Ask about each one separately.

| Target | Location | What is lost |
| --- | --- | --- |
| `trash` | `~/.Trash` | Everything in the Trash, permanently. Most terminals cannot read the Trash without Full Disk Access; emptying it from Finder is simpler. |
| `xcode-archives` | `~/Library/Developer/Xcode/Archives` | Archived app builds and their dSYMs. Without the dSYM for a released build, its crash reports cannot be symbolicated. Keep archives of versions still in users' hands. |
| `sim-data` | runs `xcrun simctl erase all` | Every simulator returns to factory state: installed apps, their data, and logins inside simulators are gone. The simulators themselves stay. |
| `playwright-browsers` | `~/Library/Caches/ms-playwright` | Browser builds for Playwright, often 1 GB or more across versions. Tests fail until `npx playwright install` is run in each project. |
| `cypress-cache` | `~/Library/Caches/Cypress` | Cypress app binaries. Restore with `npx cypress install`. |
| `puppeteer-browsers` | `~/.cache/puppeteer` | Browser builds for Puppeteer. Restore with `npx puppeteer browsers install`. |
| `maven-repo` | `~/.m2/repository` | Dependencies download again, but artifacts installed locally with `mvn install` exist nowhere else and must be rebuilt. |
| `pub-cache` | `~/.pub-cache/{hosted,git}` | Dart and Flutter packages. `flutter pub get` restores them per project; tools installed with `dart pub global activate` must be activated again. |
| `cache:<name>` | `~/Library/Caches/<name>` | That one app's cache. Most apps rebuild it, but some keep offline content there (downloaded music, maps, previews) that must be downloaded again. Quit the app first. `com.apple.*` is always refused, and so is `pypoetry`, which holds virtualenvs (use `poetry-cache`). |

## Manual tier

`scan.sh` reports these and `clean.sh` refuses them. Explain the trade-off and hand the user the steps.

### Local AI models (`ai-models`)

Often the largest single item on a developer's Mac. Remove models with the tool that downloaded them, so its index stays correct.

```bash
ollama list                 # installed models and sizes
ollama rm <model>

hf cache ls                 # Hugging Face cache (older CLI: huggingface-cli scan-cache)
hf cache rm <repo>          # (older CLI: huggingface-cli delete-cache)
hf cache prune              # only revisions no branch or tag points at
```

LM Studio: delete models in the app's My Models view. Check `--help` before running the Hugging Face commands; their names changed between CLI versions.

### Language versions (`runtime-versions`)

Old Node, Python, Ruby, Rust and JDK versions add up. List them, keep what projects pin, and remove the rest with the version manager:

```bash
nvm ls            &&  nvm uninstall <version>
pyenv versions    &&  pyenv uninstall <version>
rbenv versions    &&  rbenv uninstall <version>
rustup toolchain list  &&  rustup toolchain uninstall <name>
sdk list java     &&  sdk uninstall java <version>
```

Global packages installed under a removed version go with it.

### Old Homebrew versions (`homebrew-old-versions`)

```bash
brew cleanup -n     # what would be removed, and how much space
brew cleanup        # remove old versions of installed packages and stale downloads
brew autoremove     # remove dependencies nothing needs any more
```

After `brew cleanup` an upgraded package can no longer be rolled back to its previous version without downloading it.

### Simulator runtimes (`sim-runtimes`)

Each iOS, watchOS, tvOS or visionOS runtime is several GB.

```bash
xcrun simctl runtime list                 # what is installed, with identifiers
xcrun simctl runtime delete <identifier>  # remove one
```

Or in Xcode: Settings, then Components (Platforms in older versions). A deleted runtime can be downloaded again from the same screen.

### Docker and other container tools (`docker`, `container-vms`)

```bash
docker system df          # what is using space
docker system prune       # stopped containers, unused networks, dangling images
docker system prune -a    # also every image not used by a container
docker builder prune      # build cache
docker volume prune       # unused volumes: this is where database data lives
```

`prune -a` means images are pulled or built again. `volume prune` can destroy data that exists nowhere else, so never suggest it without saying so. Docker Desktop also keeps one growing disk image; Settings, Resources shows its size limit.

Colima, OrbStack, Lima and Podman each keep a virtual machine disk in the user's home folder. The same `docker` commands work inside them. Deleting the machine (`colima delete`, `podman machine rm`) removes every image, container and volume in it.

### Android emulators (`android-avd`, `android-system-images`)

Remove devices in Android Studio's Device Manager, and system images in SDK Manager, so the IDE's records stay consistent. From the command line: `avdmanager delete avd -n <name>`.

### iPhone and iPad backups (`ios-backups`)

Stored in `~/Library/Application Support/MobileSync/Backup`. Delete them in Finder: connect or select the device, General, Manage Backups. Or System Settings, General, Storage, iOS Files. A local backup may be the only copy of that device's data, so check that an iCloud backup or a newer local one exists first.

### GarageBand and Logic sounds (`music-libraries`)

Instrument and loop libraries live in `/Library`, outside the home folder. Remove them in System Settings, General, Storage, Music Creation, or in the app's Sound Library manager. They can be downloaded again.

### Time Machine local snapshots (`tm-snapshots`)

macOS removes these on its own when space is needed, so they rarely need attention. To check: `tmutil listlocalsnapshots /`. Removing one by hand (`tmutil deletelocalsnapshots <date>`) is harmless to the backup disk but gives up that local restore point.

### Things only macOS can show

System Settings, General, Storage lists items the scripts cannot read without Full Disk Access: Messages attachments, Mail downloads, Podcasts and TV downloads, and Photos. Its recommendations (Store in iCloud, Optimise Storage, Empty Trash Automatically) are safe to suggest.

## Never touched

- Anything outside the home folder: `/Library`, `/System`, `/private/var`, `/Applications`.
- `~/Library/Application Support` apart from the named cache folders listed above, and all of `Containers`, `Group Containers`, `Preferences`, `Keychains`, `Mail`, `Messages`, `Mobile Documents` (iCloud Drive), `CloudStorage`.
- Photo, Music and TV libraries.
- Apple's own caches (`~/Library/Caches/com.apple.*`). macOS manages these, and several are protected anyway.

## How the scripts stay safe

- Dry run is the default. Nothing changes without `--apply`.
- `clean.sh` takes target ids, never paths. The ids map to a fixed table in `lib.sh`.
- Before emptying a folder, the script checks that it is a real directory inside the home folder, owned by the current user, not a symlink and not reached through one.
- Folders are emptied, not removed, so their permissions and the apps that expect them are unaffected.
- Inside an app's data folder, only folders with a known cache name are emptied, and only at fixed depths.
- The scripts refuse to run as root, and never call `sudo`.
- `trash.sh` moves, never deletes, and never overwrites something already in the Trash.
- `tests/run.sh` in the repository exercises each of these guards against a throwaway home directory.
