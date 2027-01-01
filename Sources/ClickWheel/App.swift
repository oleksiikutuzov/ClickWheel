import SwiftUI
import AppKit

private func formatBytes(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
}

private func formatClock(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds > 0 else { return "0:00" }
    let total = Int(seconds)
    return String(format: "%d:%02d", total / 60, total % 60)
}

private func formatHoursMinutes(_ seconds: Double) -> String {
    let totalMin = Int(max(0, seconds) / 60)
    if totalMin == 0 { return "0 min" }
    if totalMin < 60 { return "\(totalMin) min" }
    let hours = totalMin / 60
    let mins = totalMin % 60
    return mins == 0 ? "\(hours) hr" : "\(hours)h \(mins)m"
}

// MARK: - Liquid Glass Design Helpers (macOS 26+ native with fallback)

private extension Text {
    func compatibleMonospacedDigit() -> Text {
        if #available(macOS 12, *) { return monospacedDigit() }
        return self
    }
}

private func formatDateAndTime(_ date: Date) -> String {
    DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .short)
}

private extension View {
    @ViewBuilder
    func chromeBackground<S: Shape>(_ shape: S, thin: Bool) -> some View {
        if #available(macOS 12, *) {
            background(thin ? Material.ultraThin : Material.regular, in: shape)
        } else {
            background(shape.fill(Color(NSColor.windowBackgroundColor)))
        }
    }

    @ViewBuilder
    func legacyButtonStyle(prominent: Bool) -> some View {
        if #available(macOS 12, *), prominent {
            buttonStyle(.borderedProminent)
        } else {
            buttonStyle(.bordered)
        }
    }

    @ViewBuilder
    func numericTransition() -> some View {
        if #available(macOS 14, *) { contentTransition(.numericText()) } else { self }
    }

    @ViewBuilder
    func hierarchicalSymbol() -> some View {
        if #available(macOS 12, *) { symbolRenderingMode(.hierarchical) } else { self }
    }

    @ViewBuilder
    func selectableText() -> some View {
        if #available(macOS 12, *) { textSelection(.enabled) } else { self }
    }

    @ViewBuilder
    func groupedForm() -> some View {
        if #available(macOS 13, *) { formStyle(.grouped) } else { self }
    }

    @ViewBuilder
    func librarySearchField(text: Binding<String>) -> some View {
        let prompt = "Search title, artist, album, genre, or year"
        if #available(macOS 12, *) {
            searchable(text: text, prompt: Text(prompt))
        } else {
            VStack(spacing: 0) {
                TextField(prompt, text: text)
                    .textFieldStyle(.roundedBorder)
                    .padding()
                self
            }
        }
    }

    @ViewBuilder
    func liquidGlassCapsule(interactive: Bool = false, tint: Color? = nil) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let base = interactive ? Glass.regular.interactive() : Glass.regular
            self.glassEffect(base.tint(tint), in: Capsule())
        } else {
            self.chromeBackground(Capsule(), thin: true)
                .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
        }
        #else
        self.chromeBackground(Capsule(), thin: true)
            .overlay(Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
        #endif
    }

    @ViewBuilder
    func liquidGlassCard(cornerRadius: CGFloat = 18, tint: Color? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self.glassEffect(Glass.regular.tint(tint), in: shape)
        } else {
            self.chromeBackground(shape, thin: false)
                .overlay(shape.strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
        }
        #else
        self.chromeBackground(shape, thin: false)
            .overlay(shape.strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
        #endif
    }

    @ViewBuilder
    func surfaceCard(cornerRadius: CGFloat = 18) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        self.background(shape.fill(Color.primary.opacity(0.035)))
            .overlay(shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))
    }

    @ViewBuilder
    func glassButton(prominent: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            if prominent {
                self.buttonStyle(.glassProminent)
            } else {
                self.buttonStyle(.glass)
            }
        } else {
            legacyButtonStyle(prominent: prominent)
        }
        #else
        legacyButtonStyle(prominent: prominent)
        #endif
    }

    @ViewBuilder
    func liquidGlassTabs() -> some View {
        #if compiler(>=6.4)
        if #available(macOS 27.0, *) {
            self.pickerStyle(.tabs)
                .labelsHidden()
        } else {
            self.pickerStyle(.segmented)
                .labelsHidden()
        }
        #else
        self.pickerStyle(.segmented)
            .labelsHidden()
        #endif
    }

    @ViewBuilder
    func liquidScrollEdge() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            self.scrollEdgeEffectStyle(.soft, for: .vertical)
        } else {
            self
        }
        #else
        self
        #endif
    }
}

private struct LiquidGlassBar<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder var content: () -> Content

    init(spacing: CGFloat = 12, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                HStack(spacing: spacing, content: content)
            }
        } else {
            HStack(spacing: spacing, content: content)
        }
        #else
        HStack(spacing: spacing, content: content)
        #endif
    }
}

// MARK: - Reusable Artwork & Star Rating Views

private struct ArtworkThumbnail: View {
    let image: NSImage?
    let seedTitle: String
    let size: CGFloat
    var cornerRadius: CGFloat = 10

    private var palette: [Color] {
        let hash = abs(seedTitle.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) })
        let sets: [[Color]] = [
            [Color(red: 0.14, green: 0.36, blue: 0.85), Color(red: 0.08, green: 0.72, blue: 0.86)],
            [Color(red: 0.42, green: 0.22, blue: 0.82), Color(red: 0.85, green: 0.32, blue: 0.62)],
            [Color(red: 0.10, green: 0.56, blue: 0.58), Color(red: 0.22, green: 0.78, blue: 0.54)],
            [Color(red: 0.78, green: 0.34, blue: 0.22), Color(red: 0.92, green: 0.62, blue: 0.20)],
            [Color(red: 0.20, green: 0.26, blue: 0.48), Color(red: 0.38, green: 0.52, blue: 0.82)]
        ]
        return sets[hash % sets.count]
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    LinearGradient(colors: palette, startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "opticaldisc.fill")
                        .font(.system(size: size * 0.42, weight: .light))
                        .hierarchicalSymbol()
                        .foregroundColor(.white.opacity(0.82))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5))
    }
}

private struct StarRatingInline: View {
    let stars: Int
    var interactive: Bool = true
    var onSelect: (Int) -> Void = { _ in }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(1...5, id: \.self) { idx in
                if interactive {
                    Button {
                        onSelect(stars == idx ? 0 : idx)
                    } label: {
                        Image(systemName: idx <= stars ? "star.fill" : "star")
                            .font(.system(size: 10.5))
                            .foregroundColor(idx <= stars ? Color.yellow : Color.secondary.opacity(0.32))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Rate \(idx) star\(idx == 1 ? "" : "s")")
                } else if idx <= stars {
                    Image(systemName: "star.fill")
                        .font(.system(size: 10))
                        .foregroundColor(Color.yellow)
                }
            }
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

    private func sidebarCount(for item: DockSection) -> Int? {
        switch item {
        case .overview:
            return nil
        case .library:
            return model.tracks.isEmpty ? nil : model.tracks.count
        case .playlists:
            return model.playlists.count > 1 ? (model.playlists.count - 1) : nil
        case .addMusic:
            let active = model.jobs.filter { ["Waiting", "Downloading", "Inspecting", "Converting", "Syncing iPod"].contains($0.state) }.count
            return active > 0 ? active : nil
        case .notes:
            return model.notes.isEmpty ? nil : model.notes.count
        }
    }

    private var sidebarSelection: Binding<DockSection?> {
        Binding(get: { model.section }, set: { if let section = $0 { model.section = section } })
    }

    private var sidebarView: some View {
        VStack(spacing: 0) {
            List(selection: sidebarSelection) {
                ForEach(DockSection.allCases) { item in
                    HStack(spacing: 8) {
                        Label(item.rawValue, systemImage: item.icon)
                            .hierarchicalSymbol()
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        if let count = sidebarCount(for: item) {
                            Text("\(count)")
                                .font(.caption2.weight(.medium))
                                .compatibleMonospacedDigit()
                                .foregroundColor(.secondary)
                                .numericTransition()
                        }
                    }
                    .padding(.vertical, 3)
                    .tag(item)
                }
            }

            // Floating Liquid Glass Device Dock Card in Sidebar
            VStack(alignment: .leading, spacing: 9) {
                if let info = model.deviceInfo {
                    HStack(spacing: 10) {
                        Image(systemName: "ipod")
                            .font(.system(size: 22, weight: .medium))
                            .hierarchicalSymbol()
                            .foregroundColor(.accentColor)
                        Text(info.name)
                            .font(.callout.weight(.semibold))
                            .lineLimit(1)
                        Spacer(minLength: 6)
                        HStack(spacing: 4) {
                            Button { model.refreshIPod() } label: {
                                Image(systemName: "arrow.clockwise")
                                    .frame(width: 24, height: 24)
                            }
                            .buttonStyle(.borderless).help("Refresh iPod")
                            Button { model.ejectIPod() } label: {
                                Image(systemName: "eject.fill")
                                    .frame(width: 24, height: 24)
                            }
                            .buttonStyle(.borderless).help("Safely eject iPod").disabled(model.running)
                        }
                    }

                    if info.totalBytes > 0 {
                        let used = Double(max(0, info.totalBytes - info.freeBytes))
                        ProgressView(value: used, total: Double(info.totalBytes))
                            .controlSize(.mini)
                            .accentColor(.accentColor)
                    }

                    HStack(spacing: 6) {
                        Text("\(formatBytes(info.freeBytes)) free")
                            .lineLimit(1)
                            .layoutPriority(1)
                            .numericTransition()
                        Spacer(minLength: 6)
                        if let pwr = model.powerStatus {
                            HStack(spacing: 3) {
                                Image(systemName: pwr.symbolName)
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundColor(pwr.isCharging ? Color.green : Color.orange)
                                Text(pwr.batteryPercent.map { "\($0)%" } ?? (pwr.usbCurrentMa.map { "\($0) mA" } ?? "USB"))
                                    .lineLimit(1)
                            }
                            .help(pwr.detailNote)
                        }
                    }
                    .font(.caption2)
                    .foregroundColor(.secondary)
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: "ipod").foregroundColor(.secondary)
                        Text("No iPod Connected").font(.caption.weight(.medium)).foregroundColor(.secondary)
                        Spacer()
                    }
                    Button("Select iPod…", action: model.chooseIPod)
                        .glassButton()
                        .padding(.top, 2)
                        .disabled(model.running)
                }
            }
            .padding(14)
            .liquidGlassCard(cornerRadius: 16)
            .padding(12)
        }
    }

    @ViewBuilder
    private var activeSectionView: some View {
        switch model.section {
        case .overview: OverviewView(model: model)
        case .library: LibraryView(model: model)
        case .playlists: PlaylistsView(model: model)
        case .addMusic: ImportQueueView(model: model)
        case .notes: NotesView(model: model)
        }
    }

    @ViewBuilder
    private var topBannerView: some View {
        if !model.message.isEmpty {
            HStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.red)
                Text(model.message).font(.callout).foregroundColor(.primary).selectableText()
                Spacer(minLength: 12)
                Button("Dismiss") { model.message = "" }.glassButton()
            }
            .padding(.horizontal, 18).padding(.vertical, 11)
            .liquidGlassCapsule(tint: .red.opacity(0.18))
            .padding(.horizontal, 24).padding(.top, 10)
        } else if !model.infoBanner.isEmpty {
            if model.running, let p = model.bannerProgress {
                let clamped = min(1.0, max(0.0, p))
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text(model.infoBanner).font(.callout).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 10)
                        Text("\(Int((clamped * 100).rounded()))%")
                            .font(.caption.weight(.medium))
                            .compatibleMonospacedDigit()
                            .foregroundColor(.secondary)
                        if !model.installingUpdate {
                            Button("Stop") { model.cancel() }
                                .glassButton()
                                .controlSize(.small)
                        }
                    }
                    ProgressView(value: clamped)
                        .accentColor(.accentColor)
                }
                .padding(.horizontal, 18).padding(.vertical, 12)
                .liquidGlassCard(cornerRadius: 16)
                .padding(.horizontal, 24).padding(.top, 10)
            } else {
                HStack(spacing: 12) {
                    if model.running { ProgressView().controlSize(.small) }
                    else { Image(systemName: "sparkles").foregroundColor(.accentColor) }
                    Text(model.infoBanner).font(.callout).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 12)
                    if model.running {
                        if !model.installingUpdate {
                            Button("Stop") { model.cancel() }
                                .glassButton()
                                .controlSize(.small)
                        }
                    } else {
                        Button { model.infoBanner = "" } label: {
                            Image(systemName: "xmark").frame(width: 22, height: 22)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Dismiss banner")
                    }
                }
                .padding(.horizontal, 18).padding(.vertical, 11)
                .liquidGlassCapsule()
                .padding(.horizontal, 24).padding(.top, 10)
            }
        } else if let update = model.availableUpdate, !model.running {
            HStack(spacing: 12) {
                Image(systemName: "arrow.down.circle.fill").foregroundColor(.accentColor)
                Text("ClickWheel \(UpdateManifest.cleanVersion(update.version)) is available")
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                Spacer(minLength: 12)
                Button("Release Notes") { model.openAvailableUpdateReleaseNotes() }
                    .glassButton()
                    .controlSize(.small)
                Button(Updater.canSelfReplace(bundleURL: Bundle.main.bundleURL) ? "Update & Restart" : "Download…") {
                    model.installAvailableUpdate()
                }
                .glassButton(prominent: true)
                .controlSize(.small)
                Button { model.dismissAvailableUpdate() } label: {
                    Image(systemName: "xmark").frame(width: 22, height: 22)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Dismiss update")
            }
            .padding(.horizontal, 18).padding(.vertical, 11)
            .liquidGlassCapsule()
            .padding(.horizontal, 24).padding(.top, 10)
        }
    }

    @ViewBuilder
    private var bottomNowPlayingView: some View {
        if model.isAnythingPlaying {
            RichNowPlayingBar(model: model)
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
        }
    }

    private var detailView: some View {
        activeSectionView
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(model.section.rawValue)
            .navigationSubtitle(subtitleText)
    }

    var body: some View {
        Group {
            if #available(macOS 13, *) {
                NavigationSplitView {
                    sidebarView.navigationSplitViewColumnWidth(min: 215, ideal: 236, max: 270)
                } detail: {
                    detailView
                        .safeAreaInset(edge: .top) { topBannerView }
                        .safeAreaInset(edge: .bottom) { bottomNowPlayingView }
                }
            } else {
                NavigationView {
                    sidebarView.frame(minWidth: 215, idealWidth: 236, maxWidth: 270)
                    VStack(spacing: 0) {
                        topBannerView
                        detailView
                        bottomNowPlayingView
                    }
                }
            }
        }
        .sheet(isPresented: $model.showTagEditor) {
            TagEditorSheet(model: model)
        }
        .sheet(isPresented: $model.showCrateDiggerSheet) {
            CrateDiggerSheet(model: model)
        }
        .onOpenURL { url in
            model.handleDeepLink(url)
        }
        .frame(minWidth: 980, minHeight: 670)
    }
}

