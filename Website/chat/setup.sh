#!/bin/bash
# Sets the website's chat up on Cloudflare (#964). Kevin runs it once, in Terminal: it signs in,
# makes the database and the bot check, puts the service online and asks for the GitHub token.
# Safe to run again. No secret is shown or written to a file.
set -euo pipefail
cd "$(dirname "$0")"
export WRANGLER_SEND_METRICS=false WRANGLER_HIDE_BANNER=true
finished=
trap '[ -n "$finished" ] || printf "\n*** It stopped before the end. Copy what it says above to Claude. ***\n"' EXIT
w() { npx -y wrangler@4.177.0 "$@"; }

echo "1 of 4: signing in to Cloudflare"
if ! w whoami </dev/null >/dev/null 2>&1; then
  echo "   A browser page opens: sign in, press Allow, then COME BACK HERE. It isn't finished yet."
  w login
fi
w whoami </dev/null >/dev/null 2>&1 || { echo "Not signed in. Run this again."; exit 1; }

echo "2 of 4: the database and the service"
db() { w d1 list --json </dev/null | jq -r '.[] | select(.name=="networkmonitor-chat") | .uuid'; }
id=$(db)
if [ -z "$id" ]; then w d1 create networkmonitor-chat </dev/null >/dev/null; id=$(db); fi
[ -n "$id" ] || { echo "The database wasn't made."; exit 1; }
sed -i '' "s/^database_id = \"[^\"]*\"/database_id = \"$id\"/" wrangler.toml
w d1 execute networkmonitor-chat --remote --yes --file schema.sql </dev/null >/dev/null
out=$(w deploy </dev/null 2>&1) || { echo "$out"; exit 1; }
url=$(grep -oE 'https://networkmonitor-chat\.[a-z0-9-]+\.workers\.dev' <<<"$out" | head -1)
[ -n "$url" ] || { echo "Cloudflare gave no address for the service."; exit 1; }

echo "3 of 4: the bot check"
if [ ! -s site.json ]; then
  made=$(w turnstile widget create "NetworkMonitor chat" --domain kevinabouhanna.github.io --mode managed --json </dev/null)
  jq -e -r .secret <<<"$made" | w secret put TURNSTILE_SECRET >/dev/null
  # Both are public: the website's page carries them.
  jq --arg url "$url" '{url: $url, sitekey: .sitekey}' <<<"$made" > site.json
fi

echo "4 of 4: the GitHub token. A page opens, then come back here:"
echo "   - Repository access: Only select repositories, networkmonitor-messages"
echo "   - Generate token, copy it, and paste it here (it stays hidden)"
open "https://github.com/settings/personal-access-tokens/new?name=NetworkMonitor+chat&description=Files+the+website%27s+messages&expires_in=365&issues=write"
w secret put GITHUB_TOKEN
[ "$(w secret list </dev/null | jq length)" = 2 ] || { echo "A key is missing."; exit 1; }
finished=1
printf "\nALL DONE. Tell Claude it's done.\n"
