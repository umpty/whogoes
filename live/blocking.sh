#!/usr/bin/env bash
set -uo pipefail

# Blocks on a Mac that is thrown away afterwards, and looks at the packets and not at what whogoes says about them.
# Then it does everything to the helper that could leave a Mac without a network.
if [ "${WHOGOES_MAY_BREAK_THE_NETWORK:-}" != yes ]; then
  echo "this changes the network, so it only runs in a virtual Mac or on a worker" >&2
  exit 2
fi

image=$1
out=$2
mkdir -p "$out"
sw_vers
csrutil status
tool=/Library/PrivilegedHelperTools/io.github.umpty.whogoes
label=system/io.github.umpty.whogoes
app=/Applications/whogoes.app/Contents/MacOS/whogoes
failures=0
check() {
  if [ "$2" = true ]; then echo "ok    $1"; else
    echo "FAIL  $1"
    failures=$((failures + 1))
  fi
}
is() { if [ "$@" ]; then echo true; else echo false; fi; }
holds() { if "$@" > /dev/null 2>&1; then echo true; else echo false; fi; }
fails() { if "$@" > /dev/null 2>&1; then echo false; else echo true; fi; }
# A name that was never asked for, so that no memory answers. sslip.io knows every name that has an address in it.
fresh=0
network() {
  fresh=$((fresh + 1))
  curl --silent --output /dev/null --max-time "${1:-10}" "http://n$(date +%s)x$fresh.1-1-1-1.sslip.io/"
}
# Seconds until the network answers again, at most 60.
back() {
  local start=$SECONDS
  until network 4; do [ $((SECONDS - start)) -ge 60 ] && break; done
  echo $((SECONDS - start))
}
helper() { pgrep -f "$tool run" | head -1; }
names() { pgrep -f "$tool resolve" | head -1; }
capture() { sudo tcpdump -n -i en0 -w "$out/$1.pcap" "$2" 2> /dev/null & sleep 2; }
packets() {
  sleep 2
  sudo pkill -INT tcpdump
  sleep 1
  tcpdump -n -r "$out/$1.pcap" 2> /dev/null | wc -l | tr -d ' '
}

# Whatever goes wrong, the network comes back.
(
  sleep 2400
  sudo launchctl bootout "$label"
  sudo pfctl -a com.apple/io.github.umpty.whogoes -F all
) > /dev/null 2>&1 &

mount=$(mktemp -d)
hdiutil attach -quiet -nobrowse -mountpoint "$mount" "$image"
cp -R "$mount/whogoes.app" /Applications/
check "the network works before" "$(holds network)"
sudo pfctl -s rules > "$out/pf-before.txt" 2> /dev/null
scutil --dns > "$out/dns-before.txt"
sudo /Applications/whogoes.app/Contents/MacOS/whogoes-helper install "$(id -u)" /Applications/whogoes.app
sleep 3
check "the helper runs" "$(is -n "$(helper)")"
"$app" status
check "without rules the network works" "$(holds network)"

echo "=== addresses"
capture address "host 8.8.4.4"
"$app" block 8.8.4.4
check "it says so after a try" "$(is $? = 0)"
check "a connection to it is refused" "$(fails curl --silent --output /dev/null --max-time 5 https://8.8.4.4)"
ping -c 2 -t 4 8.8.4.4 > /dev/null 2>&1
dig +time=2 +tries=1 @8.8.4.4 example.com > /dev/null 2>&1
check "not one packet went to it" "$(is "$(packets address)" = 0)"
check "a neighbour of it still answers" "$(holds curl --silent --output /dev/null --max-time 8 https://8.8.8.8)"
"$app" unblock 8.8.4.4 > /dev/null
check "taken back, it answers again" "$(holds curl --silent --output /dev/null --max-time 8 https://8.8.4.4)"
python3 -c '
import socket, time
s = socket.create_connection(("8.8.4.4", 443), 5)
open("/tmp/is-open", "w").close()
time.sleep(6)
s.settimeout(4)
try:
    s.sendall(b"x" * 300)
    print("open" if s.recv(10) else "ended")
except OSError as error:
    print("cut", error)' > "$out/open.txt" &
for _ in $(seq 100); do [ -e /tmp/is-open ] && break; sleep 0.1; done
"$app" block 8.8.4.4 --ports 443 --transport tcp > /dev/null
wait $! 2> /dev/null
check "a connection that was open is cut: $(cat "$out/open.txt")" "$(holds grep -q cut "$out/open.txt")"
check "another port of it is free" "$(holds dig +time=3 +tries=1 @8.8.4.4 example.com)"

echo "=== domains"
capture names "port 53 or port 853 or port 443"
"$app" block example.org
check "it says so after a try" "$(is $? = 0)"
check "the domain is gone" "$(fails curl --silent --output /dev/null --max-time 6 https://example.org)"
check "and what is below it" "$(fails curl --silent --output /dev/null --max-time 6 https://www.example.org)"
packets names > /dev/null
check "its name left this Mac nowhere" "$(is "$(tcpdump -n -A -r "$out/names.pcap" 2> /dev/null | grep -ciE 'example.?org')" = 0)"
check "everything else has a name" "$(holds network)"
check "macOS was not sent to another resolver past ours" "$(is "$(tcpdump -n -r "$out/names.pcap" 2> /dev/null | grep -c 'resolver.arpa')" = 0)"
"$app" allow www.example.org > /dev/null
check "a narrower rule lets a part through" "$(holds curl --silent --output /dev/null --max-time 8 https://www.example.org)"
scutil --dns | head -12

echo "=== a helper that dies"
sudo kill -9 "$(helper)"
seconds=$(back)
check "killed, the network is back after $seconds seconds" "$(is "$seconds" -le 5)"
sleep 12
check "it starts again" "$(is -n "$(helper)")"
"$app" status
check "and blocks again" "$(is $? = 0)"

