import AppKit

enum MainMenu {
    static func build(delegate: AppDelegate) -> NSMenu {
        let main = NSMenu()

        func menu(_ title: String, in parent: NSMenu = main) -> NSMenu {
            let item = parent.addItem(withTitle: title, action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: title)
            item.submenu = submenu
            return submenu
        }
        func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String = "",
                 _ modifiers: NSEvent.ModifierFlags = .command, tag: Int = 0) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.tag = tag
        }

        let app = menu("mdv")
        add(app, "About mdv", #selector(NSApplication.orderFrontStandardAboutPanel(_:)))
        app.addItem(.separator())
        add(app, "Make Default Markdown Viewer", #selector(AppDelegate.makeDefault))
        app.addItem(.separator())
        add(app, "Hide mdv", #selector(NSApplication.hide(_:)), "h")
        add(app, "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        app.addItem(.separator())
        add(app, "Quit mdv", #selector(NSApplication.terminate(_:)), "q")

        let file = menu("File")
        add(file, "Open…", #selector(AppDelegate.openDocument), "o")
        menu("Open Recent", in: file).delegate = delegate
        file.addItem(.separator())
        add(file, "Close", #selector(NSWindow.performClose(_:)), "w")
        add(file, "Show in Finder", #selector(DocumentWindow.revealInFinder), "r", [.command, .shift])
        file.addItem(.separator())
        add(file, "Print…", #selector(DocumentWindow.printDocument), "p")

        let edit = menu("Edit")
        add(edit, "Copy", #selector(NSText.copy(_:)), "c")
        add(edit, "Select All", #selector(NSText.selectAll(_:)), "a")
        edit.addItem(.separator())
        let find = #selector(NSTextView.performFindPanelAction(_:))
        add(edit, "Find…", find, "f", tag: NSTextFinder.Action.showFindInterface.rawValue)
        add(edit, "Find Next", find, "g", tag: NSTextFinder.Action.nextMatch.rawValue)
        add(edit, "Find Previous", find, "g", [.command, .shift], tag: NSTextFinder.Action.previousMatch.rawValue)
        add(edit, "Use Selection for Find", find, "e", tag: NSTextFinder.Action.setSearchString.rawValue)

        let view = menu("View")
        menu("Theme", in: view).delegate = delegate
        add(view, "Always Load Remote Images", #selector(AppDelegate.toggleRemoteImages))
        view.addItem(.separator())
        add(view, "Actual Size", #selector(AppDelegate.zoomReset), "0")
        add(view, "Zoom In", #selector(AppDelegate.zoomIn), "=")
        add(view, "Zoom Out", #selector(AppDelegate.zoomOut), "-")
        view.addItem(.separator())
        add(view, "Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control])

        let window = menu("Window")
        add(window, "Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
        add(window, "Zoom", #selector(NSWindow.performZoom(_:)))
        NSApp.windowsMenu = window
        return main
    }
}
