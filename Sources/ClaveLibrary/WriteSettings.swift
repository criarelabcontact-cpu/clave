import Foundation

/// O que entra no texto gravado ("6A - Energy 6").
public enum WriteContent: String, Codable, CaseIterable, Sendable {
    case key, energy, keyEnergy, keyBpmEnergy
}

/// Onde o texto entra.
public enum WritePosition: String, Codable, CaseIterable, Sendable {
    case beforeArtist, beforeTitle, afterTitle, beforeComment, replaceComment
}

/// Se a energia também vai para um campo à parte.
public enum EnergyField: String, Codable, CaseIterable, Sendable {
    case none, beforeGrouping, replaceLabel
}

/// A capa que vai para o arquivo: a original ou uma das quatro com o tom por cima.
public enum CoverStyle: String, Codable, CaseIterable, Sendable {
    case original, decorative, light, dark, keyEnergy
}

/// Como o dono quer que os resultados sejam gravados nos arquivos.
public struct WriteSettings: Codable, Equatable, Sendable {
    public var content = WriteContent.keyEnergy
    public var position = WritePosition.beforeComment
    /// Gravar também o campo próprio de tom, que os programas de DJ leem.
    public var writeKeyField = true
    /// Gravar também o campo próprio de BPM.
    public var writeBpmField = true
    public var energyField = EnergyField.none
    /// "05A" em vez de "5A", para a ordem alfabética bater com a ordem da roda.
    public var leadingZero = false
    public var coverStyle = CoverStyle.original

    public init() {}
}
