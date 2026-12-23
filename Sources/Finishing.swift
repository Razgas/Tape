import AVFoundation
import Speech

/// After the meeting: one ordinary file that plays everywhere, and a transcript.
enum Finishing {
    /// Mixes both voices into one sound track. The picture is copied as it is.
    static func mix(_ raw: URL, to out: URL) async throws {
        let asset = AVURLAsset(url: raw)
        let sounds = try await asset.loadTracks(withMediaType: .audio), video = try await asset.loadTracks(withMediaType: .video).first
        guard !sounds.isEmpty else { throw TapeError.message("The recording has no sound track") }
        let reader = try AVAssetReader(asset: asset), writer = try AVAssetWriter(outputURL: out, fileType: video == nil ? .m4a : .mp4)
        writer.shouldOptimizeForNetworkUse = true
        let mixed = AVAssetReaderAudioMixOutput(audioTracks: sounds, audioSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false])
        reader.add(mixed)
        let soundIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 160_000])
        writer.add(soundIn)
        var pairs: [(AVAssetReaderOutput, AVAssetWriterInput)] = [(mixed, soundIn)]
        if let video {
            let o = AVAssetReaderTrackOutput(track: video, outputSettings: nil), hint = try await video.load(.formatDescriptions).first
            let i = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: hint)
            reader.add(o); writer.add(i); pairs.append((o, i))
        }
        guard reader.startReading() else { throw reader.error ?? TapeError.message("The recording could not be read") }
        guard writer.startWriting() else { throw writer.error ?? TapeError.message("The file could not be created") }
        writer.startSession(atSourceTime: .zero)
        await withTaskGroup(of: Void.self) { g in
            for (n, (o, i)) in pairs.enumerated() {
                g.addTask { await withCheckedContinuation { done in
                    var over = false
                    i.requestMediaDataWhenReady(on: DispatchQueue(label: "tape.mix.\(n)")) {
                        while !over, i.isReadyForMoreMediaData {
                            if let s = o.copyNextSampleBuffer(), i.append(s) { continue }
                            over = true; i.markAsFinished(); done.resume()
                        }
                    }
                } }
            }
        }
        await writer.finishWriting()
        guard reader.status == .completed, writer.status == .completed else {
            try? FileManager.default.removeItem(at: out)
            throw reader.error ?? writer.error ?? TapeError.message("The recording could not be converted")
        }
    }

    /// One voice as a small file the speech engine can read.
    static func voice(_ raw: URL, track: Int, to out: URL) async throws {
        let asset = AVURLAsset(url: raw), sounds = try await asset.loadTracks(withMediaType: .audio)
        guard track < sounds.count else { throw TapeError.message("No such sound track") }
        let reader = try AVAssetReader(asset: asset)
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
        let o = AVAssetReaderTrackOutput(track: sounds[track], outputSettings: format.settings)
        reader.add(o)
        guard reader.startReading() else { throw reader.error ?? TapeError.message("The recording could not be read") }
        let file = try AVAudioFile(forWriting: out, settings: format.settings, commonFormat: .pcmFormatInt16, interleaved: true)
        while let s = o.copyNextSampleBuffer() {
            guard s.numSamples > 0, let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(s.numSamples)) else { continue }
            b.frameLength = b.frameCapacity
            CMSampleBufferCopyPCMDataIntoAudioBufferList(s, at: 0, frameCount: Int32(s.numSamples), into: b.mutableAudioBufferList)
            try file.write(from: b)
        }
        if reader.status == .failed { throw reader.error! }
    }
}

struct Line: Equatable, Codable { var at: Double; var end: Double; var who: String; var text: String }

/// The transcript is made by a second copy of Tape that does only that. If a long meeting is too much for it,
/// that copy fails alone: the app, the saved recording and any new recording are not touched.
final class Helper {
    private var process: Process?
    var running: Bool { process?.isRunning == true }
    func lines(_ raw: URL, language: String, program: URL = Bundle.main.executableURL!) async throws -> [Line] {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("tape-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: out) }
        let p = Process(); p.executableURL = program; p.arguments = ["--voices", raw.path, language, out.path]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; p.qualityOfService = .utility
        process = p
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            p.terminationHandler = { _ in c.resume() }
            do { try p.run() } catch { p.terminationHandler = nil; c.resume(throwing: error) }
        }
        let data = try? Data(contentsOf: out)
        if p.terminationStatus == 0, p.terminationReason == .exit, let data { return try JSONDecoder().decode([Line].self, from: data) }
        throw TapeError.message(data.flatMap { String(data: $0, encoding: .utf8) } ?? "the speech engine stopped unexpectedly")
    }
    func stop() { process?.terminate() }

