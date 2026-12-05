@echo off
rem Builds KatamBuilderNative.exe with MinGW-w64 (gcc must be on PATH) and Python 3.
python tools\gen_script.py || exit /b 1
gcc -O2 -s -municode -Ibuild src\launcher.c -o KatamBuilderNative.exe -lcomdlg32 -lshell32 -ladvapi32 || exit /b 1
echo Built KatamBuilderNative.exe
