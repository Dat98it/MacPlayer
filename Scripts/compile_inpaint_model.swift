import Foundation
import CoreML
import CryptoKit

// Compile locally; the installed app never downloads a model or sends a photo anywhere.
let args = CommandLine.arguments
guard args.count == 3 else { fatalError("compile_inpaint_model.swift <LaMa.mlpackage> <destination.mlmodelc>") }
let source = URL(fileURLWithPath: args[1]), destination = URL(fileURLWithPath: args[2])
let pins = [
    "Manifest.json": "c814fff3cedf827c044094545ef80b0280b6cb8dd0e5c0bcf69fd31921191e58",
    "Data/com.apple.CoreML/model.mlmodel": "06a100ef99e0fd16326a3a8c4a687d13f7b26f544ea906a75338932d8554f953",
    "Data/com.apple.CoreML/weights/weight.bin": "d0541f6044a94cd4982bfdac074fc1ccfe11d8f1f590c299d6b5071b501fc184",
]
for (path, expected) in pins {
    let bytes = try Data(contentsOf: source.appendingPathComponent(path))
    let actual = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    guard actual == expected else { fatalError("LaMa model checksum failed: \(path)") }
}
let compiled = try MLModel.compileModel(at: source)
defer { try? FileManager.default.removeItem(at: compiled) }
try FileManager.default.copyItem(at: compiled, to: destination)
