#!/usr/bin/env bash
# changed-apps.sh: only build-relevant changes trigger a rebuild. Runs the real
# script from a throwaway git repo (scripts/ + config/ copied in, so ROOT
# resolves there).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$ROOT/tests/lib/assert.sh"
command -v git >/dev/null || { echo "test_changed_apps: SKIP (no git)"; exit 0; }
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT

cp -r "$ROOT/scripts" "$ROOT/config" "$tmp/"
app="$tmp/registry/io.flatpark.TestOne"; mkdir -p "$app"
cat > "$app/flatpark.yml" <<'EOF'
id: io.flatpark.TestOne
name: Test One
summary: First test app
build:
  manifest: io.flatpark.TestOne.yml
  branch: stable
  mode: extra-data
catalog:
  category: Finance
  tags:
    - Trading
EOF
cat > "$app/io.flatpark.TestOne.yml" <<'EOF'
id: io.flatpark.TestOne
modules:
  - name: main
    sources:
      - type: extra-data
        url: https://example.org/app-1.0.deb
        sha256: aaaa
EOF

g() { git -C "$tmp" "$@"; }
g init -q
g -c user.name=t -c user.email=t@t add -A
g -c user.name=t -c user.email=t@t commit -qm base
base="$(g rev-parse HEAD)"
changed() { "$tmp/scripts/changed-apps.sh" "$base" HEAD; }
snap() { g -c user.name=t -c user.email=t@t commit -qam "$1"; }

# 1. catalog-only descriptor edit -> no rebuild, but --any-change still sees it
sed -i 's/category: Finance/category: Office/' "$app/flatpark.yml"
printf '  upstream_approved: true\n' >> "$app/flatpark.yml"
snap catalog-edit
assert_eq "$(changed)" ""
assert_eq "$("$tmp/scripts/changed-apps.sh" --any-change "$base" HEAD)" "io.flatpark.TestOne"

# 2. build block edit in the descriptor -> rebuild
sed -i 's/branch: stable/branch: beta/' "$app/flatpark.yml"
snap branch-edit
assert_eq "$(changed)" "io.flatpark.TestOne"

# 3. version pin bump in the manifest -> rebuild
g reset -q --hard "$base"
sed -i 's/app-1.0.deb/app-1.1.deb/' "$app/io.flatpark.TestOne.yml"
snap pin-bump
assert_eq "$(changed)" "io.flatpark.TestOne"

# 4. deleted app -> ignored (prune's job), even as the only/last diff entry
g reset -q --hard "$base"
g rm -rq registry/io.flatpark.TestOne
snap delete-app
assert_eq "$(changed)" ""

# A shared launcher edit selects OpenIDEA in build and audit mode. Use its
# actual manifest and launcher with each supported path spelling.
g reset -q --hard "$base"
openidea=ai.l0ng.openidea
cp -r "$ROOT/registry/$openidea" "$ROOT/registry/_shared" "$tmp/registry/"
manifest="$tmp/registry/$openidea/$openidea.yml"
launcher="$tmp/registry/_shared/sdk-extension-launcher.sh"
for path in "../_shared/sdk-extension-launcher.sh" \
    "'../_shared/sdk-extension-launcher.sh'" '"../_shared/./sdk-extension-launcher.sh"'; do
    sed -i "s|^        path: .*sdk-extension-launcher.sh.*|        path: $path # SDK launcher|" "$manifest"
    cp "$ROOT/registry/_shared/sdk-extension-launcher.sh" "$launcher"
    g add registry
    g -c user.name=t -c user.email=t@t commit -qm shared-baseline
    base="$(g rev-parse HEAD)"
    node "$tmp/scripts/audit-descriptor.mjs" "$tmp/registry/$openidea/flatpark.yml"

    printf '\nexport TEST_FIXED_VALUE=1\n' >> "$launcher"
    snap launcher-only
    assert_eq "$(changed)" "$openidea"
    assert_eq "$("$tmp/scripts/changed-apps.sh" --any-change "$base" HEAD)" "$openidea"
    if out="$(node "$tmp/scripts/audit-descriptor.mjs" "$tmp/registry/$openidea/flatpark.yml" 2>&1)"; then
        echo "FAIL: shared launcher should fail the fixed-value audit"
        exit 1
    fi
    [[ "$out" == *"sdk-extension-launcher.sh:"*"TEST_FIXED_VALUE has a fixed value"* ]]
    assert_eq "$("$tmp/scripts/publish-scope.sh" "$base" HEAD 2>/dev/null)" "full"
