import SwiftUI
import AppKit
import UserNotifications

struct Job: Identifiable {
    let id = UUID()
    let source: URL
    var state = "Waiting"
    var progress = 0.0
    var detail = ""
    var output: URL?
    var label: String { source.isFileURL ? source.lastPathComponent : Gamdl.label(for: source) }
}
@MainActor final class QueueModel: ObservableObject {
    @Published var jobs = [Job]()
    @Published var running = false
    @Published var message = ""
    @Published var urlInput = ""
    @Published var preset: Preset { didSet { UserDefaults.standard.set(preset.rawValue, forKey: "preset") } }
    @Published var output: URL { didSet { UserDefaults.standard.set(output.path, forKey: "output") } }
    @Published var notifications: Bool { didSet { UserDefaults.standard.set(notifications, forKey: "notifications") } }
    private var runner: CommandRunner?
    private var stopping = false
    init() {
        preset = Preset(rawValue: UserDefaults.standard.string(forKey: "preset") ?? "") ?? .ipod
        output = URL(fileURLWithPath: UserDefaults.standard.string(forKey: "output") ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Music/GrooveDock").path)
        notifications = UserDefaults.standard.bool(forKey: "notifications")
    }
    func addFiles() {
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = true; panel.canChooseDirectories = false
        panel.message = "Choose local DRM-free audio files"
        if panel.runModal() == .OK {
            for url in panel.urls where !jobs.contains(where: { $0.source == url && $0.state == "Waiting" }) { jobs.append(Job(source: url)) }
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
    func signInGamdl() {
        guard let gamdl = Gamdl.discover() else { message = "Gamdl is not installed. Install it with 'pipx install gamdl'."; return }
        do { NSWorkspace.shared.open(try Gamdl.authScript(executable: gamdl)); message = "" }
        catch { message = error.localizedDescription }
    }
    func chooseOutput() {
        let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { output = url }
    }
    func cancel() { stopping = true; runner?.cancel() }
    func retry() { for i in jobs.indices where ["Failed", "Cancelled"].contains(jobs[i].state) { jobs[i].state = "Waiting"; jobs[i].progress = 0; jobs[i].detail = "" } }
    func start() {
        guard !running else { return }
        guard let ffmpeg = Conversion.discover("ffmpeg"), let probe = Conversion.discover("ffprobe") else { message = "FFmpeg and ffprobe are required. Install FFmpeg with Homebrew, then try again."; return }
        let needsGamdl = jobs.contains { $0.state == "Waiting" && !$0.source.isFileURL }
        let gamdl = needsGamdl ? Gamdl.discover() : nil
        if needsGamdl && gamdl == nil { message = "Gamdl is required for Apple Music URLs. Install it with 'pipx install gamdl', then try again."; return }
        running = true; stopping = false; message = ""
        let chosenPreset = preset, root = output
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
                        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                        let stage = root.appendingPathComponent(".groovedock-gamdl-\(UUID().uuidString)")
                        try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: true)
                        stagingDir = stage
                        let dl = CommandRunner(); runner = dl
                        let downloaded = try await dl.run(gamdl!, Gamdl.arguments(url: jobs[index].source, outputDir: stage, preset: chosenPreset), environment: Gamdl.environment())
                        guard !stopping else { throw CancellationError() }
                        guard downloaded.status == 0 else { throw NSError(domain: "GrooveDock", code: 2, userInfo: [NSLocalizedDescriptionKey: Gamdl.errorMessage(stdout: downloaded.stdout, stderr: downloaded.stderr)]) }
                        sources = Gamdl.downloadedFiles(in: stage)
                        guard !sources.isEmpty else { throw NSError(domain: "GrooveDock", code: 2, userInfo: [NSLocalizedDescriptionKey: "Gamdl finished without producing audio files."]) }
                    }
                    var outputs = [URL]()
                    for (offset, file) in sources.enumerated() {
                        jobs[index].state = "Inspecting"
                        let worker = CommandRunner(); runner = worker
                        let inspected = try await worker.run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", file.path])
                        guard !stopping else { throw CancellationError() }
                        guard inspected.status == 0 else { throw failure(inspected.stderr) }
                        let info = try MediaInfo.parse(inspected.stdout)
                        let target = Conversion.destination(root: root, source: file, info: info)
                        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                        guard !FileManager.default.fileExists(atPath: target.path) else { throw failure("Output already exists. Choose another output folder or rename the existing file. GrooveDock never overwrites files.") }
                        let staging = target.deletingLastPathComponent().appendingPathComponent(".groovedock-\(UUID().uuidString).m4a"); temporary = staging
                        jobs[index].state = "Converting"
                        let total = Double(sources.count), base = Double(offset)
                        let result = try await worker.run(ffmpeg, Conversion.arguments(source: file, output: staging, preset: chosenPreset, info: info)) { chunk in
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
                        try FileManager.default.moveItem(at: staging, to: target)
                        temporary = nil; outputs.append(target); jobs[index].progress = (base + 1) / total
                    }
                    jobs[index].output = outputs.count == 1 ? outputs[0] : outputs.first?.deletingLastPathComponent()
                    jobs[index].progress = 1; jobs[index].state = "Completed"
                } catch {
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
                Button("Gamdl Sign In…", systemImage: "person.badge.key", action: model.signInGamdl).disabled(model.running)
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
                    Toggle("Notify when the queue finishes", isOn: Binding(get: { model.notifications }, set: { value in if value { model.enableNotifications() } else { model.notifications = false } }))
                }.padding(6)
            }
            if !model.message.isEmpty { Text(model.message).foregroundStyle(.red).textSelection(.enabled) }
            List {
                if model.jobs.isEmpty {
                    ContentUnavailableView("Add your audio", systemImage: "music.note", description: Text("Paste Apple Music URLs or add local DRM-free files."))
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
                        if job.state == "Downloading" { ProgressView().progressViewStyle(.linear) }
                        if job.state == "Converting" { ProgressView(value: job.progress) }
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
        }.padding(24).frame(minWidth: 720, minHeight: 540)
    }
}
@main struct GrooveDockApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
        .defaultSize(width: 840, height: 640)
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}
