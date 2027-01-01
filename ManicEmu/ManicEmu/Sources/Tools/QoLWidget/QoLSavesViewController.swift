//
//  QoLSavesViewController.swift
//  ManicEmu
//
//  QoL build: the home screen's middle tab (it was Import, which moved to the + button on Games).
//  Backups (Back Up Now, Restore Backup, the Auto Backup switch, the zips in Files > Manic EMU >
//  Backups: tap one to restore, share or delete it) and the games that have save states (tap one
//  for its states; picking a state starts the game from it).
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import UIKit
import RealmSwift
import UniformTypeIdentifiers

/// Settings that are read once at launch (colors are made once, when first used).
enum QoLAppearance {
    static let oledBlackKey = "QoLOLEDBlack"
    /// Settings > Look & Sound > OLED Black: true black page backgrounds in dark mode (next launch).
    static let oledBlackAtLaunch = UserDefaults.standard.bool(forKey: oledBlackKey)
    static var oledBlack: Bool {
        get { UserDefaults.standard.bool(forKey: oledBlackKey) }
        set { UserDefaults.standard.set(newValue, forKey: oledBlackKey) }
    }
}

extension Notification.Name {
    /// A backup zip was made, restored from or deleted (the Saves tab reloads).
    static let QoLBackupsChanged = Notification.Name("QoLBackupsChanged")
}

final class QoLSavesViewController: BaseViewController {
    private enum Section: Int, CaseIterable { case actions, backups, states }

    private struct BackupFile { let url: URL; let date: Date; let size: Int64 }
    private struct StatesRow { let gameID: String; let name: String; let system: String; let count: Int; let newest: Date }

    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private var backups = [BackupFile]()
    private var stateRows = [StatesRow]()
    private var statesToken: NotificationToken?
    private var observers = [NSObjectProtocol]()

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        if !UIDevice.isPhone {
            view.backgroundColor = UIColor(.dm, light: .white, dark: .black)
        }
        tableView.backgroundColor = UIDevice.isPhone ? .clear : R.Color.BackgroundPrimary
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")
        tableView.contentInset.bottom = R.Size.HomeTabBarSize.height + R.Size.ContentSpaceHuge
        view.addSubview(tableView)
        tableView.snp.makeConstraints { make in
            make.top.equalTo(view.safeAreaLayoutGuide)
            make.bottom.equalToSuperview()
            make.leading.trailing.equalTo(view.safeAreaLayoutGuide)
        }
        let header = UILabel()
        header.text = "Saves"
        header.font = .systemFont(ofSize: 30, weight: .bold)
        header.textColor = R.Color.LabelPrimary
        header.frame = CGRect(x: 0, y: 0, width: 0, height: 56)
        let headerContainer = UIView(frame: CGRect(x: 0, y: 0, width: 0, height: 56))
        headerContainer.addSubview(header)
        header.snp.makeConstraints { make in
            make.leading.equalToSuperview().offset(R.Size.ContentSpaceHuge)
            make.centerY.equalToSuperview()
        }
        tableView.tableHeaderView = headerContainer

