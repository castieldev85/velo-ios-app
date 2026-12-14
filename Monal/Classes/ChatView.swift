//
//  ChatView.swift
//  Monal
//
//  Created by Thilo Molitor on 05.09.24.
//  Copyright © 2024 monal-im.org. All rights reserved.
//

import AVKit
import SwiftUI
import FrameUp
import ExyteChat
typealias ExyteChatView = ExyteChat.ChatView


/*
struct MonalViewDefaults: ViewModifier {
    @Binding public var alertPrompt: AlertPrompt?
    
    public func body(content: Content) -> some View {
        content
            //TODO: modernize alert prompt usage in all other swiftui files to be in line with this implementation here
            //TODO: e.g. non-hardcoded dismiss button text and usage of optionalMappedToBool and dismissCallback
            .alert(isPresented: $alertPrompt.optionalMappedToBool()) {
                let callback = alertPrompt!.dismissCallback
                return Alert(title: alertPrompt!.title, message: alertPrompt!.message, dismissButton:.default(alertPrompt!.dismissLabel, action: {
                    if let callback = callback {
                        callback()
                    }
                }))
            }
    }
}

private struct AssociatedMonalViewKeys {
    static var AlertPromptKey = "ml_alertPromptKey"
}

extension View {
    func addMonalViewDefaults() -> some View {
        //see https://medium.com/@marcosantadev/stored-properties-in-swift-extensions-615d4c5a9a58
        modifier(MonalViewDefaults(alertPrompt:Binding(
            get: {
                print("Getter called...")
                return AlertPrompt(
                    title: Text("No OMEMO keys found"),
                    message: Text("This contact may not support OMEMO encrypted messages. Please try to enable encryption again in a few seconds, if you think this is wrong."),
                    dismissLabel: Text("Disable Encryption")
                )
//                 guard let value = objc_getAssociatedObject(self, &AssociatedMonalViewKeys.AlertPromptKey) as? AlertPrompt else {
//                     return nil
//                 }
//                 return value
            },
            set: {
                print("Setting: \(String(describing:$0))")
                if let value = $0 {
                    objc_setAssociatedObject(self, &AssociatedMonalViewKeys.AlertPromptKey, value, objc_AssociationPolicy.OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                } else {
                    objc_setAssociatedObject(self, &AssociatedMonalViewKeys.AlertPromptKey, nil, objc_AssociationPolicy.OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                }
            }
        )))
    }
}

protocol MonalView: View {
    associatedtype Content: View
    @ViewBuilder var content: Self.Content { get }
}

extension MonalView {
    var body: some View {
        content
            .addMonalViewDefaults()
    }
    
    func showAlert(_ prompt: AlertPrompt) {
        objc_setAssociatedObject(self, &AssociatedMonalViewKeys.AlertPromptKey, prompt, objc_AssociationPolicy.OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        content.id(UUID())
    }
}
*/

class ChatViewDefaultsDB: ObservableObject {
    @defaultsDB("SendLastChatState")
    var sendLastChatState: Bool

    @defaultsDB("showKeyboardOnChatOpen")
    var showKeyboardOnChatOpen: Bool

    @defaultsDB("ShowURLPreview")
    var showURLPreview: Bool

    @defaultsDB("ShowGeoLocation")
    var showGeoLocation: Bool

    @defaultsDB("uploadImagesOriginal")
    var uploadImagesOriginal: Bool
}

struct ChatView: View {
    @Environment(\.presentationMode) private var presentationMode
    @ObservedObject var chatViewDefaultsDB = ChatViewDefaultsDB()
    
    private var account: xmpp
    @StateObject var voipProcessor: ObservableKVOWrapper<MLVoIPProcessor>
    @StateObject var contact: ObservableKVOWrapper<MLContact>
    @State private var selectedContactForContactDetails: ObservableKVOWrapper<MLContact>?
    @State private var alertPrompt: AlertPrompt?
    @State private var confirmationPrompt: ConfirmationPrompt?
    @StateObject private var overlay = LoadingOverlayState()
    @State private var moderationReason = "Spam"
    @State private var isEditingReason = false
    @State private var blockOnModeration = true
    @State private var messageToModerate: MLMessage?
    // The initial value must not be nil. Otherwise background image rendering won't work correctly.
    // The actual initialization happens in onAppear. It can safely be nil then.
    @State private var backgroundImage: UIImage? = UIImage(systemName: "circle")
    @State private var veloPalette: VeloTheme.Palette = VeloTheme.current
    @State var messages: [ChatViewMessage] = []
    @State var queuedNewMessages: [ChatViewMessage] = []
    @State private var voiceRequests: [[String: AnyObject]] = []
    @State private var isLoadingMamHistory = false
    @State private var isUploadingFile = false
    @State private var messageInsertionTimer: Timer?
    @State private var ownRole = kMucRoleNone
    @State private var inputText = ""
    @State private var isTyping = false
    @State private var typingTimer: Timer?
    //VELO: orologio dei messaggi di questa chat e foto/video a visualizzazione singola
    @State private var veloTimer = 0
    //VELO: stato di Tor per il pallino sotto il nome
    @ObservedObject private var veloTorStatus = VeloTorStatus.shared
    //VELO: nil = spenta, altrimenti i secondi della visualizzazione singola per le prossime foto/video
    @State private var veloViewOnceArmed: Int? = nil
    @State private var veloViewOnce: VeloViewOnceItem?
    //VELO: sondaggi (nuovo sondaggio dal menu dell'orologio, voto dal menu del messaggio)
    @State private var veloPollComposer = false
    @State private var veloPollVote: VeloPollVoteItem?
    //VELO: dettatura e trascrizione sul telefono
    @State private var veloDictation = false
    @State private var veloTranscript: VeloTranscriptItem?
    @State private var veloTranslate: VeloTranslateItem?
    //VELO: "Presa visione"
    @State private var veloAckCompose = false
    @State private var veloAckText = ""
    @State private var veloAckTarget: MLMessage?
    @State private var veloSchedule = false

    /// Velo non manda mai in chiaro: la presa visione solo in una chat cifrata PQ.
    private var veloCanSendEncrypted: Bool {
        if contact.isMuc {
            return contact.mucType == kMucTypeGroup && account.omemo.veloPQMucUsesPQ(contact.obj.contactJid)
        }
        return account.omemo.veloPQHasDevices(for: contact.obj.contactJid)
    }

    private func veloSendText(_ text: String) {
        guard let newMLMessage = MLXMPPManager.sharedInstance().sendMessageAndAddToHistory(message: text, havingType: kMessageTypeText, toContact: self.contact.obj, isEncrypted: self.contact.isEncrypted, uploadInfo: nil) else { return }
        messages.append(ChatViewMessage(newMLMessage))
    }


    //VELO: finestre di sondaggi, dettatura, trascrizione, traduzione e Presa visione, fuori dal corpo
    //(con tutto dentro il compilatore non riusciva piu' a controllare i tipi in tempo)
    private func veloChatSheets(_ content: AnyView) -> some View {
        content
            .sheet(isPresented: $veloPollComposer) {
                VeloPollComposer { text in
                    guard let newMLMessage = MLXMPPManager.sharedInstance().sendMessageAndAddToHistory(message: text, havingType: kMessageTypeText, toContact: self.contact.obj, isEncrypted: self.contact.isEncrypted, uploadInfo: nil) else { return }
                    messages.append(ChatViewMessage(newMLMessage))
                }
            }
            .sheet(item: $veloPollVote) { item in
                VeloPollVoteSheet(item: item, account: account)
            }
            .sheet(isPresented: $veloDictation) {
                VeloDictationSheet { text in
                    guard let newMLMessage = MLXMPPManager.sharedInstance().sendMessageAndAddToHistory(message: text, havingType: kMessageTypeText, toContact: self.contact.obj, isEncrypted: self.contact.isEncrypted, uploadInfo: nil) else { return }
                    messages.append(ChatViewMessage(newMLMessage))
                }
            }
            .sheet(item: $veloTranscript) { item in
                VeloTranscriptSheet(item: item)
            }
            .sheet(item: $veloTranslate) { item in
                VeloTranslateSheet(item: item)
            }
            .sheet(isPresented: $veloSchedule) {
                VeloScheduleSheet(account: account, jid: contact.obj.contactJid)
            }
            .alert("Presa visione", isPresented: $veloAckCompose) {
                TextField("Il messaggio da far confermare", text: $veloAckText)
                Button("Annulla", role: .cancel) {}
                Button("Invia") {
                    let t = veloAckText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty { veloSendText(t.hasPrefix("📋") ? t : "📋 " + t) }
                }
            } message: {
                Text("Chi lo riceve conferma di averlo letto, e tu vedi chi e quando.")
            }
            .alert("Presa visione", isPresented: Binding(get: { veloAckTarget != nil }, set: { if !$0 { veloAckTarget = nil } })) {
                Button("Annulla", role: .cancel) { veloAckTarget = nil }
                Button("Ho letto") {
                    if let request = veloAckTarget { veloConfirmAck(request) }
                    veloAckTarget = nil
                }
            } message: {
                Text("Confermi di aver letto questo messaggio? Chi l'ha mandato lo vedrà, con data e ora.")
            }
    }

