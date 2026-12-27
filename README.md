<img src=".github/logo.svg" width="72" height="72" alt="">

# whogoes

Shows which programs on your Mac connect to where, how much they send and receive, and since when.

Not released yet.

## Install and update

Needs macOS 15 or newer. Open the disk image and drag whogoes to Applications. To update, quit whogoes first and do the same.

The application is not signed with an Apple certificate. When the disk image was downloaded with a browser, macOS refuses the first start: open System Settings, Privacy & Security, and click Open Anyway.

It needs no administrator and no permission.

## Usage

whogoes sits in the menu bar. Click it for the busiest programs of today. Open whogoes shows all of them, with everybody they talked to:

- Choose a program on the left to see only its connections.
- Search for a program, a path, an address or a port. Several words all have to match.
- Today, 7 Days, 30 Days and All choose the time. The columns sort.
- Via names the other program that has a part in it: the terminal that started a command, the interpreter of a script, or the service of macOS that loads the pages of an application.

Above the connections of a program stands who signed it:

| | |
|---|---|
| Apple, App Store, or the name of a company | The signature was checked, and leads to Apple |
| Homebrew | It lies where Homebrew puts programs and has a receipt. That is a place and no proof |
| Not signed | Nobody that can be checked, as with own programs and scripts |
| Signature unknown | It could not be read, because the program or its file was gone |

A triangle means that something is wrong: the program was changed after it was signed, or another one signs what is now in the same place. Whether Apple withdrew a certificate is not asked, because that would need the network.

| Keys | |
|---|---|
| ⌘F | Search |
| ⌘C | Copy the addresses of the chosen rows |
| ⌘0 | Connections |
| ⌘, | Settings |

### Command line

```sh
alias whogoes=/Applications/whogoes.app/Contents/MacOS/whogoes
whogoes programs --since 7d
whogoes connections --search "curl 443"
whogoes watch
```

`programs` and `connections` read the history. `watch` shows connections as they are made, also without the application. `--json` writes one object per line. Exit codes: 0 success, 1 failure, 2 wrong usage.

### Blocking

Blocking needs a helper that runs as the administrator. Without it whogoes only shows.

```sh
sudo /Applications/whogoes.app/Contents/MacOS/whogoes-helper install "$(id -u)" /Applications/whogoes.app
whogoes block 203.0.113.0/24
whogoes block 203.0.113.7 --ports 6881-6889 --transport udp --for 2h
whogoes block example.com
whogoes allow www.example.com
whogoes blocklist hosts.txt
whogoes rules
whogoes unblock example.com
whogoes status
```

A rule counts for the whole Mac. The narrowest rule decides, and of two that are as narrow the one that blocks. A rule of yours always counts more than a list. `status` tries to reach something that is always blocked, and says what came of it.

**It does not ask before the first connection of a program, and it cannot block a program or a domain for one program only.** macOS allows that only with an entitlement of Apple. What else gets past it:

- A program that brings its own encrypted DNS does not ask this Mac for names, so a blocked domain does not stop it. Its address does.
- An address that a program knew before its domain was blocked can still be used, unless the address is blocked too.
- Until the helper has started after a restart of the Mac, nothing is blocked.
- Another program that takes over the packet filter or the settings for names. `status` notices that.

**One switch turns everything off:** `whogoes off`. When the helper does not answer, or the application does not start:

```sh
sudo /Library/PrivilegedHelperTools/io.github.umpty.whogoes off
```

`remove` in place of `off` takes the helper away, and its rules with it. When the application is gone for ten minutes the helper removes itself.

### What it sees and what it does not

- Connections of your own programs are seen at once and counted to the last byte, also when they last a moment.
- Programs of the system and of other users are looked at with `nettop`, a part of macOS: every five seconds while whogoes is open, every ten seconds otherwise. A connection of theirs that is shorter can be missed, and what it carried after the last look is not counted.
- Addresses, not names. macOS keeps the name that a program asked for and tells it only to its own programs. Beside each address stands its owner and the country where that is registered, from a table in the application. The machine can stand somewhere else.
- A program that sends to many addresses from one socket, as DNS does, is shown with an unknown address.
- An amount that macOS does not tell is shown as unknown, not as zero.
- Amounts are what whogoes counted while it ran. What stays inside this Mac is left out.
- A program that belongs to an application counts as that application, unless somebody else signed it. A script counts as itself, when its file can be found.
- The speed is the mean of the last five seconds. The window shows the last 2,000 connections and says how many there are. A search and the command find all of them.

## Configuration

Settings has: open at login, the speed in the menu bar, names of addresses, how long the history is kept (30 days, 90 days or a year), and a button that deletes it.

The history lies in `~/Library/Application Support/Whogoes`, readable by you only. Time Machine leaves it out.

whogoes itself opens no connection, with one exception that is off until you switch it on: Look Up Names of Addresses asks the resolver of your Mac for the name of each address on the internet while the window is open. Your resolver then sees these questions. A name that was found this way has a magnifying glass. It says what the owner of the address wrote down, which is often not the name that the program asked for. Switched off again, the names are deleted.

## Development

```sh
make check
make bundle
```

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE). The table of owners in `data` comes from [iptoasn.com](https://iptoasn.com), which put it in the public domain under the [PDDL](https://opendatacommons.org/licenses/pddl/1-0/).