        statesToken = Database.realm.objects(GameSaveState.self).observe { [weak self] _ in
            self?.reload()
        }
        observers.append(NotificationCenter.default.addObserver(forName: .QoLBackupsChanged, object: nil, queue: .main) { [weak self] _ in
            self?.reload()
        })
        observers.append(NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.reload()
        })
        reload()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reload()
    }

    private func reload() {
        let fileManager = FileManager.default
        let directory = QoLAutoBackup.directory
        backups = ((try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey])) ?? [])
            .filter { $0.pathExtension.lowercased() == "zip" }
            .map { url in
                let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
                return BackupFile(url: url, date: values?.contentModificationDate ?? .distantPast, size: Int64(values?.fileSize ?? 0))
            }
            .sorted { $0.date > $1.date }
        var rows = [StatesRow]()
        for game in Database.realm.objects(Game.self).where({ !$0.isDeleted }) {
            let states = game.gameSaveStates.where({ !$0.isDeleted })
            guard let newest: Date = states.max(ofProperty: "date") else { continue }
            rows.append(StatesRow(gameID: game.id, name: game.displayName, system: game.gameType.localizedShortName,
                                  count: states.count, newest: newest))
        }
        stateRows = rows.sorted { $0.newest > $1.newest }
        tableView.reloadData()
    }

    private static let relative: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter
    }()

    // MARK: Actions

    private func tappedAction(row: Int) {
        switch row {
        case 0:
            ShareManager.backupSavesAndStates(in: hostingWindowScene)
        case 1:
            QoLRestoreBackup.pickAndRestore(in: hostingWindowScene)
        case 3:
            tappedBackupFolder()
        default:
            break
        }
    }
    
    /// The folder outside the app that backups are also copied to (QoLBackupFolder).
    private func tappedBackupFolder() {
        guard let name = QoLBackupFolder.displayName else {
            QoLBackupFolder.pick(from: self) { [weak self] in self?.tableView.reloadData() }
            return
        }
        let sheet = UIAlertController(title: "Backups are also copied to \(name)", message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "Pick Another Folder", style: .default) { [weak self] _ in
            guard let self else { return }
            QoLBackupFolder.pick(from: self) { [weak self] in self?.tableView.reloadData() }
        })
        sheet.addAction(UIAlertAction(title: "Stop Copying There", style: .destructive) { [weak self] _ in
            QoLBackupFolder.clear()
            self?.tableView.reloadData()
        })
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = tableView
            popover.sourceRect = tableView.rectForRow(at: IndexPath(row: 3, section: Section.actions.rawValue))
        }
        present(sheet, animated: true)
    }

    private func tappedBackup(_ backup: BackupFile, sourceView: UIView?) {
        let sheet = UIAlertController(title: backup.url.deletingPathExtension().lastPathComponent, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "Restore", style: .default) { _ in
            QoLRestoreBackup.restore(zipAt: backup.url)
        })
        sheet.addAction(UIAlertAction(title: "Share", style: .default) { [weak self] _ in
            ShareManager.shareFiles(fileUrls: [backup.url], in: self?.hostingWindowScene)
        })
        sheet.addAction(UIAlertAction(title: "Delete", style: .destructive) { _ in
            try? FileManager.default.removeItem(at: backup.url)
            NotificationCenter.default.post(name: .QoLBackupsChanged, object: nil)
        })
        sheet.addAction(UIAlertAction(title: R.string.localizable.cancelTitle(), style: .cancel))
        if let popover = sheet.popoverPresentationController {
            popover.sourceView = sourceView ?? view
            popover.sourceRect = (sourceView ?? view).bounds
        }
        present(sheet, animated: true)
    }

    private func tappedStates(_ row: StatesRow) {
        guard let game = Database.realm.object(ofType: Game.self, forPrimaryKey: row.gameID) else { return }
        SaveStateListView.show(game: game) { [weak self] state in
            guard let state, let game = Database.realm.object(ofType: Game.self, forPrimaryKey: row.gameID) else { return }
            PlayViewController.startGame(game: game, saveState: state, in: self?.hostingWindowScene)
        }
    }
}