    @ViewBuilder private var veloSendMenuItems: some View {
        Button {
            veloDictation = true
        } label: {
            Label("Dettatura", systemImage: "mic")
        }
        if veloCanSendEncrypted {
            Button {
                veloSchedule = true
            } label: {
                Label("Invia più tardi", systemImage: "clock.badge")
            }
            Button {
                veloPollComposer = true
            } label: {
                Label("Sondaggio", systemImage: "chart.bar")
            }
            Button {
                veloAckText = ""
                veloAckCompose = true
            } label: {
                Label("Presa visione", systemImage: "checkmark.seal")
            }
        }
    }

    private func veloConfirmAck(_ request: MLMessage) {
        let jid = contact.obj.contactJid
        let to: String
        let id: String
        if contact.isMuc {
            guard let stanzaId = request.stanzaId else { return }
            to = "\(jid)/\(request.actualFrom)"
            id = stanzaId
        } else {
            to = jid
            id = request.messageId
        }
        VeloMessageRules.setPendingReply(account: account.accountID, jid: jid, to: to, messageId: id)
        veloSendText("✅ Presa visione")
    }

    init(contact: ObservableKVOWrapper<MLContact>) {
        _contact = StateObject(wrappedValue:contact)
        _voipProcessor = StateObject(wrappedValue:ObservableKVOWrapper((UIApplication.shared.delegate as! MonalAppDelegate).voipProcessor!))
        account = contact.obj.account!
    }

    enum MessageAction: MessageMenuAction {
        case copy, edit, retract, moderate, delete, resend, openOnce, vote, transcribe, translate, ack

        func title() -> String {
            switch self {
                case .copy:
                    "Copia"
                case .edit:
                    "Modifica"
                case .retract:
                    "Elimina per tutti"
                case .moderate:
                    "Modera"
                case .delete:
                    "Elimina per me"
                case .resend:
                    "Invia di nuovo"
                case .openOnce:
                    "Apri (una volta)"
                case .vote:
                    "Vota"
                case .transcribe:
                    "Trascrivi"
                case .translate:
                    "Traduci"
                case .ack:
                    "Ho letto"
            }
        }

        func icon() -> Image {
            switch self {
                case .copy:
                    Image(systemName: "doc.on.doc")
                case .edit:
                    if #available(iOS 18.0, macCatalyst 18.0, *) {
                        Image(systemName: "bubble.and.pencil")
                    } else {
                        Image(systemName: "square.and.pencil")
                    }
                case .retract, .moderate:
                    Image(systemName: "arrow.uturn.backward.circle")
                case .delete:
                    Image(systemName: "trash")
                case .resend:
                    Image(systemName: "paperplane")
                case .openOnce:
                    Image(systemName: "eye")
                case .vote:
                    Image(systemName: "chart.bar")
                case .transcribe:
                    Image(systemName: "text.bubble")
                case .translate:
                    Image(systemName: "translate")
                case .ack:
                    Image(systemName: "checkmark.seal")
            }
        }

