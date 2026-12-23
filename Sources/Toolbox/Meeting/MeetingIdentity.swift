import Foundation
import Security

/// OpenAI's RS256 ID tokens. Trust only the fixed issuer's public key set, never keys from the token.
struct MeetingIdentity {
    let subject: String
    let label: String

    private struct KeySet: Decodable {
        struct Key: Decodable { let kid: String; let kty: String; let n: String?; let e: String?; let alg: String?; let use: String? }
        let keys: [Key]
    }

    private struct Header: Decodable {
        let kid: String
        let alg: String
        let crit: [String]?
    }

    static let invalid = MeetingFailure("Couldn’t verify the ChatGPT identity. Sign in again.")

    static func verify(token: String, keySet: Data, client: String, nonce: String, now: Date = Date()) throws -> Self {
        let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard token.count < 64_000, parts.count == 3,
              let header = Data(meetingBase64: parts[0]), let claims = Data(meetingBase64: parts[1]),
              let signature = Data(meetingBase64: parts[2]) else { throw invalid }
        let info = try JSONDecoder().decode(Header.self, from: header)
        let keys = try JSONDecoder().decode(KeySet.self, from: keySet)
        guard info.alg == "RS256", info.crit == nil, !info.kid.isEmpty,
              let match = keys.keys.first(where: { $0.kid == info.kid && $0.kty == "RSA" }),
              match.alg == nil || match.alg == "RS256", match.use == nil || match.use == "sig",
              let n = match.n.flatMap(Data.init(meetingBase64:)), let e = match.e.flatMap(Data.init(meetingBase64:)),
              (256...1024).contains(n.count), (1...8).contains(e.count) else { throw invalid }
        let der = field(0x30, integer(n) + integer(e))
        let options: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic]
        guard let key = SecKeyCreateWithData(der as CFData, options as CFDictionary, nil),
              SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256, Data((parts[0] + "." + parts[1]).utf8) as CFData, signature as CFData, nil),
              let json = try JSONSerialization.jsonObject(with: claims) as? [String: Any] else { throw invalid }
        return try validate(json, client: client, nonce: nonce, now: now)
    }

    static func validate(_ claims: [String: Any], client: String, nonce: String, now: Date) throws -> Self {
        let audiences = claims["aud"] as? [String] ?? [claims["aud"] as? String ?? ""]
        let azp = claims["azp"] as? String
        guard !client.isEmpty, !nonce.isEmpty, claims["iss"] as? String == "https://auth.openai.com", audiences.contains(client),
              azp == client || (claims["azp"] == nil && audiences.count == 1),
              let exp = claims["exp"] as? Double, exp > now.timeIntervalSince1970,
              (claims["nbf"] as? Double ?? 0) <= now.timeIntervalSince1970, claims["nonce"] as? String == nonce,
              let sub = claims["sub"] as? String, !sub.isEmpty else { throw invalid }
        return Self(subject: sub, label: claims["email"] as? String ?? claims["name"] as? String ?? "ChatGPT account")
    }

    /// Security.framework imports RSA public keys in ASN.1 PKCS#1 representation.
    private static func field(_ tag: UInt8, _ value: Data) -> Data {
        let count = value.count
        var bytes = Data([tag])
        if count < 128 { bytes.append(UInt8(count)) }
        else if count < 256 { bytes.append(contentsOf: [0x81, UInt8(count)]) }
        else { bytes.append(contentsOf: [0x82, UInt8(count >> 8), UInt8(count & 255)]) }
        return bytes + value
    }

    private static func integer(_ value: Data) -> Data {
        field(0x02, (value.first ?? 0) >= 128 ? Data([0]) + value : value)
    }
}
