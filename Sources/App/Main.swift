// GPL-3.0-or-later.
import SwiftUI

final class Delegate:NSObject,NSApplicationDelegate {
    static let studio=Studio()
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {!Self.studio.busy}
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        guard Self.studio.busy else {return .terminateNow}
        let a=NSAlert();a.messageText="StickBoot is still working"
        a.informativeText="Stop the current job first, so no stick is left half-written without you knowing."
        a.runModal();return .terminateCancel
    }
    func application(_ application:NSApplication,open urls:[URL]) {if let u=urls.first {Self.studio.open(u)}}
}
@main struct StickBootApp:App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    @ObservedObject private var studio=Delegate.studio
    var body:some Scene {
        Window("StickBoot",id:"main") {Root(studio:studio)}
            .windowResizability(.contentMinSize)
            .defaultSize(width:600,height:720)
            .commands {
                CommandGroup(replacing:.newItem) {
                    Button("Open Image…",action:studio.browse).keyboardShortcut("o").disabled(studio.busy)
                }
                CommandGroup(replacing:.help) {
                    Button("Save Log…") {
                        let p=NSSavePanel();p.nameFieldStringValue="StickBoot log.txt"
                        if p.runModal() == .OK,let u=p.url {try? studio.log.write(to:u,atomically:true,encoding:.utf8)}
                    }
                    Button("Licences and Credits") {NSWorkspace.shared.open(resources.appendingPathComponent("Credits.txt"))}
                }
            }
    }
}
