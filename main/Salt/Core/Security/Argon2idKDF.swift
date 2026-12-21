//
//  Argon2idKDF.swift
//  Salt
//
//  Pure-Swift RFC 7693 BLAKE2b and RFC 9106 Argon2id (type = 2, version = 0x13)
//  memory-hard password key derivation function for encrypted Salt recovery backups.
//

import Foundation

struct Argon2idParameters: Codable, Equatable, Sendable {
    let memoryKiB: UInt32
    let iterations: UInt32
    let parallelism: UInt32
    let tagLength: UInt32
    let version: UInt32

    init(
        memoryKiB: UInt32,
        iterations: UInt32,
        parallelism: UInt32,
        tagLength: UInt32 = 32,
        version: UInt32 = 0x13
    ) {
        self.memoryKiB = memoryKiB
        self.iterations = iterations
        self.parallelism = parallelism
        self.tagLength = tagLength
        self.version = version
    }

    /// 32 MiB memory-hard profile suitable for interactive iOS backup sealing/recovery.
    static let productionMobile = Argon2idParameters(
        memoryKiB: 32_768,
        iterations: 3,
        parallelism: 1,
        tagLength: 32
    )

    /// Official RFC 9106 Section 5.3 Argon2id Known-Answer Test parameters.
    static let rfc9106TestVector = Argon2idParameters(
        memoryKiB: 32,
        iterations: 3,
        parallelism: 4,
        tagLength: 32
    )

    /// Lightweight 1 MiB profile for rapid unit-test round-trips.
    static let fastUnitTest = Argon2idParameters(
        memoryKiB: 1_024,
        iterations: 2,
        parallelism: 1,
        tagLength: 32
    )
}

enum Argon2idError: LocalizedError, Sendable {
    case invalidParameters(String)

    var errorDescription: String? {
        switch self {
        case .invalidParameters(let reason):
            return "Invalid Argon2id parameters: \(reason)"
        }
    }
}

enum Argon2idKDF {
    private static let blockWordCount = 128 // 1024 bytes = 128 * UInt64
    private static let blockByteCount = 1024
    private static let syncPoints = 4
    private static let argon2idType: UInt32 = 2
    private static let argon2Version13: UInt32 = 0x13

