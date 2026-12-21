import SwiftUI
import AppKit

private func formatBytes(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
}

struct ContentView: View {
    @StateObject private var model = DockModel()

    var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 0) {
                List(DockSection.allCases, selection: $model.section) { item in
                    HStack {
                        Label(item.rawValue, systemImage: item.icon)
                        Spacer()
                        if item == .library, !model.tracks.isEmpty {
                            Text("\(model.tracks.count)").font(.caption2).foregroundStyle(.secondary)
                        } else if item == .addMusic {
                            let waiting = model.jobs.filter { $0.state == "Waiting" }.count
                            if waiting > 0 {
                                Text("\(waiting)").font(.caption2).padding(.horizontal, 6).padding(.vertical, 1)
                                    .background(.tint.opacity(0.2), in: Capsule())
                            }
                        } else if item == .notes, !model.notes.isEmpty {
                            Text("\(model.notes.count)").font(.caption2).foregroundStyle(.secondary)
                        }
                    }.tag(item)
                }

                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    if let info = model.deviceInfo {
                        HStack(spacing: 8) {
                            Image(systemName: "ipod").font(.title2).foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(info.name).fontWeight(.semibold).lineLimit(1)
                                Text("\(formatBytes(info.freeBytes)) free").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button { model.refreshIPod() } label: { Image(systemName: "arrow.clockwise") }
                                .buttonStyle(.borderless).help("Refresh iPod")
                            Button { model.ejectIPod() } label: { Image(systemName: "eject.fill") }
                                .buttonStyle(.borderless).help("Safely eject iPod").disabled(model.running)
                        }
                    } else {
                        HStack {
                            Image(systemName: "ipod").foregroundStyle(.secondary)
                            Text("No iPod Connected").font(.callout).foregroundStyle(.secondary)
                            Spacer()
                        }
                        Button("Select iPod…", action: model.chooseIPod).controlSize(.small).disabled(model.running)
                    }
                }.padding(12)
            }
            .navigationSplitViewColumnWidth(min: 195, ideal: 215, max: 250)
        } detail: {
            VStack(spacing: 0) {
                if !model.infoBanner.isEmpty || !model.message.isEmpty {
                    HStack {
                        if !model.message.isEmpty {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                            Text(model.message).foregroundStyle(.red).textSelection(.enabled)
                            Spacer()
                            Button("Dismiss") { model.message = "" }.buttonStyle(.borderless).font(.caption)
                        } else {
                            if model.running { ProgressView().controlSize(.small) }
                            Text(model.infoBanner).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            if !model.running {
                                Button { model.infoBanner = "" } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
                            }
                        }
                    }
                    .font(.callout)
                    .padding(.horizontal, 20).padding(.vertical, 8)
                    .background(.bar)
                    Divider()
                }

                Group {
                    switch model.section {
                    case .overview: OverviewView(model: model)
                    case .library: LibraryView(model: model)
                    case .playlists: PlaylistsView(model: model)
                    case .addMusic: ImportQueueView(model: model)
                    case .notes: NotesView(model: model)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)

                if model.playingTrackID != nil {
                    Divider()
                    HStack(spacing: 10) {
                        Image(systemName: "speaker.wave.2.fill").foregroundStyle(.tint)
                        Text(model.playingTitle).font(.callout.weight(.medium)).lineLimit(1)
                        Spacer()
                        Button("Stop", systemImage: "stop.fill", action: model.stopPlayback).controlSize(.small)
                    }
                    .padding(.horizontal, 20).padding(.vertical, 8)
                    .background(.bar)
                }
            }
        }
        .frame(minWidth: 880, minHeight: 600)
    }
}

// MARK: - 1. Overview, Health, Repair & Snapshots

private struct OverviewView: View {
    @ObservedObject var model: DockModel