    /// What the second copy does.
    static func work(_ a: [String]) async -> Int32 {
        guard a.count == 3 else { return 2 }
        let raw = URL(fileURLWithPath: a[0]), out = URL(fileURLWithPath: a[2])
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("tape-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        do {
            try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
            let count = try await AVURLAsset(url: raw).loadTracks(withMediaType: .audio).count
            var all: [[Line]] = [[], []]
            for i in 0..<min(2, count) {
                let f = tmp.appendingPathComponent("\(i).caf")
                try await Finishing.voice(raw, track: i, to: f)
                all[i] = try await Transcript.lines(f, who: i == 0 ? "Others" : "You", language: a[1])
                try? FileManager.default.removeItem(at: f)
            }
            try JSONEncoder().encode(Transcript.merge(others: all[0], you: all[1])).write(to: out); return 0
        } catch { try? Data(error.localizedDescription.utf8).write(to: out); return 1 }
    }
}

/// Speech to text with Apple's engine, on this Mac.
enum Transcript {
    static func languages() async -> [Locale] {
        var seen = Set<String>(), out: [Locale] = []
        for l in await SpeechTranscriber.supportedLocales + DictationTranscriber.supportedLocales where seen.insert(l.identifier).inserted { out.append(l) }
        return out.sorted { name($0) < name($1) }
    }
    static func name(_ l: Locale) -> String { Locale(identifier: "en").localizedString(forIdentifier: l.identifier) ?? l.identifier }

    static func lines(_ file: URL, who: String, language: String) async throws -> [Line] {
        let audio = try AVAudioFile(forReading: file)
        let best = await SpeechTranscriber.supportedLocales.first { $0.identifier == language }
        let other = best == nil ? await DictationTranscriber.supportedLocales.first { $0.identifier == language } : nil
        if let best {
            let t = SpeechTranscriber(locale: best, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
            return try await run(t, audio) { try await t.results.reduce(into: []) { $0 += split($1.text, $1.range, who) } }
        } else if let other {
            let t = DictationTranscriber(locale: other, preset: .timeIndexedLongDictation)
            return try await run(t, audio) { try await t.results.reduce(into: []) { if $1.isFinal { $0 += split($1.text, $1.range, who) } } }
        }
        throw TapeError.message("This language is not available on this Mac")
    }
    private static func run(_ module: any SpeechModule, _ audio: AVAudioFile, _ read: @escaping @Sendable () async throws -> [Line]) async throws -> [Line] {
        // Downloads Apple's language model the first time a language is used.
        if let r = try await AssetInventory.assetInstallationRequest(supporting: [module]) { try await r.downloadAndInstall() }
        async let found = read()
        let analyzer = SpeechAnalyzer(modules: [module])
        if let end = try await analyzer.analyzeSequence(from: audio) { try await analyzer.finalizeAndFinish(through: end) } else { await analyzer.cancelAndFinishNow() }
        return try await found
    }
    private static func split(_ text: AttributedString, _ range: CMTimeRange, _ who: String) -> [Line] {
        let t = String(text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return [] }
        // The first word's own time is more exact than the start of the block.
        let times = text.runs.compactMap { $0.audioTimeRange }
        return [Line(at: times.first?.start.seconds ?? range.start.seconds, end: times.last?.end.seconds ?? range.end.seconds, who: who, text: t)]
    }

    private static func words(_ s: String) -> [String] { s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init) }
    /// Without headphones the microphone also hears the others. Lines of "You" that repeat what they were just saying are dropped.
    static func merge(others: [Line], you: [Line]) -> [Line] {
        let mine = you.filter { y in
            let near = Set(others.filter { $0.at < y.end + 2 && $0.end > y.at - 2 }.flatMap { words($0.text) }), w = words(y.text)
            guard !w.isEmpty else { return false }
            return w.count < 3 || Double(w.filter(near.contains).count) / Double(w.count) < 0.75
        }
        var out: [Line] = []
        for l in (others + mine).sorted(by: { $0.at < $1.at }) {
            if let p = out.last, p.who == l.who, l.at - p.end < 2, p.text.count < 400 { out[out.count - 1].text += " " + l.text; out[out.count - 1].end = l.end } else { out.append(l) }
        }
        return out
    }

    static func clock(_ s: Double) -> String {
        let t = Int(max(0, s)); return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }
    static func page(title: String, length: Double, lines: [Line], marks: [Double], note: String?) -> String {
        var o = "# \(title)\n\nLength: \(clock(length))\n"
        if let note { o += "\n> \(note)\n" }
        if !marks.isEmpty {
            o += "\n## Marked moments\n\n"
            for m in marks {
                // You press the star just after hearing it: quote the 30 seconds before and the 10 after.
                let around = lines.filter { $0.end > m - 30 && $0.at <= m + 10 }.suffix(6)
                o += "- **★ \(clock(m))** " + (around.isEmpty ? "" : around.map { "\($0.who): \($0.text)" }.joined(separator: " / ")) + "\n"
            }
        }
        if !lines.isEmpty { o += "\n## Transcript\n\n" + lines.map { "**\(clock($0.at)) \($0.who):** \($0.text)" }.joined(separator: "\n\n") + "\n" }
        return o
    }
}
