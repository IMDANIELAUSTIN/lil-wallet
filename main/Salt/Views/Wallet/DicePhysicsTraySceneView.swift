//
//  DicePhysicsTraySceneView.swift
//  Salt
//
//  Interactive SceneKit 3D dual-dice physics tray driven by CoreMotion gravity/shakes,
//  touch flicks, and collision-scaled haptics for optional advanced entropy supplementation.
//

import SwiftUI
import SceneKit
#if canImport(UIKit)
import UIKit
#endif

struct DicePhysicsTraySceneView: View {
    let rollTrigger: Int
    let gravity: (x: Double, y: Double, z: Double)
    let shakeMagnitude: Double
    let accentColor: Color
    let onRollSettled: @Sendable (DiceRollSample) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var staticFaces: (Int, Int) = (6, 1)

    var body: some View {
        if reduceMotion {
            VStack(spacing: 12) {
                HStack(spacing: 24) {
                    staticDieBadge(face: staticFaces.0, label: "Die 1")
                    staticDieBadge(face: staticFaces.1, label: "Die 2")
                }
                Text("Reduce Motion active — tap Roll Dice or enter physical casino dice below.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .onChange(of: rollTrigger) { _, _ in
                let f1 = Int.random(in: 1...6)
                let f2 = Int.random(in: 1...6)
                staticFaces = (f1, f2)
                onRollSettled(
                    DiceRollSample(
                        die1Face: f1,
                        die2Face: f2,
                        impactImpulse: 1.0,
                        orientationHash: UInt64(f1 * 17 + f2),
                        manualEntry: false
                    )
                )
            }
        } else {
            SceneKitDualDiceRepresentable(
                rollTrigger: rollTrigger,
                gravity: gravity,
                shakeMagnitude: shakeMagnitude,
                isDarkMode: colorScheme == .dark,
                accentUIColor: UIColor(accentColor),
                onRollSettled: onRollSettled
            )
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    @ViewBuilder
    private func staticDieBadge(face: Int, label: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "die.face.\(face).fill")
                .font(.system(size: 52))
                .foregroundStyle(accentColor)
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }
}

private struct SceneKitDualDiceRepresentable: UIViewRepresentable {
    let rollTrigger: Int
    let gravity: (x: Double, y: Double, z: Double)
    let shakeMagnitude: Double
    let isDarkMode: Bool
    let accentUIColor: UIColor
    let onRollSettled: @Sendable (DiceRollSample) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onRollSettled: onRollSettled)
    }

    func makeUIView(context: Context) -> SCNView {
        let scnView = SCNView()
        scnView.backgroundColor = .clear
        scnView.antialiasingMode = .multisampling4X
        scnView.allowsCameraControl = false
        scnView.autoenablesDefaultLighting = false
        scnView.scene = context.coordinator.buildScene(
            isDarkMode: isDarkMode,
            accentColor: accentUIColor
        )
        scnView.delegate = context.coordinator
        scnView.isPlaying = true

        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        scnView.addGestureRecognizer(pan)
        return scnView
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        context.coordinator.onRollSettled = onRollSettled
        context.coordinator.updateMotion(gravity: gravity, shakeMagnitude: shakeMagnitude)
        if context.coordinator.lastRollTrigger != rollTrigger {
            context.coordinator.lastRollTrigger = rollTrigger
            context.coordinator.applyRollImpulse(strength: 1.0)
        }
    }

    final class Coordinator: NSObject, SCNPhysicsContactDelegate, SCNSceneRendererDelegate, @unchecked Sendable {
        var onRollSettled: @Sendable (DiceRollSample) -> Void
        var lastRollTrigger: Int = 0

        private weak var scene: SCNScene?
        private var dieA: SCNNode?
        private var dieB: SCNNode?

        private var isRolling = false
        private var settledFrameCount = 0
        private var maxImpactSinceRoll: Double = 0
        private var lastShakeTime: ContinuousClock.Instant = .now
        private var lastHapticTime: ContinuousClock.Instant = .now

        private var hapticGenerator: UIImpactFeedbackGenerator?

        @MainActor
        init(onRollSettled: @escaping @Sendable (DiceRollSample) -> Void) {
            self.onRollSettled = onRollSettled
            super.init()
            let gen = UIImpactFeedbackGenerator(style: .medium)
            gen.prepare()
            self.hapticGenerator = gen
        }

