# dufs_client — mobile client for the self-hosted cloud

A Flutter Android app (`com.kuhy.dufs_client`) for the dufs cloud: browse
folders, view images (pinch-zoom), play videos (streaming/seek), upload any
number of files of any type in one pick, download into the phone's public
`Download/` folder, and delete — all over WebDAV with HTTP Basic auth. Uploads
and downloads stream chunk by chunk with a progress banner and a Cancel button;
a finished download is announced as `Saved to Download/<name>` with an **Open**
action.

Built as Phase 4 of the self-hosted-cloud work (dufs + KeePass sync + media sync
+ web gallery). This is a standalone companion app, kept outside the
`testsAndMisc` monorepo like the other `com.kuhy.*` apps.

## Status

- `flutter analyze --fatal-infos --fatal-warnings` clean (very_good_analysis,
  strict, docs required).
- `flutter test --coverage`: We ran 264 tests with **100% line coverage**.
  The tests hit 1709 of 1709 lines.
  The tests check the `WebDAV` client and its file sends.
  They check how you search, sort and move files.
  They check each way to view a file.
- **Installed and running on `23181JEGR08034`** from the release APK.

We sign each `APK` with the shared `kuhy` key.
Our `android/key.properties` file holds the path to that key.
So `adb install -r` can add the new app on top.
The app keeps your pass word in `flutter_secure_storage`.
If `key.properties` is not there, `gradle` picks the `debug` key.
You can see this in `android/app/build.gradle.kts`.

## First run

Launch it, tap the gear icon, and enter:

- **Server URL**: `https://kuhy-cloud.duckdns.org`
- **Username**: your dufs web user
- **Password**: your dufs web password (stored in the Android keystore via
  `flutter_secure_storage`, not in plain preferences)

Then browse from the cloud root.

## Deploy to the phone (`23181JEGR08034`)

`bash ~/.claude/scripts/phone_deploy.sh <this dir> --release --shot out.png`
does the whole pipeline: focus-mode whitelist check (`com.kuhy.*` apps are
otherwise killed ~1s after launch; the list lives in
`~/src/phone-focus-mode/config.sh`), release build with a build number derived from
the installed one, `adb install -r` (NEVER uninstall — that wipes stored
credentials), launch, screenshot. Then verify on-device (see the
`phone-deploy` skill).

## Architecture

- `lib/services/dufs_client.dart` — WebDAV over `http` (PROPFIND list, GET/PUT/
  DELETE), Basic-auth headers reused by `Image.network` and the video player.
  `upload` streams a `Stream<List<int>>` through a `StreamedRequest` with
  backpressure (`addStream`), `download` hands chunks to a callback; both take
  an `onProgress` byte counter and a `TransferCancel` flag. Progress
  denominators come from the picker / PROPFIND size, never `Content-Length`.
- `lib/models/transfer_progress.dart` — the banner model (`index/total`,
  bytes done/size, cancel flag) shared by uploads, downloads and zips.
- `android/.../MainActivity.kt` + `lib/services/public_downloads.dart` +
  `lib/services/device_picker.dart` — one MethodChannel
  (`com.kuhy.dufs_client/downloads`). Downloads are staged in the temp dir,
  moved into the public `Download/` collection through MediaStore (API 29+,
  hence `minSdk = 29`; MediaStore renames on collision and the toast shows the
  final name) and opened with `ACTION_VIEW`. Uploads come from a Storage Access
  Framework picker (`ACTION_OPEN_DOCUMENT`, multi, any type) whose content URIs
  are read chunk by chunk over the channel — no copy into the app cache, which
  is what `file_picker` does before returning and cost ~40 s for a 1 GB file.
  A cancelled upload DELETEs the truncated file dufs has already written.
