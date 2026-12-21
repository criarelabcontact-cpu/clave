<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="marca/logo/clave-assinatura-vertical.svg">
    <img src="marca/logo/clave-assinatura-vertical-claro.svg" alt="Clave" width="220">
  </picture>
</p>

<p align="center"><b>El tono justo, en el tiempo justo.</b></p>

<p align="center">Una alternativa gratuita y de código abierto a Mixed In Key para DJs, en el Mac.</p>

[English](README.md) · [Português](README.pt-BR.md) · **Español**

Clave es una app de Mac para DJs, gratuita y de código abierto, de la misma familia que Mixed In Key. Analiza tu colección de música (tono, BPM, energía y cues), te ayuda a armar sets y mashups en dos decks y separa cada pista en voz, melodía, bajo y batería. Es un proyecto independiente, con código propio, sin relación con Mixed In Key.

![La colección, con la rueda de tonos](docs/imagens/colecao.jpg)

## Qué hace

- **Análisis:** tono (en código de 1A a 12B, en nombre musical, o los dos), BPM, energía de 1 a 10, hasta 8 cues y la vuelta de acordes de cada pista.
- **Rueda de tonos y combinaciones:** muestra qué pistas de la colección encajan con la que está cargada, en tono y energía.
- **Dos decks:** escucha dos pistas juntas con los beats sincronizados, cambia tono y tempo, guarda mashups favoritos y arma el set pista a pista.
- **Stems:** cada pista en un deck se separa en voz, melodía, bajo y batería, en tu Mac, con control de nivel y exportación en WAV.
- **Etiquetas:** escribe tono, BPM y energía en los archivos. Toda escritura se hace en una copia, se verifica el audio, y solo entonces se cambia el archivo.
- **Otros programas de DJ:** lleva cues, tono y playlists a rekordbox mediante un archivo XML. Las exportaciones a Serato y Traktor existen, pero no se comprobaron en los programas reales.
- **Idiomas:** español, inglés y portugués, a elegir en Ajustes.

Formatos: MP3, WAV, AIFF, M4A (incluido Apple Lossless), FLAC y OGG.

## Instalar

1. Descarga el `.dmg` en la página de [Releases](../../releases).
2. Arrastra Clave a la carpeta Aplicaciones y ábrela.
3. La primera vez, macOS avisa de que no pudo verificar la app, porque no está firmada con Apple. Abre Ajustes del Sistema > Privacidad y seguridad, baja hasta el aviso sobre Clave y haz clic en "Abrir igualmente".

Requisitos: un Mac con procesador de Apple (M1 o más nuevo) y macOS 14 o más nuevo. La app se hizo y se probó solo en macOS 27.

## Compilar desde el código

Hacen falta las Command Line Tools de Xcode (Swift 6). Xcode en sí no es necesario.

```bash
scripts/build-app.sh
```

La app queda en `build/Clave.app`. Para los stems, descarga antes el modelo: mira [`modelos/LEIA-ME.md`](modelos/LEIA-ME.md). Sin él la app funciona, con los stems desactivados.

Para ejecutar las pruebas:

```bash
scripts/test.sh
```

## Estado

Versión 0.10.0. La exportación a rekordbox, los decks y los stems todavía han tenido poco uso real. Mantén copias de tu música y de la biblioteca de tu programa de DJ.

## Licencia

[MIT](LICENSE). Los componentes de terceros están en [THIRD-PARTY.md](THIRD-PARTY.md). Clave no tiene relación con Mixed In Key, rekordbox, Serato ni Traktor.
