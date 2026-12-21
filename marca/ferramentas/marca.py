"""Geometria e cores da marca Clave. Tudo sai daqui: página, arquivos SVG e ícone."""
import math

COR = dict(
    noite="#141016", carvao="#1E1921", grafite="#2B2430", linha="#3D3443", cinza_lilas="#B3A9B8",
    marfim="#F3ECE0", ambar="#FFB02E", jacaranda="#7B2D3F", jacaranda_claro="#C4576B",
    nevoa="#F5F3F7", branco="#FFFFFF", linha_clara="#E2DCE6", cinza="#6B6170", tinta="#1B161D",
    ambar_escuro="#9A5B00", anil="#6EA8FF",
    voz="#FF8FB1", melodia="#B79CFF", baixo="#3DD6A3", bateria="#FF7A4D", erro="#FF5D5D",
)
FD = "'Outfit', 'Avenir Next', 'Helvetica Neue', sans-serif"
FT = "'Inter', -apple-system, 'Helvetica Neue', Arial, sans-serif"
FM = "'JetBrains Mono', ui-monospace, 'SF Mono', Menlo, monospace"
FONTES = ('<link href="https://fonts.googleapis.com/css2?family=Inter:wght@400;500;600&amp;'
          'family=JetBrains+Mono:wght@400;500;700&amp;family=Outfit:wght@300;400;500;600;700&amp;display=swap" rel="stylesheet">')

PASSOS = [0, 3, 6, 10, 12]      # clave de son 3-2 em 16 tempos
INICIO = 135.0                   # o "um" fica na ponta de baixo do C

def pt(cx, cy, r, graus):
    a = math.radians(graus)
    return (cx + r * math.sin(a), cy - r * math.cos(a))

def angulo(passo):
    return (INICIO + passo * 22.5) % 360

def simbolo(tinta, um, sw=14, rb=21, R=84, cx=128, cy=128, fantasmas=False, anima=False, arco=True, contas=True, pontos=False, so_um=True):
    """Miolo do símbolo num quadro de 256. fantasmas: os 3 tempos em silêncio na abertura."""
    o = []
    if pontos:
        for i in range(16):
            x, y = pt(cx, cy, R, angulo(i))
            o.append(f'<circle cx="{x:.2f}" cy="{y:.2f}" r="5" fill="{tinta}" opacity="0.3"></circle>')
    if fantasmas:
        for i in (13, 14, 15):
            x, y = pt(cx, cy, R, angulo(i))
            o.append(f'<circle cx="{x:.2f}" cy="{y:.2f}" r="3.2" fill="{tinta}" opacity="0.3"></circle>')
    if arco:
        a, b = pt(cx, cy, R, 45), pt(cx, cy, R, 135)
        o.append(f'<path d="M {a[0]:.2f} {a[1]:.2f} A {R} {R} 0 1 0 {b[0]:.2f} {b[1]:.2f}" fill="none" stroke="{tinta}" stroke-width="{sw}" stroke-linecap="round"></path>')
    if contas:
        for i, p in enumerate(PASSOS):
            x, y = pt(cx, cy, R, angulo(p))
            cor = um if (i == 0 and so_um) else tinta
            extra = f' class="conta" style="animation-delay: {p * 0.125:.3f}s"' if anima else ''
            o.append(f'<circle cx="{x:.2f}" cy="{y:.2f}" r="{rb}" fill="{cor}"{extra}></circle>')
    return "".join(o)

def simbolo_pequeno(tinta, um):
    return simbolo(tinta, um, sw=26, rb=23)

