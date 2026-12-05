//
//  ESignQNQCrypto.swift
//  LiveContainerSwiftUI
//
//  Decoder for the encrypted "QNQ" (全能签 / 轻松签) source payload flavour.
//
//  QNQ sources ship either a plain JSON document, or a base64/hex blob that is
//  AES encrypted with one of a small set of well known shared keys. The payload
//  is wrapped inside fields such as `data`, `content`, `payload` or `encrypted`.
//
//  The candidate key list, the URL heuristic (`qnq_`) and the "known QNQ
//  decoders" fallback behaviour mirror the reference implementation.
//

import Foundation

#if canImport(CommonCrypto)
import CommonCrypto
#endif

enum ESignQNQError: Error, Equatable {
    case invalidBase64
    case invalidPayload
    case cryptoUnavailable
    case decryptionFailed
    /// Not even a cipher blob (too short / wrong encoding)
    /// (reference: `QNQCryptoError.invalidData`).
    case invalidData
    /// A cipher blob that none of the registered decoders could open
    /// (reference: `QNQCryptoError.keyError`).
    case keyError
}

enum ESignQNQCrypto {

    /// Shared keys observed in the wild. Order matters: the fastest matching
    /// key wins, and the first successful plaintext is returned.
    static let candidateKeys: [String] = [
        "qnq_encrypt_key!",
        "qnq_key_20231024",
        "quannengqian2023",
        "quannengqian2024",
        "qnq2024encrypted",
        "appstore20240101",
        "nuosike_2024_key",
        "appds.cn_app_key",
        "app.appds.cn_key",
        "appstore_appds__",
        "1234567890123456"
    ]

    static let candidateIVs: [String] = [
        "",
        "1234567890123456",
        "qnq_encrypt_key!"
    ]

    /// A source is considered QNQ flavoured when its address carries the marker
    /// used by the reference sources (`.../qnq_xxx.json`).
    static func looksLikeQNQURL(_ url: URL) -> Bool {
        let lowered = url.absoluteString.lowercased()
        if lowered.contains("qnq_") { return true }
        if lowered.contains("nuosike.com") { return true }
        if lowered.contains("/qnq") { return true }
        return false
    }

    /// True when the given decoded JSON object advertises itself as QNQ.
    static func isQNQPayloadMarker(_ object: Any) -> Bool {
        guard let dict = object as? [String: Any] else { return false }
        for key in ["is_qnq", "isQNQ", "_isQNQ", "qnq", "encrypt", "encrypted", "isEncrypt"] {
            if let value = dict[key] {
                if let bool = value as? Bool, bool { return true }
                if let number = value as? NSNumber, number.boolValue { return true }
                if let string = value as? String {
                    let lowered = string.lowercased()
                    if lowered == "1" || lowered == "true" || lowered == "yes" || lowered == "qnq" {
                        return true
                    }
                }
            }
        }
        if let type = (dict["source_type"] as? String)?.lowercased(), type.contains("qnq") {
            return true
        }
        return false
    }

    // MARK: - Public entry points

