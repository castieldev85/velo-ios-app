//
//  VeloPoll.swift
//  Velo iOS — sondaggi come la Velo Android (VeloPoll.java, 0.50/0.51/0.59.3):
//  un sondaggio e' un normale messaggio cifrato "📊 domanda" + le scelte numerate 1️⃣ 2️⃣ 3️⃣…;
//  si vota con la reazione del proprio numero (un voto solo, ritoccando lo stesso si ritira).
//  Le reazioni partono solo dentro la busta PQ, quindi si vota solo con chi ha la Velo PQ.
//

import SwiftUI

struct VeloPollData: Equatable {
    let question: String
    let options: [String]
}

@objc final class VeloPoll: NSObject {
    static let numbers = ["1️⃣", "2️⃣", "3️⃣", "4️⃣", "5️⃣", "6️⃣"]
    static let prefix = "📊 "

    /// Il testo del messaggio, o nil senza domanda o con meno di due scelte.
    static func compose(question: String, options: [String]) -> String? {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let filled = options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.prefix(numbers.count)
        if q.isEmpty || filled.count < 2 { return nil }
        var text = prefix + q + "\n"
        for (i, option) in filled.enumerated() {
            text += "\n" + numbers[i] + " " + option
        }
        return text
    }

    /// Il sondaggio dentro un messaggio, o nil (stesse regole di VeloPoll.parse della Android).
    static func parse(_ body: String?) -> VeloPollData? {
        guard let body = body, body.hasPrefix(prefix) else { return nil }
        var question = ""
        var options: [String] = []
        for line in body.dropFirst(prefix.count).components(separatedBy: "\n") {
            let next = options.count
            if next < numbers.count && line.hasPrefix(numbers[next] + " ") {
                options.append(String(line.dropFirst(numbers[next].count + 1)).trimmingCharacters(in: .whitespaces))
            } else if options.isEmpty {
                if !question.isEmpty || !line.trimmingCharacters(in: .whitespaces).isEmpty {
                    question += (question.isEmpty ? "" : "\n") + line
                }
            } else if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                return nil // testo dopo le scelte: non e' un sondaggio di Velo
            }
        }
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        return q.isEmpty || options.count < 2 ? nil : VeloPollData(question: q, options: options)
    }

    /// La scelta (da 0) per cui vota un'emoji, o -1. Altre app possono perdere l'U+FE0F.
    static func choiceOf(_ emoji: String) -> Int {
        let key = emoji.replacingOccurrences(of: "\u{FE0F}", with: "")
        for (i, n) in numbers.enumerated() where n.replacingOccurrences(of: "\u{FE0F}", with: "") == key {
            return i
        }
        return -1
    }

    /// Le nostre reazioni dopo aver toccato una scelta: un voto solo; le altre reazioni (❤️…) restano.
    static func vote(ours: [String], choice: Int) -> [String] {
        var result: [String] = []
        var had = false
        for r in ours {
            let c = choiceOf(r)
            if c < 0 { if !result.contains(r) { result.append(r) } } else if c == choice { had = true }
        }
        if !had { result.append(numbers[choice]) }
        return result
    }

    static func ourVote(_ ours: [String]) -> Int {
        for r in ours { let c = choiceOf(r); if c >= 0 { return c } }
        return -1
    }

    /// Si vota (cioe' si reagisce) solo dove le reazioni viaggiano nella busta PQ: chat singola con la Velo PQ
    /// o gruppo privato con membri Velo PQ (nei gruppi serve l'id del messaggio dato dal gruppo).
    static func canVote(in contact: MLContact, account: xmpp, stanzaId: String?) -> Bool {
        if contact.isMuc {
            return contact.mucType == kMucTypeGroup && stanzaId != nil && account.omemo.veloPQMucUsesPQ(contact.contactJid)
        }
        return account.omemo.veloPQHasDevices(for: contact.contactJid)
    }

    static func percent(_ votes: Int, _ total: Int) -> Int {
        total <= 0 ? 0 : Int((Double(votes) * 100 / Double(total)).rounded())
    }

    /// Voti per scelta (un voto per persona: conta il primo numero di ognuno) e le nostre reazioni.
    static func tally(_ message: MLMessage, choices: Int) -> (counts: [Int], ours: [String]) {
        var counts = Array(repeating: 0, count: choices)
        var ours: [String] = []
        for entry in message.reactions {
            let list = entry.reactions.array.compactMap { $0 as? String }
            if entry.contact.isSelf { ours = list }
            if let c = list.map({ choiceOf($0) }).first(where: { $0 >= 0 }), c < choices { counts[c] += 1 }
        }
        return (counts, ours)
    }
}

/// Foglio "Nuovo sondaggio": domanda e fino a 6 scelte (come il dialogo della Android).
struct VeloPollComposer: View {
    let send: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var question = ""
    @State private var options = Array(repeating: "", count: VeloPoll.numbers.count)
    @State private var incomplete = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Domanda") {
                    TextField("Domanda", text: $question, axis: .vertical)
                }
                Section("Scelte") {
                    ForEach(0..<VeloPoll.numbers.count, id: \.self) { i in
                        TextField("Scelta \(i + 1)", text: $options[i])
                    }
                }
                if incomplete {
                    Text("Servono una domanda e almeno due scelte.").foregroundColor(.red)
                }
            }
            .navigationTitle("Sondaggio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annulla") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Invia") {
                        if let text = VeloPoll.compose(question: question, options: options) {
                            send(text)
                            dismiss()
                        } else {
                            incomplete = true
                        }
                    }
                }
            }
        }
    }
}

struct VeloPollVoteItem: Identifiable {
    let id: NSNumber
    let message: MLMessage
    let poll: VeloPollData
}

/// Foglio del voto: le scelte coi pulsanti, la percentuale e il numero di voti; il proprio voto con la spunta.
struct VeloPollVoteSheet: View {
    let item: VeloPollVoteItem
    let account: xmpp
    @Environment(\.dismiss) private var dismiss
    @State private var counts: [Int] = []
    @State private var ours: [String] = []

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(item.poll.question).font(.headline)
                }
                Section {
                    let total = counts.reduce(0, +)
                    let mine = VeloPoll.ourVote(ours)
                    ForEach(Array(item.poll.options.enumerated()), id: \.offset) { i, option in
                        Button {
                            let next = VeloPoll.vote(ours: ours, choice: i)
                            account.sendReactions(NSOrderedSet(array: next), for: item.message)
                            ours = next
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(VeloPoll.numbers[i] + " " + option).foregroundColor(.primary)
                                    Spacer()
                                    if mine == i { Image(systemName: "checkmark.circle.fill").foregroundColor(.accentColor) }
                                    Text("\(VeloPoll.percent(i < counts.count ? counts[i] : 0, total))%").foregroundColor(.secondary).monospacedDigit()
                                }
                                ProgressView(value: Double(i < counts.count ? counts[i] : 0), total: Double(max(total, 1)))
                            }
                        }
                    }
                } footer: {
                    let total = counts.reduce(0, +)
                    Text(total == 1 ? "1 voto · tocca una scelta per votare, ritocca la tua per ritirare il voto" : "\(total) voti · tocca una scelta per votare, ritocca la tua per ritirare il voto")
                }
            }
            .navigationTitle("Sondaggio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Chiudi") { dismiss() } } }
        }
        .onAppear {
            let fresh = MLMessage.createMessage(fromHistoryID: item.message.messageDBId) ?? item.message
            let t = VeloPoll.tally(fresh, choices: item.poll.options.count)
            counts = t.counts
            ours = t.ours
        }
    }
}
