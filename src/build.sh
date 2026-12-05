# KATAM native Windows builder. Runs in the busybox shell shipped with w64devkit.
# Usage: sh build.sh ROM OUTDIR
set -e -o pipefail
ROM=$1
OUT=$2
KB=${KB:-C:/kb}
ROM_SHA1=274b102b6d940f46861a92b4e65f89a51815c12c
KATAM_REV=e99bebf4f0aa75d4b502576115e92705d0ab390b
PORT_REV=0c83b1f12ef93db48659da2f026c716b8124b109
AGBCC_REV=59b966ed1b8f371856dcf99f1546c2fe89c678ca
ZLIB_REV=51b7f2abdade71cd9bb0e7a373ef2610ec6f9daf
PNG_REV=ed217e3e601d8e462f7fd1e04bed43ac42212429
GH=https://github.com
DL=$KB/dl
SRC=$KB/src
JOBS=${JOBS:-$(nproc)}
mkdir -p "$DL" "$SRC" "$KB/tools"
command -v make >/dev/null 2>&1 || die "make.exe is missing from the compiler folder $KB/devkit (an antivirus probably removed it). Add $KB to the antivirus exclusions, delete the folder $KB/devkit, and run again."

step() { printf '\n=== [%s] %s ===\n' "$1" "$2"; }
die() { echo "ERROR: $*"; exit 1; }
run() { # logname command...
    log=$KB/$1.log; shift
    "$@" >"$log" 2>&1 || { tail -n 40 "$log"; die "step failed, full log: $log"; }
}
get() { # file url [sha256]
    if [ ! -f "$DL/$1" ]; then
        echo "downloading $1"
        "${KATAM_CURL:-curl.exe}" -fL --retry 3 -o "$DL/$1.part" "$2" || die "download failed: $2"
        mv "$DL/$1.part" "$DL/$1"
    fi
    if [ -n "$3" ]; then
        echo "$3  $DL/$1" | sha256sum -c >/dev/null 2>&1 || { rm -f "$DL/$1"; die "bad checksum for $1, run again"; }
    fi
}
# Some drives (exFAT, FAT32, network shares) or accounts without the symlink
# privilege cannot hold symbolic links, which source zips such as agbcc contain.
# This extractor writes each link as a plain copy of its target instead.
cat > "$KB/unzip_nolink.py" <<'UNZIP_EOF'
import os, posixpath, shutil, stat, sys, zipfile

zf = zipfile.ZipFile(sys.argv[1])
dest = sys.argv[2]
links = {}
for info in zf.infolist():
    if stat.S_ISLNK(info.external_attr >> 16):
        links[info.filename.rstrip('/')] = zf.read(info).decode('utf-8')
    else:
        zf.extract(info, dest)

def local(name):
    return os.path.join(dest, *name.split('/'))

pending = dict(links)
for _ in range(10):
    for name, target in list(pending.items()):
        src = local(posixpath.normpath(posixpath.join(posixpath.dirname(name), target)))
        dst = local(name)
        if src in [local(n) for n in pending if n != name]:
            continue  # target is itself a link not resolved yet
        if os.path.isdir(src):
            shutil.copytree(src, dst, dirs_exist_ok=True)
        elif os.path.isfile(src):
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            shutil.copyfile(src, dst)
        else:
            continue
        del pending[name]
for name in pending:
    print('skipped dangling link', name)
UNZIP_EOF

unpack() { # archive destination
    [ -f "$2/.ok" ] && return 0
    echo "unpacking ${1##*/}"
    rm -rf "$2" "$2.tmp"; mkdir -p "$2.tmp"
    case $1 in
        *.zip) unzip -q "$1" -d "$2.tmp" || {
                   echo "unzip could not create symbolic links here, copying them instead"
                   rm -rf "$2.tmp"; mkdir -p "$2.tmp"
                   python3 "$KB/unzip_nolink.py" "$1" "$2.tmp" || die "cannot unpack $1"
               } ;;
        *) tar -xzf "$1" -C "$2.tmp" ;;
    esac
    mv "$2.tmp"/* "$2"; rmdir "$2.tmp"; touch "$2/.ok"
}
source_zip() { # name repo rev
    get "$1-$3.zip" "$GH/$2/archive/$3.zip"
    # an unpacked source tree is kept, so your own edits survive a rebuild
    unpack "$DL/$1-$3.zip" "$SRC/$1"
}

step 1/7 "Checking ROM"
got=$(sha1sum "$ROM" | cut -d' ' -f1)
if [ "$got" != "$ROM_SHA1" ] && [ "${KATAM_SKIP_ROM_CHECK:-0}" != 1 ]; then
    echo "Wrong ROM. Needed: Kirby & The Amazing Mirror (USA), unmodified .gba"
    echo "  expected SHA1: $ROM_SHA1"
    die "your SHA1: $got"
fi

step 2/7 "Downloading tools (about 450 MB, first run only)"
get arm.zip $GH/xpack-dev-tools/arm-none-eabi-gcc-xpack/releases/download/v13.3.1-1.1/xpack-arm-none-eabi-gcc-13.3.1-1.1-win32-x64.zip \
    49cda1bf01215f3df0613972d21f9fec3eb79dca82506365e7da2ff74b921733
get python.tgz "$GH/astral-sh/python-build-standalone/releases/download/20261124/cpython-3.11.18%2B20261124-x86_64-pc-windows-msvc-install_only_stripped.tar.gz" \
    ae1f5a86e700982f23eefec97fd71622a5719b5b7b952c0a43bad94c63a47825
get cmake.zip $GH/Kitware/CMake/releases/download/v3.30.5/cmake-3.30.5-windows-x86_64.zip \
    5ab6e1faf20256ee4f04886597e8b6c3b1bd1297b58a68a58511af013710004b
get sdl2.tgz $GH/libsdl-org/SDL/releases/download/release-2.30.11/SDL2-devel-2.30.11-mingw.tar.gz \
    0590db0a47b564aab92499ed03eaa75db9aee17c371080caa3b05df9d49d9ff9
get ninja.zip $GH/ninja-build/ninja/releases/download/v1.12.1/ninja-win.zip \
    f550fec705b6d6ff58f2db3c374c2277a37691678d6aba463adcbb129108467a
unpack "$DL/arm.zip" "$KB/tools/arm"
unpack "$DL/python.tgz" "$KB/tools/python"
unpack "$DL/cmake.zip" "$KB/tools/cmake"
unpack "$DL/sdl2.tgz" "$KB/tools/sdl2"
unzip -oq "$DL/ninja.zip" -d "$KB/tools/ninja"
cp -f "$KB/tools/python/python.exe" "$KB/tools/python/python3.exe"
export PATH="$KB/tools/arm/bin;$KB/tools/python;$KB/tools/cmake/bin;$PATH"
export PYTHONUTF8=1

step 3/7 "Downloading sources"
source_zip katam  sh1ftmaker/katam      $KATAM_REV
source_zip agbcc  jiangzhengwenjz/agbcc $AGBCC_REV
source_zip port   sh1ftmaker/katam-port $PORT_REV
source_zip zlib   madler/zlib           $ZLIB_REV
source_zip libpng pnggroup/libpng       $PNG_REV
cp -f "$ROM" "$SRC/katam/baserom.gba"

step 4/7 "Building helper libraries and the old GBA compiler"
DEPS=$KB/deps
mkdir -p "$DEPS/include" "$DEPS/lib"
if [ ! -f "$DEPS/.ok" ]; then
    (cd "$SRC/zlib" && run zlib sh -c 'gcc -O2 -c *.c && ar rcs libz.a *.o' &&
        cp zlib.h zconf.h "$DEPS/include/" && cp libz.a "$DEPS/lib/")
    (cd "$SRC/libpng" && cp scripts/pnglibconf.h.prebuilt pnglibconf.h &&
        run libpng sh -c "rm -f pngtest.o; for f in png*.c; do [ \$f = pngtest.c ] || gcc -O2 -I'$DEPS/include' -c \$f || exit 1; done; ar rcs libpng.a png*.o" &&
        cp png.h pngconf.h pnglibconf.h "$DEPS/include/" && cp libpng.a "$DEPS/lib/")
    touch "$DEPS/.ok"
fi
export CPATH="$DEPS/include" LIBRARY_PATH="$DEPS/lib"
AG=$SRC/katam/tools/agbcc
if [ ! -f "$AG/.ok" ]; then
    (
        cd "$SRC/agbcc"
        run agbcc-1 make -C gcc clean
        run agbcc-2 make -C gcc old -j1
        cp gcc/old_agbcc.exe . 2>/dev/null || cp gcc/old_agbcc old_agbcc.exe
        run agbcc-3 make -C gcc clean
        run agbcc-4 make -C gcc -j1
        cp gcc/agbcc.exe . 2>/dev/null || cp gcc/agbcc agbcc.exe
        # libgcc and libc call the compiler as ../agbcc and ../old_agbcc
        cp agbcc.exe agbcc; cp old_agbcc.exe old_agbcc
        run agbcc-5 make -C libgcc clean
        run agbcc-6 make -C libgcc
        run agbcc-7 make -C libc clean
        run agbcc-8 make -C libc
        mkdir -p "$AG/bin" "$AG/lib" "$AG/include"
        cp agbcc.exe old_agbcc.exe "$AG/bin/"
        cp -R libc/include "$AG/"
        cp -R ginclude/* "$AG/include/"
        cp libgcc/libgcc.a libc/libc.a "$AG/lib/"
    )
    touch "$AG/.ok"
fi

# The decomp is built once. Rebuilding it after editing code would move the
# addresses the port relies on.
step 5/7 "Building the decomp (slow on Windows)"
if [ ! -f "$SRC/katam/.built" ]; then
    # full tool prefix: pipelines inside make do not search the added PATH entries
    run decomp make -C "$SRC/katam" rom -j"$JOBS" PREFIX="$KB/tools/arm/bin/arm-none-eabi-"
    if [ "$(sha1sum "$SRC/katam/katam.gba" | cut -d' ' -f1)" = "$ROM_SHA1" ]; then
        echo "Decomp output matches the original ROM."
    else
        echo "WARNING: decomp output differs from the original ROM; the PC build may have bugs."
    fi
    touch "$SRC/katam/.built"
else
    echo "already built"
fi

step 6/7 "Preparing the PC port"
cd "$SRC/port"
D=$SRC/katam
GEN=build/generated
# Windows sorts paths ignoring case; sort like Linux so the generated code matches.
cat > "$KB/fixsort.py" <<'PY'
p = 'tools/gen_rom_data.py'
s = open(p, encoding='utf-8').read()
key = 'key=lambda q: q.as_posix()'
# undo an earlier workaround that left the pause-screen map data empty
s = s.replace(" or sym == 'gAreaMapRoomsTilemaps'", '')
for old, new in [
    ("sorted(Path(datadir).rglob('*.s'))", "sorted(Path(datadir).rglob('*.s'), %s)" % key),
    ("+ list((args.tree / 'src').rglob('*.h')))", "+ list((args.tree / 'src').rglob('*.h')), %s)" % key),
    ("sorted(Path('platform').rglob('*.c'))", "sorted(Path('platform').rglob('*.c'), %s)" % key),
]:
    if new not in s:
        assert old in s, old
        s = s.replace(old, new)
open(p, 'w', encoding='utf-8', newline='\n').write(s)
PY
run sync-0 python3 "$KB/fixsort.py"
run sync-1 python3 tools/portify.py --decomp "$D" --out build/port-src
run sync-2 python3 tools/gen_ram_symbols.py --linker-script "$D/linker.ld" \
    --tree build/port-src --out $GEN/port/ram_symbols.h --map "$D/katam.map"
run sync-3 python3 tools/gen_rom_data.py --data-dir "$D/data" --tree build/port-src \
    --out $GEN/port/rom_data.h --out-copies $GEN/rom_copies.c --out-tables $GEN/rom_fn_tables.c \
    --map "$D/katam.map" --elf "$D/katam.elf" --rom "$D/baserom.gba"
# Declare struct names up front so the generated function tables compile.
cat > "$KB/fixtables.py" <<'PY'
import re, sys
p = sys.argv[1]
s = open(p).read()
names = sorted(set(re.findall(r'\bstruct (\w+)', s)))
mark = '#include "data.h"\n'
assert mark in s
s = s.replace(mark, mark + ''.join('struct %s;\n' % n for n in names), 1)
open(p, 'w').write(s)
PY
run sync-4 python3 "$KB/fixtables.py" $GEN/rom_fn_tables.c
# The generator cannot express this one array declaration; correct its macro.
sed -i 's/(const u8 (\*)ALIGNED(4))/(const u8 *)/' $GEN/port/rom_data.h
grep -q 'define gAreaMapRoomsTilemaps ((const u8 \*)0x0835EEF8)' $GEN/port/rom_data.h || die "pause map data was not resolved"
# Functions that exist only as ARM assembly (list taken from the port's own link).
printf '%s\n' IntrMain cos free gHBlankIntrs gUnk_03003678 memcpy memset powf sin >build/undefined.txt
run stubs python3 tools/gen_stubs.py --tree build/port-src --symbols build/undefined.txt \
    --out $GEN/stubs.c --asm-dir "$D/asm"

step 7/7 "Building katam.exe"
# Fix: Windows can occupy the GBA addresses before the game starts.
cat > "$KB/fixmap.py" <<'PY'
# Windows may place its own data inside the GBA address window before main()
# runs. If it does, start the game again suspended, reserve the window in the
# new process before Windows initialises it, and let that process run.
import io

def edit(path, marker, pairs):
    s = io.open(path, encoding='utf-8').read()
    if marker in s:
        return
    for old, new in pairs:
        assert s.count(old) == 1, (path, old)
        s = s.replace(old, new)
    io.open(path, 'w', encoding='utf-8', newline='\n').write(s)

edit('platform/native/mem.c', 'PortWin32PrepareMap', [
('void PortNativeReserveMap(void)\n{',
'''#ifdef _WIN32
void PortWin32PrepareMap(const uintptr_t *base, const size_t *size, int n);
#endif

void PortNativeReserveMap(void)
{'''),
('''    n = Coalesce(spans, page);

    for (i = 0; i < n; i++) {''',
'''    n = Coalesce(spans, page);

#ifdef _WIN32
    {
        uintptr_t base[NUM_REGIONS];
        size_t size[NUM_REGIONS];

        for (i = 0; i < n; i++) {
            base[i] = spans[i].base;
            size[i] = spans[i].size;
        }
        PortWin32PrepareMap(base, size, n);
    }
#endif

    for (i = 0; i < n; i++) {'''),
])

edit('platform/native/mem_win32.c', 'PortWin32PrepareMap', [
('int PortHostReserve(uintptr_t addr, size_t size, const char **why)\n{',
r'''#define PREPARED_ENV "KATAM_MAP_PREPARED"

static int IsPreparedProcess(void)
{
    return GetEnvironmentVariableA(PREPARED_ENV, NULL, 0) != 0;
}

/* Returns only if the window is already usable or the restart did not work, in
 * which case the normal reservation below reports what is in the way. */
void PortWin32PrepareMap(const uintptr_t *base, const size_t *size, int n)
{
    static wchar_t exe[32768];
    const char *why = NULL;
    int i, attempt, busy = 0;

    if (IsPreparedProcess())
        return;
    for (i = 0; i < n; i++)
        if (!RangeIsFree(base[i], size[i], &why))
            busy = 1;
    if (!busy)
        return;
    if (GetModuleFileNameW(NULL, exe, 32768) == 0)
        return;
    SetEnvironmentVariableA(PREPARED_ENV, "1");

    for (attempt = 0; attempt < 5; attempt++) {
        STARTUPINFOW si;
        PROCESS_INFORMATION pi;
        wchar_t *cmd = _wcsdup(GetCommandLineW());
        DWORD code = 1;
        BOOL started;

        if (cmd == NULL)
            break;
        memset(&si, 0, sizeof(si));
        si.cb = sizeof(si);
        si.dwFlags = STARTF_USESTDHANDLES;
        si.hStdInput = GetStdHandle(STD_INPUT_HANDLE);
        si.hStdOutput = GetStdHandle(STD_OUTPUT_HANDLE);
        si.hStdError = GetStdHandle(STD_ERROR_HANDLE);
        fflush(stdout);
        fflush(stderr);
        started = CreateProcessW(exe, cmd, NULL, NULL, TRUE, CREATE_SUSPENDED,
                                 NULL, NULL, &si, &pi);
        free(cmd);
        if (!started) {
            fprintf(stderr, "[katam-port] restart failed: %s\n", LastErrorText());
            break;
        }
        for (i = 0; i < n; i++)
            if (VirtualAllocEx(pi.hProcess, (LPVOID)base[i], size[i],
                               MEM_RESERVE, PAGE_NOACCESS) != (LPVOID)base[i])
                break;
        if (i < n) {
            fprintf(stderr, "[katam-port] restart %d: could not reserve "
                    "0x%08lX: %s\n", attempt + 1, (unsigned long)base[i],
                    LastErrorText());
            TerminateProcess(pi.hProcess, 1);
            WaitForSingleObject(pi.hProcess, INFINITE);
            CloseHandle(pi.hThread);
            CloseHandle(pi.hProcess);
            continue;
        }
        ResumeThread(pi.hThread);
        WaitForSingleObject(pi.hProcess, INFINITE);
        GetExitCodeProcess(pi.hProcess, &code);
        ExitProcess(code);
    }
    SetEnvironmentVariableA(PREPARED_ENV, NULL);
}

/* Commit a range that the parent process reserved for us. */
static int CommitPrepared(uintptr_t addr, size_t size)
{
    MEMORY_BASIC_INFORMATION mbi;

    if (!IsPreparedProcess()
        || VirtualQuery((LPCVOID)addr, &mbi, sizeof(mbi)) != sizeof(mbi)
        || mbi.State != MEM_RESERVE || (uintptr_t)mbi.AllocationBase != addr
        || mbi.RegionSize < size)
        return 0;
    return VirtualAlloc((LPVOID)addr, size, MEM_COMMIT, PAGE_READWRITE)
           == (LPVOID)addr;
}

