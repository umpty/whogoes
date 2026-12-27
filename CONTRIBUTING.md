# Contributing

This project follows the [umpty handbook](https://github.com/umpty/handbook). Read `process.md` there before the first change.

```sh
make check
```

runs the lint, tests and audit of CI. `make fmt` formats. A change is ready when `make check` passes.

`make bundle` puts the application and a disk image into `dist`.

## Requirements

- macOS with Xcode, for the version of Swift in `.swift-version` or newer
- make, curl, git, jq and openssl
- `make setup` installs the remaining tools

## The table of owners

`data/owners.xz` is packed from the combined table of [iptoasn.com](https://iptoasn.com). Renew it before a release:

```sh
curl -fLo /tmp/table.gz https://iptoasn.com/data/ip2asn-combined.tsv.gz
python3 tools/owners.py /tmp/table.gz "$(date +%F)"
```

## Views

The tests draw every view without a screen, with invented programs and the addresses that are set aside for examples. To look at them:

```sh
mkdir -p /tmp/views && WHOGOES_PICTURES=/tmp/views swift test
```

The side bar is empty in the pictures of the whole window, because only the screen can draw its material. It has a picture of its own.

## Live tests

`live/monitor.sh` installs the disk image and compares what whogoes says with what was really sent. It runs on a worker of GitHub, in `live.yml`.

A package is only passed on after the long run with the window open, in which memory has to stay flat. Without a screen:

```sh
WHOGOES_SOAK=36 swift test --filter SoakTests
```

`live/blocking.sh` blocks for real and then kills, stops, updates and removes the helper. It changes the network of the Mac it runs on, so it only runs in a virtual Mac that is thrown away. System Integrity Protection has to be on there, as on a normal Mac.

Never put what whogoes shows on a real Mac into a test, a picture or an issue: it says what somebody does all day.

## Deviations

- Coverage is 80 percent. What talks to the network of the Mac, the menu bar and the windows is a thin shell that `make check` cannot run. The live tests cover it.
- There is no Xcode project and no App Sandbox. The reasons are in [docs/brief.md](docs/brief.md#deviations).
- `.github/platforms` has macOS only, because everything here builds on its frameworks.
- `Statistics.swift` uses a framework of macOS without headers. The reason is in [docs/decisions/0002-read-connections-without-rights.md](docs/decisions/0002-read-connections-without-rights.md).
