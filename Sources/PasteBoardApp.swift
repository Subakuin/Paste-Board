import AppKit
import ApplicationServices
import Carbon.HIToolbox
import SwiftUI
import os

private let hotKeySignature: OSType = 0x50425354
private let pasteLog = Logger(subsystem: "local.pasteboard.history", category: "AutoPaste")

final class HistoryPanel: NSPanel {
    var onDismiss: (() -> Void)?
    var onConfirm: (() -> Void)?
    var onMove: ((Int) -> Void)?
    var onNumber: ((Int, Bool, Bool) -> Bool)?
    var onExplicitSearch: (() -> Void)?
    weak var searchField: NSTextField?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, let field = searchField,
           field.convert(field.bounds, to: nil).insetBy(dx: -10, dy: -8)
                .contains(event.locationInWindow) {
            onExplicitSearch?()
        }
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if event.type == .keyDown,
           (firstResponder as? NSTextView)?.hasMarkedText() != true {
            if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "f" {
                onExplicitSearch?()
                if let searchField { makeFirstResponder(searchField) }
                return
            }
            if modifiers.isEmpty || modifiers == .command,
               let characters = event.charactersIgnoringModifiers, let number = Int(characters),
               (1...9).contains(number),
               onNumber?(number, modifiers == .command, event.isARepeat) == true {
                return
            }
            if modifiers.isEmpty {
                switch Int(event.keyCode) {
                case kVK_Escape:
                    onDismiss?()
                    return
                case kVK_Return, kVK_ANSI_KeypadEnter:
                    if !event.isARepeat { onConfirm?() }
                    return
                case kVK_UpArrow:
                    onMove?(-1)
                    return
                case kVK_DownArrow:
                    onMove?(1)
                    return
                default:
                    break
                }
            }
        }
        super.sendEvent(event)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let history = ClipboardHistory()
    private lazy var state = PanelState(history: history)
    private var statusItem: NSStatusItem?
    private weak var permissionItem: NSMenuItem?
    private var hotKey: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var previousApp: NSRunningApplication?
    private var previousFocus: AXUIElement?
    private var pendingPaste: Task<Void, Never>?
    private var closing = false
    private var hotKeyStatus: OSStatus = noErr

    private lazy var panel: HistoryPanel = {
        let panel = HistoryPanel(
            contentRect: NSRect(origin: .zero, size: PanelPlacement.preferredSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.title = "剪贴板历史"
        panel.onDismiss = { [weak self] in self?.dismiss(restoreFocus: true) }
        panel.onConfirm = { [weak self] in self?.confirmSelection() }
        panel.onMove = { [weak self] in self?.state.moveSelection(by: $0) }
        panel.onNumber = { [weak self] in self?.chooseNumber($0, command: $1, repeating: $2) == true }
        panel.onExplicitSearch = { [weak self] in self?.state.literalSearch = true }
        let hostingView = NSHostingView(rootView: HistoryView(history: history, state: state,
                                                               openPasteSettings: { [weak self] in
            self?.requestAccessibilityAccess()
        }) {
            [weak self] item in self?.copy(item)
        })
        hostingView.sizingOptions = []
        panel.contentView = hostingView
        return panel
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        hotKeyStatus = installHotKey()
        history.start()
        installMenuBarItem()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showHistory()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        pendingPaste?.cancel()
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
        history.flush()
    }

    private func installHotKey() -> OSStatus {
        var specification = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)
        )
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var identifier = EventHotKeyID()
            let result = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier
            )
            guard result == noErr, identifier.signature == hotKeySignature,
                  identifier.id == 1 else { return OSStatus(eventNotHandledErr) }

