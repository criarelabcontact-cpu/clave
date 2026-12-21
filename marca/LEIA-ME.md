# Marca Clave

Versão 1, de 18/12/2026. As pranchas da marca estão em `pranchas/`, como imagem.

## A ideia

Na música afro-cubana, a clave é o padrão de cinco batidas que mantém a banda inteira
junta. O símbolo é esse padrão (a clave de son 3-2) desenhado num anel de 16 tempos:
cinco contas nos tempos 1, 4, 7, 11 e 13. O trecho em silêncio fica aberto e forma a
letra C. A primeira batida, o "um", é a conta âmbar na ponta de baixo.

Frase da marca: **O tom certo, no tempo certo.**

## Arquivos

| Pasta | O que tem |
|---|---|
| `logo/` | Símbolo, nome e assinaturas (horizontal e vertical) em SVG. Sem sufixo: para fundo escuro. `-claro`: para fundo claro. `-1cor`: preto puro. `-pequeno`: traço grosso, para menos de 32 px. |
| `icone/` | Ícone do app: SVG, PNG e `Clave.icns` (com todos os tamanhos do macOS). |
| `cores.json` | Todas as cores, com nome e código. |
| `pranchas/` | As sete pranchas da página, em PNG. |
| `ferramentas/` | A geometria (`marca.py`) e o gerador dos arquivos (`gera_arquivos.py`). |

Os SVG de assinatura já trazem a área de respiro (uma conta em volta).

## Cores

| Nome | Código | Uso |
|---|---|---|
| Noite | `#141016` | O fundo: app no modo escuro, ícone, capas. |
| Marfim | `#F3ECE0` | A tinta sobre a noite: textos, anel e contas. |
| Jacarandá | `#7B2D3F` | A madeira das claves: brilhos de fundo, ilustrações. |
| Âmbar | `#FFB02E` | A luz de cue: a primeira batida, o botão principal, a agulha. |
| Névoa | `#F5F3F7` | O fundo do modo claro. |
| Tinta | `#1B161D` | Textos no modo claro; texto sobre âmbar. |
| Âmbar escuro | `#9A5B00` | Âmbar para texto pequeno sobre fundo claro. |
| Anil | `#6EA8FF` | Deck B (o deck A é âmbar). |
| Voz / Melodia / Baixo / Bateria | `#FF8FB1` / `#B79CFF` / `#3DD6A3` / `#FF7A4D` | Os quatro stems, sempre com o nome escrito. |

A roda de tons usa doze matizes com a mesma luz (ver `cores.json`).

Leitura conferida (contraste): Marfim sobre Noite 16:1, Âmbar sobre Noite 10:1,
Tinta sobre Névoa 16:1, Âmbar escuro sobre Névoa 4,9:1.

## Tipografia

- No app do Mac: as fontes do sistema (SF Pro, SF Pro Rounded nos tons, SF Mono nos
  números). Nenhum arquivo de fonte vai embutido.
- Em site, posts e materiais: Outfit (títulos), Inter (textos) e JetBrains Mono (números
  e rótulos). As três têm licença aberta (SIL OFL).
- O nome "clave" do logo não é fonte: é desenho próprio, feito com o mesmo anel do
  símbolo.

## Regras

- Não girar nem espelhar o símbolo.
- Não mudar a conta âmbar de lugar: ela é o "um".
- Não usar outra cor de destaque no lugar do âmbar.
- Não esticar, contornar nem pôr sombra.
- Abaixo de 32 px, usar a versão `-pequeno`.

## O que falta

- Aplicada no app em 19/12/2026: ícone, fundos (Noite no modo escuro, Névoa no claro), âmbar de destaque, decks, roda de tons, stems e a animação do símbolo na abertura. A cor de seleção das tabelas é o laranja do sistema, o vizinho mais próximo do âmbar.
- Não foi feita busca de marca registrada (INPI) para o nome "Clave" nem para o símbolo.
  Antes de vender ou divulgar, vale conferir.
- O moodboard é desenhado, sem fotos.
