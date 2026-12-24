# `dufs-cloud` gives you your own cloud for files

This repo gives you a cloud like "Google Drive" on your own PC.
The repo puts [**dufs**](https://github.com/sigoden/dufs) at its core.
`dufs` serves files through `WebDAV` and HTTP.
One built file holds all of `dufs`.
The repo holds an `Astro` web view of your files.
It also holds a `Flutter` phone app.
Its scripts set the whole thing up at your own web name.

One folder on your PC holds the one true copy of all files.
`dufs` serves that folder.
Both apps reach the same `WebDAV` URL.

## The repo has five parts

| `web/` | `Astro` and `TypeScript` build a fixed site for the browser, and `dufs` serves it. |
| --- | --- |
| `app/` | The `Flutter` app for Android (`com.kuhy.dufs_client`) calls `WebDAV` with `Basic auth`. |
| `scripts/` | Bash scripts set up `dufs`, deploy the web view, sync files, and more. |
| `firebase_backup/` | Python code saves the Firebase `RTDB` (`kuhy-syncs`) each day and brings it back. |
| `share_links/` | A small Python service serves share links: anyone with the link sees the shared files. |

The Bash scripts install tools and run jobs that stay up in the back.
The Python code puts each backup in the cloud.

## The `web/` folder holds the web view, a `SPA`

- You can see each folder and the files in it.
- The web view shows a grid of small views of each image.
- A click shows the image big, and you can zoom.
- The page plays each video in place.
- You can upload a lot of files at once.
- Each upload runs on `XHR`, so a bar can track each file.
- That bar has a `Cancel` button.
- The browser does a download of one file in its own way.
- For a pick of a lot of files, the browser builds one zip.
- The zip shows how far each file got.
- You can wipe files too.
- A small tool lets you edit `.txt` and `.md` files.
- The web view lists each folder with a `WebDAV` `PROPFIND` call.
- It streams each file with a `GET` call.
- So `dufs` can serve it in `render-spa` mode.
- The server guards the site with its own password check.

`pnpm run lint` runs `tsc` and `eslint` with strict, type-checked style rules.
`pnpm run coverage` runs `vitest`, and it needs 100% coverage.

```bash
cd web
pnpm install
pnpm run lint       # This step checks the code
pnpm run coverage   # The tests need 100% coverage
pnpm run build
```

## The `app/` folder holds the phone app

- You can look through files and see each image with a two-thumb zoom.
- You can play each video as a stream and seek in it.
- You can upload a lot of files of any type at once.
- The app saves each download in the `Download/` folder of the phone.
- The app moves each image and video on the phone to the cloud.
- It does this each 15 minutes, with the app shut too.
- It checks four phone folders: `Download/`, `Pictures/`, `DCIM/`, `Movies/`.
- The app puts each file in `/Phone/` in the cloud.
- It keeps its folder path there.
- The app wipes the phone copy once the cloud has all of it.
- It leaves the files it got from the cloud on the phone.
- That counts files in a `dufs-selection` folder, from its zip.
- It needs the `All files access` right one time.
- A switch on the gear page turns this off.
- A bar shows how far each download got, with a `Cancel` button.
- The toast for it has an `Open` button.
- You can wipe files too.
- The app does all this through `WebDAV` with HTTP `Basic auth`.
- The Android key store keeps the password (`flutter_secure_storage`).

`media_kit` plays video and sound through `libmpv` and `libass`.
So the file keeps the style of each `ASS` text track in it.
You can switch the text track while the clip plays.
So **`flutter test` needs `libmpv` on the host PC**.
The tests for the play view build a real `libmpv` through `dart:ffi`.

On Debian or Ubuntu, you run `apt install libmpv2` in its place.
`flutter analyze` checks the code with `very_good_analysis` and strict rules.
`build_apk.sh pixel` builds one `ABI` in less than 60 seconds.
You can pass `emulator` in place of `pixel`.

```bash
sudo pacman -S mpv          # This line suits Arch
cd app
flutter pub get
flutter analyze --fatal-infos --fatal-warnings   # This check holds the code to strict rules
flutter test --coverage                          # The tests need 100% line coverage
../scripts/build_apk.sh pixel                  # It builds the app for one phone
```

## The `firebase_backup/` code saves Firebase each day and brings it back

Each app keeps its data in sync in one Firebase `Realtime Database` (`kuhy-syncs`).
So one copy of the root holds all of their data.
Once a day, a `systemd` **`--user`** timer writes `~/data/cloud/firebase_backups/kuhy-syncs-<UTC time>.json.gz`.
That file has mode 0600, and its folder has mode 0700.
`dufs` shows it only to the `kuhy` sign in.
The tool keeps each saved copy for good.

`setup_firebase_backup.sh` installs `firebase-backup.timer` and turns it on.

```bash
scripts/setup_firebase_backup.sh          # It installs the backup timer and turns it on
scripts/seed_firebase_backup_session.sh   # You give Google a yes once, and the job gets its own session
systemctl --user start firebase-backup    # This runs one backup now
python3 -m firebase_backup.restore latest # A dry run shows what each namespace would change in the live data
python3 -m firebase_backup.restore <file> --namespace todo-sync --yes
```

- The tool fails a run if the new copy is empty.
- It also checks each namespace of the last copy.
- If the new copy lacks one, it fails the run too.
- The tool still writes the new copy when it fails a run.
- The tool starts `firebase-backup-failure.service` for each failed run.
- An `import` error or a time out starts that job too.
- That job adds a line to `~/.local/state/firebase-backup/failures.log`.
- It sends a note with the `critical` flag.
- It writes `prompts/TODO-firebase-backup-failure.md` too.
- That file holds a prompt that you can paste to Claude.
- The prompt names the kind of fail and the fix.
- It quotes the `journal` lines, but it hides the keys in them.
- Each run writes its log to `backup.log` in the same folder.

The `restore` code does a dry run unless you pass `--yes`.
With `--yes`, it first saves a `-pre-restore` copy of the live data.
Then it sends a `PUT` for each changed namespace, one by one.
It never writes the root.
So it keeps each namespace that came to be after the copy.
It reads each one back to check it.

```bash
pip install -e '.[dev]'
ruff check firebase_backup && python3 -m pytest   # The tests need 100% branch coverage
bats scripts/tests                                # These tests check the script for a fail
```

## The `scripts/` folder sets up the host and runs the jobs

- `setup_dufs_cloud.sh` installs `dufs` and sets its `serve-path`, its sign in, and its `service`.
- `setup_cloud_gallery.sh` builds `web/` and deploys it as the face of `dufs` (`render-spa`).
- `sync_media_to_cloud.sh` and `setup_media_cloud_sync.sh` **MOVE** files out of `~/Downloads`.
- They move each image and each video to `Media/YYYY/MM`.
- They keep just one copy of each file.
- A timer and a path watch start them.
- `import_media_archives.sh` folds the old `media_archive_*.zip` files into the cloud.
- `generate_thumbnails.sh` makes small views of each image with `ImageMagick`.
- It makes a still frame of each video with `ffmpeg`.
- `add_dufs_login.sh` adds a sign in for an app, for one folder (see below).
- `setup_google_drive.sh` shows your Google Drive as a folder of the cloud (see below).
- `setup_firebase_backup.sh`, `seed_firebase_backup_session.sh`, and `firebase_backup_on_failure.sh` run the Firebase backup (see above).

We wrote the scripts for an Arch Linux host.
They install the tools they need on their own.

### Each app gets its own sign in

Each app that writes to the cloud gets its own sign in.
That sign in can reach just one folder.
So a leaked phone password cannot reach the rest, like `Keepass`.

You pass `rw` for read and write, or `ro` for read only.

```bash
scripts/add_dufs_login.sh todo /todo-images rw      # The last word sets the rights
scripts/add_dufs_login.sh todo /todo-images --rotate  # This makes a new password
```

- The script adds a hash of the password to `~/.config/dufs/dufs.yaml`.
- It keeps the form that `setup_dufs_cloud.sh` keeps.
- It starts `dufs` again.
- Then it **proves** the reach of the sign in.
- The folder must give back 207, and a path just past it must give back 403.
- If not, it puts back the old config and ends with an error.
- It writes `~/.config/dufs/logins/<user>.env` with mode 0600.
- It puts the new password on the `clipboard`.
- The password has 32 signs from `a-z`, `A-Z`, and `0-9`.
- When you run it again, it does nothing.
- `bats scripts/tests` runs the tests.

### A share link lets anyone see some files

You pick files or folders, in the web view or in the app.
The 🔗 button makes a link to them.
The link works for 1 hour, 1 day, 7 days, 30 days, or for good.
Anyone with the link can see the files, play them, and save them.
They do not need to sign in.

- The link holds 256 random bits, so no one can guess it.
- The server keeps just a hash of each link.
- The 🔗 button at the top lists your links.
- The 🗑 button next to a link ends it at once.
- A sign in can share just the folders it can reach.
- The `share_links/` service runs next to `dufs` on `127.0.0.1:5001`.
- `Caddy` sends each path under `/_s/` to it.
- Run `scripts/setup_share_links.sh` once to turn it on.
- It needs no `sudo`.
- It puts in the `dufs-share` user `service` and sets up `Caddy`.
- If `Caddy` fails to load the new setup, it puts back the old one.
- `scripts/deploy.sh web` then builds the link page and copies it in.

### The cloud can show your Google Drive

The web view and the app show your Google Drive as the folder `Google Drive`.
The folder `Google Drive (shared)` has the files others share with you.
You can see all these files, play them, and save them.

```bash
scripts/setup_google_drive.sh            # Google asks you once
scripts/setup_google_drive.sh --remove   # This takes both folders out
```

- The cloud can just read your Drive, so it cannot change a file there.
- Your PC keeps the Google sign in.
- `rclone` keeps the folders up, as the user `services` `dufs-google-drive` and `dufs-google-drive-shared`.
- `Google Drive` shows a new file in about a minute.
- The shared folder can take a day to show a new file.
- If two folders have the same name, the cloud shows just one.
- The 🔗 sign marks a Google Doc, and a click shows it at Google.
- The folders have no small view of an image.
- Just a sign in for the whole cloud can see these folders.
- A shared web page cannot use your sign in, as `Caddy` blocks it.
- `scripts/setup_share_links.sh` sets that up, so run it too.

### The app store's public shelf needs no sign in

The app store (`kuhyx/app-store`) keeps the apps of public repos in `apps/public`.
The whole web can read that one folder with no sign in.

- A second `dufs` on `127.0.0.1:5002` serves `apps/public` and nothing else.
- It can just read: it takes no upload and drops no file.
- `Caddy` sends each path in `/apps/public/` to it.
- `scripts/setup_share_links.sh` puts in its user `service` (`dufs-apps-public`) too.
- The main `dufs` keeps each sign in as it was.
- A guest rule in `dufs.yaml` would show the cloud's front page to all.
- So this repo does not use one.

## CI checks each push

- `.github/workflows/ci.yml` runs on each push and each pull request.
- The web job checks the code, runs the tests, and builds the `SPA`.
- The web tests must reach 100% coverage.
- The app job runs the check with `--fatal-infos`, then runs the tests.
- The app job needs 100% `Flutter` line coverage.

## The repo keeps its full git log

We split this repo out of two repos, with the full git log.
The big `testsAndMisc` repo gave it `web/` and `scripts/`.
The `dufs_client` repo stood on its own, and it gave this repo `app/`.
