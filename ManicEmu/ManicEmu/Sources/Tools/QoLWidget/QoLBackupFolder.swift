//
//  QoLBackupFolder.swift
//  ManicEmu
//
//  QoL build: a folder outside the app (iCloud Drive, On My iPhone, a USB drive...) that every backup
//  is also copied to, picked in the Saves tab. Everything inside Manic, its own Backups folder included,
//  is deleted with the app (uninstall, a reinstall under another App ID), so this copy is the one
//  that survives. Kept as a security-scoped bookmark (UserDefaults QoLBackupFolderBookmark). Auto
//  backups there are pruned (`QoLAutoBackup.pruneOld`), like the ones inside the app; other
//  files in that folder are never touched.
//

import UIKit
import UniformTypeIdentifiers

enum QoLBackupFolder {
    private static let bookmarkKey = "QoLBackupFolderBookmark"
    private static var pickerDelegate: PickerDelegate? = nil

    /// The chosen folder, if any (resolved from its bookmark).
    static var url: URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale) else { return nil }
        if stale, let fresh = try? url.bookmarkData() {
            UserDefaults.standard.set(fresh, forKey: bookmarkKey)
        }
        return url
    }

    static var displayName: String? { url?.lastPathComponent }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
    }

    static func pick(from viewController: UIViewController, completion: @escaping () -> Void) {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        let delegate = PickerDelegate { url in
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            if let data = try? url.bookmarkData() {
                UserDefaults.standard.set(data, forKey: bookmarkKey)
                UIView.makeToast(message: "Backups will also be copied to \(url.lastPathComponent).")
            } else {
                UIView.makeToast(message: "Couldn't use that folder.")
            }
            completion()
        }
        pickerDelegate = delegate
        picker.delegate = delegate
        viewController.present(picker, animated: true)
    }

    /// Copies a finished backup zip into the chosen folder (background queue). Auto backups there keep the newest few.
    static func copy(_ zip: URL) {
        guard let folder = url else { return }
        //time to finish when the app goes to the background meanwhile (else half a file could stay there)
        var task = UIBackgroundTaskIdentifier.invalid
        task = UIApplication.shared.beginBackgroundTask(withName: "QoLBackupFolder") {
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        DispatchQueue.global(qos: .utility).async {
            defer {
                DispatchQueue.main.async {
                    if task != .invalid {
                        UIApplication.shared.endBackgroundTask(task)
                        task = .invalid
                    }
                }
            }
            let access = folder.startAccessingSecurityScopedResource()
            defer { if access { folder.stopAccessingSecurityScopedResource() } }
            let fileManager = FileManager.default
            let target = folder.appendingPathComponent(zip.lastPathComponent)
            var error: NSError?
            var copied = false
            NSFileCoordinator().coordinate(writingItemAt: target, options: .forReplacing, error: &error) { writeURL in
                try? fileManager.removeItem(at: writeURL)
                copied = (try? fileManager.copyItem(at: zip, to: writeURL)) != nil
            }
            if !copied {
                Log.error("Backup copy to \(folder.lastPathComponent) failed: \(error?.localizedDescription ?? "?")")
                DispatchQueue.main.async {
                    UIView.makeToast(message: "Couldn't copy the backup to \(folder.lastPathComponent). Pick the folder again in the Saves tab.")
                }
                return
            }
            QoLAutoBackup.pruneOld(in: folder)
        }
    }

    private final class PickerDelegate: NSObject, UIDocumentPickerDelegate {
        let picked: (URL) -> Void
        init(picked: @escaping (URL) -> Void) { self.picked = picked }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first { picked(url) }
            QoLBackupFolder.pickerDelegate = nil
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            QoLBackupFolder.pickerDelegate = nil
        }
    }
}
