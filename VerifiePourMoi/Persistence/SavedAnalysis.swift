import Foundation
import SwiftData

@Model
final class SavedAnalysis {
    // Tri de l'historique par date : l'index évite de relire toutes les lignes quand il grossit.
    #Index<SavedAnalysis>([\.date])

    @Attribute(.unique) var id: UUID
    var date: Date
    var inputTypeRaw: String
    /// Extrait de 500 caractères au maximum, affiché dans le détail.
    var textExcerpt: String
    /// Extrait court pré-calculé pour les lignes de la liste (évite de charger et couper le texte complet).
    /// Valeur par défaut : les analyses enregistrées avant cette version restent lisibles.
    var shortExcerpt: String = ""
    var score: Int
    var riskLevelRaw: String
    var signalsData: Data
    var actionsData: Data
    var isFavorite: Bool

    static let shortExcerptLength = 120

    init(result: AnalysisResult) {
        id = UUID()
        date = Date()
        inputTypeRaw = result.inputType.rawValue
        textExcerpt = String(result.text.prefix(500))
        shortExcerpt = Self.makeShortExcerpt(from: result.text)
        score = result.score
        riskLevelRaw = result.level.rawValue
        signalsData = (try? JSONEncoder().encode(result.signals)) ?? Data()
        actionsData = (try? JSONEncoder().encode(result.actions)) ?? Data()
        isFavorite = false
    }

    static func makeShortExcerpt(from text: String) -> String {
        let flattened = text.prefix(shortExcerptLength * 2)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        return String(flattened.prefix(shortExcerptLength))
    }

    var inputType: InputType { InputType(rawValue: inputTypeRaw) ?? .message }
    var riskLevel: RiskLevel { RiskLevel(rawValue: riskLevelRaw) ?? .noObviousSignal }
    /// Décodés uniquement à l'ouverture du détail, jamais pour les lignes de la liste.
    var signals: [DetectionSignal] { (try? JSONDecoder().decode([DetectionSignal].self, from: signalsData)) ?? [] }
    var actions: [RecommendedAction] { (try? JSONDecoder().decode([RecommendedAction].self, from: actionsData)) ?? [] }
}
