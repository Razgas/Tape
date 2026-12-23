import AppKit
import AVFoundation
import ScreenCaptureKit
import IOKit.pwr_mgt

/// What the panel shows and does. Main thread only.
@MainActor final class Recorder: ObservableObject {
    enum Phase: Equatable { case ready, starting, recording, saving(String) }
    static let unfinished = "recording-in-progress.mov", voices = "Separate voices.mov", jobFile = "transcript-to-do.json"
    struct Job: Codable { var language: String; var length: Double; var marks: [Double]; var words: Bool }
    static let folder = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0].appendingPathComponent("Tape")

    @Published var phase = Phase.ready
    @Published var source = Source(rawValue: UserDefaults.standard.string(forKey: "source") ?? "") ?? .screen { didSet { UserDefaults.standard.set(source.rawValue, forKey: "source") } }
    @Published var myVoice = UserDefaults.standard.object(forKey: "myVoice") as? Bool ?? true { didSet { UserDefaults.standard.set(myVoice, forKey: "myVoice") } }
    @Published var transcript = UserDefaults.standard.object(forKey: "transcript") as? Bool ?? true { didSet { UserDefaults.standard.set(transcript, forKey: "transcript") } }
    @Published var quality = Quality(rawValue: UserDefaults.standard.string(forKey: "quality") ?? "") ?? .high { didSet { UserDefaults.standard.set(quality.rawValue, forKey: "quality") } }
    @Published var starOnScreen = UserDefaults.standard.object(forKey: "starOnScreen") as? Bool ?? true { didSet { UserDefaults.standard.set(starOnScreen, forKey: "starOnScreen"); changed() } }
    @Published var language = UserDefaults.standard.string(forKey: "language") ?? "en_US" { didSet { UserDefaults.standard.set(language, forKey: "language") } }
    @Published var languages: [Locale] = []
    @Published var began = Date()
    @Published var marks: [Double] = []
    @Published var others: Float = 0
    @Published var you: Float = 0
    @Published var warning: String?
    @Published var needsScreenPermission = false
    @Published var recent: [URL] = []
    @Published var total = 0
    @Published var writing: String?         // the meeting whose transcript is being made
    private let helper = Helper()
    private var waiting: [URL] = [], busy = false
    var changed: () -> Void = {}

    private let capture = Capture(), picker = Picker()
    private var current: URL?, meter: Timer?, awake = IOPMAssertionID(0), stopping = false, quietOthers = 0, ticks = 0

    init(live: Bool = true) {
        guard live else { return }
        capture.interrupted = { [weak self] e in Task { @MainActor in self?.warning = "Recording ended early: \(e.localizedDescription)"; await self?.stop() } }
        reload()
        Task { languages = await Transcript.languages() }
        Task { await finishOld() }
    }
    var microphone: String { AVCaptureDevice.default(for: .audio)?.localizedName ?? "No microphone" }
    var elapsed: Double { Date().timeIntervalSince(began) }

    // MARK: Recording

    func toggle() { Task { if phase == .recording { await stop() } else if phase == .ready { await start() } } }

    func start() async {
        guard phase == .ready else { return }
        warning = nil; needsScreenPermission = false; phase = .starting; changed()
        do {
            if myVoice, !(await AVCaptureDevice.requestAccess(for: .audio)) { throw TapeError.message("Tape may not use the microphone. Allow it in Privacy & Security > Microphone, or switch My voice off.") }
            let filter: SCContentFilter
            if source == .window {
                guard let f = await picker.choose() else { phase = .ready; changed(); return }
                filter = f
            } else {
                guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else { needsScreenPermission = true; phase = .ready; changed(); return }
                let all = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                let here = NSScreen.main?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
                guard let d = all.displays.first(where: { $0.displayID == here }) ?? all.displays.first else { throw TapeError.message("No screen found") }
                filter = SCContentFilter(display: d, excludingApplications: all.applications.filter { $0.processID == getpid() }, exceptingWindows: [])
            }
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            guard Self.freeSpace > 3_000_000_000 else { throw TapeError.message("Less than 3 GB free on this Mac. Make some room first.") }
            let stamp = DateFormatter(); stamp.locale = Locale(identifier: "en_US_POSIX"); stamp.dateFormat = "yyyy-MM-dd HH.mm.ss"
            let dir = Self.folder.appendingPathComponent(stamp.string(from: Date()))
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
            do { try await capture.start(filter, source: source, microphone: myVoice, quality: quality, file: dir.appendingPathComponent(Self.unfinished)) }
            catch { try? await capture.stop(); try? FileManager.default.removeItem(at: dir); throw error }
            current = dir; began = Date(); marks = []; quietOthers = 0; ticks = 0; phase = .recording
            IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Tape is recording" as CFString, &awake)
            let t = Timer(timeInterval: 0.15, repeats: true) { [weak self] _ in Task { @MainActor in self?.watch() } }
            RunLoop.main.add(t, forMode: .common); meter = t
        } catch { warning = error.localizedDescription; phase = .ready }
        changed()
    }
    private func watch() {
        guard phase == .recording else { return }
        let l = capture.levels; others = l.others; you = l.you; ticks += 1
        if ticks % 7 == 0 { changed() }
        guard ticks % 70 == 0 else { return }        // about every 10 seconds
        if let p = capture.problem { warning = "Recording ended early: \(p.localizedDescription)"; Task { await stop() }; return }
        // Saving needs room for a second copy, so stop while there still is.
        let size = (try? current?.appendingPathComponent(Self.unfinished).resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if Self.freeSpace < 1_000_000_000 + Int64(size) { warning = "The disk is almost full, so Tape stopped and saved."; Task { await stop() }; return }
        warning = elapsed < 20 ? nil : !l.othersHeard ? "Nothing heard from the others yet" : myVoice && !l.youHeard ? "Nothing heard from your microphone yet" : nil
    }
    func mark() {
        guard phase == .recording, let dir = current else { return }
        marks.append(elapsed); changed()
        try? JSONEncoder().encode(marks).write(to: dir.appendingPathComponent("marks.json"), options: .atomic)
    }
    /// Ends the recording. The raw file is complete after this, whatever happens next.
    private func close() async -> URL? {
        guard phase == .recording, !stopping, let dir = current else { return nil }
        stopping = true; defer { stopping = false }
        meter?.invalidate(); meter = nil; phase = .saving("Saving…"); changed()
        do { try await capture.stop() } catch { warning = error.localizedDescription }
        IOPMAssertionRelease(awake); current = nil; others = 0; you = 0
        return dir
    }
    func stop() async {
        guard let dir = await close() else { return }
        await finish(dir)
        phase = .ready; reload(); changed()
    }
    /// When quitting: close the file now; the rest happens the next time Tape opens.
    func closeForQuit() async { _ = await close() }
    func stopHelper() { helper.stop() }

    // MARK: Afterwards

    private func finish(_ dir: URL) async {
        let fm = FileManager.default, raw = dir.appendingPathComponent(Self.unfinished)
        let made = marksIn(dir)
        do {
            phase = .saving("Saving…"); changed()
            let asset = AVURLAsset(url: raw), length = try await asset.load(.duration).seconds
            let out = dir.appendingPathComponent(try await asset.loadTracks(withMediaType: .video).isEmpty ? "Recording.m4a" : "Recording.mp4")
            try? fm.removeItem(at: out)
            try await Finishing.mix(raw, to: out)
            guard abs(try await AVURLAsset(url: out).load(.duration).seconds - length) < 2 else { throw TapeError.message("The saved file is shorter than the recording") }
            // The recording is safe from here on. The transcript follows on its own, and a new recording can start.
            let job = Job(language: language, length: length, marks: made, words: transcript)
            if transcript || !made.isEmpty {
                try JSONEncoder().encode(job).write(to: dir.appendingPathComponent(Self.jobFile), options: .atomic)
                try page(dir, job, [], transcript ? "The transcript is still being written." : nil)
            }
            if transcript {
                try? fm.removeItem(at: dir.appendingPathComponent(Self.voices))
                try fm.moveItem(at: raw, to: dir.appendingPathComponent(Self.voices))
                line(up: dir)
            } else { try fm.removeItem(at: raw); try? fm.removeItem(at: dir.appendingPathComponent(Self.jobFile)) }
            try? fm.removeItem(at: dir.appendingPathComponent("marks.json"))
        } catch {
            warning = "\(error.localizedDescription) The original is kept in its folder."
            try? fm.moveItem(at: raw, to: dir.appendingPathComponent("Original recording.mov"))
        }
    }
    private func marksIn(_ dir: URL) -> [Double] { (try? JSONDecoder().decode([Double].self, from: Data(contentsOf: dir.appendingPathComponent("marks.json")))) ?? [] }
    private func page(_ dir: URL, _ j: Job, _ lines: [Line], _ note: String?) throws {
        try Transcript.page(title: "Meeting \(dir.lastPathComponent)", length: j.length, lines: lines, marks: j.marks, note: note).write(to: dir.appendingPathComponent("Transcript.md"), atomically: true, encoding: .utf8)
    }
    private func line(up dir: URL) { waiting.append(dir); if !busy { busy = true; Task { await writeAll() } } }
    /// One transcript at a time, and none is started while a meeting is being recorded.
    private func writeAll() async {
        defer { busy = false; writing = nil }
        while let dir = waiting.first {
            while phase != .ready { try? await Task.sleep(for: .seconds(2)) }
            waiting.removeFirst()
            let raw = dir.appendingPathComponent(Self.voices), todo = dir.appendingPathComponent(Self.jobFile), fm = FileManager.default
            guard let job = try? JSONDecoder().decode(Job.self, from: Data(contentsOf: todo)), fm.fileExists(atPath: raw.path) else { continue }
            writing = dir.lastPathComponent
            do {
                let lines = try await helper.lines(raw, language: job.language)
                try page(dir, job, lines, lines.isEmpty ? "No speech was recognised." : nil)
                try? fm.removeItem(at: raw)
            } catch {
                if quitting { return }          // it goes on the next time Tape opens
                try? page(dir, job, [], "The transcript could not be made: \(error.localizedDescription). The recording itself is complete.")
                warning = "One transcript could not be made. The recording is safe."
            }
            try? fm.removeItem(at: todo)
        }
    }
    var quitting = false
    /// Recordings cut off by a crash, a power cut or quitting.
    private func finishOld() async {
        for d in (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? [] where FileManager.default.fileExists(atPath: d.appendingPathComponent(Self.unfinished).path) {
            guard phase == .ready else { return }
            await finish(d); phase = .ready; reload(); changed()
        }
        for d in (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? []
        where !waiting.contains(where: { $0.lastPathComponent == d.lastPathComponent }) && writing != d.lastPathComponent && FileManager.default.fileExists(atPath: d.appendingPathComponent(Self.jobFile).path) { line(up: d) }
    }
    func reload() {
        let all = (try? FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)) ?? []
        let meetings = all.filter { $0.hasDirectoryPath && !$0.lastPathComponent.hasPrefix(".") }.sorted { $0.lastPathComponent > $1.lastPathComponent }
        total = meetings.count; recent = Array(meetings.prefix(3))
    }
    static var freeSpace: Int64 {
        (try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? .max
    }
}
