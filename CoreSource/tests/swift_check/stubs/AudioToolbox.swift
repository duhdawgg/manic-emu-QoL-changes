@_exported import Foundation
public typealias SystemSoundID = UInt32
public func AudioServicesDisposeSystemSoundID(_ s: SystemSoundID) -> Int32 { 0 }
public func AudioServicesPlaySystemSound(_ s: SystemSoundID) {}
public func AudioServicesCreateSystemSoundID(_ u: URL, _ s: UnsafeMutablePointer<SystemSoundID>) -> Int32 { 0 }
