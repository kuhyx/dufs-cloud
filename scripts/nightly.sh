#!/bin/bash
# The full checks, run each night on this PC (no GitHub Actions). Every check
# runs even when an earlier one is red; the exit status names the red ones.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
failed=()

# exit 75 means the build queue is busy: ask again until the command has run.
check() {
	local name="$1" rc
	shift
	echo "== $name"
	while :; do
		rc=0
		"$@" || rc=$?
		((rc == 75)) || break
	done
	((rc == 0)) || failed+=("$name")
}

app_tests() { (cd app && flutter test --reporter=failures-only); }

[[ -x .venv/bin/python ]] || uv venv .venv
uv pip install -q --python .venv/bin/python -e '.[dev]'
export PATH="$PWD/.venv/bin:$PATH"
[[ -d web/node_modules ]] || pnpm --dir web install --frozen-lockfile

check "web vitest" pnpm --dir web run test
check "web build" pnpm --dir web run build
check "bats" bats scripts/tests
check "markdown names" scripts/check_md_naming.sh --all
check "ruff format" ruff format --check firebase_backup
check "python tests" python -m pytest -q
check "app tests" app_tests

if ((${#failed[@]})); then
	printf 'RED: %s\n' "${failed[*]}" >&2
	exit 1
fi
echo "all checks green"
