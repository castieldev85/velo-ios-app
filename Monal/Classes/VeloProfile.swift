//
//  VeloProfile.swift
//  Velo iOS — come la Velo Android:
//   - VeloCoverStore (VeloCover.java, 0.47): la copertina sopra la foto profilo, un JPEG piccolo (3:1, max 1200x400,
//     max 100 KiB) nel nodo PEP urn:velo:cover:0, visibile ai contatti che vedono la nostra presenza;
//   - VeloFriendInviteLink (VeloFriendInvite.java, 0.42/0.46.1): "Invita con il codice QR": un invito monouso del server
//     (XEP-0401) con amicizia, dentro il testo velo:invite? del server, mandato come link del sito;
//   - VeloProfileView (VeloProfileActivity.java, 0.45): la sezione Profilo: copertina, foto grande, nome, "@utente",
//     e sotto le cose proprie (mai il server).
//

import CoreImage.CIFilterBuiltins
import CryptoKit
import PhotosUI
import SwiftUI

// MARK: - Copertina

@objc final class VeloCoverStore: NSObject {
    static let width: CGFloat = 1200
    static let height: CGFloat = 400
    static let maxBytes = 100 * 1024

    private static var dir: URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("velo-covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }

    private static func file(_ jid: String) -> URL {
        let hash = SHA256.hash(data: Data(jid.lowercased().utf8)).map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent(hash + ".jpg")
    }

    /// La copertina vista l'ultima volta (subito, prima di chiedere al server).
    static func cached(_ jid: String) -> UIImage? {
        guard let data = try? Data(contentsOf: file(jid)) else { return nil }
        return UIImage(data: data)
    }

    /// Chiede al server la copertina attuale; `changed` arriva (sul thread principale) solo se e' cambiata: nil = tolta.
    static func fetch(_ account: xmpp, jid: String, changed: @escaping (UIImage?) -> Void) {
        account.veloFetchCover(of: jid) { jpeg, gone in
            let url = file(jid)
            if let jpeg = jpeg {
                if (try? Data(contentsOf: url)) != jpeg {
                    try? jpeg.write(to: url, options: .atomic)
                    let image = UIImage(data: jpeg)
                    DispatchQueue.main.async { changed(image) }
                }
            } else if gone, FileManager.default.fileExists(atPath: url.path) {
                try? FileManager.default.removeItem(at: url)
                DispatchQueue.main.async { changed(nil) }
            }
        }
    }

    /// Ritaglio 3:1 al centro, al massimo 1200x400, JPEG sotto i 100 KiB (come VeloCover.encode).
    static func encode(_ image: UIImage) -> Data? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let ratio: CGFloat = width / height
        var crop = CGRect(origin: .zero, size: size)
        if size.width / size.height > ratio {
            crop.size.width = size.height * ratio
            crop.origin.x = (size.width - crop.width) / 2
        } else {
            crop.size.height = size.width / ratio
            crop.origin.y = (size.height - crop.height) / 2
        }
        let scale = min(1, width / crop.width)
        let target = CGSize(width: (crop.width * scale).rounded(), height: (crop.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let rendered = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(x: -crop.origin.x * scale, y: -crop.origin.y * scale, width: size.width * scale, height: size.height * scale))
        }
        var quality: CGFloat = 0.85
        while true {
            guard let data = rendered.jpegData(compressionQuality: quality) else { return nil }
            if data.count <= maxBytes || quality <= 0.35 { return data }
            quality -= 0.1
        }
    }

    static func publish(_ account: xmpp, image: UIImage) -> UIImage? {
        guard let jpeg = encode(image) else { return nil }
        account.veloPublishCover(jpeg)
        try? jpeg.write(to: file(account.connectionProperties.identity.jid), options: .atomic)
        return UIImage(data: jpeg)
    }

    static func remove(_ account: xmpp) {
        account.veloRemoveCover()
        try? FileManager.default.removeItem(at: file(account.connectionProperties.identity.jid))
    }
}

// MARK: - Invito con il codice QR

