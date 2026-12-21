"""Escreve os arquivos da marca (SVG e cores.json) a partir da geometria em marca.py.

Uso:  python3 marca/ferramentas/gera_arquivos.py
"""
import json, os, sys
AQUI = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, AQUI)
from marca import *

RAIZ = os.path.dirname(AQUI)

def grava(caminho, w, h, miolo, vb=None):
    vb = vb or f"0 0 {w:.1f} {h:.1f}"
    texto = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="{vb}" width="{w:.0f}" height="{h:.0f}">\n'
             f'<title>Clave</title>\n{miolo}\n</svg>\n')
    with open(os.path.join(RAIZ, caminho), "w") as f:
        f.write(texto)

M, T, A = COR["marfim"], COR["tinta"], COR["ambar"]
# símbolo: quadro de 256 com a área de respiro já incluída
grava("logo/clave-simbolo.svg", 256, 256, simbolo(M, A))
grava("logo/clave-simbolo-claro.svg", 256, 256, simbolo(T, A))
grava("logo/clave-simbolo-1cor.svg", 256, 256, simbolo("#000000", "#000000"))
grava("logo/clave-simbolo-pequeno.svg", 256, 256, simbolo_pequeno(M, A))
grava("logo/clave-simbolo-pequeno-claro.svg", 256, 256, simbolo_pequeno(T, A))
# assinaturas, com uma conta (42) de respiro em volta
for sufixo, tinta in (("", M), ("-claro", T)):
    corpo, w, h = assinatura_h(tinta, A)
    grava(f"logo/clave-assinatura-horizontal{sufixo}.svg", w + 84, h + 84, corpo, f"-42 -42 {w + 84:.1f} {h + 84:.1f}")
    corpo, w, h = assinatura_v(tinta, A)
    grava(f"logo/clave-assinatura-vertical{sufixo}.svg", w + 84, h + 84, corpo, f"-42 -42 {w + 84:.1f} {h + 84:.1f}")
    grava(f"logo/clave-nome{sufixo}.svg", PW + 22, PH - PTOP + 22, palavra_svg(tinta), f"-11 {PTOP - 11:.1f} {PW + 22:.1f} {PH - PTOP + 22:.1f}")
grava("icone/clave-icone.svg", 1024, 1024, icone(False))
grava("icone/clave-icone-pequeno.svg", 1024, 1024, icone(True))

nomes = {
    "identidade": {"Noite": "noite", "Marfim": "marfim", "Jacarandá": "jacaranda", "Âmbar": "ambar"},
    "modo_escuro": {"Noite": "noite", "Carvão": "carvao", "Grafite": "grafite", "Linha": "linha", "Cinza-lilás": "cinza_lilas", "Marfim": "marfim"},
    "modo_claro": {"Névoa": "nevoa", "Branco": "branco", "Linha clara": "linha_clara", "Cinza": "cinza", "Tinta": "tinta", "Âmbar escuro": "ambar_escuro"},
    "decks": {"Deck A": "ambar", "Deck B": "anil"},
    "stems": {"Voz": "voz", "Melodia": "melodia", "Baixo": "baixo", "Bateria": "bateria"},
    "estado": {"Erro": "erro"},
}
saida = {grupo: {nome: COR[chave] for nome, chave in itens.items()} for grupo, itens in nomes.items()}
saida["roda_de_tons"] = {f"{casa}{'A' if menor else 'B'}": cor_tom(casa, menor) for casa in range(1, 13) for menor in (True, False)}
with open(os.path.join(RAIZ, "cores.json"), "w") as f:
    json.dump(saida, f, ensure_ascii=False, indent=2)
    f.write("\n")
print("arquivos gravados em", RAIZ)
