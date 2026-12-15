# Usage: python3 tests/run_tests.py  (after: nasm -f bin -I $SDK/tools/ensemble12/
#        -I app/ -o tests/g.bin tests/wrap.nasm, see build.sh test)
# Runs Sandfall in an 8086 emulator (Unicorn) with stand-ins for the GeoWorks
# kernel (tests/emu.py, from GeoMaler):
#  - first drawing (memory, true colour detection, layout) at two window sizes,
#  - picking and dragging a piece with the mouse, dropping it, the sand rule
#    (nothing floats, the number of grains is kept),
#  - the clearing rule against a Python flood fill (8 neighbours, wall to wall),
#  - keyboard play until the game is over, then a new game,
#  - pictures of the board as PNG in tests/out/.
import os, random, sys
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from emu import Geos, DG, OBJ
GW, GH, BS, RL = 60, 80, 6, 20
O_SHOWN, O_OVL = GW * GH, 4 * GW * GH
OUT = os.path.join(HERE, 'out'); os.makedirs(OUT, exist_ok=True)
FILES = os.path.join(OUT, 'files'); os.makedirs(FILES, exist_ok=True)
for f in os.listdir(FILES): os.remove(os.path.join(FILES, f))


class Sand(Geos):
    def __init__(self, *a, **k):
        super().__init__(FILES, *a, **k)
        self.frames = 0; self.snap = None
        self.setv(0xAE, 1)                      # V_WIN
        self.draw_text = True
    def hook(self, mu, o):
        if o == 184:
            self.frames += 1
            if self.snap and self.frames in self.snap:
                self.canvas.save(os.path.join(OUT, self.snap[self.frames]))
        return super().hook(mu, o)
    def cb(self, name, i=0): return self.rd(0x1000, self.sym[name] + i, 1)[0]
    def cw(self, name, i=0): return self.w(0x1000, self.sym[name] + 2 * i)
    def setcb(self, name, v): self.wr(0x1000, self.sym[name], [v])
    def setcw(self, name, v): self.setw(0x1000, self.sym[name], v)
    def grid(self):
        return list(self.rd(self.cw('gseg'), 0, GW * GH))
    def setgrid(self, g): self.wr(self.cw('gseg'), 0, bytes(g))
    def draw(self): self.call('vis_draw', far=True, bp=0x77)
    def score(self): return self.cw('score') | self.cw('score', 1) << 16
    def slot_xy(self, i):
        s = self.cw('ssz'); return self.cw('px') + s // 2, self.cw('sy0') + i * (s + 6) + s // 2
    def board_x(self, col): return self.cw('bx0') + col * self.cw('g') + self.cw('g') // 2


def settled(g):
    """no grain could move by the sand rule"""
    for y in range(GH - 1):
        for x in range(GW):
            if g[y * GW + x]:
                b = (y + 1) * GW + x
                if not g[b]: return False
                if x > 0 and not g[b - 1]: return False
                if x < GW - 1 and not g[b + 1]: return False
    return True


def clears(g):
    """cells of one-colour patches (8 neighbours) from the left to the right wall"""
    seen, out = set(), set()
    for y in range(GH):
        i = y * GW
        c = g[i] & 7
        if not c or i in seen: continue
        comp, st, right = [], [i], False
        seen.add(i)
        while st:
            p = st.pop(); comp.append(p); py, px = divmod(p, GW)
            right |= px == GW - 1
            for dy in (-1, 0, 1):
                for dx in (-1, 0, 1):
                    nx, ny = px + dx, py + dy
                    if (dx or dy) and 0 <= nx < GW and 0 <= ny < GH:
                        n = ny * GW + nx
                        if n not in seen and g[n] & 7 == c:
                            seen.add(n); st.append(n)
        if right: out |= set(comp)
    return out


ok = 0
def check(cond, msg):
    global ok
    assert cond, msg
    ok += 1

# ---- 1. first drawing, true colour, layout fills the window ----
for vw, vh, tc in ((640, 470, True), (1600, 980, True), (640, 470, False)):
    G = Sand(vw, vh, tc_ini=tc)
    G.draw()
    check(G.cb('inited') == 1 and G.cw('gseg') >= 0x5000, 'Speicher')
    check(G.cb('tc') == (1 if tc else 0), 'Echtfarben-Erkennung')
    g, bw, bh = G.cw('g'), G.cw('boardw'), G.cw('boardh')
    check(G.cw('px') + 200 <= vw and G.cw('by0') + bh <= vh, 'Platz %dx%d' % (vw, vh))
    print('Fenster %dx%d: Korn %d px, Feld %dx%d, Ablage %d px' % (vw, vh, g, bw, bh, G.cw('ssz')))
    G.canvas.save(os.path.join(OUT, 'start_%dx%d%s.png' % (vw, vh, '' if tc else '_16')))

