/* KatamBuilderNative: builds the KATAM PC port using native Windows tools only. */
#include <windows.h>
#include <commdlg.h>
#include <shellapi.h>
#include <wincrypt.h>
#include <stdio.h>
#include <wchar.h>
#include "script.h"

#define N 4096
#define DEVKIT_URL L"https://github.com/skeeto/w64devkit/releases/download/v1.21.0/w64devkit-i686-1.21.0.zip"
#define DEVKIT_SHA "be63ae59d4ffe561cf5e82bc2f8e431a7044dfb3c0f05dd80e56d366c77e501b"

static int finish(int code)
{
    printf("\nPress Enter to close...");
    fflush(stdout);
    getchar();
    return code;
}

static DWORD run(wchar_t *cmd)
{
    STARTUPINFOW si = { sizeof si };
    PROCESS_INFORMATION pi;
    DWORD code = 1;
    fflush(stdout);
    if (!CreateProcessW(NULL, cmd, NULL, NULL, TRUE, 0, NULL, NULL, &si, &pi)) return 1;
    WaitForSingleObject(pi.hProcess, INFINITE);
    GetExitCodeProcess(pi.hProcess, &code);
    CloseHandle(pi.hProcess);
    CloseHandle(pi.hThread);
    return code;
}

static int exists(const wchar_t *p) { return GetFileAttributesW(p) != INVALID_FILE_ATTRIBUTES; }

static void makedir(const wchar_t *p) { CreateDirectoryW(p, NULL); }

/* Copies the files of one folder into another, replacing older copies.
 * Files that exist only in the destination (such as saves) are left alone. */
static int copytree(const wchar_t *from, const wchar_t *to)
{
    wchar_t pattern[N], a[N], b[N];
    WIN32_FIND_DATAW fd;
    HANDLE h;
    int ok = 1;

    if (!CreateDirectoryW(to, NULL) && GetLastError() != ERROR_ALREADY_EXISTS) return 0;
    _snwprintf(pattern, N - 1, L"%ls\\*", from);
    pattern[N - 1] = 0;
    h = FindFirstFileW(pattern, &fd);
    if (h == INVALID_HANDLE_VALUE) return 0;
    do {
        if (!wcscmp(fd.cFileName, L".") || !wcscmp(fd.cFileName, L"..")) continue;
        _snwprintf(a, N - 1, L"%ls\\%ls", from, fd.cFileName);
        _snwprintf(b, N - 1, L"%ls\\%ls", to, fd.cFileName);
        a[N - 1] = b[N - 1] = 0;
        if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) ok = copytree(a, b) && ok;
        else {
            /* A save that is already in the destination is never replaced. */
            size_t len = wcslen(fd.cFileName);
            int save = len > 4 && lstrcmpiW(fd.cFileName + len - 4, L".sav") == 0;

            if (!save || GetFileAttributesW(b) == INVALID_FILE_ATTRIBUTES)
                ok = CopyFileW(a, b, FALSE) && ok;
        }
    } while (FindNextFileW(h, &fd));
    FindClose(h);
    return ok;
}

static int sha256_matches(const wchar_t *path, const char *want)
{
    static BYTE buf[1 << 16];
    BYTE digest[32];
    char hex[65];
    DWORD got, len = sizeof digest;
    HCRYPTPROV prov = 0;
    HCRYPTHASH hash = 0;
    int ok = 0, i;
    HANDLE f = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, 0, NULL);
    if (f == INVALID_HANDLE_VALUE) return 0;
    if (CryptAcquireContextW(&prov, NULL, NULL, PROV_RSA_AES, CRYPT_VERIFYCONTEXT) &&
        CryptCreateHash(prov, CALG_SHA_256, 0, 0, &hash)) {
        while ((ok = ReadFile(f, buf, sizeof buf, &got, NULL)) && got)
            if (!CryptHashData(hash, buf, got, 0)) { ok = 0; break; }
        if (ok && CryptGetHashParam(hash, HP_HASHVAL, digest, &len, 0)) {
            for (i = 0; i < 32; i++) sprintf(hex + 2 * i, "%02x", digest[i]);
            ok = strcmp(hex, want) == 0;
        } else ok = 0;
    }
    if (hash) CryptDestroyHash(hash);
    if (prov) CryptReleaseContext(prov, 0);
    CloseHandle(f);
    return ok;
}

