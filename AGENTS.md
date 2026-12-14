# Repository Guidelines

## Info Flow feedback

The editable card lives in lib/widgets/editorial_card.dart. The home view wires
buttons across all four lists. EditorialFeedController.togglePositive changes one flag.
EditorialAction.positive maps the pair to clear, like, known_only or like_known.
Right swipes only add a heart. Keep the old known reason readable as a cap.
Use the atomic known_only action to remove a heart while retaining the cap.
Keep all actions visible as 48 dp targets with accessible labels and preserve
independent collection flags. HoldLabelButton owns tap versus hold handling.
Long presses only reveal the current action. HoldLabelSetting writes the local
delay via HoldLabelPreferences, loaded at startup. Keep the hold_label tests
alongside the feedback and layout regressions. Exercise test/editorial_feed_test.dart and test/editorial_reading_03_test.dart
using an isolated source snapshot under the Android project on E:.

## Project Structure & Module Organization

This repository is currently a Flutter-client bootstrap. The root contains project guidance (`README.md`, `CONTRIBUTING.md`), licensing, and the GitHub PR template. When the client is imported, keep the Flutter project at the repository root and use the conventional layout:

- `lib/`: application code, organized by feature or screen.
- `test/`: unit and widget tests; `integration_test/` for device-level flows.
- `assets/`: bundled images, fonts, and other static resources.
- `android/` and `ios/`: platform-specific configuration and native code.

Do not commit `.dart_tool/`, `build/`, local configuration, or generated signing material.

## Build, Test, and Development Commands

Run commands from the repository root:

```bash
flutter pub get                 # Install Dart/Flutter dependencies
flutter run                     # Launch on a connected device or emulator
flutter analyze                 # Run static analysis and lint checks
flutter test                    # Run unit and widget tests
flutter build apk --release     # Build a release Android APK
```

Use `flutter build apk --debug` for an installable Android development build.
Info Flow uses the Android application ID `io.infoflow.personal`.

## Info Flow reader

- `lib/models/reading.dart` parses optional artifact metadata on content responses.
- `lib/services/content_launcher.dart` keeps the reader and original playback entry points separate.
- Android Bilibili video launches use a validated canonical HTTPS URI and the `io.infoflow.personal/bilibili` channel in `MainActivity` to try package `tv.danmaku.bili`, then fall back to an external HTTPS launch. Reader timestamps override the URL timestamp while preserving its valid part number.
- Android YouTube video launches use a validated HTTPS watch URI and the `io.infoflow.personal/youtube` channel in `MainActivity` to try NouTube (`jp.nonbili.noutube`) before an external HTTPS launch.
- `lib/views/reader_web_view.dart` loads a single authenticated artifact. In direct mode, Android's `MainActivity` installs and expires a scoped WebView session cookie. In embedded Tailscale mode, `lib/services/tailnet_reading.dart` fetches the HTML and bounded PNG, JPEG, and WebP assets with the `ApiClient` session. WebView renders the static result from memory.

## Info Flow Android feed

- When the feed returns `batch_id`, the controller retains the current batch until it receives cards for a different ID. The view then scrolls home to the top. History paginates with `next_after` and favorites stay independent of watch-later and rating state. The history and favorites destinations appear only with batch-capable servers.
- The authenticated Android app opens EditorialHomeView from lib/main.dart. It shares the existing login, backend address, and tailnet settings.
- Video playback is handed off to the corresponding app or system browser. Account sign-in and article reading retain their own WebViews.
- `lib/providers/editorial_feed_controller.dart` owns the feed and watch-later API, the edition, session-local dislike editors, independent bookmarks, and serialized reading progress. Dislikes write immediately. Each item's reason edits and undo run serially against the rating saved before dislike. It reads the optional `refill` phase with a fallback to the legacy `state` field. Progress checks update and append cards within the current edition and topic selection.
- `lib/views/editorial_home_view.dart` restores `resume_id`, records a substantially visible center card after scrolling settles, and hands originals to ContentLauncher. It schedules up to 120 foreground GETs. The first 15 use two-second intervals, then five seconds during preparation or ten seconds while transcribing. The footer offers a manual progress check after the automatic window. When `refill.can_refill` is true during transcription, manual fetching can proceed while ongoing progress checks remain available. The controller submits `while_transcribing` for that request.
- When `refill.reserve_ready` is present, the footer shows the reserve count and recommendations enter the feed through manual requests. Foreground checks every minute and on resume reconcile expired cards while preserving feedback edits that are sending or failed. Same-topic date changes preserve the reading position. Successful opens and ratings use a read-only refresh. Older servers retain the edition bootstrap and the legacy refill footer.
- `lib/widgets/editorial_card.dart` measures each card's slot to fit the original title and summary and the optional reason panel. It also defines the actions and reason chips shared between the feed and watch-later list.
- YouTube cards with `description_only` show 「仅据简介审阅」 and have no reading action.
- Dislike reasons persist in the card's checked button. Saving a reason closes the editor, and opening or closing an existing editor does not write feedback. Keep the session's pre-dislike rating for undo and keep failed writes editable in place.
- A ready `item.reading` artifact opens through `ContentLauncher.openReading`. When a Bilibili item advertises `can_create_reading`, the same button starts or retries a reading, or checks its progress. Only opening the ready artifact records a reading action.
- The controller polls eligible pending or deferred readings by item ID, in groups of up to 30, and merges statuses across all lists. Legacy readings use bounded foreground list refreshes that merge only reading metadata.
- Run `flutter test test/editorial_feed_test.dart` for swipe, refill, progress, watch-later, connection compatibility, and Android handoff coverage. Windows host tests may require the isolated Dart-only Tailscale setup.

## Coding Style & Naming Conventions

Use Dart null safety, two-space indentation, and `dart format` before committing (`dart format .`). Name files and directories with `lower_snake_case`; use `UpperCamelCase` for classes, widgets, and enums, and `lowerCamelCase` for variables, methods, and parameters. Prefer small feature-focused widgets, immutable state where practical, and `const` constructors. Keep analyzer warnings at zero and follow the repository’s configured `flutter_lints` rules when added.

## Testing Guidelines

Name tests `*_test.dart` and place them beside the relevant test category under `test/`. Add regression coverage for behavior changes, especially API, authentication, and backend compatibility. Run `flutter analyze` and `flutter test`; there is no numeric coverage threshold yet. Manually verify supported platforms and OS versions and record them in the PR.

## Commit & Pull Request Guidelines

Use concise Conventional Commit subjects, matching the existing history and contribution guide: `feat:`, `fix:`, `docs:`, or `chore:` (for example, `feat: import Flutter mobile client`). Open PRs against `main` with a change summary, tested backend version, API/authentication notes, platform and OS coverage, and test results. Include screenshots for UI changes. Never include API keys, cookies, passwords, backend credentials, personal configuration, certificates, or signing files.