// MARK: - Rich Floating Liquid Glass Now Playing Bar & Lyrics Drawer

private struct RichNowPlayingBar: View {
    @ObservedObject var model: DockModel

    var body: some View {
        HStack(spacing: 12) {
            ArtworkThumbnail(image: model.playingArtwork, seedTitle: model.playingTitle, size: 44, cornerRadius: 10)

            VStack(alignment: .leading, spacing: 3) {
                Text(model.playingTitle)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                HStack(spacing: 8) {
                    Text(model.playingSubtitle)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                    if let track = model.playingTrack {
                        StarRatingInline(stars: track.stars) { newStars in
                            model.setTrackStars(track, stars: newStars)
                        }
                    }
                }
            }
            .frame(minWidth: 130, maxWidth: 220, alignment: .leading)

            // Scrubber
            HStack(spacing: 8) {
                Text(formatClock(model.playbackTime))
                    .font(.caption2).compatibleMonospacedDigit().foregroundColor(.secondary)
                    .frame(width: 34, alignment: .trailing)
                Slider(
                    value: Binding(
                        get: { min(model.playbackTime, max(0.1, model.playbackDuration)) },
                        set: { model.seek(to: $0) }
                    ),
                    in: 0...max(0.1, model.playbackDuration)
                )
                .controlSize(.small)
                .frame(minWidth: 80, maxWidth: 210)
                Text(formatClock(model.playbackDuration))
                    .font(.caption2).compatibleMonospacedDigit().foregroundColor(.secondary)
                    .frame(width: 34, alignment: .leading)
            }

            // Transport & Lyrics
            HStack(spacing: 10) {
                Button(action: model.playPrevious) {
                    Image(systemName: "backward.fill").frame(width: 26, height: 26)
                }
                .buttonStyle(.borderless)
                .disabled(!model.canPlayPreviousOrNext && model.playbackTime < 3)
                .accessibilityLabel("Previous Track")

                Button(action: model.togglePauseResume) {
                    Image(systemName: model.isPaused ? "play.fill" : "pause.fill")
                        .font(.title3)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(model.isPaused ? "Play" : "Pause")

                Button { model.playNext() } label: {
                    Image(systemName: "forward.fill").frame(width: 26, height: 26)
                }
                .buttonStyle(.borderless)
                .disabled(!model.canPlayPreviousOrNext)
                .accessibilityLabel("Next Track")

                if model.playingTrackID != nil {
                    Button {
                        model.showLyricsPopover.toggle()
                    } label: {
                        Image(systemName: model.playingLyrics.isEmpty ? "quote.bubble" : "quote.bubble.fill")
                            .foregroundColor(model.playingLyrics.isEmpty ? Color.secondary : Color.accentColor)
                            .frame(width: 26, height: 26)
                    }
                    .buttonStyle(.borderless)
                    .help("View Embedded Lyrics")
                    .accessibilityLabel("Embedded Lyrics")
                    .popover(isPresented: $model.showLyricsPopover, arrowEdge: .top) {
                        LyricsPopoverView(model: model)
                    }
                }

                Button(action: model.stopPlayback) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.secondary)
                        .frame(width: 26, height: 26)
                }
                .buttonStyle(.borderless)
                .help("Stop Playback")
                .accessibilityLabel("Stop Playback")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .frame(maxWidth: 850)
        .liquidGlassCapsule(interactive: true)
    }
}

private struct LyricsPopoverView: View {
    @ObservedObject var model: DockModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.playingTitle).font(.headline).lineLimit(1)
                    Text(model.playingSubtitle).font(.caption).foregroundColor(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                if let track = model.playingTrack, !model.playingLyrics.isEmpty {
                    Button("Send to /Notes", systemImage: "ipod") {
                        model.exportPocketLyricsToNotes(for: [track])
                    }
                    .glassButton(prominent: true)
                    .disabled(model.running)
                }
            }
            Divider()
            if model.playingLyrics.isEmpty {
                EmptyStateView("No Embedded Lyrics", systemImage: "quote.bubble", description: Text("This audio file does not contain embedded ©lyr / USLT lyrics."))
                    .frame(height: 180)
            } else {
                ScrollView {
                    Text(model.playingLyrics)
                        .font(.callout)
                        .selectableText()
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 320)
            }
        }
        .padding(20)
        .frame(width: 390)
    }
}

// MARK: - 1. Overview, Health, Sound Check, Listening Stats & Snapshots

private struct OverviewView: View {
    @ObservedObject var model: DockModel

