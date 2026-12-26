#!/usr/bin/env bash
#
# NetworkMonitor's home server on a Linux PC (#1065): installs AdGuard Home, a
# free blocker, and shows a code. Typed into NetworkMonitor on a Mac, under
# Devices, the code pairs the two. For Ubuntu and Debian.
#
#   wget -qO- https://raw.githubusercontent.com/kevinabouhanna/NetworkMonitor/main/Linux/home-server.sh | sudo bash
#   … | sudo bash -s remove
#
# Run again, it updates AdGuard Home, follows the PC to a new address, and shows
# the code. Every published version of the app asks for this file on main: what
# the code means can't change without a new number in its labels.
#
# What it puts on the PC, all of it taken away by `remove`:
#   /usr/local/lib/networkmonitor-home        the program, and the code's secret
#   /var/lib/private/networkmonitor-home      its settings and lookups
#   /etc/systemd/system/networkmonitor-home.service
#   two rules in ufw, the firewall, if that's on
#
# It answers lookups on the PC's own address at home and nowhere else, so the
# PC's own lookups (systemd-resolved, on 127.0.0.53) stay as they are.
#
# Everything is in functions, and the last line starts it: a download cut short
# does nothing.

set -euo pipefail
umask 077
export LC_ALL=C

VERSION=1.0.3
# As published with that release, and written here for the same reason as in
# HomeRelease.swift: whoever could change one there could change the other.
SUM_amd64=a0c599480f511178abec1fe1c05a7a7656a9772611618f1968243bd62ccabd2e
SUM_arm64=87ccc0d235f4d6b1746ca173d4df9e6badda0a03ff91c499c4bf6d2df78cee45

NAME=networkmonitor-home
LIB=/usr/local/lib/$NAME
STATE=/var/lib/private/$NAME
UNIT=/etc/systemd/system/$NAME.service
SETTINGS=$STATE/AdGuardHome.yaml
PORT=47053        # its page, over https: the Mac app
PLAIN_PORT=47054  # AdGuard Home wants one without https too; the app never uses it
WORK=""
CHANGING=no        # yes while a failure would leave the PC half changed

say() { printf '%s\n' "$*"; }
stop() { printf '\n%s\n' "$*" >&2; exit 1; }
hash_of() { printf '%s' "$1" | sha256sum | cut -d' ' -f1; }
bytes() { printf '%b' "$(printf '%s' "$1" | sed 's/../\\x&/g')"; }
hex() { od -An -v -tx1 | tr -d ' \n'; }

check_pc() {
  [ "$(id -u)" = 0 ] || stop "Run it with sudo, as shown in NetworkMonitor."
  [ -d /run/systemd/system ] || stop "This needs a PC started by systemd, as Ubuntu and Debian are."
  command -v apt-get >/dev/null || stop "This is for Ubuntu and Debian. On another Linux, install AdGuard Home yourself and choose \"I already have AdGuard Home\" in NetworkMonitor."
  case "$(uname -m)" in
    x86_64)        ARCH=amd64; SUM=$SUM_amd64 ;;
    aarch64|arm64) ARCH=arm64; SUM=$SUM_arm64 ;;
    *) stop "There's no version here for this PC's processor ($(uname -m))." ;;
  esac
}

# The address the PC uses at home, which its devices will ask, and its network.
# A VPN's often looks like one at home too, but its card is no Ethernet or Wi-Fi one (type 1).
find_address() {
  local route
  route="$(ip -4 route get 1.1.1.1 2>/dev/null | head -1)" || true
  ADDRESS="$(sed -n 's/.* src \([0-9.]*\).*/\1/p' <<<"$route")"
  local card; card="$(sed -n 's/.* dev \([^ ]*\).*/\1/p' <<<"$route")"
  [ -n "$ADDRESS" ] || stop "This PC isn't connected to a network."
  case "$(cat "/sys/class/net/$card/type" 2>/dev/null || true) $ADDRESS" in
    "1 10."*|"1 192.168."*|"1 172.1"[6-9].*|"1 172.2"[0-9].*|"1 172.3"[01].*) ;;
    *) stop "This PC reaches the internet from $ADDRESS, which isn't an address inside a home network. If a VPN is on, turn it off and try again." ;;
  esac
  # Not only the kernel's own routes: dhcpcd writes them itself.
  NETWORK="$(ip -4 route show dev "$card" scope link | awk '$1 ~ /\// && $1 !~ /^169\.254\./ {print $1; exit}')"
}

