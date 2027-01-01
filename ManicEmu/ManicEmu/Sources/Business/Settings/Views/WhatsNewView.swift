//
//  WhatsNewView.swift
//  ManicEmu
//
//  QoL build: this fork's own changelog. Settings > App > What's New lists every build's
//  changes, newest first; after an update, a short note says where to find it.
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import UIKit

enum QoLChangelog {
    struct Entry {
        /// nil = the build being made (shown with the running app's build number).
        /// Only the first entry may be nil: give it its number before adding a newer entry.
        let build: Int?
        let date: String
        let changes: [String]
    }

    static let entries: [Entry] = [
        Entry(build: nil, date: "Jan 1, 2027", changes: [
            "Skins: swipe left or right to go to the next or previous console, also right after importing a skin. The menu in the title still works.",
        ]),
        Entry(build: 394, date: "Jan 1, 2027", changes: [
            "Controllers: taking one off in the middle of a press no longer crashes the app, pressing buttons while it connects no longer leaves it dead, and a stick pushed quickly from one side to the other no longer stops in the middle.",
            "A controller and a keyboard are both player 1 now. Before, the one that came second was player 2, which most games ignore.",
            "A stick or button that you hold while a game closes or the skin changes no longer stays pressed.",
            "Buttons work right away when you come back to the app.",
            "Vibration lasts as long as the game wants. Before, a long one was a short buzz every 2 seconds.",
            "3DS: aiming by turning the phone keeps working while a controller without motion sensors is connected.",
            "HDR switched on or off during a game looks right at once. Before, the picture was dull or far too bright until you turned the phone or restarted the game.",
        ]),
        Entry(build: 386, date: "Jan 1, 2027", changes: [
            "A game no longer draws while the app is in the background. iOS doesn't allow that, and one such moment could freeze the picture for good, for example when you left right after closing the game menu, while a 3DS game was still loading its spot, or during an online DS game.",
            "A graphics error, for example on a hot phone, costs one frame instead of freezing the picture.",
            "3DS games that use the microphone, and DS games with Microphone on, no longer hang when a call, Siri, an alarm or leaving the app takes the microphone away. It comes back when you return to the game.",
            "When iOS stops the sound, for example for a call, the game no longer slows to a crawl, and the sound comes back by itself.",
            "The sound of games that use the microphone comes from the speaker instead of the earpiece, and stays on Bluetooth headphones.",
            "Wi-Fi Import can be turned off and on again right away, says so when the phone isn't on Wi-Fi, and keeps files with the same name apart.",
        ]),
        Entry(build: 374, date: "Jan 1, 2027", changes: [
            "Two games with the same file name no longer share their files. The second one is added as Name (2), and a new version of a ROM hack starts with a copy of your save. Deleting one of them no longer deletes the other's game and save.",
            "3DS: when a .cia can't be installed, the save of a game you already had stays. The same when you delete one of two copies of a game.",
            "A save picked together with its game goes to that game without asking.",
            "Files with the same name that you open, paste or drop together no longer overwrite each other.",
            "High Resolution and Texture Filter for several games at once do what the switch shows.",
            "Cover search no longer crashes when SteamGridDB sends an empty answer.",
        ]),
        Entry(build: 365, date: "Jan 1, 2027", changes: [
            "A controller that disconnects while Manic is in the background no longer makes the skin and shader reload there, which could freeze the game when you came back.",
            "Taco Mode: when a controller connects, the game switches to your controller skin, and back to your regular skin when it disconnects. A skin with Controller in its name is used by itself; pick another in Skins > ··· > Taco Mode Skin. On/off: Settings > Controls.",
            "Taken a clip-on controller off while it's still connected? Tap the part of the screen it covered to get your regular skin right away. Two button presses on the controller switch back.",
            "That tap is protected against accidents: it has to be quick, with one finger and well below the skin, and it's ignored while you're pressing controller buttons. Right after the controller connects, or once the skin has switched by mistake, it takes a double tap.",
        ]),
        Entry(build: 356, date: "Dec 31, 2026", changes: [
            "The game menu has drop-downs now: Saves & Cheats, Visual, Performance, Controls & Sound, Game and Menu. Tap one to open it; it stays open the next time.",
            "In portrait, the game menu drops down from the top and ends halfway down the screen, so a clip-on controller doesn't cover it. What you open from it does the same. Swipe up or tap below it to close.",
            "HDR is in the game menu, under Visual: on or off, brightness, and Vivid or Natural colors, separately for 3DS, DS, GBA, GBC and GB.",
            "Changing HDR Brightness during a game shows at once (it used to wait until the game was started again).",
            "With 120 Hz on, a game that slows down because the screen can't keep up goes back to 60 Hz within about a second, and tries 120 Hz again later. This may help with the slowdown when a notification shows.",
            "Choosing the same AirPlay Scaling again from a shortcut no longer leaves the game paused.",
        ]),
        Entry(build: 350, date: "Dec 27, 2026", changes: [
            "Big .7z files unpack faster: most of them now use all of the phone's cores.",
            "Games you already have aren't unpacked again.",
            "Each game shows up as soon as it's ready, and importing a lot of games needs far less free space. If there's too little, the app says how much is needed.",
            "Import problems are listed once at the end, not in a big pop-up, and the progress stays up until it's done.",
            "The screen stays on while files are unpacked, so auto-lock can't pause a big one halfway.",
        ]),
        Entry(build: 345, date: "Dec 27, 2026", changes: [
            "New unpacker for .zip and .7z: pick as many as you like. Several are unpacked at the same time, with the progress shown.",
            "Text files, readmes and pictures inside a .zip or .7z are ignored, and you're no longer asked which .zip files to unpack.",
            "A broken archive no longer gets in the way of the others: you're told which one it was.",
            "The games list refreshes once, not twice, when several games come in together.",
        ]),
        Entry(build: 341, date: "Dec 27, 2026", changes: [
            "Wi-Fi import now asks for a code: the app shows the name and a new code each time it starts, and you type them on the computer.",
            "After restoring a whole library, you sign in again (backups no longer keep your passwords).",
            "Games imported together are added one after another. Each step is written to Logs/import-log.txt (Files app, Manic EMU folder), so if it ever stops, the log shows where.",
            "Importing a game or save from a zip, 7z or rar is safer: a specially made archive can no longer write files outside its own folder.",
            "Importing a 3DS save keeps your old save if the new one can't be unpacked, and says so.",
            "Putting a GBA game in the DS slot no longer leaves another GBA game's save there. That save is set aside, and you're told if the game couldn't be put in.",
            "The loading spinner no longer stays forever when a pasted file can't be read, a cloud drive's account can't be loaded, or its screen was closed meanwhile.",
            "Searching looks while the list is still loading can no longer close the app.",
            "After dragging consoles into another order, the eye button updates the right one.",
            "Swapping the 3DS screens keeps each picture in its own shape. Before, the top screen was squashed and the bottom one stretched.",
        ]),
        Entry(build: 320, date: "Dec 27, 2026", changes: [
            "The small messages at the top (like the What's New note) go away with a short swipe up or a tap. Before, you had to drag them all the way off the screen, and letting go too early started their timer over.",
            "With 120 Hz on, fast-forward now shows up to 120 frames a second at every speed. Starting a game already in fast-forward could leave it at 60, and 3x to 5x showed fewer than 120.",
            "120 Hz no longer gives up for the rest of a game after the phone got hot or was in Low Power Mode twice.",
            "Battery Saver only affects the game you turn it on for. Before, it switched 120 Hz off for every game. If you had it on, turn it off and on again once.",
            "Holding a slow-motion or fast-forward button goes back to the game's own speed when you let go. Fast-forward and slow motion also stay off during online games.",
            "Keep Game Open keeps working after headphones connect or disconnect, and tries to start again after a call.",
            "Changing a DS game's resolution no longer says \"Disconnect from Nintendo WFC\" when you weren't online.",
            "Closing a game right after changing its DS resolution can no longer load that game's spot into the next game.",
            "A save you restored from a backup or imported stays. Before, Continue or a widget tap could load an older spot and put the old save back over it.",
            "If a game stopped without saving its spot (a crash, an empty battery) and your in-game save is newer, Manic now says so and asks before continuing from the older spot. Widget taps ask too in that case.",
            "Restore Backup puts your old save back if the new one can't be written, for example when the phone is full.",
            "Auto Backup always keeps the biggest backup besides the last 5, so small new ones can't push out the last full one.",
            "Time in the background no longer counts as play time, and auto saves no longer pile up copies of the same spot while a game is paused.",
            "Siri and Shortcuts can switch to another game while one is open, and a widget tap right after leaving a game is no longer lost.",
            "Renaming a ROM hack no longer draws over a cover you picked yourself.",
            "Several save states can be imported at once, and Load without a chosen state takes the newest one by date.",
            "Importing a save keeps your old one if the copy fails. Files with endings in capitals (.GBA, .ZIP) open too.",
            "The skin layout editor can always be closed, keeps the skin safe if saving fails, and a new background no longer replaces another game's.",
            "Fixed crashes in the game list, in some looks' settings, and when RetroAchievements reports a server error.",
            "Skins: ticking a game under More Games gives it the skin you picked. It could take the game's skin away instead.",
            "Restore Backup accepts backups that only hold your game list.",
            "Covers: almost 500 had stopped loading (Pokemon FireRed, SoulSilver and Diamond among them) because the online cover library renamed its files. They load again, also for games that already had a cover.",
            "Finding covers uses far less memory with big DS games, and no longer crashes if you delete a game meanwhile.",
            "Nintendo WFC: Reset really resets now, and refreshing the server list works before you've picked one.",
            "Importing 3DS system files says so when it fails. It used to report success.",
            "The quick load button's preview shows the save state it will really load.",
            "Achievements: turning on Hardcore during a game sticks, and the game stays paused while you look at the list right after logging in.",
        ]),
        Entry(build: 299, date: "Dec 26, 2026", changes: [
            "The + button on Games opens a short menu: Add Games, Import a Skin, Assign Skins, Wi-Fi Transfer, Paste and Patch a ROM.",
            "The game menu while playing has big Save, Load, Speed, Screenshot and Quit buttons on top, and everything under them is sorted into groups: Saves & Cheats, Picture, Controls & Sound, Game. If you made your own order in Function Layout, it's kept.",
            "After you import a skin, Manic asks if you want to use it right away.",
            "The Join Discord buttons are gone (they led to the original app's chat).",
        ]),
        Entry(build: 296, date: "Dec 25, 2026", changes: [
            "The + button on Games has Assign Skins: pick a console, then the skin it uses. The list shows what each console uses now.",
            "The empty library's hint points to the + button at the top. It still showed the old Import icon.",
            "Clear Cache no longer deletes your screenshots.",
            "Auto saves go back further: the newest 15 stay, and older ones are thinned out instead of dropped, so there are still spots from earlier today, yesterday and last week.",
        ]),
        Entry(build: 290, date: "Dec 25, 2026", changes: [
            "Fixed: RES and fast-forward crashing, default skins missing and skins not loading. After a restart, Manic could start before the phone was unlocked, delete its built-in files (button layouts, default skins) and fail to unpack them again. Now it waits for the unlock, and a half-finished unpack is redone at the next start, so this build puts them all back.",
            "Backups can now also be copied to a folder outside the app (Saves tab > Copy Backups Outside the App): iCloud Drive or On My iPhone. Those copies survive even if Manic is ever deleted.",
            "Backups now include your game list. If your library is ever empty, Restore Backup brings every game back, with its save states.",
            "In-game saves are written safely: a crash or a dead battery while the game saves can no longer leave a broken save file.",
            "Holding the Save button keeps where you were as an auto save before it loads, so a press by mistake can be undone.",
            "Siri no longer touches your library before the phone is unlocked after a restart.",
            "Free Covers works again for games whose cover never showed up (for example after adding many games at once): those are looked up again instead of being skipped.",
            "Restore Backup no longer gets stuck on the loading spinner after it has finished.",
            "Importing a save state into a game (its Save States list) now also takes the .state files from a backup zip.",
            "DS: Manic now warns you when a save state is from another version of the game (Europe instead of USA, for example). Loading one made the game freeze at the next area and replaced its in-game save.",
        ]),
        Entry(build: 274, date: "Dec 23, 2026", changes: [
            "Fixed: your whole library could disappear after the phone restarted. If Manic was started before the phone was unlocked (Siri asking for your games, a background refresh), it couldn't read the game list and the original Manic code deleted it. Now it's never deleted.",
            "Manic keeps a copy of your game list (two, in fact) and uses it if the list is ever damaged. Anything that goes wrong is written to Files > Manic EMU > Logs > library-log.txt.",
            "Widgets and the app icon: tapping a different game while another one is still open (in the background) now closes the open one, its spot saved, and starts the one you tapped. Before, it went back to the open game.",
            "Long-press the Manic EMU icon on the Home Screen: your last 4 games are listed there. Tap one to start it.",
        ]),
        Entry(build: 266, date: "Dec 20, 2026", changes: [
            "Keep Game Open (Settings > Gameplay, on): while you use other apps, the game stays open and paused for up to an hour, so going back or tapping the widget is instant. Your music keeps playing.",
            "While you're away, Manic lets go of memory it doesn't need (picture caches), so iOS is less likely to close it when another app needs room.",
        ]),
        Entry(build: 262, date: "Dec 20, 2026", changes: [
            "Your spot is saved the moment you leave a game (home, app switcher), so when iOS closes Manic in the background you don't go back to an old spot.",
            "A widget tap, game link or Siri goes straight back into the game from where you left off, without the Continue? question. Tapping a game in the library still asks.",
        ]),
        Entry(build: 257, date: "Dec 20, 2026", changes: [
            "Settings is shorter: everything is in 7 groups (Gameplay, Display & Performance, Appearance, Controls & Sound, Saves & Library, System, App), each one row that opens when you tap it. Opening one closes the others. Nothing was removed.",
            "Older notes below name the old places: Play is now Gameplay or Display & Performance, Look & Sound is Appearance or Controls & Sound, Library is Saves & Library.",
        ]),
        Entry(build: 253, date: "Dec 20, 2026", changes: [
            "Quick Save button: a small Save button at the top middle of the game screen. Tap it to save a state, hold it to load your newest one, without opening the menu. Your skins aren't changed. Turn it off in Settings > Play > Quick Save Button.",
            "Play stats: a game's info page now shows how long you played it this week and in the last 30 days, under the total. Counting starts with this build.",
        ]),
        Entry(build: 248, date: "Dec 20, 2026", changes: [
            "New Saves tab (the middle one): Back Up Now, Restore Backup, the Auto Backup switch, your backups (tap one to restore, share or delete it) and every game's save states (pick one to play from it).",
            "Import moved to the + button at the top of Games. It's the same screen as before.",
            "Dark mode is easier to read: grey text and the faint hints, placeholders and arrows are brighter.",
            "Pop-ups and menus dim what's behind them more, so they stand out from the library.",
            "The game menu while playing has taller rows and bigger icons, easier to hit with a thumb. Your skins and controls aren't changed.",
            "OLED Black (Settings > Look & Sound): true black backgrounds in dark mode. Reopen the app after switching it.",
        ]),
        Entry(build: 243, date: "Dec 19, 2026", changes: [
            "Smaller app: about 50 MB less on the phone (debugging names taken out of the app and cores) and English only.",
            "Auto Backup (Settings > Library, on): when you close a game, your saves and each game's newest save states are backed up to Files > Manic EMU > Backups, at most every 30 minutes, the last 5 kept. Restore Backup reads them.",
            "Siri and Shortcuts: \"Continue playing in Manic EMU\" starts your last game, and the Play Game action starts any game. For JIT, make a shortcut that turns on LocalDevVPN (Set VPN) and then plays a game.",
            "Built-in cheat list: in a game's Cheat Codes, tap search, then Built-in Cheat List. It finds your game's cheats (DS, GBA, GBC, GB) so you just tick the ones you want. They're added switched off.",
        ]),
        Entry(build: 235, date: "Dec 19, 2026", changes: [
            "Tapping a game on a widget starts that game again. It only opened the app: the game was started before the app was ready. Now it waits until the app is up, then starts it (also for game links).",
        ]),
        Entry(build: 231, date: "Dec 19, 2026", changes: [
            "DS at Resolution 2x to 4x should run at full speed now. Each frame waited 20 to 35 ms for the graphics chip to hand the picture back (your game log showed it). Now the picture is drawn straight into memory the app can read, with no hand-back. If that can't be set up on a phone, it falls back to the old way, and the game log says which one it uses.",
        ]),
        Entry(build: 224, date: "Dec 19, 2026", changes: [
            "Dynamic Island: while you're away from Manic, the game's cover and play time show in the Dynamic Island and on the Lock Screen. Tap it to go back to your game. Turn it off in Settings > Play > Dynamic Island.",
            "Restore Backup (Settings > Library): puts a Back Up Saves zip back into your games. Save states are added (ones you already have are skipped); saves replace the ones on the phone, which are kept in Files > Manic EMU > Before Restore first. New backups also note each state's date and kind, so they come back exactly.",
            "Auto Cool-Down (Settings > Play, on by default): when the phone gets hot, DS and 3DS games drop to 1x and 120 Hz turns off. Once it has cooled down for 2 minutes, your settings come back. Nothing is saved, and a resolution you pick meanwhile stays.",
        ]),
        Entry(build: 215, date: "Dec 19, 2026", changes: [
            "Sharper Motion (Settings > Play, and a switch in the game menu): less blur when things move, like an old CRT. At 120 Hz each frame is shown once and the next refresh is black. The picture gets darker (HDR helps) and some people see flicker, so it's off by default. It turns 120 Hz on for games, and pauses itself in fast-forward and Low Power Mode.",
            "Pokemon hacks that changed their ROM's ID (like Polished Crystal) now get a cover too: the version in the name or ROM title (Crystal, FireRed, Platinum...) picks the base box. Tap Free Covers in Cover Scraping to fill them in.",
            "Fast-forward keeps the sound buffer half full while it runs. It could end low, and then the sound broke up for a while after going back to 1x.",
            "When the sound runs out for a moment, it's now silence instead of a bit of old sound played again.",
            "The game log (Files > Manic EMU > Logs) now also notes every 5 seconds how long each frame takes, how full the sound buffer is, any gaps in the sound, and how hot the phone is. DS games add a line saying where each frame's time goes (emulation, graphics, hand-over) and whether JIT is on.",
        ]),
        Entry(build: 206, date: "Dec 18, 2026", changes: [
            "Widgets: long-press the Home Screen, tap Edit > Add Widget and pick Manic EMU. Continue Playing shows your last game (small or medium; also on the Lock Screen), Recent Games your last 4 or 8. Tap a game to start it. They fill in after you play a game.",
            "Opening a game link (or a widget) while a game is running now leaves that game alone instead of starting the other one over it.",
        ]),
        Entry(build: 202, date: "Dec 18, 2026", changes: [
            "ROM hacks get covers: when a game's name matches no box, the app looks inside the ROM. A ROM hack keeps its base game's ID, so it gets that game's box with a gold frame and a black banner with the hack's name (Pokemon Unbound shows FireRed's box with POKEMON / UNBOUND). Renaming the game redraws the banner. A normal game saved under an odd file name is recognised too and gets its plain box. Tap Free Covers in Cover Scraping to fill in games you already have.",
        ]),
        Entry(build: 195, date: "Dec 18, 2026", changes: [
            "Covers work again: the site covers came from was emptied, so no game could find one. Cover names for 3DS, DS, GBA, GBC and GB now come with the app and the pictures load from GitHub. Matching is smarter too: \"Pokemon Platinum\", \"PokemonFireRed\" or a number in front of the name still find the right box, and USA boxes come first. Use Free Covers (in Cover Scraping) to fill in games that have none.",
            "Skins: a skin with a layout type this version doesn't know no longer loses its other layouts on import.",
        ]),
        Entry(build: 191, date: "Dec 18, 2026", changes: [
            "DS at Resolution 2x to 4x now shows through the same display as every other system: your look applies as chosen, HDR works there too, and the 120 Hz option measures the screen properly, so fast-forward no longer leaves the picture flickering at half speed. The picture is the same as before, handed over one frame later.",
        ]),
        Entry(build: 184, date: "Dec 17, 2026", changes: [
            "HDR (Settings > Look & Sound > HDR): games shown in HDR on the iPhone's OLED screen, with brighter highlights and true blacks. HDR Brightness sets how bright normal white is (Dim, Normal or Bright). Changes show at once, also during a game. Not for DS at Resolution 2x to 4x yet.",
            "Fast-forward speeds match the 120 Hz screen: 2x is now really twice as fast (120 frames a second, one per refresh) and 3x is four times as fast (240, every other frame shown). 4x and 5x are unchanged.",
        ]),
        Entry(build: 162, date: "Dec 13, 2026", changes: [
            "Cover Scraping works without a key: with no SteamGridDB key, choose Free Covers to fill in missing covers from libretro's free box art.",
        ]),
        Entry(build: 157, date: "Dec 13, 2026", changes: [
            "Smaller app: two locked game databases (about 30 MB) that this build could never read are gone, plus a leftover PS Vita button map.",
        ]),
        Entry(build: 152, date: "Dec 13, 2026", changes: [
            "FSR switch in the game menu (under Shaders): one tap turns the FSR look on or off for that game. Off brings back the look the game had before.",
            "More one-tap switches in the game menu: 120 Hz, Battery Saver (1x, Original look and 60 Hz for that game; off puts them back), High Resolution (1x or the game's last higher resolution, DS and 3DS) and Smooth Textures (3DS texture filter on or off).",
        ]),
        Entry(build: 141, date: "Dec 12, 2026", changes: [
            "Core Settings: a game's own settings now add to the ones set for its whole system, instead of replacing all of them.",
            "Fixed a small memory leak each time a DS or 3DS layout setting changed.",
            "Screenshot is now at the top of the game menu.",
            "Button haptics tap at once: the vibration is warmed up, so the first press doesn't lag.",
            "Resume Games (Settings > Play, on by default): closing a game saves its spot, and opening it again asks whether to continue from there or start fresh.",
            "Back Up Saves (Settings > Library): every game's save and save states in one zip, to keep in Files.",
        ]),
        Entry(build: 128, date: "Dec 12, 2026", changes: [
            "3DS Texture Filter (game menu, 3DS games): Off, Bicubic, ScaleForce, xBRZ or MMPX smooths the game's textures at Resolution 2x to 4x. Changes at once; also shown in the game's Core Settings.",
            "xBRZ now works: the 3DS core's own xBRZ choice never did anything before.",
        ]),
        Entry(build: 122, date: "Dec 12, 2026", changes: [
            "120 Hz option (Settings > Play > 120 Hz, on ProMotion iPhones): the game screen can refresh at 120 Hz for smoother fast-forward and a little less input lag. Games keep their normal speed; each frame is shown twice.",
            "If iOS can't give 120 Hz (Low Power Mode, a hot phone), it goes back to 60 Hz by itself. With the FPS counter on, it shows the screen's rate (\"60 FPS · 120 Hz\").",
        ]),
        Entry(build: 114, date: "Dec 11, 2026", changes: [
            "What's New is back, with this fork's own changes (this list).",
            "After an update, a short note shows the new build number for a few seconds.",
        ]),
        Entry(build: 111, date: "Dec 11, 2026", changes: [
            "DS Resolution 2x to 4x works again (build 101 closed the game with an OpenGL error).",
        ]),
        Entry(build: 101, date: "Dec 11, 2026", changes: [
            "If a game stops by itself (seen after changing the DS resolution), the app no longer crashes, and a \"Game closed\" message shows the reason.",
            "Game log, to send when something goes wrong: Files > On My iPhone > Manic EMU > Logs.",
        ]),
        Entry(build: 94, date: "Dec 10, 2026", changes: [
            "FPS counter: the game's own rate for 3DS too (\"60 FPS · game 30\").",
            "Cleanup: no web links or help buttons, no cloud drives or network shares in Import, no built-in PlayCase skins. Skin import still works.",
        ]),
        Entry(build: 88, date: "Dec 10, 2026", changes: [
            "FPS counter: the game's own rate for DS, GBA, GBC and GB (\"60 FPS · game 30\").",
        ]),
        Entry(build: 82, date: "Dec 9, 2026", changes: [
            "FSR look on AirPlay: the TV picture is drawn at the TV's own resolution.",
        ]),
        Entry(build: 73, date: "Dec 8, 2026", changes: [
            "New \"FSR\" look (AMD FSR 1): DS and 3DS screens are drawn at the game's resolution and FSR enlarges and sharpens them.",
        ]),
        Entry(build: 64, date: "Dec 8, 2026", changes: [
            "FPS counter: Settings > Play, or the game menu.",
        ]),
        Entry(build: 55, date: "Dec 4, 2026", changes: [
            "DS upscaling: Resolution 2x to 4x. 1x stays as before.",
            "Looks (shaders) work at DS 2x to 4x.",
            "DS runs faster at 1x.",
        ]),
        Entry(build: 49, date: "Dec 1, 2026", changes: [
            "Fast-forward keeps the sound at its normal pitch.",
        ]),
        Entry(build: 47, date: "Dec 1, 2026", changes: [
            "No more crackling sound in fast-forward.",
        ]),
        Entry(build: 40, date: "Nov 30, 2026", changes: [
            "Fixed: the app crashed at launch once the library had a game.",
        ]),
        Entry(build: 26, date: "Nov 28, 2026", changes: [
            "Settings grouped: Play, Look & Sound, Controllers, System, Library, App.",
        ]),
        Entry(build: 25, date: "Nov 28, 2026", changes: [
            "Removed promo links, Trigger Pro, and the screens of systems this build doesn't have.",
        ]),
        Entry(build: 23, date: "Nov 28, 2026", changes: [
            "Games set to a removed core (e.g. from a Manic backup) move to the kept core, saves included.",
        ]),
        Entry(build: 12, date: "Nov 26, 2026", changes: [
            "First build: 3DS (Azahar), DS (melonDS DS), GBA, GBC and GB (mGBA).",
            "3DS: the resolution is kept between launches (1x to 4x).",
        ]),
    ]

