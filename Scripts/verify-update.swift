#!/usr/bin/env swift
import CryptoKit
import Foundation

// Verify public bytes with the app's public key, not the release signer's Keychain.
func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func verify(_ feed: Data, archive: Data, url: String, publicKey: Data) throws {
    let key = try Curve25519.Signing.PublicKey(rawRepresentation: publicKey)
    // Sparkle appends a signature comment to the original XML. Preserve its exact bytes.
    let marker = Data("<!-- sparkle-signatures:\n".utf8)
    guard let boundary = feed.range(of: marker, options: .backwards) else { fail("Unsigned appcast.") }
    let xml = feed.prefix(upTo: boundary.lowerBound)
    let lines = String(decoding: feed[boundary.upperBound...], as: UTF8.self).split(separator: "\n")
    let prefix = "edSignature: "
    guard lines.count == 3, lines[0].hasPrefix(prefix), lines[1] == "length: \(xml.count)", lines[2] == "-->",
          let signature = Data(base64Encoded: String(lines[0].dropFirst(prefix.count))),
          key.isValidSignature(signature, for: xml) else { fail("Invalid appcast signature or length.") }

    let document = try XMLDocument(data: xml, options: .nodeLoadExternalEntitiesNever)
    let entries = try document.nodes(forXPath: "/rss/channel/item/enclosure")
    guard entries.count == 1, let enclosure = entries.first as? XMLElement,
          enclosure.attribute(forName: "url")?.stringValue == url,
          enclosure.attribute(forName: "length")?.stringValue == String(archive.count),
          let encoded = enclosure.attribute(forLocalName: "edSignature",
                                            uri: "http://www.andymatuschak.org/xml-namespaces/sparkle")?.stringValue,
          let updateSignature = Data(base64Encoded: encoded),
          key.isValidSignature(updateSignature, for: archive) else { fail("Invalid update URL, length or signature.") }
}

do {
    let args = CommandLine.arguments
    guard args.count == 4 else { fail("Usage: verify-update.swift FEED ZIP EXPECTED_URL") }
    let plist = try Data(contentsOf: URL(fileURLWithPath: "Eirlo/Info.plist"))
    guard let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any],
          let encoded = info["SUPublicEDKey"] as? String, let key = Data(base64Encoded: encoded)
    else { fail("Missing Sparkle public key.") }
    try verify(Data(contentsOf: URL(fileURLWithPath: args[1])),
               archive: Data(contentsOf: URL(fileURLWithPath: args[2])), url: args[3], publicKey: key)
    print("Verified Sparkle feed and archive signatures.")
} catch {
    fail(error.localizedDescription)
}
