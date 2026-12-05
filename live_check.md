## Live Check Report — perf.heavybuild

### Summary
Error: a build held the build slot for over 60 s (`flutter build apk --release --target-platform android-x64,android-arm64`). The repo now builds one ABI per call (`scripts/build_apk.sh emulator|pixel`) and deploys in stages. Timings this session are below. The 60 s gate holds on most runs, not all (see C1/C2), so the item is **not done**.

### Root cause
The two-ABI release build compiles both ABIs in one `flutter build` call and holds the machine build slot for the whole run (68 s measured in the original report).

### What is on the branch
- `scripts/build_apk.sh`: one ABI per call; usage error for any other target; exits 3 if the build exceeds `BUILD_BUDGET_SEC` (default 60) after queue time is excluded.
- `scripts/tests/build_apk.bats`: 9 tests, stubbed flutter.
- `app/test/support/pdf_harness.dart`: `pumpUntilSettled` waits on the real end state (spinner gone) against a 60 s wall-clock deadline and fails by name on timeout. Before, it gave up silently after 3000 iterations.
- Already on `origin/main` (not changed by this branch): `scripts/deploy.sh` staged phone deploy, `app/android/gradle.properties`, `app/android/app/build.gradle.kts`.

### Acceptance criteria (status as of this run)
| ID | Criterion | Status | Evidence |
|---|---|---|---|
| C1 | Emulator (android-x64) single-ABI build under 60 s | ⚠️ partial | This session: 29 s, 48 s (both queued 0 s). Earlier session: 27 s, 13 s. |
| C2 | Pixel (android-arm64) single-ABI build under 60 s | ⚠️ partial | This session: 31 s, 14 s. Earlier session: 57 s, 13 s. |
| C3 | BATS tests pass | ✅ | `bats scripts/tests/build_apk.bats` 1..9 all ok; `scripts/test_changed.sh --all` RC=0 (bats included) |
| C4 | Staged phone deploy, no one-shot multi-ABI build | ✅ | `scripts/deploy.sh` loops `prep kernel aot dart kotlin assemble install`; these match `STAGES` in `~/.claude/scripts/lib/phone_deploy_stages.sh`. `deploy.bats` asserts it. |
| C5 | Release lint gated to CI | ✅ | `app/android/app/build.gradle.kts`: `lint { checkReleaseBuilds = System.getenv("CI") == "true" }` |
| C6 | Gradle parallel, caching, JVM args | ✅ | `app/android/gradle.properties`: `org.gradle.parallel=true`, `org.gradle.caching=true`, `-XX:+UseSerialGC -XX:TieredStopAtLevel=1` |
| C7 | One-ABI enforcement at the tool level | ❌ not done | No `~/.local/bin/flutter` exists. `flutter` on PATH is the todoImplementer `buildlock.sh` shim (outside this repo), which does not check ABIs. Enforcement exists only in `build_apk.sh`. |
| C8 | Build lock + queue time excluded | ⚠️ partial | The script has no `flock`. The machine-wide lock is the `buildlock.sh` shim (outside this repo). The script excludes the time between its "waiting for build lock" line and the next output (BATS 6–7). |
| C9 | kuhy approves shipping to main | ⏳ open | Not asked of kuhy in this run; not merged or pushed. |

### PDF gate
- The flake was the silent give-up in `pumpUntilSettled` (see above). The fix is in the harness.
- Full app suite: `+400 All tests passed`, RC=0, three runs (two normal, one with 8 synthetic busy loops on the box).
- The four PDF files: passed, also under synthetic load.
- The flake did not reproduce in this session, so this is evidence, not proof.

### Timing runs this session (`scripts/build_apk.sh`, all queued 0 s)
- pixel: 31 s, then 14 s
- emulator: 48 s, then 29 s

Cause of the spread, from `app/build/build_apk.log`: `compileFlutterBuildRelease` (kernel compile, about 14 s) reruns whenever its `targetPlatformValues` input changes. Alternating emulator and Pixel builds in one `app/build` tree therefore pays the kernel step each time. Background CPU load from other tasks adds to it. The Flutter SDK plugin owns that input, so it is not fixed in this repo.

### Open work
- C1/C2 margin: a single build in one tree can exceed 60 s (48 s seen). Options: per-ABI build directories, or a Flutter SDK change. Neither is done.
- C7 and C8: either implement enforcement in-repo, or drop those claims.
- C9: needs kuhy's approval to ship.
- Uncommitted and not part of this change: `app/pubspec.lock` (SDK-driven resolution drift); untracked `app/app/` and `com.kuhy.slot1` (a stray PNG). Left as found.
