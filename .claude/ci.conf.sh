# NetworkMonitor's CI for `local-ci <pr>` (shared-mac plugin, claude-parallel-sessions#12, #490):
# the two jobs of .github/workflows/ci.yml, `build-and-test` and `universal`, recorded on the
# commit under those names, so the merge rule reads the same. Pull requests run on this Mac only;
# GitHub Actions is for releases (`gh-actions can-run` first; CLAUDE.md).

CI_REPO=kevinabouhanna/NetworkMonitor
CI_JOBS=(build-and-test universal)
# One kept worktree (~/Library/Caches/networkmonitor-dev/ci/src) whose .build stays, so SwiftPM
# builds incrementally (its .build holds absolute paths, so a fresh worktree builds from cold).
CI_WORKTREE=kept
CI_KEEP=(.build)
nm_site="$HOME/Library/Caches/networkmonitor-dev/ci/site"

# The website as ci.yml finds it: gh-pages, or the pull request's branch with -site (#426).
ci_prepare() {
  local site_ref=gh-pages
  if [[ -n "$CI_HEAD" ]] && git -C "$CI_ROOT" ls-remote --exit-code --heads origin "$CI_HEAD-site" >/dev/null; then
    site_ref="$CI_HEAD-site"
  fi
  git -C "$CI_ROOT" fetch -q origin main "$site_ref"
  if [[ -e "$nm_site/.git" ]]; then git -C "$nm_site" checkout -q --detach -f "origin/$site_ref"
  else git -C "$CI_ROOT" worktree add -q --detach "$nm_site" "origin/$site_ref"; fi
}

# The smoke test runs in a throwaway VM (mac-vm): it takes no Mac lane and quits nothing, so it
# doesn't wait on a review build or the installed app (#528).
nm_smoke() {
  ./Scripts/smoke-test.sh
}

# Whether the names on stdin, a pull request's changed files, are all text people read and
# nothing the app or its checks are built from (#875): the docs, the plan's pages, release notes,
# and the Markdown pages at the top. Anything else, or nothing at all, isn't: the whole suite runs.
nm_text_only_files() {
  local f any=false
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    any=true
    case "$f" in
      Sources/*|Resources/*|Scripts/*|Tests/*|.claude/*|.github/*) return 1 ;;
      docs/*|ReleaseNotes/*) ;;
      */*) return 1 ;;
      *.md) ;;
      *) return 1 ;;
    esac
  done
  [[ "$any" == true ]]
}

# Whether the names on stdin leave the app alone (#295): text, as above, or the browser
# extension's (Extension/), which the app isn't built from and which has tests of its own.
nm_app_untouched_files() {
  local f any=false others=()
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    any=true
    [[ "$f" == Extension/* ]] || others+=("$f")
  done
  [[ "$any" == true ]] || return 1
  (( ${#others[@]} == 0 )) || printf '%s\n' "${others[@]}" | nm_text_only_files
}

# This run's changes against the branch it merges into: the pull request's own, whether or not
# that branch is merged in. Without renames, so a file moved out of Sources/ or Resources/ into
# docs/ names its old place too, and runs everything.
nm_changed_files() {
  local base
  base="$(git merge-base "origin/${CI_BASE:-main}" HEAD 2>/dev/null)" || return 1
  git diff --name-only --no-renames "$base" HEAD
}
nm_app_untouched() { nm_changed_files | nm_app_untouched_files; }
# Not `grep -q`: it would stop reading, and git's broken pipe would fail the line.
nm_extension_changed() { nm_changed_files | grep '^Extension/' >/dev/null; }

ci_job_build_and_test() {
  # The pull request's description can say a change is English only (#434).
  # …and that it needs no docs (#334).
  if [[ -n "$CI_PR" ]]; then PR="$CI_PR" make translation-check docs-check BASE=origin/main
  else PR_BODY="" make translation-check docs-check BASE=origin/main; fi
  # The plan's pages agree with the issues and the board (#605): this Mac's gh can read the
  # board; GitHub's runners can't, so ci.yml leaves it out.
  make plan-check
  # The browser extension's own tests (#295), when it changed: Node and Playwright's Chromium.
  if nm_extension_changed; then make extension-test; fi
  # Text only (#875), or the extension: the checks above and the pictures' below, and no Swift
  # build or suite, which take eight minutes and can't change with a page of text.
  if nm_app_untouched; then
    echo "build-and-test: only text or the browser extension changed: no build or test suite"
    GITHUB_BASE_REF=main GITHUB_HEAD_REF="$CI_HEAD" make asset-check SITE="$nm_site"
    return 0
  fi
  swift build
  CI=true make test # as on GitHub: skips the tests that need live traffic
  GITHUB_BASE_REF=main GITHUB_HEAD_REF="$CI_HEAD" make asset-check SITE="$nm_site"
  make app
  codesign --verify --verbose=1 build/NetworkMonitor.app
  for f in Info.plist Resources/AppIcon.icns Resources/Geo/countries.bin Resources/Geo/owners.bin \
    Resources/Geo/world.bin Resources/Geo/README.md; do test -f "build/NetworkMonitor.app/Contents/$f"; done
  test -x build/NetworkMonitor.app/Contents/MacOS/NetworkMonitor
  (nm_smoke)
}

ci_job_universal() {
  if nm_app_untouched; then
    echo "universal: only text or the browser extension changed: nothing to build (#875, #295)"
    return 0
  fi
  make universal
  local archs; archs="$(lipo -archs build/NetworkMonitor.app/Contents/MacOS/NetworkMonitor)"
  echo "built: $archs"
  [[ "$archs" == *arm64* && "$archs" == *x86_64* ]]
}

# The finish gate's quick check (claude-parallel-sessions#146): before a session may stop its turn
# with changes, the build (the app and its test runner, so a change that doesn't compile is
# caught), the languages' tables and the CI and appcast checks, about 2 s warm. `make test` stays
# with the pre-push hook (without the window tests, about three and a half minutes) and CI
# (all of it, about eight; #875).
ci_quick() {
  ./Scripts/swiftpm.sh build
  python3 -I Scripts/lang-kit strings
  ./Scripts/tests/ci-conf-test.sh
  ./Scripts/tests/appcast-test.sh
}
