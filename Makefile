# Cross-compile from Linux/macOS with MinGW-w64:  make CC=x86_64-w64-mingw32-gcc
CC ?= gcc
all: KatamBuilderNative.exe
build/script.h: src/build.sh tools/gen_script.py
	python3 tools/gen_script.py
KatamBuilderNative.exe: src/launcher.c build/script.h
	$(CC) -O2 -s -municode -Ibuild src/launcher.c -o $@ -lcomdlg32 -lshell32 -ladvapi32
clean:
	rm -rf build KatamBuilderNative.exe
