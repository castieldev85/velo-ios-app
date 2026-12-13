//
//  VeloHome.swift
//  Velo iOS — la home come la Velo Android:
//   - le schede sopra le chat (VeloHomeTabs.java): Tutte · Non lette · Diretti · Canali · Richieste
//     (Richieste solo se ce ne sono, o se e' aperta), con il numero delle non lette su "Tutte";
//   - la barra in basso alla Telegram (VeloBottomBar.java): Chat · Contatti · Impostazioni · Profilo,
//     una pillola che galleggia sopra la lista, con il numero delle non lette su Chat.
//

import UIKit

@objc final class VeloHome: NSObject {
    // stessi filtri di ConversationsActivity.filterByMainFilter
    @objc static let all = 0
    @objc static let unread = 1
    @objc static let direct = 2
    @objc static let channels = 3
    @objc static let requests = 4

    private static let kFilter = "veloHomeFilter"
    @objc static var filter: Int {
        get { UserDefaults.standard.integer(forKey: kFilter) }
        set { UserDefaults.standard.set(newValue, forKey: kFilter) }
    }

    /// Chat da uno sconosciuto: non e' un gruppo, non e' in rubrica e non gli abbiamo chiesto noi l'amicizia.
    @objc static func isRequest(_ c: MLContact) -> Bool {
        if c.isMuc || c.isSelf || c.isInRoster || c.isSubscribedTo { return false }
        return c.ask != ContactSubscriptionAsk.subscribe
    }

    @objc static func keep(_ c: MLContact, filter f: Int) -> Bool {
        let request = isRequest(c)
        switch f {
        case unread: return !request && c.unreadCount > 0
        case direct: return !request && !c.isMuc
        case channels: return c.isMuc
        case requests: return request
        default: return !request
        }
    }

    // MARK: schede sopra la lista

    /// La riga di schede (intestazione fissa della prima sezione). `pick` riceve il filtro scelto.
    @objc static func makeTabs(current: Int, unread: Int, requests: Int, pick: @escaping (Int) -> Void) -> UIView {
        let p = VeloTheme.current
        let accent = p.tintOnPage.ui
        let muted = UIColor.secondaryLabel
        let host = UIView()
        host.backgroundColor = p.page.ui
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(scroll)
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 2
        row.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(row)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: host.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -8),
            row.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            row.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            row.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])
        var tabs: [(Int, String, Int)] = [
            (all, "Tutte", unread), (VeloHome.unread, "Non lette", 0), (direct, "Diretti", 0), (channels, "Canali", 0),
        ]
        if requests > 0 || current == VeloHome.requests { tabs.append((VeloHome.requests, "Richieste", requests)) }
        for (id, name, count) in tabs {
            let selected = id == current
            let tab = UIStackView()
            tab.axis = .vertical
            tab.spacing = 0
            let label = UIStackView()
            label.axis = .horizontal
            label.spacing = 5
            label.alignment = .center
            label.isLayoutMarginsRelativeArrangement = true
            label.layoutMargins = UIEdgeInsets(top: 0, left: 9, bottom: 0, right: 9)
            let text = UILabel()
            text.text = name
            text.font = .systemFont(ofSize: 14, weight: .bold)
            text.textColor = selected ? accent : muted
            label.addArrangedSubview(text)
            if count > 0 {
                let badge = VeloBadge(count: count, fill: accent, text: p.tint.onColor.ui)
                label.addArrangedSubview(badge)
            }
            label.heightAnchor.constraint(equalToConstant: 41).isActive = true
            let line = UIView()
            line.backgroundColor = selected ? accent : .clear
            line.layer.cornerRadius = 1.5
            line.heightAnchor.constraint(equalToConstant: 3).isActive = true
            tab.addArrangedSubview(label)
            tab.addArrangedSubview(line)
            tab.isAccessibilityElement = true
            tab.accessibilityLabel = count > 0 ? "\(name), \(count)" : name
            tab.accessibilityTraits = selected ? [.button, .selected] : .button
            tab.addGestureRecognizer(VeloTap { pick(id) })
            row.addArrangedSubview(tab)
        }
        let divider = UIView()
        divider.backgroundColor = UIColor.separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(divider)
        NSLayoutConstraint.activate([
            divider.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            divider.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale),
        ])
        return host
    }

    @objc static let tabsHeight: CGFloat = 44

    // MARK: barra in basso

    private static weak var bar: VeloBottomBar?

    /// Mette la barra sul controller di navigazione della lista chat (una volta sola) e la mostra.
    @objc static func showBar(on vc: UIViewController,
                              chats: @escaping () -> Void,
                              contacts: @escaping () -> Void,
                              settings: @escaping () -> Void,
                              profile: @escaping () -> Void) {
        guard let nav = vc.navigationController else { return }
        let b: VeloBottomBar
        if let existing = bar, existing.superview === nav.view {
            b = existing
        } else {
            b = VeloBottomBar()
            b.translatesAutoresizingMaskIntoConstraints = false
            nav.view.addSubview(b)
            NSLayoutConstraint.activate([
                b.centerXAnchor.constraint(equalTo: nav.view.centerXAnchor),
                b.widthAnchor.constraint(lessThanOrEqualTo: nav.view.widthAnchor, constant: -24),
                b.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
                b.bottomAnchor.constraint(equalTo: nav.view.safeAreaLayoutGuide.bottomAnchor, constant: -6),
            ])
            let w = b.widthAnchor.constraint(equalTo: nav.view.widthAnchor, constant: -24)
            w.priority = .defaultHigh
            w.isActive = true
            bar = b
        }
        b.actions = [chats, contacts, settings, profile]
        b.restyle()
        nav.view.bringSubviewToFront(b)
        b.isHidden = false
        UIView.animate(withDuration: 0.15) { b.alpha = 1 }
    }

    /// Il tema e' cambiato (Aspetto): nuovi colori alla barra.
    @objc static func restyleBar() { bar?.restyle() }

    /// Nasconde la barra quando sopra la lista si apre altro (la chat, nella vista compatta).
    @objc static func hideBar() {
        guard let b = bar else { return }
        UIView.animate(withDuration: 0.15, animations: { b.alpha = 0 }) { _ in if b.alpha == 0 { b.isHidden = true } }
    }

    /// Spazio da lasciare sotto la lista perche' l'ultima chat non finisca dietro la barra.
    @objc static let barRoom: CGFloat = 76

    @objc static func updateBadges(unread: Int, contactRequests: Int) {
        bar?.setBadges(chats: unread, contacts: contactRequests)
    }
}

