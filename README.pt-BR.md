<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="marca/logo/clave-assinatura-vertical.svg">
    <img src="marca/logo/clave-assinatura-vertical-claro.svg" alt="Clave" width="220">
  </picture>
</p>

<p align="center"><b>O tom certo, no tempo certo.</b></p>

<p align="center">Uma alternativa gratuita e de código aberto ao Mixed In Key para DJs, no Mac.</p>

[English](README.md) · **Português** · [Español](README.es.md)

O Clave é um app de Mac para DJs, gratuito e de código aberto, da mesma família do Mixed In Key. Analisa a sua coleção de músicas (tom, BPM, energia e cues), ajuda a montar sets e mashups em dois decks e separa cada faixa em voz, melodia, baixo e bateria. É um projeto independente, com código próprio, sem ligação com o Mixed In Key.

![A coleção, com a roda de tons](docs/imagens/colecao.jpg)

## O que faz

- **Análise:** tom (em código de 1A a 12B, em nome musical, ou os dois), BPM, energia de 1 a 10, até 8 cues e a volta de acordes de cada faixa.
- **Roda de tons e combinações:** mostra quais faixas da coleção encaixam com a que está carregada, em tom e energia.
- **Dois decks:** ouça duas faixas juntas com as batidas casadas, mude tom e andamento, guarde mashups favoritos e monte o set faixa a faixa.
- **Stems:** cada faixa num deck é separada em voz, melodia, baixo e bateria, no seu Mac, com controle de nível e exportação em WAV.
- **Tags:** grava tom, BPM e energia nos arquivos. Toda gravação é feita numa cópia, o áudio é conferido, e só então o arquivo é trocado.
- **Outros programas de DJ:** leva cues, tom e playlists para o rekordbox por um arquivo XML. As exportações para Serato e Traktor existem, mas não foram conferidas nos programas de verdade.
- **Idiomas:** português, inglês e espanhol, à escolha em Ajustes.

Formatos: MP3, WAV, AIFF, M4A (incluindo Apple Lossless), FLAC e OGG.

## Instalar

1. Baixe o `.dmg` na página de [Releases](../../releases).
2. Arraste o Clave para a pasta Aplicativos e abra.
3. Na primeira vez o macOS avisa que não conseguiu conferir o app, porque ele não é assinado na Apple. Abra Ajustes do Sistema > Privacidade e Segurança, role até o aviso sobre o Clave e clique em "Abrir Mesmo Assim".

Requisitos: Mac com processador Apple (M1 ou mais novo) e macOS 14 ou mais novo. O app foi feito e testado só no macOS 27.

## Montar a partir do código

São precisas as Command Line Tools do Xcode (Swift 6). O Xcode em si não é necessário.

```bash
scripts/build-app.sh
```

O app sai em `build/Clave.app`. Para os stems, baixe antes o modelo: veja [`modelos/LEIA-ME.md`](modelos/LEIA-ME.md). Sem ele o app funciona, com os stems desligados.

Para rodar os testes:

```bash
scripts/test.sh
```

## Estado

Versão 0.10.0. A exportação para o rekordbox, os decks e os stems ainda tiveram pouco uso de verdade. Mantenha cópias das suas músicas e da biblioteca do seu programa de DJ.

## Licença

[MIT](LICENSE). Os componentes de terceiros estão em [THIRD-PARTY.md](THIRD-PARTY.md). O Clave não tem ligação com o Mixed In Key, o rekordbox, o Serato nem o Traktor.
