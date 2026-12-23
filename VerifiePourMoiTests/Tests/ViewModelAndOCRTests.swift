import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import UIKit
@testable import VerifiePourMoi

actor CallCounter {
    private(set) var value = 0
    func increment() { value += 1 }
}

/// Analyseur lent pour tester les états, les doubles appuis et l'annulation.
struct SlowAnalyzer: RiskAnalysisService {
    let counter: CallCounter
    @concurrent func analyze(_ text: String, inputType: InputType) async throws -> AnalysisResult {
        await counter.increment()
        try await Task.sleep(for: .milliseconds(300))
        return AnalysisResult(inputType: inputType, text: text, score: 0, signals: [], actions: [])
    }
}

@MainActor
struct AnalysisViewModelTests {
    @Test func successfulAnalysisReachesSuccessState() async {
        let viewModel = AnalysisViewModel(analyzer: SlowAnalyzer(counter: CallCounter()), ocr: OCRService())
        viewModel.text = "Urgent, répondez sans délai."
        #expect(viewModel.canAnalyze)
        let result = await viewModel.analyze()
        #expect(result != nil)
        #expect(viewModel.result != nil)
        #expect(!viewModel.isProcessing)
    }

    @Test func inputTypeDetectionRequiresAWholeHttpLink() {
        #expect(AnalysisViewModel.detectInputType(of: "https://bit.ly/abc123") == .url)
        #expect(AnalysisViewModel.detectInputType(of: "HTTPS://Exemple.fr/chemin") == .url)
        #expect(AnalysisViewModel.detectInputType(of: "http://192.168.10.5/login") == .url)
        #expect(AnalysisViewModel.detectInputType(of: "httpbin est un outil") == .message)
        #expect(AnalysisViewModel.detectInputType(of: "https://exemple.fr cliquez vite") == .message)
        #expect(AnalysisViewModel.detectInputType(of: "http") == .message)
        #expect(AnalysisViewModel.detectInputType(of: "ftp://exemple.fr") == .message)
        #expect(AnalysisViewModel.detectInputType(of: "Urgent, répondez sans délai.") == .message)
    }

    @Test func emptyTextCannotBeAnalyzed() async {
        let viewModel = AnalysisViewModel(analyzer: SlowAnalyzer(counter: CallCounter()), ocr: OCRService())
        viewModel.text = "  \n "
        #expect(!viewModel.canAnalyze)
        #expect(await viewModel.analyze() == nil)
    }

    @Test func doublePressStartsOnlyOneAnalysis() async {
        let counter = CallCounter()
        let viewModel = AnalysisViewModel(analyzer: SlowAnalyzer(counter: counter), ocr: OCRService())
        viewModel.text = "bonjour"
        async let first = viewModel.analyze()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(viewModel.isProcessing)
        let second = await viewModel.analyze()
        #expect(second == nil)
        #expect(await first != nil)
        #expect(await counter.value == 1)
    }

    @Test func cancelDuringAnalysisReturnsToIdle() async {
        let viewModel = AnalysisViewModel(analyzer: SlowAnalyzer(counter: CallCounter()), ocr: OCRService())
        viewModel.text = "bonjour"
        async let outcome = viewModel.analyze()
        try? await Task.sleep(for: .milliseconds(50))
        viewModel.cancelCurrent()
        #expect(await outcome == nil)
        #expect(!viewModel.isProcessing)
        #expect(viewModel.result == nil)
    }
}

struct OCRImagePreparationTests {
    /// Image PNG synthétique de dimensions et d'orientation données.
    private func makeImageData(width: Int, height: Int, orientation: UInt32? = nil) throws -> Data {
        let space = CGColorSpaceCreateDeviceRGB()
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        let output = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil))
        var properties: [CFString: Any] = [:]
        if let orientation { properties[kCGImagePropertyOrientation] = orientation }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return output as Data
    }

    @Test func largeImageIsDownscaledKeepingProportions() throws {
        let data = try makeImageData(width: 4000, height: 1000)
        let (image, orientation) = try OCRService.prepareImage(data)
        #expect(max(image.width, image.height) == OCRService.maxDimension)
        #expect(abs(Double(image.width) / Double(image.height) - 4.0) < 0.05)
        #expect(orientation == .up)
    }

    @Test func smallImageIsNotResized() throws {
        let data = try makeImageData(width: 800, height: 600)
        let (image, _) = try OCRService.prepareImage(data)
        #expect(image.width == 800 && image.height == 600)
    }

    @Test func orientationIsAppliedWhenDownscaling() throws {
        // Orientation 6 : l'image doit être tournée, donc devenir plus haute que large.
        let data = try makeImageData(width: 3000, height: 1000, orientation: 6)
        let (image, orientation) = try OCRService.prepareImage(data)
        #expect(image.height > image.width)
        #expect(orientation == .up)
    }

    @Test func orientationIsPassedToVisionForSmallImages() throws {
        let data = try makeImageData(width: 1000, height: 500, orientation: 6)
        let (_, orientation) = try OCRService.prepareImage(data)
        #expect(orientation == .right)
    }

    @Test func unreadableDataThrows() {
        #expect(throws: OCRError.self) { try OCRService.prepareImage(Data([1, 2, 3, 4])) }
    }

    @Test func recognizesGeneratedText() async throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 200))
        let image = renderer.image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 900, height: 200))
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 64, weight: .bold), .foregroundColor: UIColor.black]
            "Colis bloqué urgent".draw(at: CGPoint(x: 30, y: 60), withAttributes: attributes)
        }
        let data = try #require(image.pngData())
        let result = try await OCRService().recognizeText(in: data)
        #expect(result.text.localizedCaseInsensitiveContains("colis"))
        #expect(result.confidence > 0 && result.confidence <= 1)
    }
}
