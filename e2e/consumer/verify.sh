#!/usr/bin/env bash
set -euo pipefail

kind="$1"
wrapper="./$2"
cd "${TEST_SRCDIR:?}/${TEST_WORKSPACE:?}"

host="$(uname -s)-$(uname -m)"
printf 'Executor: %s\n' "$host"
if [[ -n "${KIDO_TEST_HOST:-}" && "$host" != "$KIDO_TEST_HOST" ]]; then
  printf 'Expected executor %s, got %s\n' "$KIDO_TEST_HOST" "$host" >&2
  exit 1
fi

case "$kind" in
  source)
    "$wrapper" payload_input.txt - 'space value' '' '$literal' 'nested aliases/wrapper input.txt' > "$TEST_TMPDIR/wrapper"
    diff -u - "$TEST_TMPDIR/wrapper" <<'EXPECTED'
Darwin arm64
values=<space value><><$literal>
payload runfile
wrapper runfile
wrapper runfile
EXPECTED
    diff -u - 'source_result/output file.txt' <<'EXPECTED'
Darwin arm64
values=<space value><><$literal>
env=<declared action environment>
action input
EXPECTED
    printf 'action input\n' | diff -u - 'source_result/output tree/nested/result.txt'
    status=0
    "$wrapper" --fail > "$TEST_TMPDIR/stdout" 2> "$TEST_TMPDIR/stderr" || status=$?
    if [[ "$status" != 37 ]]; then
      cat "$TEST_TMPDIR/stderr" >&2
      printf 'Expected guest exit code 37, got %s\n' "$status" >&2
      exit 1
    fi
    grep -Fx 'Darwin fixture failed as requested' "$TEST_TMPDIR/stderr"
    ;;
  prebuilt)
    "$wrapper" entry.js --bundle --format=esm --minify > "$TEST_TMPDIR/wrapper"
    printf 'var t=42;export{t as result};\n' | diff -u - "$TEST_TMPDIR/wrapper"
    diff -u "$TEST_TMPDIR/wrapper" 'prebuilt_result/output file.js'
    ;;
  *)
    printf 'Unknown fixture type %s\n' "$kind" >&2
    exit 1
    ;;
esac