def palavra(sw=11, r=30, yb=100):
    """Caminho do nome 'clave' em traço único. Devolve (d, largura, altura_total)."""
    yc, yt = yb - r, yb - 2 * r
    k = r * math.sin(math.radians(45))
    cxc = r + sw / 2
    xl = cxc + k + sw / 2 + 10 + sw / 2
    cxa = xl + sw / 2 + 15 + sw / 2 + r
    xs = cxa + r
    xv = xs + sw / 2 + 11 + sw / 2
    vw = 27
    cxe = xv + 2 * vw + sw / 2 + 8 + sw / 2 + r
    d = [
        f'M {cxc + k:.2f} {yc - k:.2f} A {r} {r} 0 1 0 {cxc + k:.2f} {yc + k:.2f}',
        f'M {xl:.2f} {yt - 26:.2f} L {xl:.2f} {yb:.2f}',
        f'M {cxa + r:.2f} {yc:.2f} A {r} {r} 0 1 0 {cxa - r:.2f} {yc:.2f} A {r} {r} 0 1 0 {cxa + r:.2f} {yc:.2f} M {xs:.2f} {yt:.2f} L {xs:.2f} {yb:.2f}',
        f'M {xv:.2f} {yt:.2f} L {xv + vw:.2f} {yb:.2f} L {xv + 2 * vw:.2f} {yt:.2f}',
        f'M {cxe - r:.2f} {yc:.2f} L {cxe + r:.2f} {yc:.2f} A {r} {r} 0 1 0 {cxe + k:.2f} {yc + k:.2f}',
    ]
    return " ".join(d), cxe + r + sw / 2, yb + sw / 2

PD, PW, PH = palavra()
PTOP = 100 - 60 - 26 - 5.5       # topo do "l"

def palavra_svg(cor, sw=11):
    return f'<path d="{PD}" fill="none" stroke="{cor}" stroke-width="{sw}" stroke-linecap="round" stroke-linejoin="round"></path>'

def assinatura_h(tinta, um, fantasmas=False):
    """Símbolo + nome lado a lado. Devolve (miolo, largura, altura)."""
    e = 1.45
    sx = 0
    px = 210 + 54
    py = 105 - (70 * e)          # centro da altura-x no centro do símbolo
    corpo = (f'<g transform="translate({sx - 23},-23)">{simbolo(tinta, um, fantasmas=fantasmas)}</g>'
             f'<g transform="translate({px},{py:.2f}) scale({e})">{palavra_svg(tinta)}</g>')
    return corpo, px + PW * e, 210

def assinatura_v(tinta, um):
    e = 1.0
    w = max(210, PW * e)
    corpo = (f'<g transform="translate({(w - 210) / 2 - 23:.2f},-23)">{simbolo(tinta, um)}</g>'
             f'<g transform="translate({(w - PW * e) / 2:.2f},{210 + 26 - PTOP:.2f}) scale({e})">{palavra_svg(tinta)}</g>')
    return corpo, w, 210 + 26 + (PH - PTOP)

def lum(h):
    h = h.lstrip('#'); v = [int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)]
    v = [c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4 for c in v]
    return 0.2126 * v[0] + 0.7152 * v[1] + 0.0722 * v[2]

def contraste(a, b):
    la, lb = lum(a), lum(b)
    if la < lb: la, lb = lb, la
    return (la + 0.05) / (lb + 0.05)

if __name__ == "__main__":
    print("palavra", round(PW, 1), round(PH, 1), round(PTOP, 1))
    for a, b in [("marfim", "noite"), ("ambar", "noite"), ("cinza_lilas", "noite"), ("tinta", "nevoa"), ("ambar_escuro", "nevoa"), ("cinza", "nevoa"),
                 ("marfim", "jacaranda"), ("tinta", "ambar"), ("anil", "noite"), ("voz", "noite"), ("melodia", "noite"), ("baixo", "noite"), ("bateria", "noite"),
                 ("cinza_lilas", "carvao"), ("cinza_lilas", "grafite"), ("marfim", "grafite"), ("cinza", "branco"), ("jacaranda_claro", "noite"), ("tinta", "marfim")]:
        print(f"{a} sobre {b}: {contraste(COR[a], COR[b]):.1f}")

def oklch(L, C, h):
    a, b = C * math.cos(math.radians(h)), C * math.sin(math.radians(h))
    l = (L + 0.3963377774 * a + 0.2158037573 * b) ** 3
    m = (L - 0.1055613458 * a - 0.0638541728 * b) ** 3
    s = (L - 0.0894841775 * a - 1.2914855480 * b) ** 3
    rgb = [4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
           -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
           -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s]
    out = []
    for v in rgb:
        v = min(1.0, max(0.0, v))
        v = 12.92 * v if v <= 0.0031308 else 1.055 * v ** (1 / 2.4) - 0.055
        out.append(round(v * 255))
    return "#%02X%02X%02X" % tuple(out)

