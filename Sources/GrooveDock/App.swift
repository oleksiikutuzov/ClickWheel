import SwiftUI
import AppKit

private func formatBytes(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
}

// MARK: - Liquid Glass Design Helpers (macOS 26+ native with fallback)

private extension View {
    @ViewBuilder
    func liquidGlassCapsule(interactive: Bool = false, tint: Color? = nil) -> some View {
        if #available(macOS 26.0, *) {
            let base = interactive ? Glass.regular.interactive() : Glass.regular
            self.glassEffect(base.tint(tint), in: Capsule())
        } else {
            self.background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
        }
    }

    @ViewBuilder
    func liquidGlassCard(cornerRadius: CGFloat = 18, tint: Color? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *) {
            self.glassEffect(Glass.regular.tint(tint), in: shape)
        } else {
            self.background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
        }
    }

    @ViewBuilder
    func surfaceCard(cornerRadius: CGFloat = 18) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        self.background(Color.primary.opacity(0.035), in: shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.08), lineWidth: 0.75))
    }

    @ViewBuilder
    func glassButton(prominent: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                self.buttonStyle(.glassProminent)
            } else {
                self.buttonStyle(.glass)
            }
        } else {
            if prominent {
                self.buttonStyle(.borderedProminent)
            } else {
                self.buttonStyle(.bordered)
            }
        }
    }
}

private struct LiquidGlassBar<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder var content: () -> Content

    init(spacing: CGFloat = 10, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                HStack(spacing: spacing, content: content)
            }
        } else {
            HStack(spacing: spacing, content: content)
        }
    }
}

// MARK: - Root Window & Navigation

struct ContentView: View {
    @StateObject private var model = DockModel()

