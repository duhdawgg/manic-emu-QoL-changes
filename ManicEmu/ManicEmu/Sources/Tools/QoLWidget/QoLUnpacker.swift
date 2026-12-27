//
//  QoLUnpacker.swift
//  ManicEmu
//
//  QoL build: unpacks the .zip and .7z files picked for an import (any number of them). Upstream unpacked
//  them one after another without a word (a .7z takes about 7 times as long as a .zip), and went through a
//  .7z from its start again for every file in it. Here:
//  - a few archives are unpacked at the same time, the rest wait their turn (each .7z needs memory for its
//    dictionary, so not all at once);
//  - a .7z is gone through once;
//  - only wanted files are written (no .txt and the like);
//  - every archive gets its own folder, so two archives holding the same file name can't overwrite each other;
//  - one bad archive doesn't stop the others.
//  No UI and no app types in here: CoreSource/tests/unpack/run.sh runs this file on Linux.
//

import Foundation
import PLzmaSDK
import ZIPFoundation

enum QoLUnpacker {
    struct Outcome {
        let archive: URL
        /// The unpacked files, in the archive's order.
        var files = [URL]()
        /// Set when the archive (or a file in it) couldn't be unpacked. Its good files are still in `files`.
        var error: Error? = nil
    }

    enum UnpackError: Error {
        case notUnpacked(String)
    }

    /// Never games or saves, whatever system also uses the ending (readme, pictures, links, PC programs).
    static let ignoredExtensions: Set<String> = ["txt", "nfo", "diz", "url", "htm", "html", "pdf", "rtf", "doc", "docx",
                                                 "jpg", "jpeg", "png", "gif", "bmp", "webp", "ini", "conf", "info",
                                                 "exe", "bat", "com", "cmd", "db", "ds_store"]

    static func isIgnored(_ path: String) -> Bool {
        let parts = path.replacingOccurrences(of: "\\", with: "/").split(separator: "/").map(String.init)
        guard let name = parts.last else { return true }
        //hidden files, and the copies macOS puts in __MACOSX
        if name.hasPrefix(".") || parts.contains("__MACOSX") { return true }
        let lower = name.lowercased()
        if lower.hasPrefix("readme") { return true } //README.md would be a Mega Drive game
        return ignoredExtensions.contains((lower as NSString).pathExtension)
    }

    /// How many at a time: big archives use big dictionaries (often 64 MB and up).
    static func workerCount(sizes: [Int64], cores: Int = ProcessInfo.processInfo.activeProcessorCount) -> Int {
        let biggest = sizes.max() ?? 0
        let most = biggest > 256 * 1024 * 1024 ? 2 : 3
        return max(1, min(most, sizes.count, cores - 1))
    }

    /// Unpacks every archive below `base` and returns one outcome per archive, in the same order. Blocks: not for the main thread.
    /// - wanted: whether a file of this name is imported (ignored ones are never asked about).
    /// - zipName: a zip entry's name in the right text encoding.
    /// - target: the safe place for an entry, nil when its name points outside its folder.
    /// - progress: 0...1 over all archives, from any thread.
    /// - log: a line when an archive starts and ends, from any thread.
    static func unpack(_ archives: [URL], to base: URL,
                       wanted: @escaping (String) -> Bool,
                       zipName: @escaping (Entry) -> String = { $0.path },
                       target: @escaping (_ folder: String, _ entry: String) -> URL?,
                       progress: ((Double) -> Void)? = nil,
                       log: ((String) -> Void)? = nil) -> [Outcome] {
        guard !archives.isEmpty else { return [] }
        let sizes = archives.map { url -> Int64 in
            ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.int64Value ?? 0
        }
        let meter = Meter(sizes: sizes, report: progress)
        let results = Results(count: archives.count)
        let queue = OperationQueue()
        queue.qualityOfService = .userInitiated
        queue.maxConcurrentOperationCount = workerCount(sizes: sizes)
        for (index, archive) in archives.enumerated() {
            queue.addOperation {
                autoreleasepool {
                    let folder = base.appendingPathComponent(UUID().uuidString)
                    let start = Date()
                    log?("Unpack start: \(archive.lastPathComponent), \(sizes[index] / 1_000_000) MB")
                    var outcome = Outcome(archive: archive)
                    let keep = { (path: String) in !isIgnored(path) && wanted(path) }
                    let step = { (part: Double) in meter.set(index, part) }
                    do {
                        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        if archive.pathExtension.lowercased() == "7z" {
                            try unpack7z(archive, folder: folder, keep: keep, target: target, step: step, into: &outcome)
                        } else {
                            try unpackZip(archive, folder: folder, keep: keep, zipName: zipName, target: target, step: step, into: &outcome)
                        }
                    } catch {
                        outcome.error = error
                    }
                    if outcome.files.isEmpty { try? FileManager.default.removeItem(at: folder) }
                    meter.set(index, 1)
                    log?("Unpack end: \(archive.lastPathComponent), \(outcome.files.count) file(s), "
                         + String(format: "%.1f s", Date().timeIntervalSince(start)) + (outcome.error.map { ", error: \($0)" } ?? ""))
                    results.set(index, outcome)
                }
            }
        }
        queue.waitUntilAllOperationsAreFinished()
        return results.all
    }