    /// The running app's build number N: the release IPA says 1000 + N, SideStore's copy N.
    static var currentBuild: Int? {
        guard let value = Int(R.Config.AppBuildVersion), value > 0 else { return nil }
        return value >= 1000 ? value - 1000 : value
    }

    private static let lastSeenBuildKey = "QoLWhatsNewLastSeenBuild"

    /// After an update: a short note with the new build number, once per build.
    static func showUpdateNoteIfNeeded() {
        guard let build = currentBuild,
              build > UserDefaults.standard.integer(forKey: lastSeenBuildKey) else { return }
        guard !PlayViewController.isGaming else { return } //shown at a later launch instead
        UserDefaults.standard.set(build, forKey: lastSeenBuildKey)
        UIView.makeToast(message: "Build \(build) · What's New is in Settings > App", duration: 5)
    }

    static func text(for entry: Entry) -> NSAttributedString {
        let result = NSMutableAttributedString()

        let titleStyle = NSMutableParagraphStyle()
        titleStyle.paragraphSpacing = R.Size.ContentSpaceExtraSmall
        let build = entry.build ?? currentBuild
        result.append(NSAttributedString(string: build.map({ "Build \($0)" }) ?? "This build",
                                         attributes: [.font: R.Font.Headline(emphasis: true),
                                                      .foregroundColor: R.Color.LabelPrimary,
                                                      .paragraphStyle: titleStyle]))
        result.append(NSAttributedString(string: "   " + entry.date + (entry.build == nil ? " · installed" : ""),
                                         attributes: [.font: R.Font.Footnote(),
                                                      .foregroundColor: R.Color.LabelSecondary,
                                                      .paragraphStyle: titleStyle]))

        //Bullets with wrapped lines lined up after the bullet
        let bulletIndent: CGFloat = R.Size.ContentSpaceMedium
        let bulletStyle = NSMutableParagraphStyle()
        bulletStyle.headIndent = bulletIndent
        bulletStyle.tabStops = [NSTextTab(textAlignment: .natural, location: bulletIndent, options: [:])]
        bulletStyle.defaultTabInterval = bulletIndent
        bulletStyle.paragraphSpacing = R.Size.ContentSpaceTiny
        for change in entry.changes {
            result.append(NSAttributedString(string: "\n•\t" + change,
                                             attributes: [.font: R.Font.Body(),
                                                          .foregroundColor: R.Color.LabelPrimary,
                                                          .paragraphStyle: bulletStyle]))
        }
        return result
    }
}

