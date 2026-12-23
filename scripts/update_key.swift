// 自动更新的 Ed25519 签名 (Sparkle 用的格式: 公钥 / 签名都是 base64)
//   swift scripts/update_key.swift generate        → 输出「私钥 公钥」
//   SPACIOUS_UPDATE_KEY=<私钥> swift scripts/update_key.swift public
//   SPACIOUS_UPDATE_KEY=<私钥> swift scripts/update_key.swift sign <文件>   → 输出签名
// 私钥存在钥匙串里 (scripts/release.sh 会取), 不进仓库。
import CryptoKit
import Foundation

func fail(_ s: String) -> Never { FileHandle.standardError.write((s + "\n").data(using: .utf8)!); exit(1) }
func key() -> Curve25519.Signing.PrivateKey {
    guard let b = ProcessInfo.processInfo.environment["SPACIOUS_UPDATE_KEY"], let d = Data(base64Encoded: b),
          let k = try? Curve25519.Signing.PrivateKey(rawRepresentation: d) else { fail("缺少或不对的 SPACIOUS_UPDATE_KEY") }
    return k
}
let args = CommandLine.arguments.dropFirst()
switch args.first {
case "generate":
    let k = Curve25519.Signing.PrivateKey()
    print(k.rawRepresentation.base64EncodedString(), k.publicKey.rawRepresentation.base64EncodedString())
case "public":
    print(key().publicKey.rawRepresentation.base64EncodedString())
case "sign":
    guard let path = args.dropFirst().first, let data = FileManager.default.contents(atPath: path) else { fail("用法: sign <文件>") }
    let k = key()
    let sig = try k.signature(for: data)
    guard k.publicKey.isValidSignature(sig, for: data) else { fail("签名校验失败") }
    print(sig.base64EncodedString())
default:
    fail("用法: generate | public | sign <文件>")
}
