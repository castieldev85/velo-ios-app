//
//  VeloTranslate.swift
//  Velo iOS — traduzione dei messaggi sul telefono, come VeloTranslate della Android (lì Bergamot, offline).
//  Qui il framework Translation di Apple (iOS 18): il testo viene tradotto sul telefono con i modelli di lingua
//  scaricati una volta da iOS; il messaggio non va a nessun server di traduzione. La lingua di arrivo e' quella
//  dell'app, la lingua di partenza la riconosce iOS.
//

import SwiftUI
#if canImport(Translation)
import Translation
#endif

struct VeloTranslateItem: Identifiable {
    let id = UUID()
    let text: String
}

struct VeloTranslateSheet: View {
    let item: VeloTranslateItem
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if #available(iOS 18.0, *) {
                    VeloTranslateBody(text: item.text)
                } else {
                    Text("La traduzione sul telefono richiede iOS 18 o successivo.")
                        .foregroundColor(.secondary)
                        .padding()
                }
            }
            .navigationTitle("Traduzione")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } } }
        }
    }
}

@available(iOS 18.0, *)
private struct VeloTranslateBody: View {
    let text: String
    @State private var translated: String?
    @State private var problem: String?
    @State private var configuration: TranslationSession.Configuration?

    private static var target: Locale.Language {
        let code = Locale.preferredLanguages.first.map { String($0.prefix(2)) } ?? "it"
        return Locale.Language(identifier: ["it", "en", "es", "fr"].contains(code) ? code : "en")
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(text).foregroundColor(.secondary)
                Divider()
                if let translated {
                    Text(translated).textSelection(.enabled)
                } else if let problem {
                    Text(problem).foregroundColor(.red)
                } else {
                    ProgressView("Traduco sul telefono…")
                }
                Text("La traduzione avviene sul telefono: il messaggio non va a nessun servizio di traduzione.")
                    .font(.caption).foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .onAppear {
            configuration = TranslationSession.Configuration(source: nil, target: Self.target)
        }
        .translationTask(configuration) { session in
            do {
                let response = try await session.translate(text)
                await MainActor.run { translated = response.targetText }
            } catch {
                await MainActor.run {
                    problem = "Non riesco a tradurre questo messaggio (\(error.localizedDescription)). Se iOS chiede di scaricare la lingua, accetta: poi la traduzione funziona anche senza rete."
                }
            }
        }
    }
}
