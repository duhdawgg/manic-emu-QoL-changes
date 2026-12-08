//
//  AirPlayViewController.swift
//  ManicEmu
//
//  Created by Daiuno on 2025/3/9.
//  Copyright © 2025 Manic EMU. All rights reserved.
//
// SPDX-License-Identifier: AGPL-3.0-or-later



class AirPlayViewController: UIViewController {
    private var gameContainerView = UIView()
    
    var gameView: GameView?
    
    weak var libretroView: UIView?
    
    ///The game view's size on the TV in its own points (what addLibretroView returned), and how
    ///many times bigger it is laid out (see setDrawingScale).
    private var gameViewSize: CGSize = .zero
    private(set) var drawingScale: CGFloat = 1
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        let icon = UIImageView(image: R.image.file_icon())
        view.addSubview(icon)
        icon.snp.makeConstraints { make in
            make.center.equalToSuperview()
            make.size.equalTo(200)
        }
        
        let label = UILabel(text: R.string.localizable.airPlayDesc(), style: .largeTitle)
        view.addSubview(label)
        label.snp.makeConstraints { make in
            make.centerX.equalToSuperview()
            make.top.equalTo(icon.snp.bottom).offset(30)
        }
        
        view.addSubview(gameContainerView)
        gameContainerView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
    }
    
    func addLibretroView(_ gameView: UIView, dimensions: CGSize, scalingType: GameOption.AirPlayScaling) -> CGSize {
        var dimensions = dimensions
        switch scalingType {
        case .square, .standard, .widescreen:
            if dimensions.width >= dimensions.height {
                dimensions = CGSize(width: dimensions.maxDimension, height: dimensions.maxDimension*scalingType.ratio.height/scalingType.ratio.width)
            } else {
                dimensions = CGSize(width: dimensions.maxDimension*scalingType.ratio.width/scalingType.ratio.height, height: dimensions.maxDimension)
            }
        case .full:
            if let externalWindow = ExternalSceneDelegate.externalWindow {
                if dimensions.width >= dimensions.height {
                    dimensions = CGSize(width: dimensions.maxDimension, height: dimensions.maxDimension*externalWindow.height/externalWindow.width)
                } else {
                    dimensions = CGSize(width: dimensions.maxDimension*externalWindow.width/externalWindow.height, height: dimensions.maxDimension)
                }
            }
        default:
            break
        }
        
        gameViewSize = dimensions
        drawingScale = 1
        gameContainerView.transform = .identity
        gameContainerView.subviews.forEach { $0.removeFromSuperview() }
        let gameViewHeight = dimensions.height
        
        gameContainerView.snp.remakeConstraints { make in
            make.center.equalToSuperview()
            make.size.equalTo(dimensions)
        }
        
        self.libretroView = gameView
        gameContainerView.addSubview(gameView)
        gameView.snp.makeConstraints { make in
            make.edges.equalToSuperview()
        }
        
        if let windowSize = ExternalSceneDelegate.externalWindow {
            let scale = windowSize.height/gameViewHeight
            gameContainerView.transform = CGAffineTransform(scaleX: scale, y: scale)
        } else {
            DispatchQueue.main.asyncAfter(delay: 1) {
                let scale = self.view.frame.size.height/(gameViewHeight*self.drawingScale)
                self.gameContainerView.transform = CGAffineTransform(scaleX: scale, y: scale)
            }
        }
        
        return dimensions
    }
    
    ///TV pixels per point of the game view's size on the TV (nil while the TV's size is unknown).
    var tvPixelsPerPoint: CGFloat? {
        guard gameViewSize.height > 0,
              let window = ExternalSceneDelegate.externalWindow, window.bounds.height > 0 else { return nil }
        //The game view is scaled to the TV's height (see addLibretroView)
        return window.bounds.height*window.screen.nativeScale/gameViewSize.height
    }
    
    ///Lays the game view out `scale` times bigger and shrinks it by the same factor on the TV: it
    ///keeps its size there, and RetroArch, which draws at the view's size in points times the
    ///phone's scale, draws `scale` times more pixels. 1 = as addLibretroView laid it out.
    func setDrawingScale(_ scale: CGFloat) {
        guard scale > 0, scale != drawingScale, gameViewSize.height > 0,
              let window = ExternalSceneDelegate.externalWindow, window.bounds.height > 0 else { return }
        drawingScale = scale
        let size = CGSize(width: gameViewSize.width*scale, height: gameViewSize.height*scale)
        gameContainerView.transform = .identity
        gameContainerView.snp.remakeConstraints { make in
            make.center.equalToSuperview()
            make.size.equalTo(size)
        }
        let fit = window.bounds.height/size.height
        gameContainerView.transform = CGAffineTransform(scaleX: fit, y: fit)
    }
}
