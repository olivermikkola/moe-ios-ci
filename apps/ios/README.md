# MoE for iPhone

A native SwiftUI client for the same `moe-core` phone listener the PWA uses. It
is not a second MoE: the core still picks the module, the module still owns its
data, and the phone still holds only a device token.

## What is here

- `Sources/` — the app: pairing, chats, approvals, library, settings, the native
  extras (Face ID, widget bridge, share capture, Spotlight, background refresh,
  dictation).
- `MoEKit/` — a Foundation-only Swift package: JSON models, the typed core client,
  thread-list rules and the shared snapshot. It builds and tests on Linux.
- `Widgets/` — the Home Screen widget extension.
- `ShareExtension/` — the share-sheet capture extension.
- `Tests/`, `UITests/` — hosted XCTest and a native UI smoke that writes
  screenshots into the `.xcresult`.
- `scripts/` — simulator test and unsigned device compile, used by the macOS
  workflow.

## What it does

Pair with a code from MoE Settings on the computer. The app keeps the device
token in Keychain and talks to the core over HTTPS, with the same `Host` and
`Origin` checks the phone listener already enforces.

Chats list every conversation, newest first with waiting runs on top, search
all of them, create a run with a
project/harness/model/effort, stream the turn by polling, show tool steps,
photos and markdown, and stop a run. Waiting runs sit at the top
of the chat list, and the question appears at the end of its chat.

Projects lists the folders MoE Deck knows. Opening one shows the chats of every
harness working in it, including chats in a separate git worktree, split into
waiting on you, working and done. A chat started there runs in that project.
When another agent is already working there, MoE Deck gives the new chat its own
copy of the code, unless you pick the shared folder. Hand over, in a chat, starts
another agent on the same work.

The library is searchable; page metadata, links,
bookmarks, files and history are native. A quick edit sends a real Yjs update
through the bundled Yjs engine in JavaScriptCore, but it flattens rich blocks;
rich writing stays in the Stillroom editor (see
[research](../../docs/ios/RESEARCH.md)).

Native additions: Face ID lock, Keychain, widget, share capture, Spotlight,
background approval checks with local notifications, dictation, haptics, deep
links and Siri/Shortcuts entry points.

## What is proven

- `swift test` in `MoEKit`: 16 tests, including real Deck/Stillroom JSON shapes.
- `qa/ios.sh`: the same client against disposable real Deck and Stillroom —
  enrol, list, page read, create a thread, send, receive an approval, decide it,
  read the reply, stop, and a real Yjs page replacement through Stillroom.
- `apps/ios/scripts/check-linux.sh`: Swift package tests plus syntax checks for
  every app, widget and extension source, and XcodeGen project generation.
- Codemagic `ios-simulator` build `6af4d58f9679c85ac0aecd29`: 12/12 tests
  passed on an iPhone 17 Pro simulator (iOS 26.5), with 10 native screenshots.
- Codemagic `ios-device-compile` build `6af4d5c39679c85ac0aecd47`: unsigned
  iPhoneOS build succeeded (`** BUILD SUCCEEDED **`), with `MoE.app` supporting
  iPhoneOS and both embedded extensions.

A Linux syntax check is not a substitute for the macOS build; the Codemagic run
is the native proof.

## Build

`MoE.xcodeproj` and its `Info.plist` files are committed so a plain clone opens in Xcode. It is generated
from `project.yml`: change that file, run `xcodegen generate --spec project.yml`,
and commit the result. CI and Xcode Cloud regenerate it before building.

Without a Mac, the public mirror's workflow ([ci/mirror/ios.yml](../../ci/mirror/ios.yml)) runs the
Swift package tests, generates the project using the Xcode Cloud post-clone hook,
builds and tests on an iPhone simulator, and checks that an unsigned iPhone
archive contains the app, widget and share extension. Xcode Cloud handles
signing and TestFlight uploads.

On a Mac:

```sh
brew install xcodegen
cd apps/ios
xcodegen generate --spec project.yml
xcodebuild test -project MoE.xcodeproj -scheme MoE \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' \
  CODE_SIGNING_ALLOWED=NO
```

Or run the same script CI uses:

```sh
bash apps/ios/scripts/test-ios-simulator.sh
```

The package alone, on any Swift 5.9+ platform:

```sh
cd apps/ios/MoEKit
swift test
swift run moe-probe http://127.0.0.1:7811 --host moe-qa.tail.ts.net:8443 --token /path/to/token
```

