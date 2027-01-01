import AppKit
import GhosttyKit
import Testing
@testable import Ghostty

@MainActor
@Suite(.serialized)
struct LocalSelectionModeTests {
    @Test func capturedMouseCanSelectAndCopyWithoutChangingOtherTabs() async throws {
        let url = "https://example.com/path?q=swift"
        let code = "let value = 42"
        let config = try TemporaryConfig("""
            window-padding-x = 0
            window-padding-y = 0
            keybind = super+shift+y=toggle_local_selection_mode
            copy-on-select = false
            clipboard-write = deny
            mouse-shift-capture = never
            """)
        let app = try #require((NSApp.delegate as? AppDelegate)?.ghostty)
        let mouseLog = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: mouseLog) }
        func reports() -> String { (try? String(contentsOf: mouseLog, encoding: .utf8)) ?? "" }
        let setup = """
            stty raw -echo; printf "\\033[?1049h\\033[?1002h\\033[?1006h\\033[>1s\\033[H%s\\r\\n%s" "\(url)" "\(code)"
            """
        var base = Ghostty.SurfaceConfiguration()
        base.command = "/bin/sh -c '\(setup); exec /bin/cat > \"\(mouseLog.path)\"'"
        let tab = BaseTerminalController(app, baseConfig: base)
        base.command = "/bin/sh -c '\(setup); exec sleep 30'"
        let otherTab = BaseTerminalController(app, baseConfig: base)
        let view = try #require(tab.surfaceTree.first)
        let otherView = try #require(otherTab.surfaceTree.first)
        let model = try #require(view.surfaceModel)
        let otherModel = try #require(otherView.surfaceModel)
        let surface = try #require(view.surface)
        ghostty_surface_update_config(surface, try #require(config.config))
        ghostty_surface_set_content_scale(surface, 1, 1)
        ghostty_surface_set_size(surface, 800, 600)
        try await waitUntil {
            model.mouseCaptured && otherModel.mouseCaptured && view.cachedVisibleContents.get().contains(code)
        }

        let size = ghostty_surface_size(surface)
        let cellWidth = Double(size.cell_width_px)
        let cellHeight = Double(size.cell_height_px)
        func drag(
            mods: ghostty_input_mods_e = GHOSTTY_MODS_NONE,
            fromRow: Double = 0.5,
            toRow: Double = 1.5
        ) {
            ghostty_surface_mouse_pos(surface, 0, cellHeight * fromRow, mods)
            _ = ghostty_surface_mouse_button(surface, GHOSTTY_MOUSE_PRESS, GHOSTTY_MOUSE_LEFT, mods)
            ghostty_surface_mouse_pos(surface, cellWidth * (Double(code.count) + 1), cellHeight * toRow, mods)
            _ = ghostty_surface_mouse_button(surface, GHOSTTY_MOUSE_RELEASE, GHOSTTY_MOUSE_LEFT, mods)
        }

        let copyItem = NSMenuItem(title: "Copy", action: #selector(Ghostty.SurfaceView.copy(_:)), keyEquivalent: "")
        drag()
        #expect(!ghostty_surface_has_selection(surface))
        #expect(!view.validateMenuItem(copyItem))
        try await waitUntil { reports().contains("\u{001B}[<0;") && reports().hasSuffix("m") }
        let beforeLocalDrag = reports()

        model.sendKeyEvent(.init(key: .y, mods: [.super, .shift], unshiftedCodepoint: 121))
        let item = NSMenuItem(title: "Local Selection Mode", action: #selector(BaseTerminalController.toggleLocalSelectionMode(_:)), keyEquivalent: "")
        #expect(tab.validateMenuItem(item))
        #expect(item.state == .on)
        #expect(!model.mouseCaptured)
        #expect(otherTab.validateMenuItem(item))
        #expect(item.state == .off)
        #expect(otherModel.mouseCaptured)

        let board = NSPasteboard.general
        let restore = preserveContents(of: board)
        defer { restore() }
        drag()
        ghostty_surface_mouse_scroll(surface, 0, 1, 0)
        try await waitUntil { reports().contains("\u{001B}[<64;") }
        #expect(reports().hasPrefix(beforeLocalDrag + "\u{001B}[<64;"))
        #expect(view.validateMenuItem(copyItem))
        view.copy(copyItem)
        #expect(board.string(forType: .string) == "\(url)\n\(code)")

        board.clearContents()
        model.sendKeyEvent(.init(key: .c, mods: .super, unshiftedCodepoint: 99))
        #expect(board.string(forType: .string) == "\(url)\n\(code)")

        tab.toggleLocalSelectionMode(nil)
        #expect(model.mouseCaptured)
        drag()
        #expect(!ghostty_surface_has_selection(surface))

        // Shift-drag still selects locally when the application requests Shift capture.
        board.clearContents()
        drag(mods: GHOSTTY_MODS_SHIFT)
        #expect(view.validateMenuItem(copyItem))
        view.copy(copyItem)
        #expect(board.string(forType: .string) == "\(url)\n\(code)")

        // A selection of unprinted cells still enables Copy without accessible text.
        drag()
        drag(mods: GHOSTTY_MODS_SHIFT, fromRow: 3.5, toRow: 3.5)
        #expect(ghostty_surface_has_selection(surface))
        #expect(view.accessibilitySelectedText() == nil)
        #expect(view.validateMenuItem(copyItem))
    }

    @Test func osc52PublishesUTF8OnlyWhenPermitted() async throws {
        let text = "https://example.com/λ\nlet value = 42"
        let payload = Data(text.utf8).base64EncodedString()
        let board = NSPasteboard.general
        let restore = preserveContents(of: board)
        defer { restore() }
        let app = try #require((NSApp.delegate as? AppDelegate)?.ghostty)
        let handle = try #require(app.app)
        for policy in ["deny", "ask", "allow"] {
            board.clearContents()
            board.setString("unchanged", forType: .string)
            let config = try TemporaryConfig("clipboard-write = \(policy)")
            var base = Ghostty.SurfaceConfiguration()
            base.command = """
                /bin/sh -c 'printf waiting; read -r start; printf "\\033]52;c;%s\\007ready" "\(payload)"; exec sleep 30'
                """
            let view = Ghostty.SurfaceView(handle, baseConfig: base)
            let surface = try #require(view.surface)
            ghostty_surface_update_config(surface, try #require(config.config))
            ghostty_surface_set_size(surface, 800, 600)
            try await waitUntil { view.cachedVisibleContents.get().contains("waiting") }
            try #require(view.surfaceModel).sendKeyEvent(.init(key: .enter))
            try await waitUntil { view.cachedVisibleContents.get().contains("ready") }
            // Drain output messages in order, including any clipboard request.
            app.appTick()
            if policy == "ask" {
                #expect(view.pendingClipboardConfirmation?.contents == text)
            } else {
                #expect(view.pendingClipboardConfirmation == nil)
            }
            #expect(board.string(forType: .string) == (policy == "allow" ? text : "unchanged"))
        }
    }

    private func waitUntil(_ predicate: () -> Bool) async throws {
        for _ in 0..<60 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        try #require(predicate())
    }

    private func preserveContents(of board: NSPasteboard) -> () -> Void {
        let snapshot = (board.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
        return {
            board.clearContents()
            if !snapshot.isEmpty { board.writeObjects(snapshot) }
        }
    }
}
