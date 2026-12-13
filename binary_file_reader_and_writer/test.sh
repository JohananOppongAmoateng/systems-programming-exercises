#!/bin/sh

set -eu

project_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

fail() {
    printf 'FAIL: %s\n' "$1" >&2
    exit 1
}

binary="$test_dir/binary_file_reader"
cc -std=c11 -Wall -Wextra -Wpedantic \
    "$project_dir/binary_file_reader_and_writer/main.c" -o "$binary"

: > "$test_dir/empty"
"$binary" "$test_dir/empty" > "$test_dir/stdout" 2> "$test_dir/stderr"
[ ! -s "$test_dir/stdout" ] || fail 'empty file produced output'
[ ! -s "$test_dir/stderr" ] || fail 'empty file produced diagnostics'

i=0
while [ "$i" -lt 300 ]; do
    printf '\000\001\177\200\377Binary\000payload\n' >> "$test_dir/input"
    i=$((i + 1))
done
"$binary" "$test_dir/input" > "$test_dir/stdout" 2> "$test_dir/stderr"
cmp "$test_dir/input" "$test_dir/stdout" || fail 'binary contents were not copied exactly'
[ ! -s "$test_dir/stderr" ] || fail 'successful read produced diagnostics'

if "$binary" > "$test_dir/stdout" 2> "$test_dir/stderr"; then
    fail 'missing argument was accepted'
fi
grep -q '^Usage:' "$test_dir/stderr" || fail 'missing-argument usage message was absent'

if "$binary" "$test_dir/empty" extra > "$test_dir/stdout" 2> "$test_dir/stderr"; then
    fail 'extra argument was accepted'
fi
grep -q '^Usage:' "$test_dir/stderr" || fail 'extra-argument usage message was absent'

if "$binary" "$test_dir/missing" > "$test_dir/stdout" 2> "$test_dir/stderr"; then
    fail 'missing file was accepted'
fi
grep -q '^open:' "$test_dir/stderr" || fail 'open failure was not reported'

if "$binary" "$test_dir" > "$test_dir/stdout" 2> "$test_dir/stderr"; then
    fail 'directory was accepted as a regular readable file'
fi
grep -q '^read:' "$test_dir/stderr" || fail 'read failure was not reported'

: > "$test_dir/unreadable"
chmod 000 "$test_dir/unreadable"
permission_test_skipped=0
if [ "$(id -u)" -eq 0 ]; then
    chmod 755 "$test_dir"
    if command -v runuser >/dev/null 2>&1 && id nobody >/dev/null 2>&1; then
        if runuser -u nobody -- "$binary" "$test_dir/unreadable" \
            > "$test_dir/stdout" 2> "$test_dir/stderr"; then
            fail 'unreadable file was accepted'
        fi
    else
        printf 'SKIP: permission test requires runuser and nobody when run as root\n'
        permission_test_skipped=1
    fi
else
    if "$binary" "$test_dir/unreadable" > "$test_dir/stdout" 2> "$test_dir/stderr"; then
        fail 'unreadable file was accepted'
    fi
fi
if [ "$permission_test_skipped" -eq 0 ]; then
    grep -q '^open:' "$test_dir/stderr" || fail 'permission failure was not reported'
fi

if [ -e /dev/full ]; then
    if "$binary" "$test_dir/input" > /dev/full 2> "$test_dir/stderr"; then
        fail 'output write failure was accepted'
    fi
    grep -q '^write:' "$test_dir/stderr" || fail 'write failure was not reported'
fi

printf 'All binary reader tests passed\n'