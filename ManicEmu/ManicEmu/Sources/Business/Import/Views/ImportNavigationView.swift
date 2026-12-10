//
//  ImportNavigationView.swift
//  ManicEmu
//
//  Created by Daiuno on 2026/6/23.
//  Copyright © 2026 Manic EMU. All rights reserved.
//

class ImportNavigationView: BaseView {
    private var appTitle: ASIconView = {
        let view = ASIconView(.image(R.image.app_title()!))
        return view
    }()
    
    lazy var toolsView: ASSymbolsButtonView = {
        let view = ASSymbolsButtonView(icons: getTools())
        view.containerInsets = .init(inset: R.Size.ContentSpaceTiny)
        return view
    }()
    
    private var beginDownloadNotification: Any? = nil
    private var stopDownloadNotification: Any? = nil
    
    deinit {
        if let beginDownloadNotification = beginDownloadNotification {
            NotificationCenter.default.removeObserver(beginDownloadNotification)
        }
        if let stopDownloadNotification = stopDownloadNotification {
            NotificationCenter.default.removeObserver(stopDownloadNotification)
        }
    }
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        
        //QoL build: no "+" button. It added cloud drives and network shares, which are gone.
        addSubview(toolsView)
        
        toolsView.snp.makeConstraints { make in
            make.trailing.equalToSuperview().offset(-R.Size.ContentSpaceLarge)
            make.centerY.equalToSuperview()
            make.height.equalTo(R.Size.ButtonSmall)
        }
        
        beginDownloadNotification = NotificationCenter.default.addObserver(forName: R.NotificationName.BeginDownload, object: nil, queue: .main) { [weak self] notification in
            guard let self else { return }
            self.updateToolsView()
        }
        
        stopDownloadNotification = NotificationCenter.default.addObserver(forName: R.NotificationName.StopDownload, object: nil, queue: .main) { [weak self] notification in
            guard let self else { return }
            self.updateToolsView()
        }
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func updateToolsView() {
        toolsView.icons = getTools()
    }
    
    private func getTools() -> [ASIcon] {
        //QoL build: no help (?) button (it opened upstream Manic's web guide)
        return [
            .symbolImage(R.image.cloudDownload_iconSymbols(), animated: DownloadManager.shared.hasDownloadTask)
        ]
    }
}

