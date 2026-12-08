import AVFoundation

enum Permissions {
    static var microphoneGranted: Bool { AVAudioApplication.shared.recordPermission == .granted }
    static var microphoneDenied: Bool { AVAudioApplication.shared.recordPermission == .denied }

    /// Asks for the microphone if it hasn't been decided yet. Returns true if granted.
    static func requestMicrophone() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: true
        case .denied: false
        default: await AVAudioApplication.requestRecordPermission()
        }
    }
}