    private var subtitleText: String {
        if let info = model.deviceInfo {
            return "\(info.name) · \(model.tracks.count) songs · \(formatBytes(info.freeBytes)) free"
        }
        return "Classic iPod Manager & Apple Music Converter"
    }

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                List(DockSection.allCases, selection: $model.section) { item in
                    HStack(spacing: 8) {
                        Label(item.rawValue, systemImage: item.icon)
                            .symbolRenderingMode(.hierarchical)
                        Spacer()
                        if item == .library, !model.tracks.isEmpty {
                            Text("\(model.tracks.count)")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .contentTransition(.numericText())
                        } else if item == .addMusic {
                            let waiting = model.jobs.filter { $0.state == "Waiting" }.count
                            if waiting > 0 {
                                Text("\(waiting)")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 7).padding(.vertical, 2)
                                    .background(.tint.opacity(0.18), in: Capsule())
                                    .contentTransition(.numericText())
                            }
                        } else if item == .notes, !model.notes.isEmpty {
                            Text("\(model.notes.count)")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .contentTransition(.numericText())
                        }
                    }.tag(item)
                }

                // Floating Liquid Glass Device Dock Card in Sidebar
                VStack(alignment: .leading, spacing: 8) {
                    if let info = model.deviceInfo {
                        HStack(spacing: 10) {
                            Image(systemName: "ipod")
                                .font(.system(size: 24, weight: .medium))
                                .symbolRenderingMode(.hierarchical)
                                .foregroundStyle(.tint)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(info.name).font(.callout.weight(.semibold)).lineLimit(1)
                                Text("\(formatBytes(info.freeBytes)) free")
                                    .font(.caption2).foregroundStyle(.secondary)
                                    .contentTransition(.numericText())
                            }
                            Spacer(minLength: 4)
                            Button { model.refreshIPod() } label: { Image(systemName: "arrow.clockwise") }
                                .buttonStyle(.borderless).help("Refresh iPod")
                            Button { model.ejectIPod() } label: { Image(systemName: "eject.fill") }
                                .buttonStyle(.borderless).help("Safely eject iPod").disabled(model.running)
                        }
                        if info.totalBytes > 0 {
                            let used = Double(max(0, info.totalBytes - info.freeBytes))
                            ProgressView(value: used, total: Double(info.totalBytes))
                                .controlSize(.mini)
                                .tint(.accentColor)
                        }
                    } else {
                        HStack(spacing: 8) {
                            Image(systemName: "ipod").foregroundStyle(.secondary)
                            Text("No iPod Connected").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                            Spacer()
                        }
                        Button("Select iPod…", action: model.chooseIPod)
                            .controlSize(.small)
                            .glassButton()
                            .disabled(model.running)
                    }
                }
                .padding(12)
                .liquidGlassCard(cornerRadius: 15)
                .padding(10)
            }
            .navigationSplitViewColumnWidth(min: 205, ideal: 228, max: 260)
        } detail: {
            Group {
                switch model.section {
                case .overview: OverviewView(model: model)
                case .library: LibraryView(model: model)
                case .playlists: PlaylistsView(model: model)
                case .addMusic: ImportQueueView(model: model)
                case .notes: NotesView(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(model.section.rawValue)
            .navigationSubtitle(subtitleText)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    switch model.section {
                    case .overview:
                        if model.deviceInfo != nil {
                            Button("Push Files…", systemImage: "square.and.arrow.down", action: model.pushExistingFilesToIPod)
                                .disabled(model.running)
                            Button("Select Volume…", systemImage: "externaldrive", action: model.chooseIPod)
                                .disabled(model.running)
                            Button("Eject", systemImage: "eject.fill", action: model.ejectIPod)
                                .disabled(model.running)
                        }
                    case .library:
                        if model.ipodVolume != nil {
                            Picker("Sort", selection: $model.librarySort) {
                                ForEach(LibrarySort.allCases) { Text($0.rawValue).tag($0) }
                            }
                            if !model.userPlaylists.isEmpty && !model.selectedTrackIDs.isEmpty {
                                Menu("Add to Playlist", systemImage: "text.badge.plus") {
                                    ForEach(model.userPlaylists) { pl in
                                        Button(pl.name) { model.addTracks(Array(model.selectedTrackIDs), to: pl) }
                                    }
                                }.disabled(model.running)
                            }
                            Button(model.selectedTrackIDs.isEmpty ? "Extract All…" : "Extract (\(model.selectedTrackIDs.count))…",
                                   systemImage: "square.and.arrow.up") {
                                model.extractTracksToMac()
                            }.disabled(model.running || model.tracks.isEmpty)
                            if !model.selectedTrackIDs.isEmpty {
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    model.deleteTracksFromIPod(model.selectedTrackIDs)
                                }.disabled(model.running)
                            }
                        }
                    case .addMusic:
                        if model.gamdlAuthenticated {
                            Menu {
                                Button("Sign In Again…") { model.signInGamdl(again: true) }
                                Button("Log Out", role: .destructive, action: model.logoutGamdl)
                            } label: {
                                Label("Gamdl Signed In", systemImage: "checkmark.circle.fill")
                            }.disabled(model.running)
                        } else {
                            Button("Gamdl Sign In…", systemImage: "person.badge.key") {
                                model.signInGamdl()
                            }.disabled(model.running)
                        }
                        if model.ipodVolume != nil {
                            Button("Push Files…", systemImage: "ipod", action: model.pushExistingFilesToIPod)
                                .disabled(model.running)
                        }
                        Button("Add Audio…", systemImage: "plus", action: model.addFiles)
                            .keyboardShortcut("o")
                    case .playlists, .notes:
                        EmptyView()
                    }
                }
            }
            .safeAreaInset(edge: .top) {
                if !model.message.isEmpty || !model.infoBanner.isEmpty {
                    HStack(spacing: 10) {
                        if !model.message.isEmpty {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                            Text(model.message).font(.callout).foregroundStyle(.primary).textSelection(.enabled)
                            Spacer(minLength: 8)
                            Button("Dismiss") { model.message = "" }.controlSize(.small).glassButton()
                        } else {
                            if model.running { ProgressView().controlSize(.small) }
                            else { Image(systemName: "sparkles").foregroundStyle(.tint) }
                            Text(model.infoBanner).font(.callout).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 8)
                            if !model.running {
                                Button { model.infoBanner = "" } label: { Image(systemName: "xmark") }
                                    .buttonStyle(.borderless)
                            }
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .liquidGlassCapsule(tint: model.message.isEmpty ? nil : .red.opacity(0.18))
                    .padding(.horizontal, 20).padding(.top, 8)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if model.playingTrackID != nil {
                    HStack(spacing: 12) {
                        Image(systemName: "waveform")
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(.tint)
                            .font(.title3)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Playing from iPod").font(.caption2).foregroundStyle(.secondary)
                            Text(model.playingTitle).font(.callout.weight(.semibold)).lineLimit(1)
                        }
                        Spacer(minLength: 16)
                        Button("Stop", systemImage: "stop.fill", action: model.stopPlayback)
                            .controlSize(.small)
                            .glassButton(prominent: true)
                    }
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .frame(maxWidth: 520)
                    .liquidGlassCapsule(interactive: true)
                    .padding(.bottom, 14)
                }
            }
        }
        .frame(minWidth: 900, minHeight: 620)
    }
}

