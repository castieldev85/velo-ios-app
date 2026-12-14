//
//  VeloAdmin.swift
//  Velo iOS — "Gestione utenti" per l'amministratore del server, come VeloAdminActivity della Android:
//  i comandi XEP-0133 che ejabberd gia' offre all'acl admin. Il server decide chi puo' usarli; qui solo l'interfaccia.
//  Le password nuove le crea Velo, si mostrano una volta sola e non si conservano.
//

import SwiftUI

struct VeloAdminUser: Identifiable, Hashable {
    let jid: String
    var id: String { jid }
    var name: String { HelperTools.splitJid(jid)["node"] ?? jid }
    var online: Bool
    var disabled: Bool
}

struct VeloAdminView: View {
    let account: xmpp
    @Environment(\.dismiss) private var dismiss
    @State private var users: [VeloAdminUser] = []
    @State private var loading = true
    @State private var failed = false
    @State private var search = ""
    @State private var selected: VeloAdminUser?
    @State private var confirm: (title: String, button: String, run: () -> Void)?
    @State private var showConfirm = false
    @State private var newUser = false
    @State private var newName = ""
    @State private var shownPassword: (name: String, password: String)?
    @State private var showPassword = false
    @State private var notice: String?
    @State private var guestFor: VeloAdminUser?
    @State private var newGuest = false
    @State private var newGuestName = ""
    @State private var newGuestDays: Int?

    static let guestDays = [1, 3, 7, 30]
    private var admin: NSNumber { account.accountID }
    private var phoneWipeOn: Bool { !kVeloAdminOmemo.trimmingCharacters(in: .whitespaces).isEmpty }

    private var ownJid: String { account.connectionProperties.identity.jid }