class WhatsNewView: BaseView {
    private lazy var navigationView: ASNavigationView = {
        var navigation = ASListPage.Navigation.defaultNavigation(title: "What's New",
                                                                 titleIcon: .symbol(.sparkles))
        navigation.enableClose = showClose
        let view = ASNavigationView(navigation)
        view.didTapClose = { [weak self] in
            self?.hide()
        }
        return view
    }()

    private let scrollView: UIScrollView = {
        let view = UIScrollView()
        view.backgroundColor = .clear
        view.alwaysBounceVertical = true
        view.showsHorizontalScrollIndicator = false
        return view
    }()

    private let stackView: UIStackView = {
        let view = UIStackView()
        view.axis = .vertical
        view.spacing = R.Size.ContentSpaceSmall
        return view
    }()

    private let showClose: Bool

    required init?(parameters: Any...) {
        self.showClose = parameters.compactMap({ $0 as? Bool }).first ?? true
        super.init(frame: .zero)

        let navigationTop: CGFloat = showClose ? R.Size.SheetGrabberTopInset : R.Size.ContentInsetTop(window: hostingWindow)
        addSubview(navigationView)
        navigationView.snp.makeConstraints { make in
            make.top.equalToSuperview().offset(navigationTop)
            make.leading.trailing.equalTo(safeAreaLayoutGuide)
            make.height.equalTo(R.Size.NavigationHeight)
        }

        addSubview(scrollView)
        scrollView.snp.makeConstraints { make in
            make.top.equalTo(navigationView.snp.bottom)
            make.leading.trailing.equalTo(safeAreaLayoutGuide)
            make.bottom.equalToSuperview()
        }

        //A sheet's bottom is already in the safe area; as a detail page (iPad), leave room for the tab bar.
        let bottomInset: CGFloat = R.Size.ContentSpaceLarge + R.Size.ContentInsetBottomForSettingPage(showAsDetail: (UIDevice.isPad && !showClose) || UIDevice.isPhoneDuoInnerFullScreen)
        scrollView.addSubview(stackView)
        stackView.snp.makeConstraints { make in
            make.top.equalTo(scrollView.contentLayoutGuide).offset(R.Size.ContentSpaceSmall)
            make.leading.trailing.equalTo(scrollView.contentLayoutGuide).inset(R.Size.ContentSpaceMedium)
            make.bottom.equalTo(scrollView.contentLayoutGuide).inset(bottomInset)
            make.width.equalTo(scrollView.frameLayoutGuide).offset(-2*R.Size.ContentSpaceMedium)
        }

        for entry in QoLChangelog.entries {
            let card = UIView()
            card.backgroundColor = R.Color.BackgroundSecondary
            card.layerCornerRadius = R.Size.CornerRadiusLarge
            let label = UILabel()
            label.numberOfLines = 0
            label.attributedText = QoLChangelog.text(for: entry)
            card.addSubview(label)
            label.snp.makeConstraints { make in
                make.edges.equalToSuperview().inset(R.Size.ContentSpaceMedium)
            }
            stackView.addArrangedSubview(card)
        }
    }

    convenience init(showClose: Bool = true) {
        self.init(parameters: showClose)!
    }

    @MainActor required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

extension WhatsNewView: ShowableView {

}