    var body: some View {
        if let info = model.deviceInfo {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 14) {
                        Image(systemName: "ipod").font(.system(size: 42)).foregroundStyle(.tint)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(info.name).font(.largeTitle.bold())
                            Text([
                                info.modelNumber.isEmpty ? "Classic Stock iPod" : "Model \(info.modelNumber)",
                                info.firmwareVersion.isEmpty ? nil : "Firmware \(info.firmwareVersion)",
                                info.fileSystem
                            ].compactMap { $0 }.joined(separator: " · "))
                            .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Push Files…", systemImage: "square.and.arrow.down", action: model.pushExistingFilesToIPod)
                            .disabled(model.running)
                        Button("Change Volume…", action: model.chooseIPod).disabled(model.running)
                        Button("Eject", systemImage: "eject.fill", action: model.ejectIPod).disabled(model.running)
                    }

                    GroupBox("Storage & Device") {
                        VStack(alignment: .leading, spacing: 12) {
                            if info.totalBytes > 0 {
                                let used = max(0, info.totalBytes - info.freeBytes)
                                ProgressView(value: Double(used), total: Double(info.totalBytes))
                                HStack {
                                    Text("Audio: \(formatBytes(info.audioBytes)) · Used: \(formatBytes(used))")
                                    Spacer()
                                    Text("\(formatBytes(info.freeBytes)) available of \(formatBytes(info.totalBytes))")
                                }.font(.caption).foregroundStyle(.secondary)
                            }
                            HStack(spacing: 24) {
                                StatBadge(title: "Songs", value: "\(model.tracks.count)")
                                StatBadge(title: "Playlists", value: "\(max(0, model.playlists.count - 1))")
                                StatBadge(title: "Notes", value: "\(model.notes.count)")
                                if !info.serialNumber.isEmpty { StatBadge(title: "Serial", value: info.serialNumber) }
                                if !info.boardName.isEmpty { StatBadge(title: "Board", value: info.boardName) }
                            }
                        }.padding(8)
                    }

                    GroupBox("Health, Sync & Repair") {
                        VStack(alignment: .leading, spacing: 10) {
                            if let health = model.health {
                                HStack(spacing: 8) {
                                    Image(systemName: health.isHealthy ? "checkmark.seal.fill" : "wrench.and.screwdriver.fill")
                                        .foregroundStyle(health.isHealthy ? .green : .orange)
                                    Text(health.isHealthy
                                         ? "iTunesDB is clean and in sync with iPod_Control/Music."
                                         : "Maintenance items detected on iPod:")
                                        .fontWeight(.medium)
                                }
                                if !health.missingTrackIDs.isEmpty {
                                    Text("• \(health.missingTrackIDs.count) dead database track\(health.missingTrackIDs.count == 1 ? "" : "s") with missing audio files")
                                        .font(.callout).foregroundStyle(.secondary)
                                }
                                if !health.orphanedFiles.isEmpty {
                                    Text("• \(health.orphanedFiles.count) orphaned audio file\(health.orphanedFiles.count == 1 ? "" : "s") (\(formatBytes(health.orphanedBytes))) in iPod_Control/Music not indexed in iTunesDB")
                                        .font(.callout).foregroundStyle(.secondary)
                                }
                                if health.unlinkedAlbumTracks > 0 {
                                    Text("• \(health.unlinkedAlbumTracks) track\(health.unlinkedAlbumTracks == 1 ? "" : "s") missing album table links (blocks macOS Play Counts sync until repaired)")
                                        .font(.callout).foregroundStyle(.secondary)
                                }
                                if health.hasPendingPlayCounts || health.pendingOTGCount > 0 {
                                    Text("• Unsynced road data: \(health.hasPendingPlayCounts ? "Play Counts & Ratings" : "")\(health.hasPendingPlayCounts && health.pendingOTGCount > 0 ? " + " : "")\(health.pendingOTGCount > 0 ? "\(health.pendingOTGCount) Click Wheel On-The-Go playlist(s)" : "")")
                                        .font(.callout).foregroundStyle(.secondary)
                                }
                            }

                            HStack(spacing: 10) {
                                if let h = model.health, (h.hasPendingPlayCounts || h.pendingOTGCount > 0) {
                                    Button("Sync Play Counts & OTG", systemImage: "arrow.triangle.2.circlepath", action: model.syncPlayCountsAndOTG)
                                        .buttonStyle(.borderedProminent).disabled(model.running)
                                }
                                Button("Repair & Re-index Database", systemImage: "wrench.adjustable", action: model.repairIPodDatabase)
                                    .disabled(model.running)
                                Button("Verify 4G Audio Compatibility", systemImage: "waveform.badge.magnifyingglass", action: model.auditAudioCompatibility)
                                    .disabled(model.running || model.tracks.isEmpty)
                                if !model.incompatibleTrackIDs.isEmpty {
                                    Button("Convert \(model.incompatibleTrackIDs.count) Incompatible In-Place", systemImage: "bolt.horizontal.fill", action: model.fixIncompatibleTracksOnIPod)
                                        .buttonStyle(.borderedProminent).disabled(model.running)
                                }
                            }
                        }.padding(8)
                    }

                    GroupBox("Database Backups (iTunesDB)") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Snapshots let you roll back iTunesDB if another app or cable pull corrupts the index.")
                                    .font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Button("Create Snapshot", systemImage: "clock.arrow.circlepath", action: model.createSnapshotNow)
                                    .disabled(model.running)
                            }
                            if model.snapshots.isEmpty {
                                Text("No snapshots yet.").font(.callout).foregroundStyle(.secondary)
                            } else {
                                ForEach(model.snapshots.prefix(6)) { snap in
                                    Divider()
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(snap.name).fontWeight(.medium)
                                            Text("\(snap.date.formatted(date: .abbreviated, time: .shortened)) · \(formatBytes(snap.sizeBytes))")
                                                .font(.caption).foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([snap.url]) }
                                            .controlSize(.small)
                                        Button("Restore") { model.restoreSnapshotNow(snap) }
                                            .controlSize(.small).disabled(model.running)
                                    }
                                }
                            }
                        }.padding(8)
                    }
                }.padding(24)
            }
        } else {
            NoIPodView(model: model)
        }
    }
}

