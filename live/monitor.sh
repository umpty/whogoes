#!/usr/bin/env bash
set -euo pipefail

# Installs the disk image on a Mac that is thrown away afterwards, uses it without any right, and compares it with what really happened.
if [ "${GITHUB_ACTIONS:-}" != true ]; then
  echo "live tests install the application, so they only run on a Mac that is thrown away afterwards" >&2
  exit 2
fi

image=$1
out=$2
minutes=${3:-3}
mkdir -p "$out"
sw_vers
failures=0
check() {
  if [ "$2" = true ]; then
    echo "ok    $1"
  else
    echo "FAIL  $1"
    failures=$((failures + 1))
  fi
}
holds() { if "$@" > /dev/null 2>&1; then echo true; else echo false; fi; }
is() { if [ "$@" ]; then echo true; else echo false; fi; }

mount=$(mktemp -d)
hdiutil attach -quiet -nobrowse -mountpoint "$mount" "$image"
# An older version had a capital in its name. The disk does not tell the two apart, so the new one has to take its place.
cp -R "$mount/whogoes.app" /Applications/Whogoes.app
osascript -e 'on run arguments
  tell application "Finder" to duplicate (POSIX file (item 1 of arguments) as alias) to (POSIX file "/Applications" as alias) replacing yes
end run' "$mount/whogoes.app" || {
  rm -rf /Applications/Whogoes.app
  cp -R "$mount/whogoes.app" /Applications/
}
hdiutil detach -quiet "$mount"
check "the new name takes the place of the old one" "$(is "$(find /Applications -maxdepth 1 -iname whogoes.app)" = /Applications/whogoes.app)"
codesign --verify --strict /Applications/whogoes.app
app=/Applications/whogoes.app/Contents/MacOS/whogoes

open /Applications/whogoes.app
sleep 14
process=$(pgrep -x whogoes)

# Before the first screenshot: the question of macOS about recording the screen takes the keys of the window.
# The list of SwiftUI keeps the tab key, so the window has to lead it to the table. Copy then has addresses to take.
open /Applications/whogoes.app
sleep 4
osascript -e 'tell application "System Events" to set frontmost of process "whogoes" to true' || true
printf 'nothing copied' | pbcopy
osascript -e 'tell application "System Events" to key code 48' || true
sleep 1
# The first rows can be ones without an address, which copy nothing. The arrow key goes on to the next.
for _ in $(seq 20); do
  osascript -e 'tell application "System Events" to keystroke "c" using command down' || true
  sleep 1
  if [ "$(pbpaste)" != "nothing copied" ]; then break; fi
  osascript -e 'tell application "System Events" to key code 125' || true
  sleep 1
done
echo "copied: $(pbpaste | head -c 80)"
check "the tab key leads to the table, and copy takes its addresses" "$(holds grep -Eq '^[0-9a-f.:]+' <<< "$(pbpaste | head -1)")"
osascript -e 'tell application "System Events" to keystroke "w" using command down' || true
sleep 2

swiftc -swift-version 5 -suppress-warnings live/download.swift -o "$RUNNER_TEMP/download"
traffic() { "$app" connections --json | jq --slurp 'map(select((.address // "") | test("^(127[.]|::1$)") | not) | .received + .sent) | add // 0'; }
wire() { netstat -ib -I en0 | awk 'NR == 2 { print $(NF - 4) + $(NF - 1) }'; }
counted_before=$(traffic)
wire_before=$(wire)

size=20000000
curl --silent --fail --output "$out/file" --write-out '%{remote_ip} %{size_download}\n' \
  --range "0-$((size - 1))" https://proof.ovh.net/files/100Mb.dat | tee "$out/curl.txt"
rm "$out/file"
curl --silent --output /dev/null --max-time 10 https://example.com || true
sleep 12
"$app" connections --json > "$out/connections.json"
address=$(cut -d ' ' -f 1 "$out/curl.txt")
got() { "$app" connections --json | jq --slurp --arg address "$address" 'map(select(.program == "curl" and .address == $address) | .received) | add // 0'; }
own=$(got)
echo "curl got $size bytes of content, whogoes says $own"
check "a download is counted to within 1 percent" "$(is "$own" -ge "$size" -a "$own" -le $((size / 100 * 101)))"

