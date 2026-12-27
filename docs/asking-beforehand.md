# Asking beforehand

whogoes shows connections and does not ask before the first one. This page keeps what was tried towards that, so that it does not have to be found again. Nothing of it is in the program.

## What was tried

On workers of GitHub with macOS 26.7.3 and 27.0.1, as root, with System Integrity Protection off, which is how these workers come. It has to be repeated with the protection on.

The packet filter of macOS can send a connection somewhere else before any packet leaves the Mac. Below the anchor `com.apple/*`, which the main rules of macOS already call, these two lines were loaded:

```
rdr pass on lo0 inet proto tcp from any to any port 443 -> 127.0.0.1 port 9191
pass out quick on en0 route-to (lo0 127.0.0.1) inet proto tcp from <own address> to any port 443 user { 501 }
```

A small program listened on port 9191. `curl https://example.com` then arrived there:

- The port it came from led to the process, with `lsof`: the program is known before anything is sent.
- The first bytes were the greeting of TLS with `example.com` in it: the name is known as well.
- After `pfctl -a <anchor> -F all` the network worked as before.

So a program of ours can hold a TCP connection, ask, and then pass it on or close it. No entitlement is needed for it.

## What has to be proven first

1. The network comes back at once when the helper dies, when it hangs without dying, when it is updated and when it is removed. The rules must not outlive the one that answers.
2. The same after sleep, after a change of network, and with a VPN that comes and goes.
3. Which address a connection was really for. `DIOCNATLOOK` tells it, and was not tried yet.
4. The speed for one large and for many small connections, compared with none of this.
5. QUIC and other UDP get past it. Either they are blocked on port 443, after which programs fall back to TCP, or they are said to be unasked. That needs a measurement.
6. The own connections of the helper, which must not come back to it.
7. Two filters at once.

The line with `pass out quick` ends the evaluation of all later rules. Another firewall that uses `pf` may lose its say, so that has to be looked at too.
