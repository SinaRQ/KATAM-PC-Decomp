#!/usr/bin/env python3
"""Embeds src/build.sh into a C header (build/script.h) so launcher.c can write it out at run time."""
import os, sys

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
data = open(os.path.join(root, 'src', 'build.sh'), 'rb').read().replace(b'\r\n', b'\n')
out = os.path.join(root, 'build')
os.makedirs(out, exist_ok=True)
with open(os.path.join(out, 'script.h'), 'w') as f:
    f.write('static const unsigned char SCRIPT[] = {' + ','.join(map(str, data)) + '};\n')
print('wrote', os.path.join(out, 'script.h'), len(data), 'bytes')
