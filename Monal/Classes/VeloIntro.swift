//
//  VeloIntro.swift
//  Velo iOS — come la Velo Android:
//   - VeloIntro (0.55/0.56): la prima volta che si apre la lista chat con un account, tre schede spiegano le basi;
//     "Salta" le chiude per sempre, non tornano piu';
//   - VeloCallWarning: audio e video delle chiamate vanno al relay TURN del server FUORI da Tor; lo si dice prima
//     di ogni chiamata in uscita, finche' non si tocca "Non chiedere piu'".
//

import SwiftUI
import UIKit

@objc final class VeloIntro: NSObject {
    private static let kDone = "veloIntroDone"

    struct Card {
        let icon: String
        let title: String
        let text: String
    }

    static let cards: [Card] = [
        Card(icon: "velo",
             title: "Benvenuto su Velo",
             text: "Niente numero di telefono e niente email, solo un nome utente. Messaggi, foto e file passano sempre attraverso Tor, così il tuo indirizzo IP e la tua posizione restano nascosti. Le chiamate invece no: Velo te lo ricorda prima di ogni chiamata. Niente pubblicità, niente tracciamento, e il codice è aperto."),
        Card(icon: "bubble.left.and.bubble.right.fill",
             title: "Inizia una chat",
             text: "Apri Contatti per aggiungere qualcuno con il suo nome utente, oppure mandagli un invito. Tra i contatti potresti già trovare Team Velo: scrivi lì per domande o problemi, risponde lo sviluppatore."),
        Card(icon: "person.crop.circle.fill",
             title: "Storie e profili",
             text: "Pubblica una storia dall'alto della lista chat: la vedono solo i contatti che scegli e sparisce dopo 24 ore. In Profilo trovi il tuo profilo; con più account scegli quale aprire."),
    ]

    private static var showing = false

    /// Mostra le schede se non le si e' mai viste e c'e' almeno un account.
    /// VELO: "Novità" (come VeloWhatsNew della Android): dopo un aggiornamento, una volta, cosa e' cambiato.
    /// Mai su un'installazione nuova (le schede di benvenuto bastano).
    static let whatsNewText = """
    Velo per iPhone ora è allineata a Velo per Android:
    • schede Tutte, Non lette, Diretti, Canali, Richieste e barra in basso
    • gruppi privati cifrati post-quantistici, come su Android
    • sondaggi e "Presa visione"
    • reazioni solo dentro la cifratura
    • profilo con copertina e invito con codice QR
    • dettatura, trascrizione dei vocali e traduzione, tutte sul telefono
    • avviso quando un contatto usa un nuovo dispositivo
    • gestione utenti per l'amministratore
    • conferme di lettura, "sta scrivendo" e ultimo accesso spenti all'inizio
    • "Invia più tardi" per programmare un messaggio
    • sul server pubblico: "Crea un account" e segnalazione quando blocchi qualcuno
    """

    private static func maybeShowWhatsNew(from vc: UIViewController) {
        let d = UserDefaults.standard
        let version = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") + "-" + (Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "")
        let seen = d.string(forKey: "veloWhatsNewSeen")
        if seen == version { return }
        //prima installazione o prima versione con le Novita': si segna e basta, si mostrano dal prossimo aggiornamento
        //(eccezione: chi aveva gia' finito le schede di benvenuto prima di questa versione vede subito le novita')
        if seen == nil && !d.bool(forKey: "veloWhatsNewEligible") {
            d.set(version, forKey: "veloWhatsNewSeen")
            return
        }
        guard vc.presentedViewController == nil, vc.view.window != nil else { return }
        let alert = UIAlertController(title: "Novità", message: whatsNewText, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Ho capito", style: .default) { _ in
            d.set(version, forKey: "veloWhatsNewSeen")
        })
        vc.present(alert, animated: true)
    }

    @objc static func maybeShow(from vc: UIViewController) {
        let d = UserDefaults.standard
        if !showing && d.bool(forKey: kDone) {
            //chi ha gia' Velo (schede finite in una versione precedente) vede le novita' di questa
            if d.string(forKey: "veloWhatsNewSeen") == nil { d.set(true, forKey: "veloWhatsNewEligible") }
            maybeShowWhatsNew(from: vc)
            return
        }
        if showing || d.bool(forKey: kDone) { return }
        guard (MLXMPPManager.sharedInstance().connectedXMPP as? [xmpp])?.isEmpty == false else { return }
        guard vc.presentedViewController == nil, vc.view.window != nil else { return }
        showing = true
        let host = UIHostingController(rootView: VeloIntroView {
            d.set(true, forKey: kDone)
            //appena viste le schede di benvenuto, le novita' di questa versione non servono
            d.set((Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") + "-" + (Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""), forKey: "veloWhatsNewSeen")
            showing = false
            vc.dismiss(animated: true)
        })
        host.modalPresentationStyle = .formSheet
        host.isModalInPresentation = true
        vc.present(host, animated: true)
    }
}

struct VeloIntroView: View {
    let finish: () -> Void
    @State private var page = 0

    var body: some View {
        let card = VeloIntro.cards[page]
        VStack(spacing: 20) {
            Spacer()
            Group {
                if card.icon == "velo" {
                    //il fumetto di Velo su fondo blu notte, nei colori dell'icona
                    ZStack {
                        RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(red: 0x1F / 255, green: 0x25 / 255, blue: 0x57 / 255))
                        Image(systemName: "bubble.left.fill")
                            .resizable()
                            .scaledToFit()
                            .foregroundColor(Color(red: 0x7C / 255, green: 0x8C / 255, blue: 0xFF / 255))
                            .padding(22)
                    }
                } else {
                    Image(systemName: card.icon)
                        .resizable()
                        .scaledToFit()
                        .foregroundColor(.accentColor)
                        .padding(12)
                }
            }
            .frame(width: 96, height: 96)
            Text(card.title).font(.title2.bold()).multilineTextAlignment(.center)
            Text(card.text).font(.body).foregroundColor(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text(VeloIntro.cards.indices.map { $0 == page ? "●" : "○" }.joined(separator: " "))
                .foregroundColor(.accentColor)
            Spacer()
            HStack {
                Button("Salta") { finish() }
                Spacer()
                Button(page == VeloIntro.cards.count - 1 ? "Inizia" : "Avanti") {
                    if page == VeloIntro.cards.count - 1 { finish() } else { withAnimation { page += 1 } }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(28)
    }
}

@objc final class VeloCallWarning: NSObject {
    private static let kDontAsk = "veloCallWarningDontAsk"

    /// Chiede conferma prima di una chiamata in uscita (o chiama subito se si e' scelto "Non chiedere piu'").
    @objc static func confirm(from vc: UIViewController, call: @escaping () -> Void) {
        if UserDefaults.standard.bool(forKey: kDontAsk) {
            call()
            return
        }
        let alert = UIAlertController(
            title: "La chiamata non passa da Tor",
            message: "Durante la chiamata il server e la tua rete vedono l'indirizzo IP vero del telefono. Chi chiami non lo vede. I messaggi restano dentro Tor.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Chiama", style: .default) { _ in call() })
        alert.addAction(UIAlertAction(title: "Non chiedere più", style: .default) { _ in
            UserDefaults.standard.set(true, forKey: kDontAsk)
            call()
        })
        alert.addAction(UIAlertAction(title: "Annulla", style: .cancel))
        var top = vc
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
        top.present(alert, animated: true)
    }
}
