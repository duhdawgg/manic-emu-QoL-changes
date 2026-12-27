//
//  QoLCheatList.swift
//  ManicEmu
//
//  QoL build: a built-in cheat list (game > Cheat Codes > search button > Built-in Cheat List).
//  The cheat files of libretro-database (cht/<system>/<game>.cht, the codes RetroArch offers) are
//  listed by name in System.core/Cheats/<repo>.txt (CoreSource/tests/cheats/make_lists.py); the
//  game's name is matched against them like a cover (CoverNameMatch.candidates), the file is fetched
//  from GitHub, and the cheats picked are added to the game's list, switched off. DS, GBA, GBC, GB
//  (libretro-database has no 3DS cheats).
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import UIKit
import RealmSwift

enum QoLCheatList {
    struct Cheat {
        var name: String
        /// As in the file: hex words joined by "+".
        var code: String
    }

    static let root = "https://raw.githubusercontent.com/libretro/libretro-database/master/cht"

    static func isSupported(_ gameType: GameType) -> Bool {
        [.ds, .gba, .gbc, .gb, .chm].contains(gameType)
    }

    /// Names in System.core/Cheats/<repo>.txt (without ".cht").
    private static func names(repo: String) -> [String] {
        let path = R.Path.Resource.appendingPathComponent("Cheats/\(repo).txt")
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        return text.components(separatedBy: "\n").filter { !$0.isEmpty }
    }

    /// Main thread. Finds the game's cheat file, fetches it and shows the picker.
    static func show(for game: Game, in scene: UIWindowScene?) {
        guard isSupported(game.gameType), let repo = QoLBoxArts.repo(for: game.gameType) else {
            UIView.makeToast(message: "The built-in cheat list has DS, GBA, GBC and GB games.")
            return
        }
        let gameID = game.id
        let queries = [game.name, game.displayName]
        UIView.makeLoading()
        DispatchQueue.global(qos: .userInitiated).async {
            let list = QoLCheatList.names(repo: repo)
            var match: String? = nil
            for query in queries where match == nil {
                match = CoverNameMatch.candidates(query: query, fileNames: list).first?.fileName
            }
            guard let match,
                  let url = URL(string: QoLCheatList.root)?
                    .appendingPathComponent(repo.replacingOccurrences(of: "_", with: " "))
                    .appendingPathComponent(match + ".cht") else {
                DispatchQueue.main.async {
                    UIView.hideLoading()
                    UIView.makeToast(message: "No cheats found for this game in the built-in list.")
                }
                return
            }
            URLSession.shared.dataTask(with: url) { data, response, _ in
                let ok = (response as? HTTPURLResponse)?.statusCode == 200
                let cheats = ok ? data.flatMap { String(data: $0, encoding: .utf8) }.map(QoLCheatList.parse) ?? [] : []
                DispatchQueue.main.async {
                    UIView.hideLoading()
                    guard !cheats.isEmpty else {
                        UIView.makeToast(message: ok ? "That cheat file has no codes." : "Couldn't download the cheats. Check your connection.")
                        return
                    }
                    let picker = QoLCheatPickerViewController(title: match, cheats: cheats) { picked in
                        QoLCheatList.add(picked, toGameID: gameID)
                    }
                    let navigation = UINavigationController(rootViewController: picker)
                    topViewController(in: scene)?.present(navigation, animated: true)
                }
            }.resume()
        }
    }

    /// cheatN_desc / cheatN_code lines; entries without a code (section titles) are left out.
    static func parse(_ text: String) -> [Cheat] {
        var descs = [Int: String](), codes = [Int: String]()
        for line in text.components(separatedBy: .newlines) {
            guard let equals = line.firstIndex(of: "=") else { continue }
            let key = line[..<equals].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 {
                value = String(value.dropFirst().dropLast())
            }
            guard key.hasPrefix("cheat") else { continue }
            let rest = key.dropFirst("cheat".count)
            guard let underscore = rest.firstIndex(of: "_"), let index = Int(rest[..<underscore]) else { continue }
            switch rest[rest.index(after: underscore)...] {
            case "desc": descs[index] = value
            case "code": codes[index] = value
            default: break
            }
        }
        return codes.keys.sorted().compactMap { index in
            guard let code = codes[index]?.trimmingCharacters(in: .whitespaces), !code.isEmpty else { return nil }
            let name = descs[index].flatMap { $0.isEmpty ? nil : $0 } ?? "Cheat \(index + 1)"
            return Cheat(name: name, code: code)
        }
    }

