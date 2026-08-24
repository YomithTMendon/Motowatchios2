import Foundation
import Security

/// Everything here is reverse-engineered from two btsnoop captures of the
/// Android app talking to the watch. Nothing in this file has been tested
/// against real hardware — treat it as a documented best guess, not a spec.
enum MotoProtocol {

    // MARK: - Outer framing: AA <len u16 LE> <payload> <checksum>

    /// ⚠️ UNVERIFIED. Across ~465 known-good (payload, checksum) pairs from
    /// both captures, plain sum-mod-256, XOR, two's-complement-sum, and ~50
    /// CRC-8 variants were all tried against every plausible byte range
    /// (with/without the 0xAA byte, with/without the length bytes, inner
    /// payload only) — best hit rate was 6/465, i.e. noise. So this is
    /// *not confirmed*. Using plain sum-mod-256 over the full
    /// AA+len+payload range as a placeholder. If the watch silently ignores
    /// every outgoing message, this is the first thing to suspect — swap in
    /// a different formula here once one is found (e.g. from the
    /// decompiled APK, since it's very likely just a named constant/table
    /// in source that a black-box packet capture can't reveal).
    static func checksum(_ bytes: [UInt8]) -> UInt8 {
        bytes.reduce(0) { UInt8((Int($0) + Int($1)) & 0xff) }
    }

    /// Wraps a payload for sending: AA + len(u16 LE) + payload + checksum.
    static func frame(payload: [UInt8]) -> Data {
        var body: [UInt8] = [0xAA]
        let len = UInt16(payload.count)
        body.append(UInt8(len & 0xff))
        body.append(UInt8((len >> 8) & 0xff))
        body.append(contentsOf: payload)
        body.append(checksum(body)) // checksum over AA + len + payload
        return Data(body)
    }

    struct ParsedFrame {
        let seq: UInt8
        let type1: UInt8
        let type2: UInt8
        let inner: [UInt8]   // bytes after seq/type1/type2, i.e. the protobuf-ish body
        let checksumOK: Bool
    }

    /// Unwraps an incoming notification/write value. Returns nil if it
    /// doesn't even look like our framing (doesn't start with 0xAA or the
    /// declared length doesn't match what's actually present).
    static func parse(_ data: Data) -> ParsedFrame? {
        let b = [UInt8](data)
        guard b.count >= 6, b[0] == 0xAA else { return nil }
        let len = Int(b[1]) | (Int(b[2]) << 8)
        guard b.count == 3 + len + 1 else { return nil }
        let payload = Array(b[3..<(3 + len)])
        guard payload.count >= 3 else { return nil }
        let trailer = b[3 + len]
        let ok = checksum(Array(b[0..<(3 + len)])) == trailer
        return ParsedFrame(seq: payload[0], type1: payload[1], type2: payload[2],
                            inner: Array(payload[3...]), checksumOK: ok)
    }

    // MARK: - Minimal protobuf helper

    /// Builds a single length-delimited field (field number 1, wire type 2)
    /// wrapping raw bytes — the shape every message we've seen so far uses
    /// (Nonce/Token/HMacSha256/the key-exchange blobs are all just this).
    static func protobufBytesField1(_ value: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [0x0a, UInt8(value.count)] // tag=field1/len-delim, len (assumes <128 bytes, true for everything seen so far)
        out.append(contentsOf: value)
        return out
    }

    // MARK: - Known handshake messages (see moto-watch-protocol-notes.md §11)

    /// Step 1: ask the watch for its device ID. Empty payload, seq=0x00.
    static func deviceIdRequest() -> Data {
        frame(payload: [0x00, 0x10, 0x03])
    }

    /// Step 2: send our own 32 random bytes. The watch replies with its own
    /// 32 bytes; what happens after that (how the persistent per-pairing
    /// value at type 0x10,0x05 gets derived) is the part we're testing —
    /// see the README. Pass in fresh SecRandom bytes each time.
    static func keyExchange(myRandom32: [UInt8]) -> Data {
        precondition(myRandom32.count == 32, "expected 32 random bytes")
        var payload: [UInt8] = [0x00, 0x10, 0x04]
        payload.append(contentsOf: protobufBytesField1(myRandom32))
        return frame(payload: payload)
    }

    /// Generic empty-payload request for a given (type1, type2) — useful
    /// for poking at other known command types (e.g. 0x13,0x03) while
    /// testing, without writing a dedicated builder for each one yet.
    static func emptyRequest(type1: UInt8, type2: UInt8) -> Data {
        frame(payload: [0x00, type1, type2])
    }

    static func randomBytes32() -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 32)
        let result = SecRandomCopyBytes(kSecRandomDefault, 32, &bytes)
        precondition(result == errSecSuccess, "SecRandomCopyBytes failed")
        return bytes
    }
}
