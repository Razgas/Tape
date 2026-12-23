import AVFoundation
import AppKit
import SwiftUI

/// `Tape --selftest` sends made-up sound and pictures through the real recorder. Nothing is captured from this Mac.
enum SelfTest {
    static var failures = 0
    static func check(_ ok: Bool, _ what: String) { print(ok ? "  ok    " : "  FAIL  ", what); fflush(stdout); if !ok { failures += 1 } }

    static func sound(_ b: AVAudioPCMBuffer, at t: Double) -> CMSampleBuffer {
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: Int32(b.format.sampleRate)), presentationTimeStamp: CMTime(seconds: 1000 + t, preferredTimescale: 1_000_000), decodeTimeStamp: .invalid), s: CMSampleBuffer?
        CMSampleBufferCreate(allocator: nil, dataBuffer: nil, dataReady: false, makeDataReadyCallback: nil, refcon: nil, formatDescription: b.format.formatDescription, sampleCount: CMItemCount(b.frameLength),
                             sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &s)
        CMSampleBufferSetDataBufferFromAudioBufferList(s!, blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, bufferList: b.audioBufferList)
        return s!
    }
    static func tone(_ hz: Double, _ t: Double, rate: Double, channels: AVAudioChannelCount) -> CMSampleBuffer {
        let f = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)!, n = AVAudioFrameCount(rate / 50), b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: n)!
        b.frameLength = n
        for c in 0..<Int(channels) { for i in 0..<Int(n) { b.floatChannelData![c][i] = Float(0.25 * sin(2 * .pi * hz * (t + Double(i) / rate))) } }
        return sound(b, at: t)
    }
    static func frame(_ t: Double) -> CMSampleBuffer {
        var p: CVPixelBuffer?; CVPixelBufferCreate(nil, 640, 400, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &p)
        CVPixelBufferLockBaseAddress(p!, []); memset(CVPixelBufferGetBaseAddress(p!), Int32(Int(t * 40) % 255), CVPixelBufferGetDataSize(p!)); CVPixelBufferUnlockBaseAddress(p!, [])
        var d: CMFormatDescription?, s: CMSampleBuffer?, timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMTime(seconds: 1000 + t, preferredTimescale: 1_000_000), decodeTimeStamp: .invalid)
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: p!, formatDescriptionOut: &d)
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: p!, formatDescription: d!, sampleTiming: &timing, sampleBufferOut: &s)
        return s!
    }
    static func busy(_ t: Double, _ size: CGSize) -> CMSampleBuffer {
        let w = Int(size.width), h = Int(size.height); var p: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &p); CVPixelBufferLockBaseAddress(p!, [])
        let c = CGContext(data: CVPixelBufferGetBaseAddress(p!), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(p!), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        c.setFillColor(.white); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 20 * size.width / 1920), .foregroundColor: NSColor.black], step = 28 * size.width / 1920, page = Int(t / 4)
        for i in 0..<Int(size.height / step) { ("Line \(page * 40 + i): the budget for the new clinic was approved and the inspection follows one week later." as NSString).draw(at: NSPoint(x: 40, y: Double(i) * step), withAttributes: a) }
        for i in 0..<60 { NSColor(hue: CGFloat((i * 37) % 60) / 60, saturation: 0.5, brightness: 0.8, alpha: 1).setFill()
            NSBezierPath(ovalIn: NSRect(x: size.width * 0.72 + size.width * 0.12 * (1 + sin(t * 1.3 + Double(i))), y: size.height * 0.62 + size.height * 0.15 * (1 + cos(t * 1.1 + Double(i) * 1.7)), width: size.width * 0.05, height: size.width * 0.05)).fill() }
        NSGraphicsContext.restoreGraphicsState(); CVPixelBufferUnlockBaseAddress(p!, [])
        var d: CMFormatDescription?, s: CMSampleBuffer?, timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMTime(seconds: 1000 + t, preferredTimescale: 1_000_000), decodeTimeStamp: .invalid)
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: p!, formatDescriptionOut: &d)
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: p!, formatDescription: d!, sampleTiming: &timing, sampleBufferOut: &s); return s!
    }
    /// How strong one pitch is between two moments.
    static func strength(_ f: AVAudioFile, _ hz: Double, _ a: Double, _ b: Double) -> Double {
        let r = f.processingFormat.sampleRate, n = AVAudioFrameCount((b - a) * r), buf = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: n)!
        f.framePosition = AVAudioFramePosition(a * r); try? f.read(into: buf, frameCount: n)
        var x = 0.0, y = 0.0
        for i in 0..<Int(buf.frameLength) { let v = Double(buf.floatChannelData![0][i]), w = 2 * .pi * hz * Double(i) / r; x += v * cos(w); y += v * sin(w) }
        return 2 * hypot(x, y) / Double(max(1, buf.frameLength))
    }
    static func speak(_ text: String, _ voice: String, _ to: URL) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/say"); p.arguments = ["-v", voice, "-o", to.path, "--data-format=LEF32@24000", text]; try? p.run(); p.waitUntilExit()
    }
    typealias Piece = (at: Double, sample: CMSampleBuffer, kind: Recording.Kind)
    static func pieces(_ file: URL, _ kind: Recording.Kind, at t0: Double) -> [Piece] {
        guard let f = try? AVAudioFile(forReading: file) else { return [] }
        var t = t0, out: [Piece] = []
        while f.framePosition < f.length { let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 1024)!; try? f.read(into: b); if b.frameLength == 0 { break }; out.append((t, sound(b, at: t), kind)); t += Double(b.frameLength) / f.processingFormat.sampleRate }
        return out
    }
    static func feed(_ p: [Piece], into r: Recording) { for x in p.sorted(by: { $0.at < $1.at }) { r.take(x.sample, x.kind) } }

    /// A made-up, cut-off meeting, for trying the rescue after a crash.
    static func sample(_ dir: URL) async throws {
        let a = dir.appendingPathComponent("1.wav"), b = dir.appendingPathComponent("2.wav"), raw = dir.appendingPathComponent("whole.mov")
        speak("Hello and welcome. The most important point today is that the deadline moved to the fifteenth of January.", "Samantha", a); speak("Thank you. I will tell the team tomorrow morning.", "Daniel", b)
        let r = try Recording(file: raw, size: CGSize(width: 640, height: 400), microphone: true); r.others.patient = true; r.you!.patient = true
        feed((0..<150).map { (Double($0) / 5, frame(Double($0) / 5), .picture) } + pieces(a, .others, at: 0) + pieces(b, .you, at: 9), into: r)
        try await Task.sleep(for: .seconds(1))
        try FileManager.default.copyItem(at: raw, to: dir.appendingPathComponent("recording-in-progress.mov"))
        try JSONEncoder().encode([8.0]).write(to: dir.appendingPathComponent("marks.json"))
        for u in [a, b, raw] { try? FileManager.default.removeItem(at: u) }
    }
    @MainActor static func panels(_ file: String) {
        _ = NSApplication.shared
        func m(_ f: (Recorder) -> Void) -> Recorder { let r = Recorder(live: false); r.source = .screen; r.myVoice = true; r.transcript = true; f(r); return r }
        let keep = UserDefaults.standard.dictionaryRepresentation().filter { ["source", "myVoice", "transcript", "language", "starOnScreen", "quality"].contains($0.key) }
        let folder = URL(fileURLWithPath: "/tmp/Tape")
        let states = [m { $0.total = 12; $0.writing = "2026-03-04 14.00.00"; $0.recent = ["2026-03-04 14.00.00", "2026-03-02 09.30.00"].map { folder.appendingPathComponent($0) } },
                      m { $0.phase = .recording; $0.began = Date().addingTimeInterval(-754); $0.others = 0.7; $0.you = 0.25; $0.marks = [1, 2] },
                      m { $0.phase = .recording; $0.began = Date().addingTimeInterval(-32); $0.others = 0; $0.you = 0.5; $0.warning = "Nothing heard from the others yet" },
                      m { $0.phase = .saving("Writing transcript…") }, m { $0.needsScreenPermission = true }]
        let stars = [0, 3, 4].map { n -> NSImage in let v = StarView(frame: NSRect(x: 0, y: 0, width: 76, height: 76)); v.look.done = n == 4; v.look.count = n; v.look.near = true; v.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.6)); let b = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: b); let i = NSImage(size: v.bounds.size); i.addRepresentation(b); return i }
        let host = NSHostingView(rootView: HStack(alignment: .top, spacing: 14) { VStack { ForEach(0..<3, id: \.self) { Image(nsImage: stars[$0]) } }.padding(10).background(.gray); ForEach(states.indices, id: \.self) { i in
            PanelView(r: states[i]).background(Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 14)) } }.padding(14).background(.black).environment(\.colorScheme, .dark))
        host.appearance = NSAppearance(named: .darkAqua)
        let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: -9000, y: -9000), size: host.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
        w.appearance = host.appearance; w.contentView = host; w.orderFrontRegardless(); RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        if let r = host.bitmapImageRepForCachingDisplay(in: host.bounds) { host.cacheDisplay(in: host.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file)) }
        for k in ["source", "myVoice", "transcript", "language", "starOnScreen", "quality"] { UserDefaults.standard.set(keep[k], forKey: k) }
    }

    static func run() async -> Int32 {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tape-\(UUID().uuidString)"); try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func u(_ n: String) -> URL { dir.appendingPathComponent(n) }
        do {
            print("Recording")
            let r = try Recording(file: u("a.mov"), size: CGSize(width: 640, height: 400), microphone: true)
            r.others.patient = true; r.you!.patient = true
            for i in 0..<600 {          // 12 s: the others all the time; you from 2 s, switching to headphones at 6 s after a 1 s gap
                let t = Double(i) / 50
                if i % 5 == 0, t < 8 { r.take(frame(t), .picture) }         // then the picture stands still
                r.take(tone(440, t, rate: 48_000, channels: 2), .others)
                if t >= 2, t < 5 { r.take(tone(1000, t, rate: 44_100, channels: 1), .you) }
                if t >= 6 { r.take(tone(1000, t, rate: 24_000, channels: 1), .you) }
            }
            check(r.others.heard && r.you!.heard && r.you!.level > 0.5, "both meters move")
            try await r.finish(now: CMTime(seconds: 1012, preferredTimescale: 600))
            check(true, "file finished, \(r.frames) pictures")
            try await Finishing.mix(u("a.mov"), to: u("a.mp4"))
            let a = AVURLAsset(url: u("a.mp4")), len = try await a.load(.duration).seconds, v = try await a.loadTracks(withMediaType: .video), s = try await a.loadTracks(withMediaType: .audio)
            check(abs(len - 12) < 0.15, "12 seconds long: \(String(format: "%.2f", len))")
            check(v.count == 1 && s.count == 1, "one picture and one sound track, so every player plays both voices")
            check(try await a.load(.isPlayable), "playable")
            try await Finishing.voice(u("a.mov"), track: 0, to: u("o.caf")); try await Finishing.voice(u("a.mov"), track: 1, to: u("y.caf"))
            let o = try AVAudioFile(forReading: u("o.caf")), y = try AVAudioFile(forReading: u("y.caf"))
            check(strength(o, 440, 1, 11) > 0.2 && strength(o, 1000, 3, 4.5) < 0.01, "the others are on their own track")
            check(strength(y, 1000, 2.2, 4.8) > 0.2 && strength(y, 440, 3, 4.5) < 0.01, "you are on your own track")
            check(strength(y, 1000, 0.1, 1.9) < 0.01 && strength(y, 1000, 5.1, 5.9) < 0.01, "silence where the microphone gave nothing")
            check(strength(y, 1000, 6.2, 11.8) > 0.2, "you are still heard after switching to headphones")
            print("After a crash")
            let c = try Recording(file: u("c.mov"), size: CGSize(width: 640, height: 400), microphone: false); c.others.patient = true
            for i in 0..<900 { let t = Double(i) / 50; if i % 5 == 0 { c.take(frame(t), .picture) }; c.take(tone(440, t, rate: 48_000, channels: 2), .others) }
            try await Task.sleep(for: .seconds(1))
            try FileManager.default.copyItem(at: u("c.mov"), to: u("broken.mov"))       // as a power cut would leave it
            try await Finishing.mix(u("broken.mov"), to: u("saved.mp4"))
            let saved = try await AVURLAsset(url: u("saved.mp4")).load(.duration).seconds
            check(saved > 9, "an unfinished recording can be saved: \(String(format: "%.0f", saved)) of 18 s"); try? await c.finish()
            let w = try Recording(file: u("w.mov"), size: CGSize(width: 640, height: 400), microphone: true); w.others.patient = true; w.you!.patient = true
            w.take(frame(0), .picture)                      // one picture, then a screen that never changes and a muted microphone
            for i in 0..<6000 { w.take(tone(440, Double(i) / 50, rate: 48_000, channels: 2), .others) }
            try await Task.sleep(for: .seconds(1)); try FileManager.default.copyItem(at: u("w.mov"), to: u("w2.mov"))
            try await Finishing.mix(u("w2.mov"), to: u("w2.mp4"))
            let kept = try await AVURLAsset(url: u("w2.mp4")).load(.duration).seconds
            check(kept > 110, "still screen and muted microphone for 2 minutes, then a crash: \(String(format: "%.0f", kept)) of 120 s kept")
            try await w.finish(); try await Finishing.voice(u("w.mov"), track: 0, to: u("w.caf"))
            let wf = try AVAudioFile(forReading: u("w.caf"))
            check((1..<12).allSatisfy { strength(wf, 440, Double($0) * 10 - 5, Double($0) * 10 - 4) > 0.2 }, "and the others are heard all the way through")
            print("Quality")
            // Pages of text that scroll, with a moving "webcam" corner: about as hard as a real meeting gets.
            var sizes: [Double] = []
            for q in Quality.allCases {
                let big = Capture.fit(CGSize(width: 2560, height: 1600), q.longSide), t = try Recording(file: u("\(q.rawValue).mov"), size: big, microphone: false, quality: q); t.patient = true
                for i in 0..<Int(q.rate) * 20 { let at = Double(i) / Double(q.rate); autoreleasepool { t.take(busy(at, big), .picture); if i % max(1, Int(q.rate) / 5) == 0 { for k in 0..<10 { t.take(tone(440, at + Double(k) / 50, rate: 48_000, channels: 2), .others) } } } }
                try await t.finish(); try await Finishing.mix(u("\(q.rawValue).mov"), to: u("\(q.rawValue).mp4"))
                let out = AVURLAsset(url: u("\(q.rawValue).mp4")), secs = try await out.load(.duration).seconds, px = try await out.loadTracks(withMediaType: .video)[0].load(.naturalSize)
                let gb = Double(try u("\(q.rawValue).mp4").resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) / secs * 3600 / 1e9; sizes.append(gb)
                check(px == big && gb < Double(q.bits + 160_000) * 3600 / 8 / 1e9 * 1.25, "\(q.title): \(Int(px.width))x\(Int(px.height)), measured \(String(format: "%.2f", gb)) GB an hour, shown as up to \(q.perHour)")
            }
            check(sizes[0] > sizes[1] && sizes[1] > sizes[2], "each step is smaller")
            print("Sound only")
            let q = try Recording(file: u("s.mov"), size: nil, microphone: false); q.others.patient = true
            for i in 0..<100 { q.take(tone(440, Double(i) / 50, rate: 48_000, channels: 2), .others) }
            try await q.finish(); try await Finishing.mix(u("s.mov"), to: u("s.m4a"))
            check(abs(try await AVURLAsset(url: u("s.m4a")).load(.duration).seconds - 2) < 0.1, "2 seconds of sound")
            let none = try Recording(file: u("n.mov"), size: nil, microphone: true)
            do { try await none.finish(); check(false, "an empty recording is reported") } catch { check(true, "an empty recording is reported: \(error.localizedDescription)") }

            print("Transcript")
            speak("Good morning everyone. The budget for the new clinic was approved yesterday.", "Samantha", u("1.wav")); speak("That is great news. I will send the contract on Friday.", "Daniel", u("2.wav"))
            let m = try Recording(file: u("m.mov"), size: nil, microphone: true); m.others.patient = true; m.you!.patient = true
            feed(pieces(u("1.wav"), .others, at: 0) + pieces(u("2.wav"), .you, at: 7), into: m); try await m.finish()
            try await Finishing.voice(u("m.mov"), track: 0, to: u("mo.caf")); try await Finishing.voice(u("m.mov"), track: 1, to: u("my.caf"))
            let l = Transcript.merge(others: try await Transcript.lines(u("mo.caf"), who: "Others", language: "en_US"), you: try await Transcript.lines(u("my.caf"), who: "You", language: "en_US"))
            l.forEach { print("         \(Transcript.clock($0.at)) \($0.who): \($0.text)") }
            let me = Bundle.main.executableURL!, sep = try await Helper().lines(u("m.mov"), language: "en_US", program: me)
            check(sep == l, "the separate copy gives the same transcript")
            do { _ = try await Helper().lines(u("1.wav").appendingPathExtension("gone"), language: "en_US", program: me); check(false, "a failure is reported") } catch { check(true, "a failure is reported: \(error.localizedDescription)") }
            let h = Helper(), job = Task { try await h.lines(u("m.mov"), language: "en_US", program: me) }
            try await Task.sleep(for: .milliseconds(150)); h.stop()
            do { _ = try await job.value; check(false, "stopping it halfway is noticed") } catch { check(true, "stopping it halfway is noticed: \(error.localizedDescription)") }
            check(l.first?.who == "Others" && l.first?.text.lowercased().contains("budget") == true, "the others' words")
            check(l.last?.who == "You" && l.last?.text.lowercased().contains("contract") == true && (6.5...8.5).contains(l.last?.at ?? 0), "your words, at the right moment")
        } catch { check(false, "stopped: \(error)") }
        let they = [Line(at: 0, end: 5, who: "Others", text: "The budget was approved yesterday by the board")]
        check(Transcript.merge(others: they, you: [Line(at: 0.3, end: 5.2, who: "You", text: "budget was approved yesterday by the board")]).count == 1, "without headphones, their echo is not taken for you")
        check(Transcript.merge(others: they, you: [Line(at: 3, end: 6, who: "You", text: "I have a question about the staff")]).count == 2, "what you really said stays")
        let p = Transcript.page(title: "T", length: 3700, lines: they, marks: [6], note: nil)
        check(p.contains("★ 0:06** Others: The budget") && p.contains("1:01:40"), "marked moments quote what was just said")
        print("Panel")
        await MainActor.run {
            _ = NSApplication.shared
            let p = Popup(); p.watch(); check(p.isWatching, "it can watch for clicks elsewhere without a permission")
            p.popoverDidClose(Notification(name: NSPopover.didCloseNotification)); check(!p.isWatching, "and stops when the panel is closed")
        }
        print("Star")
        await MainActor.run {
            let v = StarView(frame: NSRect(x: 0, y: 0, width: 52, height: 52)); var n = 0; v.clicked = { n += 1 }
            v.press(); check(n == 1, "a click marks once")
            let one = [NSRect(x: 0, y: 0, width: 1440, height: 850)], z = NSSize(width: 52, height: 52)
            check(Star.place(for: z, saved: "{100, 200}", screens: one) == NSPoint(x: 100, y: 200), "stays where you put it")
            check(one[0].contains(NSRect(origin: Star.place(for: z, saved: "{3000, 200}", screens: one), size: z)), "comes back if that screen is gone")
        }
        let talk = [Line(at: 60, end: 70, who: "Others", text: "early"), Line(at: 95, end: 99, who: "Others", text: "before"), Line(at: 105, end: 108, who: "You", text: "after"), Line(at: 130, end: 135, who: "You", text: "late")]
        let q = Transcript.page(title: "T", length: 200, lines: talk, marks: [101], note: nil).components(separatedBy: "## Transcript")[0]
        check(q.contains("before") && q.contains("after") && !q.contains("early") && !q.contains("late"), "a star quotes 30 s before and 10 s after")
        print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED"); return failures == 0 ? 0 : 1
    }
}