extension QoLSavesViewController: UITableViewDataSource, UITableViewDelegate {
    func numberOfSections(in tableView: UITableView) -> Int { Section.allCases.count }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section)! {
        case .actions: return 4
        case .backups: return max(backups.count, 1)
        case .states: return max(stateRows.count, 1)
        }
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch Section(rawValue: section)! {
        case .actions: return nil
        case .backups: return "Backups in Files > Manic EMU > Backups"
        case .states: return "Save States"
        }
    }

    func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        Section(rawValue: section) == .actions
            ? "Auto Backup saves your saves, each game's newest save states and your game list when you close a game (at most every 30 minutes, the last 5 and the biggest are kept)."
            : nil
    }

    func tableView(_ tableView: UITableView, willDisplayHeaderView view: UIView, forSection section: Int) {
        (view as? UITableViewHeaderFooterView)?.textLabel?.textColor = R.Color.LabelSecondary
    }

    func tableView(_ tableView: UITableView, willDisplayFooterView view: UIView, forSection section: Int) {
        (view as? UITableViewHeaderFooterView)?.textLabel?.textColor = R.Color.LabelSecondary
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
        cell.backgroundColor = R.Color.BackgroundSecondary
        cell.accessoryView = nil
        cell.accessoryType = .none
        cell.selectionStyle = .default
        var content = cell.defaultContentConfiguration()
        content.textProperties.color = R.Color.LabelPrimary
        content.secondaryTextProperties.color = R.Color.LabelSecondary
        content.imageProperties.tintColor = R.Color.Main
        switch Section(rawValue: indexPath.section)! {
        case .actions:
            switch indexPath.row {
            case 0:
                content.text = "Back Up Now"
                content.secondaryText = "Every save and save state, in one zip to share"
                content.image = UIImage(systemName: "archivebox.fill")
            case 1:
                content.text = "Restore Backup"
                content.secondaryText = "From a zip in Files"
                content.image = UIImage(systemName: "arrow.uturn.backward.circle.fill")
            case 3:
                content.text = "Copy Backups Outside the App"
                if let name = QoLBackupFolder.displayName {
                    content.secondaryText = "To \(name). These survive even if Manic is deleted."
                } else {
                    content.secondaryText = "Off. Pick a folder in iCloud Drive or On My iPhone so a copy survives if Manic is ever deleted."
                }
                content.image = UIImage(systemName: "externaldrive.fill.badge.checkmark")
            default:
                content.text = "Auto Backup"
                content.image = UIImage(systemName: "clock.arrow.circlepath")
                let toggle = UISwitch()
                toggle.isOn = QoLAutoBackup.isEnabled
                toggle.onTintColor = R.Color.Main
                toggle.addTarget(self, action: #selector(autoBackupSwitched(_:)), for: .valueChanged)
                cell.accessoryView = toggle
                cell.selectionStyle = .none
            }
        case .backups:
            if backups.isEmpty {
                content.text = "No backups yet"
                content.textProperties.color = R.Color.LabelSecondary
                cell.selectionStyle = .none
            } else {
                let backup = backups[indexPath.row]
                content.text = backup.url.deletingPathExtension().lastPathComponent
                content.secondaryText = "\(Self.relative.localizedString(for: backup.date, relativeTo: Date())) · \(ByteCountFormatter.string(fromByteCount: backup.size, countStyle: .file))"
                content.image = UIImage(systemName: "doc.zipper")
                cell.accessoryType = .disclosureIndicator
            }
        case .states:
            if stateRows.isEmpty {
                content.text = "No save states yet"
                content.textProperties.color = R.Color.LabelSecondary
                cell.selectionStyle = .none
            } else {
                let row = stateRows[indexPath.row]
                content.text = row.name
                content.secondaryText = "\(row.system) · \(row.count) state\(row.count == 1 ? "" : "s") · \(Self.relative.localizedString(for: row.newest, relativeTo: Date()))"
                content.image = UIImage(systemName: "bookmark.fill")
                cell.accessoryType = .disclosureIndicator
            }
        }
        cell.contentConfiguration = content
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch Section(rawValue: indexPath.section)! {
        case .actions:
            tappedAction(row: indexPath.row)
        case .backups:
            guard !backups.isEmpty else { return }
            tappedBackup(backups[indexPath.row], sourceView: tableView.cellForRow(at: indexPath))
        case .states:
            guard !stateRows.isEmpty else { return }
            tappedStates(stateRows[indexPath.row])
        }
    }

    @objc private func autoBackupSwitched(_ sender: UISwitch) {
        Settings.defalut.updateExtra(key: ExtraKey.autoBackup.rawValue, value: sender.isOn)
    }
}

/// QoL build: Import as a sheet (from the + button on Games, and wherever the app used to switch to
/// the Import tab). A short menu; upstream's import page (ImportViewController) isn't used any more.
enum QoLImport {
    static func show(in scene: UIWindowScene?) {
        let rows: [(icon: ASIcon, title: String, detail: String, action: () -> Void)] = [
            (.symbol(.plus, weight: .bold), "Add Games", "Games, saves and zips from Files", {
                FilesImporter.shared.presentImportController(in: scene)
            }),
            (.symbolImage(R.image.skin_iconSymbols()), "Import a Skin", "A skin file from Files", {
                FilesImporter.shared.presentImportController(supportedTypes: UTType.skinTypes, in: scene)
            }),
            (.symbol(.gamecontrollerFill), "Assign Skins", "Pick the skin each console uses", {
                QoLAssignSkins.show()
            }),
            (.symbol(.wifi), "Wi-Fi Transfer", WebServer.shard.isRunning ? "On: \(WebServer.shard.ipAddress)" : "Send files from a computer's browser", {
                showWiFi(in: scene)
            }),
            (.symbol(.docOnClipboard), "Paste", "Files you copied", {
                PasteImporter.paste(in: scene)
            }),
            (.symbol(.bandageFill), "Patch a ROM", "Apply a ROM hack's patch file", {
                RomPatcherView.show()
            }),
        ]
        ChevronSheetView.show(icon: .symbol(.plus, weight: .bold),
                              title: "Add",
                              cellOptions: rows.map({ .iconTitleDetailChevronCell(icon: $0.icon, title: $0.title, detail: $0.detail) }),
                              groupTogether: true,
                              completion: { index in
            guard let index, rows.indices.contains(index) else { return }
            rows[index].action()
        })
    }

