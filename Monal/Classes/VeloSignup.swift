//
//  VeloSignup.swift
//  Velo iOS — come VeloSignup della Velo Android pubblica (0.46/0.61):
//   - "Crea un account": chi installa Velo senza conoscere nessuno entra lo stesso. Il telefono risolve lo stesso
//     calcolo anti-robot della pagina di prova di velochat.eu (SHA-256 con N bit iniziali a zero) e il sito risponde
//     con un invito monouso del server pubblico; da li' e' il solito invito: nome utente e password. Della persona
//     non si manda niente. Tutto passa da Tor, come il resto di Velo.
//   - Segnalazione quando si blocca qualcuno del server pubblico: chi segnala resta anonimo, parte solo il nome segnalato.
//

import CryptoKit
import SwiftUI

enum VeloSignup {
    static let site = "https://velochat.eu"
    /// Il server pubblico: solo li' esistono iscrizione e segnalazioni.
    static let publicDomain = "velochat.eu"

    static var isPublicBuild: Bool { kVeloLoginDomain.lowercased() == publicDomain }

    enum Step: Int { case tor = 0, site, check, account }

    struct SiteError: Error { let code: String }

    private static let adjectives = ["blue", "calm", "swift", "brave", "quiet", "lucky", "sunny", "misty",
                                     "bold", "happy", "wild", "gentle", "silver", "golden", "clever", "rapid"]
    private static let animals = ["fox", "owl", "lynx", "otter", "panda", "koala", "falcon", "tiger",
                                  "dolphin", "raven", "wolf", "heron", "badger", "robin", "seal", "hawk"]

    /// Un nome utente che nessuno deve inventare, come "swiftotter4821": si puo' sempre cambiare.
    static func suggestUser() -> String {
        adjectives.randomElement()! + animals.randomElement()! + String(Int.random(in: 1000...9999))
    }

    /// Il piu' piccolo n per cui SHA-256("sfida:n") comincia con `bits` bit a zero.
    static func solve(_ challenge: String, bits: Int) -> UInt64? {
        let prefix = Data((challenge + ":").utf8)
        var n: UInt64 = 0
        while n < 1_000_000_000_000 {
            var data = prefix
            data.append(contentsOf: Array(String(n).utf8))
            if zeroBits(SHA256.hash(data: data)) >= bits { return n }
            n += 1
        }
        return nil
    }

    private static func zeroBits(_ digest: SHA256.Digest) -> Int {
        var n = 0
        for b in digest {
            if b == 0 { n += 8; continue }
            return n + b.leadingZeroBitCount
        }
        return n
    }

    private static func request(_ session: URLSession, _ req: URLRequest) async throws -> (Int, [String: Any]) {
        let (data, response) = try await session.data(for: req)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        return (code, json)
    }

    /// Prende una sfida di quel tipo, la risolve e manda `body` con la risposta. Tutto via Tor.
    static func post(kind: String, path: String, body: [String: String], step: @escaping (Step) -> Void) async throws -> [String: Any] {
        let session = HelperTools.createEphemeralURLSession()
        // Tor parte con l'app: finche' non e' pronto la richiesta fallisce, si riprova per un minuto e mezzo
        var puzzle: [String: Any]?
        let begin = Date()
        while puzzle == nil {
            do {
                var req = URLRequest(url: URL(string: site + "/api/sfida?tipo=" + kind)!)
                req.timeoutInterval = 60
                let (code, json) = try await request(session, req)
                guard code == 200 else { throw SiteError(code: "server") }
                puzzle = json
            } catch let e as SiteError {
                throw e
            } catch {
                if Date().timeIntervalSince(begin) > 90 { throw SiteError(code: "tor") }
                try await Task.sleep(nanoseconds: 3_000_000_000)
            }
            if puzzle == nil { step(.tor) } else { step(.site) }
        }
        guard let challenge = puzzle?["sfida"] as? String, let bits = puzzle?["bit"] as? Int, (1...28).contains(bits) else {
            throw SiteError(code: "server")
        }
        step(.check)
        let nonce = await Task.detached(priority: .userInitiated) { VeloSignup.solve(challenge, bits: bits) }.value
        guard let nonce else { throw SiteError(code: "server") }
        step(.account)
        var payload = body
        payload["sfida"] = challenge
        payload["nonce"] = String(nonce)
        var req = URLRequest(url: URL(string: site + path)!)
        req.httpMethod = "POST"
        req.timeoutInterval = 200
        req.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (code, json) = try await request(session, req)
        guard (200..<300).contains(code) else { throw SiteError(code: json["codice"] as? String ?? "server") }
        return json
    }

    // MARK: segnalazioni

