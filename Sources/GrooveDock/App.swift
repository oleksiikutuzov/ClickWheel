import SwiftUI
import AppKit
import UserNotifications

struct Job: Identifiable {
    let id = UUID()
    let source: URL
    var state = "Waiting"
    var progress: Double?
    var status = ""
    var detail = ""
    var output: URL?
    var convertedFiles = [URL]()
    var label: String { source.isFileURL ? source.lastPathComponent : Gamdl.label(for: source) }
}
@MainActor final class QueueModel: ObservableObject {
    @Published var jobs = [Job]()
    @Published var running = false
    @Published var message = ""
    @Published var infoBanner = ""
    @Published var urlInput = ""
    @Published var gamdlAuthenticated = Gamdl.isAuthenticated()
    @Published var ipodVolume: URL?
    @Published var pushToIPod: Bool { didSet { UserDefaults.standard.set(pushToIPod, forKey: "pushToIPod") } }
    @Published var overwrite: Bool { didSet { UserDefaults.standard.set(overwrite, forKey: "overwrite") } }
    @Published var preset: Preset { didSet { UserDefaults.standard.set(preset.rawValue, forKey: "preset") } }
    @Published var output: URL { didSet { UserDefaults.standard.set(output.path, forKey: "output") } }
    @Published var notifications: Bool { didSet { UserDefaults.standard.set(notifications, forKey: "notifications") } }
    private var runner: CommandRunner?
    private var stopping = false
    private var observers = [NSObjectProtocol]()
    init() {
        preset = Preset(rawValue: UserDefaults.standard.string(forKey: "preset") ?? "") ?? .ipod
        output = URL(fileURLWithPath: UserDefaults.standard.string(forKey: "output") ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Music/GrooveDock").path)
        notifications = UserDefaults.standard.bool(forKey: "notifications")
        pushToIPod = UserDefaults.standard.bool(forKey: "pushToIPod")
        overwrite = UserDefaults.standard.bool(forKey: "overwrite")
        refreshIPod()
        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.gamdlAuthenticated = Gamdl.isAuthenticated(); self?.refreshIPod() }
        })
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshIPod() }
            })
        }
    }
    func refreshIPod() {
        if let current = ipodVolume, FileManager.default.fileExists(atPath: current.path), IPod.isIPodVolume(current) { return }
        ipodVolume = IPod.connectedVolumes().first
    }
    func chooseIPod() {
        let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true
        panel.directoryURL = URL(fileURLWithPath: "/Volumes")
        panel.message = "Select your mounted iPod volume"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if IPod.isIPodVolume(url) {
            ipodVolume = url; message = ""; return
        }
        let alert = NSAlert()
        alert.messageText = "Initialize \(url.lastPathComponent) as a stock iPod?"
        alert.informativeText = "No iPod_Control folder was found on '\(url.lastPathComponent)'. GrooveDock can create iPod_Control/Music and a stock 4th-gen compatible iTunesDB."
        alert.addButton(withTitle: "Initialize iPod")
        alert.addButton(withTitle: "Cancel")
        if alert.runModal() == .alertFirstButtonReturn {
            do {
                _ = try IPod.push(files: [], to: url, initializeIfNeeded: true)
                ipodVolume = url; message = ""
            } catch { message = error.localizedDescription }
        }
    }
    func ejectIPod() {
        guard let vol = ipodVolume else { return }
        do {
            try NSWorkspace.shared.unmountAndEjectDevice(at: vol)
            ipodVolume = nil
            infoBanner = "Safely ejected \(vol.lastPathComponent)."
        } catch { message = error.localizedDescription }
    }
    func pushExistingFilesToIPod() {
        guard !running else { return }
        guard let vol = ipodVolume else { message = "Connect or select your iPod first."; return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        if FileManager.default.fileExists(atPath: output.path) { panel.directoryURL = output }
        panel.message = "Choose already-downloaded audio files or folders to push to \(vol.lastPathComponent)"
        guard panel.runModal() == .OK else { return }
        let selected = expandAudioURLs(panel.urls)
        guard !selected.isEmpty else { message = "No supported audio files found in selection."; return }
        pushURLsToIPod(selected, volume: vol)
    }
    func pushCompletedToIPod() {
        guard !running else { return }
        guard let vol = ipodVolume else { message = "Connect or select your iPod first."; return }
        let files = jobs.filter { $0.state == "Completed" }.flatMap(\.convertedFiles).filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !files.isEmpty else { message = "No completed tracks available to push."; return }
        pushURLsToIPod(files, volume: vol)
    }
    private func pushURLsToIPod(_ files: [URL], volume vol: URL) {
        guard let ffmpeg = Conversion.discover("ffmpeg"), let probe = Conversion.discover("ffprobe") else {
            message = "FFmpeg and ffprobe are required. Install FFmpeg with Homebrew, then try again."; return
        }
        let allowOverwrite = overwrite
        running = true; stopping = false; message = ""; infoBanner = "Preparing \(files.count) track\(files.count == 1 ? "" : "s") for \(vol.lastPathComponent)…"
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("groovedock-ipod-\(UUID().uuidString)")
        Task {
            defer { try? FileManager.default.removeItem(at: tempDir) }
            do {
                try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
                var prepared = [(url: URL, info: MediaInfo)]()
                for (i, file) in files.enumerated() {
                    guard !stopping else { throw CancellationError() }
                    let worker = CommandRunner(); runner = worker
                    let res = try await worker.run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", file.path])
                    guard res.status == 0 else { throw failure(res.stderr) }
                    let info = try MediaInfo.parse(res.stdout)
                    if info.isIPodCompatible {
                        prepared.append((file, info))
                    } else {
                        infoBanner = "Converting \(i + 1)/\(files.count) to 16-bit / 44.1 kHz ALAC · \(file.lastPathComponent)"
                        let staged = tempDir.appendingPathComponent("\(i).m4a")
                        let conv = try await worker.run(ffmpeg, Conversion.arguments(source: file, output: staged, preset: .ipod, info: info, overwrite: true))
                        guard conv.status == 0 else { throw failure(conv.stderr) }
                        let reProbed = try await worker.run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", staged.path])
                        let convertedInfo = (reProbed.status == 0 ? try? MediaInfo.parse(reProbed.stdout) : nil) ?? info
                        prepared.append((staged, convertedInfo))
                    }
                }
                let result = try await syncTracksToIPod(prepared, volume: vol, overwrite: allowOverwrite) { done, total, title in
                    Task { @MainActor in self.infoBanner = "Pushing to \(vol.lastPathComponent) (\(done)/\(total)) · \(title)" }
                }
                infoBanner = formatIPodSummary(volumeName: vol.lastPathComponent, result: result)
            } catch {
                infoBanner = stopping ? "iPod transfer cancelled." : ""
                if !stopping { message = error.localizedDescription }
            }
            runner = nil; running = false
        }
    }
    private func formatIPodSummary(volumeName: String, result: IPodSyncResult) -> String {
        var parts = ["\(result.added) added"]
        if result.overwritten > 0 { parts.append("\(result.overwritten) overwritten") }
        if result.skipped > 0 { parts.append("\(result.skipped) already on iPod") }
        return "\(volumeName): \(parts.joined(separator: ", ")) (\(result.totalTracks) total)."
    }
    private nonisolated func syncTracksToIPod(
        _ items: [(url: URL, info: MediaInfo)],
        volume: URL,
        overwrite: Bool,
        progress: @escaping @Sendable (Int, Int, String) -> Void
    ) async throws -> IPodSyncResult {
        try await Task.detached(priority: .userInitiated) {
            try IPod.push(files: items, to: volume, overwrite: overwrite, progress: progress)
        }.value
    }
    private func expandAudioURLs(_ urls: [URL]) -> [URL] {
        var result = [URL]()
        for url in urls {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                for child in Gamdl.downloadedFiles(in: url) where !result.contains(child) { result.append(child) }
            } else if !result.contains(url) {
                result.append(url)
            }
        }
        return result
    }
    func addFiles() {
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = true; panel.canChooseDirectories = true
        panel.message = "Choose local DRM-free audio files or folders"
        if panel.runModal() == .OK {
            for url in expandAudioURLs(panel.urls) where !jobs.contains(where: { $0.source == url && $0.state == "Waiting" }) {
                jobs.append(Job(source: url))
            }
        }
    }
    func addURL() {
        do {
            for url in try Gamdl.parseURLs(urlInput) where !jobs.contains(where: { $0.source == url && $0.state == "Waiting" }) {
                jobs.append(Job(source: url))
            }
            urlInput = ""; message = ""
        } catch { message = error.localizedDescription }
    }
    func signInGamdl(again: Bool = false) {
        guard let gamdl = Gamdl.discover() else { message = "Gamdl is not installed. Install it with 'pipx install gamdl'."; return }
        do { NSWorkspace.shared.open(try Gamdl.authScript(executable: gamdl, signInAgain: again)); message = "" }
        catch { message = error.localizedDescription }
    }
    func logoutGamdl() {
        guard let gamdl = Gamdl.discover() else { return }
        Task {
            _ = try? await CommandRunner().run(gamdl, ["auth", "--logout"])
            gamdlAuthenticated = Gamdl.isAuthenticated()
        }
    }
    func chooseOutput() {
        let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { output = url }
    }
    func cancel() { stopping = true; runner?.cancel() }
    func retry() {
        for i in jobs.indices where ["Failed", "Cancelled"].contains(jobs[i].state) {
            jobs[i].state = "Waiting"; jobs[i].progress = nil; jobs[i].status = ""; jobs[i].detail = ""
        }
    }
    func start() {
        guard !running else { return }
        guard let ffmpeg = Conversion.discover("ffmpeg"), let probe = Conversion.discover("ffprobe") else { message = "FFmpeg and ffprobe are required. Install FFmpeg with Homebrew, then try again."; return }
        let needsGamdl = jobs.contains { $0.state == "Waiting" && !$0.source.isFileURL }
        let gamdl = needsGamdl ? Gamdl.discover() : nil
        if needsGamdl && gamdl == nil { message = "Gamdl is required for Apple Music URLs. Install it with 'pipx install gamdl', then try again."; return }
        let targetIPod = pushToIPod ? ipodVolume : nil
        if pushToIPod && targetIPod == nil { message = "Connect your iPod or turn off 'Push to iPod' before starting."; return }
        running = true; stopping = false; message = ""; infoBanner = ""
        let chosenPreset = preset, root = output, allowOverwrite = overwrite
        Task {
            while !stopping, let index = jobs.firstIndex(where: { $0.state == "Waiting" }) {
                var stagingDir: URL?
                var temporary: URL?
                do {
                    let sources: [URL]
                    if jobs[index].source.isFileURL {
                        sources = [jobs[index].source]
                    } else {
                        jobs[index].state = "Downloading"
                        jobs[index].progress = nil
                        jobs[index].status = "Starting Gamdl…"
                        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                        let stage = root.appendingPathComponent(".groovedock-gamdl-\(UUID().uuidString)")
                        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
                        stagingDir = stage
                        let tracker = GamdlProgressTracker()
                        let dl = CommandRunner(); runner = dl
                        let downloaded = try await dl.run(gamdl!, Gamdl.arguments(url: jobs[index].source, outputDir: stage, preset: chosenPreset, overwrite: allowOverwrite), environment: Gamdl.environment()) { chunk in
                            let snap = tracker.ingest(chunk)
                            Task { @MainActor in
                                if snap.authenticated { self.gamdlAuthenticated = true }
                                self.jobs[index].progress = snap.progress
                                if !snap.status.isEmpty { self.jobs[index].status = snap.status }
                            }
                        }
                        guard !stopping else { throw CancellationError() }
                        if downloaded.status != 0 {
                            gamdlAuthenticated = Gamdl.isAuthenticated()
                            throw NSError(domain: "GrooveDock", code: 2, userInfo: [NSLocalizedDescriptionKey: Gamdl.errorMessage(stdout: downloaded.stdout, stderr: downloaded.stderr)])
                        }
                        sources = Gamdl.downloadedFiles(in: stage)
                        guard !sources.isEmpty else { throw NSError(domain: "GrooveDock", code: 2, userInfo: [NSLocalizedDescriptionKey: "Gamdl finished without producing audio files."]) }
                    }
                    var outputs = [URL]()
                    var convertedInfos = [(url: URL, info: MediaInfo)]()
                    var reusedExisting = 0
                    for (offset, file) in sources.enumerated() {
                        jobs[index].state = "Inspecting"
                        jobs[index].status = sources.count > 1 ? "Inspecting \(offset + 1) of \(sources.count) · \(file.lastPathComponent)" : "Inspecting \(file.lastPathComponent)"
                        let worker = CommandRunner(); runner = worker
                        let inspected = try await worker.run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", file.path])
                        guard !stopping else { throw CancellationError() }
                        guard inspected.status == 0 else { throw failure(inspected.stderr) }
                        let info = try MediaInfo.parse(inspected.stdout)
                        let target = Conversion.destination(root: root, source: file, info: info)
                        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                        let targetExists = FileManager.default.fileExists(atPath: target.path)
                        if targetExists && !allowOverwrite {
                            reusedExisting += 1
                            outputs.append(target)
                            let existingProbe = try await worker.run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", target.path])
                            let existingInfo = (existingProbe.status == 0 ? try? MediaInfo.parse(existingProbe.stdout) : nil) ?? info
                            convertedInfos.append((target, existingInfo))
                            jobs[index].progress = Double(offset + 1) / Double(sources.count)
                            continue
                        }
                        let staging = target.deletingLastPathComponent().appendingPathComponent(".groovedock-\(UUID().uuidString).m4a"); temporary = staging
                        jobs[index].state = "Converting"
                        jobs[index].progress = Double(offset) / Double(sources.count)
                        jobs[index].status = sources.count > 1 ? "Converting \(offset + 1) of \(sources.count) · \(target.lastPathComponent)" : "Converting \(target.lastPathComponent)"
                        let total = Double(sources.count), base = Double(offset)
                        let result = try await worker.run(ffmpeg, Conversion.arguments(source: file, output: staging, preset: chosenPreset, info: info, overwrite: true)) { chunk in
                            Task { @MainActor in
                                for line in chunk.components(separatedBy: .newlines) where line.hasPrefix("out_time_us=") {
                                    if let microseconds = Double(line.dropFirst(12)), info.duration > 0 {
                                        self.jobs[index].progress = (base + min(0.99, microseconds / 1_000_000 / info.duration)) / total
                                    }
                                }
                            }
                        }
                        guard !stopping else { throw CancellationError() }
                        guard result.status == 0 else { throw failure(result.stderr) }
                        if FileManager.default.fileExists(atPath: target.path) {
                            _ = try FileManager.default.replaceItemAt(target, withItemAt: staging)
                        } else {
                            try FileManager.default.moveItem(at: staging, to: target)
                        }
                        temporary = nil; outputs.append(target)
                        let finalProbe = try await worker.run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", target.path])
                        let finalInfo = (finalProbe.status == 0 ? try? MediaInfo.parse(finalProbe.stdout) : nil) ?? info
                        convertedInfos.append((target, finalInfo))
                        jobs[index].progress = (base + 1) / total
                    }
                    jobs[index].convertedFiles = outputs
                    jobs[index].output = outputs.count == 1 ? outputs[0] : outputs.first?.deletingLastPathComponent()
                    if let vol = targetIPod {
                        jobs[index].state = "Syncing iPod"
                        let syncRes = try await syncTracksToIPod(convertedInfos, volume: vol, overwrite: allowOverwrite) { done, total, title in
                            Task { @MainActor in
                                self.jobs[index].progress = total > 0 ? Double(done) / Double(total) : nil
                                self.jobs[index].status = "Pushing to \(vol.lastPathComponent) (\(done)/\(total)) · \(title)"
                            }
                        }
                        jobs[index].status = formatIPodSummary(volumeName: vol.lastPathComponent, result: syncRes)
                    } else if reusedExisting == outputs.count {
                        jobs[index].status = "Already downloaded (enable 'Overwrite existing files' to replace)"
                    } else if reusedExisting > 0 {
                        jobs[index].status = "\(outputs.count - reusedExisting) converted, \(reusedExisting) already existed"
                    } else {
                        jobs[index].status = outputs.count > 1 ? "\(outputs.count) tracks ready" : ""
                    }
                    jobs[index].progress = 1
                    jobs[index].state = "Completed"
                } catch {
                    jobs[index].progress = nil
                    jobs[index].status = ""
                    jobs[index].state = stopping ? "Cancelled" : "Failed"
                    jobs[index].detail = stopping ? "Cancelled. Existing files were preserved." : error.localizedDescription
                }
                if let temporary { try? FileManager.default.removeItem(at: temporary) }
                if let stagingDir { try? FileManager.default.removeItem(at: stagingDir) }
            }
            runner = nil; running = false
            if notifications && !stopping {
                let content = UNMutableNotificationContent(); content.title = "GrooveDock queue finished"
                content.body = "\(jobs.filter { $0.state == "Completed" }.count) completed · \(jobs.filter { $0.state == "Failed" }.count) failed"
                try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
            }
        }
    }
    private func failure(_ text: String) -> NSError {
        NSError(domain: "GrooveDock", code: 1, userInfo: [NSLocalizedDescriptionKey: text.isEmpty ? "The audio tool exited unsuccessfully. Check that the input is readable, unprotected audio." : text + "\nUse a readable DRM-free source file; GrooveDock cannot unlock protected audio."])
    }
    func enableNotifications() {
        Task {
            do { notifications = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
            catch { message = error.localizedDescription }
        }
    }
}
struct ContentView: View {
    @StateObject private var model = QueueModel()
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "waveform.circle.fill").font(.system(size: 42)).foregroundStyle(.tint)
                VStack(alignment: .leading) { Text("GrooveDock").font(.largeTitle.bold()); Text("Apple Music & local audio, ready to go.").foregroundStyle(.secondary) }
                Spacer()
                if model.gamdlAuthenticated {
                    Menu {
                        Button("Sign In Again…") { model.signInGamdl(again: true) }
                        Button("Log Out", role: .destructive, action: model.logoutGamdl)
                    } label: {
                        Label("Gamdl Signed In", systemImage: "checkmark.circle.fill")
                    }.disabled(model.running)
                } else {
                    Button("Gamdl Sign In…", systemImage: "person.badge.key") { model.signInGamdl() }.disabled(model.running)
                }
                Button("Add Audio…", systemImage: "plus", action: model.addFiles).keyboardShortcut("o")
            }
            HStack {
                TextField("Paste Apple Music URL…", text: $model.urlInput).textFieldStyle(.roundedBorder).onSubmit(model.addURL)
                Button("Add URL", action: model.addURL).disabled(model.urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 12) {
                    Picker("Format", selection: $model.preset) { ForEach(Preset.allCases) { Text($0.rawValue).tag($0) } }.disabled(model.running)
                    if model.preset == .ipod { Text("ALAC · 16-bit · 44.1 kHz · Stereo").font(.caption).foregroundStyle(.secondary) }
                    HStack { Text("Output"); Text(model.output.path).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary); Spacer(); Button("Choose…", action: model.chooseOutput).disabled(model.running) }
                    HStack {
                        if let vol = model.ipodVolume {
                            Toggle("Push to iPod (\(vol.lastPathComponent))", isOn: $model.pushToIPod).disabled(model.running)
                            Spacer()
                            Button("Push Files…", action: model.pushExistingFilesToIPod).disabled(model.running).help("Push already-downloaded files or folders directly to iPod")
                            if model.jobs.contains(where: { $0.state == "Completed" && !$0.convertedFiles.isEmpty }) {
                                Button("Push Queue", action: model.pushCompletedToIPod).disabled(model.running)
                            }
                            Button("Change…", action: model.chooseIPod).disabled(model.running)
                            Button { model.ejectIPod() } label: { Image(systemName: "eject.fill") }.help("Safely eject iPod").disabled(model.running)
                        } else {
                            Text("iPod"); Text("Not connected").foregroundStyle(.secondary); Spacer()
                            Button("Select iPod…", action: model.chooseIPod).disabled(model.running)
                        }
                    }
                    HStack {
                        Toggle("Overwrite existing files", isOn: $model.overwrite).disabled(model.running)
                        Spacer()
                        Toggle("Notify when the queue finishes", isOn: Binding(get: { model.notifications }, set: { value in if value { model.enableNotifications() } else { model.notifications = false } }))
                    }
                }.padding(6)
            }
            if !model.infoBanner.isEmpty { Text(model.infoBanner).font(.callout).foregroundStyle(.secondary) }
            if !model.message.isEmpty { Text(model.message).foregroundStyle(.red).textSelection(.enabled) }
            List {
                if model.jobs.isEmpty {
                    ContentUnavailableView("Add your audio", systemImage: "music.note", description: Text("Paste Apple Music URLs or add local DRM-free files and folders."))
                }
                ForEach(model.jobs) { job in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: job.state == "Completed" ? "checkmark.circle.fill" : (job.source.isFileURL ? "music.note" : "arrow.down.circle")).foregroundStyle(job.state == "Completed" ? .green : .secondary)
                            Text(job.label).fontWeight(.medium)
                            Spacer(); Text(job.state).foregroundStyle(.secondary)
                            if let file = job.output { Button("Reveal", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([file]) } }
                            if !model.running { Button { model.jobs.removeAll { $0.id == job.id } } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).help("Remove from queue") }
                        }
                        if ["Downloading", "Inspecting", "Converting", "Syncing iPod"].contains(job.state) {
                            if let value = job.progress { ProgressView(value: value) }
                            else { ProgressView().progressViewStyle(.linear) }
                        }
                        if !job.status.isEmpty { Text(job.status).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail) }
                        if !job.detail.isEmpty { Text(job.detail).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
                    }.padding(.vertical, 7)
                }
            }.listStyle(.inset).clipShape(RoundedRectangle(cornerRadius: 8))
            HStack {
                Text("\(model.jobs.count) items · \(model.jobs.filter { $0.state == "Completed" }.count) completed").foregroundStyle(.secondary)
                Spacer()
                Button("Retry Failed", action: model.retry).disabled(model.running || !model.jobs.contains { ["Failed", "Cancelled"].contains($0.state) })
                if model.running { Button("Cancel", role: .destructive, action: model.cancel) }
                else { Button("Convert Queue", systemImage: "play.fill", action: model.start).buttonStyle(.borderedProminent).disabled(!model.jobs.contains { $0.state == "Waiting" }) }
            }
        }.padding(24).frame(minWidth: 740, minHeight: 580)
    }
}
@main struct GrooveDockApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
        .defaultSize(width: 860, height: 670)
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}
