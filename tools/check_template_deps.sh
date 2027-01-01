#!/bin/sh
# P49-06 (D-194): a generated project rebuilds its package when a file the script includes
# changes, though main.bespoke does not. Run by `zig build test-template` after the starter
# project's own builds:  tools/check_template_deps.sh <project dir> <zig>
set -eu
project=$1
zig=$2
cd "$project"
wasm=zig-out/web/template_check.wasm

printf '\ninclude "scripts/extra.bespoke"\n' >> scripts/main.bespoke
printf 'scene Extra:\n  marks: Spot\n' > scripts/extra.bespoke
"$zig" build web
before=$(sha256sum "$wasm" | cut -d' ' -f1)

# Only the included file changes; the build must notice through the dependency file.
printf 'scene Extra:\n  marks: Spot, Other\n' > scripts/extra.bespoke
"$zig" build web
after=$(sha256sum "$wasm" | cut -d' ' -f1)

if [ "$before" = "$after" ]; then
  echo "FAIL changing scripts/extra.bespoke did not rebuild $wasm" >&2
  exit 1
fi
echo "ok  an edit to an included script rebuilds the package ($wasm changed)"

# The test step reads scripts at run time, so it must rerun when one breaks (jam F2, D-351):
# a junk line in the included script has to fail `zig build test`, not hit a cached pass.
"$zig" build test
# Nor may an unchanged project repeat a cached pass: a test may read a file Zig never saw (D-395).
if "$zig" build test --summary all 2>&1 | grep -q "run test cached"; then
  echo "FAIL zig build test repeated a cached pass instead of running" >&2
  exit 1
fi
printf 'this line is not a statement\n' >> scripts/extra.bespoke
if "$zig" build test >/dev/null 2>&1; then
  echo "FAIL a broken script still passed zig build test (cached run)" >&2
  exit 1
fi
echo "ok  an edit to an included script reruns zig build test, which fails on a script error"
