"""Monta as pranchas da marca em root/project/."""
import json, os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from marca import *

RAIZ = os.path.join(os.path.dirname(os.path.abspath(__file__)), "root", "project")
os.makedirs(RAIZ, exist_ok=True)

def prancha(nome, titulo, w, h, corpo, estilo=""):
    html = f'''<!doctype html>
<html lang="pt-BR">
<head>
<meta charset="utf-8">
<title>{titulo}</title>
<script src="./support.js"></script>
</head>
<body>
<x-dc>
<helmet>
{FONTES}
<style>
body{{margin:0}}
{estilo}
</style>
</helmet>
{corpo}
</x-dc>
<script type="text/x-dc" data-dc-script data-props='{{"$preview":{{"width":{w},"height":{h}}}}}'>
class Component extends DCLogic {{
renderVals() {{
return {{}};
}}
}}
</script>
</body>
</html>
'''
    open(os.path.join(RAIZ, nome), "w").write(html)
    return len(html)

def rotulo(txt, cor):
    return f'<div style="font-family: {FM}; font-size: 13px; letter-spacing: 0.14em; text-transform: uppercase; color: {cor}">{txt}</div>'

# ---------------------------------------------------------------- capa
def capa():
    c = COR
    celulas = []
    for i in range(16):
        aceso = i in PASSOS
        cor = c["ambar"] if i == 0 else (c["marfim"] if aceso else c["grafite"])
        extra = f' class="conta" ' if aceso else ' '
        atraso = f'; animation-delay: {i * 0.125:.3f}s' if aceso else ''
        celulas.append(f'<div{extra}style="width: 26px; height: 26px; border-radius: 13px; background: {cor}{atraso}"></div>')
    corpo = f'''<div style="width: 1440px; height: 900px; box-sizing: border-box; position: relative; overflow: hidden; background: {c["noite"]}; color: {c["marfim"]}; font-family: {FT}; display: flex">
<div aria-hidden="true" style="position: absolute; left: -200px; top: 60px; width: 980px; height: 980px; border-radius: 50%; background: radial-gradient(closest-side, rgba(123,45,63,0.5), rgba(123,45,63,0))"></div>
<div style="position: relative; width: 680px; height: 780px; display: flex; align-items: center; justify-content: center">
<svg role="img" aria-label="Símbolo da Clave: um C formado por um anel com cinco contas" width="470" height="470" viewBox="0 0 256 256">{simbolo(c["marfim"], c["ambar"], fantasmas=True, anima=True)}</svg>
</div>
<div style="position: relative; width: 664px; height: 780px; display: flex; flex-direction: column; justify-content: center; gap: 30px">
{rotulo("Identidade da marca · versão 1", c["cinza_lilas"])}
<svg role="img" aria-label="clave" width="400" height="{400 * (PH - PTOP) / PW:.0f}" viewBox="0 {PTOP:.2f} {PW:.2f} {PH - PTOP:.2f}">{palavra_svg(c["marfim"])}</svg>
<h1 style="margin: 0; font-family: {FD}; font-weight: 500; font-size: 54px; line-height: 1.08; letter-spacing: -0.01em">O tom certo,<br>no tempo certo.</h1>
<p style="margin: 0; max-width: 560px; font-size: 18px; line-height: 1.55; color: #D5CCD8">Na música afro-cubana, a clave é o padrão de cinco batidas que mantém a banda inteira junta. O símbolo é esse padrão num anel de 16 tempos: cinco contas, a primeira em âmbar. O trecho em silêncio fica aberto e forma o C.</p>
<div style="display: flex; flex-direction: column; gap: 10px">
<div style="display: flex; gap: 6px">{"".join(celulas)}</div>
<div style="display: flex; gap: 6px; font-family: {FM}; font-size: 12px; letter-spacing: 0.1em; color: {c["cinza_lilas"]}"><div style="width: 250px">LADO 3</div><div style="width: 250px">LADO 2</div></div>
</div>
</div>
<div style="position: absolute; left: 96px; right: 96px; bottom: 44px; display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 40px; border-top: 1px solid {c["linha"]}; padding-top: 20px">
<div style="display: flex; flex-direction: column; gap: 6px">{rotulo("O instrumento", c["ambar"])}<div style="font-size: 15px; line-height: 1.45; color: #D5CCD8">Dois bastões de madeira que marcam o ritmo.</div></div>
<div style="display: flex; flex-direction: column; gap: 6px">{rotulo("A pauta", c["ambar"])}<div style="font-size: 15px; line-height: 1.45; color: #D5CCD8">A clave que abre a partitura e diz onde fica cada nota.</div></div>
<div style="display: flex; flex-direction: column; gap: 6px">{rotulo("A chave", c["ambar"])}<div style="font-size: 15px; line-height: 1.45; color: #D5CCD8">Em espanhol, clave também quer dizer chave.</div></div>
</div>
</div>'''
    estilo = '''@keyframes toque{0%{transform:scale(1.3)}22%,100%{transform:scale(1)}}
.conta{transform-box:fill-box;transform-origin:center;animation:toque 2s linear infinite}
@media (prefers-reduced-motion: reduce){.conta{animation:none}}'''
    return prancha("Main.dc.html", "Marca Clave: capa", 1440, 900, corpo, estilo)

QUADROS = {
    "Main.dc.html": dict(x=0, y=0, w=1440, h=900, title="Capa", is_interactive=False),
    "Simbolo.dc.html": dict(x=1520, y=0, w=1440, h=900, title="Símbolo e assinatura"),
    "Cores.dc.html": dict(x=3040, y=0, w=1440, h=900, title="Cores"),
    "Tipografia.dc.html": dict(x=0, y=1020, w=1440, h=900, title="Tipografia"),
    "Moodboard.dc.html": dict(x=1520, y=1020, w=1440, h=900, title="Moodboard"),
    "Aplicacoes.dc.html": dict(x=3040, y=1020, w=1440, h=900, title="Aplicações"),
    "Caminhos.dc.html": dict(x=0, y=2040, w=1440, h=560, title="Outros caminhos"),
}

def indice():
    boards = {}
    for k, v in QUADROS.items():
        v = dict(v); v.pop("is_interactive", None)
        boards[k] = v
    idx = {"v": 3, "createdOnFiles": {"v": 1, "at": "2026-12-19T02:15:00Z"}, "title": "Marca Clave", "launch": {"view": "canvas"},
           "pages": [], "boards": boards, "order": list(QUADROS.keys()), "notes": {}, "designSystems": []}
    open(os.path.join(RAIZ, "canvas.json"), "w").write(json.dumps(idx, ensure_ascii=False, indent=1))