    /// Attempts to decode an encrypted string payload into JSON.
    /// Returns the decoded JSON object on success.
    static func decodeEncryptedString(_ raw: String) -> Any? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Plain JSON shipped inside a string field.
        if trimmed.hasPrefix("{") || trimmed.hasPrefix("[") {
            if let data = trimmed.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data) {
                return object
            }
        }

        guard let cipher = dataFromEncoded(trimmed) else { return nil }
        return decryptPayload(cipher)
    }

    /// Decodes a payload blob (already binary) into JSON.
    static func decodeEncryptedData(_ data: Data) -> Any? {
        // Some sources double-encode: the blob is itself base64 text.
        if let text = String(data: data, encoding: .utf8) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("{") || trimmed.hasPrefix("["),
               let jsonData = trimmed.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: jsonData) {
                return object
            }
            if let inner = dataFromEncoded(trimmed), inner.count >= 16 {
                if let object = decryptPayload(inner) { return object }
            }
        }
        return decryptPayload(data)
    }

    static func dataFromEncoded(_ raw: String) -> Data? {
        var text = raw
        // strip PEM-ish wrappers / whitespace
        text = text.replacingOccurrences(of: "\n", with: "")
        text = text.replacingOccurrences(of: "\r", with: "")
        text = text.replacingOccurrences(of: " ", with: "")

        // hex
        if text.count >= 32, text.count % 2 == 0,
           text.range(of: "^[0-9a-fA-F]+$", options: .regularExpression) != nil {
            var data = Data(capacity: text.count / 2)
            var index = text.startIndex
            while index < text.endIndex {
                let next = text.index(index, offsetBy: 2)
                if let byte = UInt8(text[index..<next], radix: 16) {
                    data.append(byte)
                } else {
                    break
                }
                index = next
            }
            if !data.isEmpty { return data }
        }

        // base64 (standard + url safe, padded/unpadded)
        var base64 = text
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        if let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters), !data.isEmpty {
            return data
        }
        return nil
    }

    // MARK: - AES

    // MARK: - Decoder registry

    /// One known QNQ recipe: a shared key plus the block mode it was used with.
    struct Decoder: Sendable, Hashable {
        let key: String
        let mode: CCOperationMode

        var label: String { "\(key)/\(mode == .cbc ? "cbc" : "ecb")" }
    }

    /// Outcome of trying every known recipe. The reference names the key that failed
    /// (`encrypted key ... did not match known QNQ decoders`) instead of reporting a
    /// bare "could not decrypt", so the registry keeps the identity around.
    enum DecodeOutcome {
        case decoded(Any, decoder: Decoder)
        case keyNotFound
    }

    /// Registry of every recipe known so far. Supporting a new QNQ variant means
    /// appending one entry instead of extending a nested search loop.
    static let decoders: [Decoder] = candidateKeys.flatMap { key in
        [Decoder(key: key, mode: .cbc), Decoder(key: key, mode: .ecb)]
    }

    static func decode(_ cipher: Data) -> DecodeOutcome {
        for decoder in decoders {
            for keyBytes in keyVariants(decoder.key) {
                // ECB carries no IV; CBC tries every candidate.
                for iv in (decoder.mode == .ecb ? [""] : candidateIVs) {
                    if let plain = aesDecrypt(cipher, key: keyBytes, iv: iv, mode: decoder.mode),
                       let object = jsonObject(from: plain) {
                        return .decoded(object, decoder: decoder)
                    }
                }
            }
        }
        return .keyNotFound
    }

    static func decryptPayload(_ cipher: Data) -> Any? {
        if case .decoded(let object, _) = decode(cipher) { return object }
        return nil
    }

    /// Detailed variant so callers can distinguish `invalidData` (not even a cipher
    /// blob) from `keyError` (a cipher blob no known decoder could open).
    static func decodeDetailed(_ data: Data) -> Result<Any, ESignQNQError> {
        let cipher: Data
        if let text = String(data: data, encoding: .utf8) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("{") || trimmed.hasPrefix("["),
               let jsonData = trimmed.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: jsonData) {
                return .success(object)
            }
            if let inner = dataFromEncoded(trimmed), inner.count >= 16 {
                cipher = inner
            } else {
                cipher = data
            }
        } else {
            cipher = data
        }
        guard cipher.count >= 16 else { return .failure(.invalidData) }
        switch decode(cipher) {
        case .decoded(let object, _): return .success(object)
        case .keyNotFound: return .failure(.keyError)
        }
    }

    enum CCOperationMode {
        case cbc
        case ecb
    }

    static func keyVariants(_ key: String) -> [Data] {
        var variants: [Data] = []
        let raw = Data(key.utf8)
        if [16, 24, 32].contains(raw.count) {
            variants.append(raw)
        }
        // md5(key) -> 16 bytes
        if let md5 = md5Data(raw) {
            variants.append(md5)
            variants.append(md5 + md5)
        }
        // padded / truncated to the AES block sizes
        for size in [16, 24, 32] {
            if raw.count >= size {
                variants.append(raw.prefix(size))
            } else {
                var padded = raw
                while padded.count < size { padded.append(0) }
                variants.append(padded)
            }
        }
        if let sha = sha256Data(raw) {
            variants.append(sha)
        }
        // dedupe while keeping order
        var seen = Set<Data>()
        var result: [Data] = []
        for item in variants where !seen.contains(item) {
            seen.insert(item)
            result.append(item)
        }
        return result
    }

    static func aesDecrypt(_ cipher: Data, key: Data, iv: String, mode: CCOperationMode) -> Data? {
        #if canImport(CommonCrypto)
        guard [16, 24, 32].contains(key.count), !cipher.isEmpty else { return nil }
        let ivData: Data?
        switch mode {
        case .cbc:
            if iv.isEmpty {
                ivData = Data(repeating: 0, count: 16)
            } else {
                var ivBytes = Data(iv.utf8)
                if ivBytes.count < 16 {
                    while ivBytes.count < 16 { ivBytes.append(0) }
                }
                ivData = ivBytes.prefix(16)
            }
        case .ecb:
            ivData = nil
        }

        let bufferSize = cipher.count + kCCBlockSizeAES128
        var buffer = Data(count: bufferSize)
        var moved = 0
        let algorithm: CCAlgorithm = CCAlgorithm(kCCAlgorithmAES)

        let status: CCCryptorStatus = buffer.withUnsafeMutableBytes { outPtr in
            cipher.withUnsafeBytes { inPtr in
                key.withUnsafeBytes { keyPtr in
                    if let ivData {
                        return ivData.withUnsafeBytes { ivPtr in
                            CCCrypt(
                                CCOperation(kCCDecrypt),
                                algorithm,
                                CCOptions(mode == .cbc ? 0 : kCCOptionECBMode),
                                keyPtr.baseAddress, key.count,
                                ivPtr.baseAddress,
                                inPtr.baseAddress, cipher.count,
                                outPtr.baseAddress, bufferSize,
                                &moved
                            )
                        }
                    } else {
                        return CCCrypt(
                            CCOperation(kCCDecrypt),
                            algorithm,
                            CCOptions(kCCOptionECBMode),
                            keyPtr.baseAddress, key.count,
                            nil,
                            inPtr.baseAddress, cipher.count,
                            outPtr.baseAddress, bufferSize,
                            &moved
                        )
                    }
                }
            }
        }

        guard status == kCCSuccess, moved > 0 else { return nil }
        return buffer.prefix(moved)
        #else
        return nil
        #endif
    }

    static func jsonObject(from plain: Data) -> Any? {
        // Trim trailing NUL padding that some sources leave behind.
        var data = plain
        while let last = data.last, last == 0 {
            data = data.dropLast()
        }
        if let object = try? JSONSerialization.jsonObject(with: data) {
            return object
        }
        if let text = String(data: data, encoding: .utf8) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let start = trimmed.firstIndex(where: { $0 == "{" || $0 == "[" }) {
                let candidate = String(trimmed[start...])
                if let candidateData = candidate.data(using: .utf8),
                   let object = try? JSONSerialization.jsonObject(with: candidateData) {
                    return object
                }
            }
        }
        return nil
    }

    // MARK: - Digests

    static func md5Data(_ data: Data) -> Data? {
        #if canImport(CommonCrypto)
        var digest = Data(count: Int(CC_MD5_DIGEST_LENGTH))
        digest.withUnsafeMutableBytes { buffer in
            data.withUnsafeBytes { input in
                _ = CC_MD5(input.baseAddress,
                           CC_LONG(data.count),
                           buffer.baseAddress?.assumingMemoryBound(to: UInt8.self))
            }
        }
        return digest
        #else
        return nil
        #endif
    }

    static func sha256Data(_ data: Data) -> Data? {
        #if canImport(CommonCrypto)
        var digest = Data(count: Int(CC_SHA256_DIGEST_LENGTH))
        let ok: Bool = digest.withUnsafeMutableBytes { buffer in
            data.withUnsafeBytes { input in
                CC_SHA256(input.baseAddress, CC_LONG(data.count), buffer.baseAddress?.assumingMemoryBound(to: UInt8.self)) != nil
            }
        }
        return ok ? digest : nil
        #else
        return nil
        #endif
    }
}