    var body: some View {
        if let info = model.deviceInfo {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    // Liquid Glass Hero Device Card
                    VStack(alignment: .leading, spacing: 18) {
                        HStack(spacing: 18) {
                            ZStack {
                                Circle()
                                    .fill(Color.accentColor.opacity(0.14))
                                    .frame(width: 62, height: 62)
                                Image(systemName: "ipod")
                                    .font(.system(size: 32, weight: .medium))
                                    .hierarchicalSymbol()
                                    .foregroundColor(.accentColor)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(info.name).font(.system(size: 28, weight: .bold, design: .rounded))
                                let deviceDetails: [String?] = [
                                    info.modelNumber.isEmpty ? "Classic Stock iPod" : "Model \(info.modelNumber)",
                                    info.firmwareVersion.isEmpty ? nil : "Firmware \(info.firmwareVersion)",
                                    info.fileSystem
                                ]
                                Text(deviceDetails.compactMap { $0 }.joined(separator: " · "))
                                .font(.callout).foregroundColor(.secondary)
                            }
                            Spacer()
                        }

                        if info.totalBytes > 0 {
                            let used = max(0, info.totalBytes - info.freeBytes)
                            VStack(alignment: .leading, spacing: 7) {
                                ProgressView(value: Double(used), total: Double(info.totalBytes))
                                    .accentColor(.accentColor)
                                HStack {
                                    Text("Audio: \(formatBytes(info.audioBytes)) · Total Used: \(formatBytes(used))")
                                    Spacer()
                                    Text("\(formatBytes(info.freeBytes)) available of \(formatBytes(info.totalBytes))")
                                }
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .numericTransition()
                            }
                        }

                        Divider()
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 112), spacing: 16, alignment: .leading)],
                            alignment: .leading,
                            spacing: 12
                        ) {
                            StatBadge(title: "Songs", value: "\(model.tracks.count)")
                            StatBadge(title: "Audio", value: formatBytes(info.audioBytes))
                            StatBadge(title: "Playlists", value: "\(max(0, model.playlists.count - 1))")
                            StatBadge(title: "Notes", value: "\(model.notes.count)")
                            if let pwr = model.powerStatus {
                                StatBadge(title: "Power", value: pwr.summaryLabel)
                                    .help(pwr.detailNote)
                            }
                            if !info.serialNumber.isEmpty { StatBadge(title: "Serial", value: info.serialNumber) }
                            if !info.boardName.isEmpty { StatBadge(title: "Hardware", value: info.boardName) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(22)
                    .liquidGlassCard(cornerRadius: 22)

                    // Health, Sound Check, Music.app & 4G Maintenance Card
                    VStack(alignment: .leading, spacing: 14) {
                        Label("Health, Sound Check & Music.app Sync", systemImage: "stethoscope")
                            .font(.headline)
                            .hierarchicalSymbol()

                        if let health = model.health {
                            HStack(spacing: 8) {
                                Image(systemName: health.isHealthy ? "checkmark.seal.fill" : "wrench.and.screwdriver.fill")
                                    .foregroundColor(health.isHealthy ? Color.green : Color.orange)
                                Text(health.isHealthy
                                     ? "iTunesDB is clean, album-linked, and in sync with iPod_Control/Music."
                                     : "Maintenance items detected on iPod:")
                                    .font(.callout.weight(.medium))
                            }
                            if !health.missingTrackIDs.isEmpty {
                                Text("• \(health.missingTrackIDs.count) dead database track\(health.missingTrackIDs.count == 1 ? "" : "s") with missing audio files")
                                    .font(.callout).foregroundColor(.secondary)
                            }
                            if !health.orphanedFiles.isEmpty {
                                Text("• \(health.orphanedFiles.count) orphaned audio file\(health.orphanedFiles.count == 1 ? "" : "s") (\(formatBytes(health.orphanedBytes))) in iPod_Control/Music not indexed in iTunesDB")
                                    .font(.callout).foregroundColor(.secondary)
                            }
                            if health.unlinkedAlbumTracks > 0 {
                                Text("• \(health.unlinkedAlbumTracks) track\(health.unlinkedAlbumTracks == 1 ? "" : "s") missing album table links (blocks macOS Play Counts sync until repaired)")
                                    .font(.callout).foregroundColor(.secondary)
                            }
                            if health.hasPendingPlayCounts || health.pendingOTGCount > 0 {
                                Text("• Unsynced road data: \(health.hasPendingPlayCounts ? "Play Counts & Ratings" : "")\(health.hasPendingPlayCounts && health.pendingOTGCount > 0 ? " + " : "")\(health.pendingOTGCount > 0 ? "\(health.pendingOTGCount) Click Wheel On-The-Go playlist(s)" : "")")
                                    .font(.callout).foregroundColor(.secondary)
                            }
                        }

                        VStack(alignment: .leading, spacing: 10) {
                            LiquidGlassBar(spacing: 12) {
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
                            }

                            LiquidGlassBar(spacing: 12) {
                                Button("Level Sound Check", systemImage: "speaker.wave.2.fill") {
                                    model.levelSoundCheckOnIPod(onlyMissing: true)
                                }
                                .glassButton()
                                .disabled(model.running || model.tracks.isEmpty)

                                Button("Export Pocket Lyrics", systemImage: "music.mic") {
                                    model.exportPocketLyricsToNotes(for: model.tracks)
                                }
                                .glassButton()
                                .disabled(model.running || model.tracks.isEmpty)
                            }
                        }
                        .padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(22)
                    .surfaceCard(cornerRadius: 20)

                    // Apple Music Library Bridge Card
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .top, spacing: 16) {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 8) {
                                    Label("Apple Music Library Bridge", systemImage: "arrow.triangle.2.circlepath.circle.fill")
                                        .font(.headline)
                                        .hierarchicalSymbol()
                                    if let syncedDate = model.lastMusicSyncDate {
                                        Text("· Last synced \(formatDateAndTime(syncedDate))")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }
                                }
                                Text("Treats your iPod like an offline Apple Music download: imports missing tracks to Music.app, removes offline tracks deleted from your library, and syncs Click Wheel +plays, skips, Last Played, ★/Favorites & playlists.")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            LiquidGlassBar(spacing: 10) {
                                Button("Music.app Playlists") {
                                    model.playlistSource = .musicApp
                                    model.reloadMusicAppPlaylists()
                                    model.section = .playlists
                                }
                                .glassButton()

                                if model.musicSyncActive {
                                    Button("Cancel", systemImage: "stop.fill") {
                                        model.cancel()
                                    }
                                    .glassButton()
                                } else {
                                    Button("Sync Now", systemImage: "arrow.triangle.2.circlepath") {
                                        model.syncWithMusicAppNow(silentIfUpToDate: false)
                                    }
                                    .glassButton(prominent: true)
                                    .disabled(model.running)
                                }
                            }
                        }

                        if model.musicSyncActive {
                            VStack(alignment: .leading, spacing: 6) {
                                if let p = model.bannerProgress {
                                    ProgressView(value: min(1.0, max(0.0, p)))
                                        .accentColor(.accentColor)
                                } else {
                                    ProgressView()
                                        .progressViewStyle(.linear)
                                }
                                HStack(spacing: 8) {
                                    Text(model.infoBanner)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer(minLength: 8)
                                    if let p = model.bannerProgress {
                                        Text("\(Int((min(1.0, max(0.0, p)) * 100).rounded()))%")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }
                                }
                            }
                        }

                        Divider()

                        HStack(spacing: 16) {
                            Toggle("Automatically sync on iPod connect & when downloading new music", isOn: $model.autoSyncMusicApp)
                                .font(.callout)
                            Spacer()
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(22)
                    .surfaceCard(cornerRadius: 20)

                    // Pinned Playlists Auto-Sync Card
                    if !model.pinnedPlaylists.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack(spacing: 14) {
                                Label("Pinned Playlists", systemImage: "pin.fill")
                                    .font(.headline)
                                    .hierarchicalSymbol()
                                Spacer()
                                Toggle("Auto-sync when iPod connects", isOn: $model.autoSyncPinnedOnConnect)
                                    .font(.callout)
                                Button("Sync Pinned Now", systemImage: "arrow.triangle.2.circlepath") {
                                    model.syncPinnedPlaylistsNow(silentIfUpToDate: false)
                                }
                                .glassButton(prominent: true)
                                .disabled(model.running)
                            }
                            ForEach(model.pinnedPlaylists) { pin in
                                Divider()
                                HStack(spacing: 12) {
                                    Image(systemName: pin.source == .musicApp ? "music.note.house" : "apple.logo")
                                        .foregroundColor(.secondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(pin.name).font(.callout.weight(.medium))
                                        Text(
                                            (pin.source == .musicApp ? "Music.app Playlist" : "Apple Music Playlist URL")
                                            + (pin.lastSyncedAt.map { " · Last synced \(formatDateAndTime($0))" } ?? " · Not synced yet")
                                        )
                                        .font(.caption).foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    Button("Unpin") { model.removePinned(pin) }
                                        .glassButton()
                                        .disabled(model.running)
                                }
                                .padding(.vertical, 2)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(22)
                        .surfaceCard(cornerRadius: 20)
                    }

                    // iPod Wrapped Listening Stats Card
                    if !model.tracks.isEmpty {
                        ListeningStatsCard(stats: model.stats)
                    }

                    // Database Snapshots Surface Card
                    snapshotsCard
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(28)
            }
            .liquidScrollEdge()
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button("Push Files…", systemImage: "square.and.arrow.down", action: model.pushExistingFilesToIPod)
                        .disabled(model.running)
                    Button("Select Volume…", systemImage: "externaldrive", action: model.chooseIPod)
                        .disabled(model.running)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Eject", systemImage: "eject.fill", action: model.ejectIPod)
                        .disabled(model.running)
                }
            }
        } else {
            NoIPodView(model: model)
        }
    }

    @ViewBuilder
    private var snapshotsCard: some View {
        let visibleSnapshots = model.showAllSnapshots ? model.snapshots : Array(model.snapshots.prefix(3))
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 3) {
                    Label("Database Snapshots", systemImage: "clock.arrow.circlepath")
                        .font(.headline)
                        .hierarchicalSymbol()
                    Text("Auto-saved daily on change and before sync, delete, repair, or restore. Keeps the latest 20 automatic backups.")
                        .font(.caption).foregroundColor(.secondary)
                }
                Spacer()
                LiquidGlassBar(spacing: 10) {
                    Button("Open Folder", systemImage: "folder", action: model.openSnapshotsFolder)
                        .glassButton()
                    Button("New Snapshot", systemImage: "plus", action: model.createSnapshotNow)
                        .glassButton()
                        .disabled(model.running)
                }
            }

            if model.snapshots.isEmpty {
                Text("No snapshots saved yet.").font(.callout).foregroundColor(.secondary)
            } else {
                ForEach(visibleSnapshots) { snap in
                    Divider()
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(snap.name).font(.callout.weight(.medium))
                            Text("\(formatDateAndTime(snap.date)) · \(formatBytes(snap.sizeBytes))")
                                .font(.caption).foregroundColor(.secondary)
                        }
                        Spacer()
                        HStack(spacing: 10) {
                            Button("Restore") { model.restoreSnapshotNow(snap) }
                                .glassButton()
                                .disabled(model.running)
                            if !snap.isInitialBackup {
                                Button {
                                    model.deleteSnapshotNow(snap)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .glassButton()
                                .disabled(model.running)
                                .help("Delete snapshot")
                                .accessibilityLabel("Delete snapshot \(snap.name)")
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }

                if model.snapshots.count > 3 {
                    Divider()
                    Button {
                        model.showAllSnapshots.toggle()
                    } label: {
                        Label(
                            model.showAllSnapshots ? "Show Fewer" : "Show All (\(model.snapshots.count))",
                            systemImage: model.showAllSnapshots ? "chevron.up" : "chevron.down"
                        )
                        .font(.callout)
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(22)
        .surfaceCard(cornerRadius: 20)
    }
}

private struct ListeningStatsCard: View {
    let stats: IPodListeningStats

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Click Wheel Listening Stats", systemImage: "chart.bar.xaxis")
                    .font(.headline)
                    .hierarchicalSymbol()
                Spacer()
                Text("Library runtime: \(formatHoursMinutes(stats.totalLibrarySeconds))")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 112), spacing: 16, alignment: .leading)],
                alignment: .leading,
                spacing: 12
            ) {
                StatBadge(title: "Total Plays", value: "\(stats.totalPlays)")
                StatBadge(title: "Time Listened", value: formatHoursMinutes(stats.totalListeningSeconds))
                StatBadge(title: "Songs Played", value: "\(stats.playedTracksCount) / \(stats.totalTracks)")
                StatBadge(title: "Rated ★", value: "\(stats.ratedTracksCount)")
                StatBadge(title: "Sound Check", value: "\(stats.soundCheckTracksCount) / \(stats.totalTracks)")
                if stats.audiobookTracksCount > 0 {
                    StatBadge(title: "Audiobooks", value: "\(stats.audiobookTracksCount)")
                }
            }

            Divider()

            HStack(alignment: .top, spacing: 24) {
                RankedListColumn(heading: "Top Artists", items: stats.topArtists)
                RankedListColumn(heading: "Top Albums", items: stats.topAlbums)
                if !stats.topTracks.isEmpty {
                    RankedListColumn(heading: "Most Played Songs", items: stats.topTracks)
                } else if !stats.topGenres.isEmpty {
                    RankedListColumn(heading: "Genres", items: stats.topGenres)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(22)
        .surfaceCard(cornerRadius: 20)
    }
}

private struct RankedListColumn: View {
    let heading: String
    let items: [IPodRankedStat]

    var maxMetric: Double {
        let maxPlays = Double(items.map(\.plays).max() ?? 0)
        if maxPlays > 0 { return maxPlays }
        return Double(max(1, items.map(\.trackCount).max() ?? 1))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(heading).font(.subheadline.weight(.semibold)).foregroundColor(.secondary)
            if items.isEmpty {
                Text("No plays yet").font(.caption).foregroundColor(.secondary)
            } else {
                ForEach(Array(items.prefix(5).enumerated()), id: \.element.id) { idx, item in
                    let metric = item.plays > 0 ? Double(item.plays) : Double(item.trackCount)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("\(idx + 1). \(item.title)")
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            Text(item.plays > 0 ? "\(item.plays) plays" : "\(item.trackCount) songs")
                                .font(.caption2).compatibleMonospacedDigit().foregroundColor(.secondary)
                        }
                        GeometryReader { geo in
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(Color.accentColor.opacity(0.28))
                                .frame(width: max(6, geo.size.width * CGFloat(metric / maxMetric)), height: 4)
                        }
                        .frame(height: 4)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct StatBadge: View {
    let title: String
    let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundColor(.secondary)
            Text(value).font(.headline).numericTransition()
        }
    }
}

// MARK: - 2. Music Library Browser (Songs Table, Album Cover Grid, 3-Pane Column Browser)

private struct LibraryView: View {
    @ObservedObject var model: DockModel

