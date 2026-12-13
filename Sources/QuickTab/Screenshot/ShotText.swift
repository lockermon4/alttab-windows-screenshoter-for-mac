import AppKit
import SwiftUI
import Translation
import Vision

enum ShotText {
    struct Line {
        let text: String
        let box: CGRect
    }

    static func lines(in image: CGImage) throws -> [Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["ru-RU", "en-US"]
        request.automaticallyDetectsLanguage = true
        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
        } catch {
            // Some Macs fail to compile the accelerated recognition model.
            request.recognitionLevel = .fast
            request.automaticallyDetectsLanguage = false
            request.recognitionLanguages = ["en-US"]
            try VNImageRequestHandler(cgImage: image).perform([request])
        }
        return (request.results ?? []).compactMap { observation in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            return Line(text: text, box: observation.boundingBox)
        }
    }

    static func read(_ image: CGImage, completion: @escaping ([Line]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let lines = try lines(in: image)
                DispatchQueue.main.async { completion(lines) }
            } catch {
                DispatchQueue.main.async {
                    completion([])
                    Toast.show(NSLocalizedString("Couldn't recognize text", comment: ""))
                }
            }
        }
    }

    // Cover the complete OCR line so an approximate character box cannot expose digits.
    static func sensitive(_ text: String) -> Bool {
        let patterns = [
            #"[\w.+-]+\s*@\s*[\w.-]+\s*\.\s*[\p{L}]{2,}"#,
            #"(?<!\d)\+?\d(?:[ \u00a0().–-]*\d){9,18}(?!\d)"#,
            #"(?i)\b(?:пароль|password|passcode|cvv|cvc|код подтверждения|verification code|api[_ -]?key)\b\s*[:=–-]?\s*\S+"#
        ]
        return patterns.contains { text.range(of: $0, options: .regularExpression) != nil }
    }
}

@available(macOS 14.4, *)
struct TranslateShot: View {
    let source: () -> CGImage?
    @State private var text = ""
    @State private var reading = false
    @State private var presented = false

    var body: some View {
        Button(reading ? "…" : NSLocalizedString("Translate", comment: "")) {
            guard let image = source() else { return }
            reading = true
            ShotText.read(image) { lines in
                reading = false
                text = lines.map(\.text).joined(separator: "\n")
                if text.isEmpty { Toast.show(NSLocalizedString("No text found", comment: "")) }
                else { presented = true }
            }
        }
        .disabled(reading)
        .translationPresentation(isPresented: $presented, text: text)
    }
}