    static func deriveKey(
        password: Data,
        salt: Data,
        secret: Data = Data(),
        associatedData: Data = Data(),
        parameters: Argon2idParameters = .productionMobile
    ) throws -> Data {
        let p = Int(parameters.parallelism)
        let t = Int(parameters.iterations)
        let m = Int(parameters.memoryKiB)
        let tagLen = Int(parameters.tagLength)

        guard p >= 1 else { throw Argon2idError.invalidParameters("parallelism must be >= 1") }
        guard t >= 1 else { throw Argon2idError.invalidParameters("iterations must be >= 1") }
        guard m >= 8 * p else { throw Argon2idError.invalidParameters("memoryKiB must be >= 8 * parallelism") }
        guard tagLen >= 4 else { throw Argon2idError.invalidParameters("tagLength must be >= 4") }
        guard salt.count >= 8 else { throw Argon2idError.invalidParameters("salt must be >= 8 bytes") }
        guard parameters.version == argon2Version13 else {
            throw Argon2idError.invalidParameters("unsupported Argon2 version \(parameters.version)")
        }

        let memoryBlocks = 4 * p * (m / (4 * p))
        let laneLength = memoryBlocks / p
        let segmentLength = laneLength / Self.syncPoints

        var h0Input = Data()
        appendLE32(parameters.parallelism, to: &h0Input)
        appendLE32(parameters.tagLength, to: &h0Input)
        appendLE32(parameters.memoryKiB, to: &h0Input)
        appendLE32(parameters.iterations, to: &h0Input)
        appendLE32(parameters.version, to: &h0Input)
        appendLE32(Self.argon2idType, to: &h0Input)
        appendLE32(UInt32(password.count), to: &h0Input)
        h0Input.append(password)
        appendLE32(UInt32(salt.count), to: &h0Input)
        h0Input.append(salt)
        appendLE32(UInt32(secret.count), to: &h0Input)
        h0Input.append(secret)
        appendLE32(UInt32(associatedData.count), to: &h0Input)
        h0Input.append(associatedData)

        var h0 = BLAKE2b.hash(h0Input, outputLength: 64)
        h0Input.resetBytes(in: 0..<h0Input.count)

        var memory = [UInt64](repeating: 0, count: memoryBlocks * Self.blockWordCount)
        defer {
            memory.withUnsafeMutableBufferPointer { buf in
                buf.update(repeating: 0)
            }
            h0.resetBytes(in: 0..<h0.count)
        }

        // Initial 2 blocks per lane: B[lane][0], B[lane][1]
        for lane in 0..<p {
            for col in 0..<2 {
                var seedInput = Data(capacity: 72)
                seedInput.append(h0)
                appendLE32(UInt32(col), to: &seedInput)
                appendLE32(UInt32(lane), to: &seedInput)
                var blockBytes = blake2bLong(seedInput, outputLength: Self.blockByteCount)
                loadBlock(blockBytes, into: &memory, offset: (lane * laneLength + col) * Self.blockWordCount)
                blockBytes.resetBytes(in: 0..<blockBytes.count)
            }
        }

        var prevBlock = [UInt64](repeating: 0, count: Self.blockWordCount)
        var refBlock = [UInt64](repeating: 0, count: Self.blockWordCount)
        var nextBlock = [UInt64](repeating: 0, count: Self.blockWordCount)
        var zeroBlock = [UInt64](repeating: 0, count: Self.blockWordCount)
        var addrInput = [UInt64](repeating: 0, count: Self.blockWordCount)
        var addrBlock = [UInt64](repeating: 0, count: Self.blockWordCount)
        var tmpAddr = [UInt64](repeating: 0, count: Self.blockWordCount)

        defer {
            prevBlock.withUnsafeMutableBufferPointer { $0.update(repeating: 0) }
            refBlock.withUnsafeMutableBufferPointer { $0.update(repeating: 0) }
            nextBlock.withUnsafeMutableBufferPointer { $0.update(repeating: 0) }
            addrInput.withUnsafeMutableBufferPointer { $0.update(repeating: 0) }
            addrBlock.withUnsafeMutableBufferPointer { $0.update(repeating: 0) }
            tmpAddr.withUnsafeMutableBufferPointer { $0.update(repeating: 0) }
        }

        for pass in 0..<t {
            for slice in 0..<Self.syncPoints {
                for lane in 0..<p {
                    let isDataIndependent = (pass == 0 && slice < 2)
                    var addrCounter: UInt64 = 0

                    if isDataIndependent {
                        for idx in 0..<Self.blockWordCount { addrInput[idx] = 0 }
                        addrInput[0] = UInt64(pass)
                        addrInput[1] = UInt64(lane)
                        addrInput[2] = UInt64(slice)
                        addrInput[3] = UInt64(memoryBlocks)
                        addrInput[4] = UInt64(t)
                        addrInput[5] = UInt64(Self.argon2idType)
                    }

                    let startIndex = (pass == 0 && slice == 0) ? 2 : 0
                    for index in startIndex..<segmentLength {
                        let currCol = slice * segmentLength + index
                        let currOffset = (lane * laneLength + currCol) * Self.blockWordCount
                        let prevCol = (currCol == 0) ? (laneLength - 1) : (currCol - 1)
                        let prevOffset = (lane * laneLength + prevCol) * Self.blockWordCount

                        let j1: UInt32
                        let j2: UInt32
                        if isDataIndependent {
                            let addrIndex = index % Self.blockWordCount
                            if index == startIndex || addrIndex == 0 {
                                addrCounter &+= 1
                                addrInput[6] = addrCounter
                                compressG(zeroBlock, addrInput, into: &tmpAddr)
                                compressG(zeroBlock, tmpAddr, into: &addrBlock)
                            }
                            let word = addrBlock[addrIndex]
                            j1 = UInt32(truncatingIfNeeded: word)
                            j2 = UInt32(truncatingIfNeeded: word >> 32)
                        } else {
                            let word = memory[prevOffset]
                            j1 = UInt32(truncatingIfNeeded: word)
                            j2 = UInt32(truncatingIfNeeded: word >> 32)
                        }

                        let refLane: Int = (pass == 0 && slice == 0) ? lane : Int(j2 % UInt32(p))
                        let refAreaSize: Int
                        if pass == 0 {
                            if slice == 0 {
                                refAreaSize = index - 1
                            } else if refLane == lane {
                                refAreaSize = slice * segmentLength + index - 1
                            } else {
                                refAreaSize = slice * segmentLength - (index == 0 ? 1 : 0)
                            }
                        } else {
                            if refLane == lane {
                                refAreaSize = laneLength - segmentLength + index - 1
                            } else {
                                refAreaSize = laneLength - segmentLength - (index == 0 ? 1 : 0)
                            }
                        }

                        let x = (UInt64(j1) &* UInt64(j1)) >> 32
                        let y = (UInt64(refAreaSize) &* x) >> 32
                        let relativePos = refAreaSize - 1 - Int(y)
                        let startPos = (pass == 0) ? 0 : ((slice == 3) ? 0 : (slice + 1) * segmentLength)
                        let refCol = (startPos + relativePos) % laneLength
                        let refOffset = (refLane * laneLength + refCol) * Self.blockWordCount

                        for w in 0..<Self.blockWordCount {
                            prevBlock[w] = memory[prevOffset + w]
                            refBlock[w] = memory[refOffset + w]
                        }
                        compressG(prevBlock, refBlock, into: &nextBlock)

                        if pass == 0 {
                            for w in 0..<Self.blockWordCount {
                                memory[currOffset + w] = nextBlock[w]
                            }
                        } else {
                            for w in 0..<Self.blockWordCount {
                                memory[currOffset + w] ^= nextBlock[w]
                            }
                        }
                    }
                }
            }
        }

        // Finalize: XOR last block of each lane
        var finalBlock = [UInt64](repeating: 0, count: Self.blockWordCount)
        defer { finalBlock.withUnsafeMutableBufferPointer { $0.update(repeating: 0) } }

        for lane in 0..<p {
            let offset = (lane * laneLength + (laneLength - 1)) * Self.blockWordCount
            for w in 0..<Self.blockWordCount {
                finalBlock[w] ^= memory[offset + w]
            }
        }

        var finalBytes = storeBlock(finalBlock)
        defer { finalBytes.resetBytes(in: 0..<finalBytes.count) }
        return blake2bLong(finalBytes, outputLength: tagLen)
    }

