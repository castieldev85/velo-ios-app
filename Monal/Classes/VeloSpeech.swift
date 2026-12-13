//
//  VeloSpeech.swift
//  Velo iOS — dettatura e trascrizione dei messaggi vocali TUTTE SUL TELEFONO, come la Velo Android
//  (VeloDictation / VeloTranscriber, 0.49/0.52). Sulla Android lavora Vosk; qui il riconoscimento di iOS con
//  requiresOnDeviceRecognition: se la lingua non e' disponibile sul telefono si rifiuta, MAI si manda l'audio
//  ai server di Apple. La lingua e' quella dell'app (it/en/es/fr), come "Uguale all'app" della Android.
//  La trascrizione non si salva: si mostra quando la si chiede e sparisce con la finestra.
//

import AVFoundation
import Speech
import SwiftUI

enum VeloSpeech {
    /// La lingua del riconoscimento: quella del telefono se Velo la parla, altrimenti l'inglese (VeloSpeechLang).
    static var locale: Locale {
        let code = Locale.preferredLanguages.first.map { String($0.prefix(2)) } ?? "en"
        switch code {
            case "it": return Locale(identifier: "it-IT")
            case "es": return Locale(identifier: "es-ES")
            case "fr": return Locale(identifier: "fr-FR")
            default: return Locale(identifier: "en-US")
        }
    }

    enum Failure: Error {
        case notAllowed, notOnDevice, failed(String)

        var text: String {
            switch self {
                case .notAllowed: return "Velo non ha il permesso di riconoscere la voce. Puoi darlo in Impostazioni di iPhone → Velo."
                case .notOnDevice: return "Il riconoscimento vocale sul telefono non è disponibile per questa lingua. Velo non manda la tua voce fuori dal telefono: attiva la dettatura di iPhone per la lingua (Impostazioni → Generali → Tastiera → Dettatura) e riprova."
                case .failed(let why): return "Non sono riuscita a capire l'audio (\(why))."
            }
        }
    }

    static func authorize(_ done: @escaping (Bool) -> Void) {
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async { done(status == .authorized) }
        }
    }

    /// Un riconoscitore che lavora solo sul telefono, o nil.
    static func onDeviceRecognizer() -> SFSpeechRecognizer? {
        guard let r = SFSpeechRecognizer(locale: locale), r.supportsOnDeviceRecognition else { return nil }
        return r
    }

    /// Trascrive un file audio (un messaggio vocale), tutto sul telefono.
    static func transcribe(file: URL, done: @escaping (Swift.Result<String, Failure>) -> Void) {
        authorize { ok in
            guard ok else { return done(.failure(.notAllowed)) }
            guard let recognizer = onDeviceRecognizer() else { return done(.failure(.notOnDevice)) }
            let request = SFSpeechURLRecognitionRequest(url: file)
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = false
            var finished = false
            recognizer.recognitionTask(with: request) { result, error in
                if finished { return }
                if let result, result.isFinal {
                    finished = true
                    DispatchQueue.main.async { done(.success(result.bestTranscription.formattedString)) }
                } else if let error {
                    finished = true
                    DispatchQueue.main.async { done(.failure(.failed(error.localizedDescription))) }
                }
            }
        }
    }
}

/// Dettatura dal microfono: il testo compare mentre si parla, si puo' correggere e poi mandare.
final class VeloDictationModel: ObservableObject {
    @Published var text = ""
    @Published var listening = false
    @Published var problem: String?
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?

    func start() {
        VeloSpeech.authorize { ok in
            guard ok else { self.problem = VeloSpeech.Failure.notAllowed.text; return }
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                DispatchQueue.main.async {
                    guard granted else { self.problem = "Velo non ha il permesso di usare il microfono."; return }
                    self.begin()
                }
            }
        }
    }

    private func begin() {
        guard let recognizer = VeloSpeech.onDeviceRecognizer() else {
            problem = VeloSpeech.Failure.notOnDevice.text
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = true
            self.request = request
            let prefix = text.isEmpty ? "" : text + " "
            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                guard let self else { return }
                if let result {
                    DispatchQueue.main.async { self.text = prefix + result.bestTranscription.formattedString }
                }
                if error != nil || (result?.isFinal ?? false) {
                    DispatchQueue.main.async { self.stop() }
                }
            }
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            input.removeTap(onBus: 0)
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
                self?.request?.append(buffer)
            }
            engine.prepare()
            try engine.start()
            listening = true
        } catch {
            problem = VeloSpeech.Failure.failed(error.localizedDescription).text
            stop()
        }
    }

    func stop() {
        if engine.isRunning {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
        }
        request?.endAudio()
        request = nil
        task?.finish()
        task = nil
        listening = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

struct VeloDictationSheet: View {
    let send: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = VeloDictationModel()

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                TextEditor(text: $model.text)
                    .frame(minHeight: 140)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.secondary.opacity(0.3)))
                if let problem = model.problem {
                    Text(problem).font(.footnote).foregroundColor(.red)
                }
                Button {
                    model.listening ? model.stop() : model.start()
                } label: {
                    Label(model.listening ? "Ferma" : "Parla", systemImage: model.listening ? "stop.circle.fill" : "mic.circle.fill")
                        .font(.title3)
                }
                .buttonStyle(.borderedProminent)
                .tint(model.listening ? .red : .accentColor)
                Text("La voce resta sul telefono: niente audio esce da Velo.").font(.caption).foregroundColor(.secondary)
                Spacer()
            }
            .padding()
            .navigationTitle("Dettatura")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { model.stop(); dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Invia") {
                        model.stop()
                        let text = model.text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !text.isEmpty { send(text) }
                        dismiss()
                    }
                    .disabled(model.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .onAppear { model.start() }
        .onDisappear { model.stop() }
    }
}

struct VeloTranscriptItem: Identifiable {
    let id = UUID()
    let file: URL
}

struct VeloTranscriptSheet: View {
    let item: VeloTranscriptItem
    @Environment(\.dismiss) private var dismiss
    @State private var text: String?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let text {
                        Text(text.isEmpty ? "(nessuna parola riconosciuta)" : text).textSelection(.enabled)
                    } else if let problem {
                        Text(problem).foregroundColor(.red)
                    } else {
                        ProgressView("Trascrivo sul telefono…")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .navigationTitle("Trascrizione")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } } }
        }
        .onAppear {
            VeloSpeech.transcribe(file: item.file) { result in
                switch result {
                    case .success(let t): text = t
                    case .failure(let f): problem = f.text
                }
            }
        }
    }
}