    static let reasons: [(code: String, label: String)] = [
        ("spam", "Spam"), ("molestie", "Molestie"), ("illegale", "Contenuti illegali"), ("altro", "Altro"),
    ]

    /// Si puo' segnalare solo dalla Velo pubblica, un utente dello stesso server dell'account.
    static func canReport(account: String, jid: String) -> Bool {
        let a = HelperTools.splitJid(account), j = HelperTools.splitJid(jid)
        guard isPublicBuild, j["node"] != nil, let ah = a["host"]?.lowercased(), let jh = j["host"]?.lowercased() else { return false }
        return ah == publicDomain && ah == jh
    }

    static func report(jid: String, reason: String, done: @escaping (Bool) -> Void) {
        Task {
            let ok = (try? await VeloSignup.post(kind: "segnala", path: "/api/segnala", body: ["utente": jid, "motivo": reason], step: { _ in })) != nil
            await MainActor.run { done(ok) }
        }
    }
}

/// La finestra di attesa di "Crea un account": dice a che passo e' e conta i secondi (nessuno pensa che sia bloccata).
struct VeloSignupView: View {
    let close: () -> Void
    @State private var step: VeloSignup.Step = .tor
    @State private var seconds = 0
    @State private var problem: String?
    @State private var problemTitle = ""
    @State private var invite: VeloInvite?
    @State private var attempt = 0
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var stepText: String {
        switch step {
            case .tor: return "Collegamento a Tor"
            case .site: return "Contatto il sito di Velo"
            case .check: return "Controllo anti-robot"
            case .account: return "Preparo il tuo account"
        }
    }

    var body: some View {
        Group {
            if let invite {
                VeloInviteJoin(invite: invite, suggest: true, close: { _ in close() })
            } else if let problem {
                VStack(spacing: 16) {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundColor(.orange)
                    Text(problemTitle).font(.headline)
                    Text(problem).multilineTextAlignment(.center)
                    Button("Riprova") { self.problem = nil; attempt += 1 }.buttonStyle(.borderedProminent)
                    Button("Annulla") { close() }
                }
                .padding(24)
            } else {
                VStack(spacing: 18) {
                    ProgressView()
                    Text("Passo \(step.rawValue + 1) di 4: \(stepText)")
                    Text(seconds < 60 ? "\(seconds) secondi" : "\(seconds) secondi: con Tor può volerci qualche minuto")
                        .font(.footnote).foregroundColor(.secondary)
                    Button("Annulla") { close() }
                }
                .padding(24)
                .onReceive(ticker) { _ in seconds += 1 }
            }
        }
        .navigationTitle("Crea un account")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: attempt) { await run() }
    }

    private func run() async {
        seconds = 0
        step = .tor
        do {
            let answer = try await VeloSignup.post(kind: "iscrizione", path: "/api/iscrizione", body: [:]) { s in
                Task { @MainActor in step = s }
            }
            guard let text = answer["invito"] as? String, text.hasPrefix("velo:invite?"),
                  let parsed = VeloInvite.parse(text), parsed.token != nil,
                  parsed.domain.lowercased() == VeloSignup.publicDomain else {
                throw VeloSignup.SiteError(code: "server")
            }
            invite = parsed
        } catch let e as VeloSignup.SiteError {
            switch e.code {
                case "limite":
                    problemTitle = "Troppe iscrizioni oggi"
                    problem = "Oggi il server ha già accolto tutte le iscrizioni che poteva. Riprova domani, oppure chiedi un invito a chi usa già Velo."
                case "tor":
                    problemTitle = "Tor non si collega"
                    problem = "Questa rete sembra bloccare Tor. Prova con un'altra connessione (dati mobili o un altro Wi-Fi) e riprova."
                default:
                    problemTitle = "Iscrizione non riuscita"
                    problem = "Il sito di Velo non ha risposto come doveva. Riprova tra poco."
            }
        } catch {
            problemTitle = "Iscrizione non riuscita"
            problem = "Il sito di Velo non ha risposto. Riprova tra poco."
        }
    }
}

@objc final class VeloSignupFlow: NSObject {
    @objc static func start(from base: UIViewController?) {
        guard let presenter = VeloInviteFlow.topController(base ?? VeloInviteFlow.rootController()) else { return }
        let host = UIHostingController(rootView: AnyView(EmptyView()))
        host.rootView = AnyView(NavigationStack { VeloSignupView(close: { [weak host] in
            host?.dismiss(animated: true) {
                //entrato: chiudo anche il benvenuto, se c'era
                if DataLayer.sharedInstance().enabledAccountCnts().intValue > 0 { VeloInviteFlow.rootController()?.dismiss(animated: true) }
            }
        }) })
        host.isModalInPresentation = true
        presenter.present(host, animated: true)
    }
}