// MARK: - 1. Overview, Health, Repair & Snapshots

private struct OverviewView: View {
    @ObservedObject var model: DockModel

    var body: some View {
        if let info = model.deviceInfo {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Liquid Glass Hero Device Card
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 16) {
                            ZStack {
                                Circle()
                                    .fill(.tint.opacity(0.14))
                                    .frame(width: 60, height: 60)
                                Image(systemName: "ipod")
                                    .font(.system(size: 32, weight: .medium))
                                    .symbolRenderingMode(.hierarchical)
                                    .foregroundStyle(.tint)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(info.name).font(.system(size: 28, weight: .bold, design: .rounded))
                                Text([
                                    info.modelNumber.isEmpty ? "Classic Stock iPod" : "Model \(info.modelNumber)",
                                    info.firmwareVersion.isEmpty ? nil : "Firmware \(info.firmwareVersion)",
                                    info.fileSystem
                                ].compactMap { $0 }.joined(separator: " · "))
                                .font(.callout).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }

                        if info.totalBytes > 0 {
                            let used = max(0, info.totalBytes - info.freeBytes)
                            VStack(alignment: .leading, spacing: 6) {
                                ProgressView(value: Double(used), total: Double(info.totalBytes))
                                    .tint(.accentColor)
                                HStack {
                                    Text("Audio: \(formatBytes(info.audioBytes)) · Total Used: \(formatBytes(used))")
                                    Spacer()
                                    Text("\(formatBytes(info.freeBytes)) available of \(formatBytes(info.totalBytes))")
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .contentTransition(.numericText())
                            }
                        }

                        Divider()
                        HStack(spacing: 28) {
                            StatBadge(title: "Songs", value: "\(model.tracks.count)")
                            StatBadge(title: "Audio", value: formatBytes(info.audioBytes))
                            StatBadge(title: "Playlists", value: "\(max(0, model.playlists.count - 1))")
                            StatBadge(title: "Notes", value: "\(model.notes.count)")
                            if !info.serialNumber.isEmpty { StatBadge(title: "Serial", value: info.serialNumber) }
                            if !info.boardName.isEmpty { StatBadge(title: "Hardware", value: info.boardName) }
                        }
                    }
                    .padding(20)
                    .liquidGlassCard(cornerRadius: 22)

                    // Health, Sync & Repair Surface Card
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Health, Sync & Repair", systemImage: "stethoscope")
                            .font(.headline)
                            .symbolRenderingMode(.hierarchical)

                        if let health = model.health {
                            HStack(spacing: 8) {
                                Image(systemName: health.isHealthy ? "checkmark.seal.fill" : "wrench.and.screwdriver.fill")
                                    .foregroundStyle(health.isHealthy ? Color.green : Color.orange)
                                Text(health.isHealthy
                                     ? "iTunesDB is clean, linked, and in sync with iPod_Control/Music."
                                     : "Maintenance items detected on iPod:")
                                    .font(.callout.weight(.medium))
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

                        LiquidGlassBar(spacing: 10) {
                            if let h = model.health, (h.hasPendingPlayCounts || h.pendingOTGCount > 0) {
                                Button("Sync Play Counts & OTG", systemImage: "arrow.triangle.2.circlepath", action: model.syncPlayCountsAndOTG)
                                    .glassButton(prominent: true)
                                    .disabled(model.running)
                            }
                            Button("Repair & Re-index", systemImage: "wrench.adjustable", action: model.repairIPodDatabase)
                                .glassButton(prominent: (model.health?.isHealthy == false))
                                .disabled(model.running)
                            Button("Verify 4G Compatibility", systemImage: "waveform.badge.magnifyingglass", action: model.auditAudioCompatibility)
                                .glassButton()
                                .disabled(model.running || model.tracks.isEmpty)
                            if !model.incompatibleTrackIDs.isEmpty {
                                Button("Convert \(model.incompatibleTrackIDs.count) In-Place", systemImage: "bolt.horizontal.fill", action: model.fixIncompatibleTracksOnIPod)
                                    .glassButton(prominent: true)
                                    .disabled(model.running)
                            }
                        }.padding(.top, 2)
                    }
                    .padding(18)
                    .surfaceCard(cornerRadius: 20)

                    // Database Snapshots Surface Card
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Label("Database Snapshots", systemImage: "clock.arrow.circlepath")
                                    .font(.headline)
                                    .symbolRenderingMode(.hierarchical)
                                Text("Roll back iTunesDB anytime if another tool or unexpected disconnect corrupts the index.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("New Snapshot", systemImage: "plus", action: model.createSnapshotNow)
                                .glassButton()
                                .disabled(model.running)
                        }

                        if model.snapshots.isEmpty {
                            Text("No snapshots saved yet.").font(.callout).foregroundStyle(.secondary)
                        } else {
                            ForEach(model.snapshots.prefix(6)) { snap in
                                Divider()
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(snap.name).font(.callout.weight(.medium))
                                        Text("\(snap.date.formatted(date: .abbreviated, time: .shortened)) · \(formatBytes(snap.sizeBytes))")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button("Reveal") { NSWorkspace.shared.activateFileViewerSelecting([snap.url]) }
                                        .controlSize(.small).glassButton()
                                    Button("Restore") { model.restoreSnapshotNow(snap) }
                                        .controlSize(.small).glassButton().disabled(model.running)
                                }
                            }
                        }
                    }
                    .padding(18)
                    .surfaceCard(cornerRadius: 20)
                }
                .padding(24)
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
            Text(value).font(.headline).contentTransition(.numericText())
        }
    }
}

