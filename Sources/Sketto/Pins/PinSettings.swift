import AppKit
import ServiceManagement

@MainActor
enum PinSettings {
    static func present(on window: NSWindow, app: AppDelegate) {
        let defaults = UserDefaults.standard
        let sheet = NSAlert()
        sheet.messageText = String(localized: "Menu Bar and Pins", bundle: .sketto)
        sheet.addButton(withTitle: String(localized: "OK", bundle: .sketto))
        sheet.addButton(withTitle: String(localized: "Cancel", bundle: .sketto))
        let view = FlippedView(frame: CGRect(x: 0, y: 0, width: 380, height: 235))
        sheet.accessoryView = view
        let dock = NSButton(checkboxWithTitle: String(localized: "Show in Dock only while editing", bundle: .sketto), target: nil, action: nil)
        dock.state = defaults.bool(forKey: "alwaysShowInDock") ? .off : .on
        view.put(dock, 0, 0, 380, 25)
        let login = NSButton(checkboxWithTitle: String(localized: "Open at login", bundle: .sketto), target: nil, action: nil)
        // Never register a development preview as a persistent login item.
        let service = app.isPreview ? nil : SMAppService.mainApp
        let wasEnabled = service?.status == .enabled
        login.isEnabled = service != nil
        login.state = wasEnabled ? .on : .off
        view.put(login, 0, 27, 380, 25)
        let line = NSBox()
        line.boxType = .separator
        view.put(line, 0, 63, 380, 1)

        func choice(_ title: String, _ values: [String], _ index: Int, _ y: CGFloat) -> NSPopUpButton {
            view.put(label(title, size: 13), 2, y + 5, 174, 24)
            let button = NSPopUpButton()
            button.setAccessibilityLabel(title)
            button.addItems(withTitles: values)
            button.selectItem(at: index)
            return view.put(button, 180, y, 200, 30)
        }
        let spaces = [String(localized: "All Spaces", bundle: .sketto), String(localized: "Current Space", bundle: .sketto)]
        let single = choice(String(localized: "Press shortcut once", bundle: .sketto), spaces, defaults.bool(forKey: "pinSingleCurrentSpace") ? 1 : 0, 76)
        let double = choice(String(localized: "Press shortcut twice", bundle: .sketto), spaces, defaults.bool(forKey: "pinDoubleAllSpaces") ? 0 : 1, 115)
        let click = choice(String(localized: "Double-click an image", bundle: .sketto),
                           [String(localized: "Close", bundle: .sketto), String(localized: "Edit", bundle: .sketto)],
                           defaults.bool(forKey: "pinDoubleClickEdits") ? 1 : 0, 154)
        let values = [0.3, 0.5, 0.7, 1.0]
        let opacity = choice(String(localized: "Opacity while dragging", bundle: .sketto),
                             values.map { $0.formatted(.percent) }, values.firstIndex(of: defaults.double(forKey: "pinDragOpacity")) ?? 2, 193)
        sheet.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            defaults.set(dock.state == .off, forKey: "alwaysShowInDock")
            defaults.set(single.indexOfSelectedItem == 1, forKey: "pinSingleCurrentSpace")
            defaults.set(double.indexOfSelectedItem == 0, forKey: "pinDoubleAllSpaces")
            defaults.set(click.indexOfSelectedItem == 1, forKey: "pinDoubleClickEdits")
            defaults.set(values[opacity.indexOfSelectedItem], forKey: "pinDragOpacity")
            app.updateDock()
            guard let service, (login.state == .on) != wasEnabled else { return }
            do {
                if login.state == .off { try service.unregister() }
                else {
                    if service.status != .requiresApproval { try service.register() }
                    if service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
                }
            } catch { showError(error, window: window) }
        }
    }
}
