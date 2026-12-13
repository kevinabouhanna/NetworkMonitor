#!/bin/bash
# .claude/ci.conf.sh, the CI `local-ci <pr>` runs on this Mac (#490): it loads, names the two
# jobs the merge rule waits for, and defines each, with the kept worktree SwiftPM needs. Nothing
# runs. How local-ci itself decides is tested in the shared-mac plugin (claude-parallel-sessions).
set -euo pipefail
conf="$(cd "$(dirname "$0")/../.." && pwd)/.claude/ci.conf.sh"
fail() { echo "ci-conf-test: FAIL: $*" >&2; exit 1; }
(
  CI_JOBS=() CI_KEEP=()
  # shellcheck disable=SC1090
  . "$conf"
  [[ "${CI_JOBS[*]}" == "build-and-test universal" ]] || fail "jobs are '${CI_JOBS[*]}', not build-and-test universal"
  for job in "${CI_JOBS[@]}"; do
    declare -F "ci_job_$(printf '%s' "$job" | tr -c 'A-Za-z0-9' '_')" >/dev/null || fail "no ci_job function for $job"
  done
  declare -F ci_prepare >/dev/null || fail "no ci_prepare (the website checkout)"
  [[ "$CI_WORKTREE" == kept && " ${CI_KEEP[*]} " == *" .build "* ]] || fail "not a kept worktree keeping .build"
  [[ "$CI_REPO" == kevinabouhanna/NetworkMonitor ]] || fail "CI_REPO is $CI_REPO"
  # Text only skips the build and the suite (#875); anything else runs them.
  for text in "docs/connections.md" "docs/zh-Hans/connections.md" "docs/phases/README.md" \
    "ReleaseNotes/1.35.1.md" "ReleaseNotes/zh-Hans/1.35.1.md" "README.md" $'docs/PLAN.md\nREADME.zh-Hans.md'; do
    printf '%s\n' "$text" | nm_text_only_files || fail "'$text' should be text only"
  done
  for code in "Sources/NetworkMonitorCore/AdsView.swift" "Resources/Geo/README.md" "Scripts/test.sh" \
    ".claude/ci.conf.sh" ".github/workflows/release.yml" "Package.swift" "Makefile" ".product-kit.json" \
    "Resources/Localization/zh-Hans.lproj/Localizable.strings" $'docs/installing.md\nSources/NetworkMonitor/AppDelegate.swift' \
    $'Resources/Geo/README.md\ndocs/geo.md' ""; do
    if printf '%s\n' "$code" | nm_text_only_files; then fail "'$code' should run the whole suite"; fi
    if printf '%s\n' "$code" | nm_app_untouched_files; then fail "'$code' should touch the app"; fi
  done
  # The browser extension (#295) leaves the app alone, but it isn't text.
  for extension in "Extension/Chrome/manifest.json" $'Extension/test/e2e/extension.test.mjs\ndocs/ads.md' \
    $'docs/PLAN.md\nREADME.md'; do
    printf '%s\n' "$extension" | nm_app_untouched_files || fail "'$extension' should leave the app alone"
  done
  if printf '%s\n' "Extension/Chrome/manifest.json" | nm_text_only_files; then fail "the extension isn't text"; fi
  if printf '%s\n' $'Extension/package.json\nSources/NetworkMonitorCore/AdsView.swift' | nm_app_untouched_files; then
    fail "the extension with the app's code should run the whole suite"
  fi
)
echo "ci-conf-test: .claude/ci.conf.sh defines build-and-test and universal"