echo "=== the part that answers names dies, and stands still"
sudo kill -9 "$(names)"
seconds=$(back)
check "killed, the network is back after $seconds seconds" "$(is "$seconds" -le 5)"
sleep 8
check "and it blocks again" "$(fails curl --silent --output /dev/null --max-time 6 https://example.org)"
sudo kill -STOP "$(names)"
seconds=$(back)
check "stopped, the network is back after $seconds seconds" "$(is "$seconds" -le 10)"
sleep 8
"$app" status
check "and a new one blocks again" "$(is $? = 0)"

echo "=== a helper that stands still"
sudo kill -STOP "$(helper)"
sleep 1
seconds=$(back)
check "stopped, the network is back after $seconds seconds" "$(is "$seconds" -le 5)"
check "and it still blocks" "$(fails curl --silent --output /dev/null --max-time 6 https://example.org)"
timeout=$SECONDS
"$app" off > "$out/off.txt" 2>&1
echo "whogoes off said after $((SECONDS - timeout)) seconds: $(cat "$out/off.txt")"
sudo "$tool" off
check "the command turns off a helper that stands still" "$(is $? = 0)"
check "and the network works" "$(holds network)"
check "and nothing is blocked" "$(holds curl --silent --output /dev/null --max-time 8 https://example.org)"

echo "=== a helper that dies again and again"
"$app" on > /dev/null
for _ in 1 2 3 4; do
  sudo kill -9 "$(helper)" 2> /dev/null
  sleep 8
done
"$app" status > "$out/given-up.txt" 2>&1
cat "$out/given-up.txt"
check "it gives up and is off" "$(holds grep -q '^Off' "$out/given-up.txt")"
check "and the network works" "$(holds network)"

echo "=== lists"
"$app" on > /dev/null
printf 'com\norg\n0.0.0.0/0\n::/0\n127.0.0.1\n9.9.9.9 dns\n<html>\n' > "$out/broken.txt"
check "a broken list is refused" "$(fails "$app" blocklist "$out/broken.txt")"
check "and the network works" "$(holds network)"
python3 -c 'print("\n".join(f"{11 + n // 65536}.{n // 256 % 256}.{n % 256}.1" for n in range(120000)))' > "$out/long.txt"
check "a list that is too long is refused" "$(fails "$app" blocklist "$out/long.txt")"
check "and the rules before it still count" "$(holds "$app" status)"
(python3 -c 'print("\n".join(f"0.0.0.0 host{n}.ads.example" for n in range(200000)))'; echo "0.0.0.0 iana.org.example"; echo "0.0.0.0 example.net") > "$out/list.txt"
before=$SECONDS
"$app" blocklist "$out/list.txt"
echo "200,002 domains took $((SECONDS - before)) seconds"
check "a long list blocks" "$(fails curl --silent --output /dev/null --max-time 6 https://example.net)"
check "and leaves the rest" "$(holds network)"
echo "memory of the helper: $(sudo footprint "$(helper)" 2> /dev/null | grep -m 1 -oE 'Footprint: [0-9.]+ [KMG]B')"

echo "=== an update"
(for _ in $(seq 40); do network 4 && echo yes || echo no; sleep 0.3; done) > "$out/update.txt" &
watching=$!
sleep 2
rm -rf /Applications/whogoes.app
cp -R "$mount/whogoes.app" /Applications/
sudo /Applications/whogoes.app/Contents/MacOS/whogoes-helper install "$(id -u)" /Applications/whogoes.app
wait "$watching"
echo "during the update the network failed $(grep -c no "$out/update.txt") times of $(wc -l < "$out/update.txt")"
check "an update does not take the network away for longer than a moment" "$(is "$(grep -c no "$out/update.txt")" -le 2)"
"$app" status
check "and the rules count afterwards" "$(is $? = 0)"

echo "=== another firewall"
echo "block return quick inet proto tcp from any to 8.8.8.8 port 443" | sudo pfctl -a com.apple/zz-other -f - 2> /dev/null
check "what another one closed stays closed" "$(fails curl --silent --output /dev/null --max-time 5 https://8.8.8.8)"
sudo pfctl -a com.apple/zz-other -F all 2> /dev/null

echo "=== removal"
rm -rf /Applications/whogoes.app
sleep 660
check "without the application the helper removes itself" "$(is -z "$(helper)" -a ! -e "$tool")"
check "and the network works" "$(holds network)"
check "and nothing is blocked" "$(holds curl --silent --output /dev/null --max-time 8 https://example.org)"
cp -R "$mount/whogoes.app" /Applications/
sudo /Applications/whogoes.app/Contents/MacOS/whogoes-helper install "$(id -u)" /Applications/whogoes.app
sleep 3
"$app" block 8.8.4.4 > /dev/null
"$app" block example.org > /dev/null
sudo "$tool" remove
check "removed by hand" "$(is $? = 0)"
check "the network works" "$(holds network)"
check "nothing is blocked" "$(holds curl --silent --output /dev/null --max-time 8 https://8.8.4.4)"
sudo pfctl -s rules 2> /dev/null | diff - "$out/pf-before.txt" > /dev/null
check "the main rules of the packet filter are as before" "$(is $? = 0)"
check "the packet filter is off again" "$(holds sh -c 'sudo pfctl -s info 2> /dev/null | grep -q Disabled')"
scutil --dns | diff - "$out/dns-before.txt" > /dev/null
check "the settings for names are as before" "$(is $? = 0)"
check "no file is left" "$(is -z "$(sudo find /Library /var/run /etc -iname '*umpty.whogoes*' 2> /dev/null)")"
exit "$((failures > 0))"
