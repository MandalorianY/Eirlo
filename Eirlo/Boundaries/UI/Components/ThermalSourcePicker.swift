import SwiftUI

struct ThermalSourcePicker: View {
    @Binding var selection: ThermalSource
    let recommendedSources: [ThermalSource]
    let sensors: [SensorInventoryItem]

    var body: some View {
        SelectionMenu(
            title: "Temperature source",
            selection: $selection,
            selectedTitle: selectedTitle
        ) {
            Section("Recommended") {
                ForEach(recommendedSources) { source in
                    Text(source.title).tag(source)
                }
            }
            if !sensors.isEmpty {
                Section("Individual sensors · Advanced") {
                    ForEach(sensors) { sensor in
                        Text(sensor.displayName).tag(ThermalSource.sensor(sensor.id))
                    }
                }
            }
            if !selectionIsAvailable {
                Section("Unavailable") {
                    Text(unavailableTitle).tag(selection)
                }
            }
        }
    }

    private var selectedTitle: String {
        if case .sensor(let id) = selection {
            return sensors.first { $0.id == id }?.displayName ?? unavailableTitle
        }
        return selection.title
    }

    private var selectionIsAvailable: Bool {
        if case .sensor(let id) = selection {
            return sensors.contains { $0.id == id }
        }
        return recommendedSources.contains(selection)
    }

    private var unavailableTitle: String {
        if case .sensor = selection { return String(localized: "Unavailable sensor") }
        return selection.title
    }
}

struct CurveSensorPicker: View {
    @Environment(DashboardController.self) private var controller
    @Binding var curve: FanCurve
    let availableSources: [ThermalSource]
    let colors: [ThermalSource: Color]
    let selectedSource: ThermalSource
    let canAddPoint: Bool
    let addPoint: (ThermalSource) -> Void

    var body: some View {
        let sources = curve.sensorSlots
        let configured = Set(sources)
        let unusedSources = availableSources.filter { !configured.contains($0) }
        HStack(alignment: .top, spacing: 12) {
            ScrollViewReader { scroll in
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(sources) { source in
                            sensorControl(
                                source, unusedSources: unusedSources,
                                removalFallback: source == sources.first ? sources.dropFirst().first : sources.first
                            )
                            .id(source.id)
                        }
                    }
                    .padding(.top, 5)
                    .padding(.bottom, 16)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.visible)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Temperature sources")
                .accessibilityIdentifier("curve.temperatureSource")
                .onChange(of: selectedSource) { scroll.scrollTo(selectedSource.id) }
                .onChange(of: sources.count) { oldCount, newCount in
                    if newCount > oldCount, let last = sources.last {
                        scroll.scrollTo(last.id, anchor: .trailing)
                    }
                }
            }

            Button("Add sensor", systemImage: "plus") {
                if let nextSensor = unusedSources.first { curve.additionalPointSources.append(nextSensor) }
            }
            .labelStyle(.titleAndIcon)
            .buttonStyle(.bordered)
            .frame(height: 26)
            .padding(.top, 5)
            .disabled(unusedSources.isEmpty)
            .help("Add a sensor to use on this curve")
            .accessibilityIdentifier("curve.addSensor")
        }
    }

    private func sensorControl(
        _ source: ThermalSource, unusedSources: [ThermalSource], removalFallback: ThermalSource?
    ) -> some View {
        let name = controller.title(for: source)
        let color = colors[source, default: .cyan]
        let isSelected = source == selectedSource
        return HStack(spacing: 0) {
            Button {
                addPoint(source)
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(color)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                    Text(name)
                        .lineLimit(1)
                        .fontWeight(isSelected ? .semibold : .regular)
                }
                .padding(.horizontal, 8)
                .frame(minHeight: 26)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(!canAddPoint)
            .help("Add a point for \(name)")
            .accessibilityLabel("Add point for \(name)")
            .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            .accessibilityValue(isSelected ? "Selected" : "")
            .accessibilityIdentifier("curve.sensorPoint.\(source.id)")

            Divider().frame(height: 12)

            sensorMenu(source, name: name, choices: [source] + unusedSources)

            if let removalFallback {
                Divider().frame(height: 12)

                Button {
                    curve.removeSensor(source)
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 26)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Remove \(name) and move its points to \(controller.title(for: removalFallback))")
                .accessibilityLabel("Remove \(name)")
                .accessibilityIdentifier("curve.removeSensor.\(source.id)")
            }
        }
        .background(isSelected ? color.opacity(0.16) : Color.primary.opacity(0.08), in: .rect(cornerRadius: 7))
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(color.opacity(0.65))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }

    private func sensorMenu(_ source: ThermalSource, name: String, choices: [ThermalSource]) -> some View {
        Menu {
            Picker("Temperature source", selection: Binding {
                source
            } set: { replacement in
                curve.replaceSensor(source, with: replacement)
            }) {
                ForEach(choices) { choice in
                    Text(controller.title(for: choice)).tag(choice)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: "chevron.down")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 26)
                .contentShape(.rect)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .controlSize(.regular)
        .help("Switch sensors for all points that use this sensor")
        .accessibilityLabel("Change \(name)")
        .accessibilityValue(name)
        .accessibilityIdentifier("curve.sensorSlot.\(source.id)")
    }
}
