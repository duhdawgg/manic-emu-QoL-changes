//
//  QoLSafety.swift
//  ManicEmu
//
//  QoL build: checks for names that come from outside the app (links, uploads, backups; archive entries
//  have FileManager.safeUnpackURL). A name like "../../Library/Realm/default.realm" must never reach a file operation: it
//  leads out of the folder it's added to, and would replace or delete the app's own files.
//  Foundation only, so CoreSource/tests/security/run.sh can compile and test it on Linux.
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import Foundation

enum QoLSafePath {
    /// One file name: no folders in it, not "." or "..".
    static func isPlainName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0")
    }
}