def cor_tom(casa, menor):
    """Roda de tons: 12 matizes com a mesma luz. casa 1..12; menor = letra A."""
    h = 25 + 30 * (casa - 1)
    return oklch(0.74, 0.135, h) if menor else oklch(0.87, 0.08, h)

def fatia(cx, cy, r0, r1, a0, a1):
    p = [pt(cx, cy, r1, a0), pt(cx, cy, r1, a1), pt(cx, cy, r0, a1), pt(cx, cy, r0, a0)]
    return (f'M {p[0][0]:.2f} {p[0][1]:.2f} A {r1} {r1} 0 0 1 {p[1][0]:.2f} {p[1][1]:.2f} '
            f'L {p[2][0]:.2f} {p[2][1]:.2f} A {r0} {r0} 0 0 0 {p[3][0]:.2f} {p[3][1]:.2f} Z')

def roda(tam=200, numeros=True, fundo="#1E1921", tinta="#1B161D"):
    c = tam / 2
    o = []
    for i in range(12):
        a0, a1 = i * 30 - 15, i * 30 + 15
        o.append(f'<path d="{fatia(c, c, c * 0.62, c * 0.98, a0, a1)}" fill="{cor_tom(i + 1, False)}" stroke="{fundo}" stroke-width="2"></path>')
        o.append(f'<path d="{fatia(c, c, c * 0.30, c * 0.62, a0, a1)}" fill="{cor_tom(i + 1, True)}" stroke="{fundo}" stroke-width="2"></path>')
        if numeros:
            x, y = pt(c, c, c * 0.80, i * 30)
            o.append(f'<text x="{x:.1f}" y="{y + 3.5:.1f}" text-anchor="middle" font-family="{FM}" font-size="{tam * 0.05:.1f}" font-weight="500" fill="{tinta}">{i + 1}</text>')
    return "".join(o)

import random

def onda(n, w, h, seed, cor_tocada, cor_resto, tocado=0.38, largura=3.0):
    """Barras de uma forma de onda inventada (intro, subida, drop, pausa, drop, saída)."""
    rnd = random.Random(seed)
    passo = w / n
    o = []
    for i in range(n):
        t = i / (n - 1)
        if t < 0.10: env = 0.28
        elif t < 0.22: env = 0.28 + (t - 0.10) / 0.12 * 0.45
        elif t < 0.45: env = 0.92
        elif t < 0.56: env = 0.34
        elif t < 0.84: env = 0.97
        else: env = 0.97 - (t - 0.84) / 0.16 * 0.62
        batida = 1.0 if i % 4 == 0 else 0.72
        a = max(3.0, h * env * batida * (0.72 + 0.28 * rnd.random()))
        cor = cor_tocada if t <= tocado else cor_resto
        o.append(f'<rect x="{i * passo:.2f}" y="{(h - a) / 2:.2f}" width="{largura}" height="{a:.2f}" rx="{largura / 2}" fill="{cor}"></rect>')
    return "".join(o)

def icone(pequeno=False, sufixo=""):
    """Ícone do app num quadro de 1024, na grade do macOS (quadrado arredondado de 824)."""
    marfim, ambar = COR["marfim"], COR["ambar"]
    s = simbolo_pequeno(marfim, ambar) if pequeno else simbolo(marfim, ambar, fantasmas=True)
    e = 2.75 if pequeno else 2.55
    return (f'<defs><linearGradient id="icf{sufixo}" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#35232F"></stop><stop offset="1" stop-color="#110D13"></stop></linearGradient>'
            f'<radialGradient id="icg{sufixo}" cx="0.28" cy="0.8" r="0.75"><stop offset="0" stop-color="#7B2D3F" stop-opacity="0.8"></stop><stop offset="1" stop-color="#7B2D3F" stop-opacity="0"></stop></radialGradient></defs>'
            f'<rect x="100" y="100" width="824" height="824" rx="186" fill="url(#icf{sufixo})"></rect>'
            f'<rect x="100" y="100" width="824" height="824" rx="186" fill="url(#icg{sufixo})"></rect>'
            f'<rect x="101.5" y="101.5" width="821" height="821" rx="184.5" fill="none" stroke="#FFFFFF" stroke-opacity="0.09" stroke-width="3"></rect>'
            f'<g transform="translate({512 + 4 * e:.1f},512) scale({e}) translate(-128,-128)">{s}</g>')
