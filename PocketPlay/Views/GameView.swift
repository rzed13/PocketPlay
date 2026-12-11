// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Full-screen play view: the game screen, touch controls and the pause menu.
struct GameView: View {
    let game: Game

    @EnvironmentObject private var library: GameLibrary
    @EnvironmentObject private var running: RunningGame
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var controllers: GameControllerInput
    /// A TV or external display showing the game in place of the phone's screen.
    @ObservedObject private var tv = TVOutput.shared
    @State private var session: EmulatorSession?
    @State private var states: SaveStateStore?
    /// Chosen in Settings › Skins; changes show straight away, even on a paused game.
    @AppStorage(FullScreenSetting.key) private var fullScreenLandscape = false
    /// Settings › Credits: tap Version seven times for a panel of screen details over the game.
    @AppStorage(FoldDiagnostics.key) private var screenDetails = false
    /// After unfolding, the open screen's way up from before the fold (`FoldMemory`).
    @State private var foldTurn: Double = 0
    @AppStorage(HideTouchControlsSetting.key) private var hideTouchControls = true
    @AppStorage(DuoLidSetting.key) private var pauseWhenDuoClosed = true
    /// With a controller in use, the small Menu key shows for a few seconds after a touch.
    @State private var menuKeyShown = false
    @State private var menuKeyTouches = 0
    @AppStorage(SkinColor.storageKey) private var skinColor = SkinColor.classic.rawValue
    @AppStorage(RewindButton.shownKey) private var rewindButtonShown = true
    @AppStorage(HardwareSettings.blowButtonKey) private var blowButtonShown = false
    /// A slot waiting for the "made with another core version" confirmation.
    @State private var versionWarningSlot: Int?
    /// A quick save made with the other core, which this one can't load.
    @State private var otherCoreMessage: String?

    private var versionWarningText: String {
        guard let slot = versionWarningSlot, let states, let session else { return "" }
        let running = session.emulationCore.stamp
        return "\(states.name(of: slot)): " + (SaveStateStore.warning(for: states.compatibility(of: slot, with: running), running: running) ?? "")
    }
    @State private var loadError: String?
    @State private var showingMenu = false
    /// Pausing while the app is off screen, and resuming on return.
    @State private var backgroundPause = BackgroundPause()
    @State private var duoLid = DuoLid()
    /// Edit Layout's changes while it's open, and the layout it's editing.
    @State private var editingLayout: CustomTouchLayout?
    @State private var editingLayoutID: String?
    /// Bumped when a custom layout is saved, so the controls redraw with it.
    @State private var layoutRevision = 0
    @State private var showingStates = false
    @State private var showingCheats = false
    /// The clip being recorded (pause menu › Record Clip), if any.
    @State private var recorder: ClipRecorder?
    @State private var toast: String?
    /// Bumped after a quick save so the menu re-checks whether Quick Load can run.
    @State private var quickRevision = 0
    /// Read from the game file in `start()`, so the right handheld skin shows
    /// even if the file's extension was wrong.
    @State private var detectedPlatform: GamePlatform?