def svg(w, h, vb, miolo, nome=None):
    acc = f'role="img" aria-label="{nome}"' if nome else 'aria-hidden="true"'
    return f'<svg {acc} width="{w}" height="{h}" viewBox="{vb}">{miolo}</svg>'

def cabeca(num, sec, titulo, cor_rot, cor_tit):
    return (f'<div style="display: flex; flex-direction: column; gap: 10px">{rotulo(num + " · " + sec, cor_rot)}'
            f'<h1 style="margin: 0; font-family: {FD}; font-weight: 600; font-size: 40px; line-height: 1.15; letter-spacing: -0.01em; color: {cor_tit}">{titulo}</h1></div>')

# ---------------------------------------------------------------- símbolo e assinatura
def simbolo_prancha():
    c = COR
    def passo(n, nome, texto, miolo, escuro=False):
        fundo = c["noite"] if escuro else c["branco"]
        borda = c["noite"] if escuro else c["linha_clara"]
        cr = c["ambar"] if escuro else c["ambar_escuro"]
        ct = "#D5CCD8" if escuro else c["cinza"]
        return (f'<div style="height: 316px; box-sizing: border-box; padding: 20px; border-radius: 16px; background: {fundo}; border: 1px solid {borda}; display: flex; flex-direction: column; align-items: center; gap: 14px">'
                f'{svg(196, 196, "0 0 256 256", miolo)}'
                f'<div style="align-self: stretch; display: flex; flex-direction: column; gap: 6px"><div style="font-family: {FM}; font-size: 12px; letter-spacing: 0.12em; text-transform: uppercase; color: {cr}">{n} · {nome}</div>'
                f'<div style="font-size: 14px; line-height: 1.4; color: {ct}">{texto}</div></div></div>')
    t, a = c["tinta"], c["ambar"]
    p1 = simbolo(t, a, arco=False, contas=False, pontos=True)
    p2 = simbolo(t, a, arco=False, pontos=True, rb=17)
    p3 = simbolo(t, a, pontos=True, sw=8, rb=17)
    p4 = simbolo(c["marfim"], a)
    ah, aw, aht = assinatura_h(t, a)
    m = 42
    respiro = (f'<rect x="{-m}" y="{-m}" width="{aw + 2 * m:.1f}" height="{aht + 2 * m}" fill="none" stroke="#B9AFBE" stroke-width="2" stroke-dasharray="8 8"></rect>'
               f'<circle cx="{-m / 2}" cy="{-m / 2}" r="21" fill="none" stroke="{c["ambar_escuro"]}" stroke-width="2"></circle>'
               f'<circle cx="{aw + m / 2:.1f}" cy="{aht + m / 2}" r="21" fill="none" stroke="{c["ambar_escuro"]}" stroke-width="2"></circle>' + ah)
    av, vw, vh = assinatura_v(c["marfim"], a)
    def tam(px, miolo, nome):
        return (f'<div style="display: flex; flex-direction: column; align-items: center; gap: 8px">{svg(px, px, "0 0 256 256", miolo)}'
                f'<div style="font-family: {FM}; font-size: 11px; color: {c["cinza"]}">{nome}</div></div>')
    rot = lambda s, cor: f'<div style="font-family: {FM}; font-size: 12px; letter-spacing: 0.12em; text-transform: uppercase; color: {cor}">{s}</div>'
    nao = "".join(f'<div style="display: flex; gap: 8px; font-size: 13.5px; line-height: 1.4; color: {c["tinta"]}"><span aria-hidden="true" style="color: #B3261E; font-weight: 600">×</span><span>{x}</span></div>'
                  for x in ["Girar ou espelhar o símbolo.", "Mudar a conta âmbar de lugar.", "Usar outra cor de destaque.", "Esticar, contornar ou pôr sombra."])
    corpo = f'''<div style="width: 1440px; height: 900px; box-sizing: border-box; padding: 56px 64px; background: {c["nevoa"]}; color: {c["tinta"]}; font-family: {FT}; display: flex; flex-direction: column; gap: 28px">
{cabeca("02", "Símbolo e assinatura", "Cinco batidas num anel", c["cinza"], c["tinta"])}
<div style="display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 20px">
{passo("1", "O anel", "Um compasso dividido em 16 tempos.", p1)}
{passo("2", "As batidas", "A clave toca em cinco deles: três de um lado, duas do outro.", p2)}
{passo("3", "O caminho", "Um arco liga as batidas. O trecho em silêncio fica aberto.", p3)}
{passo("4", "O C", "Sobra a letra C, com a primeira batida em âmbar.", p4, True)}
</div>
<div style="display: grid; grid-template-columns: 588px 304px minmax(0, 1fr); gap: 20px">
<div style="height: 332px; box-sizing: border-box; padding: 20px; border-radius: 16px; background: {c["branco"]}; border: 1px solid {c["linha_clara"]}; display: flex; flex-direction: column; gap: 12px">
{rot("Assinatura horizontal", c["ambar_escuro"])}
<div style="flex-grow: 1; display: flex; align-items: center; justify-content: center">{svg(500, round(500 * (aht + 120) / (aw + 120)), f"-60 -60 {aw + 120:.1f} {aht + 120}", respiro, "Assinatura horizontal da Clave com a área de respiro")}</div>
<div style="font-size: 14px; line-height: 1.4; color: {c["cinza"]}">Área de respiro: o tamanho de uma conta em volta de toda a assinatura.</div>
</div>
<div style="height: 332px; box-sizing: border-box; padding: 20px; border-radius: 16px; background: {c["noite"]}; display: flex; flex-direction: column; gap: 12px">
{rot("Assinatura vertical", c["ambar"])}
<div style="flex-grow: 1; display: flex; align-items: center; justify-content: center">{svg(round(196 * vw / vh), 196, f"0 0 {vw:.1f} {vh:.1f}", av, "Assinatura vertical da Clave")}</div>
<div style="font-size: 14px; line-height: 1.4; color: #D5CCD8">Para espaços quadrados: perfil, capa, adesivo.</div>
</div>
<div style="height: 332px; box-sizing: border-box; padding: 20px; border-radius: 16px; background: {c["branco"]}; border: 1px solid {c["linha_clara"]}; display: flex; flex-direction: column; gap: 12px">
{rot("Tamanhos", c["ambar_escuro"])}
<div style="display: flex; align-items: flex-end; gap: 26px">{tam(80, simbolo(t, a), "80 px")}{tam(44, simbolo(t, a), "44 px")}{tam(28, simbolo_pequeno(t, a), "28 px")}{tam(16, simbolo_pequeno(t, a), "16 px")}</div>
<div style="font-size: 13.5px; line-height: 1.4; color: {c["cinza"]}">Abaixo de 32 px entra a versão de traço grosso.</div>
{rot("Não fazer", c["ambar_escuro"])}
<div style="display: flex; flex-direction: column; gap: 3px">{nao}</div>
</div>
</div>
</div>'''
    return prancha("Simbolo.dc.html", "Marca Clave: símbolo e assinatura", 1440, 900, corpo)