        func buildScene(isDarkMode: Bool, accentColor: UIColor) -> SCNScene {
            let scene = SCNScene()
            self.scene = scene
            scene.physicsWorld.contactDelegate = self
            scene.physicsWorld.gravity = SCNVector3(0, -14.0, 0)

            // Camera looking down into the tray at an ergonomic 3D angle
            let cameraNode = SCNNode()
            cameraNode.camera = SCNCamera()
            cameraNode.camera?.fieldOfView = 42
            cameraNode.position = SCNVector3(0, 5.2, 2.7)
            cameraNode.look(at: SCNVector3(0, 0.2, 0))
            scene.rootNode.addChildNode(cameraNode)

            // Key & fill lighting
            let keyLight = SCNNode()
            keyLight.light = SCNLight()
            keyLight.light?.type = .directional
            keyLight.light?.intensity = 1050
            keyLight.light?.castsShadow = true
            keyLight.light?.shadowRadius = 6
            keyLight.position = SCNVector3(2.5, 6.0, 3.0)
            keyLight.look(at: SCNVector3(0, 0, 0))
            scene.rootNode.addChildNode(keyLight)

            let ambient = SCNNode()
            ambient.light = SCNLight()
            ambient.light?.type = .ambient
            ambient.light?.intensity = 520
            scene.rootNode.addChildNode(ambient)

            // Sealed 6-sided tray bounds
            let trayWidth: CGFloat = 3.8
            let trayDepth: CGFloat = 2.8
            let trayHeight: CGFloat = 3.2
            let wallThickness: CGFloat = 0.2

            addStaticBox(to: scene, size: SCNVector3(trayWidth, wallThickness, trayDepth), pos: SCNVector3(0, -0.1, 0), visible: true, isDarkMode: isDarkMode) // Floor
            addStaticBox(to: scene, size: SCNVector3(trayWidth, wallThickness, trayDepth), pos: SCNVector3(0, trayHeight, 0), visible: false, isDarkMode: isDarkMode) // Ceiling
            addStaticBox(to: scene, size: SCNVector3(wallThickness, trayHeight, trayDepth), pos: SCNVector3(-trayWidth / 2, trayHeight / 2, 0), visible: false, isDarkMode: isDarkMode) // Left
            addStaticBox(to: scene, size: SCNVector3(wallThickness, trayHeight, trayDepth), pos: SCNVector3(trayWidth / 2, trayHeight / 2, 0), visible: false, isDarkMode: isDarkMode) // Right
            addStaticBox(to: scene, size: SCNVector3(trayWidth, trayHeight, wallThickness), pos: SCNVector3(0, trayHeight / 2, -trayDepth / 2), visible: false, isDarkMode: isDarkMode) // Back
            addStaticBox(to: scene, size: SCNVector3(trayWidth, trayHeight, wallThickness), pos: SCNVector3(0, trayHeight / 2, trayDepth / 2), visible: false, isDarkMode: isDarkMode) // Front

            // Dual chamfered PBR dice
            let nodeA = makeDieNode(
                bodyColor: isDarkMode ? UIColor(white: 0.94, alpha: 1) : UIColor(white: 0.14, alpha: 1),
                pipColor: isDarkMode ? UIColor(white: 0.10, alpha: 1) : UIColor(white: 0.96, alpha: 1),
                position: SCNVector3(-0.75, 0.7, 0)
            )
            let nodeB = makeDieNode(
                bodyColor: accentColor,
                pipColor: .white,
                position: SCNVector3(0.75, 0.7, 0.15)
            )
            scene.rootNode.addChildNode(nodeA)
            scene.rootNode.addChildNode(nodeB)
            self.dieA = nodeA
            self.dieB = nodeB

            return scene
        }

