//
//  VeloScheduled.swift
//  Velo iOS — "Invia più tardi", come l'invio programmato della Velo Android: il messaggio resta sul telefono e parte
//  all'ora scelta, cifrato come gli altri. Differenza onesta di iOS: un'app non puo' svegliarsi da sola a un'ora
//  precisa, quindi parte all'ora giusta se Velo e' aperta (o in uso da poco), altrimenti appena la si riapre.
//

import SwiftUI

struct VeloScheduledItem: Codable, Identifiable, Equatable {
    let id: String
    let account: Int
    let jid: String
    let text: String
    let at: Date
}

@objc final class VeloScheduled: NSObject {
    private static let key = "veloScheduledMessages"
    private static var timer: Timer?

    static func all() -> [VeloScheduledItem] {
        guard let data = HelperTools.defaultsDB().data(forKey: key),
              let items = try? JSONDecoder().decode([VeloScheduledItem].self, from: data) else { return [] }
        return items
    }

    private static func save(_ items: [VeloScheduledItem]) {
        HelperTools.defaultsDB().set(try? JSONEncoder().encode(items), forKey: key)
    }

    static func pending(account: NSNumber, jid: String) -> [VeloScheduledItem] {
        all().filter { $0.account == account.intValue && $0.jid == jid }.sorted { $0.at < $1.at }
    }

    static func add(account: NSNumber, jid: String, text: String, at: Date) {
        var items = all()
        items.append(VeloScheduledItem(id: UUID().uuidString, account: account.intValue, jid: jid, text: text, at: at))
        save(items)
    }

    static func remove(_ id: String) {
        save(all().filter { $0.id != id })
    }

    /// Manda quelli arrivati all'ora, se il loro account e' collegato.
    @objc static func pump() {
        let now = Date()
        let accounts = (MLXMPPManager.sharedInstance().connectedXMPP as? [xmpp]) ?? []
        var items = all()
        var sentSome = false
        for item in items where item.at <= now {
            guard let account = accounts.first(where: { $0.accountID.intValue == item.account }),
                  account.accountState.rawValue >= xmppState.stateBound.rawValue else { continue }
            let contact = MLContact.createContact(fromJid: item.jid, andAccountID: account.accountID)
            // Velo non manda mai in chiaro: se la chat non e' cifrata il messaggio aspetta
            guard contact.isEncrypted else { continue }
            _ = MLXMPPManager.sharedInstance().sendMessageAndAddToHistory(message: item.text, havingType: kMessageTypeText, toContact: contact, isEncrypted: true, uploadInfo: nil)
            items.removeAll { $0.id == item.id }
            sentSome = true
        }
        if sentSome {
            save(items)
            NotificationCenter.default.post(name: Notification.Name(kMonalRefresh), object: nil)
        }
    }

    /// Controlla ogni 20 secondi finche' l'app e' viva.
    @objc static func startPump() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { _ in VeloScheduled.tick() }
        tick()
    }

    /// Lavori periodici di Velo mentre l'app e' viva: ospite scaduto, messaggio se non torno, coda dei messaggi,
    /// comandi da amministratore (ospiti e cancellazioni del telefono).
    @objc static func tick() {
        VeloGuestCheck.check()
        VeloComeback.check()
        pump()
        VeloAdminPending.pump()
    }
}

struct VeloScheduleSheet: View {
    let account: xmpp
    let jid: String
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var when = Date().addingTimeInterval(3600)
    @State private var items: [VeloScheduledItem] = []

    var body: some View {
        NavigationStack {
            Form {
                Section(footer: Text("Il messaggio parte all'ora scelta se Velo è aperta; altrimenti appena la riapri. Parte cifrato, come gli altri.")) {
                    TextField("Messaggio", text: $text, axis: .vertical).lineLimit(2...6)
                    DatePicker("Quando", selection: $when, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                    Button("Programma") {
                        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !t.isEmpty else { return }
                        VeloScheduled.add(account: account.accountID, jid: jid, text: t, at: when)
                        VeloScheduled.startPump()
                        dismiss()
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if !items.isEmpty {
                    Section(header: Text("Già programmati")) {
                        ForEach(items) { item in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.text).lineLimit(2)
                                Text(item.at.formatted(date: .abbreviated, time: .shortened)).font(.footnote).foregroundColor(.secondary)
                            }
                        }
                        .onDelete { offsets in
                            for i in offsets { VeloScheduled.remove(items[i].id) }
                            items = VeloScheduled.pending(account: account.accountID, jid: jid)
                        }
                    }
                }
            }
            .navigationTitle("Invia più tardi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } } }
        }
        .onAppear { items = VeloScheduled.pending(account: account.accountID, jid: jid) }
    }
}
