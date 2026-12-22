//
//  SensorDiceEntropyEngine.swift
//  Salt
//
//  Hybrid CSPRNG + optional 3D dual-dice / CoreMotion entropy mixer.
//  Apple's hardware CSPRNG (`SecRandomCopyBytes`) is ALWAYS the primary baseline;
//  physical sensor frames and dice collisions supplement it via HKDF<SHA512>.
//

import Foundation
import CryptoKit
import Security
import Observation
#if canImport(CoreMotion)
import CoreMotion
#endif

enum EntropySourceMode: String, Codable, Sendable {
    case appleCSPRNGOnly
    case appleCSPRNGPlusDualDice

    var displayName: String {
        switch self {
        case .appleCSPRNGOnly:
            return "Apple Hardware CSPRNG"
        case .appleCSPRNGPlusDualDice:
            return "Apple CSPRNG + 3D Dual Dice (HKDF-SHA512)"
        }
    }
}

struct DiceRollSample: Equatable, Sendable {
    let die1Face: Int
    let die2Face: Int
    let impactImpulse: Double
    let orientationHash: UInt64
    let manualEntry: Bool

    init(
        die1Face: Int,
        die2Face: Int,
        impactImpulse: Double = 1.0,
        orientationHash: UInt64 = 0,
        manualEntry: Bool = false
    ) {
        self.die1Face = min(max(die1Face, 1), 6)
        self.die2Face = min(max(die2Face, 1), 6)
        self.impactImpulse = impactImpulse
        self.orientationHash = orientationHash
        self.manualEntry = manualEntry
    }
}

/// Secret-free audit receipt recording how a wallet seed was forged.
struct EntropyForgeReceipt: Codable, Equatable, Sendable {
    let mode: EntropySourceMode
    let createdAt: Date
    let bitStrength: Int
    let rollCount: Int
    let sensorFrameCount: Int
    let estimatedPhysicalEntropyBits: Double
    let mixingAlgorithm: String
}

enum EntropyEngineError: LocalizedError, Sendable {
    case csprngUnavailable(OSStatus)
    case invalidByteCount(Int)

    var errorDescription: String? {
        switch self {
        case .csprngUnavailable(let status):
            return "Apple hardware CSPRNG failed with status \(status)."
        case .invalidByteCount(let count):
            return "Unsupported entropy byte count \(count); expected 16 or 32."
        }
    }
}

@MainActor
@Observable
final class SensorDiceEntropyEngine {
    static let targetDualDiceRolls = 6

    private(set) var isSampling = false
    private(set) var rollCount = 0
    private(set) var sensorFrameCount = 0
    private(set) var recentDicePairs: [(Int, Int)] = []
    private(set) var estimatedPhysicalBits: Double = 0
    private(set) var currentGravity: (x: Double, y: Double, z: Double) = (0, -1, 0)
    private(set) var latestShakeMagnitude: Double = 0

    var readinessProgress: Double {
        let rollProgress = Double(rollCount) / Double(Self.targetDualDiceRolls)
        let sensorBonus = min(0.25, Double(sensorFrameCount) / 400.0)
        return min(1.0, rollProgress * 0.85 + sensorBonus)
    }

    private var sensorHasher = SHA512()
    private var diceHasher = SHA512()
    private var byteHistogram = [Int](repeating: 0, count: 256)
    private var histogramTotalBytes = 0
    private var lastSampleInstant = ContinuousClock.now

    #if canImport(CoreMotion)
    private let motionManager = CMMotionManager()
    #endif

    init() {}

    func reset() {
        sensorHasher = SHA512()
        diceHasher = SHA512()
        rollCount = 0
        sensorFrameCount = 0
        recentDicePairs.removeAll()
        estimatedPhysicalBits = 0
        byteHistogram = [Int](repeating: 0, count: 256)
        histogramTotalBytes = 0
        lastSampleInstant = ContinuousClock.now
    }

