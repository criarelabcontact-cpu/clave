# Modelo de separação de stems

O Clave separa cada faixa em voz, melodia, baixo e bateria com o modelo **SCNet**
(Sparse Compression Network, de Weinan Tong e outros), na versão convertida para Core ML.

| | |
|---|---|
| Arquivo | `SCNet_fp32.mlpackage` (45 MB, precisão de 32 bits) |
| Origem | https://huggingface.co/simopa71/preso-stems (conversão de formato do modelo original) |
| Modelo original | https://github.com/starrytong/SCNet |
| Licença | MIT, para o código e para os pesos (texto em `LICENSE-SCNet`) |
| Conferência | `shasum -a 256 -c SHA256SUMS`, dentro desta pasta |

O pacote do modelo não entra no git (45 MB). Baixe do endereço acima os três arquivos de
`SCNet_fp32.mlpackage`, ponha a pasta aqui dentro e confira com o `SHA256SUMS`. O
`scripts/build-app.sh` copia o modelo para dentro do app.

## O que o modelo espera

- Som em 44,1 kHz, dois canais, em trechos de 11 s (485 100 amostras, mais 1 300 zeros no fim).
- Transformada de 4 096 pontos, salto de 1 024, janela retangular, pontas espelhadas, dividida por 64.
- Entrada `spec` `[1, 4, 2049, 476]`: canal × (parte real, parte imaginária).
- Saída `stems` `[1, 16, 2049, 476]`: fonte × canal × (real, imaginária); fontes na ordem bateria,
  baixo, outros, voz.
- A transformada, a normalização do volume e o corte em trechos são feitos pelo Clave
  (`Sources/ClaveStems`).

O modelo foi treinado pelos autores com o conjunto MUSDB18-HQ, liberado para pesquisa e ensino.
Para uso próprio isso não pesa; se o app for vendido, vale conferir.
