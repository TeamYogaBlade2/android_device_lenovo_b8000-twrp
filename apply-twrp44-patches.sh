#!/bin/bash
# Apply the local TWRP 4.4 patches to a freshly synced build tree.
#
# Usage:
#   TWRP_TREE=/path/to/twrp-4.4 ./apply-twrp44-patches.sh
#
# The patches are the four uncommitted fixes that lived in the original
# twrp-4.4 worktree; they are not part of any upstream repository:
#
#   bootable-recovery.patch      TW_DATA_SDCARD_BIND: /data is internal storage,
#                                bind-mounted at /sdcard (B8000 has no separate
#                                internal FAT partition)
#   build-host-fcommon.patch     GCC 10+ -fno-common breaks old tentative
#                                definitions in external/checkpolicy
#   system-core-adb-payload.patch  1 MB adb payload (default 4 KB is very slow
#                                for recovery transfers)
set -e

REPO=$(cd "$(dirname "$0")" && pwd)
TWRP=${TWRP_TREE:-$(cd "$REPO/.." && pwd)/twrp-4.4}

apply() {
    local proj=$1 patch=$2
    local p="$REPO/patches/$patch"
    [ -f "$p" ] || { echo "ERROR: missing $p" >&2; exit 1; }
    if git -C "$TWRP/$proj" apply --reverse --check "$p" 2>/dev/null; then
        echo "--- $proj: already applied"
    elif git -C "$TWRP/$proj" apply --check "$p" 2>/dev/null; then
        git -C "$TWRP/$proj" apply "$p"
        echo "--- $proj: applied $patch"
    else
        echo "ERROR: $proj does not match $patch" >&2
        exit 1
    fi
}

apply bootable/recovery bootable-recovery.patch
apply build              build-host-fcommon.patch
apply system/core        system-core-adb-payload.patch
echo "done"