# ---------------------------------------------------------------- cores
def cores():
    c = COR
    def bloco(nome, hexa, uso, fundo, tinta, borda=None):
        b = f'border: 1px solid {borda}; ' if borda else ''
        return (f'<div style="height: 300px; box-sizing: border-box; padding: 24px; border-radius: 16px; {b}background: {fundo}; color: {tinta}; display: flex; flex-direction: column; justify-content: space-between">'
                f'<div style="display: flex; flex-direction: column; gap: 6px"><div style="font-family: {FD}; font-weight: 600; font-size: 30px; line-height: 1.1">{nome}</div>'
                f'<div style="font-family: {FM}; font-size: 14px">{hexa}</div></div>'
                f'<div style="font-size: 14px; line-height: 1.45">{uso}</div></div>')
    def pastilha(nome, hexa):
        return (f'<div style="display: flex; flex-direction: column; gap: 5px; min-width: 0"><div style="height: 34px; border-radius: 8px; background: {hexa}; border: 1px solid {c["linha"]}"></div>'
                f'<div style="font-size: 12px; line-height: 1.2; color: {c["marfim"]}">{nome}</div><div style="font-family: {FM}; font-size: 10.5px; color: {c["cinza_lilas"]}">{hexa}</div></div>')
    rot = lambda s: f'<div style="font-family: {FM}; font-size: 11.5px; letter-spacing: 0.12em; text-transform: uppercase; color: {c["cinza_lilas"]}">{s}</div>'
    tit = lambda s: f'<div style="font-family: {FD}; font-weight: 500; font-size: 20px; color: {c["marfim"]}">{s}</div>'
    escuro = [("Noite", c["noite"]), ("Carvão", c["carvao"]), ("Grafite", c["grafite"]), ("Linha", c["linha"]), ("Cinza-lilás", c["cinza_lilas"]), ("Marfim", c["marfim"])]
    claro = [("Névoa", c["nevoa"]), ("Branco", c["branco"]), ("Linha clara", c["linha_clara"]), ("Cinza", c["cinza"]), ("Tinta", c["tinta"]), ("Âmbar escuro", c["ambar_escuro"])]
    def deck(letra, nome, hexa):
        return (f'<div style="display: flex; align-items: center; gap: 10px"><div style="width: 34px; height: 34px; border-radius: 17px; background: {hexa}; color: {c["tinta"]}; font-family: {FD}; font-weight: 700; font-size: 17px; display: flex; align-items: center; justify-content: center">{letra}</div>'
                f'<div style="display: flex; flex-direction: column; gap: 2px"><div style="font-size: 13px; color: {c["marfim"]}">{nome}</div><div style="font-family: {FM}; font-size: 10.5px; color: {c["cinza_lilas"]}">{hexa}</div></div></div>')
    def stem(nome, hexa, nivel):
        return (f'<div style="display: flex; flex-direction: column; align-items: center; gap: 6px; width: 78px"><div style="position: relative; width: 6px; height: 76px; border-radius: 3px; background: {c["grafite"]}">'
                f'<div style="position: absolute; left: 0; bottom: 0; width: 6px; height: {nivel}px; border-radius: 3px; background: {hexa}"></div>'
                f'<div style="position: absolute; left: -9px; bottom: {nivel - 7}px; width: 24px; height: 14px; border-radius: 4px; background: {hexa}"></div></div>'
                f'<div style="font-size: 12.5px; color: {c["marfim"]}">{nome}</div><div style="font-family: {FM}; font-size: 10.5px; color: {c["cinza_lilas"]}">{hexa}</div></div>')
    painel = f'box-sizing: border-box; height: 300px; padding: 20px; border-radius: 16px; background: {c["carvao"]}; display: flex; flex-direction: column; gap: 12px'
    k = lambda a, b: f"{contraste(c[a], c[b]):.0f}:1" if contraste(c[a], c[b]) >= 10 else f"{contraste(c[a], c[b]):.1f}:1".replace(".", ",")
    corpo = f'''<div style="width: 1440px; height: 900px; box-sizing: border-box; padding: 56px 64px; background: {c["noite"]}; color: {c["marfim"]}; font-family: {FT}; display: flex; flex-direction: column; gap: 20px">
{cabeca("03", "Cores", "Noite, madeira e luz de cue", c["cinza_lilas"], c["marfim"])}
<div style="display: flex; flex-direction: column; gap: 8px">
<div style="display: grid; grid-template-columns: 480px 320px 240px minmax(0, 1fr); gap: 20px">
{bloco("Noite", c["noite"], "O fundo de tudo: o app no modo escuro, o ícone, as capas.", c["noite"], c["marfim"], c["linha"])}
{bloco("Marfim", c["marfim"], "A tinta sobre a noite: os textos, o anel e as contas.", c["marfim"], c["tinta"])}
{bloco("Jacarandá", c["jacaranda"], "A madeira das claves. Dá profundidade: brilhos de fundo e ilustrações.", c["jacaranda"], c["marfim"])}
{bloco("Âmbar", c["ambar"], "A luz de cue. Só no que importa: a primeira batida, o botão principal, a agulha.", c["ambar"], c["tinta"])}
</div>
<div style="font-family: {FM}; font-size: 12px; color: {c["cinza_lilas"]}">A largura de cada bloco mostra quanto usar de cada cor.</div>
</div>
<div style="display: grid; grid-template-columns: 520px 420px minmax(0, 1fr); gap: 20px">
<div style="{painel}">
{tit("Tons de apoio")}
{rot("Modo escuro")}
<div style="display: grid; grid-template-columns: repeat(6, minmax(0, 1fr)); gap: 10px">{"".join(pastilha(n, h) for n, h in escuro)}</div>
{rot("Modo claro")}
<div style="display: grid; grid-template-columns: repeat(6, minmax(0, 1fr)); gap: 10px">{"".join(pastilha(n, h) for n, h in claro)}</div>
</div>
<div style="{painel}">
{tit("Decks e stems")}
<div style="display: flex; gap: 28px">{deck("A", "Deck A · Âmbar", c["ambar"])}{deck("B", "Deck B · Anil", c["anil"])}</div>
<div style="display: flex; justify-content: space-between">{stem("Voz", c["voz"], 58)}{stem("Melodia", c["melodia"], 44)}{stem("Baixo", c["baixo"], 66)}{stem("Bateria", c["bateria"], 50)}</div>
<div style="font-size: 13px; line-height: 1.4; color: {c["cinza_lilas"]}">Cada stem aparece sempre com o nome escrito: a cor ajuda, o nome garante.</div>
</div>
<div style="{painel}">
{tit("Roda de tons")}
<div style="display: flex; align-items: center; gap: 16px"><div style="flex: none; width: 168px; height: 168px">{svg(168, 168, "0 0 200 200", roda(200, True, c["carvao"]), "Roda de tons com doze matizes")}</div>
<div style="font-size: 13px; line-height: 1.45; color: {c["cinza_lilas"]}">Doze matizes com a mesma luz: nenhum tom grita mais que o outro. Por dentro os menores, por fora os maiores.</div></div>
</div>
</div>
<div style="font-family: {FM}; font-size: 12px; line-height: 1.5; color: {c["cinza_lilas"]}">Leitura conferida · Marfim sobre Noite {k("marfim", "noite")} · Âmbar sobre Noite {k("ambar", "noite")} · Tinta sobre Névoa {k("tinta", "nevoa")} · Âmbar escuro sobre Névoa {k("ambar_escuro", "nevoa")}</div>
</div>'''
    return prancha("Cores.dc.html", "Marca Clave: cores", 1440, 900, corpo)

