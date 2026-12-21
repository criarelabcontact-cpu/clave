/// O que fica entre aspas no código e não é texto para a pessoa ler: nomes de símbolos, de colunas e de
/// arquivos, marcas e siglas que são iguais nos três idiomas.
enum Allowed {
    static let app: Set<String> = [
        // Marcas, siglas e unidades, iguais nos três idiomas.
        "Clave", "Serato", "Traktor", "BPM", "dB", " dB", "OK", "A", "B", "6A",
        // Atalhos de teclado.
        "d", "e", "i", "k", "n", "o", "p", "r", "s", "t",
        // Nomes de colunas da tabela, guardados nas preferências.
        "artist", "artwork", "bpm", "chordRhythm", "chords", "comment", "cues", "energy", "genre", "key", "keyName",
        "position", "rating", "title",
        // Símbolos do sistema de uma palavra só.
        "bolt", "clock", "folder", "hourglass", "metronome", "moon", "plus", "pianokeys", "repeat", "star",
        "tablecells", "waveform", "globe",
        // Códigos de idioma do macOS.
        "pt-BR", "en", "es",
        // Formatos de número e de cor.
        "#%02X%02X%02X", "%.1f", "%d:%02d", "%d:%02d:%02d",
        // Nomes de arquivos, de pastas temporárias e de ajustes do sistema.
        ".clave-copia-%@.tmp", ".clave-render-%@.wav", ".wav", "clave-mashup-", "clave-tracks:", "exportar-%@",
        "Manifest.json", "clave.sqlite", "main", "AppleAccentColor", "AppleLanguages", "CLAVE_DB", "CLAVE_STEMS_MODEL",
    ]

    static let libraries: Set<String> = [
        // Avisos para quem programa: só aparecem se o código for usado errado.
        "fftSize precisa ser potência de 2", "a melodia é calculada, não guardada", "mashup não foi salvo",
        // Detalhes de erro do separador de stems: vão para o registro, não para a tela.
        "o arquivo do modelo está diferente do original (%@)", "o pacote não é o modelo de stems esperado",
        "o modelo devolveu um resultado fora do formato",
        // Nome técnico da capa original guardada dentro do arquivo de música.
        "Clave original",
    ]
}
