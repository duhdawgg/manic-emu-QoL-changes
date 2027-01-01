//
//  ExtraKey.swift
//  ManicEmu
//
//  Created by Daiuno on 2025/7/16.
//  Copyright © 2025 Manic EMU. All rights reserved.
//
// SPDX-License-Identifier: AGPL-3.0-or-later

enum ExtraKey: String {
    case ndsSystemMode
    case wfc
    case isAnalog
    case rdpPlugin
    case deadZone
    case psxRenderer
    case achievementsUser
    case enableAchievements
    case achievementsHardcore
    case saveStateCore
    case rumble
    case gameSortType
    case gameSortOrder
    case achievementsProgress
    case alwaysShowProgress
    case cheevosSubsetId
    case tvStandard
    case snesVRAM
    case airPlayScaling
    case airPlayLayout
    case pspRenderer
    case globalAchievements
    case globalHardcore
    case microphone
    case pspTexture
    case manualPage
    case manualFileName
    case manualScaleFactor
    case manulDestination
    case nesPalette
    case triggerProID
    case forceFullSkin
    case enableManufacturerFilter
    case PSPGameCode
    case dolphinGameID
    case cheatSort
    case flexBackground
    case shaderConfig
    case tvType
    case leftDifficulty
    case rightDifficulty
    case pspConfig
    case screenScaling
    case j2meScreenSize
    case j2meScreenRotate
    case coreConfigs
    case skinSoundEffects
    case biosName
    case pretendoConfig
    case identifier
    case regions
    case isArticBaseHomeMenu
    case isPSPPBPGame
    case pspPBPGamePath
    case gameTypeCategory
    case globalCoreConfigs
    case manufacturerOrder
    case emulationAccuracy
    case gamehackingBookMark
    case steamGridDBAPIKey
    case landscapeListStyle
    case landscapeCarouselEnabled
    case landscapeShaderToy
    case landscapeBackgroundMusic
    case landscapeSoundEffects
    case gameMetadata
    case hasQueryMetadata
    case hideGameRating
    case rewind
    case nickname
    case joinDate
    case symbianFirmwareCode
    case symbianFirmwareModel
    case symbianOSVer
    case ngageFiles
    case symbianPackages
    case wiiController
    case dolphinManicInterpreter
    case autoEnableJITOnLaunch
    case slowMotionSpeed
    case iCloudSyncROM
    case iCloudSyncROMPlatforms
    /// Restrict ROM transfers to Wi-Fi. Saves and other small data ignore this.
    case iCloudSyncROMWiFiOnly
    /// Largest ROM, in bytes, allowed to reach iCloud Drive. 0 means no limit.
    case iCloudSyncROMSizeLimit
    case wswanRotation
    case wswanPalette
    case arcadeType//naomi=1 atomiswave=2 segasp=3
    /// Game that launches a third-party emulator via a custom URL scheme.
    case isUrlGame
    /// Launch URL for `isUrlGame`. Game.id is an MD5 of this string so CreamAsset filenames stay valid.
    case urlGameURL
    /// JSON recipe mapping FLASHSkinButton raw values to FLASHKey (KeyboardEvent.code) values.
    case skinButtonBinding
    /// RomM ROM id for a game imported from that service.
    case rommRomId
    /// ImportService.id of the RomM instance that imported the game.
    case rommServiceId
    /// Play-time milliseconds already pushed to RomM; only the local delta is sent next time.
    case rommPlayDurationPushed
    /// Settings > Play > FPS Counter: show the game's frames per second while playing.
    case fpsCounter
    /// Settings > Play > 120 Hz: the game screen may refresh at 120 Hz (ProMotion screens).
    case highRefreshRate
    /// Settings > Play > Resume Games: save the game's spot when it closes and offer it next time (on by default).
    case resumeGames
    /// Settings > Look & Sound > HDR: the game picture in HDR (screens that can show it).
    case hdr
    /// Settings > Look & Sound > HDR Brightness: how bright normal white is in HDR, in nits.
    case hdrBrightness
    /// Settings > Play > Sharper Motion: at 120 Hz, a black refresh between frames (black frame insertion).
    case sharperMotion
    /// Settings > Play > Dynamic Island: the game's cover and play time in the Dynamic Island and on
    /// the Lock Screen while Manic is in the background (on by default).
    case dynamicIsland
    /// Settings > Play > Auto Cool-Down: when the phone gets hot, 1x and 60 Hz until it cools (on by default).
    case autoCoolDown
    /// Settings > Library > Auto Backup: a backup into Files > Manic EMU > Backups when a game closes (on by default).
    case autoBackup
    /// Settings > Play > Quick Save Button: a Save pill at the top of the game screen; tap saves, long press loads (on by default).
    case quickSaveButton
    /// Settings > Gameplay > Keep Game Open: keep the app running for up to an hour while a game is open in the background (on by default).
    case keepGameOpen
    /// Game menu > Visual > HDR Colors: widened (vivid, the default) or the game's own colors (natural).
    case hdrVividColors
    /// Settings > Controls > Taco Mode: the controller skin shows while a controller is connected (on by default).
    case tacoMode
}
