#!/bin/sh

set -eu

project_dir=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT HUP INT TERM

fail() {
    printf 'FAIL: %s\n' "$1" >&2
    exit 1
}

expect_usage_failure() {
    description=$1
    shift
    if "$binary" "$@" > "$test_dir/stdout" 2> "$test_dir/stderr"; then
        fail "$description was accepted"
    fi
    grep -q '^Usage:' "$test_dir/stderr" || fail "$description did not print usage"
    [ ! -s "$test_dir/stdout" ] || fail "$description wrote to stdout"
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

for buffer_size in 1 17 4096; do
    "$binary" "$test_dir/input" --buffer-size "$buffer_size" \
        > "$test_dir/stdout" 2> "$test_dir/stderr"
    cmp "$test_dir/input" "$test_dir/stdout" || \
        fail "buffer size $buffer_size did not preserve binary contents"
    [ ! -s "$test_dir/stderr" ] || \
        fail "buffer size $buffer_size produced diagnostics"
done

dd if="$test_dir/input" of="$test_dir/offset-expected" bs=1 skip=7 2>/dev/null
"$binary" "$test_dir/input" --offset 7 > "$test_dir/stdout" 2> "$test_dir/stderr"
cmp "$test_dir/offset-expected" "$test_dir/stdout" || \
    fail 'offset-only read did not return the source suffix'
[ ! -s "$test_dir/stderr" ] || fail 'offset-only read produced diagnostics'

dd if="$test_dir/input" of="$test_dir/range-expected" bs=1 skip=7 count=19 2>/dev/null
"$binary" "$test_dir/input" --offset 7 --length 19 --buffer-size 3 \
    > "$test_dir/stdout" 2> "$test_dir/stderr"
cmp "$test_dir/range-expected" "$test_dir/stdout" || \
    fail 'offset and length did not return the requested range'
[ ! -s "$test_dir/stderr" ] || fail 'range read produced diagnostics'

"$binary" "$test_dir/input" --offset 7 --length 0 \
    > "$test_dir/stdout" 2> "$test_dir/stderr"
[ ! -s "$test_dir/stdout" ] || fail 'zero-length read produced output'
[ ! -s "$test_dir/stderr" ] || fail 'zero-length read produced diagnostics'

input_size=$(wc -c < "$test_dir/input")
eof_offset=$((input_size - 5))
dd if="$test_dir/input" of="$test_dir/eof-expected" bs=1 skip="$eof_offset" 2>/dev/null
"$binary" "$test_dir/input" --offset "$eof_offset" --length 20 \
    > "$test_dir/stdout" 2> "$test_dir/stderr"
cmp "$test_dir/eof-expected" "$test_dir/stdout" || \
    fail 'range extending past EOF was not truncated'
[ ! -s "$test_dir/stderr" ] || fail 'EOF-truncated range produced diagnostics'

if "$binary" > "$test_dir/stdout" 2> "$test_dir/stderr"; then
    fail 'missing argument was accepted'
fi
grep -q '^Usage:' "$test_dir/stderr" || fail 'missing-argument usage message was absent'

if "$binary" "$test_dir/empty" extra > "$test_dir/stdout" 2> "$test_dir/stderr"; then
    fail 'extra argument was accepted'
fi
grep -q '^Usage:' "$test_dir/stderr" || fail 'extra-argument usage message was absent'

expect_usage_failure 'zero buffer size' "$test_dir/input" --buffer-size 0
expect_usage_failure 'malformed buffer size' "$test_dir/input" --buffer-size 12x
expect_usage_failure 'negative offset' "$test_dir/input" --offset -1
expect_usage_failure 'out-of-range offset' "$test_dir/input" \
    --offset 18446744073709551615
expect_usage_failure 'malformed length' "$test_dir/input" --length 12x
expect_usage_failure 'negative length' "$test_dir/input" --length -1
expect_usage_failure 'missing buffer-size value' "$test_dir/input" --buffer-size
expect_usage_failure 'missing offset value' "$test_dir/input" --offset
expect_usage_failure 'missing length value' "$test_dir/input" --length
expect_usage_failure 'unknown option' "$test_dir/input" --unknown 1
expect_usage_failure 'duplicate buffer-size option' "$test_dir/input" \
    --buffer-size 8 --buffer-size 16
expect_usage_failure 'duplicate offset option' "$test_dir/input" \
    --offset 1 --offset 2
expect_usage_failure 'duplicate length option' "$test_dir/input" \
    --length 1 --length 2
expect_usage_failure 'out-of-range buffer size' "$test_dir/input" \
    --buffer-size 18446744073709551616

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