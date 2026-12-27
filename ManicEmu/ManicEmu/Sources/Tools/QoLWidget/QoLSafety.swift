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

/// Wi-Fi import (WebServer)
enum QoLUpload {
    /// The name to store an uploaded file under: folders in the sent name are dropped, and only file
    /// types Manic imports are taken. Nil: refuse it.
    static func fileName(_ sent: String, allowed extensions: [String]) -> String? {
        let name = sent.replacingOccurrences(of: "\\", with: "/").components(separatedBy: "/").last ?? ""
        guard QoLSafePath.isPlainName(name), !name.hasPrefix("."),
              extensions.contains((name as NSString).pathExtension.lowercased()) else { return nil }
        return name
    }

    /// True when a page of another website sent the request (browsers add Origin to every upload).
    static func isFromAnotherSite(origin: String?, host: String?) -> Bool {
        guard let origin else { return false }
        guard let host else { return true }
        return origin.lowercased() != "http://\(host.lowercased())"
    }

    /// 8 digits, new for every start of the server.
    static func newCode() -> String {
        (0..<8).map { _ in String(Int.random(in: 0...9)) }.joined()
    }
}

enum QoLSignIns {
    /// A settings `extras` JSON without the given keys. Nil when it can't be read: then store nothing.
    static func removing(_ keys: [String], from extras: Data) -> Data? {
        guard var values = (try? JSONSerialization.jsonObject(with: extras)) as? [String: Any] else { return nil }
        keys.forEach { values[$0] = nil }
        return try? JSONSerialization.data(withJSONObject: values)
    }
}

enum QoLSite {
    /// True for https pages of `domain` and its subdomains, not for "gamehacking.org.example.com".
    static func isPage(_ url: URL?, of domain: String) -> Bool {
        guard let url, url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return false }
        return host == domain || host.hasSuffix("." + domain)
    }
}
