<img src=".github/logo.svg" width="72" height="72" alt="">

# whogoes

Shows which programs on your Mac connect to where, and blocks what you do not want.

Not released yet.

## Install and update

```sh
curl -fsSL https://raw.githubusercontent.com/umpty/install/main/install.sh | sh -s -- whogoes
```

Run the same command again to update. With Homebrew: `brew install umpty/tap/whogoes` and `brew upgrade`.

## Usage

```sh
whogoes
whogoes umpty
```

```swift
import Whogoes

print(greet("umpty"))
```

## Development

```sh
make check
```

See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE)
