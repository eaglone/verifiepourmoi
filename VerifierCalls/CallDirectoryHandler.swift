import Foundation
import CallKit

/// Annuaire d'appels de « Vérifie pour moi ».
/// - « Fraude signalée » : numéros vérifiés par le serveur, fournis par l'app (jamais lus dans vos contacts ni vos appels).
/// - « Démarchage commercial » : tranches de numéros réservées au démarchage par l'Arcep (réglage de l'app).
/// - Blocage (option de l'utilisateur, désactivée par défaut) : uniquement les fraudes vérifiées. Jamais le démarchage.
/// Rien n'est envoyé hors de l'appareil.
final class CallDirectoryHandler: CXCallDirectoryProvider {
    /// État du blocage avant cette requête : si iOS la rejette, il garde ses anciennes données, et ce repère aussi.
    private var blockingLoadedBefore = false

    override func beginRequest(with context: CXCallDirectoryExtensionContext) {
        context.delegate = self
        SharedCallData.lastExtensionError = nil
        SharedCallData.lastLoadSummary = nil
        let started = Date()
        blockingLoadedBefore = SharedCallData.blockingEntriesLoaded

        // Les données sont reconstruites en entier à chaque chargement : on repart de zéro même en mode incrémental.
        if context.isIncremental {
            context.removeAllIdentificationEntries()
            // Les entrées de blocage ne sont touchées que si un chargement précédent en a ajouté :
            // sans l'option, le chargement reste celui de l'identification seule.
            if blockingLoadedBefore { context.removeAllBlockingEntries() }
        }

        // Blocage : seulement si l'utilisateur l'a activé, et uniquement pour les menaces vérifiées.
        // Les entrées sont ordonnées et sans doublon (voir `SharedCallData.forEachBlockingEntry`).
        var blockedCount = 0
        if SharedCallData.blockVerifiedThreats {
            SharedCallData.forEachBlockingEntry(SharedCallData.loadBlockedNumbers()) { number in
                context.addBlockingEntry(withNextSequentialPhoneNumber: number)
                blockedCount += 1
            }
        }
        SharedCallData.blockingEntriesLoaded = blockedCount > 0

        // CallKit exige des numéros strictement croissants : `forEachIdentificationEntry` fusionne les deux sources
        // dans l'ordre et ignore tout numéro hors ordre ou en double.
        var identificationCount = 0
        SharedCallData.forEachIdentificationEntry(
            reported: SharedCallData.loadReportedNumbers(),
            includeTelemarketingRanges: SharedCallData.includeTelemarketingRanges,
            rangeLimit: SharedCallData.telemarketingRangeCount
        ) { number, label in
            context.addIdentificationEntry(withNextSequentialPhoneNumber: number, label: label)
            identificationCount += 1
        }

        context.completeRequest { _ in
            // Écrit seulement si iOS a accepté le chargement : c'est la preuve que la liste est bien en place.
            let seconds = Int(Date().timeIntervalSince(started).rounded())
            SharedCallData.lastLoadSummary = "\(identificationCount.formatted()) entrées d'identification en \(seconds) s"
        }
    }
}

extension CallDirectoryHandler: CXCallDirectoryExtensionContextDelegate {
    func requestFailed(for extensionContext: CXCallDirectoryExtensionContext, withError error: any Error) {
        // iOS rejette la requête et garde ses anciennes données : le repère de blocage doit les refléter.
        SharedCallData.blockingEntriesLoaded = blockingLoadedBefore
        // Le système signale l'échec à l'app quand l'utilisateur demande le rechargement ; on garde aussi le code
        // exact (liste hors ordre, en double, trop longue, chargement interrompu…) pour l'afficher dans l'app.
        let nsError = error as NSError
        SharedCallData.lastExtensionError = "\(nsError.domain) \(nsError.code)"
    }
}
