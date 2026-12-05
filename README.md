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