    var body: some View {
        if model.ipodVolume == nil {
            NoIPodView(model: model)
        } else if model.tracks.isEmpty {
            EmptyStateView("iPod Library is Empty", systemImage: "music.note", description: Text("Use 'Add & Download' or 'Push Files…' to put music on your iPod."))
        } else {
            Group {
                switch model.libraryViewMode {
                case .songs:
                    if model.filteredTracks.isEmpty {
                        EmptyStateView.search(text: model.librarySearch)
                    } else {
                        TrackTableView(model: model, tracks: model.filteredTracks)
                    }
                case .albums:
                    AlbumBrowserContainer(model: model)
                case .columns:
                    ColumnBrowserView(model: model)
                }
            }
            .librarySearchField(text: $model.librarySearch)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("View", selection: $model.libraryViewMode) {
                        ForEach(LibraryViewMode.allCases) { mode in
                            Label(mode.rawValue, systemImage: mode.icon).tag(mode)
                        }
                    }
                    .liquidGlassTabs()
                    .onChange(of: model.libraryViewMode) { _ in model.selectedAlbumKey = nil }
                }

                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Picker("Filter", selection: $model.libraryFilter) {
                            ForEach(LibraryFilter.allCases) { Text($0.rawValue).tag($0) }
                        }
                        Divider()
                        Picker("Sort", selection: $model.librarySort) {
                            ForEach(LibrarySort.allCases) { Text($0.rawValue).tag($0) }
                        }
                    } label: {
                        Label(
                            model.libraryFilter == .all ? "Filter & Sort" : model.libraryFilter.rawValue,
                            systemImage: model.libraryFilter == .all ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill"
                        )
                    }
                }

                ToolbarItemGroup(placement: .primaryAction) {
                    if !model.selectedTrackIDs.isEmpty {
                        Button("Edit Tags…", systemImage: "tag") {
                            model.openTagEditor(for: model.selectedTrackIDs)
                        }.disabled(model.running)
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
                        Button {
                            model.deleteTracksFromIPod(model.selectedTrackIDs)
                        } label: { Label("Remove from iPod", systemImage: "trash") }.disabled(model.running)
                    }
                }
            }
        }
    }
}

private struct TrackTableView: View {
    @ObservedObject var model: DockModel
    let tracks: [IPodTrack]

    var body: some View {
        if #available(macOS 13, *) {
            trackTable
        } else {
            List(selection: $model.selectedTrackIDs) {
                ForEach(tracks) { track in
                    HStack {
                        Button { model.togglePlay(track, queue: tracks) } label: {
                            Image(systemName: model.playingTrackID == track.id && !model.isPaused
                                  ? "pause.circle.fill" : "play.circle.fill")
                        }
                        .buttonStyle(.borderless)
                        .disabled(!track.fileExists)
                        VStack(alignment: .leading) {
                            Text(track.title).lineLimit(1)
                            Text([track.artist, track.album].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Text(track.durationFormatted).foregroundColor(.secondary)
                        StarRatingInline(stars: track.stars) { model.setTrackStars(track, stars: $0) }
                    }
                    .tag(track.id)
                    .contextMenu { TrackContextMenu(model: model, ids: [track.id], queue: tracks) }
                }
            }
        }
    }

    @available(macOS 13, *)
    private var trackTable: some View {
        Table(tracks, selection: $model.selectedTrackIDs) {
            TableColumn("") { track in
                Button { model.togglePlay(track, queue: tracks) } label: {
                    Image(systemName: !track.fileExists
                          ? "exclamationmark.triangle.fill"
                          : (model.playingTrackID == track.id && !model.isPaused ? "pause.circle.fill" : "play.circle.fill"))
                        .hierarchicalSymbol()
                        .foregroundColor(!track.fileExists ? Color.orange : (model.playingTrackID == track.id ? Color.accentColor : Color.secondary))
                }.buttonStyle(.borderless).disabled(!track.fileExists)
            }.width(28)

            TableColumn("Title") { track in
                HStack(spacing: 6) {
                    Text(track.title).lineLimit(1)
                    if track.isAudiobookMode {
                        Image(systemName: "book.closed.fill")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .help("Audiobook Mode (Remember Position & Skip Shuffle)")
                    }
                    if let scText = SoundCheck.formattedDB(track.soundCheck) {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.caption2)
                            .foregroundColor(.secondary.opacity(0.75))
                            .help("Sound Check: \(scText)")
                    }
                }
            }

            TableColumn("Artist", value: \.artist)
            TableColumn("Album", value: \.album)

            TableColumn("Time") { track in
                Text(track.durationFormatted).compatibleMonospacedDigit().foregroundColor(.secondary)
            }.width(55)

            TableColumn("Plays") { track in
                Text("\(track.playCount)")
                    .compatibleMonospacedDigit()
                    .foregroundColor(.secondary)
                    .numericTransition()
            }.width(52)

            TableColumn("Rating") { track in
                StarRatingInline(stars: track.stars) { newStars in
                    model.setTrackStars(track, stars: newStars)
                }
            }.width(82)
        }
        .contextMenu(forSelectionType: UInt32.self) { ids in
            TrackContextMenu(model: model, ids: ids, queue: tracks)
        } primaryAction: { ids in
            if let first = ids.first, let track = tracks.first(where: { $0.id == first }) {
                model.playTrack(track, queue: tracks)
            }
        }
    }
}

private struct TrackContextMenu: View {
    @ObservedObject var model: DockModel
    let ids: Set<UInt32>
    let queue: [IPodTrack]

    var body: some View {
        if let first = ids.first, let track = model.tracks.first(where: { $0.id == first }) {
            Button(model.playingTrackID == first && !model.isPaused ? "Pause" : "Play") {
                model.togglePlay(track, queue: queue)
            }
        }
        if !ids.isEmpty {
            Button(ids.count == 1 ? "Edit Metadata & Tags…" : "Batch Edit \(ids.count) Songs…") {
                model.openTagEditor(for: ids)
            }
            Menu("Rate ★") {
                Button("No Rating") {
                    model.setStars(0, for: ids)
                }
                Divider()
                ForEach(1...5, id: \.self) { stars in
                    Button(String(repeating: "★", count: stars)) {
                        model.setStars(stars, for: ids)
                    }
                }
            }
            .disabled(model.running)
            Button("Toggle Audiobook Mode (Bookmark + Skip Shuffle)") {
                model.toggleAudiobookMode(for: ids)
            }
            Button("Level Sound Check") {
                model.levelSoundCheckOnIPod(onlyMissing: false, subsetIDs: ids)
            }
            Button("Send Lyrics to iPod /Notes") {
                model.exportPocketLyricsToNotes(for: model.tracks.filter { ids.contains($0.id) })
            }
            if !model.userPlaylists.isEmpty {
                Menu("Add to Playlist") {
                    ForEach(model.userPlaylists) { pl in
                        Button(pl.name) { model.addTracks(Array(ids), to: pl) }
                    }
                }
            }
            Divider()
            Button("Extract to Mac…") {
                model.extractTracksToMac(model.tracks.filter { ids.contains($0.id) })
            }
            if ids.count == 1, let first = ids.first, let fURL = model.tracks.first(where: { $0.id == first })?.fileURL {
                Button("Reveal Raw File on iPod") {
                    NSWorkspace.shared.activateFileViewerSelecting([fURL])
                }
            }
            Divider()
            Button("Remove Offline Copy from iPod…") {
                model.deleteTracksFromIPod(ids)
            }
        }
    }
}

private struct AlbumBrowserContainer: View {
    @ObservedObject var model: DockModel

    var selectedAlbum: AlbumGroup? {
        guard let key = model.selectedAlbumKey else { return nil }
        return model.albumGroups.first { $0.id == key }
    }

    var body: some View {
        if let album = selectedAlbum {
            AlbumDetailView(model: model, album: album)
        } else {
            let groups = model.albumGroups
            if groups.isEmpty {
                EmptyStateView.search(text: model.librarySearch)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 164, maximum: 210), spacing: 22)], spacing: 24) {
                        ForEach(groups) { group in
                            Button {
                                model.selectedAlbumKey = group.id
                            } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    ZStack(alignment: .bottomTrailing) {
                                        ArtworkThumbnail(
                                            image: model.albumArtwork[group.id],
                                            seedTitle: "\(group.artist)-\(group.title)",
                                            size: 164,
                                            cornerRadius: 14
                                        )
                                        .shadow(color: .black.opacity(0.16), radius: 8, y: 4)

                                        Button {
                                            if let first = group.tracks.first(where: \.fileExists) {
                                                model.playTrack(first, queue: group.tracks)
                                            }
                                        } label: {
                                            Image(systemName: "play.fill")
                                                .font(.caption.weight(.bold))
                                                .padding(9)
                                                .liquidGlassCapsule()
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("Play \(group.title)")
                                        .padding(10)
                                    }
                                    Text(group.title)
                                        .font(.callout.weight(.semibold))
                                        .lineLimit(1)
                                        .foregroundColor(.primary)
                                    Text(group.artist)
                                        .font(.caption)
                                        .lineLimit(1)
                                        .foregroundColor(.secondary)
                                    Text([
                                        group.year > 0 ? "\(group.year)" : nil,
                                        "\(group.tracks.count) song\(group.tracks.count == 1 ? "" : "s")"
                                    ].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption2)
                                    .foregroundColor(.secondary.opacity(0.8))
                                }
                                .frame(width: 164, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            .onAppear { model.requestAlbumArtwork(for: group) }
                        }
                    }
                    .padding(28)
                }
                .liquidScrollEdge()
            }
        }
    }
}

private struct AlbumDetailView: View {
    @ObservedObject var model: DockModel
    let album: AlbumGroup

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                Button {
                    model.selectedAlbumKey = nil
                } label: {
                    Label("All Albums", systemImage: "chevron.left")
                        .font(.callout.weight(.medium))
                }
                .glassButton()

                HStack(alignment: .center, spacing: 20) {
                    ArtworkThumbnail(
                        image: model.albumArtwork[album.id],
                        seedTitle: "\(album.artist)-\(album.title)",
                        size: 132,
                        cornerRadius: 16
                    )
                    .shadow(color: .black.opacity(0.2), radius: 10, y: 5)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(album.title).font(.system(size: 26, weight: .bold, design: .rounded))
                        Text(album.artist).font(.title3).foregroundColor(.accentColor)
                        Text([
                            album.genre.isEmpty ? nil : album.genre,
                            album.year > 0 ? "\(album.year)" : nil,
                            "\(album.tracks.count) songs",
                            album.totalDurationFormatted
                        ].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundColor(.secondary)

                        VStack(alignment: .leading, spacing: 8) {
                            LiquidGlassBar(spacing: 10) {
                                Button("Play Album", systemImage: "play.fill") {
                                    if let first = album.tracks.first(where: \.fileExists) {
                                        model.playTrack(first, queue: album.tracks)
                                    }
                                }.glassButton(prominent: true)

                                Button("Edit Album Tags…", systemImage: "tag") {
                                    model.openTagEditor(for: Set(album.tracks.map(\.id)))
                                }.glassButton().disabled(model.running)

                                Button("Extract Album…", systemImage: "square.and.arrow.up") {
                                    model.extractTracksToMac(album.tracks)
                                }.glassButton().disabled(model.running)
                            }
                            LiquidGlassBar(spacing: 10) {
                                Button("Pocket Lyrics", systemImage: "music.mic") {
                                    model.exportPocketLyricsToNotes(for: album.tracks)
                                }.glassButton().disabled(model.running)

                                Button("AI Liner Notes", systemImage: "sparkles") {
                                    model.generateAILinerNotes(subject: "\(album.artist) — \(album.title)", matchingTracks: album.tracks)
                                }.glassButton().disabled(model.running || model.aiGenerating)
                            }
                        }.padding(.top, 8)
                    }
                    Spacer()
                }
            }
            .padding(24)
            .onAppear { model.requestAlbumArtwork(for: album) }

            Divider()

            List {
                ForEach(album.tracks) { track in
                    HStack(spacing: 14) {
                        Text(track.trackNumber > 0 ? "\(track.trackNumber)" : "–")
                            .font(.caption).compatibleMonospacedDigit().foregroundColor(.secondary)
                            .frame(width: 24, alignment: .trailing)

                        Button { model.togglePlay(track, queue: album.tracks) } label: {
                            Image(systemName: model.playingTrackID == track.id && !model.isPaused ? "pause.circle.fill" : "play.circle.fill")
                                .hierarchicalSymbol()
                                .foregroundColor(model.playingTrackID == track.id ? Color.accentColor : Color.secondary)
                        }.buttonStyle(.borderless).disabled(!track.fileExists)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(track.title).fontWeight(.medium)
                            if track.artist.caseInsensitiveCompare(album.artist) != .orderedSame {
                                Text(track.artist).font(.caption).foregroundColor(.secondary)
                            }
                        }
                        Spacer()
                        if track.playCount > 0 {
                            Text("\(track.playCount) plays")
                                .font(.caption2).compatibleMonospacedDigit().foregroundColor(.secondary)
                        }
                        StarRatingInline(stars: track.stars) { newStars in
                            model.setTrackStars(track, stars: newStars)
                        }
                        Text(track.durationFormatted)
                            .font(.caption).compatibleMonospacedDigit().foregroundColor(.secondary)
                            .frame(width: 44, alignment: .trailing)
                        Button {
                            model.openTagEditor(for: [track.id])
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .foregroundColor(.secondary)
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(.borderless)
                        .help("Edit Track Metadata")
                    }
                    .padding(.vertical, 5)
                }
            }
        }
    }
}

