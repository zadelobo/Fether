#!/usr/bin/env bash
# actionlint on every workflow (it runs shellcheck on each run: block) and shellcheck on the repo's scripts.
# Uses the actionlint and shellcheck on PATH, or downloads these pinned versions on a Linux x86-64 runner.
set -euo pipefail
cd "$(dirname "$0")/../.."
ACTIONLINT=1.7.12 ACTIONLINT_SHA=8aca8db96f1b94770f1b0d72b6dddcb1ebb8123cb3712530b08cc387b349a3d8
SHELLCHECK=0.12.0 SHELLCHECK_SHA=28827970d4166f58329182a0593f506ea54b40e34f18414ff43392baff9dc754

if ! command -v actionlint >/dev/null || [ "${CI:-}" = true ]; then
  bin=$(mktemp -d)
  curl -fsSL --retry 3 -o "$bin/a.tgz" "https://github.com/rhysd/actionlint/releases/download/v$ACTIONLINT/actionlint_${ACTIONLINT}_linux_amd64.tar.gz"
  curl -fsSL --retry 3 -o "$bin/s.txz" "https://github.com/koalaman/shellcheck/releases/download/v$SHELLCHECK/shellcheck-v$SHELLCHECK.linux.x86_64.tar.xz"
  printf '%s  %s\n' "$ACTIONLINT_SHA" "$bin/a.tgz" "$SHELLCHECK_SHA" "$bin/s.txz" | sha256sum -c -
  tar xzf "$bin/a.tgz" -C "$bin" actionlint
  tar xJf "$bin/s.txz" -C "$bin" --strip-components=1 "shellcheck-v$SHELLCHECK/shellcheck"
  export PATH="$bin:$PATH"
fi

actionlint -color
shellcheck tools/ci/*.sh tools/release/*.sh
echo "lint: ok"
