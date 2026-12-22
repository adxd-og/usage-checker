# Contributing

## Build from source

Requirements:
- macOS 26 (Tahoe) or newer: the app and its test host launch only there
- Xcode 26 or newer
- [xcodegen](https://github.com/yonaskolb/XcodeGen) — `brew install xcodegen`

One-time setup:
```bash
./scripts/setup.sh
```

This copies `signing.xcconfig.example` to `signing.xcconfig` and regenerates the Xcode project. Edit `signing.xcconfig` with your Apple Developer Team ID — find it at [developer.apple.com/account](https://developer.apple.com/account) → Membership Details.

Then either:
- Open `UsageTracker.xcodeproj` in Xcode and hit Run, or
- `./scripts/build_dmg.sh` to produce a DMG

## Releasing (for maintainers)

Production releases are notarized DMGs distributed via GitHub Releases, with Sparkle auto-update enabled.

### One-time setup

1. **Developer ID Application certificate** — Xcode → Settings → Accounts → select your team → Manage Certificates → + → Developer ID Application
2. **Sparkle EdDSA keys** — already generated; the public key lives in
   `project.yml` (`info.properties.SUPublicEDKey`) and the private key in the
   release Mac's login keychain ("Private key for signing Sparkle updates").
   **Back it up** (`generate_keys -x <file>`, tools ship inside the Sparkle
   SPM artifact under `build/DerivedData/SourcePackages/artifacts/sparkle/`) —
   losing it breaks the update chain for every installed copy. Note: the SU*
   keys must stay in the `info:` block, NOT `INFOPLIST_KEY_*` build settings —
   Xcode silently drops custom keys passed that way.
3. **Notarization** — nothing to set up. `notarize_dmg.sh` uploads the archive
   through the account Xcode is signed in to and makes the DMG again from the
   notarized app; the ticket is stapled to the app, the image carries none.
   To submit and staple the DMG itself with `notarytool` instead, make an
   app-specific password
   ([appleid.apple.com/account/manage](https://appleid.apple.com/account/manage)
   → Sign-In and Security → App-Specific Passwords), store a profile once and
   name it on each run:
   ```bash
   xcrun notarytool store-credentials "UsageChecker-Notary" \
     --apple-id "you@example.com" \
     --team-id "XXXXXXXXXX" \
     --password "xxxx-xxxx-xxxx-xxxx"
   NOTARY_PROFILE="UsageChecker-Notary" ./scripts/notarize_dmg.sh
   ```

### Local release

Bump `MARKETING_VERSION` + `CURRENT_PROJECT_VERSION` in `project.yml` and
`CLIText.version` in `CLICore/CLIText.swift`, add the
CHANGELOG section (the appcast release notes are generated from it) and commit.
Then, with the version for `X.Y.Z` and `CURRENT_PROJECT_VERSION` for `BUILD`:

```bash
git push origin main &&
./scripts/build_dmg.sh &&
./scripts/notarize_dmg.sh &&
gh release create vX.Y.Z build/Brioche.dmg --title "Brioche vX.Y.Z" --notes "..." &&
./scripts/update_appcast.sh X.Y.Z BUILD &&
git add docs/appcast.xml && git commit -m "Appcast: vX.Y.Z" && git push
```

The order matters, and `&&` keeps it: a step that fails stops the ones after it.

1. `main` is pushed first, because GitHub puts the tag on the pushed head when
   the release is created.
2. `build_dmg.sh` archives, exports with Developer ID and makes `build/Brioche.dmg`.
3. `notarize_dmg.sh` notarizes; `build/Brioche.dmg` then holds the notarized app.
4. `gh release create` publishes that image and creates the tag.
5. `update_appcast.sh` signs the image and prepends the appcast item. The update
   is offered once the feed is pushed.

The appcast lives in `docs/appcast.xml`, served by GitHub Pages (`main`,
`/docs`) at the `SUFeedURL`. Installed apps see the update within a day, or
immediately via **Check now** in Settings → General.

### GitHub Actions

Every push to `main` runs an **unsigned build check** (`build-check` job) —
no secrets needed; it catches toolchain/package breakage.

Pushing a tag like `v1.0.0` additionally runs the **release** job: build,
notarize, publish the DMG to a GitHub Release. Without the ASC secrets below
it skips with a warning (release locally instead); the appcast update stays a
local step either way because the Sparkle private key never leaves the
release Mac.

Required secrets in repo Settings → Secrets and variables → Actions:

| Secret | Value |
|--------|-------|
| `APPLE_ID` | Your Apple ID email |
| `APPLE_ID_PASSWORD` | App-specific password (xxxx-xxxx-xxxx-xxxx) |
| `APPLE_TEAM_ID` | Team ID from developer.apple.com |
| `DEVELOPER_ID_CERT_BASE64` | Developer ID Application cert exported as .p12, base64-encoded |
| `DEVELOPER_ID_CERT_PASSWORD` | Password you set when exporting the .p12 |
| `KEYCHAIN_PASSWORD` | Any random string — used for the temporary CI keychain |
| `ASC_KEY_ID` | App Store Connect API key ID (role: Admin) — cloud signing needs it for the app-group provisioning profiles |
| `ASC_ISSUER_ID` | Issuer ID from the same App Store Connect API page |
| `ASC_KEY_P8_BASE64` | The `.p8` key file, base64-encoded |

To export the .p12:
1. Keychain Access → My Certificates → right-click "Developer ID Application: …" → Export → save as `cert.p12` with a password
2. `base64 -i cert.p12 | pbcopy`
3. Paste the contents into the `DEVELOPER_ID_CERT_BASE64` GitHub secret

### Sparkle appcast

`./scripts/update_appcast.sh <version> <build>` signs `build/Brioche.dmg`
with the keychain key and prepends an `<item>` to `docs/appcast.xml`, with
release notes converted to HTML from that version's CHANGELOG section (so
write the CHANGELOG entry before running it). Commit + push; GitHub Pages
serves the feed at the `SUFeedURL`.

## Architecture overview

Plain SwiftUI + AppKit, with a command-line tool, two helpers and a widget:

- `Core/` — models, `AppState` (ObservableObject), provider coordinator, `HistoryStore` (JSON-on-disk), `Analytics` (burn-rate), `ProjectName` decoder
- `Providers/` — Claude OAuth, optional Anthropic Admin, Mistral's billing API with the key vibe keeps, and Codex, Antigravity and Grok through CodexBarCore
- `Services/` — keychain reader, HTTP client (429 backoff + microsecond ISO date parsing), Claude sign-in renewal through Claude Code, log aggregators for Claude, Codex, Grok and Mistral's vibe, notifications, Sparkle updater wrapper, widget bridge
- `UI/` — `StatusBarController` (NSStatusItem + tooltip ticker), `PopoverView`, `SettingsView`, `OnboardingView`, `FloatingWindow`, Liquid Glass helpers
- `UI/Island/` — the notch island: window, motion, navigation, ears
- `Pet/`, `Pets/` — the pets' rules, runtime and manifests
- `KeepAwake/`, `KeepAwakeCore/`, `KeepAwakeHelper/` — keep awake with the lid closed and its root daemon
- `Agents/`, `HookHelper/` — agent sessions, the hook helper and the hook, status line and MCP installers
- `CLICore/`, `CLI/` — the `brioche` command and MCP server
- `UI/Dashboard/` — Overview, Agents, History (chart, calendar, chats), Insights, Limits
- `UsageTrackerWidget/` — separate target: TimelineProvider + SwiftUI views for Small/Medium/Large, shared via App Group

State flow: the poll loop → `AppState.refreshNow()` → `ProviderCoordinator.snapshot()` → `@Published snapshot` → SwiftUI rerenders + `HistoryStore.append` + `WidgetBridge.publish` + `WidgetCenter.reloadAllTimelines`.

## Style

- Swift 6 (minimal strict concurrency)
- 4-space indents, no trailing semicolons
- Single-line `if`/`guard` are fine for short conditions
- Most types are file-private or internal; public Swift API surface is tiny

## Tests

XCTest, in `UsageTrackerTests/`. The two signing overrides are required, or the hardened runtime blocks XCTest injection and the runner hangs:

```bash
xcodegen generate
xcodebuild test -project UsageTracker.xcodeproj -scheme UsageTracker -destination 'platform=macOS' -derivedDataPath build/DerivedData ENABLE_HARDENED_RUNTIME=NO OTHER_CODE_SIGN_FLAGS=""
```
