import CryptoKit
import Foundation
import Darwin

// Only the public key and signature are printed. Never put the key in a checkout.
let args = CommandLine.arguments
guard args.count >= 3 else {exit(1)}
let url = URL(fileURLWithPath:args[2])
if args[1] == "init" {
    umask(0o077)
    let key = Curve25519.Signing.PrivateKey()
    try key.rawRepresentation.write(to:url,options:.withoutOverwriting)
    print(key.publicKey.rawRepresentation.base64EncodedString())
} else {
    guard args.count == 5, args[1] == "sign" else {exit(1)}
    let props = try FileManager.default.attributesOfItem(atPath:url.path)
    guard props[.type] as? FileAttributeType == .typeRegular,
          let mode = props[.posixPermissions] as? NSNumber, mode.intValue & 0o077 == 0 else {exit(2)}
    let k = try Curve25519.Signing.PrivateKey(rawRepresentation:Data(contentsOf:url))
    guard k.publicKey.rawRepresentation.base64EncodedString() == args[3] else {exit(3)}
    let data = try Data(contentsOf:URL(fileURLWithPath:args[4]))
    let signature = try k.signature(for:data)
    guard k.publicKey.isValidSignature(signature,for:data) else {exit(4)}
    print(signature.base64EncodedString())
}
