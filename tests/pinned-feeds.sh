#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sed -e '/^main "\$@"$/d' -e "s|^SCRIPT_DIR=.*|SCRIPT_DIR=\"$root\"|" "$root/build.sh" > "$work/functions.sh"
cd "$work"
source ./functions.sh
git init -q remote
git -C remote -c user.name=test -c user.email=test@example.invalid commit -qm first --allow-empty
pin=$(git -C remote rev-parse HEAD)
git -C remote -c user.name=test -c user.email=test@example.invalid commit -qm second --allow-empty
git clone -q --depth 1 "file://$work/remote" feeds/stale
git init -q feeds/partial
for name in fresh stale partial; do
    printf 'src-git %s file://%s/remote^%s\n' "$name" "$work" "$pin"
done > feeds.conf
checkout_pinned_feeds
for name in fresh stale partial; do
    test "$(git -C "feeds/$name" rev-parse HEAD)" = "$pin"
done
printf 'src-git invalid file://%s/remote^main\n' "$work" > feeds.conf
if checkout_pinned_feeds 2>"$work/rejection"; then
    echo 'Accepted a moving feed branch' >&2
    exit 1
fi
grep -q 'Invalid pinned feed' "$work/rejection"
echo 'PASS: fresh, interrupted, stale and unpinned feeds'