    // MARK: - Argon2 Compression Function G & Permutation P

    private static func compressG(_ x: [UInt64], _ y: [UInt64], into out: inout [UInt64]) {
        var r = [UInt64](repeating: 0, count: Self.blockWordCount)
        var z = [UInt64](repeating: 0, count: Self.blockWordCount)
        for i in 0..<Self.blockWordCount {
            let v = x[i] ^ y[i]
            r[i] = v
            z[i] = v
        }

        // Apply P to 8 rows of 16 words
        for row in 0..<8 {
            let b = row * 16
            permute16(
                &z,
                b + 0, b + 1, b + 2, b + 3,
                b + 4, b + 5, b + 6, b + 7,
                b + 8, b + 9, b + 10, b + 11,
                b + 12, b + 13, b + 14, b + 15
            )
        }

        // Apply P to 8 columns (pairs across 8 rows)
        for col in 0..<8 {
            let c = col * 2
            permute16(
                &z,
                c + 0, c + 1, 16 + c, 17 + c,
                32 + c, 33 + c, 48 + c, 49 + c,
                64 + c, 65 + c, 80 + c, 81 + c,
                96 + c, 97 + c, 112 + c, 113 + c
            )
        }

        for i in 0..<Self.blockWordCount {
            out[i] = z[i] ^ r[i]
        }
    }

    @inline(__always)
    private static func permute16(
        _ z: inout [UInt64],
        _ i0: Int, _ i1: Int, _ i2: Int, _ i3: Int,
        _ i4: Int, _ i5: Int, _ i6: Int, _ i7: Int,
        _ i8: Int, _ i9: Int, _ i10: Int, _ i11: Int,
        _ i12: Int, _ i13: Int, _ i14: Int, _ i15: Int
    ) {
        gb(&z, i0, i4, i8, i12)
        gb(&z, i1, i5, i9, i13)
        gb(&z, i2, i6, i10, i14)
        gb(&z, i3, i7, i11, i15)

        gb(&z, i0, i5, i10, i15)
        gb(&z, i1, i6, i11, i12)
        gb(&z, i2, i7, i8, i13)
        gb(&z, i3, i4, i9, i14)
    }

