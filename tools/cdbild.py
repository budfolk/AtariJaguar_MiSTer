# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Budfolk
"""Convert a CD image (.cdi with 2352 bytes per sector) for the AtariJaguar core.   python cdbild.py GAME.cdi [GAME.ajc]

Layout of the .ajc file, most significant byte first:
      0  "AJCD", then version 1
    512  table of contents, 256 longs: 128 slots for each session (0, 1). Slot 0 {first, last track, number of entries, 0}, 1 {0, end min, s, frame},
         from 2 on {id, min, s, frame}: tracks, then $B0, 100, 101, 102 in the order in which the drive reports them
   4096  sectors from 00:02:00 on, 2352 bytes each without gaps, in the order in which Butch delivers the longs
The .cdi layout was worked out from the author's own files: each track lists lengths, session, start sector and sector size behind the file name."""
import re, struct, sys
SEK, KOPF = 2352, 4096


def spuren(f):
    """[(Sitzung, Vorspann, Startsektor mit Vorspann (0 = 00:02:00), Sektoren mit Vorspann, Ort in der Datei)]"""
    f.seek(0, 2); n = f.tell(); f.seek(n - 8); v, o = struct.unpack("<II", f.read(8)); an = n - o if v & 0xF >= 5 else o
    if not 0 < an < n or n - an > 1 << 20: sys.exit("unknown .cdi format")
    f.seek(an); d = f.read(n - an); r = []; ort = 0
    for m in re.finditer(rb"\x00\x00\x01\x00\x00\x00\xff\xff\xff\xff", d):          # so beginnt jede Spur; dahinter 4 Byte, Namenslaenge, Name
        q = m.end() + 5 + d[m.end() + 4]
        for p in range(q + 16, min(q + 44, len(d) - 60)):                   # zwei Laengen, die zur Gesamtlaenge passen
            if d[p:p + 2] != b"\x02\x00": continue
            vor, lang = struct.unpack_from("<II", d, p + 2); sitz, _, lba, ges = struct.unpack_from("<IIII", d, p + 24); art, = struct.unpack_from("<I", d, p + 56)
            if ges and vor + lang == ges and sitz < 99: break
        else: continue
        if art != 2: sys.exit(f"track {len(r) + 1}: sector size type {art}, only 2352 bytes is supported")
        r.append((sitz, vor, lba - 150, ges, ort)); ort += ges * SEK        # das Feld zaehlt ab 00:00:00
    if not r or ort != an: sys.exit(f"tracks add up to {ort} bytes, the file has {an}")
    return r


def msf(lba): lba += 150; return bytes((lba // 4500, lba // 75 % 60, lba % 75))


def verzeichnis(sitz):
    """sitz: je Sitzung (erster Titel, [Startsektoren], Endsektor)"""
    t = bytearray(1024)
    for s, (e, st, ende) in enumerate(sitz):
        l = e + len(st) - 1; x = [bytes((e + i,)) + msf(a) for i, a in enumerate(st)]
        x += [b"\xB0" + msf(ende + 11250), bytes((100, e, 0, 0)), bytes((101, l, 0, 0)), bytes((102,)) + msf(ende)]
        x = [bytes((e, l, len(x), 0)), b"\0" + msf(ende)] + x
        if len(x) > 128: sys.exit("too many tracks")
        t[s * 512:s * 512 + 4 * len(x)] = b"".join(x)
    return bytes(t)


def kopf(sitz): return (b"AJCD" + struct.pack(">I", 1)).ljust(512, b"\0") + verzeichnis(sitz).ljust(KOPF - 512, b"\0")


def tausch(b): a = bytearray(b); a[0::2], a[1::2] = b[1::2], b[0::2]; return bytes(a)


def main():
    if len(sys.argv) < 2: sys.exit(__doc__.splitlines()[0])
    q = sys.argv[1]; z = sys.argv[2] if len(sys.argv) > 2 else q.rsplit(".", 1)[0] + ".ajc"
    with open(q, "rb") as f:
        sp = spuren(f); ns = max(s[0] for s in sp) + 1
        if ns > 2: sys.exit("more than two sessions")
        sitz = []; nr = 1
        for s in range(ns):
            x = [t for t in sp if t[0] == s]; sitz.append((nr, [t[2] + t[1] for t in x], x[-1][2] + x[-1][3])); nr += len(x)
        # Lage der Langworte: Kennung ATRI der Bootspur suchen
        ver = 2                                                         # so liegen alle untersuchten Abbilder, auch ohne Kennung
        for t in sp:
            f.seek(t[4] + t[1] * SEK); k = tausch(f.read(SEK * 4)).find(b"ATRIATRI")
            if k >= 0: ver = k % 4; break
        if ver & 1: sys.exit("odd byte alignment")
        with open(z, "wb") as g:
            g.write(kopf(sitz))
            for _, vor, a, ges, ort in sp:
                weg = max(0, -a)                                        # was vor 00:02:00 liegt, ist nicht lesbar
                g.seek(KOPF + (a + weg) * SEK); f.seek(ort + weg * SEK + ver); n = (ges - weg) * SEK
                while n:
                    b = f.read(min(n, 1 << 22)); g.write(tausch(b)); n -= len(b)
                    if not b: break
    for s, (e, st, ende) in enumerate(sitz): print(f"Session {s + 1}:", ", ".join(f"track {e + i} {'%02d:%02d:%02d' % tuple(msf(a))}" for i, a in enumerate(st)), "end %02d:%02d:%02d" % tuple(msf(ende)))
    print(f"offset {ver} bytes, written: {z}")


if __name__ == "__main__": main()
