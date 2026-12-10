//
//  ImportViewController.swift
//  ManicEmu
//
//  Created by Aoshuang Lee on 2024/12/29.
//  Copyright © 2024 Manic EMU. All rights reserved.
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import UIKit

/// QoL build: one column on every screen. The left column (iPad, foldable iPhone) and the side
/// menu (swipe from the left edge) only offered the cloud drives and network shares, which are gone.
class ImportViewController: BaseViewController {
    private lazy var importServiceListView: ImportServiceListView = {
        let view = ImportServiceListView()
        return view
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        self.setupViews()
    }
    
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if (UIDevice.isPad || UIDevice.isPhoneDuoInnerFullScreen), hostingWindow != nil {
            updateViewsForLargeScreen()
        } else if UIDevice.isPhoneDuo {
            importServiceListView.snp.remakeConstraints { make in
                make.top.bottom.equalToSuperview()
                if UIDevice.isPhoneDuoCompactWidth {
                    make.leading.trailing.equalTo(view.safeAreaLayoutGuide)
                } else {
                    make.leading.trailing.equalToSuperview()
                }
            }
        }
    }
    
    private func setupViews() {
        if UIDevice.isPhone {
            view.addSubview(importServiceListView)
            importServiceListView.snp.makeConstraints { make in
                make.top.bottom.equalToSuperview()
                make.leading.trailing.equalTo(view.safeAreaLayoutGuide)
            }
        } else {
            view.backgroundColor = UIColor(.dm, light: .white, dark: .black)
            importServiceListView.backgroundColor = R.Color.BackgroundPrimary
            view.addSubview(importServiceListView)
        }
    }
    
    private func updateViewsForLargeScreen() {
        guard UIDevice.isPad || UIDevice.isPhoneDuoInnerFullScreen else { return }
        guard hostingWindow != nil else { return }
        importServiceListView.snp.remakeConstraints { make in
            make.top.bottom.equalToSuperview()
            make.leading.trailing.equalTo(view.safeAreaLayoutGuide)
        }
    }
}

