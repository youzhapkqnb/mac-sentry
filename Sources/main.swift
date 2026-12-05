import AppKit
import SwiftUI

final class Application: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model = Monitor()
    private var status: NSStatusItem!
    private var window: NSWindow!
    private let popover = NSPopover()
    private var observation: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: MenuPanel(model: model, openConsole: { [weak self] in
            self?.showWindow()
        }))
        popover.appearance = NSAppearance(named: .darkAqua)
        status.button?.target = self
        status.button?.action = #selector(togglePopover)
        observation = model.$phase.sink { [weak self] phase in
            let name = phase == .watching ? "video.fill" : "viewfinder"
            let icon = NSImage(systemSymbolName: name, accessibilityDescription: "Mac Sentry")
            icon?.isTemplate = true
            self?.status.button?.image = icon
            self?.status.button?.toolTip = "Mac Sentry · " + (phase == .watching ? "监看中" : "控制台")
        }
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 945, height: 620),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Mac Sentry"
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = NSHostingView(rootView: Dashboard(model: model))
        window.minSize = NSSize(width: 815, height: 605)
        window.isReleasedWhenClosed = false
        window.center()
        showWindow()
    }
    private func installMainMenu() {
        let bar = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let parent = bar.addItem(withTitle: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            parent.submenu = menu
            return menu
        }
        let application = submenu("Mac Sentry")
        application.addItem(withTitle: "退出 Mac Sentry", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = submenu("编辑")
        for (name, selector, key) in [("撤销", "undo:", "z"), ("剪切", "cut:", "x"), ("拷贝", "copy:", "c"),
                                      ("粘贴", "paste:", "v"), ("全选", "selectAll:", "a")] {
            edit.addItem(withTitle: name, action: NSSelectorFromString(selector), keyEquivalent: key)
        }
        submenu("窗口").addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.mainMenu = bar
    }
    @objc func showWindow() {
        popover.performClose(nil)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc func togglePopover() {
        if popover.isShown { popover.performClose(nil) }
        else if let button = status.button {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { showWindow(); return true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.phase != .idle else { return .terminateNow }
        model.stop { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}
import Combine
let app = NSApplication.shared
let delegate = Application()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