private struct ColumnBrowserView: View {
    @ObservedObject var model: DockModel

    var body: some View {
        VSplitView {
            HStack(spacing: 0) {
                BrowserFilterPane(
                    title: "Genres",
                    allLabel: "All Genres (\(model.availableGenres.count))",
                    items: model.availableGenres,
                    selection: Binding(
                        get: { model.columnGenre },
                        set: { newVal in
                            model.columnGenre = newVal
                            model.columnArtist = ""
                            model.columnAlbum = ""
                        }
                    )
                )
                Divider()
                BrowserFilterPane(
                    title: "Artists",
                    allLabel: "All Artists (\(model.availableColumnArtists.count))",
                    items: model.availableColumnArtists,
                    selection: Binding(
                        get: { model.columnArtist },
                        set: { newVal in
                            model.columnArtist = newVal
                            model.columnAlbum = ""
                        }
                    )
                )
                Divider()
                BrowserFilterPane(
                    title: "Albums",
                    allLabel: "All Albums (\(model.availableColumnAlbums.count))",
                    items: model.availableColumnAlbums,
                    selection: $model.columnAlbum
                )
            }
            .frame(minHeight: 150, idealHeight: 195, maxHeight: 260)

            TrackTableView(model: model, tracks: model.filteredTracks)
                .frame(minHeight: 240)
        }
    }
}

private struct BrowserFilterPane: View {
    let title: String
    let allLabel: String
    let items: [String]
    @Binding var selection: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            Divider()
            List(selection: Binding<String?>(
                get: { selection },
                set: { selection = $0 ?? "" }
            )) {
                Text(allLabel).fontWeight(.medium).tag("")
                ForEach(items, id: \.self) { item in
                    Text(item).lineLimit(1).tag(item)
                }
            }
            .listStyle(.plain)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Tag & Metadata Editor Sheet

private struct TagEditorSheet: View {
    @ObservedObject var model: DockModel

    var isSingle: Bool { model.editingTrackIDs.count == 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "tag.fill")
                    .font(.title2)
                    .foregroundColor(.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isSingle ? "Edit Track Metadata" : "Batch Edit \(model.editingTrackIDs.count) Songs")
                        .font(.title3.bold())
                    Text(isSingle
                         ? "Changes are written directly to iTunesDB and linked to your iPod's Album table."
                         : "Blank text fields are left unchanged on each individual song.")
                        .font(.caption).foregroundColor(.secondary)
                }
                Spacer()
            }

            Form {
                if isSingle {
                    TextField("Title", text: $model.editTitle)
                }
                TextField("Artist", text: $model.editArtist)
                TextField("Album", text: $model.editAlbum)
                TextField("Album Artist", text: $model.editAlbumArtist)
                HStack(spacing: 12) {
                    TextField("Genre", text: $model.editGenre)
                    TextField("Year", text: $model.editYear)
                        .frame(width: 110)
                }
                TextField("Composer", text: $model.editComposer)

                HStack(spacing: 14) {
                    if isSingle {
                        TextField("Track #", text: $model.editTrackNumber).frame(width: 90)
                    }
                    TextField("Total Tracks", text: $model.editTotalTracks).frame(width: 110)
                    TextField("Disc #", text: $model.editDiscNumber).frame(width: 90)
                    TextField("Total Discs", text: $model.editTotalDiscs).frame(width: 110)
                }

                HStack {
                    Text("Rating")
                    Spacer()
                    if model.editStars < 0 {
                        Text("Mixed").font(.caption).foregroundColor(.secondary)
                    }
                    StarRatingInline(stars: max(0, model.editStars)) { newStars in
                        model.editStars = newStars
                    }
                    if model.editStars > 0 {
                        Button("Clear") { model.editStars = 0 }
                            .controlSize(.mini).buttonStyle(.borderless)
                    }
                }

                if isSingle {
                    Toggle("Part of a Compilation", isOn: Binding(
                        get: { model.editCompilation ?? false },
                        set: { model.editCompilation = $0 }
                    ))
                    Toggle("Audiobook / Mix Mode (Remember playback position & skip on shuffle)", isOn: Binding(
                        get: { model.editAudiobookMode ?? false },
                        set: { model.editAudiobookMode = $0 }
                    ))
                } else {
                    HStack {
                        Text("Part of a Compilation")
                        Spacer()
                        Picker("Compilation", selection: $model.editCompilation) {
                            Text("Keep").tag(Bool?.none)
                            Text("Off").tag(Bool?.some(false))
                            Text("On").tag(Bool?.some(true))
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 190)
                    }
                    HStack {
                        Text("Audiobook / Mix Mode")
                        Spacer()
                        Picker("Audiobook / Mix Mode", selection: $model.editAudiobookMode) {
                            Text("Keep").tag(Bool?.none)
                            Text("Off").tag(Bool?.some(false))
                            Text("On").tag(Bool?.some(true))
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 190)
                    }
                }
            }
            .groupedForm()

            HStack(spacing: 12) {
                Spacer()
                Button("Cancel") { model.showTagEditor = false }
                    .keyboardShortcut(.cancelAction)
                    .glassButton()
                Button("Save to iPod", action: model.saveTagEdits)
                    .keyboardShortcut(.defaultAction)
                    .glassButton(prominent: true)
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 510)
    }
}

// MARK: - 3. Playlists Manager (iPod + Music.app Library + Pinned Auto-Sync + AI Crate Digger)

private struct PlaylistsView: View {
    @ObservedObject var model: DockModel

    var selectedPlaylist: IPodPlaylist? {
        model.playlists.first { $0.id == model.selectedPlaylistID } ?? model.playlists.first
    }

