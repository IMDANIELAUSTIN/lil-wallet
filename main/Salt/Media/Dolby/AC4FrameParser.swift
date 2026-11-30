//
//  AC4FrameParser.swift
//  Salt
//
//  Swift 6 Sendable sync-frame parser for Dolby AC-4 (.ac4) elementary streams
//  per ETSI TS 103 190-1 Annex G (0xAC40 without CRC, 0xAC41 with 16-bit CRC).
//  Adapted from DolbyLaboratories/DAAPlay with memory-safe Data slicing.
//

import Foundation

enum AC4FrameParserError: LocalizedError, Sendable {
    case emptyStream
    case brokenSyncWord(offset: Int)
    case truncatedFrame(offset: Int)

    var errorDescription: String? {
        switch self {
        case .emptyStream:
            return "Empty AC-4 stream."
        case .brokenSyncWord(let offset):
            return "Invalid AC-4 sync word at byte offset \(offset)."
        case .truncatedFrame(let offset):
            return "Truncated AC-4 sync frame at byte offset \(offset)."
        }
    }
}

struct AC4SyncFrameIndex: Sendable {
    let offset: Int
    let length: Int
    let hasCRC: Bool
}

struct AC4FrameParser: Sendable {
    /// Standard AC-4 native frame rate: 2048 samples @ 48 kHz = ~42.6667ms per frame.
    static let sampleRate: Double = 48_000.0
    static let samplesPerFrame: Double = 2048.0
    static let secondsPerFrame: Double = samplesPerFrame / sampleRate

    private(set) var data: Data = Data()
    private(set) var frameIndices: [AC4SyncFrameIndex] = []

    var frameCount: Int { frameIndices.count }
    var durationSeconds: TimeInterval { Double(frameIndices.count) * Self.secondsPerFrame }

    mutating func parse(data: Data) throws {
        guard !data.isEmpty else { throw AC4FrameParserError.emptyStream }
        self.data = data
        self.frameIndices = try Self.indexFrames(in: data)
    }

    func frameData(at index: Int) -> Data? {
        guard frameIndices.indices.contains(index) else { return nil }
        let entry = frameIndices[index]
        let start = data.startIndex + entry.offset
        let end = start + entry.length
        guard end <= data.endIndex else { return nil }
        return data.subdata(in: start..<end)
    }

    static func countFrames(in data: Data) throws -> Int {
        try indexFrames(in: data).count
    }

    static func indexFrames(in data: Data) throws -> [AC4SyncFrameIndex] {
        guard !data.isEmpty else { throw AC4FrameParserError.emptyStream }

        var results: [AC4SyncFrameIndex] = []
        results.reserveCapacity(max(16, data.count / 1024))

        try data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.bindMemory(to: UInt8.self).baseAddress else {
                throw AC4FrameParserError.emptyStream
            }
            let total = rawBuf.count
            var offset = 0

            while offset < total {
                let remaining = total - offset
                guard remaining >= 4 else {
                    throw AC4FrameParserError.truncatedFrame(offset: offset)
                }

                let b0 = base[offset]
                let b1 = base[offset + 1]
                let hasCRC: Bool
                if b0 == 0xAC && b1 == 0x40 {
                    hasCRC = false
                } else if b0 == 0xAC && b1 == 0x41 {
                    hasCRC = true
                } else {
                    throw AC4FrameParserError.brokenSyncWord(offset: offset)
                }

                var headerLen = 2
                let payloadSize: Int
                if base[offset + 2] == 0xFF && base[offset + 3] == 0xFF {
                    guard remaining >= 7 else {
                        throw AC4FrameParserError.truncatedFrame(offset: offset)
                    }
                    payloadSize = (Int(base[offset + 4]) << 16)
                        | (Int(base[offset + 5]) << 8)
                        | Int(base[offset + 6])
                    headerLen += 5
                } else {
                    payloadSize = (Int(base[offset + 2]) << 8) | Int(base[offset + 3])
                    headerLen += 2
                }

                let frameLength = headerLen + payloadSize + (hasCRC ? 2 : 0)
                guard frameLength > headerLen, remaining >= frameLength else {
                    throw AC4FrameParserError.truncatedFrame(offset: offset)
                }

                results.append(AC4SyncFrameIndex(offset: offset, length: frameLength, hasCRC: hasCRC))
                offset += frameLength
            }
        }

        return results
    }
}
