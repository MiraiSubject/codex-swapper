import AppKit
import Foundation
import SwiftUI

enum AccountProfile: String, CaseIterable, Identifiable {
    case personal
    case work

    var id: String { rawValue }

    var title: String {
        switch self {
        case .personal:
            return "Personal"
        case .work:
            return "Work"
        }
    }
}

struct ManagedFile {
    let codexName: String
    let snapshotName: String
    let requiredForSwitch: Bool
}

enum SwapError: LocalizedError {
    case missingCodexDirectory(URL)
    case missingRequiredFile(URL)
    case missingProfileSnapshot(AccountProfile)
    case fileOperationFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingCodexDirectory(let url):
            return "Codex directory is missing at \(url.path)."
        case .missingRequiredFile(let url):
            return "Required file is missing: \(url.lastPathComponent)."
        case .missingProfileSnapshot(let profile):
            return "No saved snapshot found for \(profile.title). Save current session first."
        case .fileOperationFailed(let message):
            return message
        }
    }
}

final class ProfileStore {
    private let fileManager = FileManager.default
    private let codexHome: URL
    private let supportDir: URL
    private let backupProfileName = "_last-known"

    private let managedFiles: [ManagedFile] = [
        ManagedFile(codexName: "auth.json", snapshotName: "auth.json", requiredForSwitch: true),
        ManagedFile(codexName: ".codex-global-state.json", snapshotName: "global-state.json", requiredForSwitch: false)
    ]

    init() {
        codexHome = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".codex", isDirectory: true)
        let appSupportBase = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        supportDir = appSupportBase.appendingPathComponent("CodexSwapMenubar", isDirectory: true)
    }

    func ensureDirectories() throws {
        guard fileManager.fileExists(atPath: codexHome.path) else {
            throw SwapError.missingCodexDirectory(codexHome)
        }
        try fileManager.createDirectory(at: supportDir, withIntermediateDirectories: true)
    }

    func snapshotExists(_ profile: AccountProfile) -> Bool {
        let requiredSnapshot = snapshotURL(profileFolder: profile.rawValue, snapshotName: "auth.json")
        return fileManager.fileExists(atPath: requiredSnapshot.path)
    }

    func snapshotModifiedDate(_ profile: AccountProfile) -> Date? {
        let url = snapshotURL(profileFolder: profile.rawValue, snapshotName: "auth.json")
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path) else {
            return nil
        }
        return attributes[.modificationDate] as? Date
    }

    func saveCurrentSession(as profile: AccountProfile) throws {
        try ensureDirectories()
        let profileDir = supportDir.appendingPathComponent("profiles/\(profile.rawValue)", isDirectory: true)
        try fileManager.createDirectory(at: profileDir, withIntermediateDirectories: true)

        for managed in managedFiles {
            let source = codexHome.appendingPathComponent(managed.codexName)
            let destination = snapshotURL(profileFolder: profile.rawValue, snapshotName: managed.snapshotName)

            if managed.requiredForSwitch && !fileManager.fileExists(atPath: source.path) {
                throw SwapError.missingRequiredFile(source)
            }

            guard fileManager.fileExists(atPath: source.path) else {
                continue
            }

            try replaceItem(at: destination, withCopyOf: source)
        }
    }

    func activate(profile: AccountProfile, restartCodex: Bool) throws {
        try ensureDirectories()

        guard snapshotExists(profile) else {
            throw SwapError.missingProfileSnapshot(profile)
        }

        try backupCurrentSession()

        for managed in managedFiles {
            let sourceSnapshot = snapshotURL(profileFolder: profile.rawValue, snapshotName: managed.snapshotName)
            let destination = codexHome.appendingPathComponent(managed.codexName)

            if managed.requiredForSwitch && !fileManager.fileExists(atPath: sourceSnapshot.path) {
                throw SwapError.missingRequiredFile(sourceSnapshot)
            }

            guard fileManager.fileExists(atPath: sourceSnapshot.path) else {
                continue
            }

            try replaceItem(at: destination, withCopyOf: sourceSnapshot)
        }

        if restartCodex {
            try restartCodexApplication()
        }
    }

    func detectCurrentProfile() -> AccountProfile? {
        let currentAuthURL = codexHome.appendingPathComponent("auth.json")
        guard let currentAuthData = try? Data(contentsOf: currentAuthURL) else {
            return nil
        }

        for profile in AccountProfile.allCases {
            let profileAuthURL = snapshotURL(profileFolder: profile.rawValue, snapshotName: "auth.json")
            guard let profileData = try? Data(contentsOf: profileAuthURL) else {
                continue
            }
            if profileData == currentAuthData {
                return profile
            }
        }

        return nil
    }

    private func backupCurrentSession() throws {
        let backupDir = supportDir.appendingPathComponent("profiles/\(backupProfileName)", isDirectory: true)
        try fileManager.createDirectory(at: backupDir, withIntermediateDirectories: true)

        for managed in managedFiles {
            let source = codexHome.appendingPathComponent(managed.codexName)
            let destination = snapshotURL(profileFolder: backupProfileName, snapshotName: managed.snapshotName)

            guard fileManager.fileExists(atPath: source.path) else {
                continue
            }

            try replaceItem(at: destination, withCopyOf: source)
        }
    }

    private func replaceItem(at destination: URL, withCopyOf source: URL) throws {
        do {
            if fileManager.fileExists(atPath: destination.path) {
                try fileManager.removeItem(at: destination)
            }
            try fileManager.copyItem(at: source, to: destination)
        } catch {
            throw SwapError.fileOperationFailed("Failed to copy \(source.lastPathComponent) to \(destination.path): \(error.localizedDescription)")
        }
    }

    private func snapshotURL(profileFolder: String, snapshotName: String) -> URL {
        supportDir.appendingPathComponent("profiles/\(profileFolder)/\(snapshotName)")
    }

    private func restartCodexApplication() throws {
        let bundleIdentifier = "com.openai.codex"

        // Skip graceful quit to avoid "Are you sure you want to quit?" prompts blocking restart.
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier) {
            _ = app.forceTerminate()
        }

        let killall = Process()
        killall.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        killall.arguments = ["Codex"]
        if (try? killall.run()) != nil {
            killall.waitUntilExit()
        }

        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            let remaining = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
            if remaining.isEmpty {
                break
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }

        if !NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).isEmpty {
            throw SwapError.fileOperationFailed("Codex is still running, likely due to a quit confirmation dialog. Close Codex once, then retry.")
        }

        Thread.sleep(forTimeInterval: 0.5)

        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        launcher.arguments = ["-a", "Codex"]
        try launcher.run()
        launcher.waitUntilExit()

        if launcher.terminationStatus != 0 {
            let fallbackLauncher = Process()
            fallbackLauncher.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            fallbackLauncher.arguments = ["-b", bundleIdentifier]
            try fallbackLauncher.run()
            fallbackLauncher.waitUntilExit()

            if fallbackLauncher.terminationStatus != 0 {
                throw SwapError.fileOperationFailed("Codex closed but could not be reopened automatically. Launch Codex manually once and try again.")
            }
        }
    }
}

