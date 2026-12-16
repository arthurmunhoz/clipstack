import UIKit

/// Emoji picker for the ClipStack keyboard (third-party keyboards can't open Apple's).
/// Scrolls sideways through categories like the system one; the bar jumps between them.
final class EmojiPanelView: UIView, UICollectionViewDataSource, UICollectionViewDelegate {
    var onEmoji: (String) -> Void = { _ in }
    var onDelete: () -> Void = {}
    var onABC: () -> Void = {}
    /// The search field was tapped: the keyboard types the query (a keyboard can't use a text field).
    var onSearch: () -> Void = {}

    private struct Category { let title: String; let symbol: String; let emoji: [String] }
    private let categories: [Category]
    private var collection: UICollectionView!
    private let bar = UIStackView()
    private let searchButton = UIButton(type: .system)
    private var categoryButtons: [UIButton] = []
    private var deleteTimer: Timer?
    private static let recentsKey = "recentEmoji"
    private static let barHeight: CGFloat = 40
    private static let searchHeight: CGFloat = 34

    override init(frame: CGRect) {
        let recents = UserDefaults.standard.stringArray(forKey: Self.recentsKey) ?? []
        var cats = EmojiData.categories.map { Category(title: $0.title, symbol: $0.symbol, emoji: $0.emoji) }
        cats.insert(Category(title: "FREQUENTLY USED", symbol: "clock",
                             emoji: recents.isEmpty ? ["😂", "❤️", "👍", "🙏", "😊", "😍", "🔥", "😭", "🥰", "😅"] : recents), at: 0)
        categories = cats
        super.init(frame: frame)

        collection = UICollectionView(frame: .zero, collectionViewLayout: Self.makeLayout())
        collection.backgroundColor = .clear
        collection.showsHorizontalScrollIndicator = false
        // iOS 26 blurs content near scroll edges; with a short grid that smears the top row.
        if #available(iOS 26.0, *) {
            collection.topEdgeEffect.isHidden = true
            collection.bottomEdgeEffect.isHidden = true
            collection.leftEdgeEffect.isHidden = true
            collection.rightEdgeEffect.isHidden = true
        }
        collection.dataSource = self
        collection.delegate = self
        collection.register(EmojiCell.self, forCellWithReuseIdentifier: "e")
        addSubview(collection)

