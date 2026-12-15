import CoreFoundation
import Foundation
import IOKit

struct TemperatureReading: Equatable, Sendable {
    let id: String
    let name: String
    let category: SensorCategory
    let temperature: Double
    let sampledAt: Date?
    let isStale: Bool

    init(
        id: String,
        name: String,
        category: SensorCategory,
        temperature: Double,
        sampledAt: Date? = nil,
        isStale: Bool = false
    ) {
        self.id = id
        self.name = name
        self.category = category
        self.temperature = temperature
        self.sampledAt = sampledAt
        self.isStale = isStale
    }

    func sampled(at date: Date, isStale: Bool) -> Self {
        Self(
            id: id,
            name: name,
            category: category,
            temperature: temperature,
            sampledAt: isStale ? (sampledAt ?? date) : date,
            isStale: isStale
        )
    }

    static func isPlausible(_ temperature: Double) -> Bool {
        temperature.isFinite && (1...115).contains(temperature)
    }

    static func average(
        id: String,
        name: String,
        category: SensorCategory,
        values: [Double]
    ) -> Self? {
        guard !values.isEmpty else { return nil }
        return Self(
            id: id,
            name: name,
            category: category,
            temperature: values.reduce(0, +) / Double(values.count)
        )
    }

    static func coreAverageID(for category: SensorCategory) -> String {
        "aggregate:\(category.rawValue.lowercased())-core-average"
    }

    static func coreAverage(for category: SensorCategory, values: [Double]) -> Self? {
        average(
            id: coreAverageID(for: category),
            name: "\(category.rawValue) Core Average",
            category: category,
            values: values
        )
    }
}

