import Foundation
import SMCKit

struct CachedSMCReader {
    private struct Descriptor {
        let keyCode: UInt32
        let dataSize: UInt32
    }

    private var descriptors: [String: Descriptor] = [:]

    mutating func readKey(
        _ key: String,
        connection: SMCConnection
    ) throws -> (bytes: [UInt8], size: UInt32) {
        let descriptor: Descriptor
        if let cached = descriptors[key] {
            descriptor = cached
        } else {
            let (parameter, output) = try connection.fetchKeyInfo(key)
            descriptor = Descriptor(
                keyCode: parameter.key,
                dataSize: output.keyInfo.dataSize
            )
            descriptors[key] = descriptor
        }

        var parameter = SMCParamStruct()
        parameter.key = descriptor.keyCode
        parameter.keyInfo.dataSize = descriptor.dataSize
        parameter.data8 = SMCCommand.readBytes.rawValue
        let output = try connection.callSMC(input: parameter)
        if output.result != SMCResultCode.success.rawValue {
            throw SMCError.firmware(SMCResultCode(rawValue: output.result) ?? .error)
        }
        let bytes = withUnsafeBytes(of: output.bytes) { buffer in
            Array(buffer.prefix(Int(descriptor.dataSize)))
        }
        return (bytes, descriptor.dataSize)
    }
}