    /// Turns Wi-Fi transfer on and shows the address; it stays on until turned off here or the app closes.
    private static func showWiFi(in scene: UIWindowScene?) {
        if !WebServer.shard.isRunning {
            WebServer.shard.start(in: scene)
        }
        let address = WebServer.shard.ipAddress
        guard WebServer.shard.isRunning, !address.isEmpty else {
            WebServer.shard.stop()
            UIView.makeAlert(title: "Wi-Fi Transfer",
                             detail: "It couldn't start. Connect the phone to Wi-Fi and try again.",
                             cancelTitle: R.string.localizable.gotIt())
            return
        }
        UIView.makeAlert(title: "Wi-Fi Transfer Is On",
                         detail: "On a computer on the same Wi-Fi, open this address in a browser:\n\n\(address)\n\nKeep Manic open while files are sent.",
                         cancelTitle: "Keep On",
                         confirmTitle: "Turn Off",
                         confirmAction: {
            WebServer.shard.stop()
        })
    }
}

/// QoL build: after a skin import, "Use it now?" sets it for its console, upright and sideways (whatever it has).
enum QoLUseSkin {
    /// False when it can't tell what to ask (two skins with one name, two skins for one console, a skin that
    /// doesn't fit this device): the caller then offers to open the skins as before.
    static func offer(names: [String]) -> Bool {
        let realm = Database.realm
        realm.refresh()
        var skins = [Skin]()
        for name in names {
            let matches = realm.objects(Skin.self).where({ $0.name == name && !$0.isDeleted && $0.skinType == .import })
            guard matches.count == 1, let skin = matches.first, !orientations(of: skin).isEmpty else { return false }
            skins.append(skin)
        }
        //a regular skin and a Taco Mode skin for the same console are fine together
        let places = skins.flatMap({ skin in gameTypes(for: skin).map({ "\($0.rawValue) \(QoLTacoMode.isMade(skin))" }) })
        guard !skins.isEmpty, Set(places).count == places.count else { return false }

        let list = skins.map({ skin in
            "\(skin.name) (\(gameTypes(for: skin).map({ $0.localizedShortName }).joined(separator: ", "))\(QoLTacoMode.isMade(skin) ? ", Taco Mode" : ""))"
        }).joined(separator: "\n")
        let ids = skins.map({ $0.id })
        UIView.makeAlert(title: R.string.localizable.importSkinSuccessTitle(),
                         detail: "\(list)\n\n\(skins.count == 1 ? "Use it now?" : "Use them now?") Games with a skin of their own keep it.",
                         cancelTitle: "Not Now",
                         confirmTitle: "Use Now",
                         confirmAction: {
            ids.compactMap({ Database.realm.object(ofType: Skin.self, forPrimaryKey: $0) }).forEach({ use($0) })
            UIView.makeToast(message: ids.count == 1 ? "Skin set" : "Skins set")
        })
        return true
    }

    private static func use(_ skin: Skin) {
        let isLandscapes = orientations(of: skin)
        for gameType in gameTypes(for: skin) {
            for isLandscape in isLandscapes {
                Prefference.defalut.storePrefference(kind: QoLTacoMode.isMade(skin) ? .controllerSkin : .skin,
                                                     storeKey: .orientationKey(gameType: gameType, isLandScape: isLandscape),
                                                     storeValue: skin.id)
            }
            if PlayViewController.isGaming, PlayViewController.currentGameType == gameType {
                PlayViewController.updateSkin()
            }
        }
    }

    /// The consoles that can use the skin (GB and GBC share theirs).
    private static func gameTypes(for skin: Skin) -> [GameType] {
        let registered = System.allGameTypes
        return skin.gameType.reuseSkinGameType.filter({ registered.contains($0) })
    }

    /// Which ways the skin can be held on this device (true = sideways), as the skin screen works it out.
    fileprivate static func orientations(of skin: Skin) -> [Bool] {
        guard let controllerSkin = skin.controllerSkin else { return [] }
        return [false, true].filter({ isLandscape in
            var traits = ControllerSkin.Traits.defaults(for: UIWindow.applicationWindow ?? UIWindow(frame: .init(origin: .zero, size: R.Size.ApplicationWindowSize)))
            traits.orientation = isLandscape ? .landscape : .portrait
            return controllerSkin.supportedTraits(for: traits) != nil
        })
    }
}