# URLSession and Safari are not reported by NetworkStatistics, so only nettop knows them.
"$RUNNER_TEMP/download" "$size" > "$out/session.txt" || true
cat "$out/session.txt"
osascript -e 'tell application "Safari" to open location "https://www.wikipedia.org"' || true
sleep 6
osascript -e 'tell application "Safari" to open location "https://www.apple.com"' || true
sleep 8
osascript -e 'tell application "Safari" to quit' || true
sleep 12
"$app" connections --json > "$out/connections.json"
from() { jq --slurp --arg transport "$1" 'map(select(.program == "download" and .transport == $transport) | .received) | add // 0' "$out/connections.json"; }
quic_content=$(cut -d ' ' -f 2 "$out/session.txt")
over_tcp=$(from tcp)
# The nettop of macOS 15 calls QUIC plain UDP.
over_quic=$(($(from quic) + $(from udp)))
echo "URLSession got $size bytes of content over TCP and $quic_content over QUIC, whogoes says $over_tcp and $over_quic"
check "a download by URLSession is counted to within 1 percent" "$(is "$over_tcp" -ge "$size" -a "$over_tcp" -le $((size / 100 * 101)))"
check "pages by URLSession over QUIC are counted to within 10 percent" "$(is "$quic_content" -gt 1000000 -a "$over_quic" -ge "$quic_content" -a "$over_quic" -le $((quic_content / 100 * 110 + 30000)))"
check "Safari is listed" "$(holds jq --slurp --exit-status 'any(((.program // "") + " " + (.path // "") + " " + (.via // "") | test("Safari|WebKit")) and .received > 10000)' "$out/connections.json")"
counted=$(($(traffic) - counted_before))
wired=$(($(wire) - wire_before))
echo "whogoes counted $counted bytes, the interface $wired"
check "the total is within 10 percent of the counters of the interface" "$(is "$counted" -ge $((wired / 100 * 90)) -a "$counted" -le $((wired / 100 * 102)))"
check "nothing was left unread" "$(is -z "$("$app" programs 2>&1 > /dev/null | grep 'could not be read' || true)")"

check "programs of the system are listed" "$(holds jq --slurp --exit-status 'any(.path == "/usr/sbin/mDNSResponder")' "$out/connections.json")"
check "curl is signed by Apple and has its path" "$(holds jq --slurp --exit-status 'any(.program == "curl" and .signer == "apple" and .path == "/usr/bin/curl")' "$out/connections.json")"
# As root it is a program of somebody else. It has to last longer than the pause between two looks.
own_address=$(ipconfig getifaddr en0)
python3 -c '
import socket, sys, time
server = socket.create_server((sys.argv[1], 8099))
guest, _ = server.accept()
guest.recv(4096)
guest.sendall(b"HTTP/1.0 200 OK\r\nContent-Length: 16000000\r\n\r\n")
for _ in range(16):
    guest.sendall(b"x" * 1000000)
    time.sleep(1)
time.sleep(12)' "$own_address" &
sleep 1
sudo curl --silent --output /dev/null --write-out '%{size_download}\n' "http://$own_address:8099/" | tee "$out/root.txt"
sleep 14
root=$("$app" connections --json | jq --slurp --arg address "$own_address" 'map(select(.program == "curl" and .address == $address) | .received) | add // 0')
echo "curl of root got $(cat "$out/root.txt") bytes, whogoes says $root"
check "a download of root is counted, without what came after the last look" "$(is "$root" -ge 9000000 -a "$root" -le 16500000)"
check "it opened no connection itself" "$(is -z "$(lsof -nP -a -i -p "$process" || true)")"

# Hundredths of a second of processor time of the application. The short looks of nettop come on top, 0.04 seconds each.
used() { ps -o time= -p "$process" | awk -F'[:.]' '{ print ($1 * 60 + $2) * 100 + $3 }' || echo 0; }
memory() { footprint "$process" 2> /dev/null | awk '/Footprint:/ { for (i = 1; i <= NF; i++) if ($i == "Footprint:") print int($(i + 1)) " " $(i + 2); exit }'; }
share() {
  local before after
  before=$(used)
  sleep 60
  after=$(used)
  awk -v used=$((after - before)) 'BEGIN { printf "%.1f\n", used / 60 }'
}
below() { awk -v a="$1" -v b="$2" 'BEGIN { exit !(a < b) }'; }

closed=$(share)
echo "closed: $closed percent of a core, $(memory)"
check "closed it needs less than 1 percent of a core" "$(holds below "$closed" 1)"

osascript -e 'tell application "System Events" to tell process "whogoes" to click menu bar item 1 of menu bar 2' > /dev/null || true
sleep 2
screencapture -x "$out/panel.png"
panel=$(share)
echo "panel: $panel percent of a core, $(memory)"
check "with the panel it needs less than 5 percent" "$(holds below "$panel" 5)"