/// Numerino tondo (come il badge della Android).
final class VeloBadge: UILabel {
    init(count: Int, fill: UIColor, text: UIColor) {
        super.init(frame: .zero)
        self.text = count > 999 ? "999+" : String(count)
        font = .systemFont(ofSize: 12, weight: .semibold)
        textColor = text
        backgroundColor = fill
        textAlignment = .center
        layer.cornerRadius = 9
        layer.masksToBounds = true
        setContentHuggingPriority(.required, for: .horizontal)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var intrinsicContentSize: CGSize {
        let s = super.intrinsicContentSize
        return CGSize(width: max(18, s.width + 12), height: 18)
    }
}

/// Tocco che chiama una chiusura (le viste UIKit non hanno onTap).
final class VeloTap: UITapGestureRecognizer {
    private let block: () -> Void
    init(_ block: @escaping () -> Void) {
        self.block = block
        super.init(target: nil, action: nil)
        addTarget(self, action: #selector(fire))
    }
    @objc private func fire() { block() }
}

/// La pillola in basso: Chat · Contatti · Impostazioni · Profilo. Chat e' sempre la sezione in uso:
/// le altre si aprono sopra la lista e tornando indietro si e' di nuovo in Chat (come "Indietro" su Android).
final class VeloBottomBar: UIView {
    var actions: [() -> Void] = []
    private let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let row = UIStackView()
    private var icons: [UIImageView] = []
    private var labels: [UILabel] = []
    private var badges: [VeloBadge?] = [nil, nil, nil, nil]
    private var badgeHosts: [UIView] = []
    private let selectedPill = UIView()
    private static let items: [(String, String)] = [
        ("Chat", "bubble.left.and.bubble.right.fill"),
        ("Contatti", "person.2.fill"),
        ("Impostazioni", "gearshape.fill"),
        ("Profilo", "person.crop.circle.fill"),
    ]