# ---------------------------------------------------------------- tipografia
def tipografia():
    c = COR
    rot = lambda s, cor: f'<div style="font-family: {FM}; font-size: 12px; letter-spacing: 0.12em; text-transform: uppercase; color: {cor}">{s}</div>'
    cartao = lambda h, extra="": f'height: {h}px; box-sizing: border-box; padding: 24px 28px; border-radius: 16px; background: {c["branco"]}; border: 1px solid {c["linha_clara"]}; display: flex; flex-direction: column; {extra}'
    def linha(nome, amostra, estilo, medida, ultima=False):
        borda = "" if ultima else f'; border-bottom: 1px solid {c["linha_clara"]}'
        return (f'<div style="display: flex; align-items: baseline; justify-content: space-between; gap: 16px; padding: 11px 0{borda}">'
                f'<div style="display: flex; flex-direction: column; gap: 4px; min-width: 0"><div style="font-family: {FM}; font-size: 11px; letter-spacing: 0.12em; text-transform: uppercase; color: {c["ambar_escuro"]}">{nome}</div>'
                f'<div style="{estilo}; color: {c["tinta"]}">{amostra}</div></div>'
                f'<div style="font-family: {FM}; font-size: 11.5px; color: {c["cinza"]}; white-space: nowrap">{medida}</div></div>')
    corpo = f'''<div style="width: 1440px; height: 900px; box-sizing: border-box; padding: 56px 64px; background: {c["nevoa"]}; color: {c["tinta"]}; font-family: {FT}; display: flex; flex-direction: column; gap: 28px">
{cabeca("04", "Tipografia", "Redonda nos títulos, exata nos números", c["cinza"], c["tinta"])}
<div style="display: grid; grid-template-columns: 820px minmax(0, 1fr); gap: 28px">
<div style="display: flex; flex-direction: column; gap: 20px">
<div style="{cartao(240, "justify-content: space-between")}">
{rot("Outfit · títulos", c["ambar_escuro"])}
<div style="font-family: {FD}; font-weight: 500; font-size: 62px; line-height: 1.04; letter-spacing: -0.015em">O tom certo,<br>no tempo certo.</div>
<div style="font-family: {FD}; font-weight: 400; font-size: 21px; color: {c["cinza"]}">Aa Bb Çç Ãã Éé Õõ 0123456789</div>
</div>
<div style="{cartao(170, "justify-content: space-between")}">
{rot("Inter · textos e telas", c["ambar_escuro"])}
<div style="font-size: 19px; line-height: 1.55; max-width: 700px">A Clave analisa a sua coleção, mostra o tom e o BPM de cada faixa e aponta quais combinam entre si.</div>
<div style="font-size: 14px; color: {c["cinza"]}">Aa Bb Çç Ãã Éé Õõ 0123456789</div>
</div>
<div style="height: 190px; box-sizing: border-box; padding: 24px 28px; border-radius: 16px; background: {c["noite"]}; display: flex; flex-direction: column; justify-content: space-between">
{rot("JetBrains Mono · números e rótulos", c["ambar"])}
<div style="display: flex; gap: 36px; font-family: {FM}; font-weight: 500; font-size: 40px; line-height: 1; color: {c["marfim"]}"><span>126 BPM</span><span style="color: {c["ambar"]}">8A</span><span>−0,3 dB</span><span>4:42</span></div>
<div style="display: flex; gap: 26px; font-family: {FM}; font-size: 13px; letter-spacing: 0.14em; color: {c["cinza_lilas"]}"><span>CUE</span><span>LOOP</span><span>TOM</span><span>ENERGIA</span><span>VOZ</span><span>MELODIA</span><span>BAIXO</span><span>BATERIA</span></div>
</div>
</div>
<div style="display: flex; flex-direction: column; gap: 20px">
<div style="box-sizing: border-box; padding: 14px 24px 8px; border-radius: 16px; background: {c["branco"]}; border: 1px solid {c["linha_clara"]}; display: flex; flex-direction: column">
{linha("Título", "Decks", f"font-family: {FD}; font-weight: 600; font-size: 40px; line-height: 44px", "40 / 44 · 600")}
{linha("Subtítulo", "Ideias de mashup", f"font-family: {FD}; font-weight: 500; font-size: 24px; line-height: 30px", "24 / 30 · 500")}
{linha("Texto", "Arraste músicas para a janela.", "font-size: 16px; line-height: 24px", "16 / 24 · 400")}
{linha("Apoio", "6 faixas · 2 combinam", "font-size: 13px; line-height: 18px", "13 / 18 · 400")}
{linha("Rótulo", "BPM MESTRE", f"font-family: {FM}; font-weight: 500; font-size: 12px; line-height: 16px; letter-spacing: 0.12em", "12 / 16 · 500", True)}
</div>
<div style="box-sizing: border-box; padding: 22px 24px; border-radius: 16px; background: {c["jacaranda"]}; color: {c["marfim"]}; display: flex; flex-direction: column; gap: 8px">
<div style="font-family: {FD}; font-weight: 500; font-size: 20px">No app do Mac</div>
<div style="font-size: 14.5px; line-height: 1.5">Valem as fontes do próprio sistema: SF Pro nos textos, SF Pro Rounded nos tons e SF Mono nos números. Nenhum arquivo de fonte vai embutido no app.</div>
<div style="font-size: 14.5px; line-height: 1.5">Outfit, Inter e JetBrains Mono ficam para site, posts e materiais. As três têm licença aberta (SIL OFL).</div>
</div>
</div>
</div>
</div>'''
    return prancha("Tipografia.dc.html", "Marca Clave: tipografia", 1440, 900, corpo)

