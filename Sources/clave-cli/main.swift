import AVFoundation
import ClaveEngine
import ClaveLibrary
import ClaveStems
import ClaveTags
import Foundation

// clave-cli <arquivo de áudio> [--onda] [--energia] [--croma]
// Analisa uma música e imprime o resultado em JSON.
// --onda inclui a forma de onda; --energia, os ingredientes da nota de energia; --croma, as 12 notas ouvidas.
//
// clave-cli tags <arquivo>
// Imprime em JSON as tags que o Clave lê do arquivo.
//
// clave-cli gravar <arquivo> [--titulo T] [--artista A] [--album A] [--genero G] [--comentario C]
//                            [--agrupamento G] [--gravadora G] [--tom T] [--bpm N]
// Grava as tags dadas pela via segura (cópia, conferência do áudio, troca). Texto vazio apaga o campo.
//
// clave-cli rekordbox <banco do Clave .sqlite> <XML exportado do rekordbox> <XML de saída>
// Gera o XML para o rekordbox com os ajustes guardados no banco, como o app faz, e imprime o resumo.
//
// clave-cli acordes <arquivo>
// Analisa a música e imprime os acordes achados, com o grau de cada um dentro do tom.
//
// clave-cli sistema <arquivo>
// Imprime título, artista e álbum como o leitor da Apple enxerga (o mesmo que o app usa para importar).
//
// clave-cli stems <arquivo> <pasta de saída> [pacote do modelo]
// Separa a música em voz, melodia, baixo e bateria e grava quatro WAVs na pasta (que tem de existir).
// Sem o terceiro argumento, usa CLAVE_STEMS_MODEL ou modelos/SCNet_fp32.mlpackage.

/// A música inteira em dois canais, a 44,1 kHz (mono vai para os dois lados).
func stereo(_ url: URL) throws -> (left: [Float], right: [Float]) {
    let temporary = OggAudio.isOgg(url) ? try OggAudio.temporaryWav(for: url) : nil
    defer { if let temporary { try? FileManager.default.removeItem(at: temporary) } }
    let file = try AVAudioFile(forReading: temporary ?? url)
    let format = file.processingFormat
    guard format.sampleRate > 0, format.channelCount > 0, file.length > 0,
          let source = AVAudioFormat(standardFormatWithSampleRate: format.sampleRate, channels: 2),
          let target = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2),
          let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 65_536),
          let pair = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: 65_536),
          let converter = AVAudioConverter(from: source, to: target),
          let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: 65_536)
    else { throw AudioDecodeError.unreadable }
    var left: [Float] = [], right: [Float] = []
    var finished = false
    while !finished {
        output.frameLength = 0
        var problem: NSError?
        let status = converter.convert(to: output, error: &problem) { _, state in
            input.frameLength = 0
            guard (try? file.read(into: input)) != nil, input.frameLength > 0,
                  let channels = input.floatChannelData, let out = pair.floatChannelData
            else {
                state.pointee = .endOfStream
                return nil
            }
            let count = Int(input.frameLength)
            out[0].update(from: channels[0], count: count)
            out[1].update(from: channels[format.channelCount > 1 ? 1 : 0], count: count)
            pair.frameLength = input.frameLength
            state.pointee = .haveData
            return pair
        }
        if let channels = output.floatChannelData, output.frameLength > 0 {
            left.append(contentsOf: UnsafeBufferPointer(start: channels[0], count: Int(output.frameLength)))
            right.append(contentsOf: UnsafeBufferPointer(start: channels[1], count: Int(output.frameLength)))
        }
        if status == .endOfStream || status == .error || output.frameLength == 0 { finished = true }
    }
    guard !left.isEmpty else { throw AudioDecodeError.empty }
    return (left, right)
}

/// Carrega o modelo de stems esperando aqui mesmo (o resto deste programa não é assíncrono).
func loadStemModel(package: URL) throws -> CoreMLStemModel {
    final class Box: @unchecked Sendable { var result: Result<CoreMLStemModel, Error>? }
    let box = Box()
    let done = DispatchSemaphore(value: 0)
    Task.detached {
        do {
            box.result = .success(try await CoreMLStemModel.load(package: package, preparedIn: CoreMLStemModel.sharedPreparedFolder))
        } catch {
            box.result = .failure(error)
        }
        done.signal()
    }
    done.wait()
    guard let result = box.result else { throw CoreMLStemModel.Failure.missing }
    return try result.get()
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func printJSON(_ object: [String: Any]) {
    let data = (try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])) ?? Data()
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write(Data("\n".utf8))
}

func tagsObject(_ tags: TagData) -> [String: Any] {
    [
        "title": tags.title, "artist": tags.artist, "album": tags.album, "genre": tags.genre, "comment": tags.comment,
        "grouping": tags.grouping, "label": tags.label, "key": tags.key, "bpm": tags.bpm, "coverMark": tags.coverMark,
        "artworkBytes": tags.artwork?.count ?? 0, "backupArtworkBytes": tags.backupArtwork?.count ?? 0,
    ]
}

