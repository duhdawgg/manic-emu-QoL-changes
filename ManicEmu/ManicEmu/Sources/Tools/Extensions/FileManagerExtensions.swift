//
//  FileManagerExtensions.swift
//  ManicEmu
//
//  Created by Max on 2025/1/20.
//  Copyright © 2025 Manic EMU. All rights reserved.
//
// SPDX-License-Identifier: AGPL-3.0-or-later

extension FileManager {
    static func safeMoveItem(at srcURL: URL, to dstURL: URL, shouldReplace: Bool = false) throws {
        do {
            try completePath(url: dstURL)
            let manager = FileManager.default
            if shouldReplace, manager.fileExists(atPath: dstURL.path) {
                //QoL: the old file (often a save) goes aside first and comes back if the move fails; it was
                //deleted before, also when there was nothing to move in its place
                if srcURL.resolvingSymlinksInPath().standardizedFileURL.path == dstURL.resolvingSymlinksInPath().standardizedFileURL.path {
                    return
                }
                let oldURL = dstURL.deletingLastPathComponent().appendingPathComponent(".manic-old-\(UUID().uuidString)")
                try manager.moveItem(at: dstURL, to: oldURL)
                do {
                    try manager.moveItem(at: srcURL, to: dstURL)
                } catch {
                    //a move from another volume can leave half a file
                    try? safeRemoveItem(at: dstURL)
                    try? manager.moveItem(at: oldURL, to: dstURL)
                    throw error
                }
                try? safeRemoveItem(at: oldURL)
                return
            }
            try manager.moveItem(at: srcURL, to: dstURL)
        } catch {
            throw error
        }
    }
    
    static func safeCopyItem(at srcURL: URL, to dstURL: URL, shouldReplace: Bool = false) throws {
        do {
            try completePath(url: dstURL)
            let manager = FileManager.default
            if shouldReplace, manager.fileExists(atPath: dstURL.path) {
                //QoL: copy first, then swap. The old file (often a save) was deleted before copying, so a
                //failed copy (full phone, unreadable file) lost it; so did copying a file onto itself.
                if srcURL.resolvingSymlinksInPath().standardizedFileURL.path == dstURL.resolvingSymlinksInPath().standardizedFileURL.path {
                    return
                }
                let tempURL = dstURL.deletingLastPathComponent().appendingPathComponent(".manic-copy-\(UUID().uuidString)")
                do {
                    try manager.copyItem(at: srcURL, to: tempURL)
                    try safeRemoveItem(at: dstURL)
                    try manager.moveItem(at: tempURL, to: dstURL)
                } catch {
                    if manager.fileExists(atPath: dstURL.path) {
                        try? safeRemoveItem(at: tempURL)
                    }
                    throw error
                }
                return
            }
            try manager.copyItem(at: srcURL, to: dstURL)
        } catch {
            throw error
        }
    }
    
    static func safeReplaceDirectory(at srcURL: URL, to dstURL: URL) throws {
        guard isDirectory(at: srcURL) else { return }
        do {
            let contents = try FileManager.default.contentsOfDirectory(atPath: srcURL.path)
            try completePath(url: dstURL)
            for content in contents {
                let contentDstURL = dstURL.appendingPathComponent(content)
                try completePath(url: contentDstURL)
                try safeCopyItem(at: srcURL.appendingPathComponent(content), to: contentDstURL, shouldReplace: true)
            }
        } catch {
            throw error
        }
    }
    
    static func safeRemoveItem(at url: URL) throws {
        do {
            let manager = FileManager.default
            if manager.fileExists(atPath: url.path) {
                try manager.removeItem(at: url)
            }
        } catch {
            throw error
        }
    }
    
    static func safeMergeDirectories(srcURL: URL, dstURL: URL) throws {
        let fileManager = FileManager.default
        
        guard fileManager.fileExists(atPath: srcURL.path) else {
            throw NSError(domain: "MergeError", code: 1, userInfo: [NSLocalizedDescriptionKey: "Source not exists"])
        }
        
        try completePath(url: dstURL)
        
        let items = try fileManager.contentsOfDirectory(at: srcURL, includingPropertiesForKeys: [.isDirectoryKey], options: [])
        
        for item in items {
            let destItem = dstURL.appendingPathComponent(item.lastPathComponent)
            
            let resourceValues = try item.resourceValues(forKeys: [.isDirectoryKey])
            let isDirectory = resourceValues.isDirectory ?? false
            
            if isDirectory {
                // Recursively merge folders (without overwriting entire folders)
                try safeMergeDirectories(srcURL: item, dstURL: destItem)
            } else {
                // File: Overwrite if exists
                try safeCopyItem(at: item, to: destItem, shouldReplace: true)
            }
        }
    }
    
    static func completePath(url: URL) throws {
        do {
            let manager = FileManager.default
            if manager.fileExists(atPath: url.path) {
                return
            } else {
                if isDirectory(at: url) {
                    try manager.createDirectory(at: url, withIntermediateDirectories: true)
                } else {
                    try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                }
            }
        } catch {
            throw error
        }
    }
    
    static func isDirectory(at url: URL) -> Bool {
        do {
            let resourceValues = try url.resourceValues(forKeys: [.isDirectoryKey])
            return resourceValues.isDirectory == true
        } catch {
            return false
        }
    }
}
