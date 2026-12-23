import AVFoundation
import ScreenCaptureKit
import CoreAudio

enum Source: String, CaseIterable { case screen, window, sound
    var title: String { switch self { case .screen: return "Screen"; case .window: return "Window"; case .sound: return "Sound only" } }
}

/// Connects macOS's screen and sound capture to a Recording. The call's sound is taken before it reaches the speakers
/// or headphones, so it does not matter which of them you use.
final class Capture: NSObject, SCStreamOutput, SCStreamDelegate {
    private var stream: SCStream?, recording: Recording?
    private let queue = DispatchQueue(label: "tape.capture", qos: .userInitiated)
    private var settings = SCStreamConfiguration(), microphone = false
    private var micListener: AudioObjectPropertyListenerBlock?
    var interrupted: (Error) -> Void = { _ in }
    var levels: (others: Float, you: Float, othersHeard: Bool, youHeard: Bool) {
        queue.sync { (recording?.others.level ?? 0, recording?.you?.level ?? 0, recording?.others.heard ?? false, recording?.you?.heard ?? false) }
    }
    var problem: Error? { queue.sync { recording?.problem } }

    static func fit(_ s: CGSize, _ longSide: CGFloat = 1920) -> CGSize {
        let k = min(1, longSide / max(s.width, s.height, 1))
        return CGSize(width: max(2, (s.width * k / 2).rounded() * 2), height: max(2, (s.height * k / 2).rounded() * 2))
    }

    func start(_ filter: SCContentFilter, source: Source, microphone: Bool, quality: Quality, file: URL) async throws {
        self.microphone = microphone
        let c = SCStreamConfiguration()
        c.capturesAudio = true; c.excludesCurrentProcessAudio = true; c.sampleRate = 48_000; c.channelCount = 2
        c.captureMicrophone = microphone
        var size: CGSize?
        if source != .sound {
            let s = Self.fit(CGSize(width: filter.contentRect.width * CGFloat(filter.pointPixelScale), height: filter.contentRect.height * CGFloat(filter.pointPixelScale)), quality.longSide)
            size = s; c.width = Int(s.width); c.height = Int(s.height); c.scalesToFit = true; c.showsCursor = true
            c.minimumFrameInterval = CMTime(value: 1, timescale: quality.rate); c.queueDepth = 6
        } else { c.width = 2; c.height = 2; c.minimumFrameInterval = CMTime(value: 1, timescale: 1) }
        settings = c
        let r = try Recording(file: file, size: size, microphone: microphone, quality: quality), s = SCStream(filter: filter, configuration: c, delegate: self)
        if source != .sound { try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue) }
        try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        if microphone { try s.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue) }
        queue.sync { recording = r }
        try await s.startCapture()
        stream = s
        if microphone { followMicrophone() }
    }

    func stop() async throws {
        unfollow()
        try? await stream?.stopCapture(); stream = nil
        let r = queue.sync { () -> Recording? in let r = recording; recording = nil; return r }
        try await r?.finish(now: CMClockGetTime(CMClockGetHostTimeClock()))
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer s: CMSampleBuffer, of type: SCStreamOutputType) {
        switch type {
        case .screen:
            guard let a = (CMSampleBufferGetSampleAttachmentsArray(s, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
                  let n = a[.status] as? Int, SCFrameStatus(rawValue: n) == .complete else { return }
            recording?.take(s, .picture)
        case .audio: recording?.take(s, .others)
        case .microphone: recording?.take(s, .you)
        @unknown default: break
        }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) { interrupted(error) }

    // MARK: Headphones connected or removed during a call

    private static var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    private func followMicrophone() {
        let b: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self, let s = self.stream, let id = AVCaptureDevice.default(for: .audio)?.uniqueID else { return }
            self.settings.microphoneCaptureDeviceID = id
            Task { do { try await s.updateConfiguration(self.settings) } catch { NSLog("Tape: could not switch microphone: %@", "\(error)") } }
        }
        micListener = b
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &Self.address, .main, b)
    }
    private func unfollow() {
        if let b = micListener { AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &Self.address, .main, b); micListener = nil }
    }
}

/// Apple's own window chooser.
final class Picker: NSObject, SCContentSharingPickerObserver {
    private var answer: CheckedContinuation<SCContentFilter?, Never>?
    @MainActor func choose() async -> SCContentFilter? {
        let p = SCContentSharingPicker.shared
        var c = SCContentSharingPickerConfiguration(); c.allowedPickerModes = [.singleWindow]; p.defaultConfiguration = c
        p.add(self); p.isActive = true
        let f = await withCheckedContinuation { answer = $0; p.present(using: .window) }
        p.remove(self); p.isActive = false
        return f
    }
    private func reply(_ f: SCContentFilter?) { DispatchQueue.main.async { self.answer?.resume(returning: f); self.answer = nil } }
    func contentSharingPicker(_ p: SCContentSharingPicker, didCancelFor s: SCStream?) { reply(nil) }
    func contentSharingPicker(_ p: SCContentSharingPicker, didUpdateWith f: SCContentFilter, for s: SCStream?) { reply(f) }
    func contentSharingPickerStartDidFailWithError(_ e: Error) { reply(nil) }
}