private struct StatBadge: View {
    let title: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline)
        }
    }
}

// MARK: - 2. Music Library Browser

private struct LibraryView: View {
    @ObservedObject var model: DockModel

    var body: some View {
        if model.ipodVolume == nil {
            NoIPodView(model: model)
        } else {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    TextField("Search title, artist, album, or genre…", text: $model.librarySearch)
                        .textFieldStyle(.roundedBorder)
                    Picker("Sort", selection: $model.librarySort) {
                        ForEach(LibrarySort.allCases) { Text($0.rawValue).tag($0) }
                    }.frame(width: 190)
                    Spacer()
                    if !model.userPlaylists.isEmpty && !model.selectedTrackIDs.isEmpty {
                        Menu("Add to Playlist") {
                            ForEach(model.userPlaylists) { pl in
                                Button(pl.name) { model.addTracks(Array(model.selectedTrackIDs), to: pl) }
                            }
                        }.disabled(model.running)
                    }
                    Button(model.selectedTrackIDs.isEmpty ? "Extract All to Mac…" : "Extract Selected (\(model.selectedTrackIDs.count))…",
                           systemImage: "square.and.arrow.up") {
                        model.extractTracksToMac()
                    }.disabled(model.running || model.tracks.isEmpty)
                    if !model.selectedTrackIDs.isEmpty {
                        Button("Delete (\(model.selectedTrackIDs.count))", systemImage: "trash", role: .destructive) {
                            model.deleteTracksFromIPod(model.selectedTrackIDs)
                        }.disabled(model.running)
                    }
                }.padding(14)
                Divider()

                if model.tracks.isEmpty {
                    ContentUnavailableView("iPod Library is Empty", systemImage: "music.note", description: Text("Use 'Add & Download' or 'Push Files…' to put music on your iPod."))
                } else {
                    Table(model.filteredTracks, selection: $model.selectedTrackIDs) {
                        TableColumn("") { track in
                            Button { model.togglePlay(track) } label: {
                                Image(systemName: !track.fileExists
                                      ? "exclamationmark.triangle.fill"
                                      : (model.playingTrackID == track.id ? "stop.circle.fill" : "play.circle"))
                                    .foregroundStyle(!track.fileExists ? Color.orange : (model.playingTrackID == track.id ? Color.accentColor : Color.secondary))
                            }.buttonStyle(.borderless).disabled(!track.fileExists)
                        }.width(28)
                        TableColumn("Title", value: \.title)
                        TableColumn("Artist", value: \.artist)
                        TableColumn("Album", value: \.album)
                        TableColumn("Time") { track in
                            Text(track.durationFormatted).monospacedDigit().foregroundStyle(.secondary)
                        }.width(55)
                        TableColumn("Plays") { track in
                            HStack(spacing: 4) {
                                Text("\(track.playCount)").monospacedDigit().foregroundStyle(.secondary)
                                if track.stars > 0 {
                                    Text(String(repeating: "★", count: track.stars)).font(.caption2).foregroundStyle(.yellow)
                                }
                            }
                        }.width(85)
                    }
                    .contextMenu(forSelectionType: UInt32.self) { ids in
                        if let first = ids.first, let track = model.tracks.first(where: { $0.id == first }) {
                            Button(model.playingTrackID == first ? "Stop Preview" : "Play Preview") {
                                model.togglePlay(track)
                            }
                            if let fURL = track.fileURL, track.fileExists {
                                Button("Reveal Raw File on iPod") {
                                    NSWorkspace.shared.activateFileViewerSelecting([fURL])
                                }
                            }
                        }
                        if !ids.isEmpty {
                            if !model.userPlaylists.isEmpty {
                                Menu("Add to Playlist") {
                                    ForEach(model.userPlaylists) { pl in
                                        Button(pl.name) { model.addTracks(Array(ids), to: pl) }
                                    }
                                }
                            }
                            Button("Extract to Mac…") {
                                model.extractTracksToMac(model.tracks.filter { ids.contains($0.id) })
                            }
                            Divider()
                            Button("Delete from iPod…", role: .destructive) {
                                model.deleteTracksFromIPod(ids)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - 3. Playlists Manager

private struct PlaylistsView: View {
    @ObservedObject var model: DockModel

    var selectedPlaylist: IPodPlaylist? {
        model.playlists.first { $0.id == model.selectedPlaylistID } ?? model.playlists.first
    }

    var body: some View {
        if model.ipodVolume == nil {
            NoIPodView(model: model)
        } else {
            HSplitView {
                VStack(alignment: .leading, spacing: 8) {
                    List(model.playlists, selection: $model.selectedPlaylistID) { pl in
                        HStack {
                            Image(systemName: pl.isMaster ? "ipod" : (pl.isSmart ? "gearshape" : "music.note.list"))
                                .foregroundStyle(pl.isMaster ? Color.accentColor : Color.secondary)
                            Text(pl.name).lineLimit(1)
                            Spacer()
                            Text("\(pl.trackIDs.count)").font(.caption).foregroundStyle(.secondary)
                        }.tag(pl.id)
                    }
                    HStack(spacing: 6) {
                        TextField("New playlist…", text: $model.newPlaylistName)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(makePlaylist)
                        Button("Add", action: makePlaylist)
                            .disabled(model.newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.running)
                    }.padding([.horizontal, .bottom], 10)
                }.frame(minWidth: 210, idealWidth: 240, maxWidth: 290)

                if let playlist = selectedPlaylist {
                    let trackMap = Dictionary(uniqueKeysWithValues: model.tracks.map { ($0.id, $0) })
                    let resolved = playlist.trackIDs.compactMap { trackMap[$0] }
                    VStack(alignment: .leading, spacing: 0) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(playlist.name).font(.title2.bold())
                                Text("\(resolved.count) songs" + (playlist.isMaster ? " · Master Library" : (playlist.isSmart ? " · Smart Playlist" : "")))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if !resolved.isEmpty {
                                Button("Extract Playlist to Mac…", systemImage: "square.and.arrow.up") {
                                    model.extractTracksToMac(resolved)
                                }.disabled(model.running)
                            }
                            if !playlist.isMaster {
                                Button("Delete Playlist", systemImage: "trash", role: .destructive) {
                                    model.deleteSelectedPlaylist(playlist)
                                }.disabled(model.running)
                            }
                        }.padding(14)
                        Divider()

                        if resolved.isEmpty {
                            ContentUnavailableView("Empty Playlist", systemImage: "music.note.list", description: Text("Right-click songs in Music Library and choose 'Add to Playlist'."))
                        } else {
                            List {
                                ForEach(Array(playlist.trackIDs.enumerated()), id: \.offset) { index, tid in
                                    if let track = trackMap[tid] {
                                        HStack(spacing: 10) {
                                            Text("\(index + 1)").font(.caption).monospacedDigit().foregroundStyle(.secondary).frame(width: 26, alignment: .trailing)
                                            Button { model.togglePlay(track) } label: {
                                                Image(systemName: model.playingTrackID == track.id ? "stop.circle.fill" : "play.circle")
                                            }.buttonStyle(.borderless)
                                            VStack(alignment: .leading, spacing: 1) {
                                                Text(track.title).fontWeight(.medium)
                                                Text("\(track.artist) · \(track.album)").font(.caption).foregroundStyle(.secondary)
                                            }
                                            Spacer()
                                            Text(track.durationFormatted).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                                            if !playlist.isMaster && !playlist.isSmart {
                                                Button { model.removeTrackAtOffset(index, from: playlist) } label: {
                                                    Image(systemName: "minus.circle").foregroundStyle(.secondary)
                                                }.buttonStyle(.borderless).help("Remove from playlist")
                                            }
                                        }.padding(.vertical, 2)
                                    }
                                }
                            }
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView("No Playlists", systemImage: "text.badge.plus")
                }
            }
        }
    }

    private func makePlaylist() {
        let name = model.newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        model.createPlaylist(name: name)
        model.newPlaylistName = ""
    }
}

// MARK: - 4. Add & Download (Gamdl + Local Converter + Push)

private struct ImportQueueView: View {
    @ObservedObject var model: DockModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Add & Download Music").font(.title.bold())
                    Text("Download from Apple Music via Gamdl or convert local audio for your Mac and iPod.")
                        .font(.callout).foregroundStyle(.secondary)
                }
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
                if model.ipodVolume != nil {
                    Button("Push Files…", systemImage: "ipod", action: model.pushExistingFilesToIPod)
                        .disabled(model.running)
                        .help("Push already-downloaded files or folders straight to iPod")
                }
                Button("Add Audio…", systemImage: "plus", action: model.addFiles).keyboardShortcut("o")
            }

            HStack {
                TextField("Paste Apple Music URL…", text: $model.urlInput)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(model.addURL)
                Button("Add URL", action: model.addURL)
                    .disabled(model.urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("Format", selection: $model.preset) {
                        ForEach(Preset.allCases) { Text($0.rawValue).tag($0) }
                    }.disabled(model.running)
                    if model.preset == .ipod {
                        Text("ALAC · 16-bit · 44.1 kHz · Stereo").font(.caption).foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("Mac Output")
                        Text(model.output.path).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                        Spacer()
                        Button("Choose…", action: model.chooseOutput).disabled(model.running)
                    }
                    HStack(spacing: 18) {
                        if let vol = model.ipodVolume {
                            Toggle("Push to iPod (\(vol.lastPathComponent))", isOn: $model.pushToIPod).disabled(model.running)
                            if model.jobs.contains(where: { $0.state == "Completed" && !$0.convertedFiles.isEmpty }) {
                                Button("Push Completed Queue", action: model.pushCompletedToIPod)
                                    .controlSize(.small).disabled(model.running)
                            }
                        } else {
                            Text("Connect an iPod to auto-sync converted queue items.").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("Overwrite existing files", isOn: $model.overwrite).disabled(model.running)
                        Toggle("Notify when done", isOn: Binding(
                            get: { model.notifications },
                            set: { v in if v { model.enableNotifications() } else { model.notifications = false } }
                        ))
                    }
                }.padding(6)
            }

            List {
                if model.jobs.isEmpty {
                    ContentUnavailableView("Queue is Empty", systemImage: "arrow.down.circle", description: Text("Paste Apple Music URLs above or add local FLAC/WAV/M4A files and folders."))
                }
                ForEach(model.jobs) { job in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: job.state == "Completed" ? "checkmark.circle.fill" : (job.source.isFileURL ? "music.note" : "arrow.down.circle"))
                                .foregroundStyle(job.state == "Completed" ? .green : .secondary)
                            Text(job.label).fontWeight(.medium)
                            Spacer()
                            Text(job.state).foregroundStyle(.secondary)
                            if let file = job.output {
                                Button("Reveal", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                            }
                            if !model.running {
                                Button { model.jobs.removeAll { $0.id == job.id } } label: { Image(systemName: "xmark") }
                                    .buttonStyle(.borderless).help("Remove from queue")
                            }
                        }
                        if ["Downloading", "Inspecting", "Converting", "Syncing iPod"].contains(job.state) {
                            if let value = job.progress { ProgressView(value: value) }
                            else { ProgressView().progressViewStyle(.linear) }
                        }
                        if !job.status.isEmpty { Text(job.status).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail) }
                        if !job.detail.isEmpty { Text(job.detail).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
                    }.padding(.vertical, 6)
                }
            }.listStyle(.inset).clipShape(RoundedRectangle(cornerRadius: 8))

            HStack {
                Text("\(model.jobs.count) items · \(model.jobs.filter { $0.state == "Completed" }.count) completed")
                    .foregroundStyle(.secondary)
                Spacer()
                if model.jobs.contains(where: { $0.state == "Completed" }) {
                    Button("Clear Completed") { model.jobs.removeAll { $0.state == "Completed" } }.disabled(model.running)
                }
                Button("Retry Failed", action: model.retry)
                    .disabled(model.running || !model.jobs.contains { ["Failed", "Cancelled"].contains($0.state) })
                if model.running {
                    Button("Cancel", role: .destructive, action: model.cancel)
                } else {
                    Button("Convert Queue", systemImage: "play.fill", action: model.start)
                        .buttonStyle(.borderedProminent)
                        .disabled(!model.jobs.contains { $0.state == "Waiting" })
                }
            }
        }.padding(20)
    }
}

// MARK: - 5. 4th-Gen Notes Manager (/Notes)

private struct NotesView: View {
    @ObservedObject var model: DockModel