# ---------------------------------------------------------------- moodboard
def moodboard():
    c = COR
    def leg(txt):
        return (f'<div style="position: absolute; left: 14px; bottom: 14px; padding: 4px 8px; border-radius: 6px; background: rgba(20,16,22,0.78); color: {c["marfim"]}; '
                f'font-family: {FM}; font-size: 11px; letter-spacing: 0.1em; text-transform: uppercase">{txt}</div>')
    def peca(col, lin, fundo, miolo, legenda, extra=""):
        return (f'<div style="grid-column: {col}; grid-row: {lin}; position: relative; overflow: hidden; border-radius: 16px; background: {fundo}; {extra}">{miolo}{leg(legenda)}</div>')
    # claves de madeira
    def bastao(x, y, ang, comp, idg):
        return (f'<g transform="translate({x},{y}) rotate({ang})"><rect x="{-comp / 2}" y="-24" width="{comp}" height="48" rx="24" fill="url(#{idg})"></rect>'
                f'<rect x="{-comp / 2 + 18}" y="-15" width="{comp - 36}" height="5" rx="2.5" fill="#FFFFFF" opacity="0.16"></rect></g>')
    claves = ('<defs><linearGradient id="mad1" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#A8485C"></stop><stop offset="0.45" stop-color="#7B2D3F"></stop><stop offset="1" stop-color="#3C1420"></stop></linearGradient>'
              '<linearGradient id="mad2" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#8E3A4D"></stop><stop offset="0.5" stop-color="#682535"></stop><stop offset="1" stop-color="#2E0F18"></stop></linearGradient>'
              '<radialGradient id="madg" cx="0.5" cy="0.55" r="0.6"><stop offset="0" stop-color="#7B2D3F" stop-opacity="0.55"></stop><stop offset="1" stop-color="#7B2D3F" stop-opacity="0"></stop></radialGradient></defs>'
              '<rect width="648" height="220" fill="url(#madg)"></rect>'
              + bastao(300, 128, 9, 470, "mad2") + bastao(340, 100, -13, 470, "mad1"))
    # prato
    prato = [f'<circle cx="250" cy="200" r="{r}" fill="none" stroke="{c["marfim"]}" stroke-opacity="{0.05 if r % 12 else 0.11}" stroke-width="1"></circle>' for r in range(40, 196, 6)]
    for i in range(72):
        x, y = pt(250, 200, 208, i * 5)
        prato.append(f'<circle cx="{x:.1f}" cy="{y:.1f}" r="2.6" fill="{c["marfim"]}" opacity="0.6"></circle>')
    for i in range(48):
        x, y = pt(250, 200, 222, i * 7.5)
        prato.append(f'<circle cx="{x:.1f}" cy="{y:.1f}" r="2.6" fill="{c["marfim"]}" opacity="0.32"></circle>')
    prato.append(f'<circle cx="250" cy="200" r="30" fill="{c["ambar"]}"></circle><circle cx="250" cy="200" r="5" fill="{c["noite"]}"></circle>')
    cue = (f'<div style="position: absolute; left: 50%; top: 46%; width: 132px; height: 132px; margin: -66px 0 0 -66px; border-radius: 50%; background: {c["grafite"]}; display: flex; align-items: center; justify-content: center">'
           f'<div style="width: 104px; height: 104px; border-radius: 50%; background: radial-gradient(circle at 50% 38%, #FFDD99, {c["ambar"]} 55%, #C77E0A); box-shadow: 0 0 56px rgba(255,176,46,0.5); display: flex; align-items: center; justify-content: center; '
           f'font-family: {FM}; font-weight: 700; font-size: 19px; letter-spacing: 0.14em; color: {c["tinta"]}">CUE</div></div>')
    palavras = (f'<div style="position: absolute; left: 22px; top: 20px; display: flex; flex-direction: column; font-family: {FD}; font-weight: 500; font-size: 31px; line-height: 1.14; color: {c["marfim"]}">'
                f'<span>preciso</span><span>quente</span><span>noturno</span><span style="color: {c["ambar"]}">direto</span></div>')
    barras = onda(132, 600, 120, 7, c["marfim"], "#7E7385")
    marcas = "".join(f'<g transform="translate({x},0)"><rect x="-9" y="0" width="18" height="18" rx="5" fill="{c["marfim"]}"></rect><text x="0" y="13" text-anchor="middle" font-family="{FM}" font-size="11" font-weight="700" fill="{c["tinta"]}">{n}</text><rect x="-0.75" y="18" width="1.5" height="142" fill="{c["marfim"]}" opacity="0.5"></rect></g>'
                     for n, x in [(1, 60), (2, 132), (3, 270), (4, 336)])
    onda_svg = (f'<svg aria-hidden="true" width="600" height="170" viewBox="0 0 600 170" style="position: absolute; left: 24px; top: 16px">{marcas}<g transform="translate(0,30)">{barras}</g>'
                f'<rect x="227" y="14" width="2.5" height="150" rx="1.25" fill="{c["ambar"]}"></rect><circle cx="228.25" cy="14" r="5" fill="{c["ambar"]}"></circle></svg>')
    estampa = []
    for lin in range(7):
        for i in range(16):
            j = (i - 3 * lin) % 16
            cor = c["ambar"] if j == 0 else (c["marfim"] if j in PASSOS else c["grafite"])
            estampa.append(f'<circle cx="{16 + i * 18.6:.1f}" cy="{16 + lin * 22}" r="{5.2 if j in PASSOS else 3.6}" fill="{cor}"></circle>')
    def botao(x, nome, cor, ang):
        tiques = "".join(f'<rect x="-0.9" y="-46" width="1.8" height="7" fill="{c["cinza_lilas"]}" opacity="0.7" transform="rotate({a})"></rect>' for a in range(-135, 136, 27))
        return (f'<g transform="translate({x},92)">{tiques}<circle r="33" fill="#2F2734"></circle><circle r="33" fill="none" stroke="#4A3F52" stroke-width="1.5"></circle><circle r="25" fill="#231D28"></circle>'
                f'<rect x="-2.5" y="-31" width="5" height="17" rx="2.5" fill="{cor}" transform="rotate({ang})"></rect>'
                f'<text x="0" y="74" text-anchor="middle" font-family="{FM}" font-size="12.5" letter-spacing="1.6" fill="{c["marfim"]}">{nome}</text></g>')
    mixer = (f'<svg aria-hidden="true" width="600" height="190" viewBox="0 0 600 190" style="position: absolute; left: 24px; top: -4px">'
             + botao(84, "VOZ", c["voz"], 40) + botao(228, "MELODIA", c["melodia"], -70) + botao(372, "BAIXO", c["baixo"], 95) + botao(516, "BATERIA", c["bateria"], 10) + '</svg>')
    madeira = ('<div style="position: absolute; inset: 0; background: repeating-linear-gradient(97deg, #6A2535 0 6px, #7B2D3F 6px 15px, #5B1F2D 15px 18px, #8B3A4D 18px 26px, #71293A 26px 31px)"></div>'
               '<div style="position: absolute; inset: 0; background: radial-gradient(ellipse at 30% 20%, rgba(255,220,200,0.16), rgba(0,0,0,0.28))"></div>')
    corpo = f'''<div style="width: 1440px; height: 900px; box-sizing: border-box; padding: 56px 64px; background: {c["noite"]}; color: {c["marfim"]}; font-family: {FT}; display: flex; flex-direction: column; gap: 24px">
{cabeca("05", "Moodboard", "Cabine à noite", c["cinza_lilas"], c["marfim"])}
<div style="display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); grid-template-rows: repeat(3, 220px); gap: 16px">
{peca("1 / span 2", "1", c["carvao"], svg(648, 220, "0 0 648 220", claves), "Madeira de jacarandá")}
{peca("3", "1", c["carvao"], svg(316, 220, "0 0 316 220", "".join(prato)), "O prato e seus pontos")}
{peca("4", "1", "#0F0C11", cue, "Luz de cue", f'border: 1px solid {c["linha"]}; box-sizing: border-box')}
{peca("1", "2", c["jacaranda"], palavras, "Quatro palavras")}
{peca("2 / span 2", "2", c["carvao"], onda_svg, "Agulha em âmbar")}
{peca("4", "2", c["jacaranda"], madeira, "Veio da madeira")}
{peca("1", "3", "#0F0C11", svg(316, 172, "0 0 316 172", "".join(estampa)), "O ritmo vira estampa", f'border: 1px solid {c["linha"]}; box-sizing: border-box')}
{peca("2 / span 2", "3", "#0F0C11", mixer, "Rótulos de equipamento", f'border: 1px solid {c["linha"]}; box-sizing: border-box')}
{peca("4", "3", c["carvao"], '<div style="position: absolute; left: 60px; top: 24px; width: 420px; height: 420px">' + svg(420, 420, "0 0 200 200", roda(200, True, c["carvao"])) + '</div>', "A roda de tons")}
</div>
</div>'''
    return prancha("Moodboard.dc.html", "Marca Clave: moodboard", 1440, 900, corpo)

