//
//  GamesCollectionReusableView.swift
//  ManicReader
//
//  Created by Max on 2025/1/3.
//  Copyright © 2025 Manic EMU. All rights reserved.
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import UIKit

import VisualEffectView

class GamesCollectionReusableView: UICollectionReusableView {
    private let titleContainer = UIView()
    private var titleLabel = UILabel()
    private let brandImageContainer = UIView()
    private var brandImageView = UIImageView()
    private var gamesCountButton = ASButtonView(.extraSmall(icon: .symbol(.chevronUp, colors: [R.Color.LabelSecondary]),
                                                            title: "",
                                                            titleColor: R.Color.LabelSecondary,
                                                            titlePosition: .left,
                                                            background: .clear,
                                                            sizeStyle: .fixHeight(16, insets: .zero)))
    
    var didTapGameCount: (()->Void)? = nil
    
    private var highlightString: String? = nil
    
    override init(frame: CGRect) {
        super.init(frame: frame)

        // QoL build: the system name is plain text. Its "i" button opened upstream Manic's
        // web article on the console's history; both are gone.
        titleContainer.isHidden = true
        addSubview(titleContainer)
        titleContainer.snp.makeConstraints { make in
            make.centerY.equalToSuperview()
            make.leading.equalToSuperview().offset(R.Size.ContentSpaceMedium)
        }
        titleContainer.addSubview(titleLabel)
        titleLabel.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }


        brandImageContainer.isHidden = true
        addSubview(brandImageContainer)
        brandImageContainer.snp.makeConstraints { make in
            make.centerY.equalToSuperview()
            make.leading.equalToSuperview().offset(R.Size.ContentSpaceMedium)
        }
        brandImageContainer.addSubview(brandImageView)
        brandImageView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }

        gamesCountButton.enableFocusEffects = false
        addSubview(gamesCountButton)
        gamesCountButton.snp.makeConstraints { make in
            make.centerY.equalToSuperview()
            make.trailing.equalToSuperview().inset(R.Size.ContentSpaceMedium)
            make.leading.greaterThanOrEqualTo(titleContainer.snp.trailing).offset(R.Size.ContentSpaceMedium)
        }
        gamesCountButton.didTapButton = { [weak self] in
            self?.didTapGameCount?()
        }
    }
    
    func setData(gameType: GameType, highlightString: String? = nil, gamesCount: Int = 0, isFolded: Bool = false, allowsFold: Bool = true) {
        if R.Style.GamesGroupTitleStyle == .brand && gameType != .unknown {
            titleContainer.isHidden = true
            brandImageContainer.isHidden = false
            brandImageView.image = gameType.brandImage
        } else {
            titleContainer.isHidden = false
            brandImageContainer.isHidden = true
            var title: String = ""
            if R.Style.GamesGroupTitleStyle == .abbr {
                title = gameType.localizedShortName
            } else if R.Style.GamesGroupTitleStyle == .fullName {
                title = gameType.localizedName
            } else {
                title = gameType.localizedShortName
            }
            titleLabel.attributedText = NSAttributedString(string: title, attributes: [.font: R.Font.LargeTitle(emphasis: true), .foregroundColor: R.Color.LabelPrimary]).highlightString(highlightString)
        }
        
        gamesCountButton.setTitleString("\(gamesCount) \(R.string.localizable.tabbarTitleGames())")
        gamesCountButton.isUserInteractionEnabled = allowsFold
        if !allowsFold || (UIDevice.isPhone && self.preferredLayoutStyle == .landscape) {
            gamesCountButton.setIcon(nil)
        } else {
            gamesCountButton.setIcon(.symbol(isFolded ? .chevronDown : .chevronUp, colors: [R.Color.LabelSecondary]))
        }
        self.highlightString = highlightString
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
}

