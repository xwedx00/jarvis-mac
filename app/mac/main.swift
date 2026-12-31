import AppKit

Tool.runIfAsked()

MainActor.assumeIsolated {
    let application = NSApplication.shared
    // The application holds it weakly; `run` never returns, so it lives here.
    let delegate = App()
    application.delegate = delegate
    application.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { application.run() }
}
