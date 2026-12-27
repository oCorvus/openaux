import AppKit
import UniformTypeIdentifiers

/// Asks for ParametricEQ.txt files and reads them.
enum ProfileImport {
    /// `done` gets the profiles that could be read, and what was wrong with the first one that couldn't.
    static func choose(over window: NSWindow?, done: @escaping ([EQProfile], Error?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        panel.allowsMultipleSelection = true
        panel.message = L("Import a ParametricEQ.txt file, the format of Equalizer APO.")
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK else { return }
            var profiles: [EQProfile] = [], problem: Error?
            for url in panel.urls {
                do { profiles.append(try EQProfile(contentsOf: url)) } catch { problem = problem ?? error }
            }
            done(profiles, problem)
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: finish) } else {
            NSApp.activate(ignoringOtherApps: true)
            panel.begin(completionHandler: finish)
        }
    }

    /// From the menu, which closes when the file window opens: uses the new profile right away.
    static func chooseAndUse(uid: String, name: String) {
        choose(over: nil) { profiles, problem in
            var problem = problem
            if !profiles.isEmpty {
                do { try DeviceEffects.shared.add(profiles, uid: uid, name: name, use: true) } catch { problem = problem ?? error }
            }
            guard let problem else { return }
            let alert = NSAlert()
            alert.messageText = L("Couldn't import the EQ profile.")
            alert.informativeText = problem.localizedDescription
            alert.runModal()
        }
    }
}
