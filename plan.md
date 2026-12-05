## Plan: Fix dufs-cloud perf.heavybuild

**Error**: A build held a build slot for over 60 s (`flutter build apk --release --target-platform android-x64,android-arm64`); make it finish under 60 s.

**Status**: 🟡 IN PROGRESS — the single-ABI build is in place and the test gates are green. The 60 s margin is not robust yet (C1/C2), two claims in the earlier report were false (C7, C8), and C9 (ship approval) is open. Nothing is merged or pushed.

### Root cause
The two-ABI release build (`flutter build apk --release --target-platform android-x64,android-arm64`) compiles both ABIs in one invocation and holds the machine build slot for the whole run.

### Done
1. `scripts/build_apk.sh emulator|pixel`: one ABI per call, exits 3 over budget, queue time excluded (9 BATS tests, all pass).
2. `scripts/deploy.sh` phone deploy is staged (`prep kernel aot dart kotlin assemble install`), matching `phone_deploy_stages.sh`. Already on `origin/main`.
3. Gradle: parallel, caching, SerialGC/tiered-stop JVM args; release lint gated to `CI=true`. Already on `origin/main`.
4. PDF gate: `pumpUntilSettled` now waits on the real end state against a 60 s wall-clock deadline and fails by name on timeout (it used to give up silently).

### Acceptance criteria
- [ ] C1: emulator single-ABI build under 60 s — 29 s, 48 s this session (and 13 s, 27 s earlier). Passes, but one run took 48 s.
- [ ] C2: pixel single-ABI build under 60 s — 14 s, 31 s this session (and 13 s, 57 s earlier). The 57 s run is within the gate but leaves little margin.
- [x] C3: BATS tests pass (`bats scripts/tests/build_apk.bats` 1..9; `scripts/test_changed.sh --all` RC=0)
- [x] C4: staged deploy, no one-shot multi-ABI build (`deploy.bats` asserts it)
- [x] C5: release lint gated to `CI=true` (`build.gradle.kts`)
- [x] C6: Gradle parallel, caching, JVM args (`gradle.properties`)
- [ ] C7: one-ABI enforcement at tool level — NOT done. The `~/.local/bin` shim the earlier report named does not exist; the `flutter` on PATH is the external `buildlock.sh` shim, which does not check ABIs.
- [ ] C8: build lock — NOT done as described. The script has no `flock`; the lock is the external `buildlock.sh` shim. Queue time is excluded by the script (BATS 6–7).
- [ ] C9: kuhy approves ship on main — open; not asked of kuhy in this run, nothing merged or pushed.

### Why C1/C2 spread
`compileFlutterBuildRelease` reruns (about 14 s of kernel compile) when its `targetPlatformValues` input changes, so alternating emulator and Pixel builds in one `app/build` tree pays it each time. Other tasks' CPU load adds to the spread. Fixing that needs per-ABI build directories or an SDK change, neither done.

### Next steps (if the work continues)
1. Pick one: per-ABI build dirs, or accept the spread and report it.
2. Either implement C7/C8 in this repo or drop those claims from the report.
3. Hold C9 for kuhy.