// MARK: - 2. Music Library Browser

private struct LibraryView: View {
    @ObservedObject var model: DockModel

    var body: some View {
        if model.ipodVolume == nil {
            NoIPodView(model: model)
        } else if model.tracks.isEmpty {
            ContentUnavailableView("iPod Library is Empty", systemImage: "music.note", description: Text("Use 'Add & Download' or 'Push Files…' to put music on your iPod."))
        } else {
            Table(model.filteredTracks, selection: $model.selectedTrackIDs) {
                TableColumn("") { track in
                    Button { model.togglePlay(track) } label: {
                        Image(systemName: !track.fileExists
                              ? "exclamationmark.triangle.fill"
                              : (model.playingTrackID == track.id ? "stop.circle.fill" : "play.circle.fill"))
                            .symbolRenderingMode(.hierarchical)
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
                            .contentTransition(.numericText())
                        if track.stars > 0 {
                            Text(String(repeating: "★", count: track.stars)).font(.caption2).foregroundStyle(.yellow)
                        }
                    }
                }.width(85)
            }
            .searchable(text: $model.librarySearch, prompt: "Search title, artist, album, or genre")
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
                                .symbolRenderingMode(.hierarchical)
                                .foregroundStyle(pl.isMaster ? Color.accentColor : Color.secondary)
                            Text(pl.name).lineLimit(1)
                            Spacer()
                            Text("\(pl.trackIDs.count)")
                                .font(.caption).foregroundStyle(.secondary)
                                .contentTransition(.numericText())
                        }.tag(pl.id)
                    }
                    HStack(spacing: 6) {
                        TextField("New playlist…", text: $model.newPlaylistName)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(makePlaylist)
                        Button("Add", action: makePlaylist)
                            .glassButton(prominent: true)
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
                                Text("\(resolved.count) songs" + (playlist.isMaster ? " · Master Library" : (playlist.isSmart ? " · System / Smart Playlist" : "")))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            LiquidGlassBar(spacing: 8) {
                                if !resolved.isEmpty {
                                    Button("Extract Playlist…", systemImage: "square.and.arrow.up") {
                                        model.extractTracksToMac(resolved)
                                    }.glassButton().disabled(model.running)
                                }
                                if !playlist.isMaster && !playlist.isSmart {
                                    Button("Delete Playlist", systemImage: "trash", role: .destructive) {
                                        model.deleteSelectedPlaylist(playlist)
                                    }.glassButton().disabled(model.running)
                                }
                            }
                        }.padding(16)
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
                                                Image(systemName: model.playingTrackID == track.id ? "stop.circle.fill" : "play.circle.fill")
                                                    .symbolRenderingMode(.hierarchical)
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
            // Liquid Glass Apple Music Input Capsule Bar
            HStack(spacing: 10) {
                Image(systemName: "link").foregroundStyle(.secondary)
                TextField("Paste Apple Music song, album, playlist, or artist URL…", text: $model.urlInput)
                    .textFieldStyle(.plain)
                    .onSubmit(model.addURL)
                Button("Add URL", systemImage: "plus", action: model.addURL)
                    .glassButton(prominent: true)
                    .controlSize(.small)
                    .disabled(model.urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .liquidGlassCard(cornerRadius: 14)

            // Conversion & Sync Settings Surface Card
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Picker("Format", selection: $model.preset) {
                        ForEach(Preset.allCases) { Text($0.rawValue).tag($0) }
                    }.disabled(model.running)
                    if model.preset == .ipod {
                        Text("ALAC · 16-bit · 44.1 kHz · Stereo")
                            .font(.caption).foregroundStyle(.secondary)
                            .padding(.leading, 6)
                    }
                }
                HStack {
                    Text("Mac Output").foregroundStyle(.secondary)
                    Text(model.output.path).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Choose…", action: model.chooseOutput)
                        .controlSize(.small).glassButton().disabled(model.running)
                }.font(.callout)

                Divider()
                HStack(spacing: 18) {
                    if let vol = model.ipodVolume {
                        Toggle("Push to iPod (\(vol.lastPathComponent))", isOn: $model.pushToIPod)
                            .disabled(model.running)
                        if model.jobs.contains(where: { $0.state == "Completed" && !$0.convertedFiles.isEmpty }) {
                            Button("Push Completed Queue", action: model.pushCompletedToIPod)
                                .controlSize(.small).glassButton().disabled(model.running)
                        }
                    } else {
                        Text("Connect an iPod to auto-sync converted queue items.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("Overwrite existing files", isOn: $model.overwrite).disabled(model.running)
                    Toggle("Notify when done", isOn: Binding(
                        get: { model.notifications },
                        set: { v in if v { model.enableNotifications() } else { model.notifications = false } }
                    ))
                }.font(.callout)
            }
            .padding(14)
            .surfaceCard(cornerRadius: 16)

            List {
                if model.jobs.isEmpty {
                    ContentUnavailableView("Queue is Empty", systemImage: "arrow.down.circle", description: Text("Paste Apple Music URLs above or click 'Add Audio…' in the toolbar to convert FLAC, WAV, or M4A folders."))
                }
                ForEach(model.jobs) { job in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: job.state == "Completed" ? "checkmark.circle.fill" : (job.source.isFileURL ? "music.note" : "arrow.down.circle"))
                                .symbolRenderingMode(.hierarchical)
                                .foregroundStyle(job.state == "Completed" ? Color.green : Color.secondary)
                            Text(job.label).fontWeight(.medium)
                            Spacer()
                            Text(job.state).font(.callout).foregroundStyle(.secondary)
                            if let file = job.output {
                                Button("Reveal", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                                    .controlSize(.small).glassButton()
                            }
                            if !model.running {
                                Button { model.jobs.removeAll { $0.id == job.id } } label: { Image(systemName: "xmark") }
                                    .buttonStyle(.borderless).help("Remove from queue")
                            }
                        }
                        if ["Downloading", "Inspecting", "Converting", "Syncing iPod"].contains(job.state) {
                            if let value = job.progress { ProgressView(value: value).tint(.accentColor) }
                            else { ProgressView().progressViewStyle(.linear) }
                        }
                        if !job.status.isEmpty { Text(job.status).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail) }
                        if !job.detail.isEmpty { Text(job.detail).font(.caption).foregroundStyle(.red).textSelection(.enabled) }
                    }.padding(.vertical, 6)
                }
            }
            .listStyle(.inset)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            HStack {
                Text("\(model.jobs.count) items · \(model.jobs.filter { $0.state == "Completed" }.count) completed")
                    .font(.callout).foregroundStyle(.secondary)
                    .contentTransition(.numericText())
                Spacer()
                LiquidGlassBar(spacing: 8) {
                    if model.jobs.contains(where: { $0.state == "Completed" }) {
                        Button("Clear Completed") { model.jobs.removeAll { $0.state == "Completed" } }
                            .glassButton().disabled(model.running)
                    }
                    Button("Retry Failed", action: model.retry)
                        .glassButton()
                        .disabled(model.running || !model.jobs.contains { ["Failed", "Cancelled"].contains($0.state) })
                    if model.running {
                        Button("Cancel", role: .destructive, action: model.cancel)
                            .glassButton()
                    } else {
                        Button("Convert Queue", systemImage: "play.fill", action: model.start)
                            .glassButton(prominent: true)
                            .disabled(!model.jobs.contains { $0.state == "Waiting" })
                    }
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
                            Image(systemName: "doc.plaintext").foregroundStyle(.secondary)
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
                        }.glassButton()
                        Spacer()
                        if let id = model.selectedNoteID, let note = model.notes.first(where: { $0.id == id }) {
                            Button(role: .destructive) {
                                model.deleteNote(note)
                                model.selectedNoteID = nil
                                model.draftNoteTitle = ""; model.draftNoteBody = ""
                            } label: { Image(systemName: "trash") }
                            .glassButton()
                        }
                    }.padding([.horizontal, .bottom], 10)
                }.frame(minWidth: 200, idealWidth: 230, maxWidth: 280)

                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        TextField("Note title", text: $model.draftNoteTitle)
                            .textFieldStyle(.roundedBorder)
                            .font(.headline)
                        let byteCount = model.draftNoteBody.utf8.count
                        Text("\(byteCount) / 4096 bytes")
                            .font(.caption).monospacedDigit()
                            .foregroundStyle(byteCount > 4096 ? Color.orange : Color.secondary)
                            .contentTransition(.numericText())
                        Button("Save to iPod", systemImage: "square.and.arrow.down") {
                            if let saved = model.saveNote(title: model.draftNoteTitle.isEmpty ? "Note" : model.draftNoteTitle, content: model.draftNoteBody) {
                                model.selectedNoteID = saved.id
                            }
                        }
                        .glassButton(prominent: true)
                        .disabled(model.draftNoteTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    if model.draftNoteBody.utf8.count > 4096 {
                        Text("Note: 4th-gen stock iPod firmware truncates individual notes beyond 4 KB (4,096 bytes).")
                            .font(.caption).foregroundStyle(.orange)
                    }
                    TextEditor(text: $model.draftNoteBody)
                        .font(.system(.body, design: .monospaced))
                        .padding(6)
                        .surfaceCard(cornerRadius: 12)
                }.padding(18).frame(maxWidth: .infinity, maxHeight: .infinity)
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
                .symbolRenderingMode(.hierarchical)
        } description: {
            Text("Plug in a classic iPod in Disk Mode / USB storage, or select a mounted volume in /Volumes. You can still download & convert music anytime in 'Add & Download'.")
        } actions: {
            LiquidGlassBar(spacing: 10) {
                Button("Select iPod Volume…", action: model.chooseIPod).glassButton(prominent: true)
                Button("Open Add & Download") { model.section = .addMusic }.glassButton()
            }
        }
    }
}

@main struct GrooveDockApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
            .defaultSize(width: 1040, height: 700)
            .commands { CommandGroup(replacing: .newItem) {} }
    }
}