# ---------------------------------------------------------------- outros caminhos
def caminhos():
    c = COR
    pts = [pt(128, 128, 84, angulo(p)) for p in PASSOS]
    pent = "".join(f'<circle cx="{pt(128, 128, 84, angulo(i))[0]:.2f}" cy="{pt(128, 128, 84, angulo(i))[1]:.2f}" r="3.6" fill="{c["marfim"]}" opacity="0.35"></circle>' for i in range(16))
    pent += f'<polygon points="{" ".join(f"{x:.2f},{y:.2f}" for x, y in pts)}" fill="{c["jacaranda"]}" stroke="{c["marfim"]}" stroke-width="7" stroke-linejoin="round"></polygon>'
    pent += "".join(f'<circle cx="{x:.2f}" cy="{y:.2f}" r="13" fill="{c["ambar"] if i == 0 else c["marfim"]}"></circle>' for i, (x, y) in enumerate(pts))
    pulso = "".join(f'<rect x="{19 + i * 14}" y="{128 - (62 if i in PASSOS else 16)}" width="8" height="{124 if i in PASSOS else 32}" rx="4" fill="{c["ambar"] if i == 0 else (c["marfim"] if i in PASSOS else "#5B5160")}"></rect>' for i in range(16))
    def opcao(letra, nome, miolo, escolhido=False):
        selo = (f'<div style="padding: 4px 10px; border-radius: 999px; background: {c["ambar"]}; color: {c["tinta"]}; font-family: {FM}; font-weight: 700; font-size: 11px; letter-spacing: 0.12em">ESCOLHIDO</div>' if escolhido else '')
        borda = c["ambar"] if escolhido else c["linha"]
        return (f'<div style="height: 330px; box-sizing: border-box; padding: 22px 24px; border-radius: 16px; background: {c["carvao"]}; border: 1px solid {borda}; display: flex; flex-direction: column; align-items: center; justify-content: space-between">'
                f'{svg(220, 220, "0 0 256 256", miolo)}'
                f'<div style="align-self: stretch; display: flex; align-items: center; justify-content: space-between"><div style="font-family: {FD}; font-weight: 500; font-size: 22px; color: {c["marfim"]}">{letra} · {nome}</div>{selo}</div></div>')
    corpo = f'''<div style="width: 1440px; height: 560px; box-sizing: border-box; padding: 48px 64px; background: {c["noite"]}; color: {c["marfim"]}; font-family: {FT}; display: flex; flex-direction: column; gap: 24px">
{cabeca("07", "Outros caminhos", "Três jeitos de desenhar a mesma batida", c["cinza_lilas"], c["marfim"])}
<div style="display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 20px">
{opcao("A", "Anel de contas", simbolo(c["marfim"], c["ambar"], fantasmas=True), True)}
{opcao("B", "Pentágono", pent)}
{opcao("C", "Pulso", pulso)}
</div>
</div>'''
    return prancha("Caminhos.dc.html", "Marca Clave: outros caminhos", 1440, 560, corpo)

