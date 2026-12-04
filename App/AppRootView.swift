import SwiftUI
import KonkanCore

/// The app's screens: a short splash, the start menu, and the card table — with the rules and the settings
/// reachable from everywhere.
struct AppRootView: View {
    private enum Screen { case splash, menu, table }

    @State private var screen: Screen = .splash
    @State private var model: TableModel?
    @State private var showHelp = false
    @State private var showSettings = false
    @State private var showAbout = false
    /// Settings asked for the rules: they open once the settings sheet has closed.
    @State private var helpAfterSettings = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            switch screen {
            case .splash:
                SplashView(playSound: { SoundEffects.shared.play($0) }) { go(to: .menu) }
                    .transition(.opacity)
            case .menu:
                StartMenuView(canContinue: model != nil,
                              onContinue: { go(to: .table) },
                              onNewGame: start,
                              onHelp: { showHelp = true },
                              onSettings: { showSettings = true },
                              onAbout: { showAbout = true },
                              playSound: { SoundEffects.shared.play($0) })
                    .transition(.opacity)
            case .table:
                if let model {
                    GameTableView(model: model,
                                  onMenu: { go(to: .menu) },
                                  onHelp: { showHelp = true },
                                  onSettings: { showSettings = true },
                                  onAbout: { showAbout = true })
                        .transition(.opacity)
                }
            }
        }
        .sheet(isPresented: $showHelp) { RulesHelpView { showHelp = false } }
        .sheet(isPresented: $showAbout) { AboutGameView { showAbout = false } }
        .sheet(isPresented: $showSettings, onDismiss: {
            if helpAfterSettings { helpAfterSettings = false; showHelp = true }
        }) {
            SettingsView(onClose: { showSettings = false },
                         onShowHelp: { helpAfterSettings = true; showSettings = false },
                         onNewMatch: screen == .table ? { showSettings = false; newMatch() } : nil,
                         onMainMenu: screen == .table ? { showSettings = false; go(to: .menu) } : nil,
                         playSound: { SoundEffects.shared.play($0) })
        }
        .onAppear { SoundEffects.shared.prepare() }
        .onChange(of: AppSettings.shared.computerSpeed) { _, speed in model?.paceFactor = speed.factor }
    }

    private func go(to next: Screen) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.45)) { screen = next }
    }

    /// Deals a fresh match with the chosen table size, level and timer.
    private func start(_ setup: GameSetup) {
        let table = model ?? TableModel()
        table.onSound = { SoundEffects.shared.play($0) }
        table.paceFactor = AppSettings.shared.computerSpeed.factor
        // Every round opens with the shuffle and the deal.
        table.animatesDeal = true
        table.newGame(playerCount: setup.playerCount, difficulty: setup.difficulty, turnDuration: setup.turnDuration, configuration: setup.configuration)
        model = table
        go(to: .table)
    }

    /// Settings → Start a new match: same table size, the level chosen in Settings.
    private func newMatch() {
        guard let model else { return }
        let settings = AppSettings.shared
        model.newGame(playerCount: settings.playerCount, difficulty: settings.difficulty, turnDuration: settings.turnDuration,
                      configuration: settings.matchConfiguration)
    }
}