        static func menuItems(for message: ExyteChat.Message) -> [MessageAction] {
            let mlMessage = (message as! ChatViewMessage).innerMessage.obj
            let contact = mlMessage.chatContact
            let account = contact.account!
            if mlMessage.retracted {
                return [.delete]
            }
            if (message as! ChatViewMessage).veloViewOnceSeconds != nil {
                //VELO: la nostra foto a visualizzazione singola non si apre (segnaposto), si puo' solo eliminare
                return mlMessage.inbound ? [.openOnce, .delete] : [.retract, .delete]
            }
            if case .error = message.status {
                return [.resend, .delete]
            }
            var availableActions: [MessageAction] = []
            //VELO: sondaggio (come la Velo Android): si vota con la reazione del proprio numero, solo dentro la busta PQ
            if VeloPoll.parse(mlMessage.messageText) != nil && VeloPoll.canVote(in: contact, account: account, stanzaId: mlMessage.stanzaId) {
                availableActions.append(.vote)
            }
            //VELO: trascrizione del messaggio vocale, tutta sul telefono (come VeloTranscriber della Android)
            let veloInfo: MLFiletransferInfo? = mlMessage.fileInfo
            if mlMessage.messageType == kMessageTypeFiletransfer, let info = veloInfo, info.isAudio, info.downloadState == .complete, info.fileURL != nil {
                availableActions.append(.transcribe)
            }
            //VELO: "Presa visione" (come VeloAck della Android): chi riceve un messaggio che comincia con 📋 conferma di averlo letto
            if mlMessage.inbound && mlMessage.messageType == kMessageTypeText && mlMessage.messageText.hasPrefix("📋 ") && (contact.isMuc ? (contact.mucType == kMucTypeGroup && account.omemo.veloPQMucUsesPQ(contact.contactJid)) : account.omemo.veloPQHasDevices(for: contact.contactJid)) {
                availableActions.append(.ack)
            }
            if message.hasText {
                availableActions.append(.copy)
                availableActions.append(.translate)
            }

            if !mlMessage.inbound && DataLayer.sharedInstance().checkLMCEligible(mlMessage.messageDBId, encrypted: mlMessage.encrypted || contact.isEncrypted, historyBaseID: nil) {
                availableActions.append(.edit)
            }

            if !mlMessage.inbound && (!mlMessage.isMuc || mlMessage.stanzaId != nil) {
                availableActions.append(.retract)
            }
            else if mlMessage.isMuc && mlMessage.stanzaId != nil && kMucRoleModerator.isEqual(DataLayer.sharedInstance().getOwnRole(inGroupOrChannel: contact)) && account.mucProcessor.getRoomFeatures(forMuc: contact.contactJid).contains("urn:xmpp:message-moderate:1") {
                availableActions.append(.moderate)
            } else {
                availableActions.append(.delete)
            }

            return availableActions
        }
    }

    private func showCannotEncryptAlert(_ show: Bool) {
        if show {
            DDLogVerbose("Showing cannot encrypt alert...")
            alertPrompt = AlertPrompt(
                title: Text("Encryption Not Supported"),
                message: Text("This contact does not appear to have any devices that support encryption, please try again later if you think this is wrong."),
                dismissLabel: Text("Close")
            )
        } else {
            alertPrompt = nil
        }
    }
    
    private func showShouldDisableEncryptionConfirmation(_ show: Bool) {
        if show {
            DDLogVerbose("Showing should disable encryption confirmation...")
            confirmationPrompt = ConfirmationPrompt(
                title: Text("Disable encryption?"),
                message: Text("Do you really want to disable encryption for this contact?"),
                buttons: [
                    .cancel(
                        Text("No, keep encryption activated"),
                        action: { }
                    ),
                    .destructive(
                        Text("Yes, deactivate encryption"),
                        action: {
                            contact.obj.toggleEncryption(false)
                        }
                    )
                ]
            )
        } else {
            confirmationPrompt = nil
        }
    }
    
    private func checkOmemoSupport(withAlert showWarning: Bool) {
#if !DISABLE_OMEMO
        if DataLayer.sharedInstance().isAccountEnabled(contact.accountID) {
            var omemoDeviceForContactFound = false
            if !contact.isMuc {
                //VELO: valgono anche le chiavi post-quantistiche
                omemoDeviceForContactFound = account.omemo.knownDevices(forAddressName:contact.contactJid).count > 0 || account.omemo.veloPQHasDevices(for:contact.contactJid)
            } else {
                //VELO: un gruppo con membri Velo PQ si cifra in PQ
                omemoDeviceForContactFound = account.omemo.veloPQMucUsesPQ(contact.contactJid)
                for participant in DataLayer.sharedInstance().getMembersAndParticipants(ofMuc:contact.contactJid, forAccountID:contact.accountID) {
                    if let participant_jid = participant["participant_jid"] as? String {
                        omemoDeviceForContactFound = omemoDeviceForContactFound || account.omemo.knownDevices(forAddressName:participant_jid).count > 0
                    } else if let participant_jid = participant["member_jid"] as? String {
                        omemoDeviceForContactFound = omemoDeviceForContactFound || account.omemo.knownDevices(forAddressName:participant_jid).count > 0
                    }
                    if omemoDeviceForContactFound {
                        break
                    }
                }
            }
            hideLoadingOverlay(overlay)
            if !omemoDeviceForContactFound && contact.isEncrypted {
                if HelperTools.isContactBlacklistedForEncryption(contact.obj) {
                    // this contact was blacklisted for encryption
                    // --> disable it
                    contact.obj.toggleEncryption(false)
                } else if contact.isMuc && contact.mucType != kMucTypeGroup {
                    // a channel type muc has OMEMO encryption enabled, but channels don't support encryption
                    // --> warn user about this
                    DDLogWarn("Showing alert because omemo is suddenly impossible since group changed to channel: \(self.contact)");
                    confirmationPrompt = ConfirmationPrompt(
                        title: Text("Group suddenly changed to public channel!"),
                        message: Text("This chat suddenly changed from an encrypted private group to an unencrypted public channel! Please contact the administrator of that group/channel if you think this is wrong."),
                        buttons: [
                            .default(
                                Text("Keep encryption enabled"),
                                //don't change anything, just close the alert
                                action: { }
                            ),
                            .destructive(
                                Text("Disable encryption. This is dangerous!"),
                                action: {
                                    contact.obj.toggleEncryption(false)
                                }
                            )
                        ]
                    )
                } else if !contact.isMuc || (contact.isMuc && contact.mucType == kMucTypeGroup) {
                    if showWarning {
                        DDLogWarn("Showing omemo not supported alert for: \(self.contact)")
                        alertPrompt = AlertPrompt(
                            title: Text("No OMEMO keys found"),
                            message: Text("This contact may not support OMEMO encrypted messages. Please try to enable encryption again in a few seconds, if you think this is wrong."),
                            dismissLabel: Text("Disable Encryption")
                        ) {
                            contact.obj.toggleEncryption(false)
                        }
                    } else {
                        DDLogInfo("Trying to fetch omemo keys for: \(self.contact)")

                        // we won't do this twice, because the user won't be able to change isEncrypted to YES,
                        // unless we have omemo devices for that contact
                        showPromisingLoadingOverlay(overlay, headlineView:Text("Loading OMEMO keys"), descriptionView:Text("")).done {
                            // request omemo devicelist
                            account.omemo.subscribeAndFetchDevicelistIfNoSessionExists(forJid:contact.contactJid)
                        }
                    }
                }
            }
        }
#endif
    }

    private func loadChatBackground() {
        var background: UIImage? = MLImageManager.sharedInstance().getBackgroundFor(self.contact.obj)
        // VELO: senza uno sfondo per questo contatto vale quello di Aspetto (foto, disegno, sfumato o tinta unita)
        if background == nil {
            background = VeloTheme.currentChatBackground
        }
        self.backgroundImage = background
        self.veloPalette = VeloTheme.current
    }

    //VELO: i colori della chat vengono dal tema (Aspetto / Personalizza)
    private func veloChatColors() -> ChatTheme.Colors {
        let p = veloPalette
        let input = p.dark ? p.received : VeloRGB(0xFFFFFF)
        return ChatTheme.Colors(
            mainBG: p.wall.color,
            mainTint: p.tintOnPage.color,
            mainText: p.page.onColor.color,
            mainCaptionText: p.page.onColor.color.opacity(0.6),
            messageMyBG: p.sent.color,
            messageMyText: p.onSent.color,
            messageMyTimeText: p.onSent.color.opacity(0.6),
            messageFriendBG: p.received.color,
            messageFriendText: p.onReceived.color,
            messageFriendTimeText: p.onReceived.color.opacity(0.6),
            messageSystemBG: p.received.color.opacity(0.85),
            messageSystemText: p.onReceived.color,
            messageSystemTimeText: p.onReceived.color.opacity(0.6),
            inputBG: input.color,
            inputText: input.onColor.color,
            inputPlaceholderText: input.onColor.color.opacity(0.45),
            inputSignatureBG: input.color,
            inputSignatureText: input.onColor.color,
            inputSignaturePlaceholderText: input.onColor.color.opacity(0.45),
            menuBG: p.page.color,
            menuText: p.page.onColor.color,
            sendButtonBackground: p.tintOnPage.color
        )
    }

    private func sendChatState(isTyping: Bool) {
        // Do not send when the user disabled the feature
        guard chatViewDefaultsDB.sendLastChatState else {
            return
        }

        // Changed state? --> send typing notification
        if isTyping != self.isTyping {
            DDLogVerbose("Sending chatstate isTyping=\(isTyping)")
            MLXMPPManager.sharedInstance().sendChatState(isTyping, to:self.contact.obj)
        }

        // Set internal state
        self.isTyping = isTyping

        // Cancel old timer if existing
        typingTimer?.invalidate()

        // Start new timer if we are currently typing
        if isTyping {
            typingTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: false) { _ in
                // No typing interaction in 5 seconds? --> send out active chatstate (e.g. typing ended)
                if self.isTyping {
                    self.isTyping = false
                    DDLogVerbose("Sending chatstate isTyping=false");
                    MLXMPPManager.sharedInstance().sendChatState(false, to:self.contact.obj)
                }
            }
        }
    }

    private func findOldestStanzaId() -> String? {
        //not all messages in history db have a stanzaId (messages sent by this monal instance won't have one for example)
        //--> search for the oldest message having a stanzaId and use that one
        for msg in self.messages {
            if msg.innerMessage.obj.stanzaId != nil {
                DDLogVerbose("Found oldest stanzaId in currently displayed messages: \(String(describing:msg.innerMessage.obj.stanzaId))")
                return msg.innerMessage.stanzaId
            }
        }

        //history database for this contact is completely empty, use global last stanza id for this mam archive
        if self.contact.isMuc {
            return DataLayer.sharedInstance().lastStanzaId(forMuc:self.contact.contactJid, andAccount:self.account.accountID)
        }
        else {
            return DataLayer.sharedInstance().lastStanzaId(forAccount:self.account.accountID);
        }
    }

    private func loadHistory() {
        guard !self.isLoadingMamHistory else {
            DDLogDebug("Not going to load more history because a backscrolling mam query is ongoing for this chat")
            // Don't allow concurrent backscrolling mam fetches.
            // And don't allow loading history from the DB while an mam query is ongoing;
            // this prevents potential message duplication: if a DB history fetch is triggered after the mam query
            // has written some messages to the DB but before it has returned the results, those messages will be
            // inserted twice in the ChatView.
            return
        }
        var beforeId: NSNumber? = nil
        if !messages.isEmpty {
            beforeId = messages[0].innerMessage.messageDBId
        }
        //VELO: le storie stanno nella barra sopra le chat, non nella chat
        let oldMessages: [ChatViewMessage] = (DataLayer.sharedInstance().messages(forContact:contact.contactJid, forAccount:contact.accountID, beforeMsgHistoryID:beforeId) as! [MLMessage])
            .filter { !VeloMessageRules.isStory(account: $0.accountID, buddy: $0.buddyName, messageId: $0.messageId) }
            .map {ChatViewMessage($0)}
        //insert what we got from the db
        if !oldMessages.isEmpty {
            messages.insert(contentsOf: oldMessages, at:0)
        }

        // if we didn't get enough (or any) messages from the DB, try to get some from MAM
        if oldMessages.count < kMonalBackscrollingMsgCount && !contact.hasReachedMamArchiveTop {
            guard let oldestStanzaId = self.findOldestStanzaId() else {
                DDLogError("Couldn't find a stanzaId to perform a mam query with! (oldestStanzaId is nil)")
                return
            }
            
            // now try to load more (older) messages from mam
            DDLogVerbose("Loading more messages from mam before stanzaId \(oldestStanzaId)")
            self.isLoadingMamHistory = true
            firstly {
                self.account.setMAMQueryMostRecentFor(self.contact.obj, before: oldestStanzaId)
            }
            .done { returnedMessages in
                let returnedMessages = returnedMessages as! [MLMessage]
                DDLogVerbose("Got backscrolling mam response: \(returnedMessages.count) messages: \(String(describing:returnedMessages))")
                // When backscrolling in 1-1 chats, the oldest stanzaId may not correspond to the earliest
                // message we have, because messages we send don't have a stanzaId
                // but: those messages won't be returned by backscrolling, so no need to deduplicate them here
                self.messages = returnedMessages.map {ChatViewMessage($0)} + self.messages
            }
            .catch { error in
                alertPrompt = AlertPrompt(
                    title: Text("Could not fetch messages"),
                    message: Text(error.localizedDescription),
                    dismissLabel: Text("Close")
                )
            }
            .finally {
                self.isLoadingMamHistory = false
            }
        }
    }

    private func uploadAndSendFile(_ localFileURL: URL?, useMediaCompression: Bool = false) async {
        guard let localFileURL = localFileURL else {
            DDLogError("Couldn't get file location in order to upload it!")
            return
        }
        self.isUploadingFile = true
        do {
            localFileURL.startAccessingSecurityScopedResource()
            var url: String, mimeType: String, size: NSNumber
            let isImage = MLFiletransfer.getMimeType(ofOriginalFile: localFileURL.path).starts(with: "image/")
            if useMediaCompression && isImage && !chatViewDefaultsDB.uploadImagesOriginal,
                let image = UIImage(contentsOfFile: localFileURL.path) {
                // Use uploadUIImage to apply compression
                (url, mimeType, size) = try await MLFiletransfer.uploadUIImage(image, onAccount: self.account, withEncryption: self.contact.isEncrypted)
            } else {
                (url, mimeType, size) = try await MLFiletransfer.uploadFile(localFileURL, onAccount: self.account, withEncryption: self.contact.isEncrypted)
            }
            localFileURL.stopAccessingSecurityScopedResource()
            await MainActor.run {
                //VELO: visualizzazione singola accesa → <view-once/> per questa foto o video (lo prende xmpp.sendMessage)
                let isMedia = mimeType.hasPrefix("image/") || mimeType.hasPrefix("video/")
                let viewOnce = (isMedia && self.contact.isEncrypted) ? veloViewOnceArmed : nil
                if let viewOnce {
                    VeloMessageRules.setPendingViewOnce(account: self.account.accountID, jid: self.contact.obj.contactJid, seconds: viewOnce)
                }
                guard let newMLMessage = MLXMPPManager.sharedInstance().sendMessageAndAddToHistory(message: url, havingType: kMessageTypeFiletransfer, toContact: self.contact.obj, isEncrypted: self.contact.isEncrypted, uploadInfo: ["mimeType": mimeType, "size": size]) else {
                    self.isUploadingFile = false
                    return
                }
                if let viewOnce {
                    //anche qui, prima del segnaposto: l'invio puo' finire dopo (registrazione ripetuta, stessa chiave)
                    VeloMessageRules.registerViewOnce(account: self.account.accountID, buddy: self.contact.obj.contactJid, messageId: newMLMessage.messageId, seconds: viewOnce)
                }
                messages.append(ChatViewMessage(newMLMessage))
            }
        } catch {
            localFileURL.stopAccessingSecurityScopedResource()
            DDLogError("Couldn't upload file! error:  \(error.localizedDescription)")
            alertPrompt = AlertPrompt(
                title: Text("Could not upload file"),
                message: Text(error.localizedDescription),
                dismissLabel: Text("Close")
            )
        }
        self.isUploadingFile = false
    }

    //VELO: copia il file in una cartella temporanea, cancella subito messaggio e file, mostra la copia
    //(cosi' non si riapre nemmeno se l'app si chiude mentre e' aperta). Come VeloViewOnce dell'Android.
    private func veloOpenViewOnce(_ mlMessage: MLMessage, seconds: Int) {
        let maybeInfo: MLFiletransferInfo? = mlMessage.fileInfo
        guard mlMessage.messageType == kMessageTypeFiletransfer, let info = maybeInfo else {
            return
        }
        guard info.downloadState == .complete, let source = info.fileURL else {
            MLFiletransfer.downloadFile(forHistoryID: mlMessage.messageDBId)
            alertPrompt = AlertPrompt(
                title: Text("Scaricamento in corso"),
                message: Text("La foto si sta scaricando: riprova tra qualche secondo."),
                dismissLabel: Text("OK")
            )
            return
        }
        let isVideo = info.isVideo
        let ext = isVideo ? ((info.mimeType ?? "").contains("quicktime") ? "mov" : "mp4") : "img"
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("velo-once-\(UUID().uuidString).\(ext)")
        do {
            try FileManager.default.copyItem(at: source, to: copy)
        } catch {
            DDLogError("VELO: view-once copy failed: \(error)")
            return
        }
        VeloMessageRules.forgetViewOnce(account: mlMessage.accountID, buddy: mlMessage.buddyName, messageId: mlMessage.messageId)
        let historyId = mlMessage.messageDBId
        Task.detached(priority: .userInitiated) {
            mlMessage.deleteLocally()
        }
        messages.removeAll(where: { $0.innerMessage.obj.messageDBId == historyId })
        MLNotificationQueue.current().post(
            name: Notification.Name(kMonalContactRefresh),
            object: self.account,
            userInfo: ["contact": self.contact.obj]
        )
        veloViewOnce = VeloViewOnceItem(url: copy, isVideo: isVideo, seconds: seconds)
    }

    var body: some View {
        ExyteChatView(messages: messages, chatType: .conversation, replyMode: .quote) { draft in
            if !draft.medias.isEmpty || draft.recording != nil || !draft.files.isEmpty {
                Task {
                    if draft.recording != nil {
                        await uploadAndSendFile(draft.recording!.url)
                    }
                    for media in draft.medias {
                        let localFileURL = await media.getURL()
                        await uploadAndSendFile(localFileURL, useMediaCompression: true)
                    }
                    for file in draft.files {
                        // We don't want to compress media selected using the file picker
                        await uploadAndSendFile(file.localURL, useMediaCompression: false)
                    }
                }
            }
            if !draft.text.isEmpty {
                guard let newMLMessage = MLXMPPManager.sharedInstance().sendMessageAndAddToHistory(message: draft.text, havingType: kMessageTypeText, toContact: self.contact.obj, isEncrypted: self.contact.isEncrypted, uploadInfo: nil) else {
                    return
                }
                messages.append(ChatViewMessage(newMLMessage))
                //VELO: un messaggio di testo spegne la visualizzazione singola, come la Android
                if veloViewOnceArmed != nil {
                    veloViewOnceArmed = nil
                    VeloMessageRules.setViewOnceArmed(nil, account: self.account.accountID, jid: self.contact.obj.contactJid)
                }
                sendChatState(isTyping: false)
                // Clear the draft to show the newly sent message in active chats
                DispatchQueue.global(qos: .userInitiated).async {
                    DataLayer.sharedInstance().saveMessageDraft(self.contact.contactJid, forAccount:self.account.accountID, withComment:"")
                }
            }
            if let location = draft.staticLocation {
                let messageText = "geo:\(location.latitude),\(location.longitude)"
                guard let newMLMessage = MLXMPPManager.sharedInstance().sendMessageAndAddToHistory(message: messageText, havingType: kMessageTypeGeo, toContact: self.contact.obj, isEncrypted: self.contact.isEncrypted, uploadInfo: nil) else {
                    return
                }
                messages.append(ChatViewMessage(newMLMessage))
            }
        } messageMenuAction: { (action: MessageAction, defaultActionClosure, message) in
            let mlMessage = (message as! ChatViewMessage).innerMessage.obj
            let messageDBId = mlMessage.messageDBId
            switch action {
                case .copy:
                    defaultActionClosure(message, .copy)
                case .edit:
                    defaultActionClosure(message, .edit { editedText in
                        Task { @MainActor in
                            self.account.sendMessage(editedText,
                                                     to: self.contact.obj,
                                                     isEncrypted: self.contact.isEncrypted || mlMessage.encrypted,
                                                     isUpload: false,
                                                     andMessageId: UUID().uuidString,
                                                     withLMCId: mlMessage.messageId)

                            // Don't block the main thread while writing to the DB
                            await Task.detached(priority: .userInitiated) {
                                DataLayer.sharedInstance().updateMessageHistory(messageDBId, withText: editedText)
                            }.value

                            MLNotificationQueue.current().post(
                                name: Notification.Name(kMonalUpdatedMessageNotice),
                                object: self.account,
                                userInfo: [
                                    "message": mlMessage,
                                    "contact": self.contact.obj,
                                    "LMCReplaced": true,
                                    "correctedText": editedText,
                                    "reactionsUpdate": false
                                ]
                            )
                        }
                    })
                case .retract:
                    self.account.retractMessage(mlMessage)
                case .moderate:
                    messageToModerate = mlMessage
                case .ack:
                    veloAckTarget = mlMessage
                case .translate:
                    veloTranslate = VeloTranslateItem(text: message.text)
                case .transcribe:
                    if let url = (mlMessage.fileInfo as MLFiletransferInfo?)?.fileURL {
                        veloTranscript = VeloTranscriptItem(file: url)
                    }
                case .vote:
                    if let poll = VeloPoll.parse(mlMessage.messageText) {
                        veloPollVote = VeloPollVoteItem(id: mlMessage.messageDBId, message: mlMessage, poll: poll)
                    }
                case .openOnce:
                    veloOpenViewOnce(mlMessage, seconds: (message as! ChatViewMessage).veloViewOnceSeconds ?? 0)
                case .delete:
                    Task { @MainActor in
                        await Task.detached(priority: .userInitiated) {
                            mlMessage.deleteLocally()
                        }.value

                        self.messages.removeAll(where: {$0.id == message.id})
                        // Update active chats if necessary
                        MLNotificationQueue.current().post(
                            name: Notification.Name(kMonalContactRefresh),
                            object: self.account,
                            userInfo: ["contact": self.contact.obj]
                        )
                    }
                case .resend:
                    // Explicitly schedule this on the main thread, to ensure the update to confirmationPrompt happens.
                    // This is needed for some reason, despite this code being already on the main thread.
                    Task { @MainActor in
                        self.confirmationPrompt = ConfirmationPrompt(
                            title: Text("Retry sending message?"),
                            message: Text("This message failed to send (\(mlMessage.errorType ?? "unknown error")): \(mlMessage.errorReason ?? "unknown reason")"),
                            buttons: [
                                .default(
                                    Text("Retry"),
                                    action: {
                                        Task { @MainActor in
                                            let messageId = mlMessage.messageId
                                            await Task.detached(priority: .userInitiated) {
                                                DataLayer.sharedInstance().clearError(ofMessageId: messageId)
                                            }.value

                                            mlMessage.errorType = ""
                                            mlMessage.errorReason = ""
                                            let isUpload = mlMessage.messageType == kMessageTypeFiletransfer
                                            let isEncrypted = mlMessage.encrypted || self.contact.isEncrypted
                                            self.account.sendMessage(mlMessage.messageText,
                                                                     to: self.contact.obj,
                                                                     isEncrypted: isEncrypted,
                                                                     isUpload: isUpload,
                                                                     andMessageId: mlMessage.messageId)
                                            MLNotificationQueue.current().post(
                                                name: Notification.Name(kMLMessageSentToContact),
                                                object: self.account,
                                                userInfo: ["contact": self.contact.obj]
                                            )
                                        }
                                    }
                                ),
                                .cancel(
                                    Text("Cancel"),
                                    action: { }
                                )
                            ]
                        )
                    }
            }
        }
        /*
        .swipeActions(edge: .leading, performsFirstActionWithFullSwipe: true, items: [
            SwipeAction(action: { (message, defaultActionClosure) in
                defaultActions(message, .reply)
            }, activeFor: { !$0.user.isCurrentUser }, background: .blue) {
                VStack {
                    Image(systemName: "arrowshape.turn.up.left")
                        .imageScale(.large)
                        .foregroundStyle(.white)
                        .frame(height: 30)
                    Text("Reply")
                        .foregroundStyle(.white)
                        .font(.footnote)
                }
            }
        ])
        */
        .onMessageReaction(didReactTo: { message, reaction in
            let mlMessage = (message as! ChatViewMessage).innerMessage.obj
            switch reaction.type {
                case .emoji(let emoji):
                    var currentReactions: NSMutableOrderedSet = []
                    for reactionsInfo in mlMessage.reactions {
                        if reactionsInfo.contact.isSelf {
                            currentReactions = NSMutableOrderedSet(orderedSet: reactionsInfo.reactions)
                        }
                    }
                    if currentReactions.contains(emoji) {
                        currentReactions.remove(emoji)
                    } else {
                        currentReactions.add(emoji)
                    }
                    self.account.sendReactions(currentReactions, for:mlMessage)
            }
        }, canReactTo: { message in
            //don't allow reactions in mucs without occupant-id support
            let mlMessage = (message as! ChatViewMessage).innerMessage.obj
            let retval = !mlMessage.isMuc || 
                (mlMessage.stanzaId != nil && self.account.mucProcessor.getRoomFeatures(forMuc:mlMessage.chatContact.contactJid).contains("urn:xmpp:occupant-id:0"))
            DDLogDebug("Checking if we can react to: \(String(describing:mlMessage)) --> \(String(describing:retval))")
            return retval
        })
        .setAvailableInputs([.text, .audio, .media, .file, .staticLocation])
        .autoFocusTextInputOnChatOpen(chatViewDefaultsDB.showKeyboardOnChatOpen)
        .showUsername(contact.isMuc)
        //VELO: testi della chat in italiano
        .localization(ChatLocalization(
            inputPlaceholder: "Scrivi un messaggio…",
            signatureText: "Aggiungi una didascalia…",
            cancelButtonText: "Annulla",
            recentToggleText: "Recenti",
            waitingForNetwork: "In attesa della rete",
            recordingText: "Registrazione…",
            replyToText: "Rispondi a",
            attachMediaText: "Foto e video",
            attachFileText: "File",
            attachGifText: "GIF",
            attachCameraText: "Fotocamera",
            attachLocationText: "Posizione",
            missingLocationPermissionTitle: "Serve l'accesso alla posizione",
            missingLocationPermissionText: "Velo non può leggere la posizione. Puoi permetterlo nelle impostazioni di privacy del telefono.",
            sendLocationText: "Invia questa posizione",
            shareLiveLocationText: "Condividi la posizione in tempo reale",
            stopSharingLocationText: "Smetti di condividere",
            liveLocationText: "Posizione in tempo reale",
            liveLocationEndedText: "Posizione in tempo reale terminata",
            liveLocationUpdatedJustNowText: "aggiornata adesso",
            liveLocationUpdatedMinutesAgoFormat: "aggiornata %d min fa",
            openInMapsText: "Apri in Mappe",
            unknownSize: "Dimensione sconosciuta",
            unknownFileType: "Tipo di file sconosciuto"
        ))
        .tapAvatarClosure { user, _ in
            inputText += "\(user.name), "
        }
        .linkPreviewsEnabled(chatViewDefaultsDB.showURLPreview)
        .inputViewText($inputText)
        .checkFileSizeClosure { file in
            MLFiletransfer.checkMimeTypeAndSize(forHistoryID: Int(file.id)! as NSNumber)
        }
        .downloadFileClosure { file in
            MLFiletransfer.downloadFile(forHistoryID: Int(file.id)! as NSNumber)
        }
        .filePreviewHardlinksDirectory(HelperTools.filePreviewHardlinksDirectory())
        .enableLoadMore(offset: 10) {
            loadHistory()
        }
        .chatTheme(
            ChatTheme(
                colors: veloChatColors(),
                images: self.backgroundImage != nil ?
                    .init(background: ChatTheme.Images.Background(Image(uiImage: self.backgroundImage!))) :
                    .init()
            )
        )
        .fullScreenCover(item: $veloViewOnce) { item in
            VeloViewOnceViewer(item: item)
        }
        .veloApply { veloChatSheets($0) }
        .sheet(item: $selectedContactForContactDetails) { selectedContact in
            AnyView(AddTopLevelNavigation(withDelegate:nil, to:ContactDetails(delegate:nil, contact:selectedContact)))
        }
        //TODO: modernize action sheet usage in all other swiftui files to be in line with this implementation here
        //TODO: e.g. same usage like alert prompt below
        .actionSheet(isPresented: $confirmationPrompt.optionalMappedToBool()) {
            ActionSheet(title: confirmationPrompt!.title, message: confirmationPrompt!.message, buttons: confirmationPrompt!.buttons)
        }
        //TODO: modernize alert prompt usage in all other swiftui files to be in line with this implementation here
        //TODO: e.g. non-hardcoded dismiss button text and usage of optionalMappedToBool and dismissCallback
        //somehow the order of alert modifiers is important: they have to come after all sheet modifiers
        .alert(isPresented: $alertPrompt.optionalMappedToBool()) {
            let callback = alertPrompt!.dismissCallback
            return Alert(title: alertPrompt!.title, message: alertPrompt!.message, dismissButton:.default(alertPrompt!.dismissLabel, action: {
                if let callback = callback {
                    callback()
                }
            }))
        }
        .richAlert(isPresented: $messageToModerate, title:Text("Moderating message")) { mlMessage in
            VStack(alignment: .leading) {
                Text("Enter the moderation reason:")
                TextField(NSLocalizedString("Spam", comment: "placeholder for the message moderation reason"), text: $moderationReason, onEditingChanged: { isEditingReason = $0 })
                .submitLabel(.continue)
                .addClearButton(isEditing: isEditingReason, text: $moderationReason)
                
                if let _ = mlMessage.participantJid {
                    Toggle(isOn: $blockOnModeration) {
                        Text("Block this user")
                    }
                }
            }.textFieldStyle(.roundedBorder)
        } buttons: { mlMessage in
            Button(action: {
                let promise = showPromisingLoadingOverlay(self.overlay, headline: "Retracting message", description: "") {
                    self.account.moderateMessage(mlMessage, withReason: moderationReason)
                    // Reset moderationReason to its default value only after the moderation was sent
                    // (`promise` executes after the rest of the `action` closure. So we don't want to
                    // reset moderationReason when the alert is dismissed like other State variables,
                    // because the moderation isn't sent yet at that point.)
                    moderationReason = "Spam"
                    return Guarantee.value(())
                }
                if blockOnModeration, let participantJid = mlMessage.participantJid {
                    let _ = promise.done { _ in
                        showPromisingLoadingOverlay(self.overlay, headlineView: Text("Blocking user"), descriptionView: Text("Blocking \(HelperTools.veloShortJid(participantJid))")) {
                            DDLogVerbose("Changing affiliation of \(participantJid) to: \(String(describing:kMucAffiliationOutcast))...")
                            return account.mucProcessor.setAffiliation(kMucAffiliationOutcast, ofUser:participantJid, inMuc:contact.obj.contactJid).toTypedPromise()
                        }.catch { error in
                            alertPrompt = AlertPrompt(
                                title: Text("Error blocking user!"),
                                message: Text(error.localizedDescription),
                                dismissLabel: Text("Close")
                            )
                        }
                    }
                }
                // Reset the State variables (except moderationReason) to their default values, as the alert is dismissed
                messageToModerate = nil
                blockOnModeration = true
            }) {
                Text("Moderate")
                    .foregroundColor(.red)
                    .frame(maxWidth: .infinity)
            }
            
            Button(action: {
                messageToModerate = nil
                moderationReason = "Spam"
                blockOnModeration = true
            }) {
                Text("Cancel")
                    .foregroundColor(.accentColor)
                    .fontWeight(.bold)
                    .frame(maxWidth: .infinity)
            }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                //make sure to take all space available, otherwise we'll get aligned to the center
                //of the navigation bar instead of the leading edge
                ZStack {
                    Color.clear
                    
                    HStack {
                        Button {
                            selectedContactForContactDetails = contact
                        } label: {
                            HStack {
                                Image(uiImage: contact.avatar)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 35, height: 35)

                                VStack(alignment: .leading, spacing: 0) {
                                    Text(contact.contactDisplayName as String)
                                        .fontWeight(.semibold)
                                        .font(.headline)
                                        .foregroundColor(veloPalette.onBar.color)
                                    
                                    if (contact.isTyping as Bool) {
                                        Text("Sta scrivendo…")
                                            .font(.footnote)
                                            .foregroundColor(veloPalette.onBar.color.opacity(0.75))
                                    } else {
                                        //VELO: sotto il nome "● Tor · Cifrata post-quantistica", come la Velo Android
                                        HStack(spacing: 4) {
                                            Circle().fill(veloTorStatus.color).frame(width: 7, height: 7)
                                            Text("Tor").fontWeight(.semibold)
                                            if !contact.isMuc && account.omemo.veloPQHasDevices(for: contact.obj.contactJid) {
                                                Text("· Cifrata post-quantistica")
                                            }
                                        }
                                        .font(.footnote)
                                        .lineLimit(1)
                                        .foregroundColor(veloPalette.onBar.color.opacity(0.85))
                                    }
                                }
                            }
                        }
                        // When used in the toolbar, the default button style doesn't have any size constraints.
                        // => use a different button style to ensure the truncation of long contact names.
                        .buttonStyle(.borderless)
                        Spacer()
                    }
                }
            }
            
            ToolbarItemGroup(placement: .topBarTrailing) {
                ProgressView()
                    .tint(veloPalette.onBar.color)
                    .opacity(isLoadingMamHistory || isUploadingFile ? 1 : 0)

                //VELO: un solo pulsante (orologio) per messaggi a tempo e visualizzazione singola: con due pulsanti
                //la barra non ci stava piu' e iOS nascondeva quello della chiamata
                if !(contact.isMuc || contact.isSelf) {
                    Menu {
                        Section("I messaggi nuovi spariscono dopo") {
                            ForEach(VeloMessageRules.timerChoices, id: \.self) { seconds in
                                Button {
                                    veloTimer = seconds
                                    VeloMessageRules.setSendTimer(seconds, account: account.accountID, jid: contact.obj.contactJid)
                                } label: {
                                    if veloTimer == seconds {
                                        Label(VeloMessageRules.timerLabel(seconds), systemImage: "checkmark")
                                    } else {
                                        Text(VeloMessageRules.timerLabel(seconds))
                                    }
                                }
                            }
                        }
                        //VELO: sondaggio come la Velo Android (si vota con le reazioni, che viaggiano solo nella busta PQ)
                        Section("Invia") {
                            veloSendMenuItems
                        }
                        //prossime foto e video a visualizzazione singola (come la Velo Android), solo verso chi ha Velo PQ
                        if account.omemo.veloPQHasDevices(for: contact.obj.contactJid) {
                            Section("Prossime foto e video") {
                                ForEach(VeloMessageRules.viewOnceChoices, id: \.self) { seconds in
                                    Button {
                                        veloViewOnceArmed = seconds
                                        VeloMessageRules.setViewOnceArmed(seconds, account: account.accountID, jid: contact.obj.contactJid)
                                    } label: {
                                        let title = seconds == 0 ? "Singola visione" : "Visibile \(seconds) secondi"
                                        if veloViewOnceArmed == seconds {
                                            Label(title, systemImage: "checkmark")
                                        } else {
                                            Text(title)
                                        }
                                    }
                                }
                                Button {
                                    veloViewOnceArmed = nil
                                    VeloMessageRules.setViewOnceArmed(nil, account: account.accountID, jid: contact.obj.contactJid)
                                } label: {
                                    if veloViewOnceArmed == nil {
                                        Label("Non eliminare", systemImage: "checkmark")
                                    } else {
                                        Text("Non eliminare")
                                    }
                                }
                            }
                        }
                    } label: {
                        Image(systemName: (veloTimer > 0 || veloViewOnceArmed != nil) ? "timer.circle.fill" : "timer")
                            .foregroundColor(veloPalette.onBar.color)
                    }
                }

                //VELO: sondaggio nei gruppi privati con membri Velo PQ (nelle chat singole sta nel menu dell'orologio)
                if contact.isMuc && contact.mucType == kMucTypeGroup {
                    Menu {
                        veloSendMenuItems
                    } label: {
                        Image(systemName: "plus.circle").foregroundColor(veloPalette.onBar.color)
                    }
                    .accessibilityLabel("Invia altro")
                }

                if ownRole == kMucRoleVisitor {
                    Button {
                        let _ = showPromisingLoadingOverlay(overlay, headline:"Requesting Voice") {
                            Guarantee { $0(contact.obj.account?.mucProcessor.requestVoice(inMuc:contact.obj.contactJid)) }
                        }
                    } label: {
                        Image(systemName: "lightbulb").foregroundColor(veloPalette.onBar.color)
                    }
                }
                
                if contact.isMuc && ownRole == kMucRoleModerator && voiceRequests.count > 0 {
                    Button {
                        //TODO: open sheet with voice requests
                    } label: {
                        Image(systemName: "questionmark.bubble").foregroundColor(veloPalette.onBar.color)
                    }
                }
                
                if !(contact.isMuc || contact.isSelf) {
                    Button {
                        let activeChats = (UIApplication.shared.delegate as! MonalAppDelegate).activeChats!
                        if voipProcessor.obj.getActiveCall(with:contact.obj) == nil && !DataLayer.sharedInstance().checkCap("urn:xmpp:jingle-message:0", forUser:contact.contactJid, onAccountID:contact.accountID) {
                            confirmationPrompt = ConfirmationPrompt(
                                title: Text("Missing Call Support"),
                                message: Text("Your contact may not support calls. Your call might never reach its destination."),
                                buttons: [
                                    .default(
                                        Text("Try nevertheless"),
                                        action: {
                                            activeChats.call(contact.obj, withUIKitSender:nil)
                                        }
                                    ),
                                    .cancel(
                                        Text("Cancel"),
                                        action: { }
                                    )
                                ]
                            )
                        } else {
                            activeChats.call(contact.obj, withUIKitSender:nil)
                        }
                    } label: {
                        if (voipProcessor.activeCalls as [MLCall]).contains(where:{ $0.isEqual(to:contact.obj) }) {
                            Image(systemName: "phone.connection.fill").foregroundColor(veloPalette.onBar.color)
                        } else {
                            Image(systemName: "phone.fill").foregroundColor(veloPalette.onBar.color)
                        }
                    }
                }
                
                Button {
                    guard !HelperTools.isContactBlacklistedForEncryption(contact.obj) else {
                        return
                    }
                    if contact.isEncrypted {
                        DDLogVerbose("Showing should disable encryption confirmation...")
                        showShouldDisableEncryptionConfirmation(true)
                    } else {
                        showCannotEncryptAlert(!contact.obj.toggleEncryption(true))
                    }
                } label: {
                    if contact.isEncrypted {
                        Label {
                            Text("Messages are encrypted")
                        } icon: {
                            Image(systemName: "lock.fill").foregroundColor(veloPalette.onBar.color)
                        }
                    } else {
                        Label {
                            Text("Messages are NOT encrypted")
                        } icon: {
                            Image(systemName: "lock.open.fill")
                                .foregroundColor(.red)
                        }
                    }
                }
                .disabled(
                    //disable encryption button on unsupported muc types
                    (contact.isMuc && contact.mucType != kMucTypeGroup) ||
                    //disable encryption button for special jids
                    HelperTools.isContactBlacklistedForEncryption(contact.obj)
                )
            }
        }
        .toolbarRole(.editor)       //make sure to never show the title of the previous view in the back bar button
        .canContainExternalLinks()
        .addLoadingOverlay(overlay)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            MLNotificationManager.sharedInstance().currentContact = self.contact.obj
            loadChatBackground()

            checkOmemoSupport(withAlert:false)
            veloTimer = VeloMessageRules.sendTimer(account: account.accountID, jid: contact.obj.contactJid)
            veloViewOnceArmed = VeloMessageRules.viewOnceArmedSeconds(account: account.accountID, jid: contact.obj.contactJid)
            let messageDraft = DataLayer.sharedInstance().loadMessageDraft(self.contact.contactJid, forAccount:self.account.accountID)
            if let messageDraft, !messageDraft.isEmpty {
                self.inputText = messageDraft
            }
            loadHistory()
            if self.contact.obj.isMuc {
                ownRole = DataLayer.sharedInstance().getOwnRole(inGroupOrChannel: contact.obj) ?? kMucRoleNone
                voiceRequests = DataLayer.sharedInstance().getVoiceRequests(forRoom:contact.obj) as! [[String: AnyObject]]
            }
            ChatViewHelpers.refreshCounter(for: self.contact.obj)
        }
        .onDisappear {
            // When the split view is active, selecting different chats results in the old
            // view's onDisappear executing after the new view's onAppear, thus erroneously
            // making currentContact always nil.
            // This if statement ensures currentContact has the correct value.
            if MLNotificationManager.sharedInstance().currentContact == self.contact.obj {
                MLNotificationManager.sharedInstance().currentContact = nil
            }
            messageInsertionTimer?.invalidate()
            sendChatState(isTyping: false)
            DispatchQueue.global(qos: .userInitiated).async {
                DataLayer.sharedInstance().saveMessageDraft(self.contact.contactJid, forAccount:self.account.accountID, withComment:self.inputText)
                // Update active chats to show the new draft
                MLNotificationQueue.current().post(
                    name: Notification.Name(kMonalContactRefresh),
                    object: self.account,
                    userInfo: ["contact": self.contact.obj]
                )
            }
        }
        .onChange(of: inputText) { oldValue, newValue in
            // Don't send a typing notification if the only change is deletion of characters from the end.
            // This results in better UX, and avoids sending a typing notification after the automatic
            // clearing of the input text when sending a message.
            if oldValue.count > newValue.count && oldValue.starts(with: newValue) {
                return
            }
            // Workaround to avoid sending a typing notification when inserting the draft on chat open.
            // Side-effect: if the user pastes from the clipboard while the input text is empty, a typing
            // notification won't be sent unless they type more characters.
            if oldValue.isEmpty && newValue.count > 1 {
                return
            }
            sendChatState(isTyping: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name(kMonalOmemoFetchingStateUpdate)).receive(on: RunLoop.main)) { notification in
            if let xmppAccount = notification.object as? xmpp, let notificationJid = notification.userInfo?["jid"] as? String {
                if xmppAccount.accountID == contact.accountID && notificationJid == contact.contactJid {
                    DDLogDebug("Got omemo fetching update: \(contact) --> \(String(describing:notification.userInfo))")
                    //VELO: avviso solo a ricerche finite (vecchio OMEMO e PQ)
                    if let isFetching = (notification.userInfo?["isFetching"] as? Bool), !isFetching {
                        //recheck support and show alert if needed
                        DDLogVerbose("Rechecking omemo support with alert, if needed...")
                        checkOmemoSupport(withAlert:true)
                    }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name(kMonalNewMessageNotice)).receive(on: RunLoop.main)) { notification in
            DDLogVerbose("ChatView got new message notice \(String(describing:notification.userInfo))")

            guard let message = notification.userInfo?["message"] as? MLMessage else {
                unreachable("kMonalNewMessageNotice notification without message!")
            }
            if message.isEqual(self.contact.obj) && !VeloMessageRules.isStory(account: message.accountID, buddy: message.buddyName, messageId: message.messageId) {
                // Don't insert based on delay timestamp because that would make it possible to fake history entries.
                // Insert new messages in batches to work around https://github.com/exyte/Chat/issues/223
                queuedNewMessages.append(ChatViewMessage(message))
                if messageInsertionTimer == nil {
                    messageInsertionTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: false) { _ in
                        messages.append(contentsOf: queuedNewMessages)
                        queuedNewMessages.removeAll(keepingCapacity: true)
                        messageInsertionTimer = nil
                    }
                    messageInsertionTimer?.tolerance = 0.04
                }
            }
            ChatViewHelpers.refreshCounter(for: self.contact.obj)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name(kMonalRefresh)).receive(on: RunLoop.main)) { notification in
            ChatViewHelpers.refreshCounter(for: self.contact.obj)
            voiceRequests = DataLayer.sharedInstance().getVoiceRequests(forRoom:contact.obj) as! [[String: AnyObject]]
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name(kMonalMucOwnAffiliationOrRoleChanged)).receive(on: RunLoop.main)) { notification in
            guard let mucContact = notification.userInfo?["contact"] as? MLContact else {
                unreachable("kMonalMucOwnAffiliationOrRoleChanged notification without contact!")
            }
            if self.contact.obj.isMuc && mucContact.isEqual(self.contact.obj) {
                voiceRequests = DataLayer.sharedInstance().getVoiceRequests(forRoom:contact.obj) as! [[String: AnyObject]]
                ownRole = DataLayer.sharedInstance().getOwnRole(inGroupOrChannel: contact.obj) ?? kMucRoleNone
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name(kMonalMucVoiceRequestsUpdated)).receive(on: RunLoop.main)) { notification in
            guard let mucContact = notification.userInfo?["contact"] as? MLContact else {
                unreachable("kMonalMucVoiceRequestsUpdated notification without contact!")
            }
            if mucContact.isEqual(self.contact.obj) {
                voiceRequests = DataLayer.sharedInstance().getVoiceRequests(forRoom:contact.obj) as! [[String: AnyObject]]
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name(kMonalContactHistoryCleared)).receive(on: RunLoop.main)) { notification in
            DDLogVerbose("ChatView got history cleared notice \(String(describing:notification.userInfo))")
            guard let contact = notification.userInfo?["contact"] as? MLContact else {
                unreachable("Notification without contact")
            }
            if contact.isEqual(self.contact.obj) {
                self.messages = []
                //VELO: dopo un "cancella per entrambi" restano i messaggi successivi
                if notification.userInfo?["veloReload"] != nil {
                    loadHistory()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name(VeloMessageRules.expiredNotification)).receive(on: RunLoop.main)) { notification in
            if let historyId = notification.userInfo?["historyId"] as? NSNumber {
                messages.removeAll(where: { $0.innerMessage.obj.messageDBId == historyId })
                queuedNewMessages.removeAll(where: { $0.innerMessage.obj.messageDBId == historyId })
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name(kMonalBackgroundChanged)).receive(on: RunLoop.main)) { notification in
            loadChatBackground()
        }
        .onReceive(NotificationCenter.default.publisher(for: VeloTheme.changedNotification).receive(on: RunLoop.main)) { _ in
            loadChatBackground()
        }
        .onReceive(Publishers.Merge(
            NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification).receive(on: RunLoop.main),
            NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification).receive(on: RunLoop.main)
        )) { notification in
            DDLogVerbose("ChatView of chat \(contact.obj.contactJid) received \(notification.name.rawValue)")
            sendChatState(isTyping: false)
            DispatchQueue.global(qos: .userInitiated).async {
                DataLayer.sharedInstance().saveMessageDraft(self.contact.contactJid, forAccount:self.account.accountID, withComment:self.inputText)
                // Update active chats to show the new draft
                MLNotificationQueue.current().post(
                    name: Notification.Name(kMonalContactRefresh),
                    object: self.account,
                    userInfo: ["contact": self.contact.obj]
                )
            }
        }
    }
}

