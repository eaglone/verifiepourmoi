import Foundation
import Observation
import StoreKit

/// Achat unique « Retirer les publicités » (StoreKit 2, non consommable).
/// L'état est revérifié auprès de l'App Store à chaque lancement ; la valeur mémorisée
/// ne sert qu'à éviter d'afficher une publicité pendant ce court délai.
@MainActor
@Observable
final class PurchaseStore {
    static let shared = PurchaseStore()

    /// Identifiant du produit à créer dans App Store Connect (prix : 2,99 €).
    nonisolated static let productID = "com.prepavolsolutions.VerifiePourMoi.removeads"
    private nonisolated static let cacheKey = "adFreeUnlocked"

    private(set) var isAdFree: Bool
    private(set) var product: Product?
    private(set) var isWorking = false
    /// Message à afficher à l'utilisateur après un achat ou une restauration.
    var message: String?

    private let defaults: UserDefaults
    private var updatesTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.isAdFree = defaults.bool(forKey: Self.cacheKey)
    }

    /// À appeler une seule fois au lancement : écoute les transactions (achat sur un autre appareil,
    /// remboursement…) et revérifie les droits.
    func start() {
        guard updatesTask == nil else { return }
        updatesTask = Task { [weak self] in
            for await update in Transaction.updates {
                await self?.handle(update)
            }
        }
        Task { await refresh() }
    }

    /// Charge le produit (prix localisé) et relit les droits de l'utilisateur.
    func refresh() async {
        if product == nil {
            product = try? await Product.products(for: [Self.productID]).first
        }
        var unlocked = false
        for await entitlement in Transaction.currentEntitlements {
            if case .verified(let transaction) = entitlement,
               transaction.productID == Self.productID,
               transaction.revocationDate == nil {
                unlocked = true
            }
        }
        setAdFree(unlocked)
    }

    func purchase() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        message = nil
        if product == nil { product = try? await Product.products(for: [Self.productID]).first }
        guard let product else {
            message = "L’achat n’est pas disponible pour le moment. Vérifiez votre connexion et réessayez."
            return
        }
        do {
            switch try await product.purchase() {
            case .success(let verification):
                await handle(verification)
                if isAdFree { message = "Merci ! Les publicités sont retirées." }
            case .pending:
                message = "Achat en attente d’approbation."
            case .userCancelled:
                break
            @unknown default:
                break
            }
        } catch {
            // Pas d'affirmation sur le débit : l'erreur peut survenir après le paiement.
            message = "L’achat n’a pas pu aboutir. Si vous avez été débité, utilisez « Restaurer mon achat »."
        }
    }

    /// Obligatoire pour l'App Store : permet de retrouver un achat déjà effectué.
    func restore() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        message = nil
        do {
            try await AppStore.sync()
            await refresh()
            message = isAdFree ? "Achat restauré. Les publicités sont retirées." : "Aucun achat à restaurer pour ce compte."
        } catch {
            message = "La restauration n’a pas pu aboutir. Réessayez."
        }
    }

    private func handle(_ result: VerificationResult<Transaction>) async {
        guard case .verified(let transaction) = result else { return }
        if transaction.productID == Self.productID {
            setAdFree(transaction.revocationDate == nil)
        }
        await transaction.finish()
    }

    private func setAdFree(_ value: Bool) {
        isAdFree = value
        defaults.set(value, forKey: Self.cacheKey)
    }
}
