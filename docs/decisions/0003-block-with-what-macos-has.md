# 3. Block with what macOS has

Status: accepted

## Context

Without a developer membership there is no Network Extension. Tried in a virtual Mac with macOS 27.3 and System Integrity Protection on, and on workers with macOS 26.7 and 27.0:

- `pf` takes rules below the anchor `com.apple/*`, which the main rules of macOS already call. Nothing of the main rules has to change. A blocked address got no packet, also over a connection that was open before.
- `SCDynamicStore` takes settings for DNS that belong to a session. macOS removes them when the process ends, also after signal 9.
- `/etc/resolver` works for single domains, and stays behind when a program dies.
- `sandbox-exec` starts a program without network. Applications of macOS end with a trap in it, and what such a program opens has the network again.

The worst fault is a Mac without internet.

## Decision

Addresses, networks and ports go to `pf`, in an anchor of our own. No rule ever passes a packet, because that would open what another firewall closed. Exceptions are holes in the tables of what is blocked.

Domains go to a resolver of our own on this Mac, with settings that belong to a session. Blocked names do not exist for a minute. Everything else goes to the resolvers of the network.

Two processes share the work. One answers names. The other holds the settings, asks the first one every second, and takes the settings away when it is silent twice. When the second one dies, macOS takes the settings away. When it stands still, the first one goes on answering.

A helper that ends early three times in a row starts switched off. A list can never block a whole top level domain, a private network or anything wider than /8, and 90,000 networks are the most.

What is called blocked was tried. The filter always blocks one address that nobody has, and the resolver alone knows one name.

## Consequences

Rules count for the whole Mac. A program with its own encrypted DNS gets past the names. The rules of `pf` stay for as long as the Mac runs when the helper is killed and cannot start again. They only block what the user blocked.