# ---- 2. mouse: pick slot 1, drag over the board, release ----
G = Sand(900, 700)
G.draw()
x, y = G.slot_xy(1)
G.call('vis_start_select', far=True, cx=x, dx=y)
check(G.cb('sel') == 1 and G.cb('dragging') == 1 and G.grab, 'Form 2 gewählt, Maus gegriffen')
G.call('vis_ptr', far=True, cx=G.board_x(40), dx=G.cw('by0') + 30, bp=0x8104)
ov = G.rd(G.cw('gseg'), O_OVL, RL * GW)
cols = sorted({i % GW for i, v in enumerate(ov) if v})
check(cols and abs((cols[0] + cols[-1]) / 2 - 40) <= 3, 'Form folgt der Maus %s' % cols[:3])
G.canvas.save(os.path.join(OUT, 'ziehen.png'))
before = sum(1 for v in ov if v)
G.snap = {6: 'fallen.png'}
G.call('vis_end_select', far=True, cx=G.board_x(40), dx=G.cw('by0') + 30)
gr = G.grid()
check(not G.grab and G.cb('tused', 1) == 1, 'Form verbraucht, Maus frei')
check(sum(1 for v in gr if v) == before, 'Körner erhalten')
check(settled(gr) and all(v == 0 for v in gr[:RL * GW]), 'Sand liegt ruhig unten')
check(G.cb('sel') in (0, 2), 'nächste Form gewählt')
G.canvas.save(os.path.join(OUT, 'gefallen.png'))

# ---- 3. clearing rule against Python ----
rng = random.Random(5)
for trial in range(12):
    G2 = Sand(640, 470)
    G2.draw()
    g = [0] * (GW * GH)
    # random settled hills of 3 colours in bands, sometimes one band whole
    h = [rng.randint(15, 40) for _ in range(GW)]
    for x in range(GW):
        for y in range(GH - h[x], GH):
            band = (GH - y) // rng.choice((5, 6, 7, 8))
            g[y * GW + x] = 1 + (band + (x // 13 if trial % 2 else 0)) % 3 | (8 if rng.random() < .15 else 0)
    if trial % 3 == 0:
        for x in range(GW): g[(GH - 3) * GW + x] = 2
    G2.setgrid(g)
    G2.call('find_clears')
    got = G2.grid()
    want = clears(g)
    mine = {i for i, v in enumerate(got) if v & 0x20}
    check(mine == want, 'Abräumen wie Referenz (Versuch %d: %d / %d)' % (trial, len(mine), len(want)))
    check(all(v & 0x40 == 0 for v in got), 'Markierungen gelöscht')
    check(G2.reg(__import__('unicorn').x86_const.UC_X86_REG_AX) == len(want), 'Anzahl')

# a whole band: drop clears it, sand above falls, points
G3 = Sand(640, 470); G3.draw()
g = [0] * (GW * GH)
for x in range(GW):
    for y in range(GH - 6, GH): g[y * GW + x] = 3
    for y in range(GH - 12, GH - 6): g[y * GW + x] = 1 if x < 30 else 2
G3.setgrid(g)
G3.setcb('sel', 0); G3.wr(0x1000, G3.sym['tcolor'], [4])
G3.setcb('over', 0)
G3.snap = {1: 'vorher.png'}
s0 = G3.score()
G3.call('drop')
check(G3.score() > s0 + 360, 'Punkte für das Abräumen %d' % (G3.score() - s0))
gg = G3.grid()
check(not any(v & 7 == 3 for v in gg), 'blaue Schicht weg')
check(settled(gg), 'danach ruhig')
G3.canvas.save(os.path.join(OUT, 'abgeraeumt.png'))

# ---- 4. keyboard play until the game is over ----
G4 = Sand(1024, 768)
G4.draw()
rng = random.Random(9)
drops = 0
shots = {3: 'spiel_03.png', 12: 'spiel_12.png', 25: 'spiel_25.png'}
while G4.cb('over') == 0 and drops < 400:
    for _ in range(rng.randint(0, 8)):
        G4.call('vis_kbd_char', far=True, cx=0xff92 if rng.random() < .5 else 0xff93, dx=0)
    if rng.random() < .3:
        G4.call('vis_kbd_char', far=True, cx=0xff90, dx=0)
    n = sum(1 for v in G4.grid() if v)
    G4.call('vis_kbd_char', far=True, cx=ord(' '), dx=0)
    drops += 1
    gr = G4.grid()
    check(settled(gr), 'ruhig nach Zug %d' % drops)
    check(not clears(gr), 'nichts mehr abzuräumen nach Zug %d' % drops)
    if drops in shots: G4.canvas.save(os.path.join(OUT, shots[drops]))
check(G4.cb('over') == 1, 'Spielende erreicht')
print('Spiel vorbei nach %d Formen, %d Punkte, Stufe %d' % (drops, G4.score(), G4.cw('stufe')))
G4.canvas.save(os.path.join(OUT, 'vorbei.png'))
check(os.path.exists(os.path.join(FILES, 'STATE_SANDFALL.SCO')), 'Rekord gespeichert')
rec = open(os.path.join(FILES, 'STATE_SANDFALL.SCO'), 'rb').read()
check(rec[:2] == b'SF' and int.from_bytes(rec[2:6], 'little') == G4.score(), 'Rekorddatei %r' % rec)
G4.call('vis_kbd_char', far=True, cx=ord(' '), dx=0)
check(G4.cb('over') == 0 and G4.score() == 0 and not any(G4.grid()), 'neues Spiel')
check(G4.cw('best') | G4.cw('best', 1) << 16 == int.from_bytes(rec[2:6], 'little'), 'Rekord bleibt')
# record is read back at the next start
G5 = Sand(640, 470); G5.draw()
check(G5.cw('best') | G5.cw('best', 1) << 16 == int.from_bytes(rec[2:6], 'little'), 'Rekord geladen')
print('OK: %d Prüfungen' % ok)
