import AVFoundation
import CoreMedia

enum TapeError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let m) = self { return m }; return nil }
}

/// How sharp and smooth the picture is. Sound is always recorded in full, so transcripts do not suffer.
enum Quality: String, CaseIterable {
    case high, medium, small
    var title: String { switch self { case .high: return "High"; case .medium: return "Medium"; case .small: return "Small file" } }
    var longSide: CGFloat { switch self { case .high: return 1920; case .medium: return 1600; case .small: return 1280 } }
    var rate: Int32 { switch self { case .high: return 30; case .medium: return 15; case .small: return 8 } }
    var bits: Int { switch self { case .high: return 3_000_000; case .medium: return 1_200_000; case .small: return 450_000 } }
    /// Roughly, with the finished sound track.
    var perHour: String { let gb = Double(bits + 160_000) * 3600 / 8 / 1e9; return gb >= 1 ? String(format: "%.1f GB", gb) : "\(Int((gb * 100).rounded()) * 10) MB" }
}

/// One sound track. Whatever arrives (any device, any sample rate) becomes 48 kHz, and silence fills every gap,
/// so both tracks stay in step with the picture even when headphones are connected halfway.
final class SoundTrack {
    static let rate = 48_000.0
    let input: AVAssetWriterInput
    private let format: AVAudioFormat, description: CMFormatDescription
    private var converter: AVAudioConverter?
    private(set) var written: Int64 = 0         // samples since the start
    private(set) var level: Float = 0           // 0…1, for the meters
    private(set) var heard = false
    var patient = false                         // tests feed faster than real time

    init(channels: AVAudioChannelCount) {
        format = AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: channels)!
        description = format.formatDescription
        input = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: Self.rate,
                                                                       AVNumberOfChannelsKey: channels, AVEncoderBitRateKey: channels == 1 ? 96_000 : 160_000])
        input.expectsMediaDataInRealTime = true
    }

    func add(_ sample: CMSampleBuffer, start: CMTime) {
        guard let d = sample.formatDescription, sample.numSamples > 0 else { return }
        let from = AVAudioFormat(cmAudioFormatDescription: d)
        guard let source = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: AVAudioFrameCount(sample.numSamples)) else { return }
        source.frameLength = source.frameCapacity
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(sample.numSamples), into: source.mutableAudioBufferList) == noErr else { return }
        if converter?.inputFormat != from { converter = AVAudioConverter(from: from, to: format); converter?.primeMethod = .none }
        guard let converter, let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(source.frameLength) * Self.rate / from.sampleRate) + 64) else { return }
        var given = false, problem: NSError?
        converter.convert(to: out, error: &problem) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true; status.pointee = .haveData; return source
        }
        guard problem == nil, out.frameLength > 0 else { return }
        measure(out)
        let due = Int64(((sample.presentationTimeStamp - start).seconds * Self.rate).rounded())
        if due > written + 2400 { silence(until: due, start: start) }       // a gap of more than 50 ms
        let late = written - due
        if late > 2400 {                                                    // the same moment twice: keep only what is new
            guard late < Int64(out.frameLength) else { return }
            let keep = AVAudioFrameCount(Int64(out.frameLength) - late)
            for c in 0..<Int(format.channelCount) { let p = out.floatChannelData![c]; memmove(p, p + Int(late), Int(keep) * 4) }
            out.frameLength = keep
        }
        append(out, start: start)
    }
    func silence(until end: Int64, start: CMTime) {
        while written < end {
            let n = AVAudioFrameCount(min(end - written, 24_000)), before = written
            guard let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: n) else { return }
            b.frameLength = n
            for c in 0..<Int(format.channelCount) { memset(b.floatChannelData![c], 0, Int(n) * 4) }
            append(b, start: start)
            if written == before { return }
        }
    }
    private func append(_ b: AVAudioPCMBuffer, start: CMTime) {
        var tries = 0
        while !input.isReadyForMoreMediaData, tries < (patient ? 2000 : 20) { usleep(1000); tries += 1 }
        guard input.isReadyForMoreMediaData else { return }                 // the gap becomes silence next time
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 48_000), presentationTimeStamp: start + CMTime(value: written, timescale: 48_000), decodeTimeStamp: .invalid)
        var s: CMSampleBuffer?
        CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: description,
                             sampleCount: CMItemCount(b.frameLength), sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &s)
        guard let s, CMSampleBufferSetDataBufferFromAudioBufferList(s, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: b.audioBufferList) == noErr else { return }
        if input.append(s) { written += Int64(b.frameLength) }
    }
    private func measure(_ b: AVAudioPCMBuffer) {
        let p = b.floatChannelData![0]; var sum: Float = 0
        for i in 0..<Int(b.frameLength) { sum += p[i] * p[i] }
        let db = 10 * log10(max(sum / Float(b.frameLength), 1e-10))         // -100…0
        let now = min(1, max(0, (db + 55) / 45))
        if db > -55 { heard = true }
        level = max(now, level * 0.85)
    }
}

