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
| Apple, App Store, or the name of a company | The signature of the code that runs was checked, and leads to Apple |
| Homebrew | It lies where Homebrew puts programs and has a receipt. That is a place and no proof |
| Not signed | Nobody that can be checked, as with own programs and scripts |
| Signature unknown | It could not be proven for the code that runs: the file was gone or changed, or macOS did not confirm it. It never takes the place of a signer that was proven before, and stands in a row of its own |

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

### What it sees and what it does not

- It shows. It blocks nothing and asks nothing.
- Connections of your own programs that use plain sockets are seen at once and counted to the last byte, also when they last a moment.
- Safari, programs that use URLSession, programs of the system and of other users are looked at with `nettop`, a part of macOS: every five seconds while whogoes is open, every ten seconds otherwise. A connection of theirs that is shorter can be missed, and what it carried after the last look is not counted. QUIC is read as well.
- A connection is only left out of `nettop` when the other source knows the same one, by transport and both ends.
- What `nettop` told and could not be understood is counted: the window shows "connections unreadable", the command line writes a line to standard error.
- Owners come from a table of the day that Settings shows. Where one IPv6 network of a /64 has several owners, none is named.
- Addresses, not names. macOS keeps the name that a program asked for and tells it only to its own programs. Beside each address stands its owner and the country where that is registered, from a table in the application. The machine can stand somewhere else.
- A program that sends to many addresses from one socket, as DNS does, is shown with an unknown address.
- An amount that macOS does not tell is shown as unknown, not as zero.

Three parts of macOS that it uses are not documented by Apple, so a new version can take them away. whogoes goes on without each of them, and gets less exact:

| Part | Without it |
|---|---|
| The framework NetworkStatistics | Your own programs are looked at every few seconds as well, like those of the system |
| The call that names who is responsible for a process | Via names the process that started it, which can be another one than the application |
| The call that tells who signed a running process | Only the file is checked. When it is gone, the signature is unknown |

Also good to know:

- Amounts are what whogoes counted while it ran. What stays inside this Mac is left out.
- A program that belongs to an application counts as that application, when its own signature leads to the same developer as that of the application. Otherwise it is a row of its own. A script counts as itself, when its file can be found and its interpreter is a proven one or lies in Homebrew's folders.
- Outside an application the path is a part of who a program is: a copy under another name or in another folder is another program.
- The speed is the mean of the last five seconds. The window shows the last 2,000 connections and says how many there are. A search and the command find all of them.

## Configuration

Settings has: open at login, the speed in the menu bar, messages about new programs, names of addresses, how long the history is kept (30 days, 90 days or a year), and a button that deletes it.

Tell About New Programs shows a message of macOS when a program connects to an address on the internet for the first time, also when it was on the home network before. In the first day everything is new, so nothing is told. Several at once make one message. When something else takes the place of a program that was signed by a known developer, that is told at once.

The history lies in `~/Library/Application Support/Whogoes`, readable by you only. Time Machine leaves it out. A history that is damaged gets another name next to it, and a new one begins.

whogoes itself opens no connection, with one exception that is off until you switch it on: Look Up Names of Addresses asks the resolver of your Mac for the name of each address on the internet while the window is open. Your resolver then sees these questions. A name that was found this way has a magnifying glass. It says what the owner of the address wrote down, which is often not the name that the program asked for. Switched off again, the names are deleted.

## Development

```sh
make check
make bundle
```

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE). The table of owners in `data` comes from [iptoasn.com](https://iptoasn.com), which put it in the public domain under the [PDDL](https://opendatacommons.org/licenses/pddl/1-0/).