    /// Adds them to the game, off, with the type the Add Cheat screen would detect.
    private static func add(_ cheats: [Cheat], toGameID gameID: String) {
        guard !cheats.isEmpty,
              let game = Database.realm.object(ofType: Game.self, forPrimaryKey: gameID) else { return }
        let formats = Array(game.gameType.manicEmuCore?.supportedCheatFormats ?? [])
            .sorted { $0.name < $1.name }
        var existing = Set(game.gameCheats.filter { !$0.isDeleted }.map { $0.code })
        var added = 0
        Game.change { _ in
            for cheat in cheats {
                let words = cheat.code.components(separatedBy: "+").map { $0.trimmingCharacters(in: .whitespaces) }
                var code = words.joined(separator: "\n")
                var type = formats.first?.type.rawValue ?? CheatType.autoDetect.rawValue
                if let detected = AddCheatCodeView.checkCheat(cheatCode: words.joined(), supportedCheatFormats: formats) {
                    code = detected.formatString
                    type = detected.cheatFormat.type.rawValue
                }
                guard existing.insert(code).inserted else { continue }
                let gameCheat = GameCheat()
                gameCheat.name = cheat.name
                gameCheat.code = code
                gameCheat.type = type
                game.gameCheats.append(gameCheat)
                added += 1
            }
        }
        UIView.makeToast(message: added == 0
                         ? "Those cheats are already in the list."
                         : "Added \(added) cheat\(added == 1 ? "" : "s"). Switch them on in the list.")
    }
}

/// A plain list to tick cheats in, with Add.
final class QoLCheatPickerViewController: UITableViewController {
    private let cheats: [QoLCheatList.Cheat]
    private let onAdd: ([QoLCheatList.Cheat]) -> Void
    private var picked = Set<Int>()

    init(title: String, cheats: [QoLCheatList.Cheat], onAdd: @escaping ([QoLCheatList.Cheat]) -> Void) {
        self.cheats = cheats
        self.onAdd = onAdd
        super.init(style: .insetGrouped)
        self.title = title
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cheat")
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .cancel, target: self, action: #selector(cancel))
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Add", style: .done, target: self, action: #selector(addPicked))
        navigationItem.rightBarButtonItem?.isEnabled = false
        navigationController?.navigationBar.prefersLargeTitles = false
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        "\(cheats.count) cheats · tick the ones you want"
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        cheats.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "cheat", for: indexPath)
        var content = cell.defaultContentConfiguration()
        content.text = cheats[indexPath.row].name
        content.secondaryText = cheats[indexPath.row].code.replacingOccurrences(of: "+", with: " ")
        content.secondaryTextProperties.numberOfLines = 2
        content.secondaryTextProperties.color = .secondaryLabel
        cell.contentConfiguration = content
        cell.accessoryType = picked.contains(indexPath.row) ? .checkmark : .none
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if picked.contains(indexPath.row) {
            picked.remove(indexPath.row)
        } else {
            picked.insert(indexPath.row)
        }
        tableView.reloadRows(at: [indexPath], with: .none)
        navigationItem.rightBarButtonItem?.isEnabled = !picked.isEmpty
        navigationItem.rightBarButtonItem?.title = picked.isEmpty ? "Add" : "Add \(picked.count)"
    }

    @objc private func cancel() {
        dismiss(animated: true)
    }

    @objc private func addPicked() {
        let chosen = picked.sorted().map { cheats[$0] }
        dismiss(animated: true) { [onAdd] in
            onAdd(chosen)
        }
    }
}
