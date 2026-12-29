#!/bin/bash
set -euo pipefail
app_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$app_root"
checks_dir="$(mktemp -d "${TMPDIR:-/tmp}/amanuensis-checks.XXXXXX")"
release_pid=""
cleanup() {
    trap '' HUP INT TERM
    if [[ -n "$release_pid" ]]; then
        # Killing hdiutil partway strands its helper process, so let the current release check finish.
        echo "Stopping after the current release check." >&2
        kill -TERM "$release_pid" 2>/dev/null || true
        local status=0
        wait "$release_pid" 2>/dev/null || status=$?
        # 143 is the stop asked for above. Anything else is a failure of its own, so show it too.
        if [[ "$status" != 0 && "$status" != 143 ]]; then cat "$checks_dir/release.log" >&2; fi
    fi
    rm -rf "$checks_dir"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

# The release checks share nothing with the Swift checks, so they run beside them, one after another.
(
    # Bash runs this trap between commands, so a stop never cuts a check short.
    trap '' HUP
    trap 'exit 143' TERM
    for check in release-version release-signing update-signing release-publication; do
        printf '== Scripts/check-%s.sh\n' "$check"
        "Scripts/check-$check.sh"
    done
) </dev/null >"$checks_dir/release.log" 2>&1 &
release_pid=$!

xcrun swift-format lint --strict --recursive Amanuensis Tests Packages/LocalSpeech/Sources Packages/LocalSpeech/Tests
swift test
xcrun swiftc -swift-version 6 Amanuensis/Core/Domain.swift \
    Amanuensis/Storage/LocalStore.swift Tests/Storage/LocalStoreChecks.swift \
    -o "$checks_dir/storage-checks"
"$checks_dir/storage-checks"
if [[ -x Scripts/check-network.sh ]]; then Scripts/check-network.sh; fi
Scripts/check-app-model.sh
Scripts/check-shortcuts.sh
Scripts/check-playback.sh
Scripts/check-delivery.sh
Scripts/check-helper-isolation.sh
Scripts/check-s1-runner.sh

release_status=0
wait "$release_pid" || release_status=$?
release_pid=""
cat "$checks_dir/release.log"
if [[ "$release_status" != 0 ]]; then
    echo "The last release check above failed (exit $release_status)." >&2
    exit "$release_status"
fi
git diff --check