    /// Folders of earlier imports. Not the newest ones: a save that needs an answer first is still read from there.
    static func removeOldFolders(in base: URL, olderThan age: TimeInterval = 3600) {
        let folders = (try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for folder in folders {
            guard UUID(uuidString: folder.lastPathComponent) != nil,
                  let date = (try? folder.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
                  Date().timeIntervalSince(date) > age else { continue }
            try? FileManager.default.removeItem(at: folder)
        }
    }

    // MARK: - One archive

    private static func unpack7z(_ archive: URL, folder: URL, keep: (String) -> Bool,
                                 target: (String, String) -> URL?, step: @escaping (Double) -> Void,
                                 into outcome: inout Outcome) throws {
        let listener = ProgressListener(step)
        let decoder = try Decoder(stream: InStream(path: Path(archive.path)), fileType: .sevenZ, delegate: listener)
        guard try decoder.open() else { throw UnpackError.notUnpacked(archive.lastPathComponent) }
        let items = try ItemArray()
        var targets = [(url: URL, size: UInt64)]()
        for index in 0..<(try decoder.count()) {
            let item = try decoder.item(at: index)
            if item.isDir { continue }
            let path = try item.path().description
            //PLzma writes an item at its own path, so a name that points outside the folder is left out
            guard keep(path), let url = target(folder.path, path) else { continue }
            try items.add(item: item)
            targets.append((url, item.size))
        }
        guard !targets.isEmpty else { return }
        var failure: Error? = nil
        do {
            //All of them in one go: file by file, a "solid" archive is unpacked from its start again each time
            if try !decoder.extract(items: items, to: Path(folder.path)) {
                failure = UnpackError.notUnpacked(archive.lastPathComponent)
            }
        } catch {
            failure = error
        }
        withExtendedLifetime(listener) {}
        if let failure {
            //Which files are whole isn't known, so none is used
            try? FileManager.default.removeItem(at: folder)
            throw failure
        }
        for (url, size) in targets {
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            if attributes?[.type] as? FileAttributeType == .typeRegular,
               (attributes?[.size] as? NSNumber)?.uint64Value == size {
                outcome.files.append(url)
            } else {
                outcome.error = UnpackError.notUnpacked(url.lastPathComponent)
            }
        }
    }

    private static func unpackZip(_ archive: URL, folder: URL, keep: (String) -> Bool, zipName: (Entry) -> String,
                                  target: (String, String) -> URL?, step: (Double) -> Void,
                                  into outcome: inout Outcome) throws {
        let zip = try Archive(url: archive, accessMode: .read, pathEncoding: nil)
        var entries = [(entry: Entry, url: URL)]()
        for entry in zip where entry.type == .file {
            let name = zipName(entry)
            guard keep(name), let url = target(folder.path, name) else { continue }
            entries.append((entry, url))
        }
        let total = max(1, entries.reduce(Double(0)) { $0 + Double($1.entry.uncompressedSize) })
        var done = Double(0)
        for (entry, url) in entries {
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                guard FileManager.default.createFile(atPath: url.path, contents: nil) else {
                    throw UnpackError.notUnpacked(url.lastPathComponent)
                }
                let file = try FileHandle(forWritingTo: url)
                defer { try? file.close() }
                let checksum = try zip.extract(entry, bufferSize: 1024 * 1024) { data in
                    try file.write(contentsOf: data)
                    done += Double(data.count)
                    step(done / total)
                }
                guard checksum == entry.checksum else { throw UnpackError.notUnpacked(url.lastPathComponent) }
                outcome.files.append(url)
            } catch {
                try? FileManager.default.removeItem(at: url)
                outcome.error = error
            }
        }
    }

    // MARK: - Helpers

    private final class ProgressListener: DecoderDelegate {
        private let step: (Double) -> Void
        init(_ step: @escaping (Double) -> Void) { self.step = step }
        func decoder(decoder: Decoder, path: String, progress: Double) { step(progress) }
    }

    private final class Results: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [Outcome?]
        init(count: Int) { items = Array(repeating: nil, count: count) }
        func set(_ index: Int, _ outcome: Outcome) { lock.lock(); items[index] = outcome; lock.unlock() }
        var all: [Outcome] { lock.lock(); defer { lock.unlock() }; return items.compactMap { $0 } }
    }

    /// Adds up the archives' progress by their size; reports whole percents only.
    private final class Meter: @unchecked Sendable {
        private let lock = NSLock()
        private let weights: [Double]
        private var parts: [Double]
        private var lastPercent = -1
        private let report: ((Double) -> Void)?
        init(sizes: [Int64], report: ((Double) -> Void)?) {
            let total = max(1, sizes.reduce(0) { $0 + Double($1) })
            weights = sizes.map { Double($0) / total }
            parts = Array(repeating: 0, count: sizes.count)
            self.report = report
        }
        func set(_ index: Int, _ part: Double) {
            guard let report else { return }
            lock.lock()
            parts[index] = max(parts[index], min(1, part))
            let all = min(1, zip(weights, parts).reduce(0) { $0 + $1.0 * $1.1 })
            let percent = Int(all * 100)
            let changed = percent > lastPercent
            if changed { lastPercent = percent }
            lock.unlock()
            if changed { report(all) }
        }
    }
}