    var selectedMusicAppPlaylist: MusicAppPlaylist? {
        model.musicAppPlaylists.first { $0.id == model.selectedMusicAppPlaylistID } ?? model.musicAppPlaylists.first
    }

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 0) {
                Picker("Source", selection: $model.playlistSource) {
                    Label("iPod", systemImage: "ipod").tag(PlaylistSidebarSource.ipod)
                    Label("Music.app", systemImage: "music.note.house").tag(PlaylistSidebarSource.musicApp)
                }
                .liquidGlassTabs()
                .padding(12)
                .frame(maxWidth: .infinity)
                .onChange(of: model.playlistSource) { newSrc in
                    if newSrc == .musicApp && model.musicAppPlaylists.isEmpty {
                        model.reloadMusicAppPlaylists()
                    }
                }
                Divider()

                if model.playlistSource == .ipod {
                    List(model.playlists, selection: $model.selectedPlaylistID) { pl in
                        HStack {
                            Image(systemName: pl.isMaster ? "ipod" : (pl.isSmart ? "gearshape" : "music.note.list"))
                                .hierarchicalSymbol()
                                .foregroundColor(pl.isMaster ? Color.accentColor : Color.secondary)
                            Text(pl.name).lineLimit(1)
                            Spacer()
                            Text("\(pl.trackIDs.count)")
                                .font(.caption).foregroundColor(.secondary)
                                .numericTransition()
                        }
                        .padding(.vertical, 2)
                        .tag(pl.id)
                    }
                    Divider()
                    HStack(spacing: 10) {
                        TextField("New playlist…", text: $model.newPlaylistName, onCommit: makePlaylist)
                            .textFieldStyle(.roundedBorder)
                            .disabled(model.ipodVolume == nil)
                        Button("Add", action: makePlaylist)
                            .glassButton(prominent: true)
                            .disabled(model.ipodVolume == nil || model.newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.running)
                    }.padding(12)
                } else {
                    List(model.musicAppPlaylists, selection: $model.selectedMusicAppPlaylistID) { mpl in
                        HStack(spacing: 8) {
                            Image(systemName: model.isPinned(mpl) ? "pin.fill" : "music.note.house")
                                .foregroundColor(model.isPinned(mpl) ? Color.accentColor : Color.secondary)
                            Text(mpl.name).lineLimit(1)
                            Spacer()
                            Text("\(mpl.tracks.count)")
                                .font(.caption).foregroundColor(.secondary)
                        }
                        .padding(.vertical, 2)
                        .tag(mpl.id)
                    }
                    Divider()
                    HStack(spacing: 10) {
                        Toggle("Auto-sync pins", isOn: $model.autoSyncPinnedOnConnect)
                            .font(.caption)
                        Spacer()
                        Button("Reload", systemImage: "arrow.clockwise", action: model.reloadMusicAppPlaylists)
                            .glassButton()
                    }.padding(12)
                }
            }
            .frame(minWidth: 230, idealWidth: 258, maxWidth: 315)
            .onAppear {
                if model.playlistSource == .musicApp && model.musicAppPlaylists.isEmpty {
                    model.reloadMusicAppPlaylists()
                }
            }

            if model.playlistSource == .ipod {
                if model.ipodVolume == nil {
                    NoIPodView(model: model)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let playlist = selectedPlaylist {
                        let trackMap = Dictionary(uniqueKeysWithValues: model.tracks.map { ($0.id, $0) })
                        let resolved = playlist.trackIDs.compactMap { trackMap[$0] }
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 16) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(playlist.name).font(.title2.bold())
                                    Text("\(resolved.count) songs" + (playlist.isMaster ? " · Master Library" : (playlist.isSmart ? " · System / Smart Playlist" : "")))
                                        .font(.caption).foregroundColor(.secondary)
                                }
                                Spacer()
                                LiquidGlassBar(spacing: 12) {
                                    if let first = resolved.first(where: \.fileExists) {
                                        Button("Play", systemImage: "play.fill") {
                                            model.playTrack(first, queue: resolved)
                                        }.glassButton(prominent: true)
                                    }
                                    if !resolved.isEmpty {
                                        Button("Extract Playlist…", systemImage: "square.and.arrow.up") {
                                            model.extractTracksToMac(resolved)
                                        }.glassButton().disabled(model.running)
                                    }
                                    if !playlist.isMaster && !playlist.isSmart {
                                        Button {
                                            model.playlistPendingDelete = playlist
                                        } label: { Label("Delete Playlist", systemImage: "trash") }.glassButton().disabled(model.running)
                                    }
                                }
                            }
                            .padding(.horizontal, 22)
                            .padding(.vertical, 18)
                            Divider()

                            if resolved.isEmpty {
                                EmptyStateView("Empty Playlist", systemImage: "music.note.list", description: Text("Right-click songs in Music Library, switch to 'Music.app' to sync a Mac playlist, or click 'AI Crate Digger…' in the toolbar."))
                            } else {
                                List {
                                    ForEach(Array(playlist.trackIDs.enumerated()), id: \.offset) { index, tid in
                                        if let track = trackMap[tid] {
                                            HStack(spacing: 14) {
                                                Text("\(index + 1)").font(.caption).compatibleMonospacedDigit().foregroundColor(.secondary).frame(width: 26, alignment: .trailing)
                                                Button { model.togglePlay(track, queue: resolved) } label: {
                                                    Image(systemName: !track.fileExists
                                                          ? "exclamationmark.triangle.fill"
                                                          : (model.playingTrackID == track.id && !model.isPaused ? "pause.circle.fill" : "play.circle.fill"))
                                                        .hierarchicalSymbol()
                                                        .foregroundColor(!track.fileExists ? Color.orange : (model.playingTrackID == track.id ? Color.accentColor : Color.secondary))
                                                }.buttonStyle(.borderless).disabled(!track.fileExists)
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(track.title).fontWeight(.medium)
                                                    Text("\(track.artist) · \(track.album)").font(.caption).foregroundColor(.secondary)
                                                }
                                                Spacer()
                                                StarRatingInline(stars: track.stars) { newStars in
                                                    model.setTrackStars(track, stars: newStars)
                                                }
                                                Text(track.durationFormatted).font(.caption).compatibleMonospacedDigit().foregroundColor(.secondary)
                                                if !playlist.isMaster && !playlist.isSmart {
                                                    Button { model.removeTrackAtOffset(index, from: playlist) } label: {
                                                        Image(systemName: "minus.circle")
                                                            .foregroundColor(.secondary)
                                                            .frame(width: 24, height: 24)
                                                    }.buttonStyle(.borderless).help("Remove from playlist").accessibilityLabel("Remove from playlist")
                                                }
                                            }.padding(.vertical, 5)
                                        }
                                    }
                                }
                            }
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        EmptyStateView("No Playlists", systemImage: "text.badge.plus")
                    }
                } else {
                    if let mpl = selectedMusicAppPlaylist {
                        let pinned = model.isPinned(mpl)
                        let existingIPodPL = model.ipodVolume == nil ? nil : model.playlists.first {
                            !$0.isMaster && !$0.isSmart && $0.name.caseInsensitiveCompare(mpl.name) == .orderedSame
                        }
                        let syncPlan: PlaylistSyncPlan? = model.ipodVolume == nil ? nil : MusicAppBridge.planPlaylistSync(
                            musicTracks: mpl.tracks,
                            existingIPodTracks: model.tracks,
                            existingPlaylist: existingIPodPL
                        )
                        let isFullySynced = syncPlan.map { $0.missingOffsets.isEmpty && !$0.needsOrderUpdate } ?? false
                        let needsOrderOnly = syncPlan.map { $0.missingOffsets.isEmpty && $0.needsOrderUpdate } ?? false
                        let missingCount = syncPlan?.missingOffsets.count ?? mpl.tracks.count
                        let onIPodCount = syncPlan?.existingTrackIDByOffset.count ?? 0
                        let headerSubtitle: String = {
                            guard let plan = syncPlan else {
                                return "\(mpl.tracks.count) song\(mpl.tracks.count == 1 ? "" : "s") · \(mpl.localCount) local DRM-free · \(mpl.cloudCount) Apple Music cloud"
                            }
                            let localReadyCount = plan.missingOffsets.filter { mpl.tracks[$0].isLocalDRMFree }.count
                            let cloudMissingCount = plan.missingOffsets.count - localReadyCount
                            var parts = ["\(mpl.tracks.count) song\(mpl.tracks.count == 1 ? "" : "s")"]
                            if isFullySynced {
                                parts.append("All on iPod")
                                if mpl.localCount > 0 { parts.append("\(mpl.localCount) saved on Mac") }
                            } else if needsOrderOnly {
                                parts.append("\(onIPodCount) on iPod")
                                parts.append("Playlist order out of sync")
                            } else {
                                parts.append("\(onIPodCount) on iPod")
                                if localReadyCount > 0 { parts.append("\(localReadyCount) local ready") }
                                if cloudMissingCount > 0 { parts.append("\(cloudMissingCount) to download") }
                            }
                            return parts.joined(separator: " · ")
                        }()
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 16) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(mpl.name).font(.title2.bold())
                                    Text(headerSubtitle)
                                        .font(.caption).foregroundColor(.secondary)
                                }
                                Spacer()
                                LiquidGlassBar(spacing: 12) {
                                    Button(pinned ? "Pinned" : "Pin Auto-Sync", systemImage: pinned ? "pin.slash" : "pin.fill") {
                                        model.togglePin(mpl)
                                    }
                                    .glassButton()

                                    if isFullySynced {
                                        Button("Synced to iPod", systemImage: "checkmark.circle.fill") {}
                                            .glassButton(prominent: false)
                                            .disabled(true)
                                            .help("All tracks and playlist order match your connected iPod.")
                                    } else if needsOrderOnly {
                                        Button("Update Playlist on iPod", systemImage: "ipod") {
                                            model.syncMusicAppPlaylist(mpl)
                                        }
                                        .glassButton(prominent: true)
                                        .disabled(model.running || model.ipodVolume == nil)
                                    } else {
                                        let syncLabel = (onIPodCount > 0 && missingCount > 0) ? "Sync \(missingCount) New to iPod" : "Sync to iPod"
                                        Button(syncLabel, systemImage: "ipod") {
                                            model.syncMusicAppPlaylist(mpl)
                                        }
                                        .glassButton(prominent: true)
                                        .disabled(model.running || model.ipodVolume == nil)
                                    }
                                }
                            }
                            .padding(.horizontal, 22)
                            .padding(.vertical, 18)
                            Divider()

                            List {
                                ForEach(Array(mpl.tracks.enumerated()), id: \.offset) { idx, mTrack in
                                    let onIPod = syncPlan?.existingTrackIDByOffset[idx] != nil
                                    HStack(spacing: 14) {
                                        Text("\(idx + 1)").font(.caption).compatibleMonospacedDigit().foregroundColor(.secondary).frame(width: 26, alignment: .trailing)
                                        if onIPod {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.caption)
                                                .foregroundColor(Color.green)
                                                .help(mTrack.isLocalDRMFree ? "On iPod & saved DRM-free on Mac" : "Already on iPod")
                                        } else if mTrack.isLocalDRMFree {
                                            Image(systemName: "internaldrive")
                                                .font(.caption)
                                                .foregroundColor(Color(red: 0.19, green: 0.69, blue: 0.69))
                                                .help("Local DRM-free file on Mac (ready to copy to iPod)")
                                        } else {
                                            Image(systemName: "icloud.and.arrow.down")
                                                .font(.caption)
                                                .foregroundColor(Color.accentColor)
                                                .help("Apple Music cloud track (will download via gamdl on sync)")
                                        }
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(mTrack.title).fontWeight(.medium)
                                            Text("\(mTrack.artist) · \(mTrack.album)").font(.caption).foregroundColor(.secondary)
                                        }
                                        Spacer()
                                        if mTrack.stars > 0 {
                                            StarRatingInline(stars: mTrack.stars, interactive: false)
                                        }
                                    }
                                    .padding(.vertical, 4)
                                }
                            }
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        EmptyStateView(
                            "No Music.app Playlists Found",
                            systemImage: "music.note.house",
                            description: Text("Create playlists in macOS Music.app and click Reload to browse or pin them for your iPod.")
                        )
                    }
                }
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if model.ipodVolume != nil {
                    Button("AI Crate Digger…", systemImage: "sparkles") {
                        model.showCrateDiggerSheet = true
                    }
                    .disabled(model.running || model.aiGenerating || model.tracks.isEmpty)
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                if model.ipodVolume != nil && !model.pinnedPlaylists.isEmpty {
                    Button("Sync Pinned (\(model.pinnedPlaylists.count))", systemImage: "pin.fill") {
                        model.syncPinnedPlaylistsNow(silentIfUpToDate: false)
                    }
                    .disabled(model.running)
                }
                if model.ipodVolume != nil {
                    Button("Import M3U…", systemImage: "square.and.arrow.down", action: model.importM3UPlaylist)
                        .disabled(model.running)
                }
            }
        }
        .alert(item: $model.playlistPendingDelete) { playlist in
            Alert(title: Text("Delete Playlist?"),
                  message: Text("Delete '\(playlist.name)' from your iPod? Songs remain in your library."),
                  primaryButton: .destructive(Text("Delete")) { model.deleteSelectedPlaylist(playlist) },
                  secondaryButton: .cancel())
        }
    }

    private func makePlaylist() {
        let name = model.newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        model.createPlaylist(name: name)
        model.newPlaylistName = ""
    }
}

private struct CrateDiggerSheet: View {
    @ObservedObject var model: DockModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.title2)
                    .foregroundColor(.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("On-Device AI Crate Digger")
                        .font(.title3.bold())
                    Text("Builds a Click Wheel playlist privately on your Mac from the \(model.tracks.count) songs already on your iPod.")
                        .font(.caption).foregroundColor(.secondary)
                }
                Spacer()
            }

            if !model.intelligenceState.isReady {
                Text(model.intelligenceState.statusText)
                    .font(.callout)
                    .foregroundColor(.orange)
            }

            TextField("Describe a playlist vibe (e.g. 'Upbeat 2000s songs under 4 minutes')…", text: $model.crateDiggerPrompt, onCommit: model.runCrateDiggerPlaylist)
                .textFieldStyle(.roundedBorder)

            HStack(spacing: 8) {
                ForEach(["Late-night chill", "High-energy drive", "Unplayed hidden gems"], id: \.self) { chip in
                    Button(chip) { model.crateDiggerPrompt = chip }
                        .glassButton()
                }
            }

            HStack(spacing: 12) {
                if model.aiGenerating {
                    ProgressView().controlSize(.small)
                    Text("Curating tracks on-device…").font(.caption).foregroundColor(.secondary)
                }
                Spacer()
                Button("Cancel") { model.showCrateDiggerSheet = false }
                    .keyboardShortcut(.cancelAction)
                    .glassButton()
                Button("Create iPod Playlist", systemImage: "sparkles", action: model.runCrateDiggerPlaylist)
                    .keyboardShortcut(.defaultAction)
                    .glassButton(prominent: true)
                    .disabled(model.crateDiggerPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.aiGenerating || !model.intelligenceState.isReady)
            }
        }
        .padding(24)
        .frame(width: 520)
    }
}

// MARK: - 4. Add & Download (Apple Music Search + On-Device AI DJ + Transfer Queue)

private struct CatalogQueueButton: View {
    @ObservedObject var model: DockModel
    let item: CatalogItem
    var playlistName: String? = nil

    var body: some View {
        if let job = model.queueJob(for: item), !["Failed", "Cancelled"].contains(job.state) {
            if job.state == "Completed" {
                Button {} label: {
                    Label(job.pushedToIPod ? "On iPod" : "Downloaded", systemImage: "checkmark.circle.fill")
                }
                .glassButton()
                .disabled(true)
            } else {
                Button {} label: {
                    Label("In Queue", systemImage: "checkmark")
                }
                .glassButton()
                .disabled(true)
            }
        } else {
            Button("+ Queue") {
                model.queueCatalogItem(item, startImmediately: false, playlistName: playlistName)
            }
            .glassButton()
        }
    }
}

