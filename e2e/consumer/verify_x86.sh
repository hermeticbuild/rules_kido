#!/usr/bin/env bash
set -euo pipefail

host="$(uname -s)-$(uname -m)"
printf 'Executor: %s\n' "$host"
if [[ -n "${KIDO_TEST_HOST:-}" && "$host" != "$KIDO_TEST_HOST" ]]; then
  printf 'Expected executor %s, got %s\n' "$KIDO_TEST_HOST" "$host" >&2
  exit 1
fi

vm="${TEST_SRCDIR:?}/legacy-x86"
guest="${TEST_TMPDIR:?}/guest.log"
coproc QEMU {
  exec timeout 20s "$vm/qemu" -L "$vm/share" -machine pc -accel tcg -m 64 -nodefaults \
    -display none -serial none -monitor none -nic none -no-reboot -S -qmp stdio \
    -debugcon "file:$guest" -device isa-debug-exit,iobase=0xf4,iosize=1 \
    -drive "file=$vm/boot.img,format=raw,if=virtio,readonly=on" -boot c
}
qemu_pid="$QEMU_PID"
exec {qmp_in}>&"${QEMU[1]}" {qmp_out}<&"${QEMU[0]}"
trap 'kill "$qemu_pid" 2>/dev/null || true' EXIT

qmp_command() {
  local command="$1" line
  printf '{"execute":"%s"}\n' "$command" >&"$qmp_in"
  while IFS= read -r -t 10 -u "$qmp_out" line; do
    if [[ "$line" == *'"return"'* || "$line" == *'"error"'* ]]; then
      printf '%s\n' "$line"
      return
    fi
  done
  printf 'Missing QMP response to %s\n' "$command" >&2
  return 1
}

IFS= read -r -t 10 -u "$qmp_out" greeting
grep -Eq '"QMP"[[:space:]]*:' <<< "$greeting"
qmp_command qmp_capabilities | grep -Eq '"return"[[:space:]]*:'
qmp_command query-target | grep -E '"arch"[[:space:]]*:[[:space:]]*"x86_64"'
printf '{"execute":"cont"}\n' >&"$qmp_in"

status=0
wait "$qemu_pid" || status=$?
trap - EXIT

# isa-debug-exit maps 0x21 to (0x21 << 1) | 1.
if [[ "$status" != 67 ]]; then
  cat "$guest" >&2 || true
  printf 'Expected x86 guest debug exit 67, got status %s\n' "$status" >&2
  exit 1
fi
grep -Fx 'X86_BOOT_OK' "$guest"