        var sc = UIButton.Configuration.plain()
        sc.image = UIImage(systemName: "magnifyingglass", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .medium))
        sc.imagePadding = 6
        var title = AttributedString("Search Emoji")
        title.font = .systemFont(ofSize: 16)
        sc.attributedTitle = title
        sc.baseForegroundColor = .secondaryLabel
        sc.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10)
        searchButton.configuration = sc
        searchButton.contentHorizontalAlignment = .leading
        searchButton.backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.12) : UIColor(white: 0, alpha: 0.07) }
        searchButton.layer.cornerRadius = Self.searchHeight / 2
        searchButton.layer.cornerCurve = .continuous
        searchButton.addAction(UIAction { [weak self] _ in self?.onSearch() }, for: .touchUpInside)
        addSubview(searchButton)

        bar.axis = .horizontal
        bar.distribution = .equalSpacing
        bar.alignment = .center
        addSubview(bar)

        let abc = UIButton(type: .system)
        abc.setTitle("ABC", for: .normal)
        abc.titleLabel?.font = .systemFont(ofSize: 17)
        abc.tintColor = .label
        abc.addAction(UIAction { [weak self] _ in self?.onABC() }, for: .touchUpInside)
        bar.addArrangedSubview(abc)
        for (i, c) in categories.enumerated() {
            let b = UIButton(type: .system)
            b.setImage(UIImage(systemName: c.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16)), for: .normal)
            b.addAction(UIAction { [weak self] _ in self?.jump(to: i) }, for: .touchUpInside)
            b.widthAnchor.constraint(equalToConstant: 30).isActive = true
            b.heightAnchor.constraint(equalToConstant: 30).isActive = true
            b.layer.cornerRadius = 15
            categoryButtons.append(b)
            bar.addArrangedSubview(b)
        }
        let del = UIButton(type: .system)
        del.setImage(UIImage(systemName: "delete.left", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17)), for: .normal)
        del.tintColor = .label
        del.addTarget(self, action: #selector(deleteDown), for: .touchDown)
        del.addTarget(self, action: #selector(deleteUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        bar.addArrangedSubview(del)
        highlight(0)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Sections side by side, four rows each, separated only by a wider gap (like Apple's).
    private static func makeLayout() -> UICollectionViewCompositionalLayout {
        let config = UICollectionViewCompositionalLayoutConfiguration()
        config.scrollDirection = .horizontal
        config.interSectionSpacing = 26
        return UICollectionViewCompositionalLayout(sectionProvider: { _, env in
            let cell = floor(env.container.effectiveContentSize.height / 4)
            let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1),
                                                                heightDimension: .absolute(cell)))
            let group = NSCollectionLayoutGroup.vertical(
                layoutSize: .init(widthDimension: .absolute(cell), heightDimension: .absolute(cell * 4)),
                repeatingSubitem: item, count: 4)
            return NSCollectionLayoutSection(group: group)
        }, configuration: config)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let barH = Self.barHeight
        searchButton.frame = CGRect(x: 12, y: 8, width: bounds.width - 24, height: Self.searchHeight)
        let top = Self.searchHeight + 14
        collection.frame = CGRect(x: 0, y: top, width: bounds.width, height: bounds.height - barH - 4 - top)
        collection.contentInset = UIEdgeInsets(top: 0, left: 8, bottom: 0, right: 8)
        bar.frame = CGRect(x: 14, y: bounds.height - barH - 2, width: bounds.width - 28, height: barH)
    }

    private func jump(to section: Int) {
        guard collection.numberOfItems(inSection: section) > 0,
              let attrs = collection.layoutAttributesForItem(at: IndexPath(item: 0, section: section)) else { return }
        let maxX = max(-collection.contentInset.left,
                       collection.contentSize.width + collection.contentInset.right - collection.bounds.width)
        collection.setContentOffset(CGPoint(x: min(attrs.frame.minX - collection.contentInset.left, maxX), y: 0),
                                    animated: false)
        highlight(section)
    }

    private func highlight(_ section: Int) {
        // The current category gets a circle behind it.
        for (i, b) in categoryButtons.enumerated() {
            b.tintColor = i == section ? .label : .secondaryLabel
            b.backgroundColor = i == section ? UIColor.label.withAlphaComponent(0.14) : .clear
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        // The current section is the one under the left edge.
        let x = scrollView.contentOffset.x + scrollView.contentInset.left + 30
        var current = 0
        for s in 0..<categories.count {
            if let a = collection.layoutAttributesForItem(at: IndexPath(item: 0, section: s)), a.frame.minX <= x { current = s }
        }
        highlight(current)
    }

    @objc private func deleteDown() {
        onDelete()
        deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.45, repeats: false) { [weak self] _ in
            self?.deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { _ in self?.onDelete() }
        }
    }

    @objc private func deleteUp() {
        deleteTimer?.invalidate()
        deleteTimer = nil
    }

    // MARK: Data source

    func numberOfSections(in collectionView: UICollectionView) -> Int { categories.count }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        categories[section].emoji.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "e", for: indexPath) as! EmojiCell
        cell.label.text = categories[indexPath.section].emoji[indexPath.item]
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        let e = categories[indexPath.section].emoji[indexPath.item]
        onEmoji(e)
        // Recents update on the next open, so the grid doesn't jump while typing.
        Self.noteRecent(e)
    }

    static func noteRecent(_ e: String) {
        var recents = UserDefaults.standard.stringArray(forKey: recentsKey) ?? []
        recents.removeAll { $0 == e }
        recents.insert(e, at: 0)
        UserDefaults.standard.set(Array(recents.prefix(30)), forKey: recentsKey)
    }
}