    @inline(__always)
    private static func gb(_ z: inout [UInt64], _ ia: Int, _ ib: Int, _ ic: Int, _ id: Int) {
        var a = z[ia], b = z[ib], c = z[ic], d = z[id]
        a = a &+ b &+ 2 &* (UInt64(UInt32(truncatingIfNeeded: a)) &* UInt64(UInt32(truncatingIfNeeded: b)))
        d = ror64(d ^ a, 32)
        c = c &+ d &+ 2 &* (UInt64(UInt32(truncatingIfNeeded: c)) &* UInt64(UInt32(truncatingIfNeeded: d)))
        b = ror64(b ^ c, 24)
        a = a &+ b &+ 2 &* (UInt64(UInt32(truncatingIfNeeded: a)) &* UInt64(UInt32(truncatingIfNeeded: b)))
        d = ror64(d ^ a, 16)
        c = c &+ d &+ 2 &* (UInt64(UInt32(truncatingIfNeeded: c)) &* UInt64(UInt32(truncatingIfNeeded: d)))
        b = ror64(b ^ c, 63)
        z[ia] = a; z[ib] = b; z[ic] = c; z[id] = d
    }

    @inline(__always)
    private static func ror64(_ x: UInt64, _ n: UInt64) -> UInt64 {
        (x >> n) | (x << (64 - n))
    }

    // MARK: - H' Variable-Length BLAKE2b (RFC 9106 Section 3.3)

    private static func blake2bLong(_ input: Data, outputLength: Int) -> Data {
        var prefix = Data(capacity: 4 + input.count)
        appendLE32(UInt32(outputLength), to: &prefix)
        prefix.append(input)

        if outputLength <= 64 {
            return BLAKE2b.hash(prefix, outputLength: outputLength)
        }

        var output = Data(capacity: outputLength)
        var v = BLAKE2b.hash(prefix, outputLength: 64)
        output.append(v.prefix(32))

        var remaining = outputLength - 32
        while remaining > 64 {
            v = BLAKE2b.hash(v, outputLength: 64)
            output.append(v.prefix(32))
            remaining -= 32
        }

        let tail = BLAKE2b.hash(v, outputLength: remaining)
        output.append(tail)
        return output
    }

    private static func appendLE32(_ value: UInt32, to data: inout Data) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private static func loadBlock(_ data: Data, into memory: inout [UInt64], offset: Int) {
        data.withUnsafeBytes { raw in
            for i in 0..<Self.blockWordCount {
                var word: UInt64 = 0
                let start = i * 8
                for b in 0..<8 {
                    word |= UInt64(raw[start + b]) << (b * 8)
                }
                memory[offset + i] = word
            }
        }
    }

    private static func storeBlock(_ block: [UInt64]) -> Data {
        var data = Data(capacity: Self.blockByteCount)
        for word in block {
            var le = word.littleEndian
            withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
        }
        return data
    }
}

// MARK: - Pure-Swift RFC 7693 BLAKE2b

private enum BLAKE2b {
    private static let iv: [UInt64] = [
        0x6a09e667f3bcc908, 0xbb67ae8584caa73b,
        0x3c6ef372fe94f82b, 0xa54ff53a5f1d36f1,
        0x510e527fade682d1, 0x9b05688c2b3e6c1f,
        0x1f83d9abfb41bd6b, 0x5be0cd19137e2179
    ]

