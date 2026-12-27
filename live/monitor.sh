#!/usr/bin/env bash
set -euo pipefail

# Installs the disk image on a worker of GitHub, uses it without any right, and compares it with what really happened.
if [ "${GITHUB_ACTIONS:-}" != true ]; then
  echo "live tests install the application, so they only run on a worker of GitHub" >&2
  exit 2
fi

image=$1
out=$2
mkdir -p "$out"
sw_vers
failures=0
check() {
  if [ "$2" = true ]; then echo "ok    $1"; else
    echo "FAIL  $1"
    failures=$((failures + 1))
  fi
}
holds() { if "$@" > /dev/null 2>&1; then echo true; else echo false; fi; }

mount=$(mktemp -d)
hdiutil attach -quiet -nobrowse -mountpoint "$mount" "$image"
cp -R "$mount/Whogoes.app" /Applications/
hdiutil detach -quiet "$mount"
codesign --verify --strict /Applications/Whogoes.app
app=/Applications/Whogoes.app/Contents/MacOS/whogoes

find /Library /etc /usr/local -newer "$image" 2> /dev/null | sort > "$out/before.txt" || true
began=$(date +%s)
open /Applications/Whogoes.app
sleep 12
size=20000000
curl --silent --fail --output "$out/file" --write-out '%{remote_ip} %{size_download} %{size_header}\n' \
  "https://speed.cloudflare.com/__down?bytes=$size" | tee "$out/curl.txt"
rm "$out/file"
curl --silent --output /dev/null --max-time 10 https://example.com || true
dscacheutil -q host -a name "whogoes-$began.example.com" > /dev/null || true
sudo sntp -t 5 time.apple.com > /dev/null || true
sudo curl --silent --output "$out/root" --write-out '%{remote_ip}\n' --limit-rate 1M \
  "https://speed.cloudflare.com/__down?bytes=12000000" | tee "$out/root.txt"
sudo rm "$out/root"
sleep 22

"$app" programs > "$out/programs.txt"
"$app" connections --json > "$out/connections.json"
cat "$out/programs.txt"
address=$(cut -d ' ' -f 1 "$out/curl.txt")
own=$(jq --slurp --arg address "$address" 'map(select(.program == "curl" and .address == $address) | .received) | add // 0' "$out/connections.json")
echo "curl got $size bytes of content, whogoes says $own, of which root had up to 12000000"
check "a download is counted to within 3 percent" "$([ "$own" -ge $((size)) ] && [ "$own" -le $(((size + 12000000) * 103 / 100)) ] && echo true || echo false)"
check "curl is signed by Apple and has its path" "$(holds jq --slurp --exit-status 'any(.program == "curl" and .signer == "apple" and .path == "/usr/bin/curl")' "$out/connections.json")"
check "programs of the system are seen" "$(holds jq --slurp --exit-status 'map(select(.path // "" | startswith("/usr/") or startswith("/System/"))) | map(.program) - ["curl"] | length > 0' "$out/connections.json")"
root=$(jq --slurp 'map(select(.program == "curl") | .received) | add // 0' "$out/connections.json")
check "a download of root is counted as well" "$([ "$root" -ge $((size + 6000000)) ] && echo true || echo false)"
check "nothing is reported as unseen" "$([ "$(jq --slurp 'map(select(.incomplete)) | length' "$out/connections.json")" = 0 ] && echo true || echo false)"

process=$(pgrep -x whogoes)
check "it opened no connection itself" "$([ -z "$(lsof -nP -a -i -p "$process" || true)" ] && echo true || echo false)"
seconds() { ps -o time= -p "$1" | awk -F'[:.]' '{ print ($1 * 60 + $2) * 100 + $3 }'; }
helper=$(pgrep -x nettop)
before=$(($(seconds "$process") + $(seconds "$helper")))
sleep 60
after=$(($(seconds "$process") + $(seconds "$helper")))
echo "processor in 60 quiet seconds: $((after - before)) hundredths of a second, with nettop"
check "it needs less than 1 percent of a processor" "$([ $((after - before)) -lt 60 ] && echo true || echo false)"
echo "memory: $(footprint "$process" 2> /dev/null | grep -m 1 Footprint || ps -o rss= -p "$process")"

"$app" watch --json > "$out/watch.json" 2> "$out/watch.err" &
watching=$!
sleep 9
for _ in 1 2 3 4 5; do curl --silent --output /dev/null --max-time 5 https://example.com || true; done
sleep 3
kill "$watching" || true
wait "$watching" || true
cat "$out/watch.err"
seen=$(jq --slurp 'map(select(.program == "curl")) | length' "$out/watch.json")
check "each of five short connections is seen ($seen)" "$([ "$seen" -ge 5 ] && echo true || echo false)"

osascript -e 'tell application "Whogoes" to reopen' || true
sleep 5
screencapture -x "$out/window.png" || true

kill -9 "$process"
sleep 12
check "nettop ends when the application was killed" "$([ -z "$(pgrep -x nettop)" ] && echo true || echo false)"
kept=$("$app" programs --json | wc -l)
check "the history survived that ($kept programs)" "$([ "$kept" -gt 0 ] && echo true || echo false)"

open /Applications/Whogoes.app
sleep 6
osascript -e 'tell application "Whogoes" to quit'
sleep 5
check "it quits when it is asked" "$([ -z "$(pgrep -x whogoes)" ] && echo true || echo false)"
find /Library /etc /usr/local -newer "$image" 2> /dev/null | sort > "$out/after.txt" || true
grep -i whogoes "$out/after.txt" && check "it left something outside of the home" false
exit "$((failures > 0))"