/// Writes one meeting to disk while it happens. The file is a QuickTime movie saved in short pieces,
/// so what was recorded up to a crash or power cut can still be opened.
final class Recording {
    enum Kind { case picture, others, you }
    let file: URL
    let others = SoundTrack(channels: 2), you: SoundTrack?
    private let writer: AVAssetWriter, picture: AVAssetWriterInput?
    private(set) var start: CMTime?
    private var last = CMTime.zero
    private(set) var frames = 0
    private var still: CMSampleBuffer?, shown = CMTime.zero       // the latest picture and when it was last written
    var problem: Error? { writer.status == .failed ? writer.error : nil }

    var patient = false { didSet { others.patient = patient; you?.patient = patient } }

    init(file: URL, size: CGSize?, microphone: Bool, quality: Quality = .high) throws {
        self.file = file
        writer = try AVAssetWriter(outputURL: file, fileType: .mov)
        writer.movieFragmentInterval = CMTime(seconds: 5, preferredTimescale: 600)
        if let size {
            let v = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
                AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: quality.bits, AVVideoMaxKeyFrameIntervalDurationKey: 5, AVVideoExpectedSourceFrameRateKey: quality.rate]])
            v.expectsMediaDataInRealTime = true
            writer.add(v); picture = v
        } else { picture = nil }
        writer.add(others.input)
        you = microphone ? SoundTrack(channels: 1) : nil
        if let you { writer.add(you.input) }
        guard writer.startWriting() else { throw writer.error ?? TapeError.message("Could not create the recording file") }
    }

    func take(_ s: CMSampleBuffer, _ kind: Kind) {
        guard s.isValid, writer.status == .writing else { return }
        let t = s.presentationTimeStamp
        if start == nil { start = t; writer.startSession(atSourceTime: t) }
        guard let start, t >= start else { return }
        last = max(last, t + (s.duration.isNumeric ? s.duration : .zero))
        switch kind {
        case .picture: if patient { var n = 0; while picture?.isReadyForMoreMediaData == false, n < 2000 { usleep(1000); n += 1 } }
            if let p = picture, s.imageBuffer != nil, frames == 0 || t > shown { still = s; if p.isReadyForMoreMediaData, p.append(s) { frames += 1; shown = t } }
        case .others: others.add(s, start: start)
        case .you: you?.add(s, start: start)
        }
        keepMoving(t, start)
    }
    /// The file writer waits for whichever track is behind, holding back all others. So a screen that stands still is
    /// written again every second, and a microphone that gives nothing is filled with silence.
    private func keepMoving(_ t: CMTime, _ start: CMTime) {
        if let p = picture, let s = still, (t - shown).seconds > 1, p.isReadyForMoreMediaData {
            var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: t, decodeTimeStamp: .invalid), copy: CMSampleBuffer?
            CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: s, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &copy)
            if let copy, p.append(copy) { frames += 1; shown = t }
        }
        let due = Int64((t - start).seconds * SoundTrack.rate)
        for track in [others, you].compactMap({ $0 }) where due - track.written > 48_000 { track.silence(until: due - 24_000, start: start) }
    }

    /// `now` lets a still picture last until the real end.
    func finish(now: CMTime? = nil) async throws {
        guard let start else { writer.cancelWriting(); throw TapeError.message("Nothing was recorded") }
        let end = max(last, now ?? last), samples = Int64((end - start).seconds * SoundTrack.rate)
        for t in [others, you].compactMap({ $0 }) { t.silence(until: samples, start: start); t.input.markAsFinished() }
        picture?.markAsFinished()
        writer.endSession(atSourceTime: end)
        await writer.finishWriting()
        if writer.status != .completed { throw writer.error ?? TapeError.message("The recording could not be finished") }
    }
}