    private static let sigma: [[Int]] = [
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15],
        [14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3],
        [11, 8, 12, 0, 5, 2, 15, 13, 10, 14, 3, 6, 7, 1, 9, 4],
        [7, 9, 3, 1, 13, 12, 11, 14, 2, 6, 5, 10, 4, 0, 15, 8],
        [9, 0, 5, 7, 2, 4, 10, 15, 14, 1, 11, 12, 6, 8, 3, 13],
        [2, 12, 6, 10, 0, 11, 8, 3, 4, 13, 7, 5, 15, 14, 1, 9],
        [12, 5, 1, 15, 14, 13, 4, 10, 0, 7, 6, 3, 9, 2, 8, 11],
        [13, 11, 7, 14, 12, 1, 3, 9, 5, 0, 15, 4, 8, 6, 2, 10],
        [6, 15, 14, 9, 11, 3, 0, 8, 12, 2, 13, 7, 1, 4, 10, 5],
        [10, 2, 8, 4, 7, 6, 1, 5, 15, 11, 9, 14, 3, 12, 13, 0],
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15],
        [14, 10, 4, 8, 9, 15, 13, 6, 1, 12, 0, 2, 11, 7, 5, 3]
    ]

    static func hash(_ data: Data, outputLength: Int) -> Data {
        var h = iv
        h[0] ^= 0x01010000 ^ UInt64(outputLength)

        let bytes = [UInt8](data)
        var offset = 0
        var t0: UInt64 = 0
        var t1: UInt64 = 0

        while bytes.count - offset > 128 {
            addCounter(&t0, &t1, 128)
            compress(&h, block: Array(bytes[offset..<(offset + 128)]), t0: t0, t1: t1, isLast: false)
            offset += 128
        }

        var finalBlock = [UInt8](repeating: 0, count: 128)
        let rem = bytes.count - offset
        for i in 0..<rem {
            finalBlock[i] = bytes[offset + i]
        }
        addCounter(&t0, &t1, UInt64(rem))
        compress(&h, block: finalBlock, t0: t0, t1: t1, isLast: true)

        var out = Data(capacity: outputLength)
        for word in h {
            var le = word.littleEndian
            withUnsafeBytes(of: &le) { out.append(contentsOf: $0) }
        }
        return out.prefix(outputLength)
    }

    private static func addCounter(_ t0: inout UInt64, _ t1: inout UInt64, _ inc: UInt64) {
        let (newT0, overflow) = t0.addingReportingOverflow(inc)
        t0 = newT0
        if overflow { t1 &+= 1 }
    }

    private static func compress(_ h: inout [UInt64], block: [UInt8], t0: UInt64, t1: UInt64, isLast: Bool) {
        var m = [UInt64](repeating: 0, count: 16)
        for i in 0..<16 {
            var word: UInt64 = 0
            let s = i * 8
            for b in 0..<8 {
                word |= UInt64(block[s + b]) << (b * 8)
            }
            m[i] = word
        }

        var v = [UInt64](repeating: 0, count: 16)
        for i in 0..<8 {
            v[i] = h[i]
            v[i + 8] = iv[i]
        }
        v[12] ^= t0
        v[13] ^= t1
        if isLast {
            v[14] = ~v[14]
        }

        for r in 0..<12 {
            let s = sigma[r]
            g(&v, 0, 4, 8, 12, m[s[0]], m[s[1]])
            g(&v, 1, 5, 9, 13, m[s[2]], m[s[3]])
            g(&v, 2, 6, 10, 14, m[s[4]], m[s[5]])
            g(&v, 3, 7, 11, 15, m[s[6]], m[s[7]])
            g(&v, 0, 5, 10, 15, m[s[8]], m[s[9]])
            g(&v, 1, 6, 11, 12, m[s[10]], m[s[11]])
            g(&v, 2, 7, 8, 13, m[s[12]], m[s[13]])
            g(&v, 3, 4, 9, 14, m[s[14]], m[s[15]])
        }

        for i in 0..<8 {
            h[i] ^= v[i] ^ v[i + 8]
        }
    }

    @inline(__always)
    private static func g(_ v: inout [UInt64], _ ia: Int, _ ib: Int, _ ic: Int, _ id: Int, _ x: UInt64, _ y: UInt64) {
        var a = v[ia], b = v[ib], c = v[ic], d = v[id]
        a = a &+ b &+ x
        d = ror64(d ^ a, 32)
        c = c &+ d
        b = ror64(b ^ c, 24)
        a = a &+ b &+ y
        d = ror64(d ^ a, 16)
        c = c &+ d
        b = ror64(b ^ c, 63)
        v[ia] = a; v[ib] = b; v[ic] = c; v[id] = d
    }

    @inline(__always)
    private static func ror64(_ x: UInt64, _ n: UInt64) -> UInt64 {
        (x >> n) | (x << (64 - n))
    }
}