class ChatViewMessage: ExyteChat.Message {
    @ObservedObject var chatViewDefaultsDB = ChatViewDefaultsDB()
    let innerMessage: ObservableKVOWrapper<MLMessage>
    let fileInfo: ObservableKVOWrapper<MLFiletransferInfo>?
    private var subscriptions: Set<AnyCancellable> = Set()
    //VELO: nil se non e' a visualizzazione singola, altrimenti i secondi dopo l'apertura (0 = finche' non la chiudi)
    let veloViewOnceSeconds: Int?
    override var text: String {
        if let seconds = veloViewOnceSeconds {
            if !innerMessage.obj.inbound {
                //VELO: chi manda tiene solo un segnaposto, come la Android (velo_view_once_sent / _sent_seconds)
                return seconds == 0 ? "📷 Inviata a visualizzazione singola" : "📷 Inviata · visibile \(seconds) secondi"
            }
            return "👁 Visualizzazione singola · tieni premuto e scegli «Apri (una volta)»"
        }
        if self.staticLocation != nil {
            return ""
        } else if innerMessage.messageType == kMessageTypeFiletransfer && fileInfo != nil {
            return ""
        }
        return innerMessage.retracted ? "Messaggio eliminato" : innerMessage.messageText
    }
    override var hasText: Bool {
        return !text.isEmpty
    }
    override var attributedText: AttributedString {
        get {
            // Keep outgoing links in the same color as outgoing text (white) for readability
            let linkColor: Color = self.user.isCurrentUser ? .white : .accentColor

            if innerMessage.messageType == kMessageTypeGeo && !chatViewDefaultsDB.showGeoLocation {
                // Link to OpenStreetMap as a fallback for geo messages when inline maps are disabled
                if let location = StaticLocation(geoURIString: innerMessage.obj.messageText),
                    let url = URL(string: "https://www.openstreetmap.org/?mlat=\(location.latitude)&mlon=\(location.longitude)&zoom=15") {
                    var attributed = AttributedString(text)
                    attributed.link = url
                    attributed.underlineStyle = .single
                    attributed.foregroundColor = linkColor
                    return attributed
                }
            }
            return text.linkify(linkColor: linkColor)
        }
        set {}
    }
    override var encrypted: Bool {
        get {
            return innerMessage.encrypted
        }
        set {}
    }
    override var status: Status? {
        get {
            // Incoming messages shouldn't have a status
            if innerMessage.inbound {
                return nil
            }
            let errorType = innerMessage.errorType as String?
            let isError = errorType != nil && !errorType!.isEmpty
            switch(innerMessage) {
                case let message where isError && !message.hasBeenReceived:
                    return .error(DraftMessage(id: id, text: text, medias: [], files: [], recording: recording, replyMessage: replyMessage, createdAt: createdAt))
                case let message where message.hasBeenDisplayed:
                    return .readBy([])
                case let message where message.hasBeenReceived:
                    return .received
                case let message where message.hasBeenSent:
                    return .sent
                default:
                    return .sending
            }
        }
        set {}
    }
    override var createdAt: Date {
        get {
            return innerMessage.timestamp
        }
        set {}
    }
    override var reactions: [Reaction] {
        get {
            //TODO: create new wrapper class ChatViewReaction just like we've already done for User and Contact
            var retval: [Reaction] = []
            let reactions: [MLReactionsEntry] = (innerMessage.reactions as [MLReactionsEntry]).sorted(by: { $0.user < $1.user })
            for reactionsInfo in reactions {
                for reaction in reactionsInfo.reactions {
                    retval.append(Reaction(
                        user: ChatViewUser(reactionsInfo.contact as! NSObject&MLContactProtocol),
                        createdAt: reactionsInfo.timestamp,
                        type: .emoji(reaction as! String),
                        status: .sent
                    ))
                }
            }
            return retval
        }
        set {}
    }
    override var files: [File] {
        get {
            guard innerMessage.messageType == kMessageTypeFiletransfer, let fileInfo = fileInfo, veloViewOnceSeconds == nil else {
                return []
            }

            let downloadState = fileInfo.downloadState as DownloadState.RawValue
            let fileID = innerMessage.obj.messageDBId.stringValue
            let isBeingDownloaded = MLFiletransfer.isFileForHistoryId(inTransfer: innerMessage.messageDBId)
            if downloadState == DownloadState.none.rawValue {
                let file = File(id: fileID, localURL: nil, name: fileInfo.filename, downloadState: .none, isBeingDownloaded: isBeingDownloaded)
                return [file]
            } else if downloadState == DownloadState.headers.rawValue {
                let file = File(id: fileID, localURL: nil, name: fileInfo.filename, downloadState: .headers,  isBeingDownloaded: isBeingDownloaded, mimeType: fileInfo.mimeType, size: (fileInfo.size as NSNumber).intValue)
                return [file]
            } else {
                if fileInfo.isImage || fileInfo.isVideo || fileInfo.isAudio {
                    // In these cases the file is included in the `attachments` or `recording` properties
                    return []
                }
                let file = File(id: fileID, localURL: fileInfo.fileURL, name: fileInfo.filename, downloadState: .complete, mimeType: fileInfo.mimeType, size: (fileInfo.size as NSNumber).intValue)
                return [file]
            }
        }
        set {}
    }