    var body: some View {
        if model.ipodVolume == nil {
            NoIPodView(model: model)
        } else {
            HSplitView {
                VStack(alignment: .leading, spacing: 8) {
                    List(model.notes, selection: $model.selectedNoteID) { note in
                        HStack {
                            Image(systemName: "doc.plaintext")
                            Text(note.name).lineLimit(1)
                        }.tag(note.id)
                    }
                    .onChange(of: model.selectedNoteID) { _, newID in
                        if let found = model.notes.first(where: { $0.id == newID }) {
                            model.draftNoteTitle = found.name
                            model.draftNoteBody = found.content
                        }
                    }
                    HStack {
                        Button("New Note", systemImage: "plus") {
                            model.selectedNoteID = nil
                            model.draftNoteTitle = "Untitled Note"
                            model.draftNoteBody = ""
                        }
                        Spacer()
                        if let id = model.selectedNoteID, let note = model.notes.first(where: { $0.id == id }) {
                            Button(role: .destructive) {
                                model.deleteNote(note)
                                model.selectedNoteID = nil
                                model.draftNoteTitle = ""; model.draftNoteBody = ""
                            } label: { Image(systemName: "trash") }
                        }
                    }.padding([.horizontal, .bottom], 10)
                }.frame(minWidth: 200, idealWidth: 230, maxWidth: 280)

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        TextField("Note title", text: $model.draftNoteTitle)
                            .textFieldStyle(.roundedBorder)
                            .font(.headline)
                        let byteCount = model.draftNoteBody.utf8.count
                        Text("\(byteCount) / 4096 bytes")
                            .font(.caption).monospacedDigit()
                            .foregroundStyle(byteCount > 4096 ? Color.orange : Color.secondary)
                        Button("Save to iPod", systemImage: "square.and.arrow.down") {
                            if let saved = model.saveNote(title: model.draftNoteTitle.isEmpty ? "Note" : model.draftNoteTitle, content: model.draftNoteBody) {
                                model.selectedNoteID = saved.id
                            }
                        }.buttonStyle(.borderedProminent).disabled(model.draftNoteTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    if model.draftNoteBody.utf8.count > 4096 {
                        Text("Note: 4th-gen stock iPod firmware truncates individual notes beyond 4 KB (4,096 bytes).")
                            .font(.caption).foregroundStyle(.orange)
                    }
                    TextEditor(text: $model.draftNoteBody)
                        .font(.system(.body, design: .monospaced))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
                }.padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .onAppear {
                if model.selectedNoteID == nil, let first = model.notes.first {
                    model.selectedNoteID = first.id
                    model.draftNoteTitle = first.name
                    model.draftNoteBody = first.content
                } else if model.notes.isEmpty && model.draftNoteTitle.isEmpty {
                    model.draftNoteTitle = "Welcome"
                }
            }
        }
    }
}

private struct NoIPodView: View {
    @ObservedObject var model: DockModel
    var body: some View {
        ContentUnavailableView {
            Label("Connect Your iPod", systemImage: "ipod")
        } description: {
            Text("Plug in a classic iPod in Disk Mode / USB storage, or select a mounted volume in /Volumes. You can still download & convert music anytime in 'Add & Download'.")
        } actions: {
            HStack {
                Button("Select iPod Volume…", action: model.chooseIPod).buttonStyle(.borderedProminent)
                Button("Open Add & Download") { model.section = .addMusic }
            }
        }
    }
}

@main struct GrooveDockApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
            .defaultSize(width: 1020, height: 680)
            .commands { CommandGroup(replacing: .newItem) {} }
    }
}
