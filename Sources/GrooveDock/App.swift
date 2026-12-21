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
}
@MainActor final class QueueModel: ObservableObject {
    @Published var jobs = [Job]()
    @Published var running = false
    @Published var message = ""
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
    func chooseOutput() {
        let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { output = url }
    }
    func cancel() { stopping = true; runner?.cancel() }
    func retry() { for i in jobs.indices where ["Failed", "Cancelled"].contains(jobs[i].state) { jobs[i].state = "Waiting"; jobs[i].progress = 0; jobs[i].detail = "" } }
    func start() {
        guard !running else { return }
        guard let ffmpeg = Conversion.discover("ffmpeg"), let probe = Conversion.discover("ffprobe") else { message = "FFmpeg and ffprobe are required. Install FFmpeg with Homebrew, then try again."; return }
        running = true; stopping = false; message = ""
        let chosenPreset = preset, root = output
        Task {
            while !stopping, let index = jobs.firstIndex(where: { $0.state == "Waiting" }) {
                jobs[index].state = "Inspecting"
                let worker = CommandRunner(); runner = worker
                var temporary: URL?
                do {
                    let inspected = try await worker.run(probe, ["-v", "error", "-show_format", "-show_streams", "-of", "json", jobs[index].source.path])
                    guard !stopping else { throw CancellationError() }
                    guard inspected.status == 0 else { throw failure(inspected.stderr) }
                    let info = try MediaInfo.parse(inspected.stdout)
                    let target = Conversion.destination(root: root, source: jobs[index].source, info: info)
                    try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    guard !FileManager.default.fileExists(atPath: target.path) else { throw failure("Output already exists. Choose another output folder or rename the existing file. GrooveDock never overwrites files.") }
                    let staging = target.deletingLastPathComponent().appendingPathComponent(".groovedock-\(UUID().uuidString).m4a"); temporary = staging
                    jobs[index].state = "Converting"
                    let result = try await worker.run(ffmpeg, Conversion.arguments(source: jobs[index].source, output: staging, preset: chosenPreset, info: info)) { chunk in
                        Task { @MainActor in
                            for line in chunk.components(separatedBy: .newlines) where line.hasPrefix("out_time_us=") {
                                if let microseconds = Double(line.dropFirst(12)), info.duration > 0 { self.jobs[index].progress = min(0.99, microseconds / 1_000_000 / info.duration) }
                            }
                        }
                    }
                    guard !stopping else { throw CancellationError() }
                    guard result.status == 0 else { throw failure(result.stderr) }
                    try FileManager.default.moveItem(at: staging, to: target)
                    temporary = nil; jobs[index].output = target; jobs[index].progress = 1; jobs[index].state = "Completed"
                } catch {
                    jobs[index].state = stopping ? "Cancelled" : "Failed"
                    jobs[index].detail = stopping ? "Conversion cancelled. The source file was preserved." : error.localizedDescription
                }
                if let temporary { try? FileManager.default.removeItem(at: temporary) }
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
                VStack(alignment: .leading) { Text("GrooveDock").font(.largeTitle.bold()); Text("Local audio, ready to go.").foregroundStyle(.secondary) }
                Spacer()
                Button("Add Audio…", systemImage: "plus", action: model.addFiles).keyboardShortcut("o")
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
                    ContentUnavailableView("Add your audio", systemImage: "music.note", description: Text("Convert local DRM-free files. Originals stay untouched."))
                }
                ForEach(model.jobs) { job in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: job.state == "Completed" ? "checkmark.circle.fill" : "music.note").foregroundStyle(job.state == "Completed" ? .green : .secondary)
                            Text(job.source.lastPathComponent).fontWeight(.medium)
                            Spacer(); Text(job.state).foregroundStyle(.secondary)
                            if let file = job.output { Button("Reveal", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([file]) } }
                            if !model.running { Button { model.jobs.removeAll { $0.id == job.id } } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).help("Remove from queue") }
                        }
                        if job.state == "Converting" { ProgressView(value: job.progress) }
                        if !job.detail.isEmpty { Text(job.detail).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
                    }.padding(.vertical, 7)
                }
            }.listStyle(.inset).clipShape(RoundedRectangle(cornerRadius: 8))
            HStack {
                Text("\(model.jobs.count) files · \(model.jobs.filter { $0.state == "Completed" }.count) completed").foregroundStyle(.secondary)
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
