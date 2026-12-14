#!/usr/bin/env bats
# scripts/gate_steps.sh lists the `test` gate as no-limit steps under 60 s:
# web, py, the bats slices, then app slices of at most 10 test files. Every
# test file must land in exactly one slice, or a step would skip it.

setup() {
	SCRIPTS="${BATS_TEST_DIRNAME}/.."
	REPO="$(cd "${SCRIPTS}/.." && pwd)"
}

app_files() { (cd "${REPO}/app" && find test -name '*_test.dart' | wc -l); }

@test "lists web, py, three bats slices, then the app slices" {
	local n k
	n=$((($(app_files) + 9) / 10))
	expected="scripts/test_changed.sh --step web
scripts/test_changed.sh --step py
scripts/test_changed.sh --step bats 1/3
scripts/test_changed.sh --step bats 2/3
scripts/test_changed.sh --step bats 3/3"
	for ((k = 1; k <= n; k++)); do
		expected+=$'\n'"scripts/test_changed.sh --step app ${k}/${n}"
	done
	run "${SCRIPTS}/gate_steps.sh"
	[ "$status" -eq 0 ]
	[ "$output" = "${expected}" ]
}

@test "the app slices hold every test once, at most 10 each" {
	n=$((($(app_files) + 9) / 10))
	run python3 -c "
import importlib.util as u, sys
s = u.spec_from_file_location('g', '${SCRIPTS}/app_test_gate.py'); m = u.module_from_spec(s); s.loader.exec_module(m)
tests = m.all_tests()
parts = [m.slice_tests(tests, k, ${n}) for k in range(1, ${n} + 1)]
assert sorted(t for p in parts for t in p) == tests, 'not every test once'
assert all(0 < len(p) <= 10 for p in parts), [len(p) for p in parts]
print(len(tests))"
	[ "$status" -eq 0 ]
	[ "$output" -eq "$(app_files)" ]
}

@test "a slice is K of N with 1 <= K <= N" {
	run python3 -c "
import importlib.util as u
s = u.spec_from_file_location('g', '${SCRIPTS}/app_test_gate.py'); m = u.module_from_spec(s); s.loader.exec_module(m)
print([m.parse_slice(x) for x in ('1/8', '8/8', '9/8', '0/8', '1', 'a/b')])"
	[ "$output" = "[(1, 8), (8, 8), None, None, None, None]" ]
}

@test "--step refuses a suite or slice it does not know" {
	for args in "" "nope" "bats" "app" "app 9/8" "web 1/2" "bats 0/3"; do
		run "${SCRIPTS}/test_changed.sh" --step ${args}
		[ "$status" -eq 2 ]
		[[ "$output" == *"usage:"* ]]
	done
}
