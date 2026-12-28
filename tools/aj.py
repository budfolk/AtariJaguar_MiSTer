# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Budfolk
"""Talk to the AtariJaguar core on the MiSTer over ssh: memory, text output, load figures, joypad. Nothing is stored on the MiSTer.
Needs ssh access with the key ~/.ssh/mister_ed25519.

  MISTER=root@ADDRESS python aj.py COMMAND [COMMAND ...]      each command in quotes, one line of JSON per answer
  MISTER=root@ADDRESS python aj.py                            commands from standard input

  state                 field counter, state of the memory mirror
  run [N]               wait N fields (real time)
  mem ADR [LEN]         LEN bytes (decimal, default 64) from ADR (hex): DRAM 0 to 1FFFFF, last values written to registers F00000 to F1FFFF
  write ADR HEX         write bytes (even address, whole words) over the bus: DRAM, registers, RAM of Tom and Jerry
  peek ADR [LEN]        like mem, but read over the bus: also cartridge and RAM of Tom and Jerry. Costs the Jaguar some time
  dump FILE             whole DRAM into a file on the PC
  stats [N]             load over N fields (default 120): new pictures per second, shares in percent
  console [N]           text the program writes to $F1FFF0, for N fields (default 60)
  pad KEYS              e.g. a+up, none
  reset                 restart the game (after that the DRAM mirror is complete)
"""
import json, os, subprocess, sys
FERN = r'''
import mmap, os, sys, time, json, struct, base64
f = os.open('/dev/mem', os.O_RDWR | os.O_SYNC); m = mmap.mmap(f, 1 << 22, offset=0x30000000)
S = 0x220000; HZ = 26590906.0
N = ['gpu', 'gpu_wait_bus', 'blitter', 'object_processor', '68k_wait_bus', 'dsp_wait_bus', 'blitter_wait_bus', 'dsp']
folge = struct.unpack('>H', m[0x240002:0x240004])[0]; pad = 0; letzt = 0
def rd(a, n):
    b = a & ~7; e = (a + n + 7) & ~7; return m[b:e][a - b:a - b + n]
def ruf(bit=0):
    global folge, letzt
    folge = folge % 65535 + 1; m[0x240000:0x240008] = struct.pack('>2sHI', b'JC', folge, pad | bit); letzt = time.time()
def zugriffe(l):                                  # [(schreiben, Bytes, Adresse, 8 Byte)] -> gelesene Phrasen
    o = []
    for k in range(0, len(l), 120):
        t = l[k:k + 120]; m[0x240010:0x240010 + 16 * len(t)] = b''.join(struct.pack('>BBHI', w, be, 0, a) + d8 for w, be, a, d8 in t)
        ruf(len(t) << 24); e = time.time() + 1
        while struct.unpack('>H', rd(S + 0x3E, 2))[0] != folge:
            if time.time() > e: raise OSError('core does not answer')
            time.sleep(0.002)
        o += [m[0x250000 + 8 * i:0x250008 + 8 * i] for i in range(len(t))]
    return o
def worte(a, b):                                  # Schreiben zerlegen: DRAM in Phrasen, sonst wortweise wie der 68000
    l = []; i = 0
    while i < len(b):
        n = min(8 - (a + i & 7), len(b) - i) if a + i < 0x200000 else 2
        o = a + i & 7; l.append((1, (0xFF00 >> n & 0xFF) >> o, a + i & ~7, bytes(o) + b[i:i + n] + bytes(8 - o - n))); i += n
    return l
def warte(s):
    e = time.time() + s
    while True:
        ruf(); r = e - time.time()
        if r <= 0: return
        time.sleep(min(r, 0.25))
def stand():
    for i in range(50):
        a = rd(S, 64); time.sleep(0.0005); b = rd(S, 64)
        if a[:8] == b[:8]: break
    w = struct.unpack('>16I', b); return dict(magic=w[0], field=w[1], pics=w[2], ticks=w[3], lost=w[4], full=w[5] >> 18 & 1, halt=w[5] >> 16 & 1, chars=w[5] & 65535, z=w[6:14])
def d(a, b): return (b - a) & 0xFFFFFFFF
def aus(**k): print(json.dumps(k), flush=True)
def tun(z):
    global pad
    t = z.split(); c = t[0]; n = int(t[1]) if len(t) > 1 and t[1].isdigit() else None
    if c == 'state':
        a = stand(); warte(0.1); b = stand()
        aus(ok=a['magic'] == 0x414A4531 and b['field'] != a['field'], field=b['field'], mirror_complete=bool(b['full']), stopped=bool(b['halt']), lost=b['lost'], chars=b['chars'])
    elif c == 'run': warte((n or 1) / 60.0); aus(ok=True, field=stand()['field'])
    elif c == 'mem':
        a = int(t[1].strip('$'), 16); l = int(t[2]) if len(t) > 2 else 64; ruf()
        if a + l <= 0x200000: o = a
        elif 0xF00000 <= a and a + l <= 0xF20000: o = a - 0xF00000 + 0x200000
        else: return aus(ok=False, error='only DRAM and $F00000 to $F1FFFF')
        aus(ok=True, addr='%06X' % a, len=l, complete=bool(stand()['full']), hex=rd(o, l).hex().upper())
    elif c == 'write':
        a = int(t[1].strip('$'), 16); b = bytes.fromhex(''.join(t[2:]))
        if a & 1 or len(b) & 1: return aus(ok=False, error='whole words only')
        zugriffe(worte(a, b)); aus(ok=True, addr='%06X' % a, len=len(b))
    elif c == 'peek':
        a = int(t[1].strip('$'), 16) & ~1; l = int(t[2]) if len(t) > 2 else 64; l += l & 1; reg = a >= 0xF00000
        if reg: p = zugriffe([(0, 0xC0 >> (x & 6), x & ~7, bytes(8)) for x in range(a, a + l, 2)]); b = b''.join(q[(a + 2 * i) & 6:][:2] for i, q in enumerate(p))
        else: b = b''.join(zugriffe([(0, 255, x, bytes(8)) for x in range(a & ~7, a + l, 8)]))[a & 7:][:l]
        aus(ok=True, addr='%06X' % a, len=l, hex=b.hex().upper())
    elif c == 'dump': ruf(); aus(ok=True, datei=z.split(None, 1)[1], roh=base64.b64encode(m[0:0x200000]).decode())
    elif c == 'stats':
        a = stand(); warte((n or 120) / 60.0); b = stand(); k = d(a['ticks'], b['ticks']) or 1
        aus(ok=k > 1, fields=d(a['field'], b['field']), fps=round(d(a['pics'], b['pics']) * HZ / k, 2), busy={x: round(100.0 * d(p, q) / k, 1) for x, p, q in zip(N, a['z'], b['z'])})
    elif c == 'console':
        e = time.time() + (n or 60) / 60.0; p = tun.p if tun.p is not None else 0; o = b''
        while True:
            ruf(); q = stand()['chars']
            if q < p and p - q < 60000 and tun.neu: p = 0
            l = d(p, q) & 65535; o += b''.join(m[0x230000 + (p + i & 65535):0x230000 + (p + i & 65535) + 1] for i in range(l)); p = q
            if time.time() > e: break
            time.sleep(0.1)
        tun.p = p; aus(ok=True, text=o.decode('latin1'))
    elif c == 'pad':
        T = dict(right=0, left=1, down=2, up=3, a=4, b=5, c=6, option=7, pause=8, star=19, hash=20); T.update({'0': 18}); T.update({str(i): 8 + i for i in range(1, 10)})
        try: pad = sum(1 << T[x] for x in set(t[1].lower().split('+')) - {'none'})
        except KeyError as x: return aus(ok=False, error='unknown key %s' % x)
        ruf(); aus(ok=True, pad=t[1])
    elif c == 'reset': warte(0.1); ruf(0x80000000); time.sleep(0.05); warte(0.1); aus(ok=True)
    else: aus(ok=False, error='unknown: ' + c)
tun.p = None; tun.neu = False
warte(0.4); aus(ok=stand()['magic'] == 0x414A4531, ready=True)
for z in sys.stdin:
    z = z.strip()
    if z == 'quit': break
    if z and z[0] != '#':
        try: tun(z)
        except (ValueError, IndexError, OSError) as x: aus(ok=False, error=str(x))
pad = 0; ruf()
'''


def main():
    ziel = os.environ.get("MISTER") or sys.exit("MISTER=root@ADDRESS is not set")
    p = subprocess.Popen(["ssh", "-q", "-i", os.path.expanduser("~/.ssh/mister_ed25519"), "-o", "BatchMode=yes", ziel, "python3 -u -c \"$(printf %s '" +
                          __import__("base64").b64encode(FERN.encode()).decode() + "' | base64 -d)\""], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, encoding="utf-8")
    def antwort():
        r = json.loads(p.stdout.readline() or '{"ok":false,"error":"connection closed"}')
        if "roh" in r: open(r["datei"], "wb").write(__import__("base64").b64decode(r.pop("roh")))
        print(json.dumps(r, ensure_ascii=False), flush=True); return r["ok"]
    gut = antwort()
    for z in (sys.argv[1:] or sys.stdin):
        if not z.strip() or z[0] == "#": continue
        if z.strip() == "quit": break
        p.stdin.write(z.strip() + "\n"); p.stdin.flush(); gut &= antwort()
    p.stdin.close(); p.wait(); return not gut


if __name__ == "__main__": sys.exit(main())