    private var windowScene: UIWindowScene? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
    }

    /// A fold, unfold or turn: check now and again once iOS has settled.
    private func foldChanged() {
        foldTurn = FoldOrientation.observe(scene: windowScene)
        for delay in [0.3, FoldMemory.settle + 0.1] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                let turn = FoldOrientation.observe(scene: windowScene)
                if turn != foldTurn { foldTurn = turn }
            }
        }
    }

    init(game: Game) {
        self.game = game
        // The controller mapper needs the session's input; it is re-pointed in `start()`.
        _controllers = StateObject(wrappedValue: GameControllerInput(input: InputState()))
    }

    var body: some View {
        // Outer reader: safe-area insets. Inner reader: the whole screen.
        GeometryReader { safe in
          GeometryReader { geo in
            let insets = safe.safeAreaInsets
            let turn = foldTurn
            // The game's own size and safe area: the screen's, or across it while turned.
            let size = abs(turn) == 90 ? CGSize(width: geo.size.height, height: geo.size.width) : geo.size
            let edges = FoldMemory.turned(UIEdgeInsets(top: insets.top, left: insets.leading,
                                                       bottom: insets.bottom, right: insets.trailing), by: turn)
            let platform = detectedPlatform ?? game.platform
            let defaultLayout = SkinLayout(size: size,
                                           insets: edges,
                                           platform: platform,
                                           fullScreen: fullScreenLandscape)
            let editing = editingLayoutID == defaultLayout.layoutID ? editingLayout : nil
            // A controller in use (and not editing the touch layout): the game fills the display.
            let skinHidden = hideTouchControls && controllers.hasGamepad && editingLayoutID == nil
            let layout: SkinLayout = {
                guard skinHidden else { return defaultLayout.applying(editing ?? savedLayout(platform, defaultLayout.layoutID)) }
                var bare = SkinLayout.controllerOnly(size: size,
                                                     insets: edges,
                                                     platform: platform)
                bare.controlOpacity = menuKeyShown ? 1 : 0
                return bare
            }()
            ZStack(alignment: .topLeading) {
                if let session {
                    // The game screen sits under the skin, which leaves a hole for it
                    // and may lay controls over its corners in landscape.
                    ScreenView(session: session, platform: detectedPlatform ?? game.platform, parts: layout.screenParts)
                        .frame(width: layout.screen.width, height: layout.screen.height)
                        .offset(x: layout.screen.minX, y: layout.screen.minY)
                        .allowsHitTesting(false)
                    if tv.isPlayingOnTV {
                        PlayingOnTVView()
                            .frame(width: layout.screen.width, height: layout.screen.height)
                            .offset(x: layout.screen.minX, y: layout.screen.minY)
                            .allowsHitTesting(false)
                    }
                    ControllerSkin(layout: layout, style: SkinStyle(platform: detectedPlatform ?? game.platform,
                                                                    color: currentSkinColor),
                                   input: session.input, onHome: quit, onTouch: showMenuKey) {
                        openMenu()
                    }
                    if session.rewind != nil {
                        RewindingBadge(session: session)
                            .frame(width: layout.screen.width)
                            .offset(x: layout.screen.minX, y: layout.screen.minY + 8)
                        if rewindButtonShown && editing == nil && !showingMenu && !skinHidden {
                            RewindButton(session: session)
                                .offset(x: layout.screen.minX + 8, y: layout.screen.minY + 8)
                        }
                    }
                    if blowButtonShown && editing == nil && !showingMenu, let hardware = session.hardware,
                       hardware.sensors.contains(.mic) {
                        BlowButton(hardware: hardware)
                            .offset(x: layout.screen.maxX - 64, y: layout.screen.minY + 8)
                    }
                    if editing != nil {
                        TouchLayoutEditor(defaultLayout: defaultLayout,
                                          custom: Binding(get: { editingLayout ?? CustomTouchLayout() },
                                                          set: { editingLayout = $0 }),
                                          accent: Color(SkinStyle(platform: platform,
                                                                  color: currentSkinColor).accent),
                                          onCancel: { endEditing(save: false, platform: platform, layoutID: defaultLayout.layoutID) },
                                          onDone: { endEditing(save: true, platform: platform, layoutID: defaultLayout.layoutID) })
                            .zIndex(1)
                    }
                    if showingMenu {
                        PauseMenuView(title: game.title,
                                      accent: Color(SkinStyle(platform: detectedPlatform ?? game.platform,
                                                                        color: currentSkinColor).accent),
                                      landscape: size.width > size.height,
                                      session: session,
                                      canQuickLoad: quickRevision >= 0 && states?.latestQuickSaveSlot != nil,
                                      onQuickSave: quickSave,
                                      onQuickLoad: quickLoad,
                                      onScreenshot: takeScreenshot,
                                      onSaveStates: { showingStates = true },
                                      onEditLayout: { beginEditing(platform: platform, layoutID: defaultLayout.layoutID) },
                                      onRestart: {
                                          session.reset()
                                          closeMenu()
                                      },
                                      onHome: quit,
                                      onResume: closeMenu,
                                      onCheats: platform == .n3ds ? nil : { showingCheats = true },
                                      recording: recorder != nil,
                                      onRecord: toggleRecording,
                                      onSetLevel: session.hardware?.sensors.usesMotion == true ? {
                                          session.hardware?.setLevel()
                                          showToast("Level set")
                                          closeMenu()
                                      } : nil,
                                      offersBlow: session.hardware?.sensors.contains(.mic) == true)
                            .frame(width: size.width, height: size.height)
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                            .zIndex(1)
                    }
                } else if let loadError {
                    Color.black
                    errorView(loadError)
                        .frame(width: size.width, height: size.height)
                } else {
                    Color.black
                    ProgressView().tint(.white)
                        .frame(width: size.width, height: size.height)
                }
                if let toast {
                    Text(toast)
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .frame(width: size.width)
                        .offset(y: edges.top + 20)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                        .zIndex(2)
                }
            }
            .frame(width: size.width, height: size.height)
            .rotationEffect(.degrees(turn))
            .frame(width: geo.size.width, height: geo.size.height)
            .animation(.easeInOut(duration: 0.35), value: skinHidden)
            .onChange(of: skinHidden) { _ in menuKeyShown = false }
            .onChange(of: defaultLayout.layoutID) { _ in
                // Turned the phone or opened the fold mid-edit: that's a different layout.
                if editingLayoutID != nil { endEditing(save: false, platform: platform, layoutID: "") }
            }
            .onAppear { foldChanged() }
            .onChange(of: geo.size) { _ in foldChanged() }
            .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
                let turn = FoldOrientation.deviceTurned(scene: windowScene)
                if turn != foldTurn { foldTurn = turn }
            }
            .overlay(alignment: .center) {
                if screenDetails {
                    Text(FoldDiagnostics.text(size: geo.size,
                                              insets: UIEdgeInsets(top: insets.top, left: insets.leading,
                                                                   bottom: insets.bottom, right: insets.trailing),
                                              scene: UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(6)
                        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 6))
                        .allowsHitTesting(false)
                }
            }
            // Folding the foldable shut sleeps a DS or 3DS game, like the console's lid.
            .onChange(of: DuoLid.sleeps(platform: platform, size: geo.size, insets: UIEdgeInsets(top: insets.top, left: insets.leading,
                                                                     bottom: insets.bottom, right: insets.trailing),
                                        pauses: pauseWhenDuoClosed)) { asleep in
                guard let session else { return }
                if asleep, duoLid.shut(paused: session.isPaused, editing: editingLayoutID != nil) {
                    session.setPaused(true)
                } else if !asleep, duoLid.opened(menuOpen: showingMenu, editing: editingLayoutID != nil) {
                    session.audio.clearBuffer()
                    session.setPaused(false)
                }
            }
            .overlay {
                if duoLid.pausedByLid {
                    ClosedLid(style: SkinStyle(platform: platform, color: currentSkinColor))
                        .ignoresSafeArea().zIndex(10)
                }
            }
          }
          .ignoresSafeArea()
        }
        .background(Color.black.ignoresSafeArea())
        .marksGameShowing()
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        // A thumb on a key by the bottom edge mustn't swipe home (a second swipe still does).
        .defersSystemGestures(on: .all)
        .onAppear(perform: start)
        .onDisappear { DisplayOptions.gameOverride = nil }
        // Settings › Gameplay › Automatic Save States: one every few minutes of play.
        .onReceive(Timer.publish(every: 20, on: .main, in: .common).autoconnect()) { _ in automaticState() }
        .onChange(of: scenePhase) { phase in
            guard let session else { return }
            if phase == .active {
                // Back: sound on again, and straight back into the game if leaving paused it.
                // (A game paused with the menu, or in Edit Layout, stays paused.)
                if !session.audio.isEngineRunning { session.audio.start() }
                if backgroundPause.returned(menuOpen: showingMenu, editing: editingLayoutID != nil) {
                    session.audio.clearBuffer()
                    session.setPaused(false)
                }
                return
            }
            // Leaving the app (home, app switcher, Control Center, a call, locking) pauses
            // and writes the resume slot, without opening the menu.
            if backgroundPause.left(paused: session.isPaused, editing: editingLayoutID != nil) {
                session.setPaused(true)
                autosave()
            }
            // Stop the audio engine too, so the app doesn't stay awake playing silence.
            if phase == .background { session.audio.stop() }
        }
        .alert("Load a state from another version?", isPresented: Binding(get: { versionWarningSlot != nil },
                                                                         set: { if !$0 { versionWarningSlot = nil } })) {
            Button("Load Anyway") { if let slot = versionWarningSlot { load(slot) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(versionWarningText)
        }
        .alert("Made with another core", isPresented: Binding(get: { otherCoreMessage != nil },
                                                             set: { if !$0 { otherCoreMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(otherCoreMessage ?? "")
        }
        .sheet(isPresented: $showingCheats) {
            if let session, let states {
                CheatsView(store: CheatStore(statesFolder: states.folder), session: session,
                           platform: detectedPlatform ?? game.platform)
            }
        }
        // The menu stays up (and the game paused) after the list closes, unless a state was loaded.
        .sheet(isPresented: $showingStates) {
            if let session, let states {
                SaveStatesView(store: states, session: session, onMessage: { message in
                    showToast(message)
                }, onLoaded: closeMenu)
            }
        }
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 16) {
            Text("Couldn't start this game").font(.title3.bold())
            Text(message).foregroundStyle(.secondary)
            Button("Back to Library") { dismiss() }.buttonStyle(.borderedProminent)
        }
        .foregroundStyle(.white)
        .padding()
    }

    // MARK: Session

    /// This game's skin colour (its own settings), else the one in Settings.
    private var currentSkinColor: SkinColor {
        library.extras(for: game).settings.skinColor.flatMap(SkinColor.init(rawValue:))
            ?? SkinColor(rawValue: skinColor) ?? .classic
    }

    private func start() {
        guard session == nil else { return }
        let settings = library.extras(for: game).settings
        DisplayOptions.gameOverride = settings.screenEffect.map { ($0.options, game.platform) }
        if let current = running.current {
            if current.game.id == game.id {
                // Back from the library: carry on exactly where it was.
                attach(current)
                running.resume()
                current.session.setPaused(false)
                return
            }
            // A different game was waiting: close it properly first.
            running.end { createSession() }
            return
        }
        createSession()
    }

    /// The controller's Fast Forward input: normal → 2x → 4x → normal, as the pause menu's does
    /// (2x at most while Battery Saver is holding speed down).
    private func toggleFastForward() {
        guard let session else { return }
        session.speed = EmulatorSession.nextSpeed(after: session.speed)
        if session.slowMotion && session.speed > 1 { session.slowMotion = false }
        showToast(session.speed > 1 ? "Fast Forward \(session.speed)x" : "Normal Speed")
    }

    private func attach(_ current: RunningGame.Current) {
        detectedPlatform = current.platform
        controllers.fourFaceButtons = current.platform.hasFourFaceButtons
        controllers.analogStick = current.platform.hasCirclePad
        controllers.retarget(to: current.session.input)
        controllers.onMenuPressed = { openMenu() }
        controllers.onFastForwardPressed = { toggleFastForward() }
        session = current.session
        states = current.states
        library.markPlayed(game)
    }

    private func createSession() {
        let platform = GamePlatform.detect(romURL: library.romURL(for: game))
        detectedPlatform = platform
        // Nothing else is playing now (a waiting game was ended first): close any session
        // still open, so a console that runs one game at a time is free for this one.
        EmulatorSession.closeAll(except: running.current?.session)
        let settings = library.extras(for: game).settings
        // The game's patches applied (a copy; its file is untouched), and their save if they have their own.
        var files = (rom: library.romURL(for: game), save: library.saveURL(for: game))
        do {
            files = try library.launchFiles(for: game)
        } catch {
            showToast("Patches not applied: \(error.localizedDescription)")
        }
        let core = settings.core.flatMap(EmulationCore.init(rawValue:))
            .flatMap { $0.platforms.contains(platform ?? game.platform) ? $0 : nil }
            ?? CoreSetting.core(for: platform ?? game.platform)
        // Mark the save as open before the emulator opens it, so sync won't replace it.
        OpenGames.shared.insert(saveURL: files.save)
        do {
            let session = try EmulatorSession(game: game, romURL: files.rom, saveURL: files.save, core: core)
            if let speed = settings.speed, EmulatorSession.speeds.contains(speed) { session.speed = speed }
            if let volume = settings.volume { session.audio.volume = Float(volume) }
            let states = SaveStateStore(folder: library.statesFolder(for: game))
            controllers.fourFaceButtons = (platform ?? game.platform).hasFourFaceButtons
            controllers.analogStick = (platform ?? game.platform).hasCirclePad
            controllers.retarget(to: session.input)
            controllers.onMenuPressed = { openMenu() }
            controllers.onFastForwardPressed = { toggleFastForward() }
            self.session = session
            self.states = states
            library.markPlayed(game)
            running.adopt(.init(game: game, session: session, states: states, platform: platform ?? game.platform))
            session.start()
            session.hardware = GameHardware(session: session, platform: platform ?? game.platform)
            CheatStore.apply(CheatStore(statesFolder: states.folder).load(), to: session)
            // The resume slot is always written on exit; this setting only decides whether to load it.
            // A resume point from another core (or core version) may not load cleanly:
            // start fresh instead. The core has already loaded the battery save.
            if ResumeSetting.isEnabled && states.hasState(SaveStateStore.autoSlot) {
                switch states.compatibility(of: SaveStateStore.autoSlot, with: session.emulationCore.stamp) {
                case .compatible:
                    states.load(slot: SaveStateStore.autoSlot, session: session) { ok in
                        if ok { showToast("Resumed where you left off") }
                    }
                case .otherCore(let saved):
                    showToast("Started from your in-game save (resume point is from \(saved.name))")
                case .otherVersion:
                    break
                }
            }
        } catch {
            OpenGames.shared.remove(saveURL: files.save)
            loadError = error.localizedDescription
        }
    }

    // MARK: Edit Layout

    private func savedLayout(_ platform: GamePlatform, _ layoutID: String) -> CustomTouchLayout? {
        _ = layoutRevision
        return CustomTouchLayout.load(platform: platform, layoutID: layoutID)
    }

    /// Swaps the pause menu for the layout editor; the game stays paused.
    private func beginEditing(platform: GamePlatform, layoutID: String) {
        editingLayout = CustomTouchLayout.load(platform: platform, layoutID: layoutID) ?? CustomTouchLayout()
        editingLayoutID = layoutID
        withAnimation(.easeOut(duration: 0.2)) { showingMenu = false }
    }

    /// Done saves and plays on; Cancel throws the changes away and goes back to the menu.
    private func endEditing(save: Bool, platform: GamePlatform, layoutID: String) {
        if save, let editingLayout {
            editingLayout.save(platform: platform, layoutID: layoutID)
            layoutRevision += 1
        }
        editingLayout = nil
        editingLayoutID = nil
        if save { closeMenu() } else { openMenu() }
    }

    // MARK: Menu

    /// Shows the small Menu key (controller in use), fading it out again after a few seconds.
    private func showMenuKey() {
        menuKeyTouches += 1
        let touch = menuKeyTouches
        withAnimation(.easeOut(duration: 0.2)) { menuKeyShown = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            guard touch == menuKeyTouches else { return }
            withAnimation(.easeIn(duration: 0.4)) { menuKeyShown = false }
        }
    }

    private func openMenu() {
        session?.setPaused(true)
        withAnimation(.easeOut(duration: 0.2)) { showingMenu = true }
    }

    private func closeMenu() {
        withAnimation(.easeOut(duration: 0.2)) { showingMenu = false }
        session?.setPaused(false)
    }

    private func quickSave() {
        guard let session, let states else { return }
        let slot = states.nextQuickSaveSlot()
        states.save(slot: slot, session: session, name: "Quick Save") { ok in
            if ok { states.recordQuickSave(slot) }
            quickRevision += 1
            showToast(ok ? "Quick saved" : "Couldn't save")
        }
    }

    private func quickLoad() {
        guard let states else { return }
        guard let slot = states.latestQuickSaveSlot else { return showToast("No quick save yet") }
        guard let session else { return }
        let running = session.emulationCore.stamp
        switch states.compatibility(of: slot, with: running) {
        case .compatible: load(slot)
        case .otherVersion: versionWarningSlot = slot
        case .otherCore(let saved):
            otherCoreMessage = SaveStateStore.warning(for: .otherCore(saved), running: running)
        }
    }

    /// Loads a state, then closes the menu so the toast shows over the running game.
    private func load(_ slot: Int) {
        guard let session, let states else { return }
        states.load(slot: slot, session: session) { ok in
            if ok { closeMenu() }
            showToast(ok ? "Loaded \(states.name(of: slot))" : "Couldn't load \(states.name(of: slot))")
        }
    }

    /// Starts recording the game's picture and sound, or stops and saves the clip.
    private func toggleRecording() {
        guard let session else { return }
        if let recorder {
            self.recorder = nil
            closeMenu()
            recorder.finish { message in showToast(message) }
        } else {
            do {
                recorder = try ClipRecorder(session: session, title: game.title)
                closeMenu()
                showToast("Recording. Open the menu to stop.")
            } catch {
                showToast("Couldn't record: \(error.localizedDescription)")
            }
        }
    }

    private func takeScreenshot() {
        guard let session else { return }
        Screenshotter.capture(session: session, title: game.title) { message in
            showToast(message)
        }
    }

    /// Play time since the last automatic state (paused time doesn't count).
    @State private var playedSinceAutoState: TimeInterval = 0

    private func automaticState() {
        guard AutoStateSetting.isEnabled, let session, let states, !session.isPaused, !showingMenu,
              editingLayoutID == nil else { return }
        playedSinceAutoState += 20
        guard playedSinceAutoState >= Double(AutoStateSetting.minutes * 60) else { return }
        playedSinceAutoState = 0
        states.saveAutomatic(session: session)
    }

    private func autosave() {
        guard let session, let states else { return }
        states.save(slot: SaveStateStore.autoSlot, session: session) { _ in }
    }

    /// Home: the game stays loaded and paused so the library can resume it.
    private func quit() {
        guard session != nil else { return dismiss() }
        if let recorder {
            self.recorder = nil
            recorder.finish { _ in }
        }
        running.suspend { dismiss() }
    }

    private func showToast(_ message: String) {
        withAnimation { toast = message }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            withAnimation { if toast == message { toast = nil } }
        }
    }
}

/// Leaving the app pauses a running game; coming back resumes it straight away,
/// without the pause menu. A game the player paused (menu open, or editing the
/// layout) is left as it was.
struct BackgroundPause {
    private(set) var pausedByLeaving = false

    /// The app left the screen. True when the game should pause now.
    mutating func left(paused: Bool, editing: Bool) -> Bool {
        guard !paused, !editing else { return false }
        pausedByLeaving = true
        return true
    }

    /// The app is back. True when the game should resume.
    mutating func returned(menuOpen: Bool, editing: Bool) -> Bool {
        defer { pausedByLeaving = false }
        return pausedByLeaving && !menuOpen && !editing
    }
}
