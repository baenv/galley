import AppKit

// Fonts and the first notes lie in the app; run from the project, they lie beside it.
let inside = Bundle.main.resourceURL.map { $0.appendingPathComponent("fonts") }
let fonts = inside.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } ?? URL(fileURLWithPath: "fonts")
Type.folder = fonts
Face.load(fonts)
let app = NSApplication.shared
app.setActivationPolicy(.regular)
guard let galley = App(fonts: fonts, first: fonts.deletingLastPathComponent().appendingPathComponent(inside != nil && fonts == inside ? "first" : "app/first")) else {
    let q = NSAlert()
    q.messageText = "Galley cannot find its fonts"
    q.informativeText = "Install it again with install.sh."
    q.runModal()
    exit(1)
}
app.delegate = galley
app.run()