        private func addStaticBox(to scene: SCNScene, size: SCNVector3, pos: SCNVector3, visible: Bool, isDarkMode: Bool) {
            let geo = SCNBox(width: CGFloat(size.x), height: CGFloat(size.y), length: CGFloat(size.z), chamferRadius: 0.04)
            let mat = SCNMaterial()
            if visible {
                mat.diffuse.contents = isDarkMode
                    ? UIColor.white.withAlphaComponent(0.06)
                    : UIColor.black.withAlphaComponent(0.05)
                mat.roughness.contents = 0.85
            } else {
                mat.diffuse.contents = UIColor.clear
            }
            geo.materials = [mat]

            let node = SCNNode(geometry: geo)
            node.position = pos
            let body = SCNPhysicsBody(type: .static, shape: SCNPhysicsShape(geometry: geo, options: nil))
            body.restitution = 0.52
            body.friction = 0.45
            body.contactTestBitMask = 1
            node.physicsBody = body
            scene.rootNode.addChildNode(node)
        }

        private func makeDieNode(bodyColor: UIColor, pipColor: UIColor, position: SCNVector3) -> SCNNode {
            let box = SCNBox(width: 0.72, height: 0.72, length: 0.72, chamferRadius: 0.11)
            // SceneKit SCNBox material order: [front (+Z=1), right (+X=3), back (-Z=6), left (-X=4), top (+Y=2), bottom (-Y=5)]
            let faceValues = [1, 3, 6, 4, 2, 5]
            box.materials = faceValues.map { val in
                let mat = SCNMaterial()
                mat.lightingModel = .physicallyBased
                mat.diffuse.contents = renderDieFaceImage(value: val, bodyColor: bodyColor, pipColor: pipColor)
                mat.roughness.contents = 0.28
                mat.metalness.contents = 0.08
                return mat
            }

            let node = SCNNode(geometry: box)
            node.position = position
            let body = SCNPhysicsBody(type: .dynamic, shape: SCNPhysicsShape(geometry: box, options: nil))
            body.mass = 1.0
            body.restitution = 0.54
            body.friction = 0.42
            body.angularDamping = 0.22
            body.damping = 0.12
            body.contactTestBitMask = 1
            node.physicsBody = body
            return node
        }

        private func renderDieFaceImage(value: Int, bodyColor: UIColor, pipColor: UIColor) -> UIImage {
            let size = CGSize(width: 256, height: 256)
            let renderer = UIGraphicsImageRenderer(size: size)
            return renderer.image { ctx in
                bodyColor.setFill()
                ctx.fill(CGRect(origin: .zero, size: size))

                let pipPositions: [(CGFloat, CGFloat)]
                switch value {
                case 1: pipPositions = [(0.5, 0.5)]
                case 2: pipPositions = [(0.27, 0.27), (0.73, 0.73)]
                case 3: pipPositions = [(0.27, 0.27), (0.5, 0.5), (0.73, 0.73)]
                case 4: pipPositions = [(0.27, 0.27), (0.73, 0.27), (0.27, 0.73), (0.73, 0.73)]
                case 5: pipPositions = [(0.27, 0.27), (0.73, 0.27), (0.5, 0.5), (0.27, 0.73), (0.73, 0.73)]
                default: pipPositions = [(0.27, 0.25), (0.73, 0.25), (0.27, 0.5), (0.73, 0.5), (0.27, 0.75), (0.73, 0.75)]
                }

                pipColor.setFill()
                let radius: CGFloat = 22
                for (nx, ny) in pipPositions {
                    let rect = CGRect(
                        x: nx * size.width - radius,
                        y: ny * size.height - radius,
                        width: radius * 2,
                        height: radius * 2
                    )
                    ctx.cgContext.fillEllipse(in: rect)
                }
            }
        }

        func updateMotion(gravity: (x: Double, y: Double, z: Double), shakeMagnitude: Double) {
            guard let scene else { return }
            let gx = Float(max(-6.0, min(6.0, gravity.x * 10.0)))
            let gz = Float(max(-6.0, min(6.0, -gravity.y * 5.0)))
            scene.physicsWorld.gravity = SCNVector3(gx, -14.0, gz)

            if shakeMagnitude > 1.35 {
                let now = ContinuousClock.now
                if lastShakeTime.duration(to: now) > .milliseconds(320) {
                    lastShakeTime = now
                    applyRollImpulse(strength: min(1.8, shakeMagnitude / 1.4))
                }
            }
        }

