//
//  QoLStateVersion.swift
//  ManicEmu
//
//  QoL build: is a DS save state from another version of the game (Europe / USA, another revision)?
//  Such a state loads, but the game freezes as soon as it reads its next data from the other ROM,
//  and its in-game save replaces this game's. The DS keeps a copy of the ROM's header at
//  0x027FFE00 in main RAM, so the state itself says which ROM it was made with.
//  State files: RetroArch's "RASTATE" file with melonDS's state in it, plain or RZIP compressed.
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

enum QoLStateVersion {
    private struct ROM {
        /// "APHP": the last letter is the region.
        var code: String
        var revision: UInt8
        
        var name: String {
            let regions: [Character: String] = ["E": "USA", "P": "Europe", "J": "Japan", "K": "Korea", "D": "Germany",
                                                "F": "France", "I": "Italy", "S": "Spain", "U": "Australia"]
            let region = code.last.flatMap { regions[$0] }
            return (region.map { "\($0), " } ?? "") + code + (revision > 0 ? ", revision \(revision)" : "")
        }
    }
    
    /// What to tell the player, or nil when it's the same version or can't be told (then it's allowed).
    static func problem(state: URL, romUrl: URL, gameType: GameType) -> String? {
        guard gameType == .ds, let made = stateROM(state), let game = fileROM(romUrl),
              made.code != game.code || made.revision != game.revision else { return nil }
        if made.code.prefix(3) != game.code.prefix(3) {
            return "This save state is from a different game (\(made.name)). This game is \(game.name)."
        }
        return "This save state is from a different version of the game.\n\nState: \(made.name)\nThis game: \(game.name)\n\nIt would freeze when the game loads the next area, and replace this game's in-game save. Load it in the version it was made with."
    }
    
    // MARK: Reading
    
    /// The header's game code (0x0C) and revision (0x1E), from bytes that start at the header.
    private static func rom(fromHeader header: Data) -> ROM? {
        let bytes = [UInt8](header)
        guard bytes.count >= 0x20 else { return nil }
        let code = bytes[0x0C..<0x10]
        guard code.allSatisfy({ (0x30...0x39).contains($0) || (0x41...0x5A).contains($0) }) else { return nil }
        return ROM(code: String(decoding: code, as: UTF8.self), revision: bytes[0x1E])
    }
    
    private static func fileROM(_ url: URL) -> ROM? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        return read(file, at: 0, count: 0x20).flatMap { rom(fromHeader: $0) }
    }
    
    private static func stateROM(_ url: URL) -> ROM? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let start = unpacked(file, at: 0, count: 20).map({ [UInt8]($0) }),
              Array(start[0..<7]) == Array("RASTATE".utf8),
              Array(start[8..<12]) == Array("MEM ".utf8),
              Array(start[16..<20]) == Array("MELN".utf8) else { return nil }
        // RASTATE and MEM headers (16), melonDS's header (16), the first section's header (16),
        // the console type (4), then main RAM
        return unpacked(file, at: 52 + 0x3FFE00, count: 0x20).flatMap { rom(fromHeader: $0) }
    }
    
    private static func read(_ file: FileHandle, at offset: UInt64, count: Int) -> Data? {
        guard (try? file.seek(toOffset: offset)) != nil,
              let data = try? file.read(upToCount: count), data.count == count else { return nil }
        return data
    }
    
    private static func number(_ data: Data) -> Int {
        data.reversed().reduce(0) { $0 << 8 | Int($1) }
    }
    
    /// Bytes of the state as it is unpacked. RZIP: "#RZIPv", version, "#", chunk size (4 bytes),
    /// whole size (8), then for each chunk its packed size (4) and a zlib stream.
    private static func unpacked(_ file: FileHandle, at offset: Int, count: Int) -> Data? {
        guard let header = read(file, at: 0, count: 20) else { return nil }
        guard header.prefix(6) == Data("#RZIPv".utf8) else {
            return read(file, at: UInt64(offset), count: count)
        }
        let chunkSize = number(header.subdata(in: 8..<12))
        guard chunkSize > 0, chunkSize <= 16 * 1024 * 1024 else { return nil }
        var position: UInt64 = 20
        var result = Data()
        for index in 0...((offset + count - 1) / chunkSize) {
            guard let size = read(file, at: position, count: 4).map({ number($0) }), size > 6 else { return nil }
            if index >= offset / chunkSize {
                // .zlib here is the bare deflate stream: without zlib's 2 bytes before and 4 after it
                guard let packed = read(file, at: position + 4, count: size),
                      let plain = try? (packed.subdata(in: 2..<(size - 4)) as NSData).decompressed(using: .zlib) else { return nil }
                result.append(plain as Data)
            }
            position += 4 + UInt64(size)
        }
        let start = offset % chunkSize
        guard result.count >= start + count else { return nil }
        return result.subdata(in: start..<(start + count))
    }
}
