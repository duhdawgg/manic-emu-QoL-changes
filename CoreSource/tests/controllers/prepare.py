"""The app's own controller code, made ready for Linux (no Objective-C there). usage: prepare.py <repo> <out dir>"""
import os, re, sys
repo, out = sys.argv[1:3]
DC = 'Dependencies/DeltaCore/DeltaCore/'
def read(path): return open(os.path.join(repo, path), encoding='utf-8').read()
def write(name, text): open(os.path.join(out, name), 'w', encoding='utf-8').write('import Foundation\n' + text)
def sub(text, pattern, to, count=1, flags=re.S | re.M):
    text, n = re.subn(pattern, to, text, flags=flags)
    assert n == count, '%d instead of %d times: %s' % (n, count, pattern[:80])
    return text
def block(text, start):
    """From the line that starts with this to the next line that is just a closing brace."""
    a = text.index('\n' + start) + 1
    return text[a:text.index('\n}\n', a) + 3]
def plain(text): return re.sub(r'^import \w+$', '', text, flags=re.M)

for p in ['Protocols/Inputs/Input.swift', 'Protocols/Inputs/GameController.swift', 'Protocols/Model/GameControllerInputMappingProtocol.swift',
          'Model/GameControllerInputMapping.swift', 'Model/GameControllerStateManager.swift', 'Model/Inputs/AnyInput.swift',
          'Model/Inputs/StandardGameControllerInput.swift', 'Types/ExtensibleEnums.swift', 'Game Controllers/ExternalInputDispatch.swift',
          'Game Controllers/MFi/MFiGameController.swift']:
    write(os.path.basename(p), plain(read(DC + p)))

keyboard = plain(read(DC + 'Game Controllers/Keyboard/KeyboardGameController.swift'))
write('KeyboardGameController.swift', keyboard[:keyboard.index('public extension KeyboardGameController\n{\n    override func')])
names = sorted(set(re.findall(r'^        case \.(\w+): input = ', keyboard, flags=re.M)))
assert len(names) > 90
write('keys.swift', 'public struct GCKeyCode: Hashable { let rawValue: Int\n' + ''.join('    static let %s = GCKeyCode(rawValue: %d)\n' % (n, i + 4) for i, n in enumerate(names)) + '}\n')

manager = plain(read(DC + 'Game Controllers/ExternalGameControllerManager.swift'))
manager = sub(manager, r'^private let ExternalKeyboardStatusDidChange.*?^}\n', '')
manager = sub(manager, r'^        else\n        {\n            let notificationCenter = CFNotificationCenter.*?^        }\n', '')
manager = sub(manager, r'^        else\n        {\n            guard let uiKeyboardClass.*?^        }\n', '        else { return false }\n')
manager = sub(manager, r'^    override func keyPresses\w+\(.*?^    }\n', '', count=2)
manager = sub(manager, r'NotificationCenter\.default\.addObserver\(self, selector: #selector\(ExternalGameControllerManager\.(\w+)\(_:\)\), name: (\.\w+), object: nil\)',
              r'NotificationCenter.default.addObserver(forName: \2, object: nil, queue: nil) { [unowned self] in self.\1($0) }', count=6)
write('ExternalGameControllerManager.swift', manager.replace('@objc ', ''))

write('EmulatorCore.swift', block(read(DC + 'Emulator Core/EmulatorCore.swift'), 'extension EmulatorCore: GameControllerReceiver'))
three = read('ManicEmu/ManicEmu/Sources/Tools/Cores/ThreeDS.swift').replace('@objc enum', 'enum')
write('ThreeDS.swift', block(three, 'enum ThreeDSGameInput: Int') + block(three, 'class AzaharEmulatorBridge : EmulatorBridgeBase {'))

play = read('ManicEmu/ManicEmu/Sources/Business/Play/VIewControllers/PlayViewController.swift')
a = play.index('            citraCore?.destory()\n        }\n') + len('            citraCore?.destory()\n        }\n')
closing = play[a:play.index('        if PlayViewController.currentPlayViewController === self {\n            QoLLiveActivity.gameEnded()', a)]
def method(name):
    a = play.index('    private func %s(' % name)
    return play[a:play.index('\n    }\n', a) + 7].replace('private func', 'func')
write('PlayViewController.swift', 'extension PlayViewController {\n    func closing() {\n' + closing + '    }\n'
      + ''.join(method(m) for m in ['releaseHeldExternalCoreInputs', 'releaseHeldInputs', 'replayHeldExternalCoreInputs', 'removeExternalGameControllerReceivers']) + '}\n')