        @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
            guard gesture.state == .ended else { return }
            let velocity = gesture.velocity(in: gesture.view)
            let speed = sqrt(velocity.x * velocity.x + velocity.y * velocity.y)
            let strength = max(0.7, min(1.8, Double(speed) / 900.0))
            applyRollImpulse(strength: strength)
        }

        func applyRollImpulse(strength: Double) {
            isRolling = true
            settledFrameCount = 0
            maxImpactSinceRoll = 0

            for (idx, die) in [dieA, dieB].compactMap({ $0 }).enumerated() {
                guard let body = die.physicsBody else { continue }
                let s = Float(strength)
                let dirSign: Float = idx == 0 ? 1.0 : -1.0
                let impulse = SCNVector3(
                    Float.random(in: -2.4...2.4) * s + dirSign * 0.6,
                    Float.random(in: 5.5...8.0) * s,
                    Float.random(in: -2.4...2.4) * s
                )
                let torque = SCNVector4(
                    Float.random(in: -1...1),
                    Float.random(in: -1...1),
                    Float.random(in: -1...1),
                    Float.random(in: 4.0...8.5) * s
                )
                body.applyForce(impulse, asImpulse: true)
                body.applyTorque(torque, asImpulse: true)
            }
        }

        func physicsWorld(_ world: SCNPhysicsWorld, didBegin contact: SCNPhysicsContact) {
            let impulse = Double(contact.collisionImpulse)
            if impulse > maxImpactSinceRoll {
                maxImpactSinceRoll = impulse
            }
            let now = ContinuousClock.now
            if impulse > 1.2 && lastHapticTime.duration(to: now) > .milliseconds(65) {
                lastHapticTime = now
                let intensity = CGFloat(min(1.0, max(0.25, impulse / 8.0)))
                DispatchQueue.main.async { [weak self] in
                    self?.hapticGenerator?.impactOccurred(intensity: intensity)
                }
            }
        }

        func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
            guard isRolling, let dieA, let dieB else { return }
            guard let bodyA = dieA.physicsBody, let bodyB = dieB.physicsBody else { return }

            let speedA = length(bodyA.velocity) + angularSpeed(bodyA.angularVelocity)
            let speedB = length(bodyB.velocity) + angularSpeed(bodyB.angularVelocity)

            if speedA < 0.08 && speedB < 0.08 {
                settledFrameCount += 1
                if settledFrameCount >= 12 {
                    isRolling = false
                    settledFrameCount = 0
                    let faceA = topFace(for: dieA)
                    let faceB = topFace(for: dieB)
                    let orientA = dieA.presentation.worldOrientation
                    let orientB = dieB.presentation.worldOrientation
                    let orientHash = UInt64(orientA.x.bitPattern) ^ (UInt64(orientB.y.bitPattern) << 32)
                    let impact = maxImpactSinceRoll

                    let sample = DiceRollSample(
                        die1Face: faceA,
                        die2Face: faceB,
                        impactImpulse: impact,
                        orientationHash: orientHash,
                        manualEntry: false
                    )
                    let callback = self.onRollSettled
                    DispatchQueue.main.async {
                        callback(sample)
                    }
                }
            } else {
                settledFrameCount = 0
            }
        }

        private func length(_ v: SCNVector3) -> Float {
            sqrt(v.x * v.x + v.y * v.y + v.z * v.z)
        }

        private func angularSpeed(_ v: SCNVector4) -> Float {
            abs(v.w)
        }

        private func topFace(for node: SCNNode) -> Int {
            // Matches SCNBox material order: +Z=1, +X=3, -Z=6, -X=4, +Y=2, -Y=5
            let localNormals: [(SCNVector3, Int)] = [
                (SCNVector3(0, 0, 1), 1),
                (SCNVector3(1, 0, 0), 3),
                (SCNVector3(0, 0, -1), 6),
                (SCNVector3(-1, 0, 0), 4),
                (SCNVector3(0, 1, 0), 2),
                (SCNVector3(0, -1, 0), 5)
            ]
            let transform = node.presentation.worldTransform
            var bestFace = 1
            var bestY: Float = -Float.greatestFiniteMagnitude

            for (n, face) in localNormals {
                let wy = transform.m12 * n.x + transform.m22 * n.y + transform.m32 * n.z
                if wy > bestY {
                    bestY = wy
                    bestFace = face
                }
            }
            return bestFace
        }
    }
}