extension Array where Element == TemperatureReading {
    func thermallySorted() -> Self {
        sorted {
            if $0.category != $1.category {
                return categoryOrder($0.category) < categoryOrder($1.category)
            }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    private func categoryOrder(_ category: SensorCategory) -> Int {
        SensorCategory.allCases.firstIndex(of: category) ?? .max
    }
}

final class NativeThermalSensorReader {
    private lazy var cachedStorageModelName = storageModelName()
    private lazy var cachedHIDProducts = EirloCopyHIDTemperatureSensorProducts()
    private lazy var cachedHIDDescriptors = HIDTemperatureNormalizer.descriptors(
        for: cachedHIDProducts
    )
    private var cachedSelections: [TemperatureReadScope: HIDTemperatureSelection] = [:]
    private var batteryService: io_service_t = 0
    private var didResolveBatteryService = false

    deinit {
        if batteryService != 0 {
            IOObjectRelease(batteryService)
        }
    }

    func readTemperatures(scope: TemperatureReadScope = .all) -> [TemperatureReading] {
        let hidValues: [String: NSNumber]
        let descriptors: [HIDTemperatureDescriptor]
        switch scope {
        case .all, .allIncluding:
            hidValues = EirloCopyHIDTemperatureSensors()
            descriptors = cachedHIDDescriptors
        case .targeted:
            let selection = selection(for: scope)
            hidValues = EirloCopyHIDTemperatureSensorsMatchingProducts(selection.products)
            descriptors = selection.descriptors
        }

        let shouldReadBattery = scope.includes(
            sensorID: "native:battery",
            category: .battery
        )
        let needsStorageName = hidValues.keys.contains {
            $0.lowercased().hasPrefix("nand ch")
        }

        return HIDTemperatureNormalizer.normalize(
            values: hidValues,
            descriptors: descriptors,
            storageName: needsStorageName ? cachedStorageModelName : nil,
            batteryTemperature: shouldReadBattery ? batteryTemperature() : nil
        )
    }

    private func selection(for scope: TemperatureReadScope) -> HIDTemperatureSelection {
        if let cached = cachedSelections[scope] { return cached }
        let descriptors = cachedHIDDescriptors.filter {
            scope.includes(sensorID: $0.id, category: $0.category)
        }
        let selection = HIDTemperatureSelection(
            descriptors: descriptors,
            products: Set(descriptors.map(\.product))
        )
        cachedSelections[scope] = selection
        return selection
    }

    private func batteryTemperature() -> Double? {
        let service = resolvedBatteryService()
        guard service != 0,
              let rawValue = IORegistryEntryCreateCFProperty(
                service,
                "Temperature" as CFString,
                kCFAllocatorDefault,
                0
              )?.takeRetainedValue() as? NSNumber else { return nil }

        // AppleSmartBattery publishes tenths of kelvin (for example 3085 = 35.35 °C).
        let celsius = rawValue.doubleValue / 10 - 273.15
        return TemperatureReading.isPlausible(celsius) ? celsius : nil
    }

    private func storageModelName() -> String? {
        guard let value = registryProperty(
            serviceClass: "IONVMeController",
            property: "Model Number"
        ) as? String else { return nil }
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    private func resolvedBatteryService() -> io_service_t {
        if didResolveBatteryService { return batteryService }
        didResolveBatteryService = true
        guard let matching = IOServiceMatching("AppleSmartBattery") else { return 0 }
        batteryService = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        return batteryService
    }

    private func registryProperty(serviceClass: String, property: String) -> Any? {
        guard let matching = IOServiceMatching(serviceClass) else { return nil }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        return IORegistryEntryCreateCFProperty(
            service,
            property as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue()
    }
}

private struct HIDTemperatureSelection {
    let descriptors: [HIDTemperatureDescriptor]
    let products: Set<String>
}

struct HIDTemperatureDescriptor: Sendable {
    enum Kind: Sendable {
        case reading(name: String, isCore: Bool = false)
        case powerManager
        case storage
        case ignored
    }

    let product: String
    let id: String
    let category: SensorCategory
    let kind: Kind
}

enum HIDTemperatureNormalizer {
    static func normalize(
        values: [String: NSNumber],
        storageName: String?,
        batteryTemperature: Double?
    ) -> [TemperatureReading] {
        normalize(
            values: values,
            descriptors: descriptors(for: Array(values.keys)),
            storageName: storageName,
            batteryTemperature: batteryTemperature
        )
    }

    static func descriptors(for products: [String]) -> [HIDTemperatureDescriptor] {
        var efficiencyIndex = 0
        var performanceIndex = 0
        var gpuIndex = 0

        return Set(products).sorted(by: naturalOrder).map { product in
            let lowercased = product.lowercased()
            let kind: HIDTemperatureDescriptor.Kind
            let category: SensorCategory
            if lowercased.hasPrefix("eacc mtr temp") {
                efficiencyIndex += 1
                category = .cpu
                kind = .reading(name: "CPU Efficiency Core \(efficiencyIndex)", isCore: true)
            } else if lowercased.hasPrefix("pacc mtr temp") {
                performanceIndex += 1
                category = .cpu
                kind = .reading(name: "CPU Performance Core \(performanceIndex)", isCore: true)
            } else if lowercased.hasPrefix("gpu mtr temp") {
                gpuIndex += 1
                category = .gpu
                kind = .reading(name: "GPU Core \(gpuIndex)", isCore: true)
            } else if lowercased.hasPrefix("pmgr soc die temp")
                || (lowercased.hasPrefix("pmu") && lowercased.contains("tdie")) {
                category = .system
                kind = .powerManager
            } else if lowercased.hasPrefix("pmu") {
                category = .system
                kind = .ignored
            } else if lowercased.hasPrefix("nand ch") {
                category = .storage
                kind = .storage
            } else {
                category = HIDTemperatureNormalizer.category(for: product)
                kind = .reading(name: friendlyName(for: product))
            }
            return HIDTemperatureDescriptor(
                product: product,
                id: "hid:\(product)",
                category: category,
                kind: kind
            )
        }
    }

    static func normalize(
        values: [String: NSNumber],
        descriptors: [HIDTemperatureDescriptor],
        storageName: String?,
        batteryTemperature: Double?
    ) -> [TemperatureReading] {

        var readings: [TemperatureReading] = []
        var coreTemperatures: [SensorCategory: [Double]] = [:]
        var powerManagerTemperatures: [Double] = []
        var storageTemperatures: [Double] = []
        readings.reserveCapacity(descriptors.count + 4)

        for descriptor in descriptors {
            guard let number = values[descriptor.product] else { continue }
            let temperature = number.doubleValue
            guard TemperatureReading.isPlausible(temperature) else { continue }
            switch descriptor.kind {
            case .powerManager:
                powerManagerTemperatures.append(temperature)
            case .storage:
                storageTemperatures.append(temperature)
            case .reading(let name, let isCore):
                if isCore {
                    coreTemperatures[descriptor.category, default: []].append(temperature)
                }
                readings.append(TemperatureReading(
                    id: descriptor.id,
                    name: name,
                    category: descriptor.category,
                    temperature: temperature
                ))
            case .ignored:
                continue
            }
        }

        for category in SensorCategory.allCases {
            guard let temperatures = coreTemperatures[category],
                  let average = TemperatureReading.coreAverage(for: category, values: temperatures) else { continue }
            readings.append(average)
        }
        appendAverage(
            of: powerManagerTemperatures,
            id: "aggregate:power-manager-die-average",
            name: "Power Manager Die Average",
            category: .system,
            to: &readings
        )
        if let hottestStorage = storageTemperatures.max() {
            readings.append(TemperatureReading(
                id: "native:internal-storage",
                name: storageName ?? "Internal SSD",
                category: .storage,
                temperature: hottestStorage
            ))
        }
        if let batteryTemperature,
           !readings.contains(where: { $0.name.caseInsensitiveCompare("Battery") == .orderedSame }) {
            readings.append(TemperatureReading(
                id: "native:battery",
                name: "Battery",
                category: .battery,
                temperature: batteryTemperature
            ))
        }

        return readings
    }

    private static func friendlyName(for product: String) -> String {
        let lowercased = product.lowercased()
        if lowercased == "gas gauge battery" { return "Battery Gas Gauge" }
        if lowercased.hasPrefix("soc mtr temp") {
            return product.replacingOccurrences(of: "MTR Temp Sensor", with: "Core")
        }
        if lowercased.hasPrefix("ane mtr temp") {
            return product.replacingOccurrences(of: "MTR Temp Sensor", with: "Core")
                .replacingOccurrences(of: "ANE", with: "Neural Engine")
        }
        if lowercased.hasPrefix("isp mtr temp") {
            return product.replacingOccurrences(of: "MTR Temp Sensor", with: "Core")
                .replacingOccurrences(of: "ISP", with: "Image Signal Processor")
        }
        return product
            .replacingOccurrences(of: " Temp Sensor", with: "")
            .replacingOccurrences(of: " temp", with: "", options: .caseInsensitive)
    }

    static func category(for product: String) -> SensorCategory {
        let name = product.lowercased()
        if name.contains("cpu") || name.contains("pacc") || name.contains("eacc") { return .cpu }
        if name.contains("gpu") { return .gpu }
        if name.contains("memory") || name.contains("dram") { return .memory }
        if name.contains("battery") || name.contains("gas gauge") { return .battery }
        if name.contains("nand") || name.contains("ssd") || name.contains("disk") { return .storage }
        return .system
    }

    private static func appendAverage(
        of values: [Double],
        id: String,
        name: String,
        category: SensorCategory,
        to readings: inout [TemperatureReading]
    ) {
        guard let reading = TemperatureReading.average(
            id: id,
            name: name,
            category: category,
            values: values
        ) else { return }
        readings.append(reading)
    }

    private static func naturalOrder(_ lhs: String, _ rhs: String) -> Bool {
        lhs.localizedStandardCompare(rhs) == .orderedAscending
    }
}
