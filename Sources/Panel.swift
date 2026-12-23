import SwiftUI

struct PanelView: View {
    @ObservedObject var r: Recorder
    var login: Bool = false
    var setLogin: (Bool) -> Void = { _ in }
    var quit: () -> Void = {}
    private let green = Color(red: 0.05, green: 0.60, blue: 0.48), red = Color(red: 0.90, green: 0.22, blue: 0.24)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let w = r.warning { Label(w, systemImage: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            if r.needsScreenPermission { permission }
            switch r.phase {
            case .recording: live
            case .ready: setup
            case .starting, .saving: ProgressView().controlSize(.small).frame(maxWidth: .infinity)
            }
            footer
        }
        .padding(16).frame(width: 300)
    }

    private var header: some View {
        let on = r.phase == .recording
        return HStack(spacing: 12) {
            Image(nsImage: Glyph.image(size: 36)).foregroundStyle(.white).frame(width: 54, height: 54)
                .background((on ? red : green).gradient, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Group {
                    switch r.phase {
                    case .ready: Text("Ready")
                    case .starting: Text("Starting…")
                    case .saving: Text("Saving")
                    case .recording: Text(timerInterval: r.began...r.began.addingTimeInterval(86_400), countsDown: false).monospacedDigit()
                    }
                }.font(.system(size: 24, weight: .semibold, design: .rounded)).lineLimit(1)
                Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }
    private var subtitle: String {
        switch r.phase {
        case .ready: return "Stays on this Mac"
        case .starting: return "One moment"
        case .saving(let s): return s
        case .recording: return r.source == .sound ? "Recording sound" : r.source == .window ? "Recording one window" : "Recording the screen"
        }
    }

    // MARK: Before

    @ViewBuilder private var setup: some View {
        HStack(spacing: 6) {
            ForEach(Source.allCases, id: \.self) { s in
                Button { r.source = s } label: {
                    Text(s.title).font(.system(size: 12, weight: .medium, design: .rounded)).frame(maxWidth: .infinity).frame(height: 30)
                        .foregroundStyle(r.source == s ? .white : .primary)
                        .background(r.source == s ? AnyShapeStyle(green) : AnyShapeStyle(Color.primary.opacity(0.08)), in: Capsule()).contentShape(Capsule())
                }.buttonStyle(.plain).accessibilityAddTraits(r.source == s ? .isSelected : [])
            }
        }
        VStack(spacing: 10) {
            if r.source != .sound { qualityRow }
            row("mic.fill", "My voice", r.microphone, $r.myVoice)
            row("text.quote", "Transcript", nil, $r.transcript)
            row("star.fill", "Star on screen", "Click it to mark a moment", $r.starOnScreen)
        }
        .padding(10).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        big("Record", "record.circle", red) { Task { await r.start() } }
        if !r.recent.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Recent").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                ForEach(r.recent, id: \.self) { u in
                    Button { NSWorkspace.shared.open(u) } label: {
                        HStack {
                            Image(systemName: "folder"); Text(Self.nice(u.lastPathComponent)); Spacer()
                            if r.writing == u.lastPathComponent { Text("Transcript…").font(.system(size: 10)).foregroundStyle(.secondary); ProgressView().controlSize(.mini) }
                            Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.tertiary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).font(.system(size: 12))
                }
            }
        }
    }
    private var qualityRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles.tv").font(.system(size: 13)).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text("Quality").font(.system(size: 12, weight: .medium))
                Text("About \(r.quality.perHour) an hour").font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Spacer()
            Menu(r.quality.title) { ForEach(Quality.allCases, id: \.self) { q in Button("\(q.title): about \(q.perHour) an hour") { r.quality = q } } }
                .menuStyle(.borderlessButton).font(.system(size: 12)).fixedSize().accessibilityLabel("Quality").accessibilityValue(r.quality.title)
        }
    }
    private func row(_ symbol: String, _ title: String, _ detail: String?, _ on: Binding<Bool>) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 13)).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12, weight: .medium))
                if let detail { Text(detail).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1) }
                else {
                    Menu(Transcript.name(Locale(identifier: r.language))) { ForEach(r.languages, id: \.identifier) { l in Button(Transcript.name(l)) { r.language = l.identifier } } }
                        .menuStyle(.borderlessButton).font(.system(size: 10)).fixedSize().foregroundStyle(.secondary)
                }
            }
            Spacer()
            Toggle("", isOn: on).labelsHidden().toggleStyle(.switch).controlSize(.mini).tint(green).accessibilityLabel(title)
        }
    }

    // MARK: During

    @ViewBuilder private var live: some View {
        VStack(spacing: 8) { meter("Others", r.others); if r.myVoice { meter("You", r.you) } }
            .padding(10).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        row("star.fill", "Star on screen", "Click it to mark a moment", $r.starOnScreen).padding(.horizontal, 10)
        HStack(spacing: 8) {
            big(r.marks.isEmpty ? "Important" : "Important (\(r.marks.count))", "star.fill", Color.primary.opacity(0.10), text: .primary) { r.mark() }
            big("Stop", "stop.fill", red) { Task { await r.stop() } }
        }
    }
    private func meter(_ t: String, _ v: Float) -> some View {
        HStack(spacing: 8) {
            Text(t).font(.system(size: 11, weight: .medium)).frame(width: 42, alignment: .leading)
            GeometryReader { g in ZStack(alignment: .leading) { Capsule().fill(Color.primary.opacity(0.10)); Capsule().fill(green).frame(width: max(6, g.size.width * CGFloat(v))) } }.frame(height: 6).animation(.linear(duration: 0.15), value: v)
        }.accessibilityElement().accessibilityLabel("\(t), sound level").accessibilityValue("\(Int(v * 100)) percent")
    }
    private func big(_ t: String, _ symbol: String, _ fill: Color, text: Color = .white, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Label(t, systemImage: symbol).font(.system(size: 13, weight: .semibold)).lineLimit(1).frame(maxWidth: .infinity).frame(height: 36)
                .foregroundStyle(text).background(fill, in: RoundedRectangle(cornerRadius: 11, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var permission: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("macOS needs your OK first").font(.system(size: 12, weight: .semibold))
            Text("Turn Tape on under Screen & System Audio Recording, then open Tape again.").font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button("Open System Settings") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!) }.controlSize(.small)
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading).background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
    }
    private var footer: some View {
        HStack {
            Button(r.total > 0 ? "All recordings (\(r.total))" : "All recordings") { try? FileManager.default.createDirectory(at: Recorder.folder, withIntermediateDirectories: true); NSWorkspace.shared.open(Recorder.folder) }
            Spacer()
            Menu { Toggle("Open at login", isOn: Binding(get: { login }, set: setLogin)); Text("Record or stop: ⌃⌥⌘R"); Text("Mark as important: ⌃⌥⌘M"); Divider(); Button("Quit Tape", action: quit) } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.secondary)
    }
    static func nice(_ n: String) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        guard let d = f.date(from: n) else { return n }
        let g = DateFormatter(); g.dateStyle = .medium; g.timeStyle = .short; g.doesRelativeDateFormatting = true; return g.string(from: d)
    }
}