int wmain(int argc, wchar_t **argv)
{
    static wchar_t rom[N], sys[MAX_PATH], win[MAX_PATH], kb[MAX_PATH], kbf[MAX_PATH];
    static wchar_t path[N], zip[N], sh[N], cmd[2 * N], env[N];
    const wchar_t *unset[] = { L"DEVKITARM", L"DEVKITPRO", L"CC", L"CXX", L"CFLAGS", L"LDFLAGS",
                               L"MAKEFLAGS", L"CPATH", L"LIBRARY_PATH", L"PYTHONHOME", L"PYTHONPATH" };
    DWORD written;
    HANDLE f;
    size_t i;

    puts("KATAM PC builder, native Windows edition (Kirby & The Amazing Mirror)\n"
         "No game data is included. Use a ROM dumped from your own cartridge.\n");

    if (argc > 1) {
        if (!GetFullPathNameW(argv[1], N, rom, NULL)) return finish(1);
    } else {
        OPENFILENAMEW ofn = { sizeof ofn };
        ofn.lpstrFilter = L"GBA ROM (*.gba)\0*.gba\0All files\0*.*\0";
        ofn.lpstrFile = rom;
        ofn.nMaxFile = N;
        ofn.lpstrTitle = L"Select your Kirby & The Amazing Mirror (USA) ROM";
        ofn.Flags = OFN_FILEMUSTEXIST | OFN_NOCHANGEDIR;
        if (!GetOpenFileNameW(&ofn)) { puts("No ROM selected."); return finish(1); }
    }

    GetSystemDirectoryW(sys, MAX_PATH);
    GetWindowsDirectoryW(win, MAX_PATH);
    /* Work in a folder next to this program, not on the Windows drive. */
    {
        DWORD len = GetModuleFileNameW(NULL, kb, MAX_PATH);
        wchar_t *slash = wcsrchr(kb, L'\\');
        if (len == 0 || len >= MAX_PATH - 1 || !slash) {
            puts("Cannot determine the folder this program is in.");
            return finish(1);
        }
        wcscpy(slash, L"\\KatamBuild");
    }
    makedir(kb);
    if (!exists(kb)) {
        wprintf(L"Cannot create %ls\nMove this program to a folder you can write to, such as Desktop.\n", kb);
        return finish(1);
    }
    /* The old GBA build scripts cannot handle spaces, so use the 8.3 short
     * form of the path when the folder has any. */
    if (wcschr(kb, L' ')) {
        static wchar_t shortkb[MAX_PATH];
        DWORD n = GetShortPathNameW(kb, shortkb, MAX_PATH);
        if (n == 0 || n >= MAX_PATH || wcschr(shortkb, L' ')) {
            puts("The folder this program is in has spaces in its path and Windows has\n"
                 "no short name for it. Move this program to a folder without spaces\n"
                 "(for example D:\\Kirby) and run again.");
            return finish(1);
        }
        wcscpy(kb, shortkb);
    }
    _snwprintf(path, N - 1, L"%ls\\dl", kb);
    makedir(path);
    if (!exists(path)) { wprintf(L"Cannot create %ls\n", kb); return finish(1); }

    _snwprintf(path, N - 1, L"%ls\\rom.gba", kb);
    if (!CopyFileW(rom, path, FALSE)) { puts("Cannot copy the ROM."); return finish(1); }

    /* A compiler folder that is missing its tools (an antivirus removed
     * files, or an earlier unpack was cut short) is unpacked again. */
    _snwprintf(path, N - 1, L"%ls\\devkit\\w64devkit\\bin\\make.exe", kb);
    if (!exists(path)) {
        _snwprintf(path, N - 1, L"%ls\\devkit\\.ok", kb);
        DeleteFileW(path);
    }
    _snwprintf(path, N - 1, L"%ls\\devkit\\.ok", kb);
    if (!exists(path)) {
        _snwprintf(zip, N - 1, L"%ls\\dl\\devkit.zip", kb);
        if (!sha256_matches(zip, DEVKIT_SHA)) {
            puts("Downloading compiler (w64devkit)...");
            _snwprintf(cmd, 2 * N - 1, L"\"%ls\\curl.exe\" -fL --retry 3 -o \"%ls\" " DEVKIT_URL, sys, zip);
            if (run(cmd) != 0 || !sha256_matches(zip, DEVKIT_SHA)) {
                puts("Download failed. Check your internet connection and run again.");
                return finish(1);
            }
        }
        puts("Unpacking compiler...");
        _snwprintf(path, N - 1, L"%ls\\devkit", kb);
        makedir(path);
        _snwprintf(cmd, 2 * N - 1, L"\"%ls\\tar.exe\" -xf \"%ls\" -C \"%ls\"", sys, zip, path);
        if (run(cmd) != 0) { puts("Unpacking failed. Windows 10 (1803) or newer is needed."); return finish(1); }
        _snwprintf(path, N - 1, L"%ls\\devkit\\w64devkit\\bin\\make.exe", kb);
        if (!exists(path)) {
            puts("The compiler was unpacked but make.exe is missing. An antivirus");
            wprintf(L"program probably removed it. Add the folder %ls to the\n", kb);
            puts("antivirus exclusions (or pause it), delete that folder, and run again.");
            return finish(1);
        }
        _snwprintf(path, N - 1, L"%ls\\devkit\\.ok", kb);
        f = CreateFileW(path, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, 0, NULL);
        if (f != INVALID_HANDLE_VALUE) CloseHandle(f);
    }

    _snwprintf(path, N - 1, L"%ls\\build.sh", kb);
    f = CreateFileW(path, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, 0, NULL);
    if (f == INVALID_HANDLE_VALUE || !WriteFile(f, SCRIPT, sizeof SCRIPT, &written, NULL)) {
        puts("Cannot write the build script.");
        return finish(1);
    }
    CloseHandle(f);

    /* A clean environment, so other installed tools cannot interfere. */
    wcscpy(kbf, kb);
    for (i = 0; kbf[i]; i++) if (kbf[i] == L'\\') kbf[i] = L'/';
    for (i = 0; i < sizeof unset / sizeof *unset; i++) SetEnvironmentVariableW(unset[i], NULL);
    _snwprintf(env, N - 1, L"%ls\\devkit\\w64devkit\\bin;%ls;%ls", kb, sys, win);
    SetEnvironmentVariableW(L"PATH", env);
    SetEnvironmentVariableW(L"KB", kbf);
    _snwprintf(env, N - 1, L"%ls\\curl.exe", sys);
    SetEnvironmentVariableW(L"KATAM_CURL", env);

    puts("Building. The first run can take a long time. Keep this window open.");
    _snwprintf(sh, N - 1, L"%ls\\devkit\\w64devkit\\bin\\sh.exe", kb);
    _snwprintf(cmd, 2 * N - 1, L"\"%ls\" %ls/build.sh %ls/rom.gba %ls/KirbyPC", sh, kbf, kbf, kbf);
    DWORD code = run(cmd);
    _snwprintf(path, N - 1, L"%ls\\rom.gba", kb);
    DeleteFileW(path);
    if (code != 0) {
        puts("\nBuild FAILED. Copy the text above and send it for help.");
        return finish(1);
    }
    /* Install the game next to this program. */
    {
        static wchar_t built[N], dest[N];
        wchar_t *slash;
        DWORD len = GetModuleFileNameW(NULL, dest, N);

        _snwprintf(built, N - 1, L"%ls\\KirbyPC", kb);
        slash = wcsrchr(dest, L'\\');
        if (len == 0 || len >= N - 16 || !slash) {
            puts("\nBuilt, but the program folder could not be determined.");
            wcscpy(path, built);
        } else {
            wcscpy(slash, L"\\KirbyPC");
            if (lstrcmpiW(dest, built) == 0 || copytree(built, dest)) {
                wcscpy(path, dest);
            } else {
                puts("\nCould not copy the game next to this program. Close the game if it is\n"
                     "running, or move this program to a folder such as Desktop, and run again.");
                wcscpy(path, built);
            }
        }
    }
    puts("\nSuccess. The folder with your game is opening now. Run katam.exe there.");
    ShellExecuteW(NULL, L"open", path, NULL, NULL, SW_SHOWNORMAL);
    return finish(0);
}
