# Architecture

## Context

whogoes is a menu bar application. It talks to:

- the part of macOS that counts what sockets carry, through the framework NetworkStatistics and the program `nettop`, see [decision 2](decisions/0002-read-connections-without-rights.md);
- the kernel for the file of a process, and the Security framework for the signature of that file;
- its own folder in the library of the user.

It opens no network connection. The live test looks for one. Only when the user switched on names of addresses, the resolver of macOS asks for them.

## Components

| Component | Responsible for | May depend on |
|---|---|---|
| `WhogoesCore` | Values and rules: addresses and networks, programs, the reader of `nettop`, and the ledger that turns counters into what was added. No system calls | Foundation for dates |
| `WhogoesStorage` | The history in SQLite | `WhogoesCore` |
| `WhogoesSystem` | `Watcher`, which joins both sources, and the look at processes and signatures. Behind the protocol `Watching` | `WhogoesCore` |
| `WhogoesGuard` | Everything that blocks: the filter, the resolver, the settings, what is kept, and the channel to the helper | `WhogoesCore` |
| `WhogoesHelper` | The helper: it installs, runs, turns off and removes what is in `WhogoesGuard` | `WhogoesCore`, `WhogoesGuard` |
| `WhogoesInterface` | `Monitor`, which owns what is shown, and the views | `WhogoesCore`, `WhogoesStorage` |
| `WhogoesApp` | The menu bar, the windows and the command line, in one program | All |

A filter per program would be another source behind `Watching`. The ledger, the history and the interface do not know where a sighting comes from.

## Concurrency

The main actor owns what is shown. `Watcher` and `History` are actors. The framework calls back on a queue that it asks for, and `nettop` writes into a pipe: both only hand values to a stream that `Watcher` reads. SQLite is used by one actor and blocks nobody else.

## Data

| What | Where | Format |
|---|---|---|
| History | `~/Library/Application Support/Whogoes/history.sqlite` | SQLite with `user_version` 3. One row for each program, for each peer of it, and for each peer and quarter of an hour |
| Owners | `owners.xz` in the application, from `data` | A table of networks with their owners, packed by `tools/owners.py`. The names stand beside each peer in the history, so that a search finds them |
| Preferences | The defaults of `io.github.umpty.whogoes` | One key each. One that cannot be read falls back alone |

A history of a newer version is refused and left alone. One that is damaged gets another name, and a new one begins.

## Flows

**A connection.** The framework tells about a new socket. The path of the process and of the one that started it are read in the same moment, because a command can be gone a few milliseconds later. The path becomes a program: the outermost application that holds it, with its signature checked. The peer is the other side, or our own port when somebody comes in, which is so when a socket of the same port is listening.

**An amount.** Counters of a socket only grow. The ledger keeps the last one and passes on the difference. A socket that was there before whogoes counts from the first look on. Every second while something is shown, and every ten seconds otherwise, what was added is written to the history. What cannot be written waits for the next time.

**A program of the system.** `nettop` runs for a moment every five seconds, or every ten while nothing is shown. A run that fails, or takes longer than 15 seconds, is not believed.

**A signer.** The file is checked in all its architectures. What the kernel found when it started the process counts when the file is gone or half replaced, as during an update. An answer that can be about such a moment is asked again after 30 seconds. When a program with a proven signer is followed by one of somebody else in the same place, the new one is marked.

**What is shown.** Only what is on the screen is read from the history, at most once a second, and less often when that takes long. Rows keep their order while the pointer is on them.

## Threats

| Asset | Entry point | Trust boundary | Threat | Defence |
|---|---|---|---|---|
| What the user does all day | The history | Other users of the Mac | Reading it | Folder and files for the owner only, not in Time Machine, a limit in time, deleting overwrites |
| The truth of the list | The name of a program | Any program chooses its own | A copy under a known name | A program is known by its checked signature, and by its path when it has none. The path and the signer are shown |
| The truth of the list | A helper that works for another program | Any program can start another | The wrong program is shown | The one that is responsible is named under Via |
| The reader | Names and paths in the terminal and the window | Any program | Control characters that move the cursor or turn the text around | They are replaced in one place |
| The reader | A name that was looked up | Whoever owns the address | A name that belongs to somebody else | It has a sign and the address beside it, and only what is a name in DNS is taken |
| The network of this Mac | The socket of the helper | Every program of this Mac | Rules from somebody else | The kernel says who asks before a byte is read. Only the user who installed it and the administrator are heard |
| The network of this Mac | A list of others | Whoever makes the list | A list that takes the network away | Read with suspicion: nothing wide, nothing private, no top level domain. An empty or too long one changes nothing |
| Names | Answers to questions | The network | A forged answer | A port and a number for each question, and the question has to come back in the answer |
| The application | Output of `nettop` | A new version of macOS, names of programs | Lines that make it fail or lie | Read by column names. What cannot be read is unknown. A test with random lines |

Out of scope: a program that runs as the same user, which can read the history and change the rules, or as root, which can hide.

## Constraints

macOS 15, 26 and 27, on Apple silicon and Intel. The live tests run on Apple silicon.

| Budget | Target | Measured by |
|---|---|---|
| Processor with everything closed, with `nettop` | under 1 percent of a core | `live/monitor.sh` |
| Processor with the panel or the window open, and with a crowd of connections | under 5 percent of a core | `live/monitor.sh` |
| Memory after 35 minutes with the window open and a hundred new connections a second | under 150 MB, and less than 15 MB more than at the start | `live/monitor.sh`, and `WHOGOES_SOAK=36 swift test --filter SoakTests` without a screen |
| Difference to a download of 20 MB | under 1 percent, which is what headers take | `live/monitor.sh` |
| Disk image | under 6 MB | `make bundle` |

## Design tokens

`Sources/WhogoesInterface/Theme.swift`. All other colours and controls are those of the system.