            let delegate = Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { delegate.toggleHistory() }
            return noErr
        }, 1, &specification, Unmanaged.passUnretained(self).toOpaque(), &eventHandler)
        guard installed == noErr else { return installed }

        return RegisterEventHotKey(
            UInt32(kVK_ANSI_V), UInt32(cmdKey | shiftKey),
            EventHotKeyID(signature: hotKeySignature, id: 1),
            GetApplicationEventTarget(), 0, &hotKey
        )
    }

    private func installMenuBarItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem = item
        setMenuIcon("clipboard")
        item.button?.toolTip = "Paste Board · 剪贴板历史"

        let menu = NSMenu()
        menu.delegate = self
        let open = menu.addItem(withTitle: "打开剪贴板历史", action: #selector(openFromMenu), keyEquivalent: "")
        open.target = self
        if hotKeyStatus == noErr {
            open.keyEquivalent = "v"
            open.keyEquivalentModifierMask = [.command, .shift]
        } else {
            let unavailable = menu.addItem(withTitle: "⌘⇧V 快捷键注册失败", action: nil, keyEquivalent: "")
            unavailable.isEnabled = false
            NSLog("Unable to register global hotkey: %d", hotKeyStatus)
        }
        let permission = menu.addItem(withTitle: "启用自动粘贴和光标定位…",
                                      action: #selector(requestAccessibilityAccess), keyEquivalent: "")
        permission.target = self
        permissionItem = permission
        menu.addItem(.separator())
        let pause = menu.addItem(withTitle: "暂停记录", action: #selector(togglePaused(_:)), keyEquivalent: "")
        pause.target = self
        let retention = menu.addItem(withTitle: "保留历史条数", action: nil, keyEquivalent: "")
        let choices = NSMenu(title: retention.title)
        for limit in ClipboardHistory.retentionOptions {
            let choice = choices.addItem(withTitle: "\(limit) 条", action: #selector(setRetentionLimit(_:)),
                                         keyEquivalent: "")
            choice.target = self
            choice.tag = limit
            choice.state = limit == history.retentionLimit ? .on : .off
        }
        choices.addItem(.separator())
        choices.addItem(withTitle: "总容量上限 32 MB", action: nil, keyEquivalent: "")
        retention.submenu = choices
        let clear = menu.addItem(withTitle: "清空历史记录…", action: #selector(clearHistory), keyEquivalent: "")
        clear.target = self
        menu.addItem(.separator())
        let quit = menu.addItem(withTitle: "退出 Paste Board", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        item.menu = menu
    }

    private func setMenuIcon(_ symbol: String) {
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Paste Board")
        image?.isTemplate = true
        statusItem?.button?.image = image
        statusItem?.button?.setAccessibilityLabel("Paste Board")
    }

    @objc private func openFromMenu() {
        DispatchQueue.main.async { self.showHistory() }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let canPost = CGPreflightPostEventAccess()
        permissionItem?.isHidden = AXIsProcessTrusted() && canPost
        permissionItem?.title = canPost ? "启用光标定位…" : "自动粘贴未授权…"
    }

    @objc private func requestAccessibilityAccess() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        else { return }
        NSWorkspace.shared.open(url)
    }

    @objc private func togglePaused(_ sender: NSMenuItem) {
        if !history.paused { history.captureChanges() }
        history.setPaused(!history.paused)
        sender.title = history.paused ? "恢复记录" : "暂停记录"
    }

    @objc private func setRetentionLimit(_ sender: NSMenuItem) {
        history.setRetentionLimit(sender.tag)
        for choice in sender.menu?.items ?? [] {
            choice.state = choice.tag == history.retentionLimit ? .on : .off
        }
    }

    @objc private func clearHistory() {
        let alert = NSAlert()
        alert.messageText = "清空剪贴板历史？"
        alert.informativeText = "将删除此应用保存的所有历史记录。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "清空历史")
        NSApp.activate()
        if alert.runModal() == .alertSecondButtonReturn {
            history.clear()
            history.flush()
        }
    }

    private func toggleHistory() {
        if panel.isVisible { dismiss(restoreFocus: true) }
        else { showHistory() }
    }

    private func showHistory() {
        guard !panel.isVisible else { return }
        pendingPaste?.cancel()
        if let active = NSWorkspace.shared.frontmostApplication,
           active.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp = active
        }
        previousFocus = previousApp.flatMap { PanelPlacement.focusedElement(in: $0) }

        history.captureChanges()
        state.reset()
        state.needsPasteAccess = !CGPreflightPostEventAccess()
        state.canAutoPaste = previousApp != nil && !state.needsPasteAccess

        if let frame = PanelPlacement.frame(near: previousFocus, pointer: NSEvent.mouseLocation) {
            panel.setFrame(frame, display: false)
        }
        panel.makeKeyAndOrderFront(nil)
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.searchField = panel.contentView.flatMap(findSearchField)
        panel.makeFirstResponder(nil)
    }

    private func findSearchField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.identifier?.rawValue == "historySearch" {
            return field
        }
        return view.subviews.lazy.compactMap { self.findSearchField(in: $0) }.first
    }

    private func dismiss(restoreFocus: Bool) {
        guard panel.isVisible, !closing else { return }
        closing = true
        panel.orderOut(nil)
        if restoreFocus, let previousApp, !previousApp.isTerminated,
           NSWorkspace.shared.frontmostApplication?.processIdentifier != previousApp.processIdentifier {
            NSApp.yieldActivation(to: previousApp)
            previousApp.activate()
        }
        previousApp = nil
        previousFocus = nil
        closing = false
    }

    func windowDidResignKey(_ notification: Notification) {
        dismiss(restoreFocus: false)
    }

    private func confirmSelection() {
        let items = state.filteredItems
        guard let item = items.first(where: { $0.id == state.selectedID }) ?? items.first else { return }
        confirm(item)
    }

    private func chooseNumber(_ number: Int, command: Bool, repeating: Bool) -> Bool {
        guard command || !state.usesCommandForNumbers else { return false }
        let items = state.filteredItems
        guard number <= items.count else { return command }
        if !repeating { confirm(items[number - 1]) }
        return true
    }

    private func confirm(_ item: HistoryItem) {
        if state.needsPasteAccess { pasteLog.notice("Paste shortcut used without Accessibility permission.") }
        copy(item, thenPaste: state.canAutoPaste)
        if !state.canAutoPaste && !panel.isVisible { showPasteHint("已复制，可按 ⌘V 粘贴") }
    }

    private func copy(_ item: HistoryItem, thenPaste: Bool = false) {
        guard let change = history.copy(item) else {
            state.message = "复制失败，请重试"
            return
        }
        let target = thenPaste ? previousApp : nil
        let focus = previousFocus
        dismiss(restoreFocus: true)
        if let target { pasteAfterActivation(in: target, focus: focus, clipboardChange: change) }
        setMenuIcon("checkmark")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.setMenuIcon("clipboard")
        }
    }

    private var hidePasteHint: DispatchWorkItem?

    private func showPasteHint(_ text: String) {
        hidePasteHint?.cancel()
        statusItem?.length = NSStatusItem.variableLength
        statusItem?.button?.title = " " + text
        let hide = DispatchWorkItem { [weak self] in
            self?.statusItem?.button?.title = ""
            self?.statusItem?.length = NSStatusItem.squareLength
        }
        hidePasteHint = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: hide)
    }

    private func pasteAfterActivation(in target: NSRunningApplication, focus: AXUIElement?,
                                      clipboardChange: Int) {
        pendingPaste?.cancel()
        pendingPaste = Task { @MainActor [weak self] in
            let processID = target.processIdentifier
            for _ in 0..<10 {
                try? await Task.sleep(for: .milliseconds(45))
                guard !Task.isCancelled, let self, self.history.changeCount == clipboardChange,
                      !target.isTerminated else { return }
                guard let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier else { continue }
                if frontmost == ProcessInfo.processInfo.processIdentifier { continue }
                guard frontmost == processID else {
                    self.showPasteHint("已复制，回到原输入框按 ⌘V")
                    return
                }
                if let focus {
                    guard let current = PanelPlacement.focusedElement(in: target), CFEqual(focus, current)
                    else { continue }
                }
                guard self.history.changeCount == clipboardChange,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == processID,
                      let down = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
                      let up = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)
                else { return }
                down.flags = .maskCommand
                up.flags = .maskCommand
                down.postToPid(processID)
                up.postToPid(processID)
                pasteLog.notice("Sent Command-V to the original application.")
                return
            }
            self?.showPasteHint("已复制，回到原输入框按 ⌘V")
            pasteLog.notice("Paste timed out while restoring the original focus.")
        }
    }
}

@main
enum PasteBoardApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}
