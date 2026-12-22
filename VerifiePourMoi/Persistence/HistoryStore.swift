import Foundation
import SwiftData

/// Opérations lourdes sur l'historique, exécutées hors du MainActor dans leur propre contexte.
@ModelActor
actor HistoryStore {
    /// Suppression groupée en une seule opération (sans charger les objets en mémoire).
    func deleteAll() throws {
        try Perf.measure("suppression historique") {
            try modelContext.delete(model: SavedAnalysis.self)
            try modelContext.save()
        }
    }
}