let all = Array(CommandLine.arguments.dropFirst())
if all.first == "stems" {
    guard all.count == 3 || all.count == 4 else { fail("Uso: clave-cli stems <arquivo de áudio> <pasta de saída> [pacote do modelo]") }
    let source = URL(fileURLWithPath: all[1])
    let folder = URL(fileURLWithPath: all[2])
    var isFolder: ObjCBool = false
    guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isFolder), isFolder.boolValue else {
        fail("A pasta de saída não existe: \(folder.path)")
    }
    let package = URL(fileURLWithPath: all.count == 4
        ? all[3] : ProcessInfo.processInfo.environment["CLAVE_STEMS_MODEL"] ?? "modelos/\(CoreMLStemModel.packageName)")
    let base = source.deletingPathExtension().lastPathComponent
    let targets = StemKind.allCases.map { folder.appendingPathComponent("\(base) (\($0.fileTag)).wav") }
    if let taken = targets.first(where: { FileManager.default.fileExists(atPath: $0.path) }) {
        fail("Já existe o arquivo \(taken.lastPathComponent): nada foi gravado.")
    }
    do {
        let audio = try stereo(source)
        let frames = audio.left.count
        var clock = Date()
        let model = try loadStemModel(package: package)
        let loading = Date().timeIntervalSince(clock)
        clock = Date()
        let stems = try StemSeparator.separate(
            left: audio.left, right: audio.right, frames: frames, model: model,
            progress: { FileHandle.standardError.write(Data(String(format: "\r%3.0f %%", $0 * 100).utf8)) })
        let separating = Date().timeIntervalSince(clock)
        FileHandle.standardError.write(Data("\n".utf8))
        var levels: [String: Any] = [:]
        let block = UnsafeMutablePointer<Int16>.allocate(capacity: 2 * max(1, frames))
        defer { block.deallocate() }
        var mixEnergy = 0.0
        for index in 0..<frames { mixEnergy += Double(audio.left[index] * audio.left[index] + audio.right[index] * audio.right[index]) }
        for (kind, target) in zip(StemKind.allCases, targets) {
            try StemWav.write(kind, stems: stems, left: audio.left, right: audio.right, to: target)
            StemWav.fill(kind, stems: stems, left: audio.left, right: audio.right, start: 0, count: frames, into: block)
            var energy = 0.0
            for index in 0..<(2 * frames) { let value = Double(block[index]) / 32_767; energy += value * value }
            levels[kind.fileTag] = [
                "rms_dB": (10 * log10(max(1e-12, energy / Double(max(1, 2 * frames)))) * 10).rounded() / 10,
                "parte_da_energia": mixEnergy > 0 ? (energy / mixEnergy * 1_000).rounded() / 1_000 : 0,
            ]
        }
        let seconds = Double(frames) / 44_100
        printJSON([
            "segundos_de_musica": (seconds * 10).rounded() / 10,
            "carregar_modelo_s": (loading * 100).rounded() / 100,
            "separar_s": (separating * 100).rounded() / 100,
            "vezes_mais_rapido_que_a_musica": separating > 0 ? (seconds / separating * 10).rounded() / 10 : 0,
            "partes": levels,
            "arquivos": targets.map(\.lastPathComponent),
        ])
    } catch {
        fail("Não consegui separar: \(error)")
    }
    exit(0)
}
if all.first == "acordes" {
    guard all.count == 2 else { fail("Uso: clave-cli acordes <arquivo de áudio>") }
    do {
        let analysis = try Analyzer.analyze(url: URL(fileURLWithPath: all[1]))
        let events = analysis.chords ?? []
        let key = analysis.key?.key
        printJSON([
            "tom": key?.code ?? "", "bpm": analysis.tempo?.bpm ?? 0,
            "progressao": ChordNotation.loopText(ChordNotation.mainProgression(events), in: key),
            "troca": ChordNotation.rhythmText(ChordNotation.beatsPerChange(events, tempo: analysis.tempo)),
            "acordes": events.map { event -> [String: Any] in
                [
                    "tempo": (event.time * 100).rounded() / 100,
                    "acorde": event.chord?.name ?? "",
                    "grau": event.chord.flatMap { chord in key.map { ChordNotation.roman(chord, in: $0) } } ?? "",
                ]
            },
        ])
    } catch {
        fail(userMessage(for: error))
    }
    exit(0)
}
if all.first == "rekordbox" {
    guard all.count == 4 else { fail("Uso: clave-cli rekordbox <banco.sqlite> <XML do rekordbox> <XML de saída>") }
    do {
        let db = try Database(url: URL(fileURLWithPath: all[1]))
        let tracks = TrackStore(db: db), settings = SettingsStore(db: db)
        let library = try RekordboxLibrary(data: try Data(contentsOf: URL(fileURLWithPath: all[2])))
        let result = RekordboxExport.make(
            library: library, tracks: try ExportData.tracks(tracks),
            playlists: try ExportData.playlists(PlaylistStore(db: db), tracks),
            options: settings.exportSettings.rekordbox, display: settings.keyDisplay)
        guard all[3] != all[2] else { fail("A saída não pode ser o arquivo exportado do rekordbox.") }
        try result.xml.write(to: URL(fileURLWithPath: all[3]), options: .atomic)
        let back = try RekordboxLibrary(data: result.xml, allowingClaveOutput: true)
        printJSON([
            "exported": result.summary.exported, "keptExistingCues": result.summary.keptExistingCues,
            "newToRekordbox": result.summary.newToRekordbox, "withoutCues": result.summary.withoutCues,
            "playlists": result.summary.playlists, "unsupportedFormat": result.summary.unsupportedFormat,
            "tracksInOutput": back.tracks.count,
            "marksInOutput": back.tracks.reduce(0) { $0 + $1.marks.count },
        ])
    } catch RekordboxError.notRekordboxXML {
        fail("O arquivo não é uma coleção exportada pelo rekordbox.")
    } catch {
        fail("Não consegui gerar o XML: \(error.localizedDescription)")
    }
    exit(0)
}
if all.first == "sistema" {
    guard all.count >= 2 else { fail("Uso: clave-cli sistema <arquivo>") }
    final class Seen: @unchecked Sendable { var values: [String: Any] = [:] }
    let seen = Seen()
    let asset = AVURLAsset(url: URL(fileURLWithPath: all[1]))
    let done = DispatchSemaphore(value: 0)
    Task {
        let items = (try? await asset.load(.metadata)) ?? []
        let wanted: [(String, AVMetadataIdentifier)] = [
            ("title", .commonIdentifierTitle), ("artist", .commonIdentifierArtist), ("album", .commonIdentifierAlbumName),
        ]
        for (name, identifier) in wanted {
            var text = ""
            for item in AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier) {
                if let value = try? await item.load(.stringValue), !value.isEmpty {
                    text = value
                    break
                }
            }
            seen.values[name] = text
        }
        done.signal()
    }
    done.wait()
    printJSON(seen.values)
    exit(0)
}
if all.first == "tags" || all.first == "gravar" {
    guard all.count >= 2 else { fail("Uso: clave-cli \(all[0]) <arquivo>") }
    let target = URL(fileURLWithPath: all[1])
    do {
        if all[0] == "tags" {
            printJSON(tagsObject(try TagFile.read(url: target)))
        } else {
            var changes = TagChanges()
            var index = 2
            while index + 1 < all.count {
                let value = all[index + 1]
                switch all[index] {
                case "--titulo": changes.title = value
                case "--artista": changes.artist = value
                case "--album": changes.album = value
                case "--genero": changes.genre = value
                case "--comentario": changes.comment = value
                case "--agrupamento": changes.grouping = value
                case "--gravadora": changes.label = value
                case "--tom": changes.key = value
                case "--bpm": changes.bpm = value
                default: fail("Opção desconhecida: \(all[index])")
                }
                index += 2
            }
            guard !changes.isEmpty else { fail("Nada para gravar.") }
            printJSON(tagsObject(try SafeTagWriter.apply(changes, to: target)))
        }
    } catch {
        fail(tagUserMessage(for: error))
    }
    exit(0)
}

