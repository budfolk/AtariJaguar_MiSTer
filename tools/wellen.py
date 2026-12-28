# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Budfolk
"""build/wave.hex und wave.mif: Jerrys Wellentabellen ($F1D000, 1024 Werte). Der echte Inhalt gehoert Atari und liegt nicht im Projekt:
wellen.py datei      Auszug des eigenen Jaguars (4096 Byte)
wellen.py            Ersatz aus Formeln nach den Namen im TRM S. 98; NTRI und NOISE sind eigenes Rauschen, Hoehen und Phasen ANNAHME"""
import math, random, struct, sys
from pathlib import Path
BUILD = Path(__file__).resolve().parents[1]
if len(sys.argv) > 1: w = [struct.unpack(">I", open(sys.argv[1], "rb").read()[4 * i:4 * i + 4])[0] & 0xFFFF for i in range(1024)]
else:
    z = random.Random(1); s = lambda x: math.sin(2 * math.pi * x); tri = lambda i: 4 * abs((i / 128 + 0.75) % 1 - 0.5) - 1
    f = [tri, lambda i: s(i / 128), lambda i: s(i / 128) * s(i / 32), lambda i: (s(i / 128) + s(i / 64)) / 1.76, lambda i: s(8 * (i / 128) ** 2),
         lambda i: 0.8 * tri(i) + 0.2 * z.uniform(-1, 1), lambda i: 1.0 if i == 0 else 0.0, lambda i: z.uniform(-1, 1)]
    w = [round(32767 * max(-1, min(1, g(i)))) & 0xFFFF for g in f for i in range(128)]
(BUILD / "wave.hex").write_text("\n".join(f"{x:04X}" for x in w) + "\n")
(BUILD / "wave.mif").write_text("WIDTH=16;\nDEPTH=1024;\nADDRESS_RADIX=HEX;\nDATA_RADIX=HEX;\nCONTENT BEGIN\n" + "".join(f"{i:X}:{x:04X};\n" for i, x in enumerate(w)) + "END;\n")