# ---------------------------------------------------------------- aplicações
def aplicacoes():
    c = COR
    rot = lambda s, cor=None: f'<div style="font-family: {FM}; font-size: 11.5px; letter-spacing: 0.12em; text-transform: uppercase; color: {cor or c["cinza_lilas"]}">{s}</div>'
    def tam(px, pequeno, nome, suf):
        return (f'<div style="display: flex; flex-direction: column; align-items: center; gap: 6px">{svg(px, px, "0 0 1024 1024", icone(pequeno, suf))}'
                f'<div style="font-family: {FM}; font-size: 11px; color: {c["cinza_lilas"]}">{nome}</div></div>')
    vazio = lambda cor: f'<div style="width: 46px; height: 46px; border-radius: 11px; background: {cor}"></div>'
    doca = (f'<div aria-hidden="true" style="display: flex; align-items: center; gap: 10px; padding: 8px 14px; border-radius: 22px; background: rgba(255,255,255,0.07); border: 1px solid rgba(255,255,255,0.12)">'
            f'{vazio("#3D3443")}{vazio("#4A3F52")}{svg(58, 58, "0 0 1024 1024", icone(False, "d"))}{vazio("#3D3443")}{vazio("#4A3F52")}</div>')
    def chip(txt, casa, menor):
        return f'<span style="padding: 2px 7px; border-radius: 5px; background: {cor_tom(casa, menor)}; color: {c["tinta"]}; font-family: {FM}; font-weight: 700; font-size: 12px">{txt}</span>'
    def deck(letra, cor, titulo, tempo, tom, casa, energia, seed, tocado, niveis):
        barras = onda(82, 328, 52, seed, cor, cor + "59", tocado, 2.4)
        xa = 328 * tocado
        st = "".join(
            f'<div style="display: flex; flex-direction: column; gap: 7px; min-width: 0"><div style="font-family: {FM}; font-size: 10.5px; letter-spacing: 0.08em; color: {c["cinza_lilas"]}">{n}</div>'
            f'<div style="position: relative; height: 4px; border-radius: 2px; background: {c["grafite"]}"><div style="position: absolute; left: 0; top: 0; height: 4px; width: {v}%; border-radius: 2px; background: {k}"></div>'
            f'<div style="position: absolute; top: -4px; left: calc({v}% - 6px); width: 12px; height: 12px; border-radius: 6px; background: {c["marfim"]}"></div></div></div>'
            for (n, k), v in zip([("VOZ", c["voz"]), ("MELODIA", c["melodia"]), ("BAIXO", c["baixo"]), ("BATERIA", c["bateria"])], niveis))
        return (f'<div style="display: flex; flex-direction: column; gap: 10px; min-width: 0">'
                f'<div style="display: flex; align-items: center; gap: 9px"><div style="flex: none; width: 26px; height: 26px; border-radius: 13px; background: {cor}; color: {c["tinta"]}; font-family: {FD}; font-weight: 700; font-size: 14px; display: flex; align-items: center; justify-content: center">{letra}</div>'
                f'<div style="flex-grow: 1; font-weight: 600; font-size: 14px; color: {c["marfim"]}">{titulo}</div><div style="font-family: {FM}; font-size: 12px; color: {c["cinza_lilas"]}">{tempo}</div></div>'
                f'<div style="height: 64px; border-radius: 8px; background: {c["noite"]}; display: flex; align-items: center; justify-content: center">'
                f'<svg aria-hidden="true" width="328" height="60" viewBox="0 0 328 60"><g transform="translate(0,4)">{barras}</g><rect x="{xa:.1f}" y="0" width="2" height="60" rx="1" fill="{c["marfim"]}"></rect></svg></div>'
                f'<div style="display: flex; align-items: center; gap: 10px; font-family: {FM}; font-size: 12.5px; color: {c["marfim"]}"><span style="font-size: 10.5px; letter-spacing: 0.08em; color: {c["cinza_lilas"]}">TOM</span>{chip(tom, casa, True)}'
                f'<span>126 BPM</span><span style="font-size: 10.5px; letter-spacing: 0.08em; color: {c["cinza_lilas"]}">ENERGIA</span><span>{energia}</span></div>'
                f'<div style="display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 12px; padding-top: 2px">{st}</div></div>')
    bt = f'font-family: {FT}; font-size: 13px; font-weight: 600; height: 32px; border-radius: 8px; cursor: default'
    centro = (f'<div style="display: flex; flex-direction: column; gap: 10px">'
              f'<div style="display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); padding: 2px; border-radius: 8px; background: {c["noite"]}; font-size: 12.5px; text-align: center"><div style="padding: 5px 0; border-radius: 6px; background: {c["grafite"]}; color: {c["marfim"]}; font-weight: 600">Mashup</div><div style="padding: 5px 0; color: {c["cinza_lilas"]}">DJ Mix</div></div>'
              f'<div style="display: flex; justify-content: space-between; font-size: 12.5px; color: {c["cinza_lilas"]}"><span>Ideias</span><span style="font-family: {FM}; color: {c["marfim"]}">2 / 4</span></div>'
              f'<button type="button" style="{bt}; border: none; background: {c["ambar"]}; color: {c["tinta"]}">Testar</button>'
              f'<button type="button" style="{bt}; border: 1px solid {c["linha"]}; background: transparent; color: {c["marfim"]}">Salvar mashup</button>'
              f'<div style="display: flex; justify-content: space-between; font-size: 12.5px; color: {c["cinza_lilas"]}"><span>BPM mestre</span><span style="font-family: {FM}; color: {c["marfim"]}">126</span></div>'
              f'<div style="display: flex; align-items: center; gap: 8px; font-family: {FM}; font-size: 11px; color: {c["cinza_lilas"]}"><span>A</span><div style="position: relative; flex-grow: 1; height: 4px; border-radius: 2px; background: {c["grafite"]}"><div style="position: absolute; top: -5px; left: calc(50% - 7px); width: 14px; height: 14px; border-radius: 7px; background: {c["marfim"]}"></div></div><span>B</span></div></div>')
    cols = "grid-template-columns: minmax(0, 1fr) 70px 70px 90px 190px; column-gap: 16px"
    def linha(tit, tom, casa, menor, bpm, en, ac, sel=False):
        fundo = "background: rgba(255,176,46,0.13); " if sel else ""
        return (f'<div style="display: grid; {cols}; align-items: center; height: 36px; padding: 0 16px; {fundo}border-top: 1px solid {c["carvao"]}; font-size: 13px; color: {c["marfim"]}">'
                f'<div>{tit}</div><div>{chip(tom, casa, menor)}</div><div style="font-family: {FM}">{bpm}</div><div style="font-family: {FM}">{en}</div><div style="font-family: {FM}; font-size: 12px; color: {c["cinza_lilas"]}">{ac}</div></div>')
    aba = lambda t, sel=False: (f'<div style="padding: 4px 11px; border-radius: 7px; font-size: 12.5px; ' + (f'background: {c["grafite"]}; color: {c["marfim"]}; font-weight: 600' if sel else f'color: {c["cinza_lilas"]}') + f'">{t}</div>')
    janela = f'''<div style="height: 500px; box-sizing: border-box; border-radius: 14px; overflow: hidden; background: #18141B; border: 1px solid {c["linha"]}; box-shadow: 0 24px 60px rgba(0,0,0,0.5); display: flex; flex-direction: column">
<div style="height: 44px; flex: none; display: flex; align-items: center; gap: 14px; padding: 0 16px; background: {c["carvao"]}">
<div aria-hidden="true" style="display: flex; gap: 8px"><div style="width: 12px; height: 12px; border-radius: 6px; background: #5B5160"></div><div style="width: 12px; height: 12px; border-radius: 6px; background: #5B5160"></div><div style="width: 12px; height: 12px; border-radius: 6px; background: #5B5160"></div></div>
<div style="display: flex; align-items: center; gap: 7px; flex-grow: 1">{svg(20, 20, "0 0 256 256", simbolo_pequeno(c["marfim"], c["ambar"]))}<div style="font-family: {FD}; font-weight: 500; font-size: 15px; color: {c["marfim"]}">Clave</div></div>
<div style="display: flex; gap: 4px; padding: 2px; border-radius: 9px; background: {c["noite"]}">{aba("Coleção")}{aba("Decks", True)}{aba("Guia")}{aba("Ajustes")}</div>
</div>
<div style="flex: none; display: grid; grid-template-columns: minmax(0, 1fr) 168px minmax(0, 1fr); gap: 18px; padding: 16px">
{deck("A", c["ambar"], "Faixa do deck A", "1:46 / 4:42", "8A", 8, 7, 11, 0.38, [78, 62, 84, 70])}
{centro}
{deck("B", c["anil"], "Faixa do deck B", "0:16 / 6:27", "7A", 7, 6, 23, 0.06, [0, 55, 80, 74])}
</div>
<div style="flex-grow: 1; display: flex; flex-direction: column; background: {c["noite"]}">
<div style="display: grid; {cols}; align-items: center; height: 30px; padding: 0 16px; font-family: {FM}; font-size: 10.5px; letter-spacing: 0.1em; color: {c["cinza_lilas"]}"><div>TÍTULO</div><div>TOM</div><div>BPM</div><div>ENERGIA</div><div>ACORDES</div></div>
{linha("Faixa do deck A", "8A", 8, True, 126, 7, "i – VI – III – VII", True)}
{linha("Faixa do deck B", "7A", 7, True, 126, 6, "VI – i – iv – i")}
{linha("Terceira faixa", "8B", 8, False, 128, 8, "I – V – vi – IV")}
{linha("Quarta faixa", "9A", 9, True, 124, 5, "i – iv – v – i")}
<div style="margin-top: auto; padding: 10px 16px; border-top: 1px solid {c["carvao"]}; font-size: 12.5px; color: {c["cinza_lilas"]}">Arraste músicas ou pastas para a janela para adicionar.</div>
</div>
</div>'''
    ah, aw, aht = assinatura_h(c["tinta"], c["ambar"])
    btc = f'font-family: {FT}; font-size: 14px; font-weight: 600; height: 38px; padding: 0 18px; border-radius: 9px; cursor: default'
    claro = f'''<div style="height: 172px; box-sizing: border-box; padding: 22px 28px; border-radius: 14px; background: {c["nevoa"]}; color: {c["tinta"]}; display: flex; flex-direction: column; justify-content: space-between">
{rot("Modo claro", c["cinza"])}
<div style="display: flex; align-items: center; justify-content: space-between; gap: 24px">
{svg(round(72 * aw / aht), 72, f"0 0 {aw:.1f} {aht}", ah, "Assinatura da Clave em tinta sobre névoa")}
<div style="display: flex; align-items: center; gap: 8px">{chip("8A", 8, True)}{chip("8B", 8, False)}{chip("9A", 9, True)}<span style="font-size: 13px; color: {c["cinza"]}">combinam com 8A</span></div>
<div style="display: flex; gap: 10px"><button type="button" style="{btc}; border: 1px solid {c["linha_clara"]}; background: {c["branco"]}; color: {c["tinta"]}">Exportar</button><button type="button" style="{btc}; border: none; background: {c["ambar"]}; color: {c["tinta"]}">Analisar coleção</button></div>
</div>
</div>'''
    corpo = f'''<div style="width: 1440px; height: 900px; box-sizing: border-box; padding: 56px 64px; background: #0F0C11; color: {c["marfim"]}; font-family: {FT}; display: flex; flex-direction: column; gap: 24px">
{cabeca("06", "Aplicações", "No Dock e na janela", c["cinza_lilas"], c["marfim"])}
<div style="display: grid; grid-template-columns: 380px minmax(0, 1fr); gap: 20px">
<div style="height: 692px; box-sizing: border-box; padding: 24px; border-radius: 16px; background: {c["carvao"]}; display: flex; flex-direction: column; align-items: center; justify-content: space-between">
<div style="align-self: stretch">{rot("Ícone do app")}</div>
<div style="filter: drop-shadow(0 18px 28px rgba(0,0,0,0.55))">{svg(250, 250, "0 0 1024 1024", icone(False, "g"), "Ícone do app Clave")}</div>
<div style="display: flex; align-items: flex-end; gap: 16px">{tam(96, False, "96", "a")}{tam(64, False, "64", "b")}{tam(40, True, "32", "c")}{tam(22, True, "16", "e")}</div>
{doca}
<div style="font-size: 13.5px; line-height: 1.45; color: {c["cinza_lilas"]}; text-align: center">Quadrado arredondado na grade do macOS. Abaixo de 32 px, o traço engrossa.</div>
</div>
<div style="display: flex; flex-direction: column; gap: 20px">
{janela}
{claro}
</div>
</div>
</div>'''
    return prancha("Aplicacoes.dc.html", "Marca Clave: aplicações", 1440, 900, corpo)