# Anything there but our own, which is about to be replaced.
check_ports() {
  local port held
  for port in 53 $PORT $PLAIN_PORT; do
    held="$(ss -Hlntup "sport = :$port" 2>/dev/null | awk -v a="$ADDRESS:$port" '$5 == a || $5 == "0.0.0.0:'"$port"'" || $5 == "*:'"$port"'" || $5 == "[::]:'"$port"'"' \
      | grep -v "$(ours)" | sed -n 's/.*users:(("\([^"]*\)".*/\1/p' | head -1 || true)"
    [ -z "$held" ] || stop "Port $port is taken by \"$held\". If that's AdGuard Home or Pi-hole, it does this job already. Otherwise stop it and try again."
  done
}
ours() {
  local pid=0
  pid="$(systemctl show -p MainPID --value $NAME 2>/dev/null || echo 0)"
  [ "${pid:-0}" != 0 ] && echo "pid=$pid," || echo "no such program"
}

# What it needs and a PC can be without: curl downloads, openssl makes the
# certificate. They stay when it's removed, as something else may use them by then.
need_tools() {
  local tool missing=()
  for tool in curl openssl; do command -v "$tool" >/dev/null || missing+=("$tool"); done
  [ ${#missing[@]} = 0 ] && return
  say "Installing ${missing[*]} from this PC's own software source…"
  { apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "${missing[@]}"; } >/dev/null 2>&1 \
    || stop "${missing[*]} couldn't be installed. Install it, then try again."
}

download() {
  local url="https://github.com/AdguardTeam/AdGuardHome/releases/download/v$VERSION/AdGuardHome_linux_$ARCH.tar.gz"
  say "Downloading AdGuard Home $VERSION from its makers…"
  curl -fsSL --connect-timeout 15 --speed-limit 1000 --speed-time 30 --retry 3 --max-filesize 67108864 -o "$WORK/download" "$url" || stop "AdGuard Home couldn't be downloaded. Check the PC's connection, then try again."
  [ "$(sha256sum < "$WORK/download" | cut -d' ' -f1)" = "$SUM" ] || stop "What was downloaded isn't what AdGuard Home's makers published, so it wasn't installed."
  tar -xzf "$WORK/download" -C "$WORK" --no-same-owner
  [ -f "$WORK/AdGuardHome/AdGuardHome" ] || stop "The download couldn't be opened."
}

# The code is the PC's address, a secret of 10 bytes, and a byte that tells a
# mistyped one. The password and the proof in the certificate are made from the
# secret, by hashing texts of a fixed length. HomeCode.swift reads it.
make_code() {
  local whole octets
  IFS=. read -ra octets <<<"$ADDRESS"
  whole="$(printf '%02x%02x%02x%02x' "${octets[@]}")$SECRET"
  whole="$whole$(hash_of "networkmonitor-1:check:$whole" | cut -c1-2)"
  CODE="$(bytes "$whole" | base32 | sed 's/..../&-/g; s/-$//')"
}

# A certificate of its own. The Mac knows it by its name: a hash of its public
# key with the secret, which only the two of them have.
make_certificate() {
  openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$WORK/tls.key" 2>/dev/null
  local key; key="$(openssl pkey -in "$WORK/tls.key" -pubout -outform DER | tail -c 65 | hex)"
  openssl req -x509 -new -sha256 -days 7300 -key "$WORK/tls.key" -out "$WORK/tls.crt" \
    -subj "/CN=$(hash_of "networkmonitor-1:certificate:$SECRET:$key")" -addext "subjectAltName=IP:$ADDRESS" 2>/dev/null
}

# bcrypt, by the C library: perl is on every Ubuntu and Debian. The password
# goes in on its input, never among its arguments.
hash_password() {
  local salt; salt="$(head -c 64 /dev/urandom | base64 -w0 | tr -dc 'A-Za-z0-9' | cut -c1-21)"
  hash_of "networkmonitor-1:password:$SECRET" | cut -c1-32 \
    | perl -e 'my $p = <STDIN>; chomp $p; print crypt($p, "\$2b\$10\$" . $ARGV[0] . "u")' "$salt"
}

# The same as on a Mac (HomeProgram.swift; a test holds the two together), but
# for where it answers.
first_settings() {
  cat <<YAML
http:
  address: $ADDRESS:$PLAIN_PORT
users:
  - name: networkmonitor
    password: $1
tls:
  enabled: true
  force_https: true
  port_https: $PORT
  port_dns_over_tls: 0
  port_dns_over_quic: 0
  certificate_path: /var/lib/$NAME/tls.crt
  private_key_path: /var/lib/$NAME/tls.key
dns:
  bind_hosts:
    - $ADDRESS
  port: 53
  ratelimit: 300
  ratelimit_subnet_len_ipv4: 32
  ratelimit_subnet_len_ipv6: 128
  allowed_clients:
    - 127.0.0.0/8
    - 10.0.0.0/8
    - 172.16.0.0/12
    - 192.168.0.0/16
    - 169.254.0.0/16
    - ::1/128
    - fc00::/7
    - fe80::/10
  upstream_dns:
    - https://cloudflare-dns.com/dns-query
  bootstrap_dns:
    - 1.1.1.1
    - 1.0.0.1
  fallback_dns:
    - 1.1.1.1
  cache_size: 4194304
  refuse_any: true
  use_private_ptr_resolvers: true
querylog:
  enabled: true
  file_enabled: true
  interval: 168h
  size_memory: 1000
statistics:
  enabled: true
  interval: 24h
filters:
  - enabled: true
    url: https://adguardteam.github.io/HostlistsRegistry/assets/filter_1.txt
    name: AdGuard DNS filter
    id: 1
filtering:
  protection_enabled: true
  filtering_enabled: true
  rewrites_enabled: true
  blocking_mode: default
  filters_update_interval: 24
  blocked_response_ttl: 10
  safe_search:
    enabled: false
clients:
  runtime_sources:
    whois: false
    arp: true
    rdns: true
    dhcp: true
    hosts: true
log:
  enabled: true
  file: AdGuardHome.log
  max_size: 5
  max_backups: 1
  max_age: 7
schema_version: 35
YAML
}

unit() {
  cat <<UNIT
[Unit]
Description=AdGuard Home for NetworkMonitor
Wants=network-online.target
After=network-online.target
StartLimitIntervalSec=0

[Service]
# An account that exists only while it runs, and that can write only its folder.
DynamicUser=yes
StateDirectory=$NAME
StateDirectoryMode=0700
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
ProtectHome=yes
PrivateDevices=yes
ProtectKernelTunables=yes
ProtectControlGroups=yes
LimitNOFILE=8192
ExecStart=$LIB/AdGuardHome --no-check-update -c /var/lib/$NAME/AdGuardHome.yaml -w /var/lib/$NAME
# Also while the PC still waits for its address.
Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
UNIT
}

answers() {
  local _
  for _ in $(seq 1 30); do
    [ "$(curl -ks --noproxy '*' --max-time 2 -o /dev/null -w '%{http_code}' "https://$ADDRESS:$PORT/control/status")" = 401 ] && return 0
    sleep 1
  done
  return 1
}

open_firewall() {
  close_firewall
  command -v ufw >/dev/null && ufw status | grep -q '^Status: active' || return 0
  # Written down first, so that `remove` finds what was added.
  if [ -n "$NETWORK" ] && printf '%s %s\n' "$NETWORK" "$ADDRESS" > "$LIB/firewall" \
    && ufw allow from "$NETWORK" to "$ADDRESS" port 53 comment "$NAME" >/dev/null \
    && ufw allow from "$NETWORK" to "$ADDRESS" port $PORT proto tcp comment "$NAME" >/dev/null; then
    say "The firewall (ufw) lets your home network reach it, and nothing else."
  else
    say "The firewall (ufw) is on and couldn't be opened for it. Until it lets your home network reach ports 53 and $PORT, nothing at home can use it."
  fi
}
close_firewall() {
  [ -f "$LIB/firewall" ] || return 0
  local network address
  read -r network address < "$LIB/firewall"
  ufw delete allow from "$network" to "$address" port 53 >/dev/null 2>&1 || true
  ufw delete allow from "$network" to "$address" port $PORT proto tcp >/dev/null 2>&1 || true
  rm -f "$LIB/firewall"
}

# However it ends: the one before goes on, when there was one.
finish() {
  [ $CHANGING = yes ] && put_back
  rm -rf "$WORK"
}
bring_back() {
  [ -f "$1" ] || return 0
  { cp -p "$1" "$2.new" && mv -f "$2.new" "$2"; } || say "$2 couldn't be put back." >&2
}
put_back() {
  CHANGING=no
  if [ -f "$WORK/old/AdGuardHome" ]; then
    # Each beside, then moved over, and whatever happens it's started again.
    systemctl stop $NAME 2>/dev/null || true
    bring_back "$WORK/old/AdGuardHome" "$LIB/AdGuardHome"
    bring_back "$WORK/old/address" "$LIB/address"
    bring_back "$WORK/old/unit" "$UNIT"
    local file
    for file in AdGuardHome.yaml tls.crt tls.key; do bring_back "$WORK/old/state/$file" "$STATE/$file"; done
    systemctl daemon-reload || true
    systemctl start $NAME || true
    say "" >&2
    say "The update didn't go through, so the version before is back." >&2
    rm -rf "$WORK"
    exit 1
  fi
  journalctl -u $NAME -n 5 --no-pager -o cat >&2 2>/dev/null || true
  remove >/dev/null
  say "" >&2
  say "AdGuard Home didn't start, so it was removed again. Its last lines are above." >&2
  rm -rf "$WORK"
  exit 1
}

install_it() {
  check_pc
  find_address
  check_ports
  need_tools
  WORK="$(mktemp -d)"
  trap finish EXIT
  trap 'exit 1' INT TERM
  download

  local is_new=yes before=""
  # Read before anything changes. `$STATE` is the program's own: a link in it isn't followed.
  if [ -f "$LIB/secret" ] && [ -f "$SETTINGS" ] && [ ! -L "$SETTINGS" ]; then
    is_new=no
    SECRET="$(cat "$LIB/secret")"
    before="$(cat "$LIB/address")"
  else
    SECRET="$(head -c 10 /dev/urandom | hex)"
  fi
  make_certificate

  if [ $is_new = no ]; then
    say "Updating it, with its settings as they are…"
    mkdir -p "$WORK/old/state"
    # All of it is kept before anything is touched.
    local kept
    { cp -p "$LIB/AdGuardHome" "$LIB/address" "$WORK/old/" && cp -pP "$SETTINGS" "$WORK/old/state/"; } \
      || stop "What's there now couldn't be kept aside, so nothing was changed. Is the PC's disk full?"
    for kept in "$STATE/tls.crt" "$STATE/tls.key"; do [ ! -f "$kept" ] || cp -pP "$kept" "$WORK/old/state/"; done
    [ ! -f "$UNIT" ] || cp -p "$UNIT" "$WORK/old/unit"
    CHANGING=yes
    systemctl stop $NAME || true
    sed -e "s/^  address: ${before//./\\.}:$PLAIN_PORT\$/  address: $ADDRESS:$PLAIN_PORT/" \
        -e "/^  bind_hosts:\$/,/^  port:/s/^    - ${before//./\\.}\$/    - $ADDRESS/" "$SETTINGS" > "$WORK/settings"
  else
    local hash; hash="$(hash_password)"
    [ ${#hash} = 60 ] || stop "Its password couldn't be made on this PC."
    first_settings "$hash" > "$WORK/settings"
  fi

  CHANGING=yes
  install -d -m 755 "$LIB"
  install -d -m 700 /var/lib/private "$STATE"
  # Beside, then moved over: a program that's running can't be written to.
  install -m 755 "$WORK/AdGuardHome/AdGuardHome" "$LIB/AdGuardHome.new" && mv -f "$LIB/AdGuardHome.new" "$LIB/AdGuardHome"
  install -m 644 "$WORK/AdGuardHome/LICENSE.txt" "$LIB/LICENSE.txt"
  printf '%s\n' "$SECRET" > "$LIB/secret"
  printf '%s\n' "$ADDRESS" > "$LIB/address"
  local file owner; owner="$(stat -c %u:%g "$STATE")"
  for file in settings:AdGuardHome.yaml tls.crt:tls.crt tls.key:tls.key; do
    rm -f "$STATE/${file#*:}"
    install -m 600 -o "${owner%:*}" -g "${owner#*:}" "$WORK/${file%:*}" "$STATE/${file#*:}"
  done
  unit > "$UNIT"; chmod 644 "$UNIT"
  systemctl daemon-reload
  systemctl enable $NAME >/dev/null 2>&1
  systemctl start $NAME || true
  answers || put_back
  CHANGING=no
  open_firewall

  make_code
  say ""
  say "AdGuard Home $VERSION is running on $ADDRESS, and starts with this PC."
  if systemctl is-active --quiet display-manager; then
    say "In this PC's power settings, turn off Automatic Suspend: asleep, it answers nobody."
  fi
  say ""
  say "The code for NetworkMonitor on your Mac:"
  say ""
  say "    $CODE"
  say ""
  say "Whoever has it can change what's blocked at home. To see it again, run this again."
}

remove() {
  systemctl disable --now $NAME >/dev/null 2>&1 || true
  close_firewall
  rm -f "$UNIT"
  systemctl daemon-reload
  systemctl reset-failed $NAME >/dev/null 2>&1 || true
  rm -rf "$LIB" "$STATE" "/var/lib/$NAME"
  say "AdGuard Home is gone from this PC, with its settings and its record."
}

main() {
  case "${1:-install}" in
    install) install_it ;;
    remove) check_pc; remove ;;
    *) stop "It knows only: remove" ;;
  esac
}

main "$@"
