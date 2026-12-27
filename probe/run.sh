#!/usr/bin/env bash
[ "${GITHUB_ACTIONS:-}" = true ] || exit 2
sw_vers; csrutil status; sysctl net.statistics_privcheck; codesign -d --entitlements - /usr/bin/nettop 2>&1 | grep Key
try() { echo "=== $*"; ( "$@" > out.txt 2> err.txt < /dev/null & p=$!; sleep 12; kill -0 $p 2>/dev/null && { echo "still runs"; kill $p; } || { wait $p; echo "ended with $?"; } ) 2>/dev/null; echo "lines $(wc -l < out.txt), heads $(grep -c '^,' out.txt)"; head -4 out.txt; head -3 err.txt; }
try nettop -L 0 -s 5 -n -x -c -J bytes_in,bytes_out,interface,state
try nettop -L 0 -s 5 -n -x -J bytes_in,bytes_out,interface,state
try nettop -L 0 -s 5 -n -x -c
try nettop -L 1 -n -x -c -J bytes_in,bytes_out
try nettop -L 2 -s 2 -x
try nettop -l 2 -s 2 -n -x
echo "=== with a terminal"; script -q t.txt nettop -L 2 -s 2 -n -x -J bytes_in,bytes_out > /dev/null; head -4 t.txt
echo "=== with the input left open"; ( sleep 12 | nettop -L 0 -s 5 -n -x -c -J bytes_in,bytes_out > out.txt 2>&1 ); wc -l < out.txt; head -3 out.txt
echo "=== as root"; sudo nettop -L 1 -n -x -c -J bytes_in,bytes_out < /dev/null | head -5
nettop -h 2>&1 | grep -E '^-[cLsJ]'
echo "=== sshd, launchd and others by lsof"; sudo lsof -nP -iTCP -sTCP:ESTABLISHED | awk '{print $1,$3}' | sort | uniq -c | head
for a in /Applications/*.app; do echo "$(basename "$a") | $(codesign -dvv "$a" 2>&1 | grep -E '^(Authority|TeamId|Signature)' | head -2 | tr '\n' ' ')"; done | head -20
for c in gh node python3 brew bash; do f=$(which $c); echo "$c | $f | $(codesign -dvv "$(realpath "$f")" 2>&1 | grep -E '^(Authority|TeamId|Signature|CodeDirectory)' | cut -c1-90 | tr '\n' ' ')"; done
exit 0