- The app shows its files when it has no server.
  `lib/services/listing_cache.dart` keeps a copy of each folder list.
  It keeps `/.meta/index.json` too.
  It keeps them in `shared_preferences` and has a cap of `2 MB`.
  At the cap, it first drops the old copies.
  A folder shows its copy at once.
  Then the app asks the server and shows the new list.
  When the server fails, the app keeps the copy.
  The row at the end of the files then shows `cloud_off`.
- `lib/services/upload_queue.dart` keeps each upload that the server missed.
  It keeps the link to the file and the right to read it (`PickedDocs.kt`).
  It does not copy the file.
  The app sends the queue when the server sends a list.
  The app sends it on each start and each minute too.
  When the server says no, the app drops the file and shows its name.
  The badge on the upload button counts the files in the queue.
- Each server and user has its own copies and its own queue.
  You can run the tests in `test/browser_screen_offline_test.dart` and
  `test/browser_screen_upload_queue_test.dart`.
- `lib/services/auto_move.dart` moves phone files to the cloud.
  It checks four phone folders: `Download`, `Pictures`, `DCIM`, `Movies`.
  It takes each image and video there.
  It puts each one in `/Phone/<same path>` in the cloud.
  It first sends the file as `.<name>.part`, then gives it its real name.
  A fresh `PROPFIND` then checks the size in the cloud.
  Only then does the app wipe the phone copy.
  `dufs` drops the `Overwrite: F` rule of a `MOVE`.
  So a fresh list of the folder picks a free name, like `<stem>_1.<ext>`.
  The cloud may hold a file of the same name and size.
  The app then just wipes the phone copy.
  The app skips new files, empty files and files with a dot name.
  It skips its own saves in `Download/` too.
  It skips each file in a `dufs-selection…` folder as well.
  The zip of a cloud pick makes that folder.
  `lib/services/auto_move_task.dart` asks `workmanager` for a run each 15 minutes.
  A run stops new sends after 8 minutes, and small files go first.
  The app asks the user once for `MANAGE_EXTERNAL_STORAGE`.
  The gear page has the switch, the folders and a button to run now.
  `flutter test test/services/auto_move_test.dart` checks it.
- `lib/services/settings.dart` — URL/user in `shared_preferences`, password in
  `flutter_secure_storage`.
- `lib/screens/` — browser, image viewer, video player, audio, PDF, text
  editor, settings.
- `lib/models/media_meta.dart` — parses `/.meta/index.json`
  (`scripts/build_media_index.sh`): dimensions, duration, timestamps, and the
  two proxy paths.

### Which file the player actually streams

The browser streams the **original**, never the `.proxies/*.mp4` remux — that
one is built `-map 0:v:0 -map 0:a:0?`, so it has every embedded subtitle track
stripped, and libmpv handles the containers and AC3/DTS the browser proxy was
made for anyway. `proxyPath` exists for the web client.

The one exception is `appProxyPath`, a Matroska remux
(`<name>.app.mkv`) generated only for audio this app's libmpv build cannot
decode — TrueHD and MLP, whose decoders are absent from the shipped
`libmpv.so`, so the original plays as silent video. It keeps the subtitle
tracks, so preferring it costs nothing.
`Media/2026/07/truehd_regression_fixture.mkv` in the cloud is a 10s synthetic
h264+TrueHD+ASS file kept as a regression case for that path.

## Remote

`origin` → `https://github.com/kuhyx/dufs-cloud.git` (the app lives in the
`app/` subtree of the cloud repo, not in its own).

## Driving the app on the phone

Tap and type by label, never by coordinate, with `android_ui` from
`~/src/testsAndMisc` (not copied here):

```bash
cd ~/src/testsAndMisc && .venv/bin/python -m python_pkg.android_ui \
    -s 23181JEGR08034 --display self dump
```

The same driver is the `android-ui` MCP server
(`.venv/bin/python -m python_pkg.android_ui.mcp_server`, in that repo's
`.mcp.json`). Tools and error contract:
`~/src/testsAndMisc/python_pkg/android_ui/README.md`.