/// QoL build: Taco Mode, the skin a system shows while a game controller is connected (PlayViewController
/// switches to it and back). Picked per system and orientation; with nothing picked, an imported skin made for a
/// controller is used by itself.
enum QoLTacoMode {
    /// Stored when None was picked.
    private static let none = "none"

    /// Made for a clip-on controller, by its name ("Boro Sashiko GBA Controller v4"): an import offers it for Taco Mode.
    static func isMade(_ skin: Skin) -> Bool {
        skin.name.components(separatedBy: CharacterSet.alphanumerics.inverted).contains(where: {
            ["controller", "taco"].contains($0.lowercased())
        })
    }

    /// It may not fit the orientation when it wasn't picked: the caller checks that.
    static func skin(for gameType: GameType, isLandscape: Bool) -> Skin? {
        let stored = Prefference.defalut.getPrefference(kind: .controllerSkin,
                                                        storeKey: .orientationKey(gameType: gameType, isLandScape: isLandscape))
        if let id = stored?.skinValue?.skinId {
            if id == none { return nil }
            if let skin = Database.realm.object(ofType: Skin.self, forPrimaryKey: id), !skin.isDeleted { return skin }
        }
        //nothing picked, or the picked one was deleted: the system's own before one it shares (GB and GBC), newest version by name
        let made = Array(Database.realm.objects(Skin.self).where({ !$0.isDeleted && $0.skinType == .import })).filter({ isMade($0) })
        for type in [gameType] + gameType.reuseSkinGameType.filter({ $0 != gameType }) {
            if let newest = made.filter({ $0.gameType == type }).max(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) {
                return newest
            }
        }
        return nil
    }

    static func skinName(for gameType: GameType, isLandscape: Bool) -> String? {
        guard let skin = Self.skin(for: gameType, isLandscape: isLandscape),
              QoLUseSkin.orientations(of: skin).contains(isLandscape) else { return nil }
        return skin.name
    }

    /// nil: None.
    static func set(skinId: String?, for gameType: GameType, isLandscape: Bool) {
        let storeKey = Prefference.StoreKey.orientationKey(gameType: gameType, isLandScape: isLandscape)
        Prefference.defalut.storePrefference(kind: .controllerSkin, storeKey: storeKey, storeValue: skinId ?? none)
        if PlayViewController.isGaming, PlayViewController.currentGameType == gameType {
            PlayViewController.updateSkin()
        }
    }
}

/// QoL build: + > Assign Skins. Lists the consoles with the skin each one uses (upright / sideways);
/// tapping one opens the skin screen for that console, where a tap on a skin assigns it.
enum QoLAssignSkins {
    static func show() {
        let gameTypes = System.allGameTypes.filter({ !$0.externalType })
        let cells = gameTypes.map { gameType in
            ASListPage.Cell.iconTitleDetailChevronCell(title: gameType.localizedShortName,
                                                       detail: detail(for: gameType))
        }
        ChevronSheetView.show(icon: .symbolImage(R.image.skin_iconSymbols()),
                              title: "Assign Skins",
                              cellOptions: cells,
                              groupTogether: true,
                              completion: { index in
            guard let index, gameTypes.indices.contains(index) else { return }
            SkinSettingsView.show(gameType: gameTypes[index])
        })
    }

    private static func detail(for gameType: GameType) -> String {
        let portrait = skinName(for: gameType, isLandscape: false)
        let landscape = skinName(for: gameType, isLandscape: true)
        let regular = portrait == landscape ? portrait : "Portrait: \(portrait) · Landscape: \(landscape)"
        let tacoMode = [false, true].compactMap({ QoLTacoMode.skinName(for: gameType, isLandscape: $0) })
        guard let first = tacoMode.first else { return regular }
        return "\(regular) · Taco Mode: \(Set(tacoMode).count == 1 ? first : tacoMode.joined(separator: " / "))"
    }

    private static func skinName(for gameType: GameType, isLandscape: Bool) -> String {
        let stored = Prefference.defalut.getPrefference(kind: .skin,
                                                        storeKey: .orientationKey(gameType: gameType, isLandScape: isLandscape),
                                                        bestEfforts: true)
        guard let id = stored?.skinValue?.skinId,
              let skin = Database.realm.object(ofType: Skin.self, forPrimaryKey: id),
              !skin.isDeleted, skin.skinType != .default else { return "Default" }
        return skin.name
    }
}