done

g rm -q "$launcher"
snap launcher-deleted
assert_eq "$("$tmp/scripts/changed-apps.sh" HEAD^ HEAD)" "$openidea"

# A module may put its sources first. The launcher path comes through a
# symlink, and the shared unpacker may set a fixed environment value.
sed -i '/^      - type: file$/{N;/\n        path: .*sdk-extension-launcher\.sh/d;}' "$manifest"
sed -i '/^      - install -Dm755 sdk-extension-launcher.sh /d;
    s|^        path: apply_extra.sh$|        path: ../_shared/apply_extra.sh|' "$manifest"
cat >> "$manifest" <<'EOF'
  - sources:
      - type: file
        path: ../_shared/sdk-launcher-link.sh
    name: sdk-launcher
    buildsystem: simple
    build-commands:
      - install -Dm755 sdk-launcher-link.sh /app/bin/flatpark-sdk-extension-launcher
EOF
mkdir -p "$(dirname "$launcher")"
cp "$ROOT/registry/_shared/sdk-extension-launcher.sh" "$launcher"
ln -s sdk-extension-launcher.sh "$(dirname "$launcher")/sdk-launcher-link.sh"
printf '#!/bin/sh\nexport UNPACK_MODE=offline\n' > "$(dirname "$launcher")/apply_extra.sh"
g add registry
snap shared-source-layout
base="$(g rev-parse HEAD)"
node "$tmp/scripts/audit-descriptor.mjs" "$tmp/registry/$openidea/flatpark.yml"

printf '\nexport TEST_FIXED_VALUE=1\n' >> "$launcher"
snap shared-target-only
target_head="$(g rev-parse HEAD)"
assert_eq "$(changed)" "$openidea"
assert_eq "$("$tmp/scripts/changed-apps.sh" --any-change "$base" HEAD)" "$openidea"
if out="$(node "$tmp/scripts/audit-descriptor.mjs" "$tmp/registry/$openidea/flatpark.yml" 2>&1)"; then
    echo "FAIL: a launcher in a sources-first module should be audited"
    exit 1
fi
[[ "$out" == *"TEST_FIXED_VALUE has a fixed value"* && "$out" != *"UNPACK_MODE has a fixed value"* ]]

# A link outside the shared inventory must fail without scanning its target.
outside="$tmp/outside.sh"
link="$tmp/registry/_shared/sdk-launcher-link.sh"
printf '#!/bin/sh\nexport OUTSIDE_MARKER=1\n' > "$outside"
ln -sfn "$outside" "$link"
if out="$(node "$tmp/scripts/audit-descriptor.mjs" "$tmp/registry/$openidea/flatpark.yml" 2>&1)"; then
    echo "FAIL: a shared source outside registry/_shared should be rejected"
    exit 1
fi
[[ "$out" == *"shared source is missing or points outside registry/_shared: ../_shared/sdk-launcher-link.sh"* ]]
[[ "$out" != *"OUTSIDE_MARKER"* ]]
ln -sfn sdk-extension-launcher.sh "$link"

# Compare the same two refs after both a dirty edit and a later commit
# remove the consumer from the checkout.
sed -i '/^  - sources:/,$d' "$manifest"
assert_eq "$(changed)" "$openidea"
snap drop-consumer-reference
assert_eq "$("$tmp/scripts/changed-apps.sh" "$base" "$target_head")" "$openidea"

echo "test_changed_apps: PASS"
