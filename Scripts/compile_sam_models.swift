import Foundation
import CoreML
import CryptoKit

// Compiles the three Segment Anything 2.1 Small packages (checked against their pins first) into <destination>/<name>.mlmodelc.
// Local only; the installed app never downloads a model or sends a photo anywhere.
let args = CommandLine.arguments
guard args.count == 3 else { fatalError("compile_sam_models.swift <SAM2 folder> <destination folder>") }
let source = URL(fileURLWithPath: args[1]), destination = URL(fileURLWithPath: args[2])
let pins: [String: [String: String]] = [
    "SAM2_1SmallImageEncoderFLOAT16": [
        "Manifest.json": "442f9102d1a37c2699fce89b1f5257d35ebd0a7096f1773501cb0aba94fe95b6",
        "Data/com.apple.CoreML/model.mlmodel": "736602a3130875072f843df123ce3ceff41ec2f917a867da56f7c2264d81a567",
        "Data/com.apple.CoreML/weights/weight.bin": "6128a58f10cbcb7797bd12a7ec1e05ab4e9f8c80bd14ed05bbc43a9c9935a9c3"],
    "SAM2_1SmallPromptEncoderFLOAT16": [
        "Manifest.json": "b368a8e831599464347890a79c054df143c163d9928e3e0a2ab6ef7c00a425d4",
        "Data/com.apple.CoreML/model.mlmodel": "3a83c167d8bd63e80f86349a78c2ab0527ce97eca1f848a4ce57fe5351241fa3",
        "Data/com.apple.CoreML/weights/weight.bin": "e29c6c65ef7754f8f6ed26155ca39ea703de3a7f576be5a7d3b8e29545059f31"],
    "SAM2_1SmallMaskDecoderFLOAT16": [
        "Manifest.json": "d95d732931f590dbf6a08ea1fe58a6659ced8971c5b2a671d79091be1a63b9e1",
        "Data/com.apple.CoreML/model.mlmodel": "3536b71674dc706381f42833b55627fd3d1f2c1b68a365b49255284b4f7b55c7",
        "Data/com.apple.CoreML/weights/weight.bin": "dbc4910c434fee657ed9f001da7abcb467d2a37ac235099c6aa47628b122ec4e"],
]
try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
for (name, files) in pins.sorted(by: { $0.key < $1.key }) {
    let package = source.appendingPathComponent("\(name).mlpackage")
    for (path, expected) in files {
        let bytes = try Data(contentsOf: package.appendingPathComponent(path))
        let actual = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        guard actual == expected else { fatalError("SAM model checksum failed: \(name)/\(path)") }
    }
    let compiled = try MLModel.compileModel(at: package)
    let out = destination.appendingPathComponent("\(name).mlmodelc")
    try? FileManager.default.removeItem(at: out)
    try FileManager.default.copyItem(at: compiled, to: out)
    try? FileManager.default.removeItem(at: compiled)
}
