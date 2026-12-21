import AppKit

@MainActor
enum PinSettings {
    static func present(on window: NSWindow) {
        let defaults = UserDefaults.standard
        let sheet = NSAlert()
        sheet.messageText = String(localized: "Pin Settings", bundle: .sketto)
        sheet.addButton(withTitle: String(localized: "OK", bundle: .sketto))
        sheet.addButton(withTitle: String(localized: "Cancel", bundle: .sketto))
        let view = FlippedView(frame: CGRect(x: 0, y: 0, width: 380, height: 159))
        sheet.accessoryView = view

        func choice(_ title: String, _ values: [String], _ index: Int, _ y: CGFloat) -> NSPopUpButton {
            view.put(label(title, size: 13), 2, y + 5, 174, 24)
            let button = NSPopUpButton()
            button.setAccessibilityLabel(title)
            button.addItems(withTitles: values)
            button.selectItem(at: index)
            return view.put(button, 180, y, 200, 30)
        }
        let spaces = [String(localized: "All Spaces", bundle: .sketto), String(localized: "Current Space", bundle: .sketto)]
        let single = choice(String(localized: "Press shortcut once", bundle: .sketto), spaces, defaults.bool(forKey: "pinSingleCurrentSpace") ? 1 : 0, 0)
        let double = choice(String(localized: "Press shortcut twice", bundle: .sketto), spaces, defaults.bool(forKey: "pinDoubleAllSpaces") ? 0 : 1, 39)
        let click = choice(String(localized: "Double-click an image", bundle: .sketto),
                           [String(localized: "Close", bundle: .sketto), String(localized: "Edit", bundle: .sketto)],
                           defaults.bool(forKey: "pinDoubleClickEdits") ? 1 : 0, 78)
        let values = [0.3, 0.5, 0.7, 1.0]
        let opacity = choice(String(localized: "Opacity while dragging", bundle: .sketto),
                             values.map { $0.formatted(.percent) }, values.firstIndex(of: defaults.double(forKey: "pinDragOpacity")) ?? 2, 117)
        sheet.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            defaults.set(single.indexOfSelectedItem == 1, forKey: "pinSingleCurrentSpace")
            defaults.set(double.indexOfSelectedItem == 0, forKey: "pinDoubleAllSpaces")
            defaults.set(click.indexOfSelectedItem == 1, forKey: "pinDoubleClickEdits")
            defaults.set(values[opacity.indexOfSelectedItem], forKey: "pinDragOpacity")
        }
    }
}