    init() {
        super.init(frame: .zero)
        layer.cornerRadius = 32
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.18
        layer.shadowRadius = 12
        layer.shadowOffset = CGSize(width: 0, height: 4)
        blur.layer.cornerRadius = 32
        blur.clipsToBounds = true
        blur.translatesAutoresizingMaskIntoConstraints = false
        addSubview(blur)
        row.axis = .horizontal
        row.distribution = .fillEqually
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            blur.leadingAnchor.constraint(equalTo: leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: trailingAnchor),
            blur.topAnchor.constraint(equalTo: topAnchor),
            blur.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            heightAnchor.constraint(equalToConstant: 64),
        ])
        for (i, item) in Self.items.enumerated() {
            let cell = UIView()
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = item.0
            cell.accessibilityTraits = i == 0 ? [.button, .selected] : .button
            if i == 0 {
                selectedPill.translatesAutoresizingMaskIntoConstraints = false
                selectedPill.layer.cornerRadius = 26
                cell.addSubview(selectedPill)
                NSLayoutConstraint.activate([
                    selectedPill.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
                    selectedPill.trailingAnchor.constraint(equalTo: cell.trailingAnchor),
                    selectedPill.topAnchor.constraint(equalTo: cell.topAnchor),
                    selectedPill.bottomAnchor.constraint(equalTo: cell.bottomAnchor),
                ])
            }
            let icon = UIImageView(image: UIImage(systemName: item.1, withConfiguration: UIImage.SymbolConfiguration(pointSize: 19, weight: .semibold)))
            icon.contentMode = .scaleAspectFit
            icon.translatesAutoresizingMaskIntoConstraints = false
            let label = UILabel()
            label.text = item.0
            label.font = .systemFont(ofSize: 10.5, weight: .semibold)
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.7
            label.textAlignment = .center
            label.translatesAutoresizingMaskIntoConstraints = false
            let badgeHost = UIView()
            badgeHost.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(icon)
            cell.addSubview(label)
            cell.addSubview(badgeHost)
            NSLayoutConstraint.activate([
                icon.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
                icon.topAnchor.constraint(equalTo: cell.topAnchor, constant: 8),
                icon.heightAnchor.constraint(equalToConstant: 24),
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                label.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 2),
                badgeHost.leadingAnchor.constraint(equalTo: icon.centerXAnchor, constant: 6),
                badgeHost.topAnchor.constraint(equalTo: cell.topAnchor, constant: 3),
            ])
            cell.addGestureRecognizer(VeloTap { [weak self] in
                guard let self = self, i < self.actions.count else { return }
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                self.actions[i]()
            })
            icons.append(icon)
            labels.append(label)
            badgeHosts.append(badgeHost)
            row.addArrangedSubview(cell)
        }
        restyle()
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Colori dal tema Velo (come VeloBottomBar.style: la sezione in uso col colore dei pulsanti).
    func restyle() {
        let p = VeloTheme.current
        let accent = p.tintOnPage.ui
        overrideUserInterfaceStyle = p.dark ? .dark : .light
        selectedPill.backgroundColor = accent.withAlphaComponent(0.16)
        for (i, icon) in icons.enumerated() {
            let color = i == 0 ? accent : UIColor.label.withAlphaComponent(0.75)
            icon.tintColor = color
            labels[i].textColor = color
        }
    }

    func setBadges(chats: Int, contacts: Int) {
        for (i, count) in [(0, chats), (1, contacts)] {
            badges[i]?.removeFromSuperview()
            badges[i] = nil
            guard count > 0 else { continue }
            let b = VeloBadge(count: count, fill: UIColor.systemRed, text: .white)
            b.translatesAutoresizingMaskIntoConstraints = false
            badgeHosts[i].addSubview(b)
            NSLayoutConstraint.activate([
                b.leadingAnchor.constraint(equalTo: badgeHosts[i].leadingAnchor),
                b.topAnchor.constraint(equalTo: badgeHosts[i].topAnchor),
            ])
            badges[i] = b
        }
        icons.first.map { $0.superview?.accessibilityLabel = chats > 0 ? "Chat, \(chats) non lette" : "Chat" }
    }
}
