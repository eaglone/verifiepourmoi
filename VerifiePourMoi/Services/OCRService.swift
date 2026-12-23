import CryptoKit
import Foundation
import ImageIO
import Vision

nonisolated enum OCRError: LocalizedError {
    case unreadableImage
    case noText
    case failed

    var errorDescription: String? {
        switch self {
        case .unreadableImage: "La capture d’écran ne peut pas être ouverte."
        case .noText: "Aucun texte lisible n’a été trouvé dans cette image."
        case .failed: "La lecture de l’image a échoué. Réessayez avec une autre capture."
        }
    }
}

/// Résultat structuré d'une lecture d'image.
nonisolated struct OCRResult: Sendable, Equatable {
    let text: String
    /// Confiance moyenne de la reconnaissance (0…1), pondérée par la longueur des lignes.
    let confidence: Double
    let lineCount: Int
    /// Contenus des codes QR détectés dans l'image (bornés). Un QR code peut cacher un lien invisible dans le texte.
    var qrPayloads: [String] = []
}

/// Lecture de texte hors du MainActor.
/// - L'image est décodée directement à la bonne taille et orientée (ImageIO), sans passer par UIImage ni CIImage.
/// - Deux demandes identiques simultanées partagent la même lecture.
/// - L'annulation de la tâche appelante annule la requête Vision.
/// - Aucune image n'est conservée une fois la lecture terminée.
actor OCRService {
    /// Dimension maximale (en pixels) du grand côté avant lecture.
    nonisolated static let maxDimension = 2048

    private var inFlight: [String: Task<OCRResult, any Error>] = [:]

    func recognizeText(in data: Data) async throws -> OCRResult {
        let key = Self.fingerprint(of: data)
        if let existing = inFlight[key] {
            return try await Self.wait(for: existing)
        }
        let task = Task { try await Self.process(data) }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        return try await Self.wait(for: task)
    }

    private nonisolated static func wait(for task: Task<OCRResult, any Error>) async throws -> OCRResult {
        try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    /// Empreinte de l'image (CryptoKit, framework Apple) : sert uniquement à repérer une demande identique.
    private nonisolated static func fingerprint(of data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Traitement (hors acteur)

    @concurrent private static func process(_ data: Data) async throws -> OCRResult {
        let (image, orientation) = try Perf.measure("preparation image") { try prepareImage(data) }
        try Task.checkCancellation()
        return try await Perf.measure("ocr") { try await recognize(image, orientation: orientation) }
    }

    /// Décode l'image à une taille raisonnable en corrigeant son orientation.
    /// Proportions conservées. Retourne l'orientation à fournir à Vision (`.up` si déjà appliquée).
    nonisolated static func prepareImage(_ data: Data) throws -> (CGImage, CGImagePropertyOrientation) {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, sourceOptions) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0
        else { throw OCRError.unreadableImage }

        if max(width, height) > maxDimension {
            // Réduction + orientation en une seule étape, sans décoder l'image à sa taille d'origine.
            let thumbnailOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxDimension
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary) else {
                throw OCRError.unreadableImage
            }
            return (image, .up)
        }

        guard let image = CGImageSourceCreateImageAtIndex(source, 0, sourceOptions) else {
            throw OCRError.unreadableImage
        }
        let rawOrientation = (properties[kCGImagePropertyOrientation] as? UInt32) ?? 1
        return (image, CGImagePropertyOrientation(rawValue: rawOrientation) ?? .up)
    }

    private final class RequestBox: @unchecked Sendable {
        let request = VNRecognizeTextRequest()
        let barcodes: VNDetectBarcodesRequest = {
            let request = VNDetectBarcodesRequest()
            request.symbologies = [.qr, .microQR]
            return request
        }()
    }

    private static let urlLike = CompiledRegex(#"https?://|www\."#, options: [.caseInsensitive])

    private nonisolated static func recognize(_ image: CGImage, orientation: CGImagePropertyOrientation) async throws -> OCRResult {
        let box = RequestBox()
        let request = box.request
        request.recognitionLevel = .accurate
        // La correction linguistique améliore les mots courants mais peut déformer une adresse :
        // on la garde, et on préfère ci-dessous la variante qui ressemble à un lien quand il y en a une.
        request.usesLanguageCorrection = true
        if let supported = try? request.supportedRecognitionLanguages() {
            let usable = ["fr-FR", "en-US"].filter(supported.contains)
            if !usable.isEmpty { request.recognitionLanguages = usable }
        }

        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let handler = VNImageRequestHandler(cgImage: image, orientation: orientation, options: [:])
            do {
                try handler.perform([request, box.barcodes])
            } catch {
                if Task.isCancelled { throw CancellationError() }
                throw OCRError.failed
            }
        } onCancel: {
            box.request.cancel()
        }
        try Task.checkCancellation()

        var lines: [String] = []
        var weightedConfidence = 0.0
        var totalLength = 0
        for observation in request.results ?? [] {
            let candidates = observation.topCandidates(3)
            guard let first = candidates.first else { continue }
            let range: (String) -> NSRange = { NSRange(location: 0, length: ($0 as NSString).length) }
            let chosen = urlLike.isMatch(in: first.string, range: range(first.string))
                ? first
                : (candidates.first { urlLike.isMatch(in: $0.string, range: range($0.string)) } ?? first)
            lines.append(chosen.string)
            weightedConfidence += Double(chosen.confidence) * Double(chosen.string.count)
            totalLength += chosen.string.count
        }
        // Contenus QR : dédoublonnés, bornés en nombre et en taille.
        var qr: [String] = []
        for observation in box.barcodes.results ?? [] {
            guard let payload = observation.payloadStringValue, !payload.isEmpty, payload.utf16.count <= 2048,
                  !qr.contains(payload), qr.count < 5 else { continue }
            qr.append(payload)
        }
        guard (!lines.isEmpty && totalLength > 0) || !qr.isEmpty else { throw OCRError.noText }
        let confidence = totalLength > 0 ? weightedConfidence / Double(totalLength) : 1
        return OCRResult(text: lines.joined(separator: "\n"), confidence: confidence, lineCount: lines.count, qrPayloads: qr)
    }
}
