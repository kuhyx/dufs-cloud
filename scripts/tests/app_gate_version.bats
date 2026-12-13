#!/usr/bin/env bats
# app_test_gate.py must learn the Flutter version without `flutter --version
# --machine`: the build shim queues that behind the build lock (a slot held 73 s).

setup() {
	TMP="$(mktemp -d)"
	mkdir -p "${TMP}/sdk/bin/cache" "${TMP}/bin"
	printf '{"frameworkVersion":"9.9.9","engineRevision":"abc"}' >"${TMP}/sdk/bin/cache/flutter.version.json"
	printf '#!/bin/bash\necho "$*" >>"%s/calls"\necho "Flutter 1.2.3"\n' "${TMP}" >"${TMP}/sdk/bin/flutter"
	chmod +x "${TMP}/sdk/bin/flutter"
	ln -s "${TMP}/sdk/bin/flutter" "${TMP}/bin/flutter"
	# The real interpreter, not a pyenv shim: a shim is a bash script, and
	# PATH below holds only ${TMP}/bin, so env could not find bash (exit 127).
	ln -s "$(python3 -c 'import sys; print(sys.executable)')" "${TMP}/bin/python3"
	GATE="${BATS_TEST_DIRNAME}/../app_test_gate.py"
}

teardown() { rm -rf "${TMP}"; }

version() { PATH="${TMP}/bin:${TMP}/bin" FLUTTER_ROOT="" python3 -c "
import importlib.util as u
s = u.spec_from_file_location('g', '${GATE}'); m = u.module_from_spec(s); s.loader.exec_module(m)
print(m.flutter_version())"; }

@test "version comes from the SDK file, flutter is not run" {
	run version
	[ "$status" -eq 0 ]
	[ "$output" = "9.9.9/abc" ]
	[ ! -e "${TMP}/calls" ]
}

@test "no SDK file: plain --version, never --machine" {
	rm "${TMP}/sdk/bin/cache/flutter.version.json"
	run version
	[ "$status" -eq 0 ]
	[ "$output" = "Flutter 1.2.3" ]
	[ "$(cat "${TMP}/calls")" = "--version" ]
}
