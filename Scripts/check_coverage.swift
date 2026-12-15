#!/usr/bin/env swift

import Foundation

private struct CoverageReport: Decodable {
    let targets: [CoverageTarget]
}

private struct CoverageTarget: Decodable {
    let name: String
    let lineCoverage: Double
    let coveredLines: Int
    let executableLines: Int
    let files: [CoverageFile]
}

private struct CoverageFile: Decodable {
    let path: String
    let lineCoverage: Double
    let coveredLines: Int
    let executableLines: Int
}

private struct CoveragePolicy: Decodable {
    let target: String
    let minimumTargetCoverage: Double
    let files: [String: Double]
}

private enum GateError: LocalizedError {
    case usage
    case commandFailed(String)
    case policyFailed(String)
    case missingTarget(String)
    case missingFile(String)

    var errorDescription: String? {
        switch self {
        case .usage:
            "Usage: check_coverage.swift <result.xcresult> [coverage-policy.json] [--unit]"
        case .commandFailed(let message):
            "xccov failed: \(message)"
        case .policyFailed(let message):
            message
        case .missingTarget(let name):
            "Coverage target '\(name)' was not found."
        case .missingFile(let name):
            "Required coverage file '\(name)' was not found."
        }
    }
}

private func coverageData(for resultPath: String) throws -> Data {
    let process = Process()
    let output = Pipe()
    let errors = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
    process.arguments = ["xccov", "view", "--report", "--json", resultPath]
    process.standardOutput = output
    process.standardError = errors
    try process.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    let errorData = errors.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw GateError.commandFailed(String(decoding: errorData, as: UTF8.self))
    }
    return data
}

private func percentage(_ value: Double) -> String {
    String(format: "%.2f%%", value * 100)
}

private func run() throws {
    var arguments = CommandLine.arguments
    let unitOnly = arguments.last == "--unit"
    if unitOnly { arguments.removeLast() }
    guard arguments.count == 2 || arguments.count == 3 else { throw GateError.usage }
    let resultPath = arguments[1]
    let policyPath = arguments.count == 3
        ? arguments[2]
        : "Scripts/coverage-policy.json"

    let decoder = JSONDecoder()
    let policy = try decoder.decode(
        CoveragePolicy.self,
        from: Data(contentsOf: URL(fileURLWithPath: policyPath))
    )
    let report = try decoder.decode(CoverageReport.self, from: coverageData(for: resultPath))
    guard let target = report.targets.first(where: { $0.name == policy.target }) else {
        throw GateError.missingTarget(policy.target)
    }

    var failures: [String] = []
    print("Coverage gate: \(target.name) (\(unitOnly ? "unit tests, file thresholds only" : "full suite"))")
    print("  Overall \(percentage(target.lineCoverage)) (\(target.coveredLines)/\(target.executableLines))")
    if unitOnly {
        // Informational reference from the pre-CI migration run, not the full-suite floor.
        let reference = 5487.0 / 8757.0
        print(String(format: "  Change vs unit reference (62.66%%): %+.2f percentage points",
                     (target.lineCoverage - reference) * 100))
    }
    if !unitOnly, target.lineCoverage + 0.000_000_1 < policy.minimumTargetCoverage {
        failures.append(
            "Overall \(percentage(target.lineCoverage)) is below \(percentage(policy.minimumTargetCoverage))."
        )
    }

    let filesByName = Dictionary(grouping: target.files) {
        URL(fileURLWithPath: $0.path).lastPathComponent
    }
    for (name, minimum) in policy.files.sorted(by: { $0.key < $1.key }) {
        guard let matches = filesByName[name], matches.count == 1, let file = matches.first else {
            throw GateError.missingFile(name)
        }
        let marker = file.lineCoverage + 0.000_000_1 >= minimum ? "PASS" : "FAIL"
        print("  [\(marker)] \(name) \(percentage(file.lineCoverage)) (minimum \(percentage(minimum)))")
        if marker == "FAIL" {
            failures.append(
                "\(name) \(percentage(file.lineCoverage)) is below \(percentage(minimum))."
            )
        }
    }

    guard failures.isEmpty else {
        throw GateError.policyFailed(failures.joined(separator: "\n"))
    }
    print("Coverage policy passed.")
}

do {
    try run()
} catch {
    FileHandle.standardError.write(Data("Coverage gate failed: \(error.localizedDescription)\n".utf8))
    exit(EXIT_FAILURE)
}
