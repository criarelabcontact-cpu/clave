import AVFoundation
import ClaveEngine
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Lê o que está escrito dentro do arquivo de música: título, artista, capa…
public enum MetadataReader {
    static let artworkMaxPixels = 300

    /// Nunca lança. Sem título na tag, usa o nome do arquivo; arquivo ilegível devolve duração 0.
    public static func read(url: URL) async -> (metadata: FileMetadata, duration: Double) {
        var metadata = FileMetadata()
        if OggAudio.isOgg(url) {
            // O leitor da Apple não abre OGG: título e companhia vêm dos comentários do próprio arquivo.
            let comments = OggAudio.comments(url: url)
            metadata.title = comments["TITLE"] ?? url.deletingPathExtension().lastPathComponent
            metadata.artist = comments["ARTIST"] ?? ""
            metadata.album = comments["ALBUM"] ?? ""
            metadata.genre = comments["GENRE"] ?? ""
            metadata.comment = comments["COMMENT"] ?? comments["DESCRIPTION"] ?? ""
            return (metadata, OggAudio.duration(url: url))
        }
        let asset = AVURLAsset(url: url)

        var duration = 0.0
        if let time = try? await asset.load(.duration) {
            let seconds = CMTimeGetSeconds(time)
            if seconds.isFinite, seconds > 0 { duration = seconds }
        }

        let items = (try? await asset.load(.metadata)) ?? []
        metadata.title = await firstString(in: items, [.commonIdentifierTitle])
        metadata.artist = await firstString(in: items, [.commonIdentifierArtist])
        metadata.album = await firstString(in: items, [.commonIdentifierAlbumName])
        metadata.genre = await firstString(in: items, [
            .id3MetadataContentType, .iTunesMetadataUserGenre, .iTunesMetadataPredefinedGenre,
            .quickTimeMetadataGenre, .commonIdentifierType,
        ])
        metadata.comment = await comment(in: items)
        for item in AVMetadataItem.metadataItems(from: items, filteredByIdentifier: .commonIdentifierArtwork) {
            if let data = try? await item.load(.dataValue), let small = thumbnail(from: data) {
                metadata.artwork = small
                break
            }
        }

        if metadata.title.isEmpty {
            metadata.title = url.deletingPathExtension().lastPathComponent
        }
        return (metadata, duration)
    }

    private static let technical = try! NSRegularExpression(pattern: #"^(?:\s?[0-9A-Fa-f]{8}){2,}$"#)

    /// O comentário da faixa. Ficam de fora os quadros em que o iTunes guarda números de volume e de
    /// intervalo (iTunNORM, iTunSMPB…): tecnicamente são "comentários", mas não são texto do dono.
    private static func comment(in items: [AVMetadataItem]) async -> String {
        let identifiers: [AVMetadataIdentifier] = [
            .id3MetadataComments, .iTunesMetadataUserComment, .quickTimeMetadataComment, .commonIdentifierDescription,
        ]
        for identifier in identifiers {
            for item in AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier) {
                guard let value = try? await item.load(.stringValue) else { continue }
                let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty { continue }
                let description = ((try? await item.load(.extraAttributes))?[.info] as? String) ?? ""
                let range = NSRange(text.startIndex..., in: text)
                if description.hasPrefix("iTun") || technical.firstMatch(in: text, range: range) != nil { continue }
                return text
            }
        }
        return ""
    }

    private static func firstString(in items: [AVMetadataItem], _ identifiers: [AVMetadataIdentifier]) async -> String {
        for identifier in identifiers {
            for item in AVMetadataItem.metadataItems(from: items, filteredByIdentifier: identifier) {
                if let value = try? await item.load(.stringValue) {
                    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { return trimmed }
                }
            }
        }
        return ""
    }

    /// Reduz a capa para caber em 300 px e devolve em JPEG.
    static func thumbnail(from data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: artworkMaxPixels,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}
