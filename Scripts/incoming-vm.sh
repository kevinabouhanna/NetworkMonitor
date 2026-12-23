#!/bin/bash
#
# Shows that the app can tell who opened a connection (#955), against amounts
# it knows: a throwaway macOS VM (`mac-vm`) is reached from this Mac, and
# reaches this Mac and the internet itself, while the test runner in it reads
# the same stream the app does (`--incoming-probe`). About two minutes.
#
# Run it again when macOS changes how it lists connections (a new major
# version): the unit tests hold the logic, only this holds macOS to it.
#
# Usage:  ./Scripts/incoming-vm.sh        (after building NetworkMonitorTests)
# Exits 0 when every connection was told right, 1 when one wasn't, 3 when the
# VM couldn't run it.

set -euo pipefail
cd "$(dirname "$0")/.."
runner=.build/debug/NetworkMonitorTests
[ -x "$runner" ] || { echo "error: build it first: ./Scripts/swiftpm.sh build --product NetworkMonitorTests" >&2; exit 3; }
command -v mac-vm >/dev/null 2>&1 || { echo "error: mac-vm isn't on PATH (the shared-mac plugin)" >&2; exit 3; }

share="$(mktemp -d "${TMPDIR:-/tmp}/nm-incoming.XXXXXX")"
pids=()
stop() { trap - EXIT; for pid in ${pids[@]+"${pids[@]}"}; do kill "$pid" 2>/dev/null || true; done; rm -rf "$share"; }
trap stop EXIT
mkdir -p "$share/runner" "$share/web"
cp "$runner" "$share/runner/"
ditto "$(cd .build/debug/Sparkle.framework && pwd -P)" "$share/runner/Sparkle.framework"
ditto -c -k --keepParent "$share/runner" "$share/runner.zip"
rm -rf "$share/runner"
dd if=/dev/urandom of="$share/web/three" bs=1048576 count=3 2>/dev/null

# Outside the VM: a server for it to reach, on a high port as a home server's is.
python3 -u -m http.server 0 --bind 0.0.0.0 --directory "$share/web" >"$share/server.log" 2>&1 &
pids+=($!)
for _ in $(seq 50); do grep -q "port" "$share/server.log" && break; sleep 0.1; done
port="$(sed -n 's/.* port \([0-9]*\).*/\1/p' "$share/server.log" | head -1)"

cat >"$share/inside.sh" <<'INSIDE'
#!/bin/bash
share="$1" port="$2"
d="$(mktemp -d /tmp/nm-incoming.XXXXXX)"
ditto -x -k "$share/runner.zip" "$d" && cd "$d/runner" || exit 1
# Servers other devices can reach, on a low port and on a high one, where only
# the app listening tells, and one only this Mac can reach.
serve='use IO::Socket::INET; my ($a,$p,$f)=@ARGV; $SIG{CHLD}="IGNORE";
  my $s=IO::Socket::INET->new(LocalAddr=>$a,LocalPort=>$p,Listen=>9,ReuseAddr=>1) or die;
  open(F,"<",$f); binmode F; local $/; my $b=<F>;
  while(my $c=$s->accept){ if(!fork){ sleep 3; print $c $b; $c->flush; sleep 12; exit } close $c }'
perl -e "$serve" 0.0.0.0 8099 "$share/web/three" &
perl -e "$serve" 0.0.0.0 55099 "$share/web/three" &
perl -e "$serve" 127.0.0.1 8098 "$share/web/three" &
./NetworkMonitorTests --incoming-probe 45 >"$d/probe.txt" 2>&1 &
probe=$!
for _ in $(seq 100); do grep -q ready "$d/probe.txt" && break; sleep 0.2; done
gateway="$(route -n get default | awk '/gateway/{print $2}')"
ipconfig getifaddr en0 >"$share/address"
sleep 6
curl -s --max-time 20 -o /dev/null "http://$gateway:$port/three"; echo "to this Mac's host: $?"
curl -s --limit-rate 40k --max-time 20 -o /dev/null https://www.apple.com/; echo "to the internet: $?"
curl -s --http0.9 --max-time 8 -o /dev/null http://127.0.0.1:8098/ 
wait $probe
{ cat "$d/probe.txt"; echo "gateway $gateway"; } >"$share/result"
kill %1 %2 %3 2>/dev/null
exit 0
INSIDE

inside="/Volumes/My Shared Files/$(basename "$share")"
MAC_VM_TIMEOUT="${MAC_VM_TIMEOUT:-300}" mac-vm run --share "$share" -- bash "$inside/inside.sh" "$inside" "$port" &
vm=$!
pids+=($vm)
for _ in $(seq 900); do
  [ -s "$share/address" ] && break
  kill -0 "$vm" 2>/dev/null || break
  sleep 1
done
[ -s "$share/address" ] || { echo "note: the VM couldn't run it (mac-vm's output above says why)" >&2; exit 3; }
address="$(cat "$share/address")"
echo "==> Reaching the VM at $address:8099"
sleep 8
# Asks for nothing for three seconds, then is sent 3 MB, then stays open.
curl -s --http0.9 --max-time 12 -o "$share/got-high" "http://$address:55099/" &
curl -s --http0.9 --max-time 12 -o "$share/got" "http://$address:8099/" || true
got="$(stat -f %z "$share/got" 2>/dev/null || echo 0)"
wait "$vm" || true
[ -s "$share/result" ] || { echo "note: the VM gave no result" >&2; exit 3; }
echo "==> What the app's stream said"
cat "$share/result"
[ "$got" -ge 3145728 ] || { echo "note: this Mac couldn't reach the VM (got $got bytes)" >&2; exit 3; }

fail=0
for reached in 8099 55099; do
  came="$(grep "^incoming" "$share/result" | grep " $reached own " | awk '{print $NF}' | sort -n | tail -1)"
  if [ "${came:-0}" -ge 3145728 ] && [ "${came:-0}" -le 3500000 ]; then echo "ok: the 3 MB this Mac asked port $reached for came in ($came)"
  else echo "wrong: this Mac's connection to port $reached isn't counted as incoming, or not its 3 MB (${came:-none})"; fail=1; fi
done
if grep "^incoming" "$share/result" | grep -v " 8099 own \| 55099 own \| 22 own "; then echo "wrong: the VM's own connections counted as incoming"; fail=1
else echo "ok: nothing the VM opened itself counts as incoming"; fi
grep -q "^server curl" "$share/result" && echo "ok: the VM's own connection to the internet is still in its servers" || { echo "wrong: no connection to the internet"; fail=1; }
exit $fail