open /Applications/whogoes.app
sleep 4
swiftc -swift-version 5 -suppress-warnings live/toolbar.swift -o "$RUNNER_TEMP/toolbar"
for look in light dark; do
  osascript -e "tell application \"System Events\" to tell appearance preferences to set dark mode to $(is $look = dark)" || true
  sleep 2
  for width in 720 1168 1600; do
    "$RUNNER_TEMP/toolbar" "$process" "$width" > "$out/toolbar.txt" || true
    sed "s/^/$look $width: /" "$out/toolbar.txt"
    check "nothing in the toolbar touches or is cut off, $look, $width wide" "$(holds grep -q '^fits' "$out/toolbar.txt")"
    screencapture -x "$out/window-$look-$width.png"
  done
done

quiet=$(share)
echo "window: $quiet percent of a core, $(memory)"
check "with the window open it needs less than 5 percent" "$(holds below "$quiet" 5)"

# Many short connections to this machine itself, by its own address, for as long as was asked.
python3 live/crowd.py "$((minutes * 60 + 60))" > "$out/crowd.txt" 2>&1 &
crowd=$!
sleep 45
first=$(memory)
middle=$first
open_share=$(share)
echo "window with a crowd: $open_share percent of a core, $first"
check "with a hundred new connections a second it needs less than 10 percent" "$(holds below "$open_share" 10)"
for ((minute = 2; minute < minutes; minute++)); do
  sleep 60
  now=$(memory)
  if [ "$minute" -le $((minutes / 2)) ]; then
    middle=$now
    sudo heap -s "$process" > "$out/heap-middle.txt" 2>&1 || true
  fi
  echo "minute $minute: $now"
done
last=$(memory)
sudo heap -s "$process" > "$out/heap-last.txt" 2>&1 || true
echo "memory from $first to $last after $minutes minutes"
# The first half is for caches. After it a steady growth is a leak, however small.
check "memory stays below 150 MB, and grows less than 3 MB in the second half" "$(awk -v a="$middle" -v b="$last" 'BEGIN { split(a, x); split(b, y); print (y[2] == "MB" && y[1] < 150 && y[1] - x[1] < 3) ? "true" : "false" }')"
kill "$crowd" 2> /dev/null || true
wait "$crowd" 2> /dev/null || true
cat "$out/crowd.txt"

"$app" watch --json > "$out/watch.json" 2> "$out/watch.err" &
watching=$!
sleep 9
for _ in 1 2 3 4 5; do curl --silent --output /dev/null --max-time 5 https://example.com || true; done
sleep 3
kill "$watching" || true
wait "$watching" || true
cat "$out/watch.err"
seen=$(jq --slurp 'map(select(.program == "curl") | .connections) | add // 0' "$out/watch.json")
check "each of five short connections is seen ($seen)" "$(is "$seen" -ge 5)"

kill -9 "$process"
sleep 12
check "nettop ends when the application was killed" "$(is -z "$(pgrep -x nettop || true)")"
kept=$("$app" programs --json | wc -l)
check "the history survived that ($kept programs)" "$(is "$kept" -gt 0)"
open /Applications/whogoes.app
sleep 6
osascript -e 'tell application "whogoes" to quit'
sleep 5
check "it quits when it is asked" "$(is -z "$(pgrep -x whogoes || true)")"
# A message about a program that was never seen. The history gets a day older for it.
defaults write io.github.umpty.whogoes tellAboutNew -bool true
sqlite3 "$HOME/Library/Application Support/Whogoes/history.sqlite" "UPDATE program SET first = first - 200000"
open /Applications/whogoes.app
sleep 8
screencapture -x "$out/question.png"
swiftc -swift-version 5 -suppress-warnings live/messages.swift -o "$RUNNER_TEMP/messages"
"$RUNNER_TEMP/messages" allow > "$out/question.txt" 2>&1 || true
cat "$out/question.txt"
sleep 3
# A program of our own: a copy of one of the system is not allowed to start on macOS 15.
cp "$RUNNER_TEMP/download" "$out/newcomer"
"$out/newcomer" 1000 > /dev/null 2>&1 &
for _ in $(seq 25); do
  sleep 1
  "$RUNNER_TEMP/messages" > "$out/message.txt" 2>&1 || true
  if grep -q newcomer "$out/message.txt"; then break; fi
done
screencapture -x "$out/message.png"
if grep -q whogoes "$out/question.txt"; then
  "$app" programs --search newcomer
  check "a message names the new program" "$(holds grep -q newcomer "$out/message.txt")"
else
  # Not every virtual Mac shows messages.
  echo "macOS did not ask, so the message was not tried"
fi
check "it still runs after asking and telling" "$(is -n "$(pgrep -x whogoes || true)")"
osascript -e 'tell application "whogoes" to quit' || true
sleep 4
check "it left nothing outside of the home" "$(is -z "$(sudo find /Library /etc /usr/local -iname '*whogoes*' 2> /dev/null || true)")"
exit "$((failures > 0))"