@MainActor
final class SwapController: ObservableObject {
    @Published var activeProfile: AccountProfile?
    @Published var statusMessage: String = "Ready."

    private let store = ProfileStore()
    private let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    init() {
        refresh()
    }

    func refresh() {
        activeProfile = store.detectCurrentProfile()
    }

    func saveCurrent(as profile: AccountProfile) {
        do {
            try store.saveCurrentSession(as: profile)
            refresh()
            statusMessage = "Saved current session as \(profile.title)."
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func activate(_ profile: AccountProfile, restartCodex: Bool) {
        do {
            try store.activate(profile: profile, restartCodex: restartCodex)
            refresh()
            if restartCodex {
                statusMessage = "Switched to \(profile.title) and restarted Codex."
            } else {
                statusMessage = "Switched to \(profile.title). Restart Codex manually to apply changes."
            }
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func snapshotDescription(for profile: AccountProfile) -> String {
        guard store.snapshotExists(profile) else {
            return "No snapshot saved"
        }

        guard let modified = store.snapshotModifiedDate(profile) else {
            return "Snapshot saved"
        }

        return "Saved \(formatter.string(from: modified))"
    }

    func hasSnapshot(_ profile: AccountProfile) -> Bool {
        store.snapshotExists(profile)
    }

    func openCodexFolder() {
        let codexDir = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".codex", isDirectory: true)
        NSWorkspace.shared.activateFileViewerSelecting([codexDir])
    }
}

struct MenuPanelView: View {
    @StateObject private var controller = SwapController()
    @AppStorage("restartAfterSwitch") private var restartAfterSwitch: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                Text("Codex Swapper")
                    .font(.footnote)
            }
            
            profileSection(.personal)
            profileSection(.work)
            
            Divider()
            HStack(spacing: 8) {
                Toggle("Restart Codex after swap", isOn: $restartAfterSwitch)
                Spacer()
                
                Button("~/.codex", systemImage: "folder") {
                    controller.openCodexFolder()
                }
            }
            
            Divider()

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
        }
        .padding(14)
        .frame(width: 340)
    }

    @ViewBuilder
    private func profileSection(_ profile: AccountProfile) -> some View {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    if controller.activeProfile == profile {
                        Image(systemName: "checkmark")
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                    } else {
                        Image(systemName: "checkmark")
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2).hidden()
                    }
                    
                    Button {
                        controller.saveCurrent(as: profile)
                    } label: {
                        Image(systemName: "arrow.down.circle")
                    }
                    VStack (alignment: .leading) {
                        Text(profile.title)
                            .font(.subheadline.weight(.semibold))
                        
                        Text(controller.snapshotDescription(for: profile))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    
                    Spacer()
                    
                    Button(controller.activeProfile == profile ? "Activated" : "Activate") {
                        controller.activate(profile, restartCodex: restartAfterSwitch)
                    }
                    .disabled(!controller.hasSnapshot(profile) || controller.activeProfile == profile)
                }
            }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }
}

@main
struct CodexSwapMenubarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("Codex Swap", systemImage: "arrow.left.arrow.right.circle") {
            MenuPanelView()
        }
        .menuBarExtraStyle(.window)
    }
}