let arguments = CommandLine.arguments.dropFirst()
let includeWaveform = arguments.contains("--onda")
guard let path = arguments.first(where: { !$0.hasPrefix("--") }) else {
    fail("Uso: clave-cli <arquivo de áudio> [--onda] [--energia] [--croma]")
}

let url = URL(fileURLWithPath: path)
guard FileManager.default.fileExists(atPath: url.path) else {
    fail("Arquivo não encontrado.")
}

do {
    let started = Date()
    let analysis = try Analyzer.analyze(url: url)
    let seconds = Date().timeIntervalSince(started)

    let encoder = JSONEncoder()
    guard var object = try JSONSerialization.jsonObject(with: encoder.encode(analysis)) as? [String: Any] else {
        fail("Erro ao montar o resultado.")
    }
    if !includeWaveform { object["waveform"] = nil }
    object["file"] = url.lastPathComponent
    object["seconds"] = (seconds * 100).rounded() / 100
    if arguments.contains("--energia") {
        // Mostra de onde veio a nota de energia.
        let audio = try AudioDecoder.decodeMono(url: url)
        if let parts = EnergyMeter.breakdown(samples: audio.samples, sampleRate: audio.sampleRate, bpm: analysis.tempo?.bpm) {
            object["energyBreakdown"] = try JSONSerialization.jsonObject(with: encoder.encode(parts))
        }
    }
    if arguments.contains("--croma") {
        // As 12 notas que o detector de tom ouviu, para medir e ajustar os perfis.
        let audio = try AudioDecoder.decodeMono(url: url)
        if let summary = KeyDetector.chroma(samples: audio.samples, sampleRate: audio.sampleRate) {
            object["chroma"] = summary.chroma
            object["tuningCents"] = summary.tuningCents
        }
    }
    if let key = analysis.key?.key {
        object["keyCode"] = key.code
        object["keyName"] = key.name
    }
    let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write(Data("\n".utf8))
} catch {
    fail(userMessage(for: error))
}
