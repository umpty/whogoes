# 2. Read connections without rights

Status: accepted

## Context

There is no Apple developer membership, so there is no Network Extension. macOS has two other places that know which program has which connection, and both were tried on macOS 27.2:

- The private framework NetworkStatistics tells about each socket as soon as it exists, with its counters, and tells when it closes. Without an entitlement it does so only for processes of the same user.
- `/usr/bin/nettop` has that entitlement and shows every process, also to a user without administrator rights. It looks at intervals. In its default mode it took 35 percent of a slow core with a sample every five seconds, and with `-c` less than 1 percent. It writes the same on macOS 15.8, 26.7, 27.0 and 27.2.

The framework also keeps the name of the host with a connection, as `domainName` of `NWStatsConnSnapshot`. Its manager refuses to start with "not permitted" without the entitlement, whatever is asked of it. So the name a program asked for cannot be had this way.

`lsof` and `proc_pidfdinfo` have to be asked again and again, know no amounts and miss short connections.

## Decision

The framework for the programs of the user, `nettop -c` for all others. The framework is loaded at run time, and every function is looked up. When one is missing, `nettop` tells about all programs. When `nettop` does not answer, the interface says that programs of the system are unknown.

Each look is a run of its own, `nettop -L 1`, of about 0.04 seconds of processor time. A run that goes on holds back what it writes to a pipe until a block is full. On a quiet Mac that took longer than a minute, and every value was late.

`nettop` is read by the names of its columns. A line or a number that cannot be read is unknown, never zero.

## Consequences

Watching needs no administrator, no permission and no helper. A new version of macOS can change both sources, so the live tests compare the amounts with real downloads on each version. An application in the App Store could not do this.