private struct ImportQueueView: View {
    @ObservedObject var model: DockModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                LiquidGlassBar(spacing: 12) {
                    Picker("Mode", selection: $model.addPane) {
                        Label("Apple Music Search", systemImage: "magnifyingglass").tag(AddMusicPane.search)
                        Label("On-Device AI DJ", systemImage: "sparkles").tag(AddMusicPane.aiDJ)
                        Label(
                            model.jobs.isEmpty ? "Transfer Queue" : "Transfer Queue (\(model.jobs.count))",
                            systemImage: "arrow.down.circle"
                        ).tag(AddMusicPane.queue)
                    }
                    .liquidGlassTabs()
                    .fixedSize(horizontal: true, vertical: false)

                    if model.isQueueActivelyRunning && model.addPane != .queue {
                        Button("View Live Queue", systemImage: "arrow.down.circle") { model.addPane = .queue }
                            .glassButton(prominent: true)
                    }
                }
                Spacer()
            }
            .frame(minHeight: 34)

            Group {
                switch model.addPane {
                case .search:
                    CatalogSearchView(model: model)
                case .aiDJ:
                    AIDiscoveryView(model: model)
                case .queue:
                    TransferQueuePane(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    if model.gamdlAuthenticated {
                        Button("Sign In Again…") { model.signInGamdl(again: true) }
                        Button("Log Out", action: model.logoutGamdl)
                    } else {
                        Button("Sign In…") { model.signInGamdl() }
                    }
                    Divider()
                    Button("Choose Virtual Environment…", action: model.chooseGamdlVirtualEnvironment)
                    Button("Reset Virtual Environment", action: model.resetGamdlVirtualEnvironment)
                } label: {
                    Label(model.gamdlAuthenticated ? "Gamdl Signed In" : "Gamdl",
                          systemImage: model.gamdlAuthenticated ? "checkmark.circle.fill" : "person.badge.key")
                }
                .disabled(model.running)
            }
            ToolbarItemGroup(placement: .primaryAction) {
                if model.ipodVolume != nil {
                    Button("Push Files…", systemImage: "ipod", action: model.pushExistingFilesToIPod)
                        .disabled(model.running)
                }
                Button("Add Audio…", systemImage: "plus", action: model.addFiles)
                    .keyboardShortcut("o")
            }
        }
    }
}

private struct AIDiscoveryView: View {
    @ObservedObject var model: DockModel

