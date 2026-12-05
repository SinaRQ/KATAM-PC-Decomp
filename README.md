# KatamBuilderNative

A single-file Windows program that builds the PC port of **Kirby & The Amazing Mirror** from the
[katam decompilation](https://github.com/sh1ftmaker/katam) using native Windows tools only
(no MSYS2, WSL or devkitPro needed).

**No game data is included.** You must supply a ROM dumped from your own cartridge
(Kirby & The Amazing Mirror, USA; SHA-1 `274b102b6d940f46861a92b4e65f89a51815c12c`).

## Using it

1. Download `KatamBuilderNative.exe` from the [Releases](../../releases) page.
2. Put it in an empty folder on an NTFS drive and run it. Pick your `.gba` ROM (or drag the ROM onto the exe).
3. Wait. The first build downloads the toolchain and sources and can take a long time. Keep the window open.
4. When it finishes, the folder opens. Run `katam.exe` from the `KirbyPC` folder.

Everything stays in the folder the exe is in:

| Folder | Contents |
| --- | --- |
| `KatamBuild\` | compiler, toolchain, downloads, sources. Safe to delete after the build; keeping it makes rebuilds faster |
| `KirbyPC\` | the finished game. Existing `.sav` files are never overwritten on a rebuild |

Requirements: Windows 10 (1803) or newer, an internet connection, and a folder path without spaces
(if it has spaces the short 8.3 name is used; if none exists, move the exe somewhere like `D:\Kirby`).
If your antivirus removes files from `KatamBuild\devkit`, add that folder to its exclusions.

## Building the exe

With MinGW-w64 and Python 3 on a Windows machine:

```
build.bat
```

Or cross-compile from Linux/macOS: `make CC=x86_64-w64-mingw32-gcc`.
Pushing a tag such as `v1.0` makes the GitHub Actions workflow build the exe and attach it to a release.

## Online multiplayer

The game you build supports 2-player online multiplayer. The game's own link-cable mode runs over the
internet instead of a cable.
- Relay (easy, default): works on any home network with no router setup. The host presses Connect and gets a
  room code, sends it to a friend, and the friend pastes it in.
- Direct (IP): a straight connection between the two players. The host shares an IP address and port
  (or the friends exchange codes if a direct link won't form), and the friend joins with that address.
How to play:
1. Both players build the game from the same ROM (USA) and start katam.exe.
2. Press Esc to open the in-game menu and choose Online.
3. One player picks Host, the other Join. Both must use the same mode (Relay or Direct).
4. Press Connect, exchange the code or address, then start the game's link mode as you would with a cable.
You can also start the link from the command line: katam.exe --host [port] or katam.exe --join address[:port].
How it works: the game's link-cable traffic is carried over UDP, with a small delay buffer sized from the measured
round trip so both sides run smoothly. In Relay mode the packets are passed through free public MQTT brokers
(outbound TCP port 1883), which is why it works behind routers that block incoming connections. Rooms are named by a
random code, but the relay traffic is not encrypted, so share codes only with people you trust.
The in-game Online menu and the network link are added to the port by this builder's build script.
## How it works

`src/launcher.c` copies your ROM next to itself, downloads [w64devkit](https://github.com/skeeto/w64devkit)
(checksum verified), and runs `src/build.sh` with it. `build.sh` downloads the pinned revisions of
katam, katam-port, agbcc, zlib, libpng, an ARM toolchain, Python, CMake and SDL2, verifies your ROM,
builds the decomp, applies the patches embedded in the script, and builds the PC port.
`tools/gen_script.py` embeds `build.sh` into the exe at compile time.

## Credits

Built on the work of the [katam](https://github.com/sh1ftmaker/katam) and
[katam-port](https://github.com/sh1ftmaker/katam-port) authors, [agbcc](https://github.com/jiangzhengwenjz/agbcc),
[w64devkit](https://github.com/skeeto/w64devkit), zlib and libpng.
Kirby is a trademark of Nintendo / HAL Laboratory. This project is unofficial and not affiliated with them.

## License

The code in this repository (the launcher, build script and tools) is released under the
[MIT License](LICENSE). This applies only to this project's own code. The projects it downloads and builds
(katam, katam-port, agbcc, w64devkit, zlib, libpng, SDL2 and others) keep their own licenses, and the game
itself and its data belong to Nintendo / HAL Laboratory.