    override var attachments: [Attachment] {
        get {
            guard innerMessage.messageType == kMessageTypeFiletransfer,
                veloViewOnceSeconds == nil,
                let fileInfo = fileInfo,
                (fileInfo.downloadState as DownloadState.RawValue) == DownloadState.complete.rawValue,
                fileInfo.isImage || fileInfo.isVideo else {
                // images and videos with .none and .headers download state are included in the `files` property
                return []
            }

            let attachmentID = innerMessage.obj.messageDBId.stringValue
            if fileInfo.isImage {
                let attachment = Attachment(id: attachmentID, url: fileInfo.fileURL, type: .image, mimeType: fileInfo.mimeType)
                return [attachment]
            } else {
                let thumbnail = fileInfo.thumbnailURL as URL? ?? URL(string: "about:blank")!
                let attachment = Attachment(id: attachmentID, thumbnail: thumbnail, full: fileInfo.fileURL, type: .video, mimeType: fileInfo.mimeType)
                return [attachment]
            }
        }
        set {}
    }
    override var recording: Recording? {
        get {
            guard innerMessage.messageType == kMessageTypeFiletransfer,
                veloViewOnceSeconds == nil,
                let fileInfo = fileInfo,
                (fileInfo.downloadState as DownloadState.RawValue) == DownloadState.complete.rawValue,
                fileInfo.isAudio else {
                // audio files with .none and .headers download state are included in the `files` property
                return nil
            }

            return Recording(duration: fileInfo.mediaDuration, url: fileInfo.fileURL, mimeType: fileInfo.mimeType)
        }
        set {}
    }
    override var staticLocation: StaticLocation? {
        get {
            guard innerMessage.messageType == kMessageTypeGeo, chatViewDefaultsDB.showGeoLocation else {
                return nil
            }
            return StaticLocation(geoURIString: innerMessage.obj.messageText)
        }
        set {}
    }

