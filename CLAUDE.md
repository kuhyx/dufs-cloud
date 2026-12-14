## Commands

Four suites: `web/` (Astro, vitest), `app/` (Flutter), `firebase_backup/` (Python), `scripts/` (bats).

- deploy: `git -C ~/src/dufs-cloud pull --ff-only && ~/src/dufs-cloud/scripts/deploy.sh` (web build into the dufs cloud root + release APK onto the Pixel via phone_deploy; `scripts/deploy.sh web|phone` for one target; exits non-zero unless each health check passes; the post-commit hook runs `deploy.sh prebuild` in the background, so the deploy after a commit only installs the APK, log in `~/.local/state/dufs-cloud/prebuild.log`, `DUFS_NO_PREBUILD=1` turns it off)
- run: `pnpm --dir web dev`
- build-apk: `scripts/build_apk.sh emulator|pixel` (one-ABI release APK, under 60 s)
- test: `scripts/test_changed.sh --all`
- gate-steps: `scripts/gate_steps.sh` | the `test` gate as steps under 60 s: `scripts/test_changed.sh --step web|py|bats K/N|app K/N`
- test-changed: `scripts/test_changed.sh`
- lint: n/a: dropped (kuhy, 2026-11-27)
- coverage: n/a: dropped (kuhy, 2026-11-27)
- coverage-gaps: n/a: dropped (kuhy, 2026-11-27)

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