    func startMotionCapture() {
        guard !isSampling else { return }
        isSampling = true
        lastSampleInstant = ContinuousClock.now

        #if canImport(CoreMotion)
        guard motionManager.isDeviceMotionAvailable else { return }
        motionManager.deviceMotionUpdateInterval = 1.0 / 100.0
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            self.currentGravity = (motion.gravity.x, motion.gravity.y, motion.gravity.z)
            let ux = motion.userAcceleration.x
            let uy = motion.userAcceleration.y
            let uz = motion.userAcceleration.z
            self.latestShakeMagnitude = sqrt(ux * ux + uy * uy + uz * uz)

            self.ingestSensorSample(
                accel: (ux + motion.gravity.x, uy + motion.gravity.y, uz + motion.gravity.z),
                gyro: (motion.rotationRate.x, motion.rotationRate.y, motion.rotationRate.z),
                mag: (motion.magneticField.field.x, motion.magneticField.field.y, motion.magneticField.field.z),
                attitude: (motion.attitude.quaternion.x, motion.attitude.quaternion.y, motion.attitude.quaternion.z, motion.attitude.quaternion.w)
            )
        }
        #endif
    }

    func stopMotionCapture() {
        guard isSampling else { return }
        isSampling = false
        #if canImport(CoreMotion)
        motionManager.stopDeviceMotionUpdates()
        #endif
    }

    func ingestSensorSample(
        accel: (Double, Double, Double),
        gyro: (Double, Double, Double),
        mag: (Double, Double, Double),
        attitude: (Double, Double, Double, Double)
    ) {
        let now = ContinuousClock.now
        let delta = lastSampleInstant.duration(to: now)
        lastSampleInstant = now

        var sampleBytes = Data()
        appendDouble(accel.0, to: &sampleBytes)
        appendDouble(accel.1, to: &sampleBytes)
        appendDouble(accel.2, to: &sampleBytes)
        appendDouble(gyro.0, to: &sampleBytes)
        appendDouble(gyro.1, to: &sampleBytes)
        appendDouble(gyro.2, to: &sampleBytes)
        appendDouble(mag.0, to: &sampleBytes)
        appendDouble(mag.1, to: &sampleBytes)
        appendDouble(mag.2, to: &sampleBytes)
        appendDouble(attitude.0, to: &sampleBytes)
        appendDouble(attitude.1, to: &sampleBytes)
        appendDouble(attitude.2, to: &sampleBytes)
        appendDouble(attitude.3, to: &sampleBytes)
        var attoseconds = delta.components.attoseconds
        withUnsafeBytes(of: &attoseconds) { sampleBytes.append(contentsOf: $0) }

        sensorHasher.update(data: sampleBytes)
        sensorFrameCount += 1

        // Estimate empirical Shannon entropy over LSB jitter bytes
        let lsbSlice = [accel.0, accel.1, accel.2, gyro.0, gyro.1, gyro.2].map { value -> UInt8 in
            let bits = value.bitPattern
            return UInt8(truncatingIfNeeded: bits ^ (bits >> 8))
        }
        for b in lsbSlice {
            byteHistogram[Int(b)] += 1
            histogramTotalBytes += 1
        }
        recomputeEstimatedBits()
    }

    func ingestDiceRoll(_ sample: DiceRollSample) {
        let now = ContinuousClock.now
        let delta = lastSampleInstant.duration(to: now)
        lastSampleInstant = now

        var rollBytes = Data()
        rollBytes.append(UInt8(sample.die1Face))
        rollBytes.append(UInt8(sample.die2Face))
        rollBytes.append(sample.manualEntry ? 1 : 0)
        appendDouble(sample.impactImpulse, to: &rollBytes)
        var orient = sample.orientationHash.littleEndian
        withUnsafeBytes(of: &orient) { rollBytes.append(contentsOf: $0) }
        var attoseconds = delta.components.attoseconds
        withUnsafeBytes(of: &attoseconds) { rollBytes.append(contentsOf: $0) }

        diceHasher.update(data: rollBytes)
        rollCount += 1
        recentDicePairs.append((sample.die1Face, sample.die2Face))
        if recentDicePairs.count > 12 {
            recentDicePairs.removeFirst()
        }
        recomputeEstimatedBits()
    }

    func ingestManualCasinoDice(die1: Int, die2: Int) {
        ingestDiceRoll(
            DiceRollSample(
                die1Face: die1,
                die2Face: die2,
                impactImpulse: 0.0,
                orientationHash: UInt64(die1 * 31 + die2),
                manualEntry: true
            )
        )
    }

    /// Primary beginner path: draws directly from Apple's hardware CSPRNG (`SecRandomCopyBytes`).
    static func generateCSPRNGEntropy(byteCount: Int) throws -> (entropy: Data, receipt: EntropyForgeReceipt) {
        guard byteCount == 16 || byteCount == 32 else {
            throw EntropyEngineError.invalidByteCount(byteCount)
        }
        let entropy = try secureRandomBytes(count: byteCount)
        let receipt = EntropyForgeReceipt(
            mode: .appleCSPRNGOnly,
            createdAt: Date(),
            bitStrength: byteCount * 8,
            rollCount: 0,
            sensorFrameCount: 0,
            estimatedPhysicalEntropyBits: Double(byteCount * 8),
            mixingAlgorithm: "SecRandomCopyBytes"
        )
        return (entropy, receipt)
    }

    /// Advanced supplement path: mixes 64 bytes from `SecRandomCopyBytes` with sensor & dual-dice
    /// transcripts through `HKDF<SHA512>`. Never weakens the OS CSPRNG floor.
    func finalizeMixedEntropy(byteCount: Int) throws -> (entropy: Data, receipt: EntropyForgeReceipt) {
        guard byteCount == 16 || byteCount == 32 else {
            throw EntropyEngineError.invalidByteCount(byteCount)
        }

        var csprngFloor = try Self.secureRandomBytes(count: 64)
        var sensorDigest = Data(sensorHasher.finalize())
        var diceDigest = Data(diceHasher.finalize())
        var ikm = Data(capacity: csprngFloor.count + sensorDigest.count + diceDigest.count)
        ikm.append(csprngFloor)
        ikm.append(sensorDigest)
        ikm.append(diceDigest)

        defer {
            SaltSecretHygiene.zeroize(&csprngFloor)
            SaltSecretHygiene.zeroize(&sensorDigest)
            SaltSecretHygiene.zeroize(&diceDigest)
            SaltSecretHygiene.zeroize(&ikm)
            reset()
        }

        let derivedKey = HKDF<SHA512>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: ikm),
            salt: Data("salt.entropy.hybrid.v1".utf8),
            info: Data("bip39-entropy-\(byteCount * 8)-dual-dice".utf8),
            outputByteCount: byteCount
        )
        let entropy = derivedKey.withUnsafeBytes { Data($0) }

        let receipt = EntropyForgeReceipt(
            mode: .appleCSPRNGPlusDualDice,
            createdAt: Date(),
            bitStrength: byteCount * 8,
            rollCount: rollCount,
            sensorFrameCount: sensorFrameCount,
            estimatedPhysicalEntropyBits: estimatedPhysicalBits,
            mixingAlgorithm: "SecRandomCopyBytes(64) + HKDF<SHA512>(CoreMotion + DualDice)"
        )
        return (entropy, receipt)
    }

    private static func secureRandomBytes(count: Int) throws -> Data {
        var bytes = Data(count: count)
        let status = bytes.withUnsafeMutableBytes { rawBuffer -> OSStatus in
            guard let baseAddress = rawBuffer.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, count, baseAddress)
        }
        guard status == errSecSuccess else {
            throw EntropyEngineError.csprngUnavailable(status)
        }
        return bytes
    }

    private func appendDouble(_ value: Double, to data: inout Data) {
        var bits = value.bitPattern.littleEndian
        withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
    }

    private func recomputeEstimatedBits() {
        // Each dual-dice roll contributes log2(36) ~= 5.17 bits of combinatorial face entropy
        let diceBits = Double(rollCount) * log2(36.0)

        var shannonPerByte = 0.0
        if histogramTotalBytes > 0 {
            let total = Double(histogramTotalBytes)
            for count in byteHistogram where count > 0 {
                let p = Double(count) / total
                shannonPerByte -= p * log2(p)
            }
        }
        // Conservative physical sensor credit capped at 128 bits beyond dice
        let conservativeSensorBits = min(128.0, (shannonPerByte * Double(sensorFrameCount)) * 0.08)
        estimatedPhysicalBits = diceBits + conservativeSensorBits
    }
}