    private let starterPrompts = [
        "Something new, fun and groovy — not too boring",
        "Hidden-gem 2000s electronic albums",
        "Warm late-night instrumental records",
        "Upbeat indie & dance albums based on my Top Played"
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LiquidGlassBar(spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles").foregroundColor(.accentColor)
                    TextField("Ask for a mood or vibe (e.g. 'I want something new — fun, groovy, and not too boring')…", text: $model.aiPrompt, onCommit: model.runAIDiscovery)
                        .textFieldStyle(.plain)
                    if !model.aiPrompt.isEmpty {
                        Button { model.aiPrompt = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .liquidGlassCapsule(interactive: true)

                Picker("Entity", selection: $model.aiEntity) {
                    ForEach(CatalogEntity.allCases) { Text($0.rawValue).tag($0) }
                }
                .liquidGlassTabs()
                .fixedSize(horizontal: true, vertical: false)

                Button("Suggest", systemImage: "sparkles", action: model.runAIDiscovery)
                    .glassButton(prominent: true)
                    .disabled(model.aiPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.aiGenerating)
            }

            HStack(spacing: 16) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(model.intelligenceState.isReady ? Color.green : Color.orange)
                        .frame(width: 7, height: 7)
                    Text(model.intelligenceState.statusText)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Spacer()

                Toggle("Auto-download & copy to iPod", isOn: $model.aiAutoDownload)
                    .font(.callout)
                HStack(spacing: 6) {
                    Image(systemName: "music.note.list")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    TextField("Playlist (optional)", text: $model.aiTargetPlaylist)
                        .textFieldStyle(.plain)
                        .font(.callout)
                        .frame(width: 130)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .liquidGlassCapsule(interactive: true)
                .help("Optional iPod playlist name for downloaded AI picks")
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LiquidGlassBar(spacing: 10) {
                    ForEach(starterPrompts, id: \.self) { prompt in
                        Button(prompt) {
                            model.aiPrompt = prompt
                            model.runAIDiscovery()
                        }
                        .glassButton()
                        .disabled(model.aiGenerating)
                    }
                }
            }

            if model.aiGenerating {
                Spacer()
                VStack(spacing: 12) {
                    ProgressView("Thinking on-device & verifying on Apple Music…")
                    Text("Uses macOS FoundationModels locally + your iPod listening stats—nothing sent to third-party AI APIs.")
                        .font(.caption).foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity)
                Spacer()
            } else if model.aiPicks.isEmpty {
                EmptyStateView(
                    "On-Device AI Music Curator",
                    systemImage: "sparkles",
                    description: Text("Describe what you're in the mood for above. ClickWheel reads your Click Wheel listening stats locally, verifies real releases on Apple Music, and can download & copy them straight onto your iPod.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack {
                    Text("\(model.aiPicks.count) verified picks not yet on your iPod")
                        .font(.callout.weight(.medium)).foregroundColor(.secondary)
                    Spacer()
                    Button(model.pushToIPod && model.ipodVolume != nil ? "Download & Copy All to iPod" : "Download All",
                           systemImage: "arrow.down.circle.fill",
                           action: model.downloadAllAIPicks)
                        .glassButton(prominent: true)
                        .disabled(model.running)
                }

                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(model.aiPicks) { pick in
                            let item = pick.catalogItem
                            let targetPlaylist = {
                                let pl = model.aiTargetPlaylist.trimmingCharacters(in: .whitespacesAndNewlines)
                                return pl.isEmpty ? nil : pl
                            }()
                            HStack(spacing: 16) {
                                ArtworkThumbnail(
                                    image: item.artworkURL.flatMap { model.remoteArtwork[$0] },
                                    seedTitle: "\(item.artist)-\(item.title)",
                                    size: 62,
                                    cornerRadius: 12
                                )

                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 8) {
                                        Text(item.title).font(.headline).lineLimit(1)
                                        Text(item.kind == .album ? "ALBUM" : "SONG")
                                            .font(.system(size: 9, weight: .bold))
                                            .padding(.horizontal, 7).padding(.vertical, 2)
                                            .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                                            .foregroundColor(.accentColor)
                                    }
                                    Text("\(item.artist)" + (item.year.isEmpty ? "" : " · \(item.year)") + (item.genre.isEmpty ? "" : " · \(item.genre)"))
                                        .font(.callout).foregroundColor(.secondary).lineLimit(1)
                                    Text(pick.reason)
                                        .font(.caption)
                                        .foregroundColor(.primary.opacity(0.85))
                                        .lineLimit(2)
                                }

                                Spacer(minLength: 14)

                                LiquidGlassBar(spacing: 10) {
                                    if item.previewURL != nil {
                                        Button {
                                            model.toggleCatalogPreview(item)
                                        } label: {
                                            Label(
                                                model.playingCatalogID == item.id && !model.isPaused ? "Pause" : "Preview",
                                                systemImage: model.playingCatalogID == item.id && !model.isPaused ? "pause.fill" : "play.fill"
                                            )
                                        }
                                        .glassButton()
                                    }
                                    CatalogQueueButton(model: model, item: item, playlistName: targetPlaylist)

                                    Button(model.pushToIPod && model.ipodVolume != nil ? "Send to iPod" : "Download", systemImage: "arrow.down.circle.fill") {
                                        model.queueCatalogItem(item, startImmediately: true, playlistName: targetPlaylist)
                                    }
                                    .glassButton(prominent: true)
                                    .disabled(model.running)
                                }
                            }
                            .padding(16)
                            .surfaceCard(cornerRadius: 16)
                            .onAppear { model.requestRemoteArtwork(for: item.artworkURL) }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .liquidScrollEdge()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct CatalogSearchView: View {
    @ObservedObject var model: DockModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            LiquidGlassBar(spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundColor(.secondary)
                    TextField("Search albums, songs, or artists on Apple Music…", text: $model.catalogQuery, onCommit: model.performCatalogSearch)
                        .textFieldStyle(.plain)
                    if !model.catalogQuery.isEmpty {
                        Button {
                            model.catalogQuery = ""
                            model.catalogHasSearched = false
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .liquidGlassCapsule(interactive: true)

                Picker("Entity", selection: $model.catalogEntity) {
                    ForEach(CatalogEntity.allCases) { Text($0.rawValue).tag($0) }
                }
                .liquidGlassTabs()
                .fixedSize(horizontal: true, vertical: false)
                .onChange(of: model.catalogEntity) { _ in
                    if !model.catalogQuery.trimmingCharacters(in: .whitespaces).isEmpty {
                        model.performCatalogSearch()
                    }
                }

                Button("Search", systemImage: "magnifyingglass", action: model.performCatalogSearch)
                    .glassButton(prominent: true)
                    .disabled(model.catalogQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.catalogSearching)
            }

            if model.catalogSearching {
                Spacer()
                VStack(spacing: 12) {
                    ProgressView("Searching Apple Music catalog…")
                    Button("Cancel", action: model.cancelCatalogSearch)
                        .glassButton()
                }
                .frame(maxWidth: .infinity)
                Spacer()
            } else if model.catalogResults.isEmpty {
                if model.catalogHasSearched && !model.catalogQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    EmptyStateView.search(text: model.catalogQuery)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    EmptyStateView(
                        "Browse Apple Music Catalog",
                        systemImage: "music.quarternote.3",
                        description: Text("Search any artist, album, or song above to preview tracks and send lossless 16-bit / 44.1 kHz ALAC straight to your iPod via gamdl.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(model.catalogResults) { item in
                            HStack(spacing: 16) {
                                ArtworkThumbnail(
                                    image: item.artworkURL.flatMap { model.remoteArtwork[$0] },
                                    seedTitle: "\(item.artist)-\(item.title)",
                                    size: 58,
                                    cornerRadius: 11
                                )

                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 8) {
                                        Text(item.title).font(.headline).lineLimit(1)
                                        Text(item.kind == .album ? "ALBUM" : "SONG")
                                            .font(.system(size: 9, weight: .bold))
                                            .padding(.horizontal, 7).padding(.vertical, 2)
                                            .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                                            .foregroundColor(.accentColor)
                                    }
                                    Text(item.kind == .song && !item.album.isEmpty ? "\(item.artist) · \(item.album)" : item.artist)
                                        .font(.callout).foregroundColor(.secondary).lineLimit(1)
                                    Text([
                                        item.genre.isEmpty ? nil : item.genre,
                                        item.year.isEmpty ? nil : item.year,
                                        item.kind == .album && item.trackCount > 0 ? "\(item.trackCount) songs" : nil,
                                        item.durationFormatted.isEmpty ? nil : item.durationFormatted
                                    ].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption2).foregroundColor(.secondary.opacity(0.85))
                                }

                                Spacer(minLength: 14)

                                LiquidGlassBar(spacing: 10) {
                                    if item.previewURL != nil {
                                        Button {
                                            model.toggleCatalogPreview(item)
                                        } label: {
                                            Label(
                                                model.playingCatalogID == item.id && !model.isPaused ? "Pause" : "Preview",
                                                systemImage: model.playingCatalogID == item.id && !model.isPaused ? "pause.fill" : "play.fill"
                                            )
                                        }
                                        .glassButton()
                                    }
                                    CatalogQueueButton(model: model, item: item)

                                    Button(model.pushToIPod && model.ipodVolume != nil ? "Send to iPod" : "Download", systemImage: "arrow.down.circle.fill") {
                                        model.queueCatalogItem(item, startImmediately: true)
                                    }
                                    .glassButton(prominent: true)
                                    .disabled(model.running)
                                }
                            }
                            .padding(16)
                            .surfaceCard(cornerRadius: 16)
                            .onAppear { model.requestRemoteArtwork(for: item.artworkURL) }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .liquidScrollEdge()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct TransferQueuePane: View {
    @ObservedObject var model: DockModel

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            LiquidGlassBar(spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "link").foregroundColor(.secondary)
                    TextField("Paste Apple Music song, album, playlist, or artist URL (playlists auto-sync to iPod)…", text: $model.urlInput, onCommit: model.addURL)
                        .textFieldStyle(.plain)
                    if !model.urlInput.isEmpty {
                        Button { model.urlInput = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .liquidGlassCapsule(interactive: true)

                if model.urlInput.lowercased().contains("/playlist/") {
                    Button("Pin Auto-Sync", systemImage: "pin.fill", action: model.pinCurrentURLInputIfPlaylist)
                        .glassButton()
                }
                Button("Add URL", systemImage: "plus", action: model.addURL)
                    .glassButton(prominent: true)
                    .disabled(model.urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Picker("Format", selection: $model.preset) {
                        ForEach(Preset.allCases) { Text($0.rawValue).tag($0) }
                    }.disabled(model.running)
                    if model.preset == .ipod {
                        Text("ALAC · 16-bit · 44.1 kHz · Stereo")
                            .font(.caption).foregroundColor(.secondary)
                    }
                }
                HStack(spacing: 12) {
                    Text("Mac Output").foregroundColor(.secondary)
                    Text(model.output.path).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 12)
                    Button("Choose…", action: model.chooseOutput)
                        .glassButton().disabled(model.running)
                }.font(.callout)

                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 16) {
                        if let vol = model.ipodVolume {
                            Toggle("Push to iPod (\(vol.lastPathComponent))", isOn: $model.pushToIPod)
                                .disabled(model.running)
                            if model.jobs.contains(where: { $0.state == "Completed" && !$0.convertedFiles.isEmpty }) {
                                let unpushed = model.unpushedCompletedCount
                                Button(unpushed > 0 ? "Push Unsynced (\(unpushed))" : "Re-push Completed", action: model.pushCompletedToIPod)
                                    .glassButton(prominent: unpushed > 0)
                                    .disabled(model.running)
                            }
                        } else {
                            Text("Queue saves automatically—gather or download items anytime, then connect your iPod to push.")
                                .font(.caption).foregroundColor(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 20) {
                        Toggle("Sound Check", isOn: $model.autoSoundCheck)
                            .disabled(model.running)
                            .help("Compute EBU R128 volume leveling for iPod Sound Check")
                        Toggle("Overwrite", isOn: $model.overwrite).disabled(model.running)
                        Toggle("Notify", isOn: Binding(
                            get: { model.notifications },
                            set: { v in if v { model.enableNotifications() } else { model.notifications = false } }
                        ))
                        Spacer(minLength: 0)
                    }
                }.font(.callout)
            }
            .padding(18)
            .surfaceCard(cornerRadius: 18)

            List {
                if model.jobs.isEmpty {
                    EmptyStateView("Queue is Empty", systemImage: "arrow.down.circle", description: Text("Search in 'Apple Music Search', paste URLs above, or click 'Add Audio…' in the toolbar."))
                }
                ForEach(model.jobs) { job in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            Image(systemName: job.state == "Completed" ? "checkmark.circle.fill" : (job.source.isFileURL ? "music.note" : "arrow.down.circle"))
                                .hierarchicalSymbol()
                                .foregroundColor(job.state == "Completed" ? Color.green : Color.secondary)
                            Text(job.label).fontWeight(.medium)
                            Spacer(minLength: 12)
                            Text(job.state).font(.callout).foregroundColor(.secondary)
                            if let file = job.output {
                                Button("Reveal", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                                    .glassButton()
                            }
                            if !model.running {
                                Button { model.removeJob(job.id) } label: {
                                    Image(systemName: "xmark").frame(width: 24, height: 24)
                                }
                                .buttonStyle(.borderless)
                                .help("Remove from queue")
                                .accessibilityLabel("Remove from queue")
                            }
                        }
                        if ["Downloading", "Inspecting", "Converting", "Syncing iPod"].contains(job.state) {
                            if let value = job.progress { ProgressView(value: value).accentColor(.accentColor) }
                            else { ProgressView().progressViewStyle(.linear) }
                        }
                        if !job.status.isEmpty { Text(job.status).font(.caption).foregroundColor(.secondary).lineLimit(1).truncationMode(.tail) }
                        if !job.detail.isEmpty { Text(job.detail).font(.caption).foregroundColor(.red).selectableText() }
                    }.padding(.vertical, 8)
                }
            }
            .listStyle(.inset)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

            HStack(spacing: 14) {
                Text("\(model.jobs.count) items · \(model.jobs.filter { $0.state == "Completed" }.count) completed")
                    .font(.callout).foregroundColor(.secondary)
                    .numericTransition()
                Spacer()
                LiquidGlassBar(spacing: 12) {
                    if model.jobs.contains(where: { $0.state == "Completed" }) {
                        Button("Clear Completed", action: model.clearCompletedJobs)
                            .glassButton().disabled(model.running)
                    }
                    Button("Retry Failed", action: model.retry)
                        .glassButton()
                        .disabled(model.running || !model.jobs.contains { ["Failed", "Cancelled"].contains($0.state) })
                    if model.running {
                        Button("Cancel", action: model.cancel)
                            .glassButton()
                    } else {
                        Button("Start Queue", systemImage: "play.fill", action: model.start)
                            .glassButton(prominent: true)
                            .disabled(!model.jobs.contains { $0.state == "Waiting" })
                    }
                }
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - 5. 4th-Gen Notes & Pocket Lyrics Manager (/Notes)

private struct NotesView: View {
    @ObservedObject var model: DockModel

    var body: some View {
        if model.ipodVolume == nil {
            NoIPodView(model: model)
        } else {
            HSplitView {
                VStack(alignment: .leading, spacing: 0) {
                    List(model.notes, selection: Binding(
                        get: { model.selectedNoteID },
                        set: { model.requestSelectNote($0) }
                    )) { note in
                        HStack {
                            Image(systemName: note.name.lowercased().hasPrefix("lyrics/") ? "music.mic" : "doc.plaintext")
                                .foregroundColor(note.name.lowercased().hasPrefix("lyrics/") ? Color.accentColor : Color.secondary)
                            Text(note.name).lineLimit(1)
                        }
                        .padding(.vertical, 2)
                        .tag(note.id)
                    }
                    Divider()
                    HStack(spacing: 10) {
                        Button("New Note", systemImage: "plus") {
                            model.requestNewNote()
                        }.glassButton()
                        Spacer()
                        if let id = model.selectedNoteID, let note = model.notes.first(where: { $0.id == id }) {
                            Button {
                                model.notePendingDelete = note
                            } label: { Image(systemName: "trash") }
                            .glassButton()
                            .accessibilityLabel("Delete note")
                        }
                    }.padding(12)
                }.frame(minWidth: 220, idealWidth: 252, maxWidth: 310)

                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 14) {
                        TextField("Note title (or folder/title)", text: $model.draftNoteTitle)
                            .textFieldStyle(.roundedBorder)
                            .font(.headline)

                        if !model.tracks.isEmpty {
                            Menu("Insert Song Link", systemImage: "link.badge.plus") {
                                ForEach(model.tracks.prefix(40)) { track in
                                    Button("\(track.title) — \(track.artist)") {
                                        model.insertSongLinkInDraft(track)
                                    }
                                }
                            }
                            .glassButton()
                        }

                        let byteCount = model.draftNoteBody.utf8.count
                        Text("\(byteCount) / 4096 bytes")
                            .font(.caption).compatibleMonospacedDigit()
                            .foregroundColor(byteCount > 4096 ? Color.orange : Color.secondary)
                            .numericTransition()

                        Button("Save to iPod", systemImage: "square.and.arrow.down") {
                            if let saved = model.saveNote(title: model.draftNoteTitle.isEmpty ? "Note" : model.draftNoteTitle, content: model.draftNoteBody) {
                                model.selectedNoteID = saved.id
                            }
                        }
                        .glassButton(prominent: true)
                        .disabled(model.draftNoteTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    if model.draftNoteBody.utf8.count > 4096 {
                        Text("Note: 4th-gen stock iPod firmware truncates individual notes beyond 4 KB (4,096 bytes). 'Generate Pocket Lyrics' splits long lyrics automatically.")
                            .font(.caption).foregroundColor(.orange)
                    }
                    TextEditor(text: $model.draftNoteBody)
                        .font(.system(.body, design: .monospaced))
                        .padding(10)
                        .surfaceCard(cornerRadius: 14)
                }.padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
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
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Generate Pocket Lyrics", systemImage: "music.mic") {
                        model.exportPocketLyricsToNotes(for: model.tracks)
                    }.disabled(model.running || model.tracks.isEmpty)
                }
            }
            .background(
                Color.clear.alert(item: $model.notePendingDelete) { note in
                    Alert(title: Text("Delete Note?"),
                          message: Text("Delete '\(note.name)' from your iPod?"),
                          primaryButton: .destructive(Text("Delete")) {
                              model.deleteNote(note)
                              model.selectedNoteID = nil
                              model.draftNoteTitle = ""
                              model.draftNoteBody = ""
                          },
                          secondaryButton: .cancel())
                }
            )
            .alert(isPresented: Binding(
                get: { model.pendingNoteSwitchTarget != nil },
                set: { _ in }
            )) {
                Alert(title: Text("Discard Unsaved Changes?"),
                      message: Text("You have unsaved edits in the current note."),
                      primaryButton: .destructive(Text("Discard Changes"), action: model.confirmDiscardNoteChanges),
                      secondaryButton: .cancel(Text("Keep Editing")) {
                          model.pendingNoteSwitchTarget = nil
                      })
            }
        }
    }
}

private struct EmptyStateView: View {
    let title: String
    let systemImage: String
    let description: Text?

    init(_ title: String, systemImage: String, description: Text? = nil) {
        self.title = title
        self.systemImage = systemImage
        self.description = description
    }

    static func search(text: String) -> some View {
        EmptyStateView("No Results for “\(text)”", systemImage: "magnifyingglass")
    }

    var body: some View {
        if #available(macOS 14, *) {
            ContentUnavailableView {
                Label(title, systemImage: systemImage)
            } description: {
                description
            }
        } else {
            VStack(spacing: 8) {
                Image(systemName: systemImage).font(.largeTitle).foregroundColor(.secondary)
                Text(title).font(.headline)
                description?.foregroundColor(.secondary)
            }
            .multilineTextAlignment(.center)
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private struct NoIPodView: View {
    @ObservedObject var model: DockModel
    var body: some View {
        VStack(spacing: 8) {
            EmptyStateView("Connect Your iPod", systemImage: "ipod",
                           description: Text("Plug in a classic iPod in Disk Mode / USB storage, or select a mounted volume in /Volumes. You can still search Apple Music & convert audio anytime in 'Add & Download'."))
                .fixedSize(horizontal: false, vertical: true)
            LiquidGlassBar(spacing: 14) {
                Button("Select iPod Volume…", action: model.chooseIPod).glassButton(prominent: true)
                Button("Open Add & Download") { model.section = .addMusic }.glassButton()
            }
            .padding(.top, 6)
        }
    }
}

private struct TelemetryMenuToggle: View {
    @AppStorage(Telemetry.enabledDefaultsKey) private var telemetryEnabled = true

    var body: some View {
        Toggle("Share Anonymous Usage Data", isOn: $telemetryEnabled)
    }
}

struct ClickWheelApp: App {
    var body: some Scene {
        WindowGroup { ContentView().frame(idealWidth: 1100, idealHeight: 740) }
            .commands {
                CommandGroup(replacing: .newItem) {}
                CommandGroup(after: .appInfo) {
                    Button("Check for Updates…") {
                        NotificationCenter.default.post(name: Updater.checkForUpdatesNotification, object: nil)
                    }
                    Divider()
                    TelemetryMenuToggle()
                }
            }
    }
}

@main enum ClickWheelEntry {
    @MainActor static func main() {
        let args = CommandLine.arguments
        if AgentBridge.shouldRunHeadless(arguments: args) {
            Task.detached(priority: .userInitiated) {
                _ = await AgentBridge.runHeadlessIfRequested(arguments: args)
                fflush(stdout)
                fflush(stderr)
                Foundation.exit(0)
            }
            dispatchMain()
        }
        ClickWheelApp.main()
    }
}
