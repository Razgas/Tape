import AppKit
import SwiftUI
import Carbon.HIToolbox
import ServiceManagement

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let recorder = Recorder()
    private var item: NSStatusItem!
    private let popup = Popup(), star = Star()
    static weak var shared: AppDelegate?

    func applicationDidFinishLaunching(_ n: Notification) {
        Self.shared = self
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self; item.button?.action = #selector(clicked)
        recorder.changed = { [weak self] in self?.redraw() }
        star.marked = { [weak self] in self?.recorder.mark() }
        star.hide = { [weak self] in self?.recorder.starOnScreen = false }
        redraw(); hotKeys()
    }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { if !popup.isShown { clicked() }; return false }
    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply {
        recorder.quitting = true; recorder.stopHelper()
        guard recorder.phase == .recording else { return .terminateNow }
        Task { await recorder.closeForQuit(); s.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
    private func redraw() {
        let on = recorder.phase == .recording, b = item.button
        if on && recorder.starOnScreen { star.show(count: recorder.marks.count) } else { star.close() }
        if on {
            b?.image = NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: nil)?.withSymbolConfiguration(.init(paletteColors: [.white, .systemRed]))
            b?.title = " " + Transcript.clock(recorder.elapsed); b?.imagePosition = .imageLeading
        } else { b?.image = Glyph.image(size: 18); b?.title = ""; b?.imagePosition = .imageOnly }
        b?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        b?.setAccessibilityLabel(on ? "Tape is recording" : "Tape")
        b?.toolTip = on ? "Tape is recording" : "Tape"
    }
    @objc private func clicked() {
        recorder.reload()
        popup.toggle(under: item.button, PanelView(r: recorder, login: SMAppService.mainApp.status == .enabled, setLogin: { on in
            do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { self.recorder.warning = error.localizedDescription }
            self.popup.close()
        }, quit: { NSApp.terminate(nil) }))
    }
    private func hotKeys() {
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, e, _ in
            var id = EventHotKeyID()
            GetEventParameter(e, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            let n = id.id
            DispatchQueue.main.async { MainActor.assumeIsolated { if n == 1 { AppDelegate.shared?.recorder.toggle() } else { AppDelegate.shared?.recorder.mark() } } }
            return noErr
        }, 1, &kind, nil, nil)
        for (n, key) in [(1, kVK_ANSI_R), (2, kVK_ANSI_M)] {
            var ref: EventHotKeyRef?
            RegisterEventHotKey(UInt32(key), UInt32(controlKey | optionKey | cmdKey), EventHotKeyID(signature: 0x54415045, id: UInt32(n)), GetApplicationEventTarget(), 0, &ref)
        }
    }
}

let args = Array(CommandLine.arguments.dropFirst())
if args.first == "--selftest" { exit(await SelfTest.run()) }
if args.first == "--sample", args.count > 1 { try await SelfTest.sample(URL(fileURLWithPath: args[1])); exit(0) }
if args.first == "--voices" { exit(await Helper.work(Array(args.dropFirst()))) }
if args.first == "--panels", args.count > 1 { SelfTest.panels(args[1]); exit(0) }
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
