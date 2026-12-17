# Contributing to Dive Deck

Dive Deck is a Swift package for macOS 14 and later. Install a current Xcode or Command Line Tools. The app uses system frameworks. Node.js is only needed for the standalone browser replay checks.

## Work locally

Run these from the repository root.

```sh
./mac/build-app.sh
open mac/.build/DiveDeck.app
./mac/demo.sh
```

The default build uses ad hoc signing. A consistent certificate can help preserve macOS permission grants across builds. If you have a suitable identity, set `DIVE_DECK_SIGN_IDENTITY` in your environment. Keep its value out of source control. Use one installed app at a time.

The demo builds and opens **Forecast Reader** and **Practice Notebook**. Both use fictional data. You can build them without launching by passing `--build-only`. To run a model-driven task, configure [a provider](mac/README.md#choose-a-task-model) in Dive Deck. Model requests may incur charges.

## Run the checks

```sh
(cd mac && swift test)
(cd mac && swift test --filter TaskUpdateTests)
(cd mac && swift test --filter 'TaskMemoryTests|TransferTests/testMemory')
node --test tools/live-tuning.test.cjs
./mac/validate.sh
./mac/test-scenarios.sh
./mac/package-tests.sh
```

`validate.sh` runs the Swift suite, builds and packages the app and checks the outputs. The last two commands run [nine offline desktop scenarios](docs/DESKTOP-SCENARIOS.md) and build the test kit. Outputs live under `mac/.build/`. The hosted check uses a standard GitHub macOS runner without personal credentials.

### Optional tests

- To test planning against a compatible server, supply `DIVE_DECK_PLANNER_TEST_URL` and `DIVE_DECK_PLANNER_TEST_MODEL` in the test process environment. Provide `DIVE_DECK_PLANNER_TEST_KEY` via a secure local secret store if required. Run `swift test --filter TransferTests` from `mac/`. The desktop fixtures are synthetic. These checks make real model calls.
- `DIVE_DECK_TEST_KEYCHAIN=1` enables the disposable API key and encrypted history round trips. Keep it off on shared runners. Standard memory tests use temporary databases and synthetic records.
- To regenerate UI previews with sample data, run the following in `mac/`.

```sh
DIVE_DECK_PREVIEW_DIR="$PWD/.build/Previews" swift test --filter PreviewExportTests
```

Inspect exported images before sharing. Use the fictional demo apps for recordings, exclude other windows and remove audio. Keep original full-desktop recordings, logs, endpoint names, generated build products, local configuration, signing identities and credentials out of Git.

## Build a disk image

Use Xcode and [uv](https://docs.astral.sh/uv/) on a Mac. Run `./mac/package-dmg.sh` for a local test. It builds Apple silicon and Intel executables, combines them into one app and uses a pinned version of dmgbuild to lay out the disk image. The script mounts the DMG read-only, checks the app signature, executable, license and Applications shortcut, then ejects it. It never launches Dive Deck.

For distribution, start with a clean release checkout. Set `DIVE_DECK_SIGN_IDENTITY` to your Developer ID Application certificate name and `DIVE_DECK_NOTARY_PROFILE` to a Keychain profile configured with `xcrun notarytool store-credentials`. Run `./mac/package-dmg.sh --notarize`. This signs the app and disk image, submits the disk image to Apple, staples the ticket and checks both with Gatekeeper. Publish the versioned DMG and `SHA256SUMS.txt` from `mac/.build/` as release assets. Keep the local ZIP, PKG, test kit and build logs out of the release.

## Find the code

| Area | Files in `mac/Sources/DiveDeck/` |
| --- | --- |
| Menu, keyboard and panels | `App.swift`, `MenuBar.swift`, `CommandShortcut.swift`, `VoicePanel.swift`, `Overlay.swift` |
| Safety rules, prompts and takeover | `AppPolicy.swift`, `PromptPanel.swift`, `UserTakeover.swift`, `Preferences.swift` |
| Speech and interruptions | `VoiceSession.swift`, `InputController.swift`, `TaskUpdate.swift`, `ActionBoundary.swift` |
| Planning, execution and verification | `CommandCenter.swift`, `TaskPlan.swift`, `TaskChecklist.swift`, `DraftRevision.swift`, `RequestedDelay.swift`, `MacStep.swift` |
| Accessibility, window identity and cursor | `ControlMap.swift`, `HelperAccessibility.swift`, `WindowBehind.swift`, `WindowVision.swift`, `ActionPointer.swift` |
| Providers and credentials | `VideoEndpoint.swift`, `DecisionConnection.swift`, `ConnectionStore.swift`, `ChatGPTAccounts.swift` |
| Logging and transcript | `LiveLog.swift`, `LiveLogView.swift` |
| Task history and search | `TaskMemory.swift`, `TaskMemoryRecord.swift`, `TaskMemorySearch.swift`, `EncryptedTaskDatabase.swift`, `TaskMemoryView.swift` |

## Before opening a pull request

Describe how to reproduce the problem and what the user should see after the fix. Add an offline regression test when possible. For changes to desktop actions, cover target changes, cancellation and uncertain delivery. For a chain of tasks, check every requested outcome and verify an interrupted input cannot be sent twice. For provider changes, include tests for credential isolation and redirects. Explain any checks you could not run.

Follow the [security guidance](SECURITY.md) for sensitive issues. Contributions are covered by the [MIT license](LICENSE).