int PortHostReserve(uintptr_t addr, size_t size, const char **why)
{'''),
('''    if (!RangeIsFree(addr, size, why))
        return -1;
''', '''    if (CommitPrepared(addr, size))
        return 0;

    if (!RangeIsFree(addr, size, why))
        return -1;
'''),
])
# stdlib.h declares free() and _wcsdup()
s = io.open('platform/native/mem_win32.c', encoding='utf-8').read()
if '#include <stdlib.h>' not in s:
    s = s.replace('#include <stdio.h>\n', '#include <stdio.h>\n#include <stdlib.h>\n', 1)
    io.open('platform/native/mem_win32.c', 'w', encoding='utf-8', newline='\n').write(s)
PY
run fixmap python3 "$KB/fixmap.py"
cat > "$KB/fixcrash.py" <<'PY'
# Write katam-crash.txt next to the game when it crashes, with function names.
import io

path = 'platform/native/mem_win32.c'
s = io.open(path, encoding='utf-8').read()
if 'InstallCrashLog' not in s:
    code = r'''static LPTOP_LEVEL_EXCEPTION_FILTER sPrevFilter;

static void CrashLine(HANDLE f, const char *fmt, ...)
{
    char line[600];
    va_list ap;
    DWORD done;
    int n;

    va_start(ap, fmt);
    n = vsnprintf(line, sizeof(line) - 2, fmt, ap);
    va_end(ap);
    if (n < 0)
        return;
    if (n > (int)sizeof(line) - 3)
        n = sizeof(line) - 3;
    line[n++] = '\r';
    line[n++] = '\n';
    WriteFile(f, line, n, &done, NULL);
    fwrite(line, 1, n, stderr);
    fflush(stderr);
}

static void CrashAddress(HANDLE f, const char *tag, uintptr_t a)
{
    const char *mod = ModuleAt(a);

    CrashLine(f, "%s 0x%08lX %s", tag, (unsigned long)a, mod ? mod : "?");
}

static LONG WINAPI CrashFilter(EXCEPTION_POINTERS *e)
{
    static char file[MAX_PATH + 32], exe[MAX_PATH], cmd[4096], tool[MAX_PATH];
    const EXCEPTION_RECORD *r = e->ExceptionRecord;
    const CONTEXT *c = e->ContextRecord;
    uintptr_t found[48], frame, sp;
    int count = 0, i;
    char *slash;
    HANDLE f;

    GetModuleFileNameA(NULL, exe, MAX_PATH);
    strcpy(file, exe);
    slash = strrchr(file, '\\');
    strcpy(slash ? slash + 1 : file, "katam-crash.txt");
    f = CreateFileA(file, GENERIC_WRITE, FILE_SHARE_READ, NULL, CREATE_ALWAYS,
                    FILE_ATTRIBUTE_NORMAL, NULL);

    CrashLine(f, "[katam-crash] exception 0x%08lX at 0x%08lX",
              (unsigned long)r->ExceptionCode,
              (unsigned long)(uintptr_t)r->ExceptionAddress);
    if (r->ExceptionCode == EXCEPTION_ACCESS_VIOLATION && r->NumberParameters >= 2)
        CrashLine(f, "access type %lu, bad address 0x%08lX",
                  (unsigned long)r->ExceptionInformation[0],
                  (unsigned long)r->ExceptionInformation[1]);
    CrashLine(f, "eax=%08lX ebx=%08lX ecx=%08lX edx=%08lX",
              c->Eax, c->Ebx, c->Ecx, c->Edx);
    CrashLine(f, "esi=%08lX edi=%08lX ebp=%08lX esp=%08lX",
              c->Esi, c->Edi, c->Ebp, c->Esp);

    found[count++] = c->Eip;
    CrashAddress(f, "at", c->Eip);
    /* Frame pointer chain. */
    frame = c->Ebp;
    for (i = 0; i < 20 && PortHostAddrValid(frame, 8); i++) {
        uintptr_t next = ((uintptr_t *)frame)[0];
        uintptr_t ret = ((uintptr_t *)frame)[1];

        if (ret == 0)
            break;
        CrashAddress(f, "frame", ret);
        found[count++] = ret - 1;
        if (next <= frame)
            break;
        frame = next;
    }
    /* Anything on the stack that points into the game: catches callers the
     * chain misses, at the price of some stale entries. */
    for (sp = c->Esp; count < 48 && sp < c->Esp + 4096 && PortHostAddrValid(sp, 4); sp += 4) {
        uintptr_t v = *(uintptr_t *)sp;
        MEMORY_BASIC_INFORMATION m;

        if (VirtualQuery((LPCVOID)v, &m, sizeof(m)) == sizeof(m)
            && m.AllocationBase == (void *)GetModuleHandleA(NULL)
            && (m.Protect & (PAGE_EXECUTE | PAGE_EXECUTE_READ))) {
            CrashAddress(f, "stack", v);
            found[count++] = v - 1;
        }
    }

    /* Names, using the tool that came with the compiler. */
    {
        /* The compiler folder sits next to the game folder:
         * <install dir>\\KirbyPC\\katam.exe, <install dir>\\KatamBuild\\... */
        char *cut;

        strcpy(tool, exe);
        cut = strrchr(tool, '\\');
        if (cut) *cut = 0;
        cut = strrchr(tool, '\\');
        if (cut) *cut = 0;
        strncat(tool, "\\KatamBuild\\devkit\\w64devkit\\bin\\addr2line.exe",
                sizeof(tool) - strlen(tool) - 1);
    }
    if (f != INVALID_HANDLE_VALUE
        && GetFileAttributesA(tool) != INVALID_FILE_ATTRIBUTES) {
        STARTUPINFOA si;
        PROCESS_INFORMATION pi;
        int n = snprintf(cmd, sizeof(cmd), "\"%s\" -a -f -p -i -e \"%s\"", tool, exe);

        for (i = 0; i < count && n < (int)sizeof(cmd) - 12; i++)
            n += snprintf(cmd + n, sizeof(cmd) - n, " 0x%lx", (unsigned long)found[i]);
        SetHandleInformation(f, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT);
        memset(&si, 0, sizeof(si));
        si.cb = sizeof(si);
        si.dwFlags = STARTF_USESTDHANDLES;
        si.hStdOutput = si.hStdError = f;
        CrashLine(f, "--- names ---");
        if (CreateProcessA(NULL, cmd, NULL, NULL, TRUE, CREATE_NO_WINDOW,
                           NULL, NULL, &si, &pi)) {
            WaitForSingleObject(pi.hProcess, 30000);
            CloseHandle(pi.hThread);
            CloseHandle(pi.hProcess);
        }
    }
    if (f != INVALID_HANDLE_VALUE)
        CloseHandle(f);
    fprintf(stderr, "[katam-crash] report written to %s\n", file);
    fflush(stderr);
    return sPrevFilter ? sPrevFilter(e) : EXCEPTION_CONTINUE_SEARCH;
}

static void InstallCrashLog(void)
{
    sPrevFilter = SetUnhandledExceptionFilter(CrashFilter);
}

'''
    start = '/* Returns only if the window is already usable'
    call = '    int i, attempt, busy = 0;\n\n'
    assert s.count(start) == 1 and s.count(call) == 1
    s = s.replace(start, code + start).replace(call, call + '    InstallCrashLog();\n\n')
    s = s.replace('#include <stdio.h>\n', '#include <stdarg.h>\n#include <stdio.h>\n', 1)
    io.open(path, 'w', encoding='utf-8', newline='\n').write(s)
PY
run fixcrash python3 "$KB/fixcrash.py"
cat > "$KB/fixmem.py" <<'PY'
# The GBA ignores accesses through null pointers and mirrors its RAM, so the
# game sometimes does both.  Windows would end the program instead.  Redirect
# the faulting instruction the way the console would behave and carry on.
import io

path = 'platform/native/mem_win32.c'
s = io.open(path, encoding='utf-8').read()
if 'InstallGbaFaults' not in s:
    code = r'''#define SCRATCH_SIZE 0x30000u
#define SCRATCH_MID  0x10000u       /* scratch address that stands for 0 */

struct Redirect { int reg; DWORD original, modified; };

static unsigned char *sScratch;
static uintptr_t sImageLo, sImageHi;
static struct {
    DWORD thread, eip;
    int count, isString;
    struct Redirect r[2];
} sStep;

static DWORD *RegPtr(CONTEXT *c, int reg)
{
    switch (reg) {
    case 0: return &c->Eax;
    case 1: return &c->Ecx;
    case 2: return &c->Edx;
    case 3: return &c->Ebx;
    case 5: return &c->Ebp;
    case 6: return &c->Esi;
    case 7: return &c->Edi;
    default: return NULL;           /* never move the stack pointer */
    }
}

/* Where the console would have sent this access, or 0 if it is not one of ours. */
static int GbaTarget(uintptr_t a, uintptr_t *to)
{
    if (a < 0x10000u || a >= 0xFFFF0000u)               /* null pointer */
        *to = (uintptr_t)sScratch + (uint32_t)(a + SCRATCH_MID);
    else if (a >= 0x02040000u && a < 0x03000000u)       /* EWRAM mirror */
        *to = 0x02000000u + (a & 0x3FFFFu);
    else if (a >= 0x03010000u && a < 0x04000000u)       /* IWRAM mirror */
        *to = 0x03000000u + (a & 0x7FFFu);
    else if (a >= 0x06020000u && a < 0x07000000u) {     /* VRAM mirror */
        uint32_t o = a & 0x1FFFFu;

        *to = 0x06000000u + (o >= 0x18000u ? o - 0x8000u : o);
    } else
        return 0;
    return 1;
}

/* Pick the register that forms the address and how far to move it. */
static int FindRegister(CONTEXT *c, uintptr_t fault, int32_t off,
                        int *reg, int32_t *amount, int *isString)
{
    const unsigned char *p = (const unsigned char *)(uintptr_t)c->Eip;
    unsigned op, modrm, mod, rm;
    int i;

    for (i = 0; i < 6; i++, p++) {
        if (*p == 0x64 || *p == 0x65 || *p == 0x67)
            return 0;
        if (*p != 0x26 && *p != 0x2E && *p != 0x36 && *p != 0x3E
            && *p != 0x66 && *p != 0xF0 && *p != 0xF2 && *p != 0xF3)
            break;
    }
    op = *p++;
    *isString = 0;
    if ((op >= 0xA4 && op <= 0xA7) || (op >= 0xAA && op <= 0xAF)) {
        int usesEsi = op <= 0xA7 || op == 0xAC || op == 0xAD;
        int usesEdi = op != 0xAC && op != 0xAD;

        *isString = 1;
        *amount = off;
        if (usesEsi && (uint32_t)(fault - c->Esi + 8) < 16) *reg = 6;
        else if (usesEdi && (uint32_t)(fault - c->Edi + 8) < 16) *reg = 7;
        else return 0;
        return 1;
    }
    if (op >= 0xA0 && op <= 0xA3)
        return 0;                   /* absolute address, nothing to move */
    if (op == 0x0F) {
        op = *p++;
        if (op == 0x38 || op == 0x3A)
            p++;
    }
    modrm = *p++;
    mod = modrm >> 6;
    rm = modrm & 7;
    if (mod == 3)
        return 0;
    if (rm == 4) {
        unsigned sib = *p;
        int scale = 1 << (sib >> 6);
        int index = (sib >> 3) & 7;
        int base = sib & 7;
        int factor;

        if (base == 5 && mod == 0)
            base = -1;
        if (index == 4)
            index = -1;
        *reg = base >= 0 && base != 4 ? base : index;
        if (*reg < 0)
            return 0;
        factor = (base == *reg ? 1 : 0) + (index == *reg ? scale : 0);
        if (off % factor != 0)
            return 0;
        *amount = off / factor;
        return 1;
    }
    if (rm == 5 && mod == 0)
        return 0;
    *reg = (int)rm;
    *amount = off;
    return 1;
}

static void NoteAccess(uintptr_t eip, uintptr_t address)
{
    static uintptr_t seen[64];
    static int n;
    char file[MAX_PATH + 32], line[160], *slash;
    HANDLE f;
    DWORD done;
    int i, len;

    for (i = 0; i < n; i++)
        if (seen[i] == eip)
            return;
    if (n == 64)
        return;
    seen[n++] = eip;
    if (GetModuleFileNameA(NULL, file, MAX_PATH) == 0)
        return;
    slash = strrchr(file, '\\');
    strcpy(slash ? slash + 1 : file, "katam-memory.log");
    f = CreateFileA(file, FILE_APPEND_DATA, FILE_SHARE_READ, NULL, OPEN_ALWAYS,
                    FILE_ATTRIBUTE_NORMAL, NULL);
    if (f == INVALID_HANDLE_VALUE)
        return;
    len = snprintf(line, sizeof(line),
                   "handled GBA-style access: code 0x%08lX address 0x%08lX\r\n",
                   (unsigned long)eip, (unsigned long)address);
    WriteFile(f, line, len, &done, NULL);
    CloseHandle(f);
}

static LONG WINAPI GbaFaultHandler(EXCEPTION_POINTERS *e)
{
    const EXCEPTION_RECORD *x = e->ExceptionRecord;
    CONTEXT *c = e->ContextRecord;
    uintptr_t fault, to;
    int reg, isString, i;
    int32_t amount;
    DWORD *r;

    if (x->ExceptionCode == EXCEPTION_SINGLE_STEP
        || x->ExceptionCode == 0x4000001Eu) {       /* its WOW64 spelling */
        if (sStep.count == 0 || sStep.thread != GetCurrentThreadId())
            return EXCEPTION_CONTINUE_SEARCH;
        if (c->Eip == sStep.eip) {          /* a rep instruction, not done */
            c->EFlags |= 0x100;
            return EXCEPTION_CONTINUE_EXECUTION;
        }
        for (i = sStep.count - 1; i >= 0; i--) {
            r = RegPtr(c, sStep.r[i].reg);
            if (*r == sStep.r[i].modified)
                *r = sStep.r[i].original;
            else if (sStep.isString)
                *r -= sStep.r[i].modified - sStep.r[i].original;
            /* otherwise the instruction loaded a new value into it */
        }
        memset(sScratch, 0, SCRATCH_SIZE);  /* writes to null are discarded */
        sStep.count = 0;
        c->EFlags &= ~0x100u;
        return EXCEPTION_CONTINUE_EXECUTION;
    }

    if (x->ExceptionCode != EXCEPTION_ACCESS_VIOLATION || x->NumberParameters < 2
        || x->ExceptionInformation[0] > 1       /* not for executing */
        || c->Eip < sImageLo || c->Eip >= sImageHi)
        return EXCEPTION_CONTINUE_SEARCH;
    fault = x->ExceptionInformation[1];
    if (!GbaTarget(fault, &to))
        return EXCEPTION_CONTINUE_SEARCH;
    if (sStep.count != 0 && (sStep.thread != GetCurrentThreadId()
                             || sStep.eip != c->Eip || sStep.count >= 2))
        return EXCEPTION_CONTINUE_SEARCH;
    if (!FindRegister(c, fault, (int32_t)(to - fault), &reg, &amount, &isString))
        return EXCEPTION_CONTINUE_SEARCH;
    r = RegPtr(c, reg);
    if (r == NULL || (sStep.count != 0 && sStep.r[0].reg == reg))
        return EXCEPTION_CONTINUE_SEARCH;

    sStep.thread = GetCurrentThreadId();
    sStep.eip = c->Eip;
    sStep.isString = isString;
    sStep.r[sStep.count].reg = reg;
    sStep.r[sStep.count].original = *r;
    *r += (DWORD)amount;
    sStep.r[sStep.count].modified = *r;
    sStep.count++;
    c->EFlags |= 0x100;                     /* stop after this instruction */
    NoteAccess(c->Eip, fault);
    return EXCEPTION_CONTINUE_EXECUTION;
}

static void InstallGbaFaults(void)
{
    const unsigned char *image = (const unsigned char *)GetModuleHandleA(NULL);
    const IMAGE_NT_HEADERS *nt = (const IMAGE_NT_HEADERS *)
        (image + ((const IMAGE_DOS_HEADER *)image)->e_lfanew);

    sImageLo = (uintptr_t)image;
    sImageHi = sImageLo + nt->OptionalHeader.SizeOfImage;
    sScratch = VirtualAlloc(NULL, SCRATCH_SIZE, MEM_RESERVE | MEM_COMMIT,
                            PAGE_READWRITE);
    if (sScratch != NULL)
        AddVectoredExceptionHandler(1, GbaFaultHandler);
}

'''
    start = '/* Returns only if the window is already usable'
    call = '    InstallCrashLog();\n\n'
    assert s.count(start) == 1 and s.count(call) == 1
    s = s.replace(start, code + start)
    s = s.replace(call, '    InstallCrashLog();\n    InstallGbaFaults();\n\n')
    s = s.replace('#include <stdarg.h>\n', '#include <stdarg.h>\n#include <stdint.h>\n', 1)
    io.open(path, 'w', encoding='utf-8', newline='\n').write(s)
PY
run fixmem python3 "$KB/fixmem.py"
mkdir -p "$KB/menu"
cat > "$KB/menu/menu.inc" <<'MENUINC_EOF'
/* In-game settings menu.  Included by host_sdl.c, so it shares the window,
 * renderer and pad handles that file owns.
 *
 * Open with Esc or F1, or on a gamepad with the right stick click (or Guide).
 * The game is frozen while the menu is up: the menu is a loop run from the
 * frame boundary, so the game simply does not get its next frame until it
 * returns.  Settings live in katam-settings.ini next to the program. */

#include "menu_font.h"

/* The UDP link (platform/native/mp_native.c). */
int PortNetHost(int port);
int PortNetHostCode(int port);
const char *PortNetCode(void);
int PortNetPeerCode(const char *code);
void PortNetSetRelay(int on);
int PortNetJoin(const char *addr, int port);
void PortNetStop(void);
void PortNetService(void);
int PortNetActive(void);
int PortNetUp(void);
const char *PortNetStatus(void);
void PortNetDebug(char *out, int size);

#define MENU_W 480
#define MENU_H 320

#define BIND_ACTIONS 10
#define BIND_SLOTS 2
#define BPAD_NONE (-1)
#define BPAD_LT 100
#define BPAD_RT 101
#define CAPTURE_MS 6000

enum { SCALING_PIXEL, SCALING_FIT, SCALING_STRETCH, SCALING_COUNT };

static const struct { const char *name; u16 bit; } kActions[BIND_ACTIONS] = {
    { "Up",     DPAD_UP       }, { "Down",   DPAD_DOWN     },
    { "Left",   DPAD_LEFT     }, { "Right",  DPAD_RIGHT    },
    { "A",      A_BUTTON      }, { "B",      B_BUTTON      },
    { "L",      L_BUTTON      }, { "R",      R_BUTTON      },
    { "Start",  START_BUTTON  }, { "Select", SELECT_BUTTON },
};

static const int kDefaultKeys[BIND_ACTIONS][BIND_SLOTS] = {
    { SDL_SCANCODE_UP,        SDL_SCANCODE_W },
    { SDL_SCANCODE_DOWN,      SDL_SCANCODE_S },
    { SDL_SCANCODE_LEFT,      SDL_SCANCODE_A },
    { SDL_SCANCODE_RIGHT,     SDL_SCANCODE_D },
    { SDL_SCANCODE_J,         SDL_SCANCODE_Z },
    { SDL_SCANCODE_K,         SDL_SCANCODE_X },
    { SDL_SCANCODE_Q,         0 },
    { SDL_SCANCODE_E,         0 },
    { SDL_SCANCODE_RETURN,    SDL_SCANCODE_KP_ENTER },
    { SDL_SCANCODE_BACKSPACE, SDL_SCANCODE_RSHIFT },
};

static const int kDefaultPad[BIND_ACTIONS][BIND_SLOTS] = {
    { SDL_CONTROLLER_BUTTON_DPAD_UP,       BPAD_NONE },
    { SDL_CONTROLLER_BUTTON_DPAD_DOWN,     BPAD_NONE },
    { SDL_CONTROLLER_BUTTON_DPAD_LEFT,     BPAD_NONE },
    { SDL_CONTROLLER_BUTTON_DPAD_RIGHT,    BPAD_NONE },
    { SDL_CONTROLLER_BUTTON_A,             SDL_CONTROLLER_BUTTON_B },
    { SDL_CONTROLLER_BUTTON_X,             SDL_CONTROLLER_BUTTON_Y },
    { SDL_CONTROLLER_BUTTON_LEFTSHOULDER,  BPAD_LT },
    { SDL_CONTROLLER_BUTTON_RIGHTSHOULDER, BPAD_RT },
    { SDL_CONTROLLER_BUTTON_START,         BPAD_NONE },
    { SDL_CONTROLLER_BUTTON_BACK,          BPAD_NONE },
};

static int sKeyBind[BIND_ACTIONS][BIND_SLOTS];
static int sPadBind[BIND_ACTIONS][BIND_SLOTS];
static int sScaling = SCALING_PIXEL;
static int sSmooth;
static int sShowFps;
static int sFps120;
static int sSmoothBg = 1, sSmoothObj = 1;
static int sDumpMid;
static int sSoundOn = 1;
static int sVolume = 100;
static int sSettingsDirty;
static int sNetHost = 1;                /* 1 = host, 0 = join */
static int sNetPort = 0;                /* 0 = random */
static char sNetAddr[64] = "";
static int sNetAuto;
static int sNetRelay = 1;               /* 1 = via relay (default), 0 = direct */
static int sEdit;                       /* 0, 1 = address, 2 = port */
static char sEditBuf[64];

static int sMenuRequested;
static int sMenuOpen;
static Uint64 sGridNext;        /* when the next real frame is due */

static void GridWait(Uint64 t)
{
    for (;;) {
        Uint64 now = SDL_GetPerformanceCounter();

        if (now >= t)
            break;
        if ((t - now) * 1000 / sPerfFreq > 2)
            SDL_Delay((Uint32)((t - now) * 1000 / sPerfFreq) - 1);
        else
            SDL_Delay(0);
    }
}
static int sInputBlocked;

static SDL_Texture *sMenuTexture;
static SDL_Texture *sFpsTexture;
static u32 sMenuPixels[MENU_W * MENU_H];

/* Defined further down in host_sdl.c. */
static void OpenPads(void);
extern float gPortAudioGain;
int PortRenderInterpolated(u32 *dest);
extern int gPortMidBg, gPortMidObj;

static void ApplyMid(void)
{
    gPortMidBg = sSmoothBg;
    gPortMidObj = sSmoothObj;
}

static void ApplyVsync(void)
{
    /* Two presents per game frame would make a vsynced 60 Hz display run the
     * game at half speed, so 120 fps always paces itself. */
    if (sRenderer != NULL)
        SDL_RenderSetVSync(sRenderer, sVsync && !sFps120);
}

static void ApplyScale(void);
static void ToggleFullscreen(void);

/* --- settings ------------------------------------------------------------ */

static int MenuClamp(int v, int lo, int hi)
{
    return v < lo ? lo : v > hi ? hi : v;
}

static void ApplyVolume(void)
{
    /* Squared, so that the middle of the slider sounds like the middle. */
    float v = (float)sVolume / 100.0f;

    gPortAudioGain = sSoundOn ? v * v : 0.0f;
}

static void DefaultBindings(int keys, int pad)
{
    if (keys)
        memcpy(sKeyBind, kDefaultKeys, sizeof(sKeyBind));
    if (pad)
        memcpy(sPadBind, kDefaultPad, sizeof(sPadBind));
}

static int SettingsPath(char *out, size_t size)
{
    char *base = SDL_GetBasePath();

    if (base == NULL)
        return 0;
    snprintf(out, size, "%skatam-settings.ini", base);
    SDL_free(base);
    return 1;
}

static void ApplySetting(const char *key, int v, int cliScale, int cliFull,
                         int cliVsync)
{
    int a, s;
    char tail;

    if (strcmp(key, "scale") == 0) {
        if (!cliScale) sScale = MenuClamp(v, 1, 16);
    } else if (strcmp(key, "fullscreen") == 0) {
        if (!cliFull) sFullscreen = v != 0;
    } else if (strcmp(key, "vsync") == 0) {
        if (!cliVsync) sVsync = v != 0;
    } else if (strcmp(key, "scaling") == 0) {
        sScaling = MenuClamp(v, 0, SCALING_COUNT - 1);
    } else if (strcmp(key, "smooth") == 0) {
        sSmooth = v != 0;
    } else if (strcmp(key, "fps120") == 0) {
        sFps120 = v != 0;
    } else if (strcmp(key, "smooth_bg") == 0) {
        sSmoothBg = v != 0;
    } else if (strcmp(key, "smooth_obj") == 0) {
        sSmoothObj = v != 0;
    } else if (strcmp(key, "show_fps") == 0) {
        sShowFps = v != 0;
    } else if (strcmp(key, "sound") == 0) {
        sSoundOn = v != 0;
    } else if (strcmp(key, "net_host") == 0) {
        sNetHost = v != 0;
    } else if (strcmp(key, "net_relay") == 0) {
        sNetRelay = v != 0;
    } else if (strcmp(key, "net_port2") == 0) {
        sNetPort = MenuClamp(v, 0, 65535);
    } else if (strcmp(key, "volume") == 0) {
        sVolume = MenuClamp(v, 0, 100);
    } else if (sscanf(key, "key.%d.%d%c", &a, &s, &tail) == 2) {
        if (a >= 0 && a < BIND_ACTIONS && s >= 0 && s < BIND_SLOTS
         && v >= 0 && v < SDL_NUM_SCANCODES)
            sKeyBind[a][s] = v;
    } else if (sscanf(key, "pad.%d.%d%c", &a, &s, &tail) == 2) {
        if (a >= 0 && a < BIND_ACTIONS && s >= 0 && s < BIND_SLOTS
         && v >= BPAD_NONE && v <= BPAD_RT)
            sPadBind[a][s] = v;
    }
}

/* Command-line options win over the file. */
static void MenuLoadSettings(int argc, char **argv)
{
    char path[1100], text[4096];
    int cliScale = 0, cliFull = 0, cliVsync = 0;
    SDL_RWops *f;
    size_t n;
    char *line;
    int i;

    for (i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--scale") == 0) cliScale = 1;
        if (strcmp(argv[i], "--fullscreen") == 0) cliFull = 1;
        if (strcmp(argv[i], "--vsync") == 0) cliVsync = 1;
    }

    DefaultBindings(1, 1);
    if (SettingsPath(path, sizeof(path))
     && (f = SDL_RWFromFile(path, "rb")) != NULL) {
        n = SDL_RWread(f, text, 1, sizeof(text) - 1);
        SDL_RWclose(f);
        text[n] = '\0';
        for (line = strtok(text, "\r\n"); line != NULL;
             line = strtok(NULL, "\r\n")) {
            char *eq = strchr(line, '=');

            if (eq == NULL)
                continue;
            *eq = '\0';
            if (strcmp(line, "net_addr") == 0) {
                snprintf(sNetAddr, sizeof(sNetAddr), "%s", eq + 1);
                continue;
            }
            ApplySetting(line, atoi(eq + 1), cliScale, cliFull, cliVsync);
        }
    }
    ApplyVolume();
    ApplyMid();

    /* --host [port]   --join address[:port]   start the link at launch */
    for (i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--host") == 0) {
            sNetAuto = 1;
            sNetHost = 1;
            if (i + 1 < argc && argv[i + 1][0] != '-')
                sNetPort = MenuClamp(atoi(argv[++i]), 0, 65535);
        } else if (strcmp(argv[i], "--join") == 0 && i + 1 < argc) {
            char *colon;

            sNetAuto = 1;
            sNetHost = 0;
            snprintf(sNetAddr, sizeof(sNetAddr), "%s", argv[++i]);
            colon = strrchr(sNetAddr, ':');
            if (colon != NULL) {
                *colon = '\0';
                sNetPort = MenuClamp(atoi(colon + 1), 1, 65535);
            }
        }
    }
}

/* Called once a frame by host_sdl.c: starts the link the command line asked
 * for, and logs the link's state when it changes. */
/* An address with dots or a colon is an IP, not a room code: go direct. */
static void NetPickMode(void)
{
    if (!sNetHost && (strchr(sNetAddr, '.') != NULL || strchr(sNetAddr, ':') != NULL))
        sNetRelay = 0;
    PortNetSetRelay(sNetRelay);
}

static void NetAutoStart(void)
{
    static char last[160];
    static unsigned ticks;
    const char *st;

    if (sNetAuto) {
        sNetAuto = 0;
        NetPickMode();
        if (sNetHost)
            PortNetHostCode(sNetPort);
        else
            PortNetJoin(sNetAddr, sNetPort);
    }
    if (PortNetUp() && ++ticks % 180 == 0) {
        char dbg[400];

        PortNetDebug(dbg, sizeof(dbg));
        PortLog("[katam-port] online debug: %s", dbg);
    }
    st = PortNetStatus();
    if (PortNetActive() && strcmp(st, last) != 0) {
        snprintf(last, sizeof(last), "%s", st);
        PortLog("[katam-port] online: %s", st);
    }
}

static void MenuSaveSettings(void)
{
    char path[1100], text[4096];
    SDL_RWops *f;
    int n, a, s;

    sSettingsDirty = 0;
    if (!SettingsPath(path, sizeof(path)))
        return;
    n = snprintf(text, sizeof(text),
                 "scale=%d\r\nfullscreen=%d\r\nvsync=%d\r\nscaling=%d\r\n"
                 "smooth=%d\r\nshow_fps=%d\r\nsound=%d\r\nvolume=%d\r\nfps120=%d\r\nsmooth_bg=%d\r\nsmooth_obj=%d\r\n",
                 sScale, sFullscreen, sVsync, sScaling, sSmooth, sShowFps,
                 sSoundOn, sVolume, sFps120, sSmoothBg, sSmoothObj);
    n += snprintf(text + n, sizeof(text) - n,
                  "net_host=%d\r\nnet_relay=%d\r\nnet_port2=%d\r\nnet_addr=%s\r\n",
                  sNetHost, sNetRelay, sNetPort, sNetAddr);
    for (a = 0; a < BIND_ACTIONS; a++)
        for (s = 0; s < BIND_SLOTS; s++)
            n += snprintf(text + n, sizeof(text) - n,
                          "key.%d.%d=%d\r\npad.%d.%d=%d\r\n",
                          a, s, sKeyBind[a][s], a, s, sPadBind[a][s]);
    f = SDL_RWFromFile(path, "wb");
    if (f == NULL) {
        PortError("[katam-port] cannot save settings: %s", SDL_GetError());
        return;
    }
    SDL_RWwrite(f, text, 1, (size_t)n);
    SDL_RWclose(f);
}

/* Forget a pad that was unplugged, so that plugging it back in works. */
static void ClosePad(SDL_JoystickID id)
{
    int p;

    for (p = 0; p < 4; p++) {
        if (sPads[p] != NULL
         && SDL_JoystickInstanceID(SDL_GameControllerGetJoystick(sPads[p])) == id) {
            SDL_GameControllerClose(sPads[p]);
            sPads[p] = NULL;
        }
    }
}

/* --- bindings ------------------------------------------------------------ */

static int PadDown(SDL_GameController *c, int code)
{
    if (code == BPAD_NONE)
        return 0;
    if (code == BPAD_LT)
        return SDL_GameControllerGetAxis(c, SDL_CONTROLLER_AXIS_TRIGGERLEFT) > 16384;
    if (code == BPAD_RT)
        return SDL_GameControllerGetAxis(c, SDL_CONTROLLER_AXIS_TRIGGERRIGHT) > 16384;
    return SDL_GameControllerGetButton(c, (SDL_GameControllerButton)code);
}

static u16 MenuReadKeys(const Uint8 *keys)
{
    u16 down = 0;
    int a, s;

    for (a = 0; a < BIND_ACTIONS; a++)
        for (s = 0; s < BIND_SLOTS; s++)
            if (sKeyBind[a][s] != 0 && keys[sKeyBind[a][s]])
                down |= kActions[a].bit;
    return down;
}

static u16 MenuReadPad(SDL_GameController *c)
{
    u16 down = 0;
    int a, s;

    for (a = 0; a < BIND_ACTIONS; a++)
        for (s = 0; s < BIND_SLOTS; s++)
            if (PadDown(c, sPadBind[a][s]))
                down |= kActions[a].bit;
    return down;
}

/* The key that closed the menu is usually still held.  Show the game nothing
 * until everything has been let go, or "Resume" would also press Start. */
static u16 MenuFilterInput(u16 down)
{
    if (sInputBlocked) {
        if (down == 0)
            sInputBlocked = 0;
        return 0;
    }
    return down;
}

static int MenuKeyIsBound(SDL_Scancode code)
{
    int a, s;

    for (a = 0; a < BIND_ACTIONS; a++)
        for (s = 0; s < BIND_SLOTS; s++)
            if (sKeyBind[a][s] == (int)code)
                return 1;
    return 0;
}

/* --- video --------------------------------------------------------------- */

static void ApplyVideo(void)
{
    if (sTexture != NULL)
        SDL_SetTextureScaleMode(sTexture, sSmooth ? SDL_ScaleModeLinear
                                                  : SDL_ScaleModeNearest);
}

static void FitRect(int outW, int outH, int w, int h, int integer,
                    SDL_Rect *r)
{
    int k = outW / w < outH / h ? outW / w : outH / h;

    if (integer && k >= 1) {
        r->w = w * k;
        r->h = h * k;
    } else if (outW * h <= outH * w) {
        r->w = outW;
        r->h = outW * h / w;
    } else {
        r->h = outH;
        r->w = outH * w / h;
    }
    r->x = (outW - r->w) / 2;
    r->y = (outH - r->h) / 2;
}

/* --- text ---------------------------------------------------------------- */

static void Fill(u32 *px, int pw, int ph, int x, int y, int w, int h, u32 c)
{
    int i, j;

    for (j = y < 0 ? 0 : y; j < y + h && j < ph; j++)
        for (i = x < 0 ? 0 : x; i < x + w && i < pw; i++)
            px[j * pw + i] = c;
}

static void Text(u32 *px, int pw, int ph, int x, int y, const char *s, u32 c)
{
    for (; *s != '\0'; s++, x += FONT_W) {
        int g = (unsigned char)*s;
        int i, j;

        if (g < 32 || g > 126)
            g = '?';
        for (j = 0; j < FONT_H && y + j < ph; j++) {
            for (i = 0; i < FONT_W && x + i < pw; i++) {
                int byte = kFont[g - 32][j * FONT_STRIDE + i / 2];
                int a = ((i & 1) ? byte & 15 : byte >> 4) * 17;
                u32 d, out;
                int k;

                if (a == 0 || x + i < 0 || y + j < 0)
                    continue;
                d = px[(y + j) * pw + x + i];
                out = d & 0xFF000000u;
                for (k = 0; k < 24; k += 8) {
                    int from = (d >> k) & 255, to = (c >> k) & 255;

                    out |= (u32)((from * (255 - a) + to * a) / 255) << k;
                }
                px[(y + j) * pw + x + i] = out;
            }
        }
    }
}

/* Draw the last game frame, and the frame counter when it is wanted. */
static void MenuDrawGame(void)
{
    static Uint32 since;
    static int frames;
    int outW = 0, outH = 0;
    SDL_Rect r;

    SDL_SetRenderDrawColor(sRenderer, 0, 0, 0, 255);
    SDL_RenderClear(sRenderer);
    SDL_GetRendererOutputSize(sRenderer, &outW, &outH);
    if (outW <= 0 || outH <= 0)
        return;
    if (sScaling == SCALING_STRETCH) {
        r.x = r.y = 0;
        r.w = outW;
        r.h = outH;
    } else {
        FitRect(outW, outH, PORT_SCREEN_W, PORT_SCREEN_H,
                sScaling == SCALING_PIXEL, &r);
    }
    SDL_RenderCopy(sRenderer, sTexture, NULL, &r);

    if (!sMenuOpen) {
        static u32 px[72 * 22];
        Uint32 now = SDL_GetTicks();

        frames++;
        if (sFpsTexture == NULL) {
            sFpsTexture = SDL_CreateTexture(sRenderer, SDL_PIXELFORMAT_ARGB8888,
                                            SDL_TEXTUREACCESS_STREAMING, 72, 22);
            if (sFpsTexture != NULL) {
                SDL_SetTextureBlendMode(sFpsTexture, SDL_BLENDMODE_BLEND);
                Fill(px, 72, 22, 0, 0, 72, 22, 0xB0000000u);
                Text(px, 72, 22, 4, 2, "-- FPS", 0xFFFFFFFFu);
                SDL_UpdateTexture(sFpsTexture, NULL, px, 72 * 4);
            }
        }
        if (now - since >= 500) {
            char s[16];
            int fps = (int)((frames * 1000u + (now - since) / 2) / (now - since));

            snprintf(s, sizeof(s), "%d FPS", fps > 9999 ? 9999 : fps);
            Fill(px, 72, 22, 0, 0, 72, 22, 0xB0000000u);
            Text(px, 72, 22, 4, 2, s, 0xFFFFFFFFu);
            if (sFpsTexture != NULL)
                SDL_UpdateTexture(sFpsTexture, NULL, px, 72 * 4);
            since = now;
            frames = 0;
        }
        if (sShowFps && sFpsTexture != NULL) {
            int k = outH / 240 > 1 ? outH / 240 : 1;
            SDL_Rect f;

            f.x = f.y = 4 * k;
            f.w = 72 * k;
            f.h = 22 * k;
            SDL_RenderCopy(sRenderer, sFpsTexture, NULL, &f);
        }
    }
}

/* --- the menu ------------------------------------------------------------ */

enum {
    PAGE_MAIN, PAGE_DISPLAY, PAGE_SOUND, PAGE_KEYS, PAGE_PAD,
    PAGE_QUIT, PAGE_RESET, PAGE_FPS, PAGE_ONLINE
};

static int sPage, sRow, sColumn;
static int sMainRow;
static int sCapture;
static Uint32 sCaptureAt;
static int sEnlarged, sSizeChanged, sPrevW, sPrevH;
static int sCloseMenu;

static const char *const kMainItems[] = {
    "Resume game", "Display", "Frame rate", "Online play", "Sound",
    "Keyboard controls", "Gamepad controls", "Reset all settings",
    "Quit game",
};
static const char *const kOnlineItems[] = {
    "Role", "Via", "Address", "Friend", "Port", "Connect", "Back",
};
static const char *const kDisplayItems[] = {
    "Display mode", "Window size", "Scaling", "Filter", "VSync",
    "Show FPS", "Back",
};
static const char *const kSoundItems[] = { "Sound", "Volume", "Back" };
static const char *const kFpsItems[] = {
    "Frame rate", "Smooth backgrounds", "Smooth sprites", "Back",
};

static int RowCount(void)
{
    switch (sPage) {
    case PAGE_MAIN:    return 9;
    case PAGE_ONLINE:  return sNetRelay ? 5 : 7;
    case PAGE_DISPLAY: return 7;
    case PAGE_FPS:     return 4;
    case PAGE_SOUND:   return 3;
    case PAGE_KEYS:
    case PAGE_PAD:     return BIND_ACTIONS + 2;
    default:           return 2;
    }
}

static int MaxScale(void)
{
    SDL_Rect area;
    int display = SDL_GetWindowDisplayIndex(sWindow);
    int k = 6;

    if (display >= 0 && SDL_GetDisplayUsableBounds(display, &area) == 0) {
        int w = area.w / PORT_SCREEN_W;
        int h = (area.h - 32) / PORT_SCREEN_H;     /* room for a title bar */

        k = w < h ? w : h;
    }
    return MenuClamp(k, 1, 16);
}

/* The menu is unreadable in a 240x160 window, so it never draws in one. */
static void SizeWindowForMenu(void)
{
    int k = sScale < 2 ? 2 : sScale;

    if (sFullscreen)
        return;
    SDL_SetWindowSize(sWindow, PORT_SCREEN_W * k, PORT_SCREEN_H * k);
    SDL_SetWindowPosition(sWindow, SDL_WINDOWPOS_CENTERED,
                          SDL_WINDOWPOS_CENTERED);
}

static void GoTo(int page)
{
    if (sPage == PAGE_MAIN)
        sMainRow = sRow;
    sPage = page;
    sRow = page == PAGE_MAIN ? sMainRow : 0;
    sColumn = 0;
    if (page == PAGE_QUIT || page == PAGE_RESET)
        sRow = 0;               /* "No" */
}

static void Back(void)
{
    if (sPage == PAGE_MAIN)
        sCloseMenu = 1;
    else
        GoTo(PAGE_MAIN);
}

static void ResetAll(void)
{
    DefaultBindings(1, 1);
    sScaling = SCALING_PIXEL;
    sSmooth = sShowFps = sFps120 = 0;
    sSmoothBg = sSmoothObj = 1;
    ApplyMid();
    sSoundOn = 1;
    sVolume = 100;
    sVsync = 0;
    ApplyVsync();
    if (sFullscreen)
        ToggleFullscreen();
    sScale = 3;
    sSizeChanged = 1;
    SizeWindowForMenu();
    ApplyVolume();
    ApplyVideo();
    sSettingsDirty = 1;
}

/* Left and right on a setting; dir is -1 or +1. */
/* Online rows: Role, Via, Address, Friend, Port, Connect, Back.  The relay
 * needs no friend code and no port, so those two are hidden there. */
static int OnlineRow(int row)
{
    static const int kRelay[5] = { 0, 1, 2, 5, 6 };

    return sNetRelay ? kRelay[row] : row;
}

static void Change(int dir)
{
    if (sPage == PAGE_DISPLAY) {
        switch (sRow) {
        case 0:
            ToggleFullscreen();
            if (!sFullscreen)
                SizeWindowForMenu();
            break;
        case 1: {
            int max, next;

            if (sFullscreen)
                return;
            max = MaxScale();
            next = MenuClamp(sScale + dir, 1, max);
            if (next == sScale)
                return;
            sScale = next;
            sSizeChanged = 1;
            SizeWindowForMenu();
            break;
        }
        case 2:
            sScaling = (sScaling + SCALING_COUNT + dir) % SCALING_COUNT;
            break;
        case 3:
            sSmooth = !sSmooth;
            ApplyVideo();
            break;
        case 4:
            sVsync = !sVsync;
            ApplyVsync();
            break;
        case 5:
            sShowFps = !sShowFps;
            break;
        default:
            return;
        }
        sSettingsDirty = 1;
    } else if (sPage == PAGE_FPS) {
        switch (sRow) {
        case 0:
            sFps120 = !sFps120;
            sGridNext = 0;
            ApplyVsync();
            break;
        case 1: sSmoothBg = !sSmoothBg;   break;
        case 2: sSmoothObj = !sSmoothObj; break;
        default:
            return;
        }
        ApplyMid();
        sSettingsDirty = 1;
    } else if (sPage == PAGE_SOUND) {
        if (sRow == 0)
            sSoundOn = !sSoundOn;
        else if (sRow == 1)
            sVolume = MenuClamp(sVolume + dir * 10, 0, 100);
        else
            return;
        ApplyVolume();
        sSettingsDirty = 1;
    } else if (sPage == PAGE_ONLINE) {
        int id = OnlineRow(sRow);

        if (PortNetActive())
            return;                     /* disconnect first */
        if (id == 0)
            sNetHost = !sNetHost;
        else if (id == 1)
            sNetRelay = !sNetRelay;
        else if (id == 4)
            sNetPort = sNetPort == 0 && dir > 0 ? 7777
                     : MenuClamp(sNetPort + dir, 0, 65535);
        else
            return;
        sSettingsDirty = 1;
        if (sRow >= RowCount())
            sRow = RowCount() - 1;
    } else if ((sPage == PAGE_KEYS || sPage == PAGE_PAD) && sRow < BIND_ACTIONS) {
        sColumn = MenuClamp(sColumn + dir, 0, BIND_SLOTS - 1);
    }
}

static void Activate(void)
{
    switch (sPage) {
    case PAGE_MAIN:
        switch (sRow) {
        case 0: sCloseMenu = 1;     break;
        case 1: GoTo(PAGE_DISPLAY); break;
        case 2: GoTo(PAGE_FPS);     break;
        case 3: GoTo(PAGE_ONLINE);  break;
        case 4: GoTo(PAGE_SOUND);   break;
        case 5: GoTo(PAGE_KEYS);    break;
        case 6: GoTo(PAGE_PAD);     break;
        case 7: GoTo(PAGE_RESET);   break;
        case 8: GoTo(PAGE_QUIT);    break;
        }
        break;
    case PAGE_ONLINE: {
        int id = OnlineRow(sRow);

        if (id == 6) {
            Back();
        } else if (id == 0 || id == 1) {
            Change(1);
        } else if (id == 2 && sNetHost) {
            /* the host's own room code: Enter copies it */
            if (PortNetCode()[0] != '\0')
                SDL_SetClipboardText(PortNetCode());
        } else if (id == 3 && !sNetHost) {
            /* the joiner's own code, for the host: Enter copies it */
            if (PortNetCode()[0] != '\0')
                SDL_SetClipboardText(PortNetCode());
        } else if (id == 3 && sNetHost) {
            if (PortNetActive()) {      /* type the friend's code */
                sEditBuf[0] = '\0';
                sEdit = 3;
                SDL_StartTextInput();
            }
        } else if (id == 2 || id == 4) {
            if (PortNetActive())
                break;                  /* disconnect first */
            if (id == 2)
                snprintf(sEditBuf, sizeof(sEditBuf), "%s", sNetAddr);
            else
                snprintf(sEditBuf, sizeof(sEditBuf), "%d", sNetPort);
            sEdit = id == 2 ? 1 : 2;
            SDL_StartTextInput();
        } else if (PortNetActive()) {
            PortNetStop();
        } else {
            sSettingsDirty = 1;
            NetPickMode();
            if (sNetHost) {
                if (PortNetHostCode(sNetPort) && PortNetCode()[0] != '\0')
                    SDL_SetClipboardText(PortNetCode());
            } else {
                PortNetJoin(sNetAddr, sNetPort);
            }
        }
        break;
    }
    case PAGE_DISPLAY:
    case PAGE_FPS:
    case PAGE_SOUND:
        if (sRow == RowCount() - 1)
            Back();
        else if (sPage == PAGE_DISPLAY && sRow == 1
              && sScale >= MaxScale() && !sFullscreen) {
            sScale = 1;         /* Enter wraps round; left and right do not */
            sSizeChanged = sSettingsDirty = 1;
            SizeWindowForMenu();
        } else if (sPage == PAGE_SOUND && sRow == 1 && sVolume >= 100) {
            sVolume = 0;
            sSettingsDirty = 1;
            ApplyVolume();
        } else {
            Change(1);
        }
        break;
    case PAGE_KEYS:
    case PAGE_PAD:
        if (sRow < BIND_ACTIONS) {
            sCapture = 1;
            sCaptureAt = SDL_GetTicks();
        } else if (sRow == BIND_ACTIONS) {
            DefaultBindings(sPage == PAGE_KEYS, sPage == PAGE_PAD);
            sSettingsDirty = 1;
        } else {
            Back();
        }
        break;
    case PAGE_QUIT:
        if (sRow == 1) {
            if (sSettingsDirty)
                MenuSaveSettings();
            Shutdown(0);        /* writes the save file; does not return */
        }
        Back();
        break;
    case PAGE_RESET:
        if (sRow == 1)
            ResetAll();
        Back();
        break;
    }
}

/* Put `code` in the selected cell and take it away from everywhere else, so
 * one button never does two things. */
static void Bind(int (*table)[BIND_SLOTS], int code, int empty)
{
    int a, s;

    if (code != empty)
        for (a = 0; a < BIND_ACTIONS; a++)
            for (s = 0; s < BIND_SLOTS; s++)
                if (table[a][s] == code)
                    table[a][s] = empty;
    table[sRow][sColumn] = code;
    sSettingsDirty = 1;
}

static void ClearCell(void)
{
    if (sRow >= BIND_ACTIONS)
        return;
    if (sPage == PAGE_KEYS)
        Bind(sKeyBind, 0, 0);
    else if (sPage == PAGE_PAD)
        Bind(sPadBind, BPAD_NONE, BPAD_NONE);
}

static void Move(int dir)
{
    sRow = (sRow + RowCount() + dir) % RowCount();
}

/* --- drawing ------------------------------------------------------------- */

#define C_PANEL  0xF0181A2Eu
#define C_BAR    0xFFB0306Au
#define C_SELECT 0xFF3B4180u
#define C_CELL   0xFFE0A020u
#define C_TEXT   0xFFFFFFFFu
#define C_VALUE  0xFF9FD8FFu
#define C_DIM    0xFF9A9CB8u

static void Put(int x, int y, const char *s, u32 c)
{
    Text(sMenuPixels, MENU_W, MENU_H, x, y, s, c);
}

static void Box(int x, int y, int w, int h, u32 c)
{
    Fill(sMenuPixels, MENU_W, MENU_H, x, y, w, h, c);
}

static void PutCentred(int y, const char *s, u32 c)
{
    Put((MENU_W - (int)strlen(s) * FONT_W) / 2, y, s, c);
}

static const char *KeyName(int code)
{
    const char *n;

    if (code == 0)
        return "---";
    n = SDL_GetScancodeName((SDL_Scancode)code);
    return n != NULL && n[0] != '\0' ? n : "?";
}

static const char *PadName(int code)
{
    static const char *const names[] = {
        "A", "B", "X", "Y", "Back", "Guide", "Start", "L stick", "R stick",
        "LB", "RB", "D-Up", "D-Down", "D-Left", "D-Right",
    };

    if (code == BPAD_NONE) return "---";
    if (code == BPAD_LT)   return "LT";
    if (code == BPAD_RT)   return "RT";
    if (code < (int)(sizeof(names) / sizeof(names[0])))
        return names[code];
    return "Extra";
}

static void ValueText(int row, char *out, size_t size)
{
    static const char *const scaling[] = {
        "Pixel perfect", "Fit window", "Stretch",
    };

    out[0] = '\0';
    if (sPage == PAGE_DISPLAY) {
        switch (row) {
        case 0: snprintf(out, size, "%s", sFullscreen ? "Fullscreen" : "Window"); break;
        case 1:
            if (sFullscreen)
                snprintf(out, size, "(window only)");
            else
                snprintf(out, size, "%dx  %dx%d", sScale,
                         PORT_SCREEN_W * sScale, PORT_SCREEN_H * sScale);
            break;
        case 2: snprintf(out, size, "%s", scaling[sScaling]); break;
        case 3: snprintf(out, size, "%s", sSmooth ? "Smooth" : "Sharp"); break;
        case 4: snprintf(out, size, "%s", !sVsync ? "Off" : sFps120 ? "On (not at 120)" : "On"); break;
        case 5: snprintf(out, size, "%s", sShowFps ? "On" : "Off"); break;
        }
    } else if (sPage == PAGE_FPS) {
        if (row == 0)
            snprintf(out, size, "%s", sFps120 ? "120 fps" : "60 fps");
        else if (row == 1)
            snprintf(out, size, "%s", sSmoothBg ? "On" : "Off");
        else if (row == 2)
            snprintf(out, size, "%s", sSmoothObj ? "On" : "Off");
    } else if (sPage == PAGE_ONLINE) {
        int id = OnlineRow(row);

        if (id == 0)
            snprintf(out, size, "%s", sNetHost ? "Host" : "Join");
        else if (id == 1)
            snprintf(out, size, "%s", sNetRelay ? "Relay (easy)" : "Direct (IP)");
        else if (id == 2)
            snprintf(out, size, "%.30s", sNetHost
                     ? (PortNetCode()[0] ? PortNetCode() : "(made on Connect)")
                     : sNetAddr[0] ? sNetAddr : "(room code - Enter)");
        else if (id == 3)
            snprintf(out, size, "%.30s", sNetHost
                     ? (PortNetActive() ? "(Enter: type theirs)" : "(after Connect)")
                     : (PortNetCode()[0] ? PortNetCode() : "(made on Connect)"));
        else if (id == 4)
            snprintf(out, size, sNetPort ? "%d" : "Random", sNetPort);
    } else if (sPage == PAGE_SOUND) {
        if (row == 0)
            snprintf(out, size, "%s", sSoundOn ? "On" : "Off");
        else if (row == 1)
            snprintf(out, size, "%.*s%.*s %3d%%", sVolume / 10, "##########",
                     10 - sVolume / 10, "----------", sVolume);
    }
}

static void DrawMenu(void)
{
    static const char *const titles[] = {
        "PAUSED", "DISPLAY", "SOUND", "KEYBOARD CONTROLS",
        "GAMEPAD CONTROLS", "QUIT GAME", "RESET SETTINGS", "FRAME RATE",
        "ONLINE PLAY",
    };
    int i;

    memset(sMenuPixels, 0, sizeof(sMenuPixels));
    Box(14, 6, MENU_W - 28, MENU_H - 12, C_BAR);
    Box(16, 8, MENU_W - 32, MENU_H - 16, C_PANEL);
    Box(16, 8, MENU_W - 32, 28, C_BAR);
    PutCentred(13, titles[sPage], C_TEXT);

    if (sPage == PAGE_KEYS || sPage == PAGE_PAD) {
        Put(40, 40, "Game button", C_DIM);
        Put(172, 40, sPage == PAGE_KEYS ? "Key 1" : "Button 1", C_DIM);
        Put(316, 40, sPage == PAGE_KEYS ? "Key 2" : "Button 2", C_DIM);
        for (i = 0; i < BIND_ACTIONS + 2; i++) {
            int y = 58 + i * 18;
            int s;

            if (i == sRow)
                Box(24, y, MENU_W - 48, 18, C_SELECT);
            if (i >= BIND_ACTIONS) {
                Put(40, y, i == BIND_ACTIONS ? "Restore defaults" : "Back", C_TEXT);
                continue;
            }
            Put(40, y, kActions[i].name, C_TEXT);
            for (s = 0; s < BIND_SLOTS; s++) {
                int x = 172 + s * 144;
                int here = i == sRow && s == sColumn;
                const char *name = sPage == PAGE_KEYS
                    ? KeyName(sKeyBind[i][s]) : PadName(sPadBind[i][s]);
                char cut[15];

                snprintf(cut, sizeof(cut), "%s", name);
                if (here)
                    Box(x - 4, y, 136, 18, C_CELL);
                Put(x, y, cut, here ? 0xFF000000u : C_VALUE);
            }
        }
        PutCentred(286, "Enter/A: change    Del/X: clear    Esc/B: back", C_DIM);
    } else if (sPage == PAGE_QUIT || sPage == PAGE_RESET) {
        if (sPage == PAGE_QUIT) {
            PutCentred(70, "Quit the game?", C_TEXT);
            PutCentred(94, "Progress since the last in-game save", C_DIM);
            PutCentred(112, "will be lost.", C_DIM);
        } else {
            PutCentred(70, "Reset all settings and controls", C_TEXT);
            PutCentred(94, "to their defaults?", C_TEXT);
        }
        for (i = 0; i < 2; i++) {
            int y = 160 + i * 28;

            if (i == sRow)
                Box(160, y - 3, 160, 24, C_SELECT);
            PutCentred(y, i == 0 ? "No" : "Yes", C_TEXT);
        }
    } else {
        const char *const *items = sPage == PAGE_MAIN ? kMainItems
            : sPage == PAGE_DISPLAY ? kDisplayItems
            : sPage == PAGE_FPS ? kFpsItems
            : sPage == PAGE_ONLINE ? kOnlineItems : kSoundItems;

        for (i = 0; i < RowCount(); i++) {
            int y = 54 + i * (sPage == PAGE_MAIN || sPage == PAGE_ONLINE ? 24 : 28);
            char value[40];

            if (i == sRow)
                Box(32, y - 4, MENU_W - 64, sPage == PAGE_MAIN || sPage == PAGE_ONLINE ? 22 : 24, C_SELECT);
            if (sPage == PAGE_MAIN) {
                PutCentred(y, items[i], C_TEXT);
                continue;
            }
            Put(48, y, sPage == PAGE_ONLINE && OnlineRow(i) == 5 && PortNetActive()
                ? "Disconnect"
                : sPage == PAGE_ONLINE && OnlineRow(i) == 2 ? (sNetHost ? "Room code" : "Host's code")
                : sPage == PAGE_ONLINE && OnlineRow(i) == 3 ? (sNetHost ? "Friend's code" : "Your code")
                : sPage == PAGE_ONLINE ? kOnlineItems[OnlineRow(i)]
                : items[i], C_TEXT);
            ValueText(i, value, sizeof(value));
            if (value[0] != '\0') {
                Put(222, y, "<", i == sRow ? C_TEXT : C_DIM);
                Put(240, y, value, C_VALUE);
                Put(418, y, ">", i == sRow ? C_TEXT : C_DIM);
            }
        }
        if (sPage == PAGE_ONLINE) {
            char l1[64], l2[64];
            const char *st = PortNetStatus();
            size_t n = strlen(st), cut = n;

            if (n > 46) {
                cut = 46;
                while (cut > 20 && st[cut] != ' ')
                    cut--;
            }
            snprintf(l1, sizeof(l1), "%.*s", (int)cut, st);
            snprintf(l2, sizeof(l2), "%s", st + cut + (st[cut] == ' ' ? 1 : 0));
            PutCentred(226, l1, C_VALUE);
            if (l2[0] != '\0')
                PutCentred(240, l2, C_VALUE);
            PutCentred(258, sNetHost
                       ? "Connect makes a room code (copied). Send it."
                       : "Paste the host's room code, then Connect.", C_DIM);
            PutCentred(270, sNetRelay
                       ? "Relay works on any internet. Both need the same mode."
                       : sNetHost ? "Direct: if it won't connect, type the friend's code."
                       : "Direct: if it won't connect, send YOUR code to the host.", C_DIM);
        }
        PutCentred(286, sPage == PAGE_MAIN
                   ? "Arrows: move   Enter/A: select   Esc/B: resume"
                   : "Arrows: move/change   Esc/B: back", C_DIM);
    }

    if (sEdit) {
        char s[96];

        Box(46, 100, MENU_W - 92, 112, C_CELL);
        Box(48, 102, MENU_W - 96, 108, 0xFF101020u);
        PutCentred(118, sEdit == 3 ? "Friend's code (Ctrl+V pastes)"
                 : sEdit == 1 ? "Room code or IP (Ctrl+V pastes)"
                                   : "UDP port", C_TEXT);
        snprintf(s, sizeof(s), "%s%s", sEditBuf,
                 (SDL_GetTicks() / 400) % 2 ? "_" : " ");
        PutCentred(148, s, C_VALUE);
        PutCentred(184, "Enter: OK   Esc: cancel", C_DIM);
    }
    if (sCapture) {
        char s[64];
        int left = (int)(CAPTURE_MS - (SDL_GetTicks() - sCaptureAt) + 999) / 1000;

        Box(46, 100, MENU_W - 92, 112, C_CELL);
        Box(48, 102, MENU_W - 96, 108, 0xFF101020u);
        snprintf(s, sizeof(s), "Press a %s for  %s",
                 sPage == PAGE_KEYS ? "key" : "gamepad button",
                 kActions[sRow].name);
        PutCentred(122, s, C_TEXT);
        PutCentred(150, "Esc: cancel", C_DIM);
        snprintf(s, sizeof(s), "(cancels in %d)", MenuClamp(left, 0, 9));
        PutCentred(176, s, C_DIM);
    }
}

/* --- events -------------------------------------------------------------- */

static void MenuKey(const SDL_KeyboardEvent *k)
{
    SDL_Keycode sym = k->keysym.sym;
    SDL_Scancode code = k->keysym.scancode;

    if (sEdit) {
        size_t n = strlen(sEditBuf);

        if (sym == SDLK_ESCAPE) {
            sEdit = 0;
            SDL_StopTextInput();
        } else if (sym == SDLK_RETURN || sym == SDLK_KP_ENTER) {
            if (sEdit == 1)
                snprintf(sNetAddr, sizeof(sNetAddr), "%s", sEditBuf);
            else if (sEdit == 3)
                PortNetPeerCode(sEditBuf);
            else
                sNetPort = MenuClamp(atoi(sEditBuf), 0, 65535);
            sSettingsDirty = 1;
            sEdit = 0;
            SDL_StopTextInput();
        } else if (sym == SDLK_BACKSPACE && n > 0) {
            sEditBuf[n - 1] = '\0';
        } else if (sym == SDLK_v && (k->keysym.mod & KMOD_CTRL)) {
            char *clip = SDL_GetClipboardText();
            size_t i;

            for (i = 0; clip != NULL && clip[i] != '\0'
                     && n + 1 < sizeof(sEditBuf); i++) {
                char ch = clip[i];

                if ((ch >= '0' && ch <= '9') || ch == '.' || ch == ':'
                 || ch == '-' || (ch >= 'a' && ch <= 'z')
                 || (ch >= 'A' && ch <= 'Z')) {
                    if (sEdit == 2 && (ch < '0' || ch > '9'))
                        continue;
                    sEditBuf[n++] = ch;
                    sEditBuf[n] = '\0';
                }
            }
            SDL_free(clip);
        }
        return;
    }
    if (sCapture) {
        if (k->repeat)
            return;
        if (sym == SDLK_ESCAPE) {
            sCapture = 0;
        } else if (sPage == PAGE_KEYS && code != SDL_SCANCODE_UNKNOWN
                && sym != SDLK_F1 && sym != SDLK_F11 && sym != SDLK_F12) {
            Bind(sKeyBind, (int)code, 0);
            sCapture = 0;
        }
        return;
    }
    if ((k->keysym.mod & KMOD_ALT) && sym == SDLK_RETURN) {
        if (!k->repeat) {
            ToggleFullscreen();
            if (!sFullscreen)
                SizeWindowForMenu();
            sSettingsDirty = 1;
        }
        return;
    }
    switch (sym) {
    case SDLK_UP:    case SDLK_w: Move(-1);   break;
    case SDLK_DOWN:  case SDLK_s: Move(1);    break;
    case SDLK_LEFT:  case SDLK_a: Change(-1); break;
    case SDLK_RIGHT: case SDLK_d: Change(1);  break;
    default:
        if (k->repeat)
            break;
        if (sym == SDLK_RETURN || sym == SDLK_KP_ENTER || sym == SDLK_SPACE)
            Activate();
        else if (sym == SDLK_ESCAPE)
            Back();
        else if (sym == SDLK_F1)
            sCloseMenu = 1;
        else if (sym == SDLK_DELETE || sym == SDLK_BACKSPACE)
            ClearCell();
        else if (sym == SDLK_F11) {
            ToggleFullscreen();
            if (!sFullscreen)
                SizeWindowForMenu();
            sSettingsDirty = 1;
        }
        break;
    }
}

static void MenuPadButton(int button)
{
    if (sEdit) {
        if (button == SDL_CONTROLLER_BUTTON_B) {
            sEdit = 0;
            SDL_StopTextInput();
        }
        return;
    }
    if (sCapture) {
        if (button == SDL_CONTROLLER_BUTTON_GUIDE
         || button == SDL_CONTROLLER_BUTTON_RIGHTSTICK) {
            sCapture = 0;
        } else if (sPage == PAGE_PAD) {
            Bind(sPadBind, button, BPAD_NONE);
            sCapture = 0;
        } else if (button == SDL_CONTROLLER_BUTTON_B) {
            sCapture = 0;
        }
        return;
    }
    switch (button) {
    case SDL_CONTROLLER_BUTTON_DPAD_UP:    Move(-1);    break;
    case SDL_CONTROLLER_BUTTON_DPAD_DOWN:  Move(1);     break;
    case SDL_CONTROLLER_BUTTON_DPAD_LEFT:  Change(-1);  break;
    case SDL_CONTROLLER_BUTTON_DPAD_RIGHT: Change(1);   break;
    case SDL_CONTROLLER_BUTTON_A:          Activate();  break;
    case SDL_CONTROLLER_BUTTON_B:          Back();      break;
    case SDL_CONTROLLER_BUTTON_X:          ClearCell(); break;
    case SDL_CONTROLLER_BUTTON_START:
    case SDL_CONTROLLER_BUTTON_GUIDE:
    case SDL_CONTROLLER_BUTTON_RIGHTSTICK: sCloseMenu = 1; break;
    default: break;
    }
}

static void MenuPadAxis(int axis, int value)
{
    static int held[SDL_CONTROLLER_AXIS_MAX];
    int dir;

    if (axis < 0 || axis >= SDL_CONTROLLER_AXIS_MAX)
        return;
    dir = value > 16384 ? 1 : value < -16384 ? -1 : 0;
    if (dir == held[axis])
        return;
    held[axis] = dir;
    if (dir == 0)
        return;
    if (axis == SDL_CONTROLLER_AXIS_TRIGGERLEFT
     || axis == SDL_CONTROLLER_AXIS_TRIGGERRIGHT) {
        if (sCapture && sPage == PAGE_PAD) {
            Bind(sPadBind, axis == SDL_CONTROLLER_AXIS_TRIGGERLEFT
                 ? BPAD_LT : BPAD_RT, BPAD_NONE);
            sCapture = 0;
        }
    } else if (!sCapture) {
        if (axis == SDL_CONTROLLER_AXIS_LEFTY)
            Move(dir);
        else if (axis == SDL_CONTROLLER_AXIS_LEFTX)
            Change(dir);
    }
}

/* Which row, and which cell, is under the pointer.  Returns 0 for none. */
static int HitTest(int wx, int wy, int *row, int *column, int *dir)
{
    int winW, winH, outW, outH, x, y, i, step, top, height;
    SDL_Rect r;

    SDL_GetWindowSize(sWindow, &winW, &winH);
    SDL_GetRendererOutputSize(sRenderer, &outW, &outH);
    if (winW <= 0 || winH <= 0 || outW <= 0 || outH <= 0)
        return 0;
    FitRect(outW, outH, MENU_W, MENU_H, 0, &r);
    if (r.w <= 0 || r.h <= 0)
        return 0;
    x = (wx * outW / winW - r.x) * MENU_W / r.w;
    y = (wy * outH / winH - r.y) * MENU_H / r.h;

    if (sPage == PAGE_KEYS || sPage == PAGE_PAD) {
        top = 58; step = 18; height = 18;
    } else if (sPage == PAGE_QUIT || sPage == PAGE_RESET) {
        top = 157; step = 28; height = 24;
    } else if (sPage == PAGE_MAIN || sPage == PAGE_ONLINE) {
        top = 50; step = 24; height = 22;
    } else {
        top = 50; step = 28; height = 24;
    }
    if (x < 24 || x >= MENU_W - 24)
        return 0;
    for (i = 0; i < RowCount(); i++) {
        if (y >= top + i * step && y < top + i * step + height) {
            *row = i;
            *column = x >= 312 ? 1 : 0;
            *dir = x >= 218 && x < 240 ? -1 : 1;
            return 1;
        }
    }
    return 0;
}

static void MenuEvent(const SDL_Event *ev)
{
    int row, column, dir;

    switch (ev->type) {
    case SDL_QUIT:
        if (sSettingsDirty)
            MenuSaveSettings();
        Shutdown(0);
        break;
    case SDL_CONTROLLERDEVICEADDED:
        OpenPads();
        break;
    case SDL_CONTROLLERDEVICEREMOVED:
        ClosePad(ev->cdevice.which);
        break;
    case SDL_DROPFILE:
        SDL_free(ev->drop.file);
        break;
    case SDL_TEXTINPUT:
        if (sEdit) {
            const char *t = ev->text.text;
            size_t n = strlen(sEditBuf);

            for (; *t != '\0' && n + 1 < sizeof(sEditBuf); t++) {
                char ch = *t;

                if ((ch >= '0' && ch <= '9')
                 || (sEdit != 2 && (ch == '.' || ch == ':' || ch == '-'
                     || (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z')))) {
                    sEditBuf[n++] = ch;
                    sEditBuf[n] = '\0';
                }
            }
        }
        break;
    case SDL_KEYDOWN:
        MenuKey(&ev->key);
        break;
    case SDL_CONTROLLERBUTTONDOWN:
        MenuPadButton(ev->cbutton.button);
        break;
    case SDL_CONTROLLERAXISMOTION:
        MenuPadAxis(ev->caxis.axis, ev->caxis.value);
        break;
    case SDL_MOUSEMOTION:
        if (!sCapture && !sEdit
         && HitTest(ev->motion.x, ev->motion.y, &row, &column, &dir)) {
            sRow = row;
            if (sPage == PAGE_KEYS || sPage == PAGE_PAD)
                sColumn = column;
        }
        break;
    case SDL_MOUSEBUTTONDOWN:
        if (ev->button.button == SDL_BUTTON_RIGHT) {
            if (sCapture)
                sCapture = 0;
            else
                Back();
        } else if (ev->button.button == SDL_BUTTON_LEFT && !sCapture && !sEdit
                && HitTest(ev->button.x, ev->button.y, &row, &column, &dir)) {
            sRow = row;
            if (sPage == PAGE_KEYS || sPage == PAGE_PAD)
                sColumn = column;
            if ((sPage == PAGE_DISPLAY || sPage == PAGE_SOUND || sPage == PAGE_FPS
              || sPage == PAGE_ONLINE)
             && sRow < RowCount() - 1 && dir < 0)
                Change(-1);
            else
                Activate();
        }
        break;
    default:
        break;
    }
}

static void MenuRunIfRequested(void)
{
    SDL_Event ev;
    int cursor;

    if (!sMenuRequested)
        return;
    sMenuRequested = 0;

    if (sMenuTexture == NULL) {
        sMenuTexture = SDL_CreateTexture(sRenderer, SDL_PIXELFORMAT_ARGB8888,
                                         SDL_TEXTUREACCESS_STREAMING,
                                         MENU_W, MENU_H);
        if (sMenuTexture == NULL) {
            PortError("[katam-port] no menu texture: %s", SDL_GetError());
            return;
        }
        SDL_SetTextureBlendMode(sMenuTexture, SDL_BLENDMODE_BLEND);
        SDL_SetTextureScaleMode(sMenuTexture, SDL_ScaleModeLinear);
    }

    sMenuOpen = 1;
    sCloseMenu = sCapture = sEdit = 0;
    sPage = PAGE_MAIN;
    sRow = sColumn = sMainRow = 0;
    cursor = SDL_ShowCursor(SDL_QUERY);
    SDL_ShowCursor(SDL_ENABLE);

    sSizeChanged = sEnlarged = 0;
    SDL_GetWindowSize(sWindow, &sPrevW, &sPrevH);
    if (!sFullscreen && (sPrevW < MENU_W || sPrevH < MENU_H)) {
        SDL_SetWindowSize(sWindow, MENU_W, MENU_H);
        sEnlarged = 1;
    }

    while (!sCloseMenu) {
        int outW = 0, outH = 0;
        SDL_Rect r;

        while (!sCloseMenu && SDL_PollEvent(&ev))
            MenuEvent(&ev);
        if (sCapture && SDL_GetTicks() - sCaptureAt >= CAPTURE_MS)
            sCapture = 0;
        PortNetService();           /* keep the link alive while paused */

        MenuDrawGame();
        SDL_GetRendererOutputSize(sRenderer, &outW, &outH);
        if (outW > 0 && outH > 0) {
            SDL_SetRenderDrawBlendMode(sRenderer, SDL_BLENDMODE_BLEND);
            SDL_SetRenderDrawColor(sRenderer, 0, 0, 0, 140);
            SDL_RenderFillRect(sRenderer, NULL);
            SDL_SetRenderDrawBlendMode(sRenderer, SDL_BLENDMODE_NONE);
            DrawMenu();
            SDL_UpdateTexture(sMenuTexture, NULL, sMenuPixels, MENU_W * 4);
            FitRect(outW, outH, MENU_W, MENU_H, 0, &r);
            SDL_RenderCopy(sRenderer, sMenuTexture, NULL, &r);
        }
        SDL_RenderPresent(sRenderer);
        PortNativeSaveTick();
        SDL_Delay(15);
    }

    if (!sFullscreen) {
        if (sSizeChanged)
            ApplyScale();
        else if (sEnlarged)
            SDL_SetWindowSize(sWindow, sPrevW, sPrevH);
    }
    if (sSettingsDirty)
        MenuSaveSettings();
    SDL_ShowCursor(cursor);
    sMenuOpen = 0;
    sInputBlocked = 1;
    sNextFrame = 0;             /* restart the frame clock, do not catch up */
    sGridNext = 0;
}
MENUINC_EOF
cat > "$KB/menu/menu_font.h" <<'MENUFONT_EOF'
/* Glyphs rasterised from DejaVu Sans Mono (Bitstream Vera licence,
 * https://dejavu-fonts.github.io/License.html).  4-bit alpha, 2 per byte. */
#define FONT_W 9
#define FONT_H 18
#define FONT_STRIDE 5
static const unsigned char kFont[95][FONT_H * FONT_STRIDE] = {
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,3,244,0,0,0,3,244,0,0,0,3,244,0,0,0,3,244,0,0,0,3,244,0,0,0,2,243,0,0,0,1,242,0,0,0,0,0,0,0,0,0,0,0,0,0,3,244,0,0,0,3,244,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,139,11,128,0,0,139,11,128,0,0,139,11,128,0,0,139,11,128,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,4,208,93,0,0,8,144,153,0,0,12,96,197,0,47,255,255,255,240,0,77,5,208,0,0,138,8,144,0,0,183,11,96,0,255,255,255,255,32,3,224,78,0,0,7,160,138,0,0,11,112,182,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,161,0,0,0,0,161,0,0,0,92,253,129,0,4,244,163,118,0,8,176,161,0,0,7,225,161,0,0,1,222,230,32,0,0,5,221,229,0,0,0,161,142,0,0,0,161,79,16,8,114,162,172,0,1,141,254,145,0,0,0,161,0,0,0,0,161,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,26,235,32,0,0,138,23,160,0,0,180,2,208,0,0,137,23,160,2,32,26,235,37,187,48,0,40,200,32,0,43,164,43,234,16,17,0,168,26,128,0,0,210,4,176,0,0,167,25,128,0,0,43,234,16,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,109,255,96,0,2,245,0,0,0,3,242,0,0,0,0,202,0,0,0,5,238,96,0,0,30,86,226,6,192,124,0,172,7,176,139,0,30,137,128,110,16,5,254,32,29,179,21,237,16,2,174,235,93,144,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,2,242,0,0,0,2,242,0,0,0,2,242,0,0,0,2,242,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,30,48,0,0,0,139,0,0,0,1,229,0,0,0,6,224,0,0,0,10,176,0,0,0,12,144,0,0,0,13,128,0,0,0,12,144,0,0,0,10,176,0,0,0,6,224,0,0,0,1,229,0,0,0,0,139,0,0,0,0,30,48,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,62,16,0,0,0,10,144,0,0,0,4,225,0,0,0,0,230,0,0,0,0,186,0,0,0,0,156,0,0,0,0,141,0,0,0,0,156,0,0,0,0,186,0,0,0,0,230,0,0,0,4,225,0,0,0,10,144,0,0,0,62,16,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,208,0,0,7,129,209,120,0,0,91,235,80,0,0,91,235,80,0,7,129,209,120,0,0,0,208,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,2,242,0,0,0,2,242,0,0,0,2,242,0,0,95,255,255,255,96,0,2,242,0,0,0,2,242,0,0,0,2,242,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,5,248,0,0,0,6,246,0,0,0,10,208,0,0,0,14,80,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,111,255,96,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,6,246,0,0,0,6,246,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,186,0,0,0,3,243,0,0,0,10,176,0,0,0,63,48,0,0,0,171,0,0,0,2,244,0,0,0,9,192,0,0,0,47,64,0,0,0,156,0,0,0,1,229,0,0,0,8,208,0,0,0,30,96,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,76,253,80,0,3,247,22,243,0,9,208,0,202,0,13,144,0,157,0,15,132,228,127,0,15,116,228,127,16,15,128,0,127,0,13,144,0,157,0,9,208,0,202,0,3,247,6,243,0,0,93,253,80,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,74,251,0,0,3,181,187,0,0,0,0,187,0,0,0,0,187,0,0,0,0,187,0,0,0,0,187,0,0,0,0,187,0,0,0,0,187,0,0,0,0,187,0,0,0,0,187,0,0,0,255,255,255,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,2,173,235,64,0,12,178,24,243,0,7,0,0,232,0,0,0,0,218,0,0,0,4,245,0,0,0,29,176,0,0,0,189,16,0,0,10,226,0,0,0,142,48,0,0,7,228,0,0,0,13,255,255,251,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,2,141,235,64,0,8,98,23,243,0,0,0,0,232,0,0,0,0,217,0,0,0,24,227,0,0,47,254,80,0,0,0,22,245,0,0,0,0,172,0,0,0,0,173,0,11,65,22,247,0,4,190,236,96,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,63,208,0,0,0,205,208,0,0,8,169,208,0,0,62,41,208,0,0,199,9,208,0,7,192,9,208,0,47,64,9,208,0,79,255,255,255,80,0,0,9,208,0,0,0,9,208,0,0,0,9,208,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,7,255,255,241,0,7,208,0,0,0,7,208,0,0,0,7,208,0,0,0,7,254,235,64,0,6,81,41,243,0,0,0,0,218,0,0,0,0,172,0,0,0,0,218,0,10,65,41,244,0,4,190,235,48,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,42,238,128,0,1,234,33,116,0,8,208,0,0,0,13,128,0,0,0,15,123,237,128,0,15,230,20,232,0,15,176,0,142,0,13,144,0,127,0,10,176,0,142,0,3,246,20,232,0,0,92,253,128,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,15,255,255,253,0,0,0,0,233,0,0,0,5,243,0,0,0,11,192,0,0,0,31,112,0,0,0,127,16,0,0,0,218,0,0,0,3,245,0,0,0,9,224,0,0,0,30,128,0,0,0,95,48,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,109,237,112,0,6,245,20,246,0,11,176,0,187,0,10,176,0,187,0,4,229,20,228,0,0,111,255,112,0,7,228,20,232,0,14,128,0,143,0,14,128,0,143,0,10,228,19,234,0,1,141,253,129,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,141,252,80,0,8,228,22,243,0,14,128,0,201,0,15,96,0,173,0,14,128,0,207,0,8,227,22,239,0,0,141,235,126,0,0,0,0,140,0,0,0,0,216,0,4,97,42,225,0,0,142,234,32,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,6,246,0,0,0,6,246,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,6,246,0,0,0,6,246,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,6,246,0,0,0,6,246,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,5,248,0,0,0,6,246,0,0,0,10,208,0,0,0,14,80,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,74,80,0,2,141,233,32,22,206,165,0,0,95,178,0,0,0,22,206,165,0,0,0,2,141,233,32,0,0,0,74,80,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,95,255,255,255,96,0,0,0,0,0,0,0,0,0,0,95,255,255,255,96,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,90,64,0,0,0,41,238,131,0,0,0,4,174,198,16,0,0,1,191,96,0,4,174,198,16,41,238,131,0,0,90,80,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,108,237,112,0,3,147,22,246,0,0,0,0,233,0,0,0,5,245,0,0,0,79,128,0,0,1,232,0,0,0,5,241,0,0,0,6,240,0,0,0,0,0,0,0,0,7,241,0,0,0,7,241,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,58,238,179,0,4,230,17,110,32,30,64,0,9,112,107,1,174,202,144,167,9,177,45,144,197,14,64,7,144,181,14,48,7,144,167,9,177,45,144,108,1,174,201,144,13,96,0,0,0,3,233,32,0,0,0,24,223,230,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,8,248,0,0,0,13,221,0,0,0,47,95,48,0,0,126,13,112,0,0,186,9,192,0,1,245,5,241,0,5,241,1,246,0,10,255,255,250,0,14,112,0,126,16,79,48,0,63,80,158,0,0,14,144,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,12,255,253,128,0,12,176,3,232,0,12,176,0,157,0,12,176,0,157,0,12,176,4,232,0,12,255,255,161,0,12,176,2,187,0,12,176,0,79,48,12,176,0,63,64,12,176,2,189,16,12,255,253,162,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,24,222,196,0,0,204,49,109,0,6,242,0,5,0,11,176,0,0,0,14,144,0,0,0,15,144,0,0,0,14,144,0,0,0,11,176,0,0,0,6,242,0,5,0,0,204,49,109,0,0,25,222,196,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,15,255,217,32,0,15,112,59,209,0,15,112,0,233,0,15,112,0,157,0,15,112,0,143,0,15,112,0,127,16,15,112,0,127,16,15,112,0,157,0,15,112,0,233,0,15,112,58,225,0,15,255,217,32,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,8,255,255,254,0,8,224,0,0,0,8,224,0,0,0,8,224,0,0,0,8,224,0,0,0,8,255,255,251,0,8,224,0,0,0,8,224,0,0,0,8,224,0,0,0,8,224,0,0,0,8,255,255,255,16,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,4,255,255,255,32,4,243,0,0,0,4,243,0,0,0,4,243,0,0,0,4,243,0,0,0,4,255,255,250,0,4,243,0,0,0,4,243,0,0,0,4,243,0,0,0,4,243,0,0,0,4,243,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,42,238,162,0,2,233,33,139,0,10,192,0,5,0,31,128,0,0,0,63,80,0,0,0,79,80,14,255,16,63,80,0,95,16,31,112,0,95,16,10,192,0,95,16,2,233,17,143,16,0,58,238,198,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,15,112,0,127,0,15,112,0,127,0,15,112,0,127,0,15,112,0,127,0,15,112,0,127,0,15,255,255,255,0,15,112,0,127,0,15,112,0,127,0,15,112,0,127,0,15,112,0,127,0,15,112,0,127,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,8,255,255,248,0,0,4,244,0,0,0,4,244,0,0,0,4,244,0,0,0,4,244,0,0,0,4,244,0,0,0,4,244,0,0,0,4,244,0,0,0,4,244,0,0,0,4,244,0,0,8,255,255,248,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,79,255,240,0,0,0,7,240,0,0,0,7,240,0,0,0,7,240,0,0,0,7,240,0,0,0,7,240,0,0,0,7,240,0,0,0,8,224,0,51,0,10,192,0,62,81,78,128,0,6,206,233,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,15,112,0,111,96,15,112,5,246,0,15,112,79,112,0,15,116,232,0,0,15,174,192,0,0,15,252,244,0,0,15,160,189,16,0,15,112,46,144,0,15,112,6,244,0,15,112,0,205,16,15,112,0,47,144,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,6,241,0,0,0,6,241,0,0,0,6,241,0,0,0,6,241,0,0,0,6,241,0,0,0,6,241,0,0,0,6,241,0,0,0,6,241,0,0,0,6,241,0,0,0,6,241,0,0,0,6,255,255,255,80,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,111,192,0,207,96,111,226,2,239,96,111,151,7,159,96,111,76,12,79,96,111,13,78,15,96,111,8,233,15,96,111,3,243,15,96,111,0,0,15,96,111,0,0,15,96,111,0,0,15,96,111,0,0,15,96,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,15,242,0,111,0,15,248,0,111,0,15,205,0,111,0,15,125,80,111,0,15,120,176,111,0,15,114,242,111,0,15,112,168,111,0,15,112,78,127,0,15,112,13,207,0,15,112,7,255,0,15,112,1,255,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,93,253,96,0,4,245,5,245,0,11,176,0,187,0,15,128,0,143,0,31,112,0,111,32,47,96,0,111,32,31,112,0,111,32,15,128,0,143,0,11,176,0,188,0,5,245,5,245,0,0,109,253,96,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,8,255,253,145,0,8,224,3,220,0,8,224,0,95,48,8,224,0,63,80,8,224,0,95,48,8,224,3,220,0,8,255,253,146,0,8,224,0,0,0,8,224,0,0,0,8,224,0,0,0,8,224,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,93,253,96,0,4,245,5,245,0,11,176,0,187,0,15,128,0,143,0,31,112,0,111,32,47,96,0,111,32,31,112,0,111,32,15,128,0,143,0,11,176,0,188,0,4,245,5,245,0,0,109,255,128,0,0,0,11,209,0,0,0,1,180,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,14,255,236,96,0,14,128,23,246,0,14,128,0,219,0,14,128,0,203,0,14,128,22,245,0,14,255,254,64,0,14,128,43,192,0,14,128,2,246,0,14,128,0,173,0,14,128,0,63,80,14,128,0,12,192,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,109,236,113,0,7,229,19,214,0,13,128,0,21,0,14,128,0,0,0,8,230,16,0,0,0,107,253,112,0,0,0,5,233,0,0,0,0,126,0,7,0,0,126,0,13,162,20,233,0,3,173,237,129,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,175,255,255,255,160,0,3,244,0,0,0,3,244,0,0,0,3,244,0,0,0,3,244,0,0,0,3,244,0,0,0,3,244,0,0,0,3,244,0,0,0,3,244,0,0,0,3,244,0,0,0,3,244,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,14,128,0,142,0,14,128,0,142,0,14,128,0,142,0,14,128,0,142,0,14,128,0,142,0,14,128,0,142,0,14,128,0,142,0,13,128,0,142,0,12,144,0,157,0,7,228,20,232,0,0,125,237,112,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,127,16,0,31,112,47,80,0,95,48,13,144,0,157,0,8,208,0,217,0,4,242,2,244,0,0,230,6,241,0,0,170,9,176,0,0,110,13,96,0,0,47,95,32,0,0,12,221,0,0,0,8,248,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,231,0,0,7,224,201,0,0,9,192,155,0,0,11,160,125,6,246,12,128,94,9,233,14,80,63,28,140,31,48,31,63,31,63,16,13,140,12,142,0,11,217,9,219,0,9,246,5,249,0,7,242,2,247,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,46,128,0,79,80,7,226,0,203,0,0,202,6,226,0,0,63,94,112,0,0,9,252,0,0,0,6,249,0,0,0,30,175,48,0,0,173,10,192,0,4,244,2,246,0,29,160,0,142,16,142,16,0,30,144,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,127,32,0,47,112,13,160,0,173,0,4,243,3,245,0,0,188,11,176,0,0,47,159,48,0,0,8,249,0,0,0,4,244,0,0,0,4,244,0,0,0,4,244,0,0,0,4,244,0,0,0,4,244,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,11,255,255,255,96,0,0,0,159,48,0,0,4,248,0,0,0,13,208,0,0,0,143,64,0,0,2,249,0,0,0,11,209,0,0,0,111,80,0,0,1,234,0,0,0,10,225,0,0,0,13,255,255,255,128,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,9,255,128,0,0,9,176,0,0,0,9,176,0,0,0,9,176,0,0,0,9,176,0,0,0,9,176,0,0,0,9,176,0,0,0,9,176,0,0,0,9,176,0,0,0,9,176,0,0,0,9,176,0,0,0,9,176,0,0,0,9,255,128,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,30,96,0,0,0,8,208,0,0,0,1,229,0,0,0,0,156,0,0,0,0,47,64,0,0,0,9,192,0,0,0,2,244,0,0,0,0,171,0,0,0,0,63,48,0,0,0,10,176,0,0,0,3,243,0,0,0,0,186,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,127,250,0,0,0,0,186,0,0,0,0,186,0,0,0,0,186,0,0,0,0,186,0,0,0,0,186,0,0,0,0,186,0,0,0,0,186,0,0,0,0,186,0,0,0,0,186,0,0,0,0,186,0,0,0,0,186,0,0,0,127,250,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,8,249,0,0,0,110,110,96,0,4,228,4,228,0,46,80,0,78,32,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,255,255,255,255,240},
{0,0,0,0,0,0,0,0,0,0,0,140,0,0,0,0,11,128,0,0,0,1,211,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,1,125,253,112,0,6,130,4,230,0,0,0,0,170,0,1,157,255,251,0,11,195,0,155,0,15,96,0,203,0,12,177,24,251,0,2,190,232,155,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,9,192,0,0,0,9,192,0,0,0,9,192,0,0,0,9,200,238,144,0,9,249,19,232,0,9,225,0,142,0,9,192,0,95,16,9,192,0,95,16,9,225,0,126,0,9,249,19,231,0,9,200,238,144,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,25,238,179,0,0,204,49,56,0,5,242,0,0,0,8,224,0,0,0,8,224,0,0,0,5,242,0,0,0,0,204,49,56,0,0,25,238,179,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,185,0,0,0,0,185,0,0,0,0,185,0,0,142,233,185,0,7,228,24,249,0,13,128,0,233,0,31,96,0,201,0,15,96,0,201,0,13,128,0,233,0,7,228,24,249,0,0,142,233,185,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,92,253,112,0,5,247,19,230,0,13,176,0,125,0,31,112,0,79,16,31,255,255,255,32,13,96,0,0,0,5,228,17,90,0,0,92,254,163,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,142,252,0,0,3,243,0,0,0,5,240,0,0,9,255,255,252,0,0,6,240,0,0,0,6,240,0,0,0,6,240,0,0,0,6,240,0,0,0,6,240,0,0,0,6,240,0,0,0,6,240,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,142,233,185,0,7,228,24,249,0,13,128,0,233,0,15,96,0,201,0,15,96,0,201,0,13,128,0,233,0,7,228,24,249,0,0,142,233,185,0,0,0,0,215,0,3,130,22,242,0,0,109,236,64,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,9,192,0,0,0,9,192,0,0,0,9,192,0,0,0,9,199,238,160,0,9,248,19,230,0,9,224,0,186,0,9,192,0,171,0,9,192,0,171,0,9,192,0,171,0,9,192,0,171,0,9,192,0,171,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,245,0,0,0,0,245,0,0,0,0,0,0,0,2,255,245,0,0,0,0,245,0,0,0,0,245,0,0,0,0,245,0,0,0,0,245,0,0,0,0,245,0,0,0,0,245,0,0,11,255,255,255,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,155,0,0,0,0,155,0,0,0,0,0,0,0,0,239,251,0,0,0,0,155,0,0,0,0,155,0,0,0,0,155,0,0,0,0,155,0,0,0,0,155,0,0,0,0,155,0,0,0,0,155,0,0,0,0,171,0,0,0,2,231,0,0,10,254,161,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,4,242,0,0,0,4,242,0,0,0,4,242,0,0,0,4,242,1,203,16,4,242,45,160,0,4,244,217,0,0,4,254,246,0,0,4,247,111,48,0,4,242,10,209,0,4,242,1,218,0,4,242,0,63,96,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,12,255,160,0,0,0,10,160,0,0,0,10,160,0,0,0,10,160,0,0,0,10,160,0,0,0,10,160,0,0,0,10,160,0,0,0,10,160,0,0,0,9,176,0,0,0,6,226,0,0,0,0,158,249,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,63,174,153,233,0,63,69,247,63,32,63,17,243,14,64,63,1,242,14,80,63,1,242,14,80,63,1,242,14,80,63,1,242,14,80,63,1,242,14,80,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,9,199,238,160,0,9,248,19,230,0,9,224,0,186,0,9,192,0,171,0,9,192,0,171,0,9,192,0,171,0,9,192,0,171,0,9,192,0,171,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,125,253,112,0,5,245,21,246,0,12,160,0,172,0,14,112,0,126,0,14,112,0,126,0,12,160,0,172,0,5,245,21,246,0,0,125,253,112,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,9,184,238,128,0,9,248,19,231,0,9,224,0,141,0,9,192,0,95,16,9,192,0,95,16,9,224,0,142,0,9,248,19,231,0,9,184,238,144,0,9,176,0,0,0,9,176,0,0,0,9,176,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,126,233,171,0,5,245,23,251,0,12,160,0,219,0,14,112,0,171,0,14,112,0,171,0,12,160,0,219,0,6,244,23,251,0,0,142,234,171,0,0,0,0,155,0,0,0,0,155,0,0,0,0,155,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,95,43,235,32,0,95,164,20,80,0,95,80,0,0,0,95,16,0,0,0,95,0,0,0,0,95,0,0,0,0,95,0,0,0,0,95,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,109,237,96,0,3,245,2,146,0,5,241,0,0,0,1,221,150,16,0,0,4,124,227,0,0,0,0,215,0,6,130,4,245,0,1,125,237,96,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,13,128,0,0,0,13,128,0,0,31,255,255,248,0,0,13,128,0,0,0,13,128,0,0,0,13,128,0,0,0,13,128,0,0,0,12,128,0,0,0,10,193,0,0,0,2,206,248,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,9,192,0,171,0,9,192,0,171,0,9,192,0,171,0,9,192,0,171,0,9,192,0,171,0,8,208,0,203,0,5,245,22,251,0,0,158,232,171,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,31,80,0,79,32,11,160,0,155,0,5,225,1,230,0,1,230,5,241,0,0,171,10,160,0,0,79,47,64,0,0,13,206,0,0,0,8,249,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,215,0,0,6,224,170,0,0,10,160,109,3,243,13,96,47,39,215,31,48,14,91,91,94,0,10,157,13,155,0,7,249,9,247,0,3,245,5,243,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,11,176,0,172,0,1,231,7,226,0,0,79,127,64,0,0,7,248,0,0,0,11,251,0,0,0,142,45,128,0,4,244,3,245,0,46,112,0,126,32,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,31,96,0,63,64,10,192,0,141,0,4,242,0,231,0,0,216,5,241,0,0,126,11,160,0,0,31,127,64,0,0,10,253,0,0,0,4,247,0,0,0,4,241,0,0,0,28,160,0,0,10,251,16,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,5,255,255,249,0,0,0,3,246,0,0,0,46,144,0,0,1,203,0,0,0,10,209,0,0,0,126,48,0,0,4,245,0,0,0,8,255,255,249,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,109,246,0,0,0,248,16,0,0,2,244,0,0,0,2,244,0,0,0,2,243,0,0,0,24,225,0,0,6,255,80,0,0,0,25,225,0,0,0,3,243,0,0,0,2,244,0,0,0,2,244,0,0,0,2,244,0,0,0,0,233,16,0,0,0,109,246,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,2,242,0,0,0,2,242,0,0,0,2,242,0,0,0,2,242,0,0,0,2,242,0,0,0,2,242,0,0,0,2,242,0,0,0,2,242,0,0,0,2,242,0,0,0,2,242,0,0,0,2,242,0,0,0,2,242,0,0,0,2,242,0,0,0,2,242,0,0,0,2,242,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,6,253,96,0,0,0,24,240,0,0,0,4,242,0,0,0,3,242,0,0,0,3,242,0,0,0,1,232,16,0,0,0,95,246,0,0,0,233,16,0,0,3,243,0,0,0,3,242,0,0,0,3,242,0,0,0,4,242,0,0,0,24,224,0,0,6,253,96,0,0,0,0,0,0,0},
{0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,26,238,147,22,80,86,18,125,234,16,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0},
};
MENUFONT_EOF
cat > "$KB/fixmenu.py" <<'FIXMENU_EOF'
import sys, os
root = sys.argv[1]; here = sys.argv[2]
nat = os.path.join(root, 'platform', 'native')
def rd(n): return open(os.path.join(nat, n), newline='').read()
def wr(n, s): open(os.path.join(nat, n), 'w', newline='').write(s)
for f in ('menu.inc', 'menu_font.h'):
    wr(f, open(os.path.join(here, f), newline='').read())
s = rd('host_sdl.c'); eol = '\r\n' if '\r\n' in s else '\n'
s = s.replace('\r\n', '\n')
if 'menu.inc' not in s:
    def sub(a, b):
        global s
        assert s.count(a) == 1, a
        s = s.replace(a, b)
    sub('static Uint64 sPerfFreq, sNextFrame;\n',
        'static Uint64 sPerfFreq, sNextFrame;\n\nstatic void Shutdown(int code);\nstatic void ToggleFullscreen(void);\nstatic void ApplyScale(void);\n#include "menu.inc"\n')
    sub('''    for (i = 0; i < sizeof(kKeys) / sizeof(kKeys[0]); i++)
        if (keys[kKeys[i].key])
            down |= kKeys[i].bit;
''', '    (void)kKeys;\n    down |= MenuReadKeys(keys);\n')
    sub('''        for (i = 0; i < sizeof(kPadButtons) / sizeof(kPadButtons[0]); i++)
            if (SDL_GameControllerGetButton(c, kPadButtons[i].pad))
                down |= kPadButtons[i].bit;
''', '        (void)kPadButtons;\n        down |= MenuReadPad(c);\n')
    sub('    return down;\n}\n\nstatic void OpenPads', '    return MenuFilterInput(down);\n}\n\nstatic void OpenPads')
    sub('''    SDL_RenderSetLogicalSize(sRenderer, PORT_SCREEN_W, PORT_SCREEN_H);
    SDL_RenderSetIntegerScale(sRenderer, SDL_TRUE);
''', '')
    sub('''    SDL_EventState(SDL_DROPFILE, SDL_ENABLE);
    OpenPads();''', '''    ApplyVideo();
    SDL_EventState(SDL_DROPFILE, SDL_ENABLE);
    OpenPads();''')
    sub('''    SDL_RenderClear(sRenderer);
    SDL_RenderCopy(sRenderer, sTexture, NULL, NULL);
    if (sReadbackPath''', '''    MenuDrawGame();
    if (sReadbackPath''')
    sub('''            case SDLK_ESCAPE:
                if (sFullscreen)
                    ToggleFullscreen();
                break;''', '''            case SDLK_ESCAPE:
            case SDLK_F1:
                sMenuRequested = 1;
                break;''')
    sub('''        case SDL_CONTROLLERDEVICEADDED:
            OpenPads();
            break;
        case SDL_KEYDOWN:''', '''        case SDL_CONTROLLERDEVICEADDED:
            OpenPads();
            break;
        case SDL_CONTROLLERDEVICEREMOVED:
            ClosePad(ev.cdevice.which);
            break;
        case SDL_CONTROLLERBUTTONDOWN:
            if (ev.cbutton.button == SDL_CONTROLLER_BUTTON_RIGHTSTICK
             || ev.cbutton.button == SDL_CONTROLLER_BUTTON_GUIDE)
                sMenuRequested = 1;
            break;
        case SDL_KEYDOWN:''')
    sub('    HandleEvents();\n    PortSetKeys(ReadInput());', '    HandleEvents();\n    MenuRunIfRequested();\n    PortSetKeys(ReadInput());')
    sub('    ParseArgs(argc, argv);\n', '    ParseArgs(argc, argv);\n    MenuLoadSettings(argc, argv);\n')
    sub('"  --scale N          window is N times 240x160 (default 3)\\n"', '"  (Esc or F1 opens the settings menu; they are kept in katam-settings.ini)\\n"\n"  --scale N          window is N times 240x160 (default 3)\\n"')
    wr('host_sdl.c', s.replace('\n', eol))
a = rd('audio_sdl.c')
if 'gPortAudioGain' not in a:
    e = '\r\n' if '\r\n' in a else '\n'; a = a.replace('\r\n', '\n')
    for x, y in (('static SDL_AudioDeviceID sDevice;\n', 'float gPortAudioGain = 1.0f;\nstatic SDL_AudioDeviceID sDevice;\n'),
                 ('        sRing[slot]     = samples[i * 2];\n        sRing[slot + 1] = samples[i * 2 + 1];',
                  '        sRing[slot]     = samples[i * 2] * gPortAudioGain;\n        sRing[slot + 1] = samples[i * 2 + 1] * gPortAudioGain;')):
        assert a.count(x) == 1, x
        a = a.replace(x, y)
    wr('audio_sdl.c', a.replace('\n', e))
print('menu patch applied')
FIXMENU_EOF
cat > "$KB/fixfps.py" <<'FIXFPS_EOF'
import sys, os
root = sys.argv[1]
def edit(path, fn):
    p = os.path.join(root, path); s = open(p, newline='').read()
    eol = '\r\n' if '\r\n' in s else '\n'; s = s.replace('\r\n', '\n')
    s = fn(s); open(p, 'w', newline='').write(s.replace('\n', eol))

PPU = r'''
/* --- 120 fps: the frame between two frames -------------------------------
 *
 * The game's logic runs at 60 Hz and that does not change.  What is added is a
 * second picture per logic frame, drawn half-way between the previous frame
 * and this one: background scroll registers and sprite positions are moved
 * half the distance they travelled, everything else is taken from this frame.
 * It is drawn by the same scanline renderer, from a copy of the per-line
 * registers recorded while the real frame was drawn, so scanline effects keep
 * working.  Nothing the game can see is touched: the registers, OAM and the
 * affine state are put back afterwards. */
#define HIST_REGS 0x60
static u8 sHistRegs[2][SCREEN_H][HIST_REGS];
static u16 sHistOam[2][512];
static u16 sMidOam[512];
static u32 sSaveFb[SCREEN_W * SCREEN_H];
static int sHistCur, sHistFrames;
int gPortMidBg = 1, gPortMidObj = 1;

/* Some backgrounds are scrolled only 0..7 pixels by the registers and the rest
 * by moving tiles about in the map (src/bg.c keeps scrollX % 8 in the
 * register).  The register alone then jumps back by 8 now and then, which
 * would make the in-between picture jump the wrong way.  bg.c is patched to
 * leave its real scroll position in gPortBgTrue; it is used when it agrees
 * with the register.  It is latched one frame late because the game's
 * registers reach the hardware one frame after the game computes them. */
u16 gPortBgTrue[4][2];
static u16 sTrueLatched[4][2];
static u16 sHistTrue[2][4][2];

static void PpuHistoryBegin(void)
{
    sHistCur ^= 1;
    if (sHistFrames < 2)
        sHistFrames++;
    memcpy(sHistOam[sHistCur], Oam(), sizeof sHistOam[0]);
    memcpy(sHistTrue[sHistCur], sTrueLatched, sizeof sTrueLatched);
    memcpy(sTrueLatched, gPortBgTrue, sizeof sTrueLatched);
}

static void PpuHistoryLine(int line)
{
    memcpy(sHistRegs[sHistCur][line], (const void *)GBA_IO_BASE, HIST_REGS);
}

static int MidScroll(int prev, int cur)
{
    int d = (cur - prev) & 0x1FF;

    if (d > 0xFF)
        d -= 0x200;
    if (d > 64 || d < -64)
        return cur & 0x1FF;
    return (prev + d / 2) & 0x1FF;
}

static void BuildMidOam(void)
{
    const u16 *p = sHistOam[sHistCur ^ 1];
    const u16 *c = sHistOam[sHistCur];
    int i;

    memcpy(sMidOam, c, sizeof sMidOam);
    if (!gPortMidObj)
        return;
    for (i = 0; i < 128; i++) {
        u16 a0p = p[i * 4], a1p = p[i * 4 + 1], a2p = p[i * 4 + 2];
        u16 a0c = c[i * 4], a1c = c[i * 4 + 1], a2c = c[i * 4 + 2];
        int xp, xc, yp, yc, dx, dy;

        if ((a0p | a0c) & 0x300)                 /* affine or hidden */
            continue;
        if ((a0p ^ a0c) & 0xFC00 || (a1p ^ a1c) & 0xF000
         || (a2p ^ a2c) & 0xFC00)                /* a different sprite */
            continue;
        xp = a1p & 0x1FF; if (xp >= 256) xp -= 512;
        xc = a1c & 0x1FF; if (xc >= 256) xc -= 512;
        yp = a0p & 0xFF;  if (yp >= 160) yp -= 256;
        yc = a0c & 0xFF;  if (yc >= 160) yc -= 256;
        dx = xc - xp;
        dy = yc - yp;
        if (dx > 48 || dx < -48 || dy > 48 || dy < -48)
            continue;
        sMidOam[i * 4]     = (u16)((a0c & ~0xFF) | ((yp + dy / 2) & 0xFF));
        sMidOam[i * 4 + 1] = (u16)((a1c & ~0x1FF) | ((xp + dx / 2) & 0x1FF));
    }
}

int PortRenderInterpolated(u32 *dest)
{
    u8 realIo[HIST_REGS];
    u16 realOam[512];
    u8 affine[64];
    const u8 (*prev)[HIST_REGS] = sHistRegs[sHistCur ^ 1];
    const u8 (*cur)[HIST_REGS] = sHistRegs[sHistCur];
    int line, bg;

    if (sHistFrames < 2 || !PortRenderEnabled()
     || PortPpuStateSize() > sizeof affine)
        return 0;

    BuildMidOam();
    memcpy(realIo, (const void *)GBA_IO_BASE, HIST_REGS);
    memcpy(realOam, (const void *)GBA_OAM_BASE, sizeof realOam);
    memcpy(sSaveFb, gPortFramebuffer, sizeof sSaveFb);
    PortPpuStateSave(affine);

    memcpy((void *)GBA_OAM_BASE, sMidOam, sizeof sMidOam);
    memcpy((void *)GBA_IO_BASE, cur[0], HIST_REGS);
    LatchAffineReferencePoints();
    for (line = 0; line < SCREEN_H; line++) {
        memcpy((void *)GBA_IO_BASE, cur[line], HIST_REGS);
        for (bg = 0; bg < NUM_BG; bg++) {
            int off = REG_OFFSET_BG0HOFS + bg * 4;
            int ax;

            for (ax = 0; ax < 2; ax++) {
                int o = off + ax * 2;
                int pr = (prev[line][o] | (prev[line][o + 1] << 8)) & 0x1FF;
                int cr = (cur[line][o] | (cur[line][o + 1] << 8)) & 0x1FF;
                int tp = sHistTrue[sHistCur ^ 1][bg][ax];
                int tc = sHistTrue[sHistCur][bg][ax];
                int mid;

                if ((tp & 7) == (pr & 7) && (tc & 7) == (cr & 7)) {
                    int d = (s16)(tc - tp);

                    mid = d > 64 || d < -64 ? cr : (cr - (d - d / 2)) & 0x1FF;
                } else {
                    mid = MidScroll(pr, cr);
                }
                IO16(o) = (u16)(gPortMidBg ? mid : cr);
            }
        }
        RenderScanline(line);
        AdvanceAffineReferencePoints();
    }
    memcpy(dest, gPortFramebuffer, sizeof sSaveFb);

    memcpy(gPortFramebuffer, sSaveFb, sizeof sSaveFb);
    memcpy((void *)GBA_IO_BASE, realIo, HIST_REGS);
    memcpy((void *)GBA_OAM_BASE, realOam, sizeof realOam);
    PortPpuStateLoad(affine);
    return 1;
}

'''
def ppu(s):
    a = '/* The scanline loop is two things'
    assert s.count(a) == 1
    if 'gPortMidBg' in s:
        return s
    if 'PortRenderInterpolated' in s:           # an earlier version of this patch
        b = s.index('/* --- 120 fps: the frame between two frames')
        s = s[:b] + s[s.index(a):]
        return s.replace(a, PPU.lstrip('\n') + a)
    s = s.replace(a, PPU.lstrip('\n') + a)
    a = '    LatchAffineReferencePoints();\n\n    for (line = 0; line < SCREEN_H; line++) {\n        IO16(REG_OFFSET_VCOUNT) = line;'
    assert s.count(a) == 1
    s = s.replace(a, '    PpuHistoryBegin();\n' + a.replace('    for (line', '    for (line').replace(
        'IO16(REG_OFFSET_VCOUNT) = line;', 'PpuHistoryLine(line);\n        IO16(REG_OFFSET_VCOUNT) = line;'))
    return s
edit('platform/ppu.c', ppu)

OLD_BLOCK = """    if (sFps120 && !sMenuOpen && !sTurbo && sFrameLimit < 0) {
        static u32 sMid[PORT_SCREEN_W * PORT_SCREEN_H];

        if (PortRenderInterpolated(sMid)) {
            Uint64 half = (Uint64)((double)sPerfFreq / GBA_FRAME_HZ / 2.0);
            Uint64 until = SDL_GetPerformanceCounter() + half;

            SDL_UpdateTexture(sTexture, NULL, sMid, w * (int)sizeof(u32));
            MenuDrawGame();
            SDL_RenderPresent(sRenderer);
            for (;;) {
                Uint64 now = SDL_GetPerformanceCounter();

                if (now >= until)
                    break;
                if ((until - now) * 1000 / sPerfFreq > 2)
                    SDL_Delay((Uint32)((until - now) * 1000 / sPerfFreq) - 1);
                else
                    SDL_Delay(0);
            }
        }
    }
"""
GRID_V1 = """    /* FPS-GRID: frames are presented on a fixed clock, not when they happen
     * to be finished.  A frame that took 6 ms to compute and one that took
     * 2 ms must still appear exactly one period apart, or steady scrolling
     * stutters.  At 120 fps the in-between picture is due half a period
     * before the real one. */
    if (!sTurbo && !sMenuOpen) {
        static u32 sMid[PORT_SCREEN_W * PORT_SCREEN_H];
        Uint64 period = (Uint64)((double)sPerfFreq / GBA_FRAME_HZ);
        Uint64 now = SDL_GetPerformanceCounter();

        if (sGridNext == 0 || now > sGridNext + period)
            sGridNext = now + (sFps120 ? period / 2 : 0);
        if (sFps120 && PortRenderInterpolated(sMid)) {
            GridWait(sGridNext - period / 2);
            SDL_UpdateTexture(sTexture, NULL, sMid, w * (int)sizeof(u32));
            MenuDrawGame();
            SDL_RenderPresent(sRenderer);
        }
        GridWait(sGridNext);
        sGridNext += period;
    }
"""
NEW_BLOCK = """    /* FPS-GRID: frames are presented on a fixed clock, not when they happen
     * to be finished.  A frame that took 6 ms to compute and one that took
     * 2 ms must still appear exactly one period apart, or steady scrolling
     * stutters.  At 120 fps the in-between picture is due half a period
     * before the real one. */
    if (!sTurbo && !sMenuOpen) {
        static u32 sMid[PORT_SCREEN_W * PORT_SCREEN_H];
        static u32 sPrevReal[PORT_SCREEN_W * PORT_SCREEN_H];
        Uint64 period = (Uint64)((double)sPerfFreq / GBA_FRAME_HZ);
        Uint64 now = SDL_GetPerformanceCounter();

        if (sGridNext == 0 || now > sGridNext + period)
            sGridNext = now + (sFps120 ? period / 2 : 0);
        if (sFps120 && PortRenderInterpolated(sMid)) {
            if (sDumpMid) {                  /* FPS-DUMP: F9, for a bug report */
                sDumpMid = 0;
                PortNativeWritePng("katam-120-1-before.png", sPrevReal,
                                   PORT_SCREEN_W, PORT_SCREEN_H);
                PortNativeWritePng("katam-120-2-between.png", sMid,
                                   PORT_SCREEN_W, PORT_SCREEN_H);
                PortNativeWritePng("katam-120-3-after.png", pixels,
                                   PORT_SCREEN_W, PORT_SCREEN_H);
                PortLog("[katam-port] wrote katam-120-*.png");
            }
            GridWait(sGridNext - period / 2);
            SDL_UpdateTexture(sTexture, NULL, sMid, w * (int)sizeof(u32));
            MenuDrawGame();
            SDL_RenderPresent(sRenderer);
        }
        memcpy(sPrevReal, pixels, sizeof sPrevReal);
        GridWait(sGridNext);
        sGridNext += period;
    }
"""
F9 = """            case SDLK_F12:
                {
"""
F9_NEW = """            case SDLK_F9:
                sDumpMid = 1;
                break;
            case SDLK_F12:
                {
"""
def host(s):
    def sub(a, b):
        nonlocal s
        assert s.count(a) == 1, a
        s = s.replace(a, b)
    if 'FPS-DUMP' in s:
        return s
    if GRID_V1 in s:
        sub(GRID_V1, NEW_BLOCK)
    elif OLD_BLOCK in s:
        sub(OLD_BLOCK, NEW_BLOCK)
    else:
        sub("""    if (sTexture == NULL)
        return;
    SDL_UpdateTexture(sTexture, NULL, pixels, w * (int)sizeof(u32));""", """    if (sTexture == NULL)
        return;
""" + NEW_BLOCK + """    SDL_UpdateTexture(sTexture, NULL, pixels, w * (int)sizeof(u32));""")
        sub('    ApplyVideo();\n    SDL_EventState(SDL_DROPFILE', '    ApplyVideo();\n    ApplyVsync();\n    SDL_EventState(SDL_DROPFILE')
    sub(F9, F9_NEW)
    if 'Paced in PortBlitFramebuffer' not in s:
        sub("""    if (sTurbo)
        return;

    period = (Uint64)((double)sPerfFreq / GBA_FRAME_HZ);""", """    /* Paced in PortBlitFramebuffer, on a fixed clock. */
    return;

    period = (Uint64)((double)sPerfFreq / GBA_FRAME_HZ);""")
    return s
edit('platform/native/host_sdl.c', host)
print('fps patch applied')
FIXFPS_EOF
cat > "$KB/fixbg.py" <<'FIXBG_EOF'
import sys
# Leave bg.c's real scroll position where the 120 fps code can find it.
p = 'build/port-src/src/bg.c'
s = open(p, newline='').read()
eol = '\r\n' if '\r\n' in s else '\n'
s = s.replace('\r\n', '\n')
old = ("            gBgScrollRegs[r4_unk2E][0] = r6->scrollX % 8;\n"
       "            gBgScrollRegs[r4_unk2E][1] = r6->scrollY % 8;\n")
new = old + ("            { extern u16 gPortBgTrue[4][2]; if ((unsigned)r4_unk2E < 4) {"
             " gPortBgTrue[r4_unk2E][0] = r6->scrollX; gPortBgTrue[r4_unk2E][1] = r6->scrollY; } }\n")
if 'gPortBgTrue' not in s:
    assert s.count(old) == 1, 'bg.c scroll lines not found'
    s = s.replace(old, new)
    open(p, 'w', newline='').write(s.replace('\n', eol))
print('bg patch applied')
FIXBG_EOF
run fixmenu python3 "$KB/fixmenu.py" . "$KB/menu"
run fixfps python3 "$KB/fixfps.py" .
run fixbg python3 "$KB/fixbg.py"
# Online play: UDP link, menu page already in menu.inc.
mkdir -p "$KB/net"
cat > "$KB/net/net_udp.c" <<'NETUDPC_EOF'
/* UDP link for two players: the far end of the cable, over the internet.
 *
 * Plain C with no game headers on purpose -- winsock and the GBA headers
 * disagree about type names, so the game-facing half lives in mp_native.c and
 * calls the small API below.
 *
 * Model
 * -----
 * Each unit streams the halfwords it puts on the cable ("words") to the other,
 * in order, numbered from 0 within an "epoch".  A unit's transfer number n is
 * paired with:
 *
 *   child  : the parent's word n          (it waits until that word arrived)
 *   parent : the child's word n - D       (D "pad" words of 0xFFFF come first)
 *
 * The pad is what lets the two sides run without waiting for each other for a
 * full round trip on every transfer: the parent can run D transfers ahead of
 * what the child has said.  D is a whole number of frames (16 transfers each),
 * picked from the measured round trip.  The game's own protocol (MultiSio
 * packets with a sync word, eight frames of input per packet) tolerates a
 * constant offset, and a whole frame is either run or skipped, never part of
 * one, so packet framing stays aligned.
 *
 * Words are resent from the peer's acknowledged count every frame, so a lost
 * datagram costs nothing but a little latency.
 *
 * An "epoch" number covers the case where one side enters the game's link mode
 * later than the other (or leaves and re-enters it): a unit bumps it when it
 * enters link mode, the other adopts the higher number, and both restart the
 * streams from word 0 together.
 */

#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0600
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
typedef int socklen_t_;
#define CLOSESOCK closesocket
#define SOCKERR_WOULDBLOCK (WSAGetLastError() == WSAEWOULDBLOCK)
#else
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>
typedef int SOCKET;
#define INVALID_SOCKET (-1)
typedef socklen_t socklen_t_;
#define CLOSESOCK close
#define SOCKERR_WOULDBLOCK (errno == EWOULDBLOCK || errno == EAGAIN)
#endif

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "net_udp.h"

#define MAGIC       0x504D544Bu     /* "KTMP" */
#define T_HELLO     1
#define T_WELCOME   2
#define T_PING      3
#define T_PONG      4
#define T_START     5
#define T_DATA      7
#define T_BYE       8

#define RING        4096
#define MAX_WORDS   600             /* per datagram: ~1.2 KB, under any MTU  */
#define SLOTS       16
#define PING_COUNT  10
#define TIMEOUT_MS  6000

enum { PH_OFF, PH_WAIT, PH_CONNECT, PH_PING, PH_UP, PH_LOST };

static SOCKET sSock = INVALID_SOCKET;
static int sPhase = PH_OFF;
static int sHost;
static int sWsa;
static struct sockaddr_storage sPeer;
static int sPeerLen;
static int sHavePeer;

static unsigned sEpoch;
static int sWasMulti;
static unsigned sOutCnt, sOutAck;           /* words I produced / peer acked */
static unsigned sInCnt;                     /* words received contiguously   */
static unsigned sExch;                      /* exchanges done this epoch     */
static unsigned sCons;                      /* peer words consumed (parent)  */
static unsigned short sOut[RING], sIn[RING];
static unsigned sPad;                       /* D, in words (parent only)     */

static double sLastRx, sLastTx, sNow;
static double sPingSent[PING_COUNT + 2];
static double sRttMin = 1e9;
static int sPingSeq, sPongs;
static int sPingMs;
static int sFrameOk;
static unsigned sStalledFrames, sRunFrames;
static char sStatus[160] = "Offline";
static char sTarget[128];
static char sCode[24];

static double NowMs(void)
{
#ifdef _WIN32
    static LARGE_INTEGER f;
    LARGE_INTEGER c;

    if (!f.QuadPart)
        QueryPerformanceFrequency(&f);
    QueryPerformanceCounter(&c);
    return (double)c.QuadPart * 1000.0 / (double)f.QuadPart;
#else
    struct timespec ts;

    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ts.tv_sec * 1000.0 + ts.tv_nsec / 1e6;
#endif
}

/* --- little-endian packing ----------------------------------------------- */
static void P8(unsigned char **p, unsigned v) { *(*p)++ = (unsigned char)v; }
static void P16(unsigned char **p, unsigned v) { P8(p, v); P8(p, v >> 8); }
static void P32(unsigned char **p, unsigned v) { P16(p, v); P16(p, v >> 16); }
static unsigned G8(const unsigned char **p) { return *(*p)++; }
static unsigned G16(const unsigned char **p) { unsigned a = G8(p); return a | (G8(p) << 8); }
static unsigned G32(const unsigned char **p) { unsigned a = G16(p); return a | (G16(p) << 16); }


/* --- relay through a public MQTT broker -------------------------------------
 *
 * Routers that refuse unsolicited UDP make a direct link impossible, so there
 * is a second way across: both players connect *out* to a free public MQTT
 * broker (plain TCP, port 1883) and each publishes its datagrams to a topic
 * the other subscribes to.  Outbound connections always work, which is the
 * whole point.  The topic is made from the random room code, so only someone
 * holding the code can listen.  The protocol above is unchanged: a datagram
 * is simply published instead of sent, and a published message is handled
 * as a received datagram.
 */
static const char *const kBroker[][2] = {
    { "broker.hivemq.com", "1883" }, { "broker.emqx.io", "1883" },
    { "test.mosquitto.org", "1883" },
};
#define N_BROKER 3
static int sRelayWanted = 1;            /* menu choice: relay or direct */
static int sRelayOn;                    /* this session runs over a broker */
static SOCKET sTcp = INVALID_SOCKET;
static unsigned char sTx[32768];
static int sTxLen;
static unsigned char sRx[32768];
static int sRxLen;
#define QN 128
static unsigned char sQ[QN][1536];
static int sQLen[QN], sQHead, sQTail;
static char sTopicPub[96], sTopicSub[96];
static double sLastPing;
static int sTcpDead;

static void MqFlush(void)
{
    while (sTcp != INVALID_SOCKET && sTxLen > 0) {
        int n = send(sTcp, (const char *)sTx, sTxLen, 0);

        if (n <= 0) {
            if (n < 0 && !SOCKERR_WOULDBLOCK)
                sTcpDead = 1;
            return;
        }
        memmove(sTx, sTx + n, (size_t)(sTxLen - n));
        sTxLen -= n;
    }
}

static void MqQueue(const unsigned char *d, int n)
{
    if (sTxLen + n > (int)sizeof sTx)
        return;                         /* link too slow: drop, we resend */
    memcpy(sTx + sTxLen, d, (size_t)n);
    sTxLen += n;
}

static int MqVarint(unsigned char *o, unsigned v)
{
    int n = 0;

    do {
        unsigned char b = v & 127;

        v >>= 7;
        if (v)
            b |= 128;
        o[n++] = b;
    } while (v);
    return n;
}

static void MqPublish(const void *payload, int len)
{
    unsigned char hdr[8], *msg;
    int tl = (int)strlen(sTopicPub), rem = 2 + tl + len, hn;

    if (sTcp == INVALID_SOCKET || len > 1400)
        return;
    msg = (unsigned char *)malloc((size_t)(rem + 8));
    if (!msg)
        return;
    hdr[0] = 0x30;
    hn = 1 + MqVarint(hdr + 1, (unsigned)rem);
    memcpy(msg, hdr, (size_t)hn);
    msg[hn] = (unsigned char)(tl >> 8); msg[hn + 1] = (unsigned char)tl;
    memcpy(msg + hn + 2, sTopicPub, (size_t)tl);
    memcpy(msg + hn + 2 + tl, payload, (size_t)len);
    MqQueue(msg, hn + 2 + tl + len);
    free(msg);
    MqFlush();
}

/* Move whatever the broker sent into the packet queue. */
static void MqPump(void)
{
    int n;

    if (sTcp == INVALID_SOCKET)
        return;
    MqFlush();
    if (sNow - sLastPing > 15000) {
        static const unsigned char ping[2] = { 0xC0, 0 };

        MqQueue(ping, 2);
        MqFlush();
        sLastPing = sNow;
    }
    n = recv(sTcp, (char *)sRx + sRxLen, (int)sizeof sRx - sRxLen, 0);
    if (n > 0)
        sRxLen += n;
    else if (n == 0 || !SOCKERR_WOULDBLOCK)
        sTcpDead = 1;
    for (;;) {
        unsigned rem = 0, mult = 1;
        int i = 1, total;

        if (sRxLen < 2)
            break;
        for (;; i++) {
            if (i >= sRxLen || i > 4)
                goto more;
            rem += (sRx[i] & 127) * mult;
            mult *= 128;
            if (!(sRx[i] & 128)) {
                i++;
                break;
            }
        }
        total = i + (int)rem;
        if (total > (int)sizeof sRx) {
            sTcpDead = 1;
            return;
        }
        if (sRxLen < total)
            break;
        if ((sRx[0] >> 4) == 3 && rem >= 2) {           /* PUBLISH */
            int tl = (sRx[i] << 8) | sRx[i + 1];
            int po = i + 2 + tl, pl = total - po;

            if ((sRx[0] & 6) != 0)
                po += 2, pl -= 2;                        /* packet id (qos>0) */
            if (pl > 0 && pl <= (int)sizeof sQ[0] &&
                ((sQHead + 1) % QN) != sQTail) {
                memcpy(sQ[sQHead], sRx + po, (size_t)pl);
                sQLen[sQHead] = pl;
                sQHead = (sQHead + 1) % QN;
            }
        }
        memmove(sRx, sRx + total, (size_t)(sRxLen - total));
        sRxLen -= total;
    }
more:
    ;
}

static void MqClose(void)
{
    if (sTcp != INVALID_SOCKET)
        CLOSESOCK(sTcp);
    sTcp = INVALID_SOCKET;
    sTxLen = sRxLen = sQHead = sQTail = 0;
    sTcpDead = 0;
    sRelayOn = 0;
}

/* Connect to broker `idx` and subscribe.  `topicBase` is the room's topic. */
static int MqOpen(int idx, const char *topicBase, int amHost)
{
    struct addrinfo hints, *res = NULL;
    unsigned char pkt[256], *p = pkt;
    char clientId[32];
    double until;
    const char *host = kBroker[idx][0], *port = kBroker[idx][1];
    char hbuf[128], pbuf[16];
    unsigned long nb = 1;
    int cl, rem, ok = 0;
    int flag = 1;

    if (getenv("KATAM_NET_BROKER")) {   /* test knob: host:port */
        const char *e = getenv("KATAM_NET_BROKER");
        const char *c = strchr(e, ':');

        snprintf(hbuf, sizeof hbuf, "%.*s", c ? (int)(c - e) : (int)strlen(e), e);
        snprintf(pbuf, sizeof pbuf, "%s", c ? c + 1 : "1883");
        host = hbuf; port = pbuf;
    }
    memset(&hints, 0, sizeof hints);
    hints.ai_family = AF_INET;
    hints.ai_socktype = SOCK_STREAM;
    if (getaddrinfo(host, port, &hints, &res) != 0 || !res)
        return 0;
    sTcp = socket(AF_INET, SOCK_STREAM, 0);
    if (sTcp == INVALID_SOCKET) {
        freeaddrinfo(res);
        return 0;
    }
#ifdef _WIN32
    ioctlsocket(sTcp, FIONBIO, &nb);
#else
    fcntl(sTcp, F_SETFL, fcntl(sTcp, F_GETFL, 0) | O_NONBLOCK);
    (void)nb;
#endif
    setsockopt(sTcp, IPPROTO_TCP, TCP_NODELAY, (const char *)&flag, sizeof flag);
    connect(sTcp, res->ai_addr, (socklen_t_)res->ai_addrlen);
    freeaddrinfo(res);

    /* wait for the connection (writable), up to 4 s */
    until = NowMs() + 4000;
    while (NowMs() < until) {
        fd_set w, e;
        struct timeval tv = { 0, 100000 };

        FD_ZERO(&w); FD_ZERO(&e);
        FD_SET(sTcp, &w); FD_SET(sTcp, &e);
        if (select((int)sTcp + 1, NULL, &w, &e, &tv) > 0) {
            ok = FD_ISSET(sTcp, &w) != 0;
            break;
        }
    }
    if (!ok) {
        MqClose();
        return 0;
    }

    /* CONNECT */
    snprintf(clientId, sizeof clientId, "katam%08x", (unsigned)rand() * 2654435761u);
    cl = (int)strlen(clientId);
    rem = 10 + 2 + cl;
    *p++ = 0x10; p += MqVarint(p, (unsigned)rem);
    *p++ = 0; *p++ = 4; memcpy(p, "MQTT", 4); p += 4;
    *p++ = 4;                           /* level 3.1.1 */
    *p++ = 0x02;                        /* clean session */
    *p++ = 0; *p++ = 60;                /* keepalive */
    *p++ = (unsigned char)(cl >> 8); *p++ = (unsigned char)cl;
    memcpy(p, clientId, (size_t)cl); p += cl;
    MqQueue(pkt, (int)(p - pkt));

    /* SUBSCRIBE to the other side's topic */
    snprintf(sTopicPub, sizeof sTopicPub, "%s/%s", topicBase, amHost ? "h" : "j");
    snprintf(sTopicSub, sizeof sTopicSub, "%s/%s", topicBase, amHost ? "j" : "h");
    p = pkt;
    cl = (int)strlen(sTopicSub);
    *p++ = 0x82; p += MqVarint(p, (unsigned)(2 + 2 + cl + 1));
    *p++ = 0; *p++ = 1;
    *p++ = (unsigned char)(cl >> 8); *p++ = (unsigned char)cl;
    memcpy(p, sTopicSub, (size_t)cl); p += cl;
    *p++ = 0;                           /* qos 0 */
    MqQueue(pkt, (int)(p - pkt));
    MqFlush();

    /* wait for CONNACK (0x20) */
    until = NowMs() + 4000;
    ok = 0;
    sNow = NowMs();
    while (NowMs() < until && !sTcpDead) {
        int n = recv(sTcp, (char *)sRx + sRxLen, (int)sizeof sRx - sRxLen, 0);

        if (n > 0)
            sRxLen += n;
        MqFlush();
        if (sRxLen >= 4 && sRx[0] == 0x20) {
            ok = sRx[3] == 0;
            memmove(sRx, sRx + 4, (size_t)(sRxLen - 4));
            sRxLen -= 4;
            break;
        }
#ifdef _WIN32
        Sleep(10);
#else
        usleep(10000);
#endif
    }
    if (!ok) {
        MqClose();
        return 0;
    }
    sRelayOn = 1;
    sLastPing = NowMs();
    return 1;
}

static void SendRaw(const void *buf, int len)
{
    if (sSock == INVALID_SOCKET || !sHavePeer)
        return;
    if (sRelayOn) {
        MqPublish(buf, len);
        sLastTx = sNow;
        return;
    }
    sendto(sSock, (const char *)buf, len, 0, (struct sockaddr *)&sPeer,
           (socklen_t_)sPeerLen);
    sLastTx = sNow;
}

static void SendCtl(int type, unsigned a, unsigned b)
{
    unsigned char buf[32], *p = buf;

    P32(&p, MAGIC); P8(&p, type); P8(&p, 1); P16(&p, 0);
    P32(&p, a); P32(&p, b);
    SendRaw(buf, (int)(p - buf));
}

static void ResetStreams(void)
{
    sOutCnt = sOutAck = sInCnt = sExch = sCons = 0;
}

static void SetStatus(const char *fmt, int a, int b)
{
    snprintf(sStatus, sizeof sStatus, fmt, a, b);
}

/* --- lifecycle ------------------------------------------------------------ */

static int OpenSock(int bindPort)
{
    struct sockaddr_in a;
    unsigned long nb = 1;

#ifdef _WIN32
    if (!sWsa) {
        WSADATA w;

        if (WSAStartup(MAKEWORD(2, 2), &w) != 0)
            return 0;
        sWsa = 1;
    }
#endif
    sSock = socket(AF_INET, SOCK_DGRAM, 0);
    if (sSock == INVALID_SOCKET)
        return 0;
#ifdef _WIN32
    ioctlsocket(sSock, FIONBIO, &nb);
    {   /* a UDP "connection reset" from a closed peer must not poison recv */
        DWORD ret = 0; BOOL off = FALSE;
        WSAIoctl(sSock, _WSAIOW(IOC_VENDOR, 12), &off, sizeof off, NULL, 0,
                 &ret, NULL, NULL);
    }
#else
    fcntl(sSock, F_SETFL, fcntl(sSock, F_GETFL, 0) | O_NONBLOCK);
    (void)nb;
#endif
    memset(&a, 0, sizeof a);
    a.sin_family = AF_INET;
    a.sin_addr.s_addr = htonl(INADDR_ANY);
    a.sin_port = htons((unsigned short)bindPort);
    if (bind(sSock, (struct sockaddr *)&a, sizeof a) != 0) {
        CLOSESOCK(sSock);
        sSock = INVALID_SOCKET;
        return 0;
    }
    return 1;
}

void NetStop(void)
{
    if (sSock != INVALID_SOCKET) {
        if (sHavePeer)
            SendCtl(T_BYE, 0, 0);
        CLOSESOCK(sSock);
    }
    sSock = INVALID_SOCKET;
    MqClose();
    sPhase = PH_OFF;
    sHavePeer = 0;
    sWasMulti = 0;
    sEpoch = 0;
    ResetStreams();
    sCode[0] = 0;
    snprintf(sStatus, sizeof sStatus, "Offline");
}

int NetHost(int port)
{
    NetStop();
    if (!OpenSock(port)) {
        snprintf(sStatus, sizeof sStatus, "Could not open UDP port %d", port);
        return 0;
    }
    sHost = 1;
    sPhase = PH_WAIT;
    sRttMin = 1e9; sPingSeq = sPongs = 0;
    sNow = sLastRx = NowMs();
    SetStatus("Hosting on UDP port %d - waiting for a player...", port, 0);
    return 1;
}


/* --- room codes ------------------------------------------------------------
 *
 * A code is the host's public address (found with STUN) plus a checksum,
 * written in 12 characters.  There is no server: the joiner decodes the code
 * and sends its HELLO straight to that address.  That works when the host's
 * router lets the packet in (open NAT, port forward, VPN); it cannot work
 * through a router that blocks unsolicited UDP.
 */
static const char kAlpha[] = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";   /* 32 */

static void EncodeCode(unsigned ip, unsigned port, char *out)
{
    unsigned char b[7];
    unsigned long long v = 0;
    unsigned sum = 0;
    int i, o = 0;

    b[0] = (unsigned char)(ip >> 24); b[1] = (unsigned char)(ip >> 16);
    b[2] = (unsigned char)(ip >> 8);  b[3] = (unsigned char)ip;
    b[4] = (unsigned char)(port >> 8); b[5] = (unsigned char)port;
    for (i = 0; i < 6; i++)
        sum += b[i] * (unsigned)(i + 7);
    b[6] = (unsigned char)(sum ^ 0x5A);
    for (i = 0; i < 7; i++)
        v = (v << 8) | b[i];
    {
        char raw[13];

        for (i = 11; i >= 0; i--) {
            raw[i] = kAlpha[v & 31];
            v >>= 5;
        }
        for (i = 0; i < 12; i++) {
            if (i && i % 4 == 0)
                out[o++] = '-';
            out[o++] = raw[i];
        }
        out[o] = 0;
    }
}

/* Returns 1 and the address/port when `text` is a valid code. */
static int DecodeCode(const char *text, unsigned *ip, unsigned *port)
{
    unsigned long long v = 0;
    unsigned char b[7];
    unsigned sum = 0;
    int n = 0, i;

    for (; *text; text++) {
        char c = *text;
        const char *q;

        if (c == '-' || c == ' ')
            continue;
        if (c >= 'a' && c <= 'z')
            c = (char)(c - 32);
        q = strchr(kAlpha, c);
        if (!q)
            return 0;
        v = (v << 5) | (unsigned long long)(q - kAlpha);
        n++;
    }
    if (n != 12)
        return 0;
    for (i = 6; i >= 0; i--) {
        b[i] = (unsigned char)(v & 255);
        v >>= 8;
    }
    for (i = 0; i < 6; i++)
        sum += b[i] * (unsigned)(i + 7);
    if (b[6] != (unsigned char)(sum ^ 0x5A))
        return 0;
    *ip = ((unsigned)b[0] << 24) | ((unsigned)b[1] << 16) | ((unsigned)b[2] << 8) | b[3];
    *port = ((unsigned)b[4] << 8) | b[5];
    return 1;
}

/* Ask a STUN server what address the Internet sees this socket as. */
static int StunQuery(const char *host, int port, unsigned *ip, unsigned *outPort)
{
    struct addrinfo hints, *res = NULL;
    char ps[16];
    unsigned char req[20], buf[512];
    int tries, i;
    unsigned char txn[12];

    memset(&hints, 0, sizeof hints);
    hints.ai_family = AF_INET;
    hints.ai_socktype = SOCK_DGRAM;
    snprintf(ps, sizeof ps, "%d", port);
    if (getaddrinfo(host, ps, &hints, &res) != 0 || !res)
        return 0;
    for (i = 0; i < 12; i++)
        txn[i] = (unsigned char)(rand() & 255);
    req[0] = 0; req[1] = 1; req[2] = 0; req[3] = 0;
    req[4] = 0x21; req[5] = 0x12; req[6] = 0xA4; req[7] = 0x42;
    memcpy(req + 8, txn, 12);

    for (tries = 0; tries < 3; tries++) {
        double until;

        sendto(sSock, (const char *)req, 20, 0, res->ai_addr, (socklen_t_)res->ai_addrlen);
        until = NowMs() + 600;
        while (NowMs() < until) {
            struct sockaddr_storage from;
            socklen_t_ fl = sizeof from;
            int n = recvfrom(sSock, (char *)buf, sizeof buf, 0, (struct sockaddr *)&from, &fl);

            if (n < 0) {
#ifdef _WIN32
                Sleep(10);
#else
                usleep(10000);
#endif
                continue;
            }
            if (n >= 20 && buf[0] == 0x01 && buf[1] == 0x01 && memcmp(buf + 8, txn, 12) == 0) {
                int pos = 20;

                while (pos + 4 <= n) {
                    int type = (buf[pos] << 8) | buf[pos + 1];
                    int len = (buf[pos + 2] << 8) | buf[pos + 3];
                    const unsigned char *v = buf + pos + 4;

                    if (pos + 4 + len > n)
                        break;
                    if ((type == 0x0020 || type == 0x0001) && len >= 8 && v[1] == 1) {
                        unsigned p = ((unsigned)v[2] << 8) | v[3];
                        unsigned a = ((unsigned)v[4] << 24) | ((unsigned)v[5] << 16)
                                   | ((unsigned)v[6] << 8) | v[7];

                        if (type == 0x0020) {
                            p ^= 0x2112u;
                            a ^= 0x2112A442u;
                        }
                        *ip = a; *outPort = p;
                        freeaddrinfo(res);
                        return 1;
                    }
                    pos += 4 + ((len + 3) & ~3);
                }
            }
        }
    }
    freeaddrinfo(res);
    return 0;
}


static void RoomTopic(const char *code, char *out, size_t size)
{
    char raw[24];
    int n = 0;

    for (; *code && n < 20; code++)
        if (*code != '-')
            raw[n++] = *code;
    raw[n] = 0;
    snprintf(out, size, "katam-relay-v1/%s", raw);
}

static int NetHostRelay(void)
{
    int idx;

    NetStop();
    if (!OpenSock(0)) {
        snprintf(sStatus, sizeof sStatus, "Could not open a socket");
        return 0;
    }
    sHost = 1;
    sNow = NowMs();
    srand((unsigned)(NowMs() * 1000.0) ^ (unsigned)(size_t)&idx);
    for (idx = 0; idx < N_BROKER; idx++) {
        char topic[64];
        unsigned a = ((unsigned)idx << 24) | ((unsigned)rand() & 0xFFFFFF);
        unsigned b = (unsigned)rand() & 0xFFFF;

        EncodeCode(a, b, sCode);
        RoomTopic(sCode, topic, sizeof topic);
        if (MqOpen(idx, topic, 1)) {
            sHavePeer = 1;
            sPhase = PH_WAIT;
            sRttMin = 1e9; sPingSeq = sPongs = 0;
            sLastRx = sNow = NowMs();
            snprintf(sStatus, sizeof sStatus,
                     "Room code %s - waiting for the other player...", sCode);
            return 1;
        }
    }
    NetStop();
    snprintf(sStatus, sizeof sStatus,
             "Could not reach any relay server (check the internet)");
    return 0;
}

static int NetJoinRelay(const char *text)
{
    unsigned a, b;
    char topic[64], canon[24];

    NetStop();
    if (!DecodeCode(text, &a, &b) || (a >> 24) >= N_BROKER) {
        snprintf(sStatus, sizeof sStatus, "That room code is not valid");
        return 0;
    }
    if (!OpenSock(0)) {
        snprintf(sStatus, sizeof sStatus, "Could not open a socket");
        return 0;
    }
    EncodeCode(a, b, canon);
    RoomTopic(canon, topic, sizeof topic);
    sNow = NowMs();
    if (!MqOpen((int)(a >> 24), topic, 0)) {
        NetStop();
        snprintf(sStatus, sizeof sStatus,
                 "Could not reach the relay server (check the internet)");
        return 0;
    }
    sHost = 0;
    sHavePeer = 1;
    sPhase = PH_CONNECT;
    sLastRx = sNow = NowMs();
    snprintf(sStatus, sizeof sStatus, "Joining room %s ...", canon);
    return 1;
}

void NetSetRelay(int on) { sRelayWanted = on != 0; }
int NetRelayWanted(void) { return sRelayWanted; }

int NetHostCode(int port)
{
    if (sRelayWanted)
        return NetHostRelay();
    static const char *const kStun[][2] = {
        { "stun.l.google.com", "19302" }, { "stun.cloudflare.com", "3478" },
        { "stun1.l.google.com", "19302" }, { "stun.nextcloud.com", "3478" },
    };
    unsigned ip = 0, pub = 0;
    int i;

    if (!NetHost(port))
        return 0;
    sCode[0] = 0;
    for (i = 0; i < 4; i++) {
        if (StunQuery(kStun[i][0], atoi(kStun[i][1]), &ip, &pub)) {
            EncodeCode(ip, pub, sCode);
            SetStatus("Room code ready - waiting for the other player...", 0, 0);
            snprintf(sStatus, sizeof sStatus,
                     "Room code %s - waiting for the other player...", sCode);
            return 1;
        }
    }
    NetStop();
    snprintf(sStatus, sizeof sStatus,
             "Could not reach the internet to make a room code");
    return 0;
}

/* Host: the friend's own code.  Starts sending to them so their router lets
 * the reply in. */
int NetSetPeerCode(const char *text)
{
    unsigned ip, port;
    struct sockaddr_in *a = (struct sockaddr_in *)&sPeer;

    if (!sHost || sSock == INVALID_SOCKET || sPhase != PH_WAIT)
        return 0;
    if (!DecodeCode(text, &ip, &port)) {
        snprintf(sStatus, sizeof sStatus, "That friend code is not valid");
        return 0;
    }
    memset(&sPeer, 0, sizeof sPeer);
    a->sin_family = AF_INET;
    a->sin_addr.s_addr = htonl(ip);
    a->sin_port = htons((unsigned short)port);
    sPeerLen = (int)sizeof *a;
    sHavePeer = 1;
    snprintf(sStatus, sizeof sStatus, "Trying to reach your friend...");
    return 1;
}

const char *NetCode(void) { return sSock != INVALID_SOCKET ? sCode : ""; }

int NetJoin(const char *addr, int port)
{
    if (sRelayWanted)
        return NetJoinRelay(addr);
    struct addrinfo hints, *res = NULL;
    char ps[16];

    char dotted[32];
    unsigned cip, cport;
    int byCode = 0;

    NetStop();
    if (!strchr(addr, '.') && !strchr(addr, ':') &&
        DecodeCode(addr, &cip, &cport)) {
        byCode = 1;
        snprintf(dotted, sizeof dotted, "%u.%u.%u.%u", cip >> 24,
                 (cip >> 16) & 255, (cip >> 8) & 255, cip & 255);
        addr = dotted;
        port = (int)cport;
    } else if (!strchr(addr, '.') && !strchr(addr, ':') && addr[0]) {
        /* neither an address nor a valid code */
        if (strlen(addr) >= 8) {
            snprintf(sStatus, sizeof sStatus, "That room code is not valid");
            return 0;
        }
    }
    memset(&hints, 0, sizeof hints);
    hints.ai_family = AF_INET;
    hints.ai_socktype = SOCK_DGRAM;
    snprintf(ps, sizeof ps, "%d", port);
#ifdef _WIN32
    if (!sWsa) {
        WSADATA w;

        if (WSAStartup(MAKEWORD(2, 2), &w) != 0)
            return 0;
        sWsa = 1;
    }
#endif
    if (getaddrinfo(addr, ps, &hints, &res) != 0 || !res) {
        snprintf(sStatus, sizeof sStatus, "Cannot resolve address");
        return 0;
    }
    memcpy(&sPeer, res->ai_addr, res->ai_addrlen);
    sPeerLen = (int)res->ai_addrlen;
    freeaddrinfo(res);
    if (!OpenSock(0)) {
        snprintf(sStatus, sizeof sStatus, "Could not open a UDP socket");
        return 0;
    }
    sHavePeer = 1;
    sHost = 0;
    sPhase = PH_CONNECT;
    snprintf(sTarget, sizeof sTarget, "%s:%d", addr, port);
    sNow = sLastRx = NowMs();
    sCode[0] = 0;
    snprintf(sStatus, sizeof sStatus, "Connecting to %s ...", sTarget);
    if (byCode) {
        /* Our own public address, as a code.  Giving it to the host lets
         * the host send to us first, which opens a path through both
         * routers (hole punching). */
        static const char *const kStun[][2] = {
            { "stun.l.google.com", "19302" }, { "stun.cloudflare.com", "3478" },
            { "stun1.l.google.com", "19302" },
        };
        unsigned mip, mport;
        int k;

        for (k = 0; k < 3; k++) {
            if (StunQuery(kStun[k][0], atoi(kStun[k][1]), &mip, &mport)) {
                EncodeCode(mip, mport, sCode);
                snprintf(sStatus, sizeof sStatus,
                         "Connecting... if it takes long, give the host YOUR code: %s",
                         sCode);
                break;
            }
        }
    }
    return 1;
}

/* --- receiving ------------------------------------------------------------ */

static unsigned ChoosePad(double rttMs)
{
    int frames = (int)(rttMs / 16.67 + 0.999) + 3;   /* round trip + margin */
    const char *e = getenv("KATAM_NET_PAD");    /* test knob: frames */

    if (e && atoi(e) > 0)
        frames = atoi(e);

    if (frames < 2) frames = 2;
    if (frames > 24) frames = 24;
    return (unsigned)frames * SLOTS;
}

static void GoUp(void)
{
    sPhase = PH_UP;
    ResetStreams();
    sRunFrames = sStalledFrames = 0;
}

static void HandleData(const unsigned char *p, int len, int inMulti)
{
    unsigned epoch, ack, base, n, i;

    if (len < 16)
        return;
    epoch = G32(&p); ack = G32(&p); base = G32(&p); n = G16(&p);
    (void)G16(&p);                       /* reserved */
    if (n > MAX_WORDS || (int)(16 + n * 2) > len)
        return;
    if (epoch > sEpoch) {                /* the peer restarted the streams */
        sEpoch = epoch;
        ResetStreams();
    } else if (epoch < sEpoch) {
        return;
    }
    if (!inMulti)
        return;                          /* not listening to words yet */
    if (ack > sOutAck && ack <= sOutCnt)
        sOutAck = ack;
    for (i = 0; i < n; i++) {
        unsigned idx = base + i;
        unsigned w = G16(&p);

        if (idx == sInCnt) {
            sIn[idx & (RING - 1)] = (unsigned short)w;
            sInCnt++;
        }
    }
}

static void Receive(int inMulti)
{
    unsigned char buf[2048];

    if (sRelayOn) {
        MqPump();
        if (sTcpDead && sPhase != PH_LOST) {
            sPhase = PH_LOST;
            snprintf(sStatus, sizeof sStatus, "Lost the connection to the relay");
        }
    }

    for (;;) {
        struct sockaddr_storage from;
        socklen_t_ fl = sizeof from;
        int n;
        const unsigned char *p = buf;
        unsigned type, a, b;

        if (sRelayOn) {
            if (sQTail == sQHead)
                break;
            n = sQLen[sQTail] < (int)sizeof buf ? sQLen[sQTail] : 0;
            memcpy(buf, sQ[sQTail], (size_t)n);
            sQTail = (sQTail + 1) % QN;
            memset(&from, 0, sizeof from);
            fl = 0;
        } else {
            n = recvfrom(sSock, (char *)buf, sizeof buf, 0,
                         (struct sockaddr *)&from, &fl);
        }
        if (n < 0)
            break;
        if (n < 8 || G32(&p) != MAGIC)
            continue;
        type = G8(&p); (void)G8(&p); (void)G16(&p);

        if (sRelayOn) {
            /* the topic already says who is talking */
        } else if (sHost && !sHavePeer) {
            if (type != T_HELLO)
                continue;
            memcpy(&sPeer, &from, fl);
            sPeerLen = (int)fl;
            sHavePeer = 1;
        } else if (sHost) {
            /* only the first player's address is accepted */
            if (fl != (socklen_t_)sPeerLen || memcmp(&from, &sPeer, fl) != 0) {
                struct sockaddr_in *x = (struct sockaddr_in *)&from;
                struct sockaddr_in *y = (struct sockaddr_in *)&sPeer;

                if (x->sin_addr.s_addr != y->sin_addr.s_addr ||
                    x->sin_port != y->sin_port)
                    continue;
            }
        }
        {   /* test knob: KATAM_NET_DROP=<percent> drops incoming datagrams */
            static int drop = -1;

            if (drop < 0) {
                const char *e = getenv("KATAM_NET_DROP");
                drop = e ? atoi(e) : 0;
            }
            if (drop > 0 && (rand() % 100) < drop)
                continue;
        }
        sLastRx = sNow;

        switch (type) {
        case T_HELLO:
            if (sHost) {
                SendCtl(T_WELCOME, 0, 0);
                if (sPhase == PH_WAIT || sPhase == PH_LOST) {
                    sPhase = PH_PING;
                    sPingSeq = sPongs = 0;
                    sRttMin = 1e9;
                    SetStatus("Player found - measuring the connection...", 0, 0);
                }
            }
            break;
        case T_WELCOME:
            if (!sHost && sPhase == PH_CONNECT) {
                sPhase = PH_PING;
                SetStatus("Connected - measuring the connection...", 0, 0);
            }
            break;
        case T_PING:
            if (!sHost) {
                a = G32(&p);
                SendCtl(T_PONG, a, 0);
            }
            break;
        case T_PONG:
            if (sHost && sPhase == PH_PING) {
                a = G32(&p);
                if (a < PING_COUNT + 2) {
                    double r = sNow - sPingSent[a];

                    if (r < sRttMin)
                        sRttMin = r;
                    sPongs++;
                }
            }
            break;
        case T_START:
            if (!sHost) {
                a = G32(&p); b = G32(&p);
                if (sPhase != PH_UP) {
                    sPingMs = (int)b;
                    GoUp();
                }
                SendCtl(T_START, a, b);      /* acknowledge */
            } else if (sPhase == PH_PING) {
                /* the joiner echoed START: both ends agree */
                GoUp();
            }
            break;
        case T_DATA:
            if (sPhase == PH_PING && !sHost) {
                GoUp();
            } else if (sPhase == PH_PING && sHost) {
                GoUp();
            }
            if (sPhase == PH_UP)
                HandleData(buf + 8, n - 8, inMulti);
            break;
        case T_BYE:
            sPhase = PH_LOST;
            snprintf(sStatus, sizeof sStatus, "The other player left");
            break;
        }
    }
}

/* --- per frame ------------------------------------------------------------ */

static void SendData(void)
{
    unsigned char buf[8 + 20 + MAX_WORDS * 2], *p = buf;
    unsigned from = sOutAck, n = sOutCnt - sOutAck, i;

    if (n > MAX_WORDS)
        n = MAX_WORDS;
    P32(&p, MAGIC); P8(&p, T_DATA); P8(&p, 1); P16(&p, 0);
    P32(&p, sEpoch); P32(&p, sInCnt); P32(&p, from);
    P16(&p, n); P16(&p, 0);
    for (i = 0; i < n; i++)
        P16(&p, sOut[(from + i) & (RING - 1)]);
    SendRaw(buf, (int)(p - buf));
}

static int WordAvail(unsigned n)
{
    if (sHost)
        return 1;           /* the parent's transfer never waits: see below */
    return n < sInCnt;
}

void NetPoll(int inMulti)
{
    if (sSock == INVALID_SOCKET)
        return;
    sNow = NowMs();

    if (inMulti && !sWasMulti) {
        /* entering link mode: start both streams over together */
        sEpoch++;
        ResetStreams();
    }
    sWasMulti = inMulti;

    Receive(inMulti);

    switch (sPhase) {
    case PH_WAIT:
        if (sHavePeer && !sRelayOn && sNow - sLastTx > 250)
            SendCtl(T_WELCOME, 0, 0);       /* punch toward the friend */
        break;
    case PH_CONNECT:
        if (sNow - sLastTx > 250)
            SendCtl(T_HELLO, 0, 0);
        break;
    case PH_PING:
        if (sHost) {
            if (sPingSeq < PING_COUNT && sNow - sLastTx > 25) {
                sPingSent[sPingSeq] = sNow;
                SendCtl(T_PING, (unsigned)sPingSeq++, 0);
            } else if (sPingSeq >= PING_COUNT && sNow - sLastTx > 100) {
                double r = sPongs ? sRttMin : 100.0;

                sPad = ChoosePad(r);
                sPingMs = (int)r;
                SendCtl(T_START, sPad / SLOTS, (unsigned)sPingMs);
            }
        } else if (sNow - sLastTx > 250) {
            SendCtl(T_HELLO, 0, 0);
        }
        break;
    case PH_UP:
        if (sNow - sLastRx > TIMEOUT_MS) {
            sPhase = PH_LOST;
            snprintf(sStatus, sizeof sStatus, "Connection lost");
            break;
        }
        SendData();
        /* Transfers are gated one at a time in NetExchange: a skipped
         * transfer loses no word, it only waits for the peer's.  (A whole
         * frame is not needed -- the lobby clocks one transfer a frame.) */
        sFrameOk = inMulti && (sOutCnt - sOutAck <= RING - 2 * SLOTS);
        if (inMulti) {
            if (sFrameOk && WordAvail(sExch)) sRunFrames++; else sStalledFrames++;
        }
        snprintf(sStatus, sizeof sStatus,
                 "Connected - ping %d ms, buffer %u frames%s", sPingMs,
                 sHost ? sPad / SLOTS : 0u,
                 inMulti ? "" : " (waiting for both players to open Multiplayer)");
        break;
    case PH_LOST:
        if (sHost && sHavePeer) {
            /* a new HELLO from the same player restarts the handshake */
        }
        break;
    default:
        break;
    }
}

void NetService(void) { NetPoll(sWasMulti); }
int NetUp(void) { return sPhase == PH_UP; }
int NetActive(void) { return sSock != INVALID_SOCKET; }
int NetIsHost(void) { return sHost; }
int NetFrameOk(void) { return sPhase == PH_UP && sFrameOk; }
const char *NetStatus(void) { return sStatus; }
int NetPingMs(void) { return sPingMs; }
unsigned NetStalledFrames(void) { return sStalledFrames; }
void NetDebug(char *out, int size)
{
    snprintf(out, (size_t)size,
             "epoch %u out %u acked %u in %u exch %u pad %u run %u stalled %u",
             sEpoch, sOutCnt, sOutAck, sInCnt, sExch, sPad, sRunFrames,
             sStalledFrames);
}

unsigned NetRunFrames(void) { return sRunFrames; }

int NetExchange(unsigned short send, unsigned short *peerWord)
{
    unsigned n = sExch;

    if (sPhase != PH_UP || !sFrameOk)
        return 0;
    if (sHost) {
        /* The parent must never leave a transfer pending: the game reads a
         * pending start bit as a cable fault and starts over.  So when the
         * child's next word has not arrived, the slot reads 0xFFFF (nobody
         * there) and no word is used up.  Once the pad is behind us that
         * only happens if the network stalls. */
        if (n < sPad)
            *peerWord = 0xFFFF;
        else if (sCons < sInCnt)
            *peerWord = sIn[(sCons++) & (RING - 1)];
        else
            *peerWord = 0xFFFF;
    } else {
        if (n >= sInCnt)
            return 0;       /* the child just waits for the parent's word */
        *peerWord = sIn[n & (RING - 1)];
    }
    sOut[sOutCnt & (RING - 1)] = send;
    sOutCnt++;
    sExch++;
    return 1;
}
NETUDPC_EOF
cat > "$KB/net/net_udp.h" <<'NETUDPH_EOF'
#ifndef NET_UDP_H
#define NET_UDP_H
/* Two-player UDP link.  No game headers; see net_udp.c. */
#ifdef __cplusplus
extern "C" {
#endif
int  NetHost(int port);
int  NetHostCode(int port);
void NetSetRelay(int on);
int  NetRelayWanted(void);
const char *NetCode(void);
int  NetSetPeerCode(const char *code);
int  NetJoin(const char *addr, int port);
void NetStop(void);
void NetPoll(int inMulti);
void NetService(void);
int  NetUp(void);
int  NetActive(void);
int  NetIsHost(void);
int  NetFrameOk(void);
int  NetExchange(unsigned short send, unsigned short *peerWord);
const char *NetStatus(void);
int  NetPingMs(void);
unsigned NetStalledFrames(void);
unsigned NetRunFrames(void);
void NetDebug(char *out, int size);
#ifdef __cplusplus
}
#endif
#endif
NETUDPH_EOF
cat > "$KB/net/mp_native.c" <<'MPNATIVE_EOF'
/* The native counterpart of platform/web/mp_js.c.
 *
 * There is no page here to supply a JavaScript transport, so PortMpJsTransport
 * returns NULL.  What a native build has instead is a UDP transport
 * (native/net_udp.c): PortNetHost / PortNetJoin attach it as the cable, and
 * the game's own link code does the rest -- see docs/MULTIPLAYER.md.
 */

#include "port/port.h"
#include "port/mp.h"
#include "gba/io_reg.h"
#include <stdio.h>
#include <string.h>
#include "net_udp.h"

#define SIOCNT_REG  (*(vu16 *)(GBA_IO_BASE + REG_OFFSET_SIOCNT))

/* C linkage for the 64-bit builds -- see tools/cxxify.py. */
#ifdef __cplusplus
extern "C" {
#endif

struct PortMpTransport *PortMpJsTransport(void)
{
    return 0;
}

static int NetOpen(struct PortMpTransport *t, int players)
{
    (void)t; (void)players;
    return NetActive();
}

static void NetClose(struct PortMpTransport *t)
{
    (void)t;
    NetStop();
}

static void NetPollT(struct PortMpTransport *t, struct PortMpLink *link)
{
    (void)t;
    /* multi-play mode is SIOCNT bits 12-13 == 2 */
    NetPoll((SIOCNT_REG & 0x3000) == 0x2000);
    link->up = (u8)NetUp();
    link->selfId = NetIsHost() ? 0 : 1;
    link->players = 2;
    link->error = 0;
}

static int NetExchangeT(struct PortMpTransport *t, u16 send,
                        u16 recv[PORT_MP_PLAYERS])
{
    unsigned short w;
    int i;

    (void)t;
    if (!NetExchange(send, &w))
        return 0;
    for (i = 0; i < PORT_MP_PLAYERS; i++)
        recv[i] = 0xFFFF;
    recv[NetIsHost() ? 1 : 0] = w;
    return 1;
}

static struct PortMpTransport sNetTransport = {
    "udp", NetOpen, NetClose, NetPollT, NetExchangeT, 0
};

int PortNetHost(int port)
{
    if (!NetHost(port))
        return 0;
    return PortMpAttach(&sNetTransport, 2);
}

int PortNetHostCode(int port)
{
    if (!NetHostCode(port))
        return 0;
    return PortMpAttach(&sNetTransport, 2);
}

void PortNetSetRelay(int on) { NetSetRelay(on); }
int PortNetRelayWanted(void) { return NetRelayWanted(); }
int PortNetPeerCode(const char *code) { return NetSetPeerCode(code); }

const char *PortNetCode(void) { return NetCode(); }

int PortNetJoin(const char *addr, int port)
{
    if (!NetJoin(addr, port))
        return 0;
    return PortMpAttach(&sNetTransport, 2);
}

void PortNetStop(void)
{
    PortMpDetach();         /* closes the transport, which stops the socket */
    NetStop();
}

const char *PortNetStatus(void) { return NetStatus(); }
int PortNetActive(void) { return NetActive(); }
int PortNetUp(void) { return NetUp(); }
/* The game's own lobby state, read straight from its fixed RAM addresses
 * (see build/generated/port/ram_symbols.h), so a log shows where the link
 * handshake is stuck. */
#define LB8(o)  (*(volatile u8 *)(0x03000490 + (o)))
#define LB16(o) (*(volatile u16 *)(0x03000490 + (o)))

static void LobbyDebug(char *out, size_t size)
{
    volatile u16 *rx = (volatile u16 *)0x03000478;

    snprintf(out, size,
             " | lobby mode %d units %u st02 %u st03 %02X cnt %04X/%04X "
             "recv %04X %04X %04X %04X sio %04X",
             (int)*(volatile s32 *)0x0300050C, LB8(1), LB8(2), LB8(3),
             LB16(6), LB16(8), rx[0], rx[1], rx[2], rx[3], SIOCNT_REG);
}

void PortNetDebug(char *out, int size)
{
    u32 t = 0, st = 0;

    NetDebug(out, size);
    PortSioStats(&t, &st);
    {
        size_t n = strlen(out);

        snprintf(out + n, (size_t)size - n, " | sio transfers %u stalls %u",
                 (unsigned)t, (unsigned)st);
        n = strlen(out);
        LobbyDebug(out + n, (size_t)size - n);
    }
}
void PortNetService(void) { if (NetActive()) NetService(); }

#ifdef __cplusplus
}
#endif
MPNATIVE_EOF
cat > "$KB/fixnet.py" <<'FIXNET_EOF'
#!/usr/bin/env python3
"""Install the UDP link: usage fixnet.py <port root> <net dir>.  Idempotent."""
import os, shutil, sys

root, netdir = sys.argv[1], sys.argv[2]
nat = os.path.join(root, "platform", "native")
for f in ("net_udp.c", "net_udp.h", "mp_native.c"):
    shutil.copyfile(os.path.join(netdir, f), os.path.join(nat, f))

cm = os.path.join(root, "CMakeLists.txt")
s = open(cm, newline="").read()
nl = "\r\n" if "\r\n" in s else "\n"
if "platform/native/net_udp.c" not in s:
    a = "  platform/native/mp_native.c" + nl
    assert a in s, "CMakeLists: mp_native.c line not found"
    s = s.replace(a, a + "  platform/native/net_udp.c" + nl, 1)
if "ws2_32" not in s:
    a = "target_link_libraries(katam PRIVATE comdlg32)"
    assert a in s, "CMakeLists: comdlg32 link not found"
    s = s.replace(a, a + nl + "  target_link_libraries(katam PRIVATE ws2_32)", 1)
open(cm, "w", newline="").write(s)

hs = os.path.join(nat, "host_sdl.c")
s = open(hs, newline="").read()
if "NetAutoStart();" not in s:
    nl = "\r\n" if "\r\n" in s else "\n"
    a = "    /* Attach the link transport at the requested frame"
    assert a in s, "host_sdl.c: attach anchor not found"
    s = s.replace(a, "    NetAutoStart();" + nl + nl + a, 1)
    open(hs, "w", newline="").write(s)
s = open(hs, newline="").read()
if '"--join"' not in s:
    nl = "\r\n" if "\r\n" in s else "\n"
    a = '        } else if (strcmp(a, "--mash") == 0) {'
    assert a in s, "host_sdl.c: --mash anchor not found"
    new = ('        } else if (strcmp(a, "--host") == 0) {' + nl +
           '            if (i + 1 < argc && argv[i + 1][0] != \'-\')' + nl +
           '                i++;        /* the port; menu.inc reads it */' + nl +
           '        } else if (strcmp(a, "--join") == 0) {' + nl +
           '            i = NeedValue(i, argc, argv);' + nl)
    s = s.replace(a, new + a, 1)
    h = '"  --mp loopback[:N]'
    if h in s:
        s = s.replace(h, '"  --host [port]      host an online game (UDP, default 7777)\\n"' + nl +
                      '"  --join ADDR[:PORT] join an online game\\n"' + nl + h, 1)
    open(hs, "w", newline="").write(s)
print("fixnet: ok")
FIXNET_EOF
run fixnet python3 "$KB/fixnet.py" . "$KB/net"
# Keep the game save next to katam.exe instead of in the user profile.
sed -i 's|pref = SDL_GetPrefPath("katam-port", "katam-port");|pref = SDL_GetBasePath();|' platform/native/save_file.c
grep -q 'pref = SDL_GetBasePath();' platform/native/save_file.c || die "could not redirect the save folder"
sed -i 's|%APPDATA%\\katam-port\\katam-port\\|the folder that holds katam.exe|' platform/native/README-windows.txt
rm -rf build/win32
run cmake cmake -S . -B build/win32 -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_FLAGS="-g -fno-omit-frame-pointer -fno-delete-null-pointer-checks -fno-isolate-erroneous-paths-dereference" \
    -DCMAKE_MAKE_PROGRAM="$KB/tools/ninja/ninja.exe" -DCMAKE_C_COMPILER="$(command -v gcc)" \
    -DCMAKE_TOOLCHAIN_FILE="$SRC/port/cmake/toolchain-windows-i686.cmake" \
    -DKATAM_SDL2_MINGW="$KB/tools/sdl2/i686-w64-mingw32"
run port cmake --build build/win32 -j "$JOBS"
run package cmake --build build/win32 --target package-windows
mkdir -p "$OUT"
cp -R build/win32/katam-port-windows-i686/* "$OUT/"
printf '\nDone.\n'