    private var filtered: [VeloAdminUser] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        return q.isEmpty ? users : users.filter { $0.name.contains(q) }
    }

    static func newPassword() -> String {
        let chars = Array("abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return String(bytes.map { chars[Int($0) % chars.count] })
    }

    static func cleanName(_ typed: String) -> String? {
        let name = typed.trimmingCharacters(in: .whitespaces).lowercased()
        return name.range(of: "^[a-z0-9][a-z0-9._-]{0,63}$", options: .regularExpression) != nil ? name : nil
    }

    var body: some View {
        NavigationStack {
            List {
                if let notice {
                    Section { Text(notice).font(.footnote) }
                }
                Section(footer: phoneWipeOn ? nil : Text("In questa versione di Velo la cancellazione del telefono è spenta: alla scadenza di un ospite, o con Togli e cancella, si cancella solo l'account sul server.")) {
                    Button { newName = ""; newUser = true } label: { Label("Nuovo utente", systemImage: "person.badge.plus") }
                    Button { newGuestName = ""; newGuest = true } label: { Label("Nuovo ospite a tempo", systemImage: "clock.badge") }
                }
                Section(header: Text("Tocca un utente per gestirlo")) {
                    if loading {
                        ProgressView("Carico gli utenti…")
                    } else if failed {
                        Text("Il server non ha eseguito l'operazione").foregroundColor(.red)
                    }
                    ForEach(filtered) { user in
                        Button { tapped(user) } label: {
                            HStack {
                                Text(user.name).foregroundColor(.primary)
                                Spacer()
                                if user.jid == ownJid { Text("Sei tu").font(.caption).foregroundColor(.secondary) }
                                if VeloAdminPending.wipe(for: user.jid, admin: admin) != nil {
                                    Text("Cancellazione in attesa").font(.caption).foregroundColor(.orange)
                                } else if let g = VeloAdminPending.guest(for: user.jid, admin: admin) {
                                    Text("Ospite fino al \(Self.day(g.until))").font(.caption).foregroundColor(.orange)
                                }
                                if user.disabled { Text("Bloccato").font(.caption).foregroundColor(.red) }
                                else if user.online { Text("Online").font(.caption).foregroundColor(.green) }
                            }
                        }
                    }
                }
            }
            .searchable(text: $search, prompt: "Cerca")
            .navigationTitle("Gestione utenti")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } } }
            .refreshable { load() }
            .confirmationDialog(selected?.name ?? "", isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } }), titleVisibility: .visible) {
                if let user = selected { actions(user) }
            }
            .alert(confirm?.title ?? "", isPresented: $showConfirm) {
                Button("Annulla", role: .cancel) {}
                Button(confirm?.button ?? "OK", role: .destructive) { confirm?.run() }
            }
            .alert("Nuovo utente", isPresented: $newUser) {
                TextField("Nome: lettere minuscole, numeri, . _ -", text: $newName)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Annulla", role: .cancel) {}
                Button("Crea") { create(newName) }
            }
            .confirmationDialog(guestFor.map { "Ospite a tempo: \($0.name)" } ?? "", isPresented: Binding(get: { guestFor != nil }, set: { if !$0 { guestFor = nil } }), titleVisibility: .visible) {
                if let user = guestFor {
                    ForEach(Self.guestDays, id: \.self) { d in
                        Button(d == 1 ? "1 giorno" : "\(d) giorni") {
                            VeloAdminPending.setGuest(user: user.jid, admin: admin, days: d)
                            notice = "\(user.name) è ospite fino al \(Self.day(VeloTime.nowMs() + Int64(d) * VeloAdminPending.dayMs)). Alla scadenza Velo cancella il suo telefono e poi l'account."
                            VeloAdminPending.pump()
                        }
                    }
                }
            } message: {
                Text("La scadenza riparte da oggi. Velo deve restare aperta o in uso ogni tanto su questo telefono: i controlli girano quando l'app è attiva.")
            }
            .alert("Nuovo ospite a tempo", isPresented: $newGuest) {
                TextField("Nome: lettere minuscole, numeri, . _ -", text: $newGuestName)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                ForEach(Self.guestDays, id: \.self) { d in
                    Button(d == 1 ? "1 giorno" : "\(d) giorni") { create(newGuestName, guestDays: d) }
                }
                Button("Annulla", role: .cancel) {}
            } message: {
                Text("Scegli il nome e quanto dura l'accesso.")
            }
            .alert(shownPassword.map { "Password di \($0.name)" } ?? "", isPresented: $showPassword) {
                Button("Copia") { UIPasteboard.general.string = shownPassword?.password }
                Button("Chiudi", role: .cancel) {}
            } message: {
                if let p = shownPassword {
                    Text("\(p.password)\n\nMostrata una sola volta: copiala e dalla a \(p.name). Velo non la conserva.")
                }
            }
        }
        .onAppear(perform: load)
        .onReceive(NotificationCenter.default.publisher(for: VeloAdminPending.changed)) { _ in load() }
    }

    static func day(_ ms: Int64) -> String {
        Date(timeIntervalSince1970: Double(ms) / 1000).formatted(date: .abbreviated, time: .shortened)
    }

    @ViewBuilder
    private func actions(_ user: VeloAdminUser) -> some View {
        Button("Cambia password") {
            ask("Cambiare la password di \(user.name)? Velo ne crea una nuova. I telefoni già collegati restano dentro finché non usi Disconnetti.", "Cambia password") {
                let password = Self.newPassword()
                run("change-user-password", ["accountjid": [user.jid], "password": [password]]) {
                    shownPassword = (user.name, password)
                    showPassword = true
                }
            }
        }
        if user.disabled {
            Button("Sblocca") { run("reenable-user", ["accountjids": [user.jid]]) }
        } else {
            Button("Blocca") {
                ask("Bloccare \(user.name)? Non potrà entrare finché non lo sblocchi. I suoi dati restano.", "Blocca") {
                    run("disable-user", ["accountjids": [user.jid]])
                }
            }
        }
        if VeloAdminPending.wipe(for: user.jid, admin: admin) != nil {
            Button("Smetti di aspettare") {
                VeloAdminPending.removeWipe(user: user.jid, admin: admin)
                notice = "Il comando resta inviato, ma questo telefono non lo segue più"
            }
            Button("Cancella l'account adesso", role: .destructive) {
                ask("Cancellare subito \(user.name) dal server? Il suo telefono allora non si cancellerà più.", "Cancella adesso") {
                    VeloAdminPending.removeWipe(user: user.jid, admin: admin)
                    deleteUser(user)
                }
            }
        } else if !user.disabled && phoneWipeOn {
            Button("Cancella solo il telefono") {
                ask("Cancellare Velo dal telefono di \(user.name)? L'account resta: potrà rientrare con un telefono nuovo. Il telefono si cancella appena si collega.", "Cancella il telefono") {
                    VeloAdminPending.addWipe(user: user.jid, admin: admin, mode: "keep")
                    notice = "Comando in coda: parte appena \(user.name) ha le chiavi cifrate"
                    VeloAdminPending.pump()
                }
            }
            Button("Togli e cancella dal telefono", role: .destructive) {
                ask("Togliere \(user.name)? Velo cancella il suo telefono e, alla conferma, l'account dal server.", "Togli e cancella") {
                    VeloAdminPending.addWipe(user: user.jid, admin: admin, mode: "delete")
                    notice = "Comando in coda: parte appena \(user.name) ha le chiavi cifrate"
                    VeloAdminPending.pump()
                }
            }
        }
        if !user.disabled && VeloAdminPending.wipe(for: user.jid, admin: admin) == nil {
            Button(VeloAdminPending.guest(for: user.jid, admin: admin) == nil ? "Rendi ospite a tempo" : "Cambia scadenza ospite") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { guestFor = user }
            }
        }
        Button("Disconnetti") {
            ask("Disconnettere \(user.name)? I suoi telefoni escono e devono ricollegarsi.", "Disconnetti") {
                run("end-user-session", ["accountjid": [user.jid]])
            }
        }
        Button("Elimina", role: .destructive) {
            ask("Eliminare \(user.name)? Account, contatti e messaggi sul server spariscono.", "Elimina") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    ask("Ultima conferma: \(user.name) verrà eliminato per sempre. Non si torna indietro.", "Elimina per sempre") {
                        deleteUser(user)
                    }
                }
            }
        }
    }

    private func tapped(_ user: VeloAdminUser) {
        if user.jid == ownJid {
            notice = "È l'account con cui stai amministrando: da qui non si può modificare"
            return
        }
        selected = user
    }

    private func ask(_ title: String, _ button: String, _ run: @escaping () -> Void) {
        confirm = (title, button, run)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { showConfirm = true }
    }

    private func run(_ command: String, _ fields: [String: [String]], then: (() -> Void)? = nil) {
        notice = "Un momento…"
        account.veloAdminRun(command, fields: fields, listVar: nil) { ok, _ in
            DispatchQueue.main.async {
                notice = ok ? "Fatto" : "Il server non ha eseguito l'operazione"
                if ok { then?() }
                load()
            }
        }
    }

    private func deleteUser(_ user: VeloAdminUser) {
        run("delete-user", ["accountjids": [user.jid]]) {
            VeloAdminPending.forgetGuest(user: user.jid, admin: admin)
            VeloAdminPending.removeWipe(user: user.jid, admin: admin)
        }
    }

    private func create(_ typed: String, guestDays: Int? = nil) {
        guard let name = Self.cleanName(typed) else {
            notice = "Nome non valido: usa lettere minuscole, numeri, punto, trattino o trattino basso"
            return
        }
        let domain = account.connectionProperties.identity.domain
        let jid = "\(name)@\(domain)"
        if users.contains(where: { $0.jid == jid }) {
            notice = "Esiste già un utente con questo nome"
            return
        }
        let password = Self.newPassword()
        run("add-user", ["accountjid": [jid], "password": [password], "password-verify": [password]]) {
            if let d = guestDays { VeloAdminPending.setGuest(user: jid, admin: admin, days: d) }
            shownPassword = (name, password)
            showPassword = true
        }
    }

    private func load() {
        loading = true
        account.veloAdminRun("get-registered-users-list", fields: nil, listVar: "registereduserjids") { ok, all in
            account.veloAdminRun("get-online-users-list", fields: nil, listVar: "onlineuserjids") { _, on in
                account.veloAdminRun("get-disabled-users-list", fields: nil, listVar: "disableduserjids") { _, off in
                    DispatchQueue.main.async {
                        loading = false
                        failed = !ok
                        let online = Set(on), disabled = Set(off)
                        users = all.map { VeloAdminUser(jid: $0, online: online.contains($0), disabled: disabled.contains($0)) }
                    }
                }
            }
        }
    }
}