enum VeloFriendInviteLink {
    static let page = "https://velochat.eu/invito.html#"

    /// Come URLEncoder.encode di Java (modulo web): lettere, cifre e . - * _ restano, lo spazio diventa '+'.
    static func encode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: ".-*_ ")
        allowed = allowed.intersection(CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-*_ "))
        return (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value).replacingOccurrences(of: " ", with: "+")
    }

    /// Impronta della chiave pubblica del certificato del server: SHA-256 del SubjectPublicKeyInfo, base64
    /// (come Certificate.getPublicKey().getEncoded() in VeloPinning della Android).
    static func pin(certificate der: Data) -> String? {
        let b = [UInt8](der)
        // lunghezza DER: (inizio del contenuto, lunghezza del contenuto)
        func tlv(_ at: Int) -> (start: Int, length: Int)? {
            guard at + 1 < b.count else { return nil }
            var p = at + 1
            var len = Int(b[p])
            p += 1
            if len & 0x80 != 0 {
                let n = len & 0x7f
                guard n > 0, n <= 4, p + n <= b.count else { return nil }
                len = 0
                for _ in 0..<n { len = (len << 8) | Int(b[p]); p += 1 }
            }
            guard p + len <= b.count else { return nil }
            return (p, len)
        }
        // Certificate -> tbsCertificate
        guard b.first == 0x30, let cert = tlv(0), b[cert.start] == 0x30, let tbs = tlv(cert.start) else { return nil }
        var p = tbs.start
        // [0] version (facoltativo)
        if b[p] == 0xA0, let v = tlv(p) { p = v.start + v.length }
        // serialNumber, signature, issuer, validity, subject
        for _ in 0..<5 {
            guard let f = tlv(p) else { return nil }
            p = f.start + f.length
        }
        guard p < b.count, b[p] == 0x30, let spki = tlv(p) else { return nil }
        let spkiBytes = Data(b[p..<(spki.start + spki.length)])
        return Data(SHA256.hash(data: spkiBytes)).base64EncodedString()
    }

    /// Il link da mandare, o nil se mancano i dati del server (non collegati).
    static func link(account: xmpp, token: String) -> String? {
        let domain = account.connectionProperties.identity.domain.lowercased()
        let onion = account.connectionProperties.server.connectServer().lowercased()
        guard onion.hasSuffix(".onion"),
              let cert = account.veloServerCertificate(), let pin = pin(certificate: cert),
              let user = HelperTools.splitJid(account.connectionProperties.identity.jid)["node"] else { return nil }
        var text = "v=1&d=" + encode(domain)
        text += "&o=" + encode(onion)
        text += "&p=" + encode(pin)
        text += "&n=" + encode("Velo")
        text += "&t=" + encode(token) + "&i=" + encode(user)
        return page + text
    }

    static func qr(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

struct VeloFriendInviteView: View {
    let account: xmpp
    @Environment(\.dismiss) private var dismiss
    @State private var link: String?
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 18) {
                if let link {
                    Text("Fai inquadrare il codice al tuo amico, oppure mandagli il link. Vale una volta sola, per 7 giorni.")
                        .multilineTextAlignment(.center).foregroundColor(.secondary)
                    if let image = VeloFriendInviteLink.qr(link) {
                        Image(uiImage: image).interpolation(.none).resizable().scaledToFit()
                            .frame(maxWidth: 260).padding(12)
                            .background(RoundedRectangle(cornerRadius: 16).fill(Color.white))
                    }
                    ShareLink(item: link) { Label("Manda il link", systemImage: "square.and.arrow.up") }
                        .buttonStyle(.borderedProminent)
                } else if let errorText {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundColor(.orange)
                    Text(errorText).multilineTextAlignment(.center)
                } else {
                    ProgressView("Chiedo un invito al server…")
                }
            }
            .padding(24)
            .navigationTitle("Invita un amico")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } } }
        }
        .onAppear(perform: create)
    }

    private func create() {
        account.veloCreateFriendInvite { token, error in
            DispatchQueue.main.async {
                if let token, let made = VeloFriendInviteLink.link(account: account, token: token) {
                    link = made
                } else if error == "resource-constraint" || error == "policy-violation" {
                    errorText = "Hai già usato tutti i tuoi inviti."
                } else if ["forbidden", "not-allowed", "item-not-found", "feature-not-implemented"].contains(error ?? "") {
                    errorText = "Questo server non permette di invitare amici."
                } else {
                    errorText = "Non riesco a creare l'invito adesso. Controlla di essere collegato e riprova."
                }
            }
        }
    }
}

