import Foundation
import CallKit

/// Annuaire d'appels de « Vérifie pour moi ».
/// - « Fraude signalée » : numéros vérifiés par le serveur, fournis par l'app (jamais lus dans vos contacts ni vos appels).
/// - « Démarchage commercial » : tranches de numéros réservées au démarchage par l'Arcep (réglage de l'app).
/// Rien n'est envoyé hors de l'appareil.
final class CallDirectoryHandler: CXCallDirectoryProvider {
    override func beginRequest(with context: CXCallDirectoryExtensionContext) {
        context.delegate = self

        // Les données sont reconstruites en entier à chaque chargement : on repart de zéro même en mode incrémental.
        if context.isIncremental {
            context.removeAllIdentificationEntries()
        }

        let reported = SharedCallData.loadReportedNumbers()   // triés, sans doublon
        var next = 0                                           // prochain numéro signalé à émettre

        func emitReported(whileBelow limit: Int64) {
            while next < reported.count, reported[next] < limit {
                context.addIdentificationEntry(withNextSequentialPhoneNumber: reported[next], label: SharedCallData.reportedLabel)
                next += 1
            }
        }

        // CallKit exige des numéros strictement croissants : on fusionne les deux sources dans l'ordre.
        // Aucune liste n'est construite en mémoire : les entrées sont envoyées une par une.
        if SharedCallData.includeTelemarketingRanges {
            for range in TelemarketingRanges.internationalRanges {
                emitReported(whileBelow: range.lowerBound)
                for number in range {
                    if next < reported.count, reported[next] == number {
                        // Un numéro signalé dans une tranche de démarchage garde le libellé le plus grave.
                        context.addIdentificationEntry(withNextSequentialPhoneNumber: number, label: SharedCallData.reportedLabel)
                        next += 1
                    } else {
                        context.addIdentificationEntry(withNextSequentialPhoneNumber: number, label: TelemarketingRanges.label)
                    }
                }
            }
        }
        emitReported(whileBelow: Int64.max)

        context.completeRequest()
    }
}

extension CallDirectoryHandler: CXCallDirectoryExtensionContextDelegate {
    func requestFailed(for extensionContext: CXCallDirectoryExtensionContext, withError error: any Error) {
        // Rien à faire ici : le système signale l'échec à l'app, qui l'affiche
        // quand l'utilisateur demande le rechargement (liste trop longue, chargement interrompu…).
    }
}