`moe-probe` is the real client, not a mock: it can pair, read, create a thread,
send, wait for an approval, decide it, read the reply and stop. Use a disposable
Deck and Stillroom, never `moedeck.service`.

## Signing, App Group and TestFlight

The bundle identifiers are:

| Target | Bundle ID |
|---|---|
| App | `com.olivermikkola.moe` |
| Widget | `com.olivermikkola.moe.widgets` |
| Share extension | `com.olivermikkola.moe.share` |
| Tests | `com.olivermikkola.moe.tests` / `.uitests` |

The app and both extensions share the App Group
`group.com.olivermikkola.moe`. [project.yml](project.yml) sets
`DEVELOPMENT_TEAM: 47X7GGT6ZB` and `CODE_SIGN_STYLE: Automatic` for Xcode Cloud
and device archives (the simulator and unsigned device scripts override those to
stay account-free).

- **Xcode Cloud (TestFlight):** builds every push to `main` and uploads it.
  [ci_scripts/ci_post_clone.sh](ci_scripts/ci_post_clone.sh) generates
  `MoE.xcodeproj` after cloning. The workflow, **Default**, lives at Apple, not in
  this repository; it was created on 2026-12-28 and App Store Connect can edit it.
  Its action must be **Archive - iOS** for TestFlight and App Store: a **Build**
  action only compiles and uploads nothing. It also needs the post-action
  **TestFlight Internal Testing** with the group **moesystems.com**: Apple doesn't
  give Xcode Cloud builds to testers without it. Check a merge with
  `gh api repos/olivermikkola/MoE/commits/<sha>/check-runs`.
  Xcode Cloud numbers its builds from 1, and 1.0 and 1.1 already have builds from
  elsewhere, so it starts at 1.2.
- **Codemagic (manual fallback):** `ios-testflight` in
  [codemagic.yaml](../../codemagic.yaml) signs and uploads a build when started by
  hand. The Apple key and certificate live in Codemagic. Its build numbers follow
  Apple's highest, so raise the version before going back to Xcode Cloud.
- **Public CI mirror:** `olivermikkola/moe-ios-ci` (all rights reserved,
  [ci/mirror/LICENSE](../../ci/mirror/LICENSE)) runs macOS simulator tests and
  unsigned archives free while keeping the main `MoE` repo private. Run
  [ci/make-ios-mirror.sh](../../ci/make-ios-mirror.sh) to publish a clean,
  history-free snapshot of `apps/ios` (refusing secrets, keys, and `ts.net`
  addresses):
  - `main`: `bash ci/make-ios-mirror.sh --ref origin/main --push`
  - PR branch: `bash ci/make-ios-mirror.sh --ref origin/<branch> --branch <branch> --push`
  - It uses one Mac per run, doesn't repeat files that already passed, and queues
    again by itself (up to 6 times) when GitHub had no free Mac. The new try is a
    new run, so look for the newest one on the branch.
  - Delete after merge: `git push https://github.com/olivermikkola/moe-ios-ci.git --delete <branch>`

The simulator and unsigned compile need no Apple account. They do not prove
device behaviour, signing, APNs or App Store acceptance.

## Previous macOS verification

The Linux checks cannot compile SwiftUI. The Codemagic app **MoE iOS**
(`6af496f04622675d1fbdda94`) uses a dedicated read-only deploy key, kept at
`~/.config/moe-ios-codemagic/deploy` and registered on the repository as
`Codemagic MoE iOS`. It runs the `ios-simulator` and `ios-device-compile`
workflows from `codemagic.yaml`.

On a Mac, run these from the repository root to reproduce the native CI steps:

```sh
bash apps/ios/ci_scripts/ci_post_clone.sh
bash apps/ios/scripts/test-ios-simulator.sh
bash apps/ios/scripts/build-ios-device.sh --archive
```

The simulator screenshots in `UITests` are only produced by that run.

## Known gaps

- Rich formatting is not preserved by the native quick edit; it replaces the
  body with paragraphs. Stillroom's rich editor is still the place for tables,
  task lists, headings and wikilinks.
- Push is local (background refresh) not APNs; see the research for the design.
- No Live Activity, Apple Watch app, iPad split view or Siri entities yet.
- A page that Stillroom has not indexed shows an empty body.

The research and the ordered queue are in
[`docs/ios/RESEARCH.md`](../../docs/ios/RESEARCH.md).
