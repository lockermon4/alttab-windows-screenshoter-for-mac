import AppKit
import SwiftUI
import Translation
import NaturalLanguage
import Vision

enum ShotText {
    struct Word: Codable {
        let text: String
        let box: CGRect
    }

    struct Line: Codable {
        let text: String
        let box: CGRect
        var words: [Word] = []
    }

    static func lines(in image: CGImage, multilingual: Bool = false, includeWords: Bool = false) throws -> [Line] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        let priority = ["ru-RU", "en-US"]
        let extra = multilingual ? (try? request.supportedRecognitionLanguages()) ?? [] : []
        request.recognitionLanguages = priority + extra.filter { !priority.contains($0) }
        request.automaticallyDetectsLanguage = true
        do {
            try VNImageRequestHandler(cgImage: image).perform([request])
        } catch {
            if multilingual {
                // A failed Vision model can remain unusable for the life of this process.
                if CommandLine.arguments.last != workerFlag { return try retryTranslationOCR(image, includeWords: includeWords) }
                request.recognitionLanguages = priority
            } else {
                request.recognitionLevel = .fast
                request.automaticallyDetectsLanguage = false
                request.recognitionLanguages = ["en-US"]
            }
            try VNImageRequestHandler(cgImage: image).perform([request])
        }
        return (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let text = candidate.string
            var line = Line(text: text, box: observation.boundingBox)
            if includeWords {
                for part in text.split(whereSeparator: { $0.isWhitespace }) {
                    let range = part.startIndex..<part.endIndex
                    guard let box = try? candidate.boundingBox(for: range)?.boundingBox, !box.isEmpty else {
                        line.words = [Word(text: text, box: line.box)]
                        break
                    }
                    line.words.append(Word(text: String(part), box: box))
                }
            }
            return line
        }
    }

    static let workerFlag = "--quicktab-translation-ocr"

    static func runWorker() throws {
        let data = FileHandle.standardInput.readDataToEndOfFile()
        guard let image = NSBitmapImageRep(data: data)?.cgImage else { throw CocoaError(.fileReadCorruptFile) }
        let result = try lines(in: image, multilingual: true, includeWords: CommandLine.arguments.contains("--words"))
        try FileHandle.standardOutput.write(contentsOf: JSONEncoder().encode(result))
    }

    private static func retryTranslationOCR(_ image: CGImage, includeWords: Bool) throws -> [Line] {
        guard let png = ScreenshotController.pngData(image, scale: 1) else { throw CocoaError(.fileWriteUnknown) }
        let child = Process()
        child.executableURL = Bundle.main.executableURL
        child.arguments = includeWords ? ["--words", workerFlag] : [workerFlag]
        let input = Pipe(), output = Pipe()
        child.standardInput = input
        child.standardOutput = output
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        try input.fileHandleForWriting.write(contentsOf: png)
        try input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        child.waitUntilExit()
        guard child.terminationStatus == 0 else { throw CocoaError(.fileReadUnknown) }
        return try JSONDecoder().decode([Line].self, from: data)
    }

    static func read(_ image: CGImage, multilingual: Bool = false, includeWords: Bool = false, completion: @escaping ([Line]) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let lines = try lines(in: image, multilingual: multilingual, includeWords: includeWords)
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
        if #available(macOS 15, *) {
            trigger.popover(isPresented: $presented) { TranslationPanel(text: text) }
        } else {
            trigger.translationPresentation(isPresented: $presented, text: text)
        }
    }

    private var trigger: some View {
        Button(reading ? "…" : NSLocalizedString("Translate", comment: "")) {
            guard let image = source() else { return }
            reading = true
            ShotText.read(image, multilingual: true) { lines in
                reading = false
                text = lines.map(\.text).joined(separator: "\n")
                if text.isEmpty { Toast.show(NSLocalizedString("No text found", comment: "")) }
                else { presented = true }
            }
        }
        .disabled(reading)
    }
}

@available(macOS 15, *)
private struct TranslationPanel: View {
    let text: String
    @AppStorage("translationTarget") private var preferred = ""
    @State private var languages: [Locale.Language] = []
    @State private var target: Locale.Language?
    @State private var loading = true

    static func name(_ language: Locale.Language) -> String {
        let id = language.minimalIdentifier
        return Locale.current.localizedString(forIdentifier: id) ?? id
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let target {
                Picker(NSLocalizedString("Translate to", comment: ""), selection: Binding(
                    get: { target }, set: { language in
                        preferred = language.minimalIdentifier
                        self.target = language
                    })) {
                    ForEach(languages, id: \.self) { language in
                        Text(Self.name(language)).tag(language)
                    }
                }
                TranslationResult(text: text, target: target).id(target)
            } else if loading {
                ProgressView()
            } else {
                Text(NSLocalizedString("Translation unavailable", comment: ""))
            }
        }
        .padding(16)
        .frame(width: 380)
        .task {
            let supported = await LanguageAvailability().supportedLanguages
            languages = supported.sorted { Self.name($0).localizedStandardCompare(Self.name($1)) == .orderedAscending }
            let source = NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue
            let local = Locale.current.language.languageCode?.identifier ?? "en"
            let fallback = source == "en" ? "ru" : "en"
            let choices = [preferred, local, fallback]
            target = choices.compactMap { id in
                languages.first { $0.minimalIdentifier == id && $0.languageCode?.identifier != source }
            }.first ?? languages.first
            loading = false
        }
    }
}

@available(macOS 15, *)
private struct TranslationResult: View {
    let text: String
    let target: Locale.Language
    @State private var response: TranslationSession.Response?
    @State private var failed = false
    @State private var configuration: TranslationSession.Configuration?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let response {
                Text(TranslationPanel.name(response.sourceLanguage) + " → " + TranslationPanel.name(response.targetLanguage))
                    .foregroundStyle(.secondary)
                ScrollView {
                    Text(response.targetText).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: 180)
                Button(NSLocalizedString("Copy", comment: "")) {
                    Clipboard.copy(response.targetText)
                }
            } else if failed {
                Text(NSLocalizedString("Translation unavailable", comment: ""))
                Button(NSLocalizedString("Try again", comment: "")) {
                    failed = false
                    configuration?.invalidate()
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .onAppear { configuration = .init(source: nil, target: target) }
        .translationTask(configuration) { session in
            do {
                response = try await session.translate(text)
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
    }
}