// MARK: - Profilo

struct VeloProfileView: View {
    let account: xmpp
    let close: () -> Void
    @State private var cover: UIImage?
    @State private var avatar: UIImage?
    @State private var name = ""
    @State private var editingName = false
    @State private var draftName = ""
    @State private var coverItem: PhotosPickerItem?
    @State private var photoItem: PhotosPickerItem?
    @State private var showCoverPicker = false
    @State private var showPhotoPicker = false
    @State private var coverMenu = false
    @State private var showInvite = false
    @State private var showPassword = false
    @State private var copied = false
    @State private var isAdmin = false
    @State private var showAdmin = false

    private var jid: String { account.connectionProperties.identity.jid }
    private var user: String { HelperTools.splitJid(jid)["node"] ?? "" }
    private var online: Bool { account.accountState.rawValue >= xmppState.stateBound.rawValue }
    private var me: MLContact { MLContact.createContact(fromJid: jid, andAccountID: account.accountID) }

    private var activeChats: ActiveChatsViewController? {
        (UIApplication.shared.delegate as? MonalAppDelegate)?.activeChats
    }

    private func row(_ icon: String, _ title: String, _ hint: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).frame(width: 26).foregroundColor(.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundColor(.primary)
                    if let hint { Text(hint).font(.footnote).foregroundColor(.secondary) }
                }
                Spacer()
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 0) {
                        ZStack(alignment: .bottom) {
                            Group {
                                if let cover {
                                    Image(uiImage: cover).resizable().scaledToFill()
                                } else {
                                    Rectangle().fill(Color(VeloTheme.current.bar.ui))
                                }
                            }
                            .frame(height: 130)
                            .frame(maxWidth: .infinity)
                            .clipped()
                            .contentShape(Rectangle())
                            .onTapGesture { coverMenu = true }
                            .overlay(alignment: .topTrailing) {
                                Image(systemName: "camera.fill").font(.footnote).padding(8)
                                    .foregroundColor(.white).background(Circle().fill(Color.black.opacity(0.35))).padding(8)
                                    .allowsHitTesting(false)
                            }
                        }
                        Image(uiImage: avatar ?? me.avatar)
                            .resizable().scaledToFill()
                            .frame(width: 104, height: 104)
                            .clipShape(Circle())
                            .overlay(Circle().stroke(Color(UIColor.systemBackground), lineWidth: 4))
                            .offset(y: -52)
                            .padding(.bottom, -52)
                            .onTapGesture { showPhotoPicker = true }
                        Text(name.isEmpty ? user : name).font(.title2.bold()).padding(.top, 8)
                        Text("@\(user) · \(online ? "in linea" : "connessione…")").font(.subheadline).foregroundColor(.secondary)
                            .padding(.bottom, 10)
                    }
                    .listRowInsets(EdgeInsets())
                }
                Section {
                    row("person.fill", name.isEmpty ? "Nome" : name, name.isEmpty ? "Tocca per scegliere il nome che vedono i tuoi contatti" : "Nome") {
                        draftName = name
                        editingName = true
                    }
                    row("at", "@\(user)", copied ? "Nome utente copiato" : "Nome utente") {
                        UIPasteboard.general.string = user
                        copied = true
                    }
                    row("photo", "Foto profilo", "Tocca per cambiarla") { showPhotoPicker = true }
                }
                Section {
                    row("qrcode", "Invita con il codice QR", "Un amico lo inquadra ed entra in Velo") { showInvite = true }
                    row("square.and.pencil", "Note personali") {
                        close()
                        activeChats?.presentChat(with: me)
                    }
                    row("lock.fill", "Cambia password") { showPassword = true }
                }
                Section {
                    row("gearshape.fill", "Dispositivi e chiavi", "Dettagli dell'account, cifratura, connessione") {
                        close()
                        activeChats?.showSettings()
                    }
                    if isAdmin {
                        row("person.3.fill", "Gestione utenti", "Crea utenti, cambia password, blocca o elimina") { showAdmin = true }
                    }
                    if (MLXMPPManager.sharedInstance().connectedXMPP as? [xmpp])?.count ?? 0 > 1 {
                        row("person.2.circle", "Profili", "Cambia profilo") {
                            close()
                            activeChats?.veloShowProfile()
                        }
                    }
                }
            }
            .navigationTitle("Profilo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { close() } } }
            .confirmationDialog("Copertina", isPresented: $coverMenu) {
                Button("Scegli una foto") { showCoverPicker = true }
                if cover != nil {
                    Button("Togli la copertina", role: .destructive) {
                        VeloCoverStore.remove(account)
                        cover = nil
                    }
                }
            }
            .photosPicker(isPresented: $showCoverPicker, selection: $coverItem, matching: .images)
            .photosPicker(isPresented: $showPhotoPicker, selection: $photoItem, matching: .images)
            .onChange(of: coverItem) { item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                        await MainActor.run { cover = VeloCoverStore.publish(account, image: image) ?? cover }
                    }
                    await MainActor.run { coverItem = nil }
                }
            }
            .onChange(of: photoItem) { item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                        account.publishAvatar(image)
                        await MainActor.run { avatar = image }
                    }
                    await MainActor.run { photoItem = nil }
                }
            }
            .alert("Nome", isPresented: $editingName) {
                TextField("Il nome che vedono i tuoi contatti", text: $draftName)
                Button("Annulla", role: .cancel) {}
                Button("Salva") { saveName(draftName) }
            }
            .sheet(isPresented: $showInvite) { VeloFriendInviteView(account: account) }
            .sheet(isPresented: $showAdmin) { VeloAdminView(account: account) }
            .sheet(isPresented: $showPassword) { NavigationStack { ChangePassword(accountID: account.accountID) } }
        }
        .onAppear {
            name = (DataLayer.sharedInstance().details(forAccount: account.accountID)?[kRosterName] as? String) ?? ""
            cover = VeloCoverStore.cached(jid)
            VeloCoverStore.fetch(account, jid: jid) { cover = $0 }
            account.veloAdminCheck { ok in DispatchQueue.main.async { isAdmin = ok } }
        }
    }

    private func saveName(_ raw: String) {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let details = DataLayer.sharedInstance().details(forAccount: account.accountID) {
            let updated = NSMutableDictionary(dictionary: details)
            updated[kRosterName] = value
            DataLayer.sharedInstance().updateAccoun(with: updated as! [AnyHashable: Any])
            NotificationCenter.default.post(name: Notification.Name(kMonalRefresh), object: nil)
        }
        account.publishRosterName(value.isEmpty ? nil : value)
        name = value
    }
}

/// Copertina in cima alla pagina di un contatto (VeloContactDetails), se ce l'ha.
struct VeloCoverBanner: View {
    let account: xmpp
    let jid: String
    @State private var cover: UIImage?

    var body: some View {
        Group {
            if let cover {
                Image(uiImage: cover).resizable().scaledToFill()
                    .frame(height: 120).frame(maxWidth: .infinity).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            }
        }
        .onAppear {
            cover = VeloCoverStore.cached(jid)
            VeloCoverStore.fetch(account, jid: jid) { cover = $0 }
        }
    }
}

@objc final class VeloProfileUI: NSObject {
    /// La pagina Profilo della barra in basso per `account`.
    @objc static func make(account: xmpp) -> UIViewController {
        let host = UIHostingController(rootView: AnyView(EmptyView()))
        host.rootView = AnyView(VeloProfileView(account: account) { [weak host] in host?.dismiss(animated: true) })
        return host
    }
}