    init(_ message: MLMessage) {
//         DDLogVerbode("Creating new ChatViewMessage for MLMessage: \(String(describing:message)): \(Thread.callStackSymbols)")
        self.innerMessage = ObservableKVOWrapper(message)
        if innerMessage.obj.messageType == kMessageTypeFiletransfer {
            self.fileInfo = ObservableKVOWrapper(innerMessage.obj.fileInfo)
        } else {
            self.fileInfo = nil
        }
        if let seconds = VeloMessageRules.viewOnceSeconds(account: message.accountID, buddy: message.buddyName, messageId: message.messageId) {
            self.veloViewOnceSeconds = seconds.intValue
        } else {
            self.veloViewOnceSeconds = nil
        }
        let user = ChatViewUser(message.contact as! NSObject&MLContactProtocol)
        // We don't need to properly initialize the properties that we overrode with computed properties
        super.init(id: message.id, user: user, createdAt: Date(), text: "")

        // Forward innerMessage changes as ChatViewMessage changes
        innerMessage.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &subscriptions)

        // Forward fileInfo changes as ChatViewMessage changes
        fileInfo?.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &subscriptions)
    }
    public var description: String {
        return "ChatViewMessage<\(String(describing:self.innerMessage))>"
    }
}

class ChatViewUser: ExyteChat.User {
    let innerContact: ObservableKVOWrapper<NSObject&MLContactProtocol>
    private var subscriptions: Set<AnyCancellable> = Set()
    override var name: String {
        get {
            return innerContact.contactDisplayName ?? ""
        }
        set {}
    }
    override var avatarImage: UIImage? {
        get {
            return innerContact.avatar as UIImage?
        }
        set {}
    }
    init(_ contact: NSObject&MLContactProtocol) {
//         DDLogVerbose("Creating new ChatViewUser for MLContactProtocol: \(String(describing:contact)): \(Thread.callStackSymbols)")
        self.innerContact = ObservableKVOWrapper(contact)
        // We don't need to initialize the properties that we overrode with computed properties
        super.init(id: contact.id, name: "", isCurrentUser: contact.isSelf)

        // Forward innerContact changes as ChatViewUser changes
        innerContact.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &subscriptions)
    }
    //our parent class forces us to implement this, but it should never be called!
    required init(from decoder: Decoder) throws {
        unreachable("ChatViewUser should never be deserialized!")
    }
    public var description: String {
        return "ChatViewUser<\(String(describing:self.innerContact))>"
    }
}

//VELO: foto/video a visualizzazione singola: a tutto schermo, senza salva/condividi; la copia si cancella alla chiusura
struct VeloViewOnceItem: Identifiable {
    let id = UUID()
    let url: URL
    let isVideo: Bool
    let seconds: Int
}

struct VeloViewOnceViewer: View {
    let item: VeloViewOnceItem
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            Group {
                if item.isVideo {
                    VideoPlayer(player: player)
                } else if let image = UIImage(contentsOfFile: item.url.path) {
                    Image(uiImage: image).resizable().scaledToFit()
                } else {
                    Text("Impossibile aprire il file").foregroundColor(.white)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.largeTitle)
                    .foregroundColor(.white)
                    .padding()
            }
        }
        .onAppear {
            if item.isVideo {
                player = AVPlayer(url: item.url)
                player?.play()
            }
            if item.seconds > 0 {
                DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(item.seconds)) { dismiss() }
            }
        }
        .onDisappear {
            player?.pause()
            player = nil
            try? FileManager.default.removeItem(at: item.url)
        }
    }
}

//VELO: applica una funzione a una vista dentro una catena di modificatori
extension View {
    func veloApply<V: View>(_ transform: (AnyView) -> V) -> V {
        transform(AnyView(self))
    }
}
