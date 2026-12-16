import SwiftUI

/// A short, replayable illustration. Only the controls outside the example change preferences.
struct GuideDemo: View {
    enum Scene: Hashable {
        case menu
        case approval
        case installer
        case presets
    }

    private enum Phase { case start, point, reveal, finish }

    private static let exampleTime = Calendar.current.date(bySettingHour: 9, minute: 41, second: 0, of: .now) ?? .now

    private static let examplePresets = Preset.defaults(for: []).filter {
        $0.kind == .system || $0.kind == .balanced
    }

    let scene: Scene
    let showsTemperature: Bool

    init(scene: Scene, showsTemperature: Bool = false) {
        self.scene = scene
        self.showsTemperature = showsTemperature
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppPreferenceKey.temperatureUnit) private var unit = TemperatureUnit.celsius
    @State private var phase = Phase.start
    @State private var replay = 0

    private var revealed: Bool { reduceMotion || phase == .reveal || phase == .finish }

    private var caption: LocalizedStringKey {
        switch scene {
        case .menu: "Menu bar preview"
        case .approval: "System Settings example"
        case .installer: "Preview ZIP contents"
        case .presets: "Profile example"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(caption).font(.headline)
                Spacer()
                if !reduceMotion {
                    Button("Replay", systemImage: "arrow.counterclockwise") {
                        replay += 1
                    }
                    .buttonStyle(.borderless)
                    .help("Replay example")
                    .accessibilityIdentifier("guide.replay")
                }
            }
            .accessibilityElement(children: .contain)

            Group {
                switch scene {
                case .menu: menu(showsTemperature)
                case .approval: approval
                case .installer: installer
                case .presets: presets
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: reduceMotion) { await play() }
            .id(replay)
            .id(scene)
        }
        .frame(height: QuickStartGuide.previewHeight - 2 * EirloTheme.cardPadding)
        .cardSurface()
    }

    private func play() async {
        phase = .start
        guard !reduceMotion else { return }
        do {
            try await Task.sleep(for: .milliseconds(260))
            withAnimation(.easeInOut(duration: 0.55)) { phase = .point }
            try await Task.sleep(for: .milliseconds(660))
            withAnimation(.easeOut(duration: 0.22)) { phase = .reveal }
            try await Task.sleep(for: .milliseconds(730))
            withAnimation(.easeOut(duration: 0.38)) { phase = .finish }
        } catch { return }
    }

    private var pointer: some View {
        Image(systemName: "cursorarrow")
            .font(.system(size: 21, weight: .semibold))
            .foregroundStyle(.black)
            .shadow(color: .white, radius: 1, y: 1)
            .offset(x: phase == .start ? -62 : 9, y: phase == .start ? 42 : 13)
            .opacity(reduceMotion || phase == .finish ? 0 : 1)
    }

    private func menu(_ showsTemperature: Bool) -> some View {
        VStack(spacing: 5) {
            HStack(spacing: 14) {
                Image(systemName: "battery.100percent")
                Image(systemName: "wifi")
                HStack(spacing: 4) {
                    Image(systemName: "fan.fill")
                    if showsTemperature {
                        Text(unit.formatted(63)).foregroundStyle(EirloTheme.temperatureColor(63))
                    }
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(.primary.opacity(revealed ? 0.12 : 0), in: .rect(cornerRadius: 6))
                .overlay { pointer }
                .zIndex(1)
                Image(systemName: "switch.2")
                Text(Self.exampleTime, format: .dateTime.hour().minute())
            }
            .font(.body.weight(.medium))
            .frame(width: MenuBarView.width)
            .padding(.vertical, 4)
            .demoSurface()
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: showsTemperature)
            .zIndex(1)

            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    MenuTemperatureCard(name: "CPU", temperature: 63, isStale: false)
                    MenuTemperatureCard(name: "GPU", temperature: 47, isStale: false)
                }
                Divider()
                HStack {
                    Label("Open Dashboard", systemImage: "chart.xyaxis.line")
                    Spacer()
                    Text("⌘D").foregroundStyle(.secondary)
                }
                .padding(.horizontal, 4)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(width: MenuBarView.width)
            .demoSurface()
            .scaleEffect(revealed ? 1 : 0.94, anchor: .top)
            .opacity(revealed ? 1 : 0)
        }
    }

    private var approval: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: "gearshape.fill")
                Text("General")
                Image(systemName: "chevron.right").font(.caption)
                Text("Login Items & Extensions").bold()
            }
            Divider()
            Text(HardwareControlAccess.backgroundActivityTitle).font(.subheadline.bold())
            HStack(spacing: 10) {
                EirloAppIcon(size: 32)
                Text("Eirlo Fan Helper")
                Spacer()
                Toggle("Eirlo Fan Helper", isOn: .constant(revealed))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .focusable(false)
                    .overlay { pointer }
            }
        }
        .padding(18)
        .frame(width: 352)
        .demoSurface()
    }

    private var installer: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Eirlo preview", systemImage: "folder.fill").font(.headline)
            Divider()
            Label("Install Eirlo.command", systemImage: "terminal.fill")
                .padding(6)
                .background(.tint.opacity(revealed ? 0.18 : 0), in: .rect(cornerRadius: 6))
                .overlay(alignment: .trailing) { pointer }
            HStack(spacing: 6) {
                EirloAppIcon(size: 26)
                Text("Eirlo.app")
            }
        }
        .padding(16)
        .frame(width: 270)
        .demoSurface()
    }

    private var presets: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Quick cooling").font(.title3.bold())
            HStack(spacing: 10) {
                ForEach(Self.examplePresets) { preset in
                    PresetTile(preset: preset, isSelected: preset.kind == (revealed ? .system : .balanced)) {}
                        .focusable(false)
                        .overlay {
                            if preset.kind == .system { pointer }
                        }
                }
            }
        }
        .padding(.horizontal, 12)
    }
}

private extension View {
    func demoSurface() -> some View {
        background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 14))
            .shadow(color: .black.opacity(0.13), radius: 9, y: 5)
    }
}
