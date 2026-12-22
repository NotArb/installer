# NotArb

[![Join Discord](https://dcbadge.limes.pink/api/server/eWG47Rzd6f)](https://discord.notarb.com)

NotArb is a program that runs Solana trading bots on your own server, managed from [notarb.com](https://notarb.com).

## Install

Start at [notarb.com](https://notarb.com): **Add Server** there gives you the line to paste, with a code that connects the server to your account. The program alone installs with:

Linux and macOS

```
curl --proto '=https' --proto-redir '=https' --tlsv1.2 -fsSL https://install.notarb.com/unix | sh
```

Windows

```
powershell -ExecutionPolicy Bypass -c "irm https://install.notarb.com/windows | iex"
```

Both addresses lead to the scripts in this repository. `notarb update` installs a newer version later.

## How a download is checked

Every version is signed with NotArb's signing key. The install script and `notarb update` check that signature, then each file's size and SHA-256, before anything runs, and refuse whatever does not match. The key's public half (Ed25519):

```
091ba50850d2f3afc265ce630b24971511df7b394fa954a11a879dac79ad62aa
```

## What is in this repository

| File | What it is |
|---|---|
| `install.sh` | The install script for Linux and macOS |
| `install.ps1` | The install script for Windows |
| `main.txt` | The newest version of NotArb, signed: its number, its files and their checksums, and those of the install scripts here |

Another `.txt` file is another version, such as `test.txt`: `notarb update --test` moves a server to it, `notarb update --main` moves it back. The programs themselves, every version and its notes are under [Releases](https://github.com/NotArb/installer/releases).