private final class EmojiCell: UICollectionViewCell {
    let label = UILabel()
    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = .systemFont(ofSize: 38)
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.7
        contentView.addSubview(label)
        let bg = UIView()
        bg.backgroundColor = UIColor.label.withAlphaComponent(0.14)
        bg.layer.cornerRadius = 8
        bg.layer.cornerCurve = .continuous
        selectedBackgroundView = bg
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() {
        super.layoutSubviews()
        label.frame = contentView.bounds.insetBy(dx: 2, dy: 2)
    }
}

enum EmojiData {
    static let categories: [(title: String, symbol: String, emoji: [String])] = [
        ("SMILEYS & PEOPLE", "face.smiling", split("""
        😀😃😄😁😆😅😂🤣🥲☺️😊😇🙂🙃😉😌😍🥰😘😗😙😚😋😛😝😜🤪🤨🧐🤓😎🥸🤩🥳😏😒😞😔😟😕🙁☹️😣😖😫😩🥺😢😭😤😠😡🤬🤯😳🥵🥶😱😨😰😥😓🫣🤗🫡🤔🫢🤭🤫🤥😶😐😑😬🫨🙄😯😦😧😮😲🥱😴🤤😪😵🫥🤐🥴🤢🤮🤧😷🤒🤕🤑🤠😈👿👹👺🤡💩👻💀☠️👽👾🤖🎃😺😸😹😻😼😽🙀😿😾👋🤚🖐️✋🖖👌🤌🤏✌️🤞🫰🤟🤘🤙👈👉👆🖕👇☝️🫵👍👎✊👊🤛🤜👏🙌🫶👐🤲🤝🙏✍️💅🤳💪🦾🦵🦶👂🦻👃🧠🫀🫁🦷🦴👀👁️👅👄🫦👶🧒👦👧🧑👱👨🧔👩🧓👴👵🙍🙎🙅🙆💁🙋🧏🙇🤦🤷👮🕵️💂👷🤴👸👳👲🧕🤵👰🤰🤱👼🎅🤶🦸🦹🧙🧚🧛🧜🧝🧞🧟💆💇🚶🧍🧎🏃💃🕺👯🧖🧗👭👫👬💏💑👪🗣️👤👥🫂
        """)),
        ("ANIMALS & NATURE", "dog", split("""
        🐶🐱🐭🐹🐰🦊🐻🐼🐻‍❄️🐨🐯🦁🐮🐷🐽🐸🐵🙈🙉🙊🐒🐔🐧🐦🐤🐣🐥🦆🦅🦉🦇🐺🐗🐴🦄🐝🪱🐛🦋🐌🐞🐜🪰🪲🪳🦟🦗🕷️🦂🐢🐍🦎🦖🦕🐙🦑🐦‍🔥🦐🦞🦀🐡🐠🐟🐬🐳🐋🦈🐊🐅🐆🦓🦍🦧🐘🦛🦏🐪🐫🦒🦘🦬🐃🐂🐄🐎🐖🐏🐑🦙🐐🦌🐕🐩🦮🐈🐓🦃🦤🦚🦜🦢🦩🕊️🐇🦝🦨🦡🦫🦦🦥🐁🐀🐿️🦔🌵🎄🌲🌳🌴🪵🌱🌿☘️🍀🎍🪴🎋🍃🍂🍁🍄🐚🪨🌾💐🌷🌹🥀🌺🌸🌼🌻🌞🌝🌛🌜🌚🌕🌖🌗🌘🌑🌒🌓🌔🌙🌎🌍🌏🪐💫⭐️🌟✨⚡️☄️💥🔥🌪️🌈☀️🌤️⛅️🌥️☁️🌦️🌧️⛈️🌩️🌨️❄️☃️⛄️🌬️💨💧💦☔️☂️🌊🌫️
        """)),
        ("FOOD & DRINK", "carrot", split("""
        🍏🍎🍐🍊🍋🍌🍉🍇🍓🫐🍈🍒🍑🥭🍍🥥🥝🍅🍆🥑🥦🥬🥒🌶️🫑🌽🥕🫒🧄🧅🥔🍠🥐🥯🍞🥖🥨🧀🥚🍳🧈🥞🧇🥓🥩🍗🍖🌭🍔🍟🍕🫓🥪🥙🧆🌮🌯🫔🥗🥘🫕🥫🍝🍜🍲🍛🍣🍱🥟🦪🍤🍙🍚🍘🍥🥠🥮🍢🍡🍧🍨🍦🥧🧁🍰🎂🍮🍭🍬🍫🍿🍩🍪🌰🥜🍯🥛🍼🫖☕️🍵🧃🥤🧋🍶🍺🍻🥂🍷🥃🍸🍹🧉🍾🧊🥄🍴🍽️🥣🥡🥢🧂
        """)),
        ("ACTIVITY", "soccerball", split("""
        ⚽️🏀🏈⚾️🥎🎾🏐🏉🥏🎱🪀🏓🏸🏒🏑🥍🏏🪃🥅⛳️🪁🏹🎣🤿🥊🥋🎽🛹🛼🛷⛸️🥌🎿⛷️🏂🪂🏋️🤼🤸⛹️🤺🤾🏌️🏇🧘🏄🏊🤽🚣🧗🚵🚴🏆🥇🥈🥉🏅🎖️🏵️🎗️🎫🎟️🎪🤹🎭🩰🎨🎬🎤🎧🎼🎹🥁🪘🎷🎺🪗🎸🪕🎻🎲♟️🎯🎳🎮🎰🧩
        """)),
        ("TRAVEL & PLACES", "car", split("""
        🚗🚕🚙🚌🚎🏎️🚓🚑🚒🚐🛻🚚🚛🚜🦯🦽🦼🛴🚲🛵🏍️🛺🚨🚔🚍🚘🚖🚡🚠🚟🚃🚋🚞🚝🚄🚅🚈🚂🚆🚇🚊🚉✈️🛫🛬🛩️💺🛰️🚀🛸🚁🛶⛵️🚤🛥️🛳️⛴️🚢⚓️🪝⛽️🚧🚦🚥🚏🗺️🗿🗽🗼🏰🏯🏟️🎡🎢🎠⛲️⛱️🏖️🏝️🏜️🌋⛰️🏔️🗻🏕️⛺️🛖🏠🏡🏘️🏚️🏗️🏭🏢🏬🏣🏤🏥🏦🏨🏪🏫🏩💒🏛️⛪️🕌🕍🛕🕋⛩️🛤️🛣️🗾🎑🏞️🌅🌄🌠🎇🎆🌇🌆🏙️🌃🌌🌉🌁
        """)),
        ("OBJECTS", "lightbulb", split("""
        ⌚️📱📲💻⌨️🖥️🖨️🖱️🖲️🕹️🗜️💽💾💿📀📼📷📸📹🎥📽️🎞️📞☎️📟📠📺📻🎙️🎚️🎛️🧭⏱️⏲️⏰🕰️⌛️⏳📡🔋🪫🔌💡🔦🕯️🪔🧯🛢️💸💵💴💶💷🪙💰💳💎⚖️🪜🧰🪛🔧🔨⚒️🛠️⛏️🪚🔩⚙️🪤🧱⛓️🧲🔫💣🧨🪓🔪🗡️⚔️🛡️🚬⚰️🪦⚱️🏺🔮📿🧿💈⚗️🔭🔬🕳️🩹🩺💊💉🩸🧬🦠🧫🧪🌡️🧹🪠🧺🧻🚽🚰🚿🛁🛀🧼🪥🪒🧽🪣🧴🛎️🔑🗝️🚪🪑🛋️🛏️🛌🧸🪆🖼️🪞🪟🛍️🛒🎁🎈🎏🎀🪄🪅🎊🎉🎎🏮🎐🧧✉️📩📨📧💌📥📤📦🏷️🪧📪📫📬📭📮📯📜📃📄📑🧾📊📈📉🗒️🗓️📆📅🗑️📇🗃️🗳️🗄️📋📁📂🗂️🗞️📰📓📔📒📕📗📘📙📚📖🔖🧷🔗📎🖇️📐📏🧮📌📍✂️🖊️🖋️✒️🖌️🖍️📝✏️🔍🔎🔏🔐🔒🔓
        """)),
        ("SYMBOLS", "heart", split("""
        ❤️🧡💛💚💙🩵💜🖤🩶🤍🤎💔❤️‍🔥❤️‍🩹❣️💕💞💓💗💖💘💝💟☮️✝️☪️🕉️☸️✡️🔯🕎☯️☦️🛐⛎♈️♉️♊️♋️♌️♍️♎️♏️♐️♑️♒️♓️🆔⚛️🉑☢️☣️📴📳🈶🈚️🈸🈺🈷️✴️🆚💮🉐㊙️㊗️🈴🈵🈹🈲🅰️🅱️🆎🆑🅾️🆘❌⭕️🛑⛔️📛🚫💯💢♨️🚷🚯🚳🚱🔞📵🚭❗️❕❓❔‼️⁉️🔅🔆〽️⚠️🚸🔱⚜️🔰♻️✅🈯️💹❇️✳️❎🌐💠Ⓜ️🌀💤🏧🚾♿️🅿️🛗🈳🈂️🛂🛃🛄🛅🚹🚺🚼⚧️🚻🚮🎦📶🈁🔣ℹ️🔤🔡🔠🆖🆗🆙🆒🆕🆓0️⃣1️⃣2️⃣3️⃣4️⃣5️⃣6️⃣7️⃣8️⃣9️⃣🔟🔢#️⃣*️⃣⏏️▶️⏸️⏯️⏹️⏺️⏭️⏮️⏩️⏪️⏫️⏬️◀️🔼🔽➡️⬅️⬆️⬇️↗️↘️↙️↖️↕️↔️↪️↩️⤴️⤵️🔀🔁🔂🔄🔃🎵🎶➕➖➗✖️🟰♾️💲💱™️©️®️〰️➰➿🔚🔙🔛🔝🔜✔️☑️🔘🔴🟠🟡🟢🔵🟣⚫️⚪️🟤🔺🔻🔸🔹🔶🔷🔳🔲▪️▫️◾️◽️◼️◻️🟥🟧🟨🟩🟦🟪⬛️⬜️🟫🔈🔇🔉🔊🔔🔕📣📢💬💭🗯️♠️♣️♥️♦️🃏🎴🀄️🕐🕑🕒🕓🕔🕕🕖🕗🕘🕙🕚🕛
        """)),
        ("FLAGS", "flag", flags()),
    ]

    private static func split(_ s: String) -> [String] {
        s.filter { !$0.isWhitespace }.map(String.init)
    }

    /// Country flags, Brazil, Portugal and the US first.
    private static func flags() -> [String] {
        let first = ["BR", "PT", "US"]
        let rest = Locale.Region.isoRegions.map(\.identifier)
            .filter { $0.count == 2 && $0.allSatisfy(\.isLetter) && !first.contains($0) }
            .filter { !["QO", "ZZ", "XA", "XB", "EZ", "AN", "CQ"].contains($0) }   // not real flags
            .sorted()
        return (["🏁", "🚩", "🎌", "🏴", "🏳️", "🏳️‍🌈", "🏳️‍⚧️"] + (first + rest).map(flag))
    }

    private static func flag(_ code: String) -> String {
        String(String.UnicodeScalarView(code.uppercased().unicodeScalars.compactMap { UnicodeScalar(127397 + $0.value) }))
    }
}
