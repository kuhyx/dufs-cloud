#!/usr/bin/env bats
# run_app_prepare (scripts/test_changed.sh) must not take a build slot for
# `flutter pub get` when the resolution on disk is current, and must try
# --offline before the network (a cold pub get held a slot for 68 s).

setup() {
	TMP="$(mktemp -d)"
	mkdir -p "${TMP}/bin" "${TMP}/app/.dart_tool"
	printf '#!/bin/bash\necho "$*" >>"%s/calls"\n' "${TMP}" >"${TMP}/bin/flutter"
	chmod +x "${TMP}/bin/flutter"
	touch "${TMP}/app/pubspec.yaml" "${TMP}/app/pubspec.lock"
	SRC="$(sed -n '/^run_app_prepare()/,/^}/p' "${BATS_TEST_DIRNAME}/../test_changed.sh")"
}

teardown() { rm -rf "${TMP}"; }

prepare() { (cd "${TMP}" && PATH="${TMP}/bin:${PATH}" bash -c "${SRC}; run_app_prepare"); }

@test "current resolution: pub get is skipped" {
	touch -d '2 minutes ago' "${TMP}/app/pubspec.yaml" "${TMP}/app/pubspec.lock"
	touch "${TMP}/app/.dart_tool/package_config.json"
	prepare
	[ ! -e "${TMP}/calls" ]
}

@test "stale resolution: pub get runs offline first" {
	touch -d '2 minutes ago' "${TMP}/app/.dart_tool/package_config.json" "${TMP}/app/pubspec.lock"
	touch "${TMP}/app/pubspec.yaml"
	prepare
	[ "$(cat "${TMP}/calls")" = "pub get --offline" ]
}

@test "no resolution yet: pub get runs" {
	prepare
	grep -q "pub get" "${TMP}/calls"
}
