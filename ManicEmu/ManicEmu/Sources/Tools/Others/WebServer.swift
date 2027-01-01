//
//  WebServer.swift
//  ManicEmu
//
//  Created by Max on 2025/1/21.
//  Copyright © 2025 Manic EMU. All rights reserved.
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import GCDWebServer
import GCDWebUploader

class WebServer: NSObject {
    static let shard = WebServer()
    private weak var scene: UIWindowScene? = nil
    
    var ipAddress: String {
        if let webServer = webServer, let serverURL = webServer.serverURL, let host = serverURL.host, let port = serverURL.port {
             return "\(host):\(port)"
        }
        return ""
    }
    
    var isRunning: Bool {
        if let webServer = webServer {
            return webServer.isRunning
        }
        return false
    }
    
    private override init(){}
    private var webServer: GCDWebUploader?
    //QoL build: stopping closes the port in the background, and a start right after it waits for that
    private let closing = DispatchQueue(label: "QoLWebServerClosing")
    //QoL build: the names sent so far: a second file of one name doesn't replace the first
    private var fileNames = Set<String>()
    private let fileNamesLock = NSLock()
    
    //QoL build: the page asks for this name and code, so other people on the Wi-Fi can't send files
    static let userName = "manic"
    private(set) var code = ""
    
    func start(in scene: UIWindowScene?) {
        guard webServer == nil else { return }
        closing.sync {}
        self.scene = scene
        fileNamesLock.withLock { fileNames = [] }
        code = QoLUpload.newCode()
        webServer = GCDWebUploader(uploadDirectory: R.Path.UploadWorkSpace)
        webServer?.allowedFileExtensions = FileType.allSupportFileExtension()
        //QoL build: used instead of the uploader's own /upload (the handler added last wins). That one puts the
        //sent file name into the path as it is, and deletes a file already there before any check.
        webServer?.addHandler(forMethod: "POST", path: "/upload", request: GCDWebServerMultiPartFormRequest.self) { [weak self] request in
            return self?.receiveUpload(request) ?? GCDWebServerResponse(statusCode: 503)
        }
        if FileManager.default.fileExists(atPath: R.Path.UploadWorkSpace) {
            try? FileManager.default.removeItem(atPath: R.Path.UploadWorkSpace)
        }
        try? FileManager.default.createDirectory(atPath: R.Path.UploadWorkSpace, withIntermediateDirectories: true)
        do {
            try webServer?.start(options: [
                GCDWebServerOption_Port: 6969,
                GCDWebServerOption_AuthenticationMethod: GCDWebServerAuthenticationMethod_DigestAccess,
                GCDWebServerOption_AuthenticationAccounts: [Self.userName: code]
            ])
        } catch {
            //QoL build: so that it can be tried again
            webServer = nil
            Log.debug("Wi-Fi import didn't start: \(error)")
            UIView.makeToast(message: "Wi-Fi Import couldn't start. Closing other emulator apps may help.")
        }
    }
    
    /// What to type on the computer.
    func showSignIn() {
        guard isRunning else { return }
        guard !ipAddress.isEmpty else {
            UIView.makeAlert(title: "Wi-Fi Import",
                             detail: "This phone isn't on Wi-Fi. Connect it to the same Wi-Fi as your computer, then tap Wi-Fi here again.",
                             cancelTitle: "OK")
            return
        }
        UIView.makeAlert(title: "Wi-Fi Import",
                         detail: "On your computer, open http://\(ipAddress) and sign in.\n\nName: \(Self.userName)\nCode: \(code)",
                         cancelTitle: "OK")
    }
    
    private func receiveUpload(_ request: GCDWebServerRequest) -> GCDWebServerResponse {
        guard !QoLUpload.isFromAnotherSite(origin: request.headers["Origin"], host: request.headers["Host"]),
              let form = request as? GCDWebServerMultiPartFormRequest,
              let file = form.firstFile(forControlName: "files[]"),
              let name = QoLUpload.fileName(file.fileName, allowed: FileType.allSupportFileExtension()) else {
            return GCDWebServerResponse(statusCode: 403)
        }
        let target = fileNamesLock.withLock { QoLGameFiles.place(for: name, in: R.Path.UploadWorkSpace, taken: &fileNames) }
        do {
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: target.path) {
                try FileManager.default.removeItem(at: target)
            }
            try FileManager.default.moveItem(at: URL(fileURLWithPath: file.temporaryPath), to: target)
        } catch {
            return GCDWebServerResponse(statusCode: 500)
        }
        DispatchQueue.main.async { [weak self] in
            FilesImporter.importFiles(urls: [target], in: self?.scene)
        }
        let response: GCDWebServerResponse? = GCDWebServerDataResponse(jsonObject: [String: String]())
        return response ?? GCDWebServerResponse(statusCode: 200)
    }
    
    func stop() {
        guard let webServer else { return }
        self.webServer = nil
        closing.async {
            if webServer.isRunning {
                webServer.stop()
            }
        }
    }
}
