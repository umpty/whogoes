<img src=".github/logo.svg" width="72" height="72" alt="">

# whogoes

Shows which programs on your Mac connect to where, how much they send and receive, and since when.

Not released yet.

## Install and update

Needs macOS 15 or newer. Open the disk image and drag Whogoes to Applications. To update, quit Whogoes first and do the same.

The application is not signed with an Apple certificate. When the disk image was downloaded with a browser, macOS refuses the first start: open System Settings, Privacy & Security, and click Open Anyway.

It needs no administrator and no permission.

## Usage

Whogoes sits in the menu bar. Click it for the busiest programs of today. Open whogoes shows all of them, with everybody they talked to:

- Choose a program on the left to see only its connections.
- Search for a program, a path, an address or a port. Several words all have to match.
- Today, 7 Days, 30 Days and All choose the time. The columns sort.
- A triangle means that no developer known to Apple signed the program.
- Via names the other program that has a part in it: the terminal that started a command, or the service of macOS that loads the pages of an application.

| Keys | |
|---|---|
| ⌘F | Search |
| ⌘C | Copy the addresses of the chosen rows |
| ⌘0 | Connections |
| ⌘, | Settings |

### Command line

```sh
alias whogoes=/Applications/Whogoes.app/Contents/MacOS/whogoes
whogoes programs --since 7d
whogoes connections --search "curl 443"
whogoes watch
```

`programs` and `connections` read the history. `watch` shows connections as they are made, also without the application. `--json` writes one object per line. Exit codes: 0 success, 1 failure, 2 wrong usage.

### What it sees and what it does not

- It does not block anything yet. It shows.
- Connections of your own programs are seen at once and counted to the last byte, also when they last a moment.
- Programs of the system and of other users are read every five seconds from `nettop`, a part of macOS. A connection of theirs that is shorter can be missed, and what it carried after the last look is not counted.
- Addresses, not names. macOS does not tell which name a program asked for.
- A program that sends to many addresses from one socket, as DNS does, is shown with an unknown address.
- An amount that macOS does not tell is shown as unknown, not as zero.
- Amounts are what whogoes counted while it ran. What stays inside this Mac is left out.
- A program that belongs to an application counts as that application.

## Configuration

Settings has: open at login, the speed in the menu bar, how long the history is kept (30 days, 90 days or a year), and a button that deletes it.

The history lies in `~/Library/Application Support/Whogoes`, readable by you only. Time Machine leaves it out. Whogoes itself never opens a connection.

## Development

```sh
make check
make bundle
```

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
