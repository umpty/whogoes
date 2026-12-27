# Brief

| Field | Value |
|---|---|
| Size | product |
| Blueprint | [desktop-app.md](https://github.com/umpty/handbook/blob/main/blueprints/desktop-app.md), and [security-tool.md](https://github.com/umpty/handbook/blob/main/blueprints/security-tool.md) for what it may claim |
| Stack | swift |
| Owner | ssl |

## Problem

A Mac does not tell which program talks to whom. The tools that do are paid and closed, or need an entitlement from Apple that a free project without a membership does not get.

## Users

People who want to know, and decide, what leaves their Mac. They use it all day, look now and then, and want to be left alone the rest of the time.

## Prior art

| Tool | Used or read | Gets right | Gets wrong | We take |
|---|---|---|---|---|
| Little Snitch 7 | Read, its manual | Asks per program, profiles by network, rule groups, blocklists, a year of history, a command | Closed, paid for each major version | The set of functions people use every day |
| LuLu (GPL) | Read, its documentation | Free, knows programs by their signature | No history, few kinds of rules. No copy of its code can be used here | Nothing |
| PureFence 0.2 (MIT) | Read, its documentation | Monitor and blocklists without an entitlement | No filter per program | Nothing |
| nettop, lsof | Used | Part of macOS | A table that moves, no history, no signatures | `nettop` as a source |

## What makes this one worth using

1. It shows every program, also those of the system, with amounts and history, without an administrator, a permission or an extension.
2. It is exact about what it does not know. An unknown amount is unknown, not zero, and nothing is called blocked that can get through.
3. Programs are known by a signature that was checked, not by their name.
4. Free, open, without an account and without a connection of its own.

## Stack

Swift, because it runs on macOS only and builds on its frameworks ([stack.md](https://github.com/umpty/handbook/blob/main/stack.md), step 1).

## Scope

In [roadmap.md](roadmap.md).

## Non goals

- A question before the first connection of a program, for all programs. macOS allows that only with an entitlement of Apple.
- A world map, sounds, an account, statistics about users.

## Updates

As a disk image with every release. The application does not look for one. The history and the preferences stay where they are, see [architecture.md](architecture.md#data).

## Budgets

In [architecture.md](architecture.md#constraints).

## Entry points

In [architecture.md](architecture.md#threats).

## Deviations

- **No Xcode project.** Swift Package Manager builds the program, and `make bundle` puts it into an application. There is no store to satisfy, no real identity to sign with and no asset that needs Xcode.
- **No App Sandbox.** It does not allow to start `nettop` or to look at other processes.
- **Coverage of 80 percent** instead of 90. See [CONTRIBUTING.md](../CONTRIBUTING.md#deviations).

## Done

- The live tests pass on macOS 15, 26 and 27 with the packaged application.
- A Mac without internet because of whogoes is impossible in every case that was thought of: a crash, an update, a removal, a broken list. Each has a test on a worker.
- What is called blocked sends no packet, shown by a capture and not by the own log.
- A person used it for a week in place of another program.
