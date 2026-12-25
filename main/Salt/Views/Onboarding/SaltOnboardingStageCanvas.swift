//
//  SaltOnboardingStageCanvas.swift
//  Salt
//
//  120Hz GPU-accelerated minimalist geometric vector stage for Salt's 7-screen onboarding.
//  Renders a persistent circular stage island, multi-layer parallax architectural scenes,
//  and a continuously floating faceted isometric Salt Crystal across every swipe frame.
//

import SwiftUI

@Animatable
struct SaltOnboardingIllustrationStage: View {
    @AnimatableIgnored let progress: CGFloat
    @AnimatableIgnored let selectedMode: SaltExperienceMode
    var modeBias: Double
    @AnimatableIgnored let scheme: ColorScheme
    @AnimatableIgnored let contrast: ColorSchemeContrast
    @AnimatableIgnored let reduceMotion: Bool
    @AnimatableIgnored let stageDiameter: CGFloat

    var body: some View {
        let clamped = OnboardingInterpolationEngine.clampedProgress(progress)
        let activeStepIndex = min(max(Int(clamped.rounded()), 0), SaltOnboardingStep.totalSteps - 1)
        let activeStep = SaltOnboardingStep.allCases[activeStepIndex]

        Canvas(opaque: false, colorMode: .linear, rendersAsynchronously: false) { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let d = stageDiameter
            let r = d / 2

            let accentRGB = OnboardingInterpolationEngine.accentRGB(
                at: clamped,
                scheme: scheme,
                contrast: contrast
            )
            let stageRGB = OnboardingInterpolationEngine.stageSurfaceRGB(
                at: clamped,
                scheme: scheme,
                contrast: contrast
            )
            let pose = OnboardingInterpolationEngine.crystalPose(
                at: clamped,
                selectedMode: selectedMode,
                modeBiasOverride: modeBias,
                scheme: scheme,
                contrast: contrast,
                reduceMotion: reduceMotion
            )

            // 1. Soft atmospheric halo + persistent circular stage island
            drawCircularStage(
                in: &context,
                center: center,
                radius: r,
                stageRGB: stageRGB,
                accentRGB: accentRGB
            )

            // 2. Active scene layers (windowed to adjacent scenes within ±1.15 pages)
            if abs(clamped - 0) < 1.15 {
                drawSalOriginScene(in: &context, center: center, d: d, progress: clamped)
            }
            if abs(clamped - 1) < 1.15 {
                drawTreasuryScene(in: &context, center: center, d: d, progress: clamped)
            }
            if abs(clamped - 2) < 1.15 {
                drawEquitiesScene(in: &context, center: center, d: d, progress: clamped)
            }
            if abs(clamped - 3) < 1.15 {
                drawDigitalMoneyScene(in: &context, center: center, d: d, progress: clamped)
            }
            if abs(clamped - 4) < 1.15 {
                drawECashAndDeedsScene(in: &context, center: center, d: d, progress: clamped)
            }
            if abs(clamped - 5) < 1.15 {
                drawSecurityShieldScene(in: &context, center: center, d: d, progress: clamped)
            }
            if abs(clamped - 6) < 1.15 {
                drawCompassModeScene(in: &context, center: center, d: d, progress: clamped)
            }

            // 3. Shared hero: Continuously floating faceted isometric Salt Crystal
            drawFloatingSaltCrystal(
                in: &context,
                center: center,
                d: d,
                pose: pose
            )
        }
        .frame(maxWidth: .infinity)
        .frame(height: stageDiameter + 34)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(activeStep.accessibilitySceneSummary)
    }

    // MARK: - Persistent Circular Stage Island

    private func drawCircularStage(
        in context: inout GraphicsContext,
        center: CGPoint,
        radius: CGFloat,
        stageRGB: SaltRGBColor,
        accentRGB: SaltRGBColor
    ) {
        // Subtle ambient halo behind the circular island
        let haloRect = CGRect(
            x: center.x - radius * 1.16,
            y: center.y - radius * 1.16,
            width: radius * 2.32,
            height: radius * 2.32
        )
        context.fill(
            Path(ellipseIn: haloRect),
            with: .radialGradient(
                Gradient(colors: [
                    accentRGB.color.opacity(scheme == .dark ? 0.22 : 0.12),
                    accentRGB.color.opacity(0.0)
                ]),
                center: center,
                startRadius: radius * 0.65,
                endRadius: radius * 1.16
            )
        )

        // Crisp circular stage platform
        let stageRect = CGRect(
            x: center.x - radius,
            y: center.y - radius,
            width: radius * 2,
            height: radius * 2
        )
        let stagePath = Path(ellipseIn: stageRect)

        context.drawLayer { layer in
            layer.addFilter(
                .shadow(
                    color: scheme == .dark
                        ? Color.black.opacity(0.36)
                        : accentRGB.color.opacity(0.14),
                    radius: 16,
                    x: 0,
                    y: 10
                )
            )
            layer.fill(stagePath, with: .color(stageRGB.color))
        }

        // Subtle crisp perimeter rim for dark mode & high contrast polish
        let rimOpacity: Double = contrast == .increased
            ? 0.45
            : (scheme == .dark ? 0.16 : 0.08)
        context.stroke(
            stagePath,
            with: .color(accentRGB.color.opacity(rimOpacity)),
            lineWidth: contrast == .increased ? 1.6 : 1.0
        )
    }

    // MARK: - Layer Transform Helper

    private func drawTransformedLayer(
        in context: inout GraphicsContext,
        center: CGPoint,
        d: CGFloat,
        stepIndex: Int,
        progress: CGFloat,
        parallax: CGFloat = 1.0,
        _ draw: (inout GraphicsContext) -> Void
    ) {
        let t = OnboardingInterpolationEngine.sceneLayerTransform(
            stepIndex: stepIndex,
            progress: progress,
            parallaxFactor: parallax,
            reduceMotion: reduceMotion
        )
        guard t.opacity > 0.005 else { return }

        context.drawLayer { layer in
            layer.opacity = t.opacity
            layer.translateBy(
                x: center.x + t.normalizedOffsetX * d,
                y: center.y + t.normalizedOffsetY * d
            )
            layer.scaleBy(x: t.scale, y: t.scale)
            draw(&layer)
        }
    }

    // MARK: - Scene 0: Sal & Salarium (Roman Balance Scale + Amphora + Floating Salt Grains)

    private func drawSalOriginScene(
        in context: inout GraphicsContext,
        center: CGPoint,
        d: CGFloat,
        progress: CGFloat
    ) {
        let brassLight = scheme == .dark ? Color(red: 0.96, green: 0.78, blue: 0.46) : Color(red: 0.76, green: 0.49, blue: 0.18)
        let brassDeep = scheme == .dark ? Color(red: 0.68, green: 0.48, blue: 0.22) : Color(red: 0.54, green: 0.31, blue: 0.10)
        let terracotta = scheme == .dark ? Color(red: 0.89, green: 0.50, blue: 0.34) : Color(red: 0.79, green: 0.38, blue: 0.22)
        let terracottaShade = scheme == .dark ? Color(red: 0.65, green: 0.32, blue: 0.20) : Color(red: 0.60, green: 0.24, blue: 0.12)
        let floorShadow = scheme == .dark ? Color.black.opacity(0.28) : Color(red: 0.58, green: 0.36, blue: 0.12).opacity(0.11)

        // Sky parallax: drifting translucent salt grain diamonds (0.58x)
        drawTransformedLayer(in: &context, center: center, d: d, stepIndex: 0, progress: progress, parallax: 0.58) { layer in
            let grains: [(CGFloat, CGFloat, CGFloat)] = [
                (-0.28, -0.32, 0.030),
                (0.32, -0.30, 0.024),
                (0.06, -0.37, 0.020)
            ]
            for (gx, gy, gr) in grains {
                let path = diamondPath(center: CGPoint(x: gx * d, y: gy * d), radius: gr * d)
                layer.fill(path, with: .color(brassLight.opacity(0.45)))
            }
        }

        // Midground: Minimalist Roman balance pedestal & crossbeam (1.0x)
        drawTransformedLayer(in: &context, center: center, d: d, stepIndex: 0, progress: progress, parallax: 1.0) { layer in
            // Ground shadow
            layer.fill(
                Path(ellipseIn: CGRect(x: -0.26 * d, y: 0.24 * d, width: 0.52 * d, height: 0.08 * d)),
                with: .color(floorShadow)
            )

            // Stepped plinth base
            let lowerBase = Path(roundedRect: CGRect(x: -0.17 * d, y: 0.22 * d, width: 0.34 * d, height: 0.055 * d), cornerRadius: 0.02 * d)
            let upperBase = Path(roundedRect: CGRect(x: -0.11 * d, y: 0.175 * d, width: 0.22 * d, height: 0.05 * d), cornerRadius: 0.018 * d)
            layer.fill(lowerBase, with: .color(brassDeep))
            layer.fill(upperBase, with: .color(brassLight))

            // Vertical central pillar
            let pillar = Path(roundedRect: CGRect(x: -0.022 * d, y: -0.18 * d, width: 0.044 * d, height: 0.37 * d), cornerRadius: 0.02 * d)
            layer.fill(pillar, with: .color(brassLight))

            // Tilting balance beam (subtly tips as the user begins dragging toward screen 1)
            let tiltRadians = reduceMotion ? 0 : Double(progress) * -0.18
            layer.drawLayer { beamLayer in
                beamLayer.translateBy(x: 0, y: -0.16 * d)
                beamLayer.rotate(by: .radians(tiltRadians))

                let beam = Path(roundedRect: CGRect(x: -0.28 * d, y: -0.016 * d, width: 0.56 * d, height: 0.032 * d), cornerRadius: 0.016 * d)
                beamLayer.fill(beam, with: .color(brassDeep))

                // Finial cap
                beamLayer.fill(
                    Path(ellipseIn: CGRect(x: -0.034 * d, y: -0.034 * d, width: 0.068 * d, height: 0.068 * d)),
                    with: .color(brassLight)
                )

                // Left & right pan cords + pans
                for side in [-1.0, 1.0] {
                    let x = CGFloat(side) * 0.23 * d
                    var cords = Path()
                    cords.move(to: CGPoint(x: x, y: 0.014 * d))
                    cords.addLine(to: CGPoint(x: x - 0.082 * d, y: 0.215 * d))
                    cords.move(to: CGPoint(x: x, y: 0.014 * d))
                    cords.addLine(to: CGPoint(x: x + 0.082 * d, y: 0.215 * d))
                    beamLayer.stroke(cords, with: .color(brassLight.opacity(0.8)), lineWidth: 1.5)

                    // Bowl pan
                    var pan = Path()
                    pan.move(to: CGPoint(x: x - 0.100 * d, y: 0.215 * d))
                    pan.addLine(to: CGPoint(x: x + 0.100 * d, y: 0.215 * d))
                    pan.addQuadCurve(
                        to: CGPoint(x: x - 0.100 * d, y: 0.215 * d),
                        control: CGPoint(x: x, y: 0.285 * d)
                    )
                    pan.closeSubpath()
                    beamLayer.fill(pan, with: .color(brassDeep))
                }
            }
        }

        // Foreground parallax: Terracotta grain amphora resting in the left pan (1.20x)
        drawTransformedLayer(in: &context, center: center, d: d, stepIndex: 0, progress: progress, parallax: 1.20) { layer in
            let ax = -0.23 * d
            let ay = 0.015 * d
            let bodyRect = CGRect(x: ax - 0.056 * d, y: ay - 0.045 * d, width: 0.112 * d, height: 0.112 * d)
            layer.fill(Path(ellipseIn: bodyRect), with: .color(terracotta))
            // Shaded right half crescent
            var shade = Path()
            shade.addArc(center: CGPoint(x: ax, y: ay + 0.011 * d), radius: 0.056 * d, startAngle: .degrees(-65), endAngle: .degrees(80), clockwise: false)
            shade.closeSubpath()
            layer.fill(shade, with: .color(terracottaShade.opacity(0.42)))
            // Amphora neck & lip
            layer.fill(
                Path(roundedRect: CGRect(x: ax - 0.024 * d, y: ay - 0.08 * d, width: 0.048 * d, height: 0.042 * d), cornerRadius: 0.01 * d),
                with: .color(terracotta)
            )
            layer.fill(
                Path(roundedRect: CGRect(x: ax - 0.036 * d, y: ay - 0.088 * d, width: 0.072 * d, height: 0.016 * d), cornerRadius: 0.008 * d),
                with: .color(terracottaShade)
            )
        }
    }

    // MARK: - Scene 1: Banking, Cash & US Treasury Bonds (Classical 3-Column Treasury Portico)

    private func drawTreasuryScene(
        in context: inout GraphicsContext,
        center: CGPoint,
        d: CGFloat,
        progress: CGFloat
    ) {
        let stoneLight = scheme == .dark ? Color(red: 0.65, green: 0.80, blue: 1.00) : Color(red: 0.25, green: 0.49, blue: 0.88)
        let stoneMid = scheme == .dark ? Color(red: 0.42, green: 0.60, blue: 0.88) : Color(red: 0.14, green: 0.35, blue: 0.72)
        let stoneDeep = scheme == .dark ? Color(red: 0.24, green: 0.39, blue: 0.64) : Color(red: 0.09, green: 0.24, blue: 0.54)
        let bondGold = scheme == .dark ? Color(red: 0.96, green: 0.82, blue: 0.48) : Color(red: 0.82, green: 0.58, blue: 0.16)
        let shadowColor = scheme == .dark ? Color.black.opacity(0.30) : stoneDeep.opacity(0.12)

        // Sky parallax: subtle geometric Treasury note badges (0.60x)
        drawTransformedLayer(in: &context, center: center, d: d, stepIndex: 1, progress: progress, parallax: 0.60) { layer in
            let leftRect = CGRect(x: -0.38 * d, y: -0.25 * d, width: 0.14 * d, height: 0.085 * d)
            let leftNote = Path(roundedRect: leftRect, cornerRadius: 0.018 * d)
            layer.fill(leftNote, with: .color(stoneLight.opacity(0.24)))
            layer.stroke(leftNote, with: .color(stoneLight.opacity(0.55)), lineWidth: 1.2)
            layer.fill(
                Path(roundedRect: CGRect(x: leftRect.minX + 0.024 * d, y: leftRect.minY + 0.026 * d, width: 0.072 * d, height: 0.011 * d), cornerRadius: 0.005 * d),
                with: .color(stoneMid.opacity(0.55))
            )
            layer.fill(
                Path(roundedRect: CGRect(x: leftRect.minX + 0.024 * d, y: leftRect.minY + 0.050 * d, width: 0.050 * d, height: 0.011 * d), cornerRadius: 0.005 * d),
                with: .color(stoneMid.opacity(0.35))
            )

            let rightRect = CGRect(x: 0.24 * d, y: -0.27 * d, width: 0.14 * d, height: 0.085 * d)
            let rightNote = Path(roundedRect: rightRect, cornerRadius: 0.018 * d)
            layer.fill(rightNote, with: .color(bondGold.opacity(0.24)))
            layer.stroke(rightNote, with: .color(bondGold.opacity(0.6)), lineWidth: 1.2)
            layer.fill(
                Path(roundedRect: CGRect(x: rightRect.minX + 0.024 * d, y: rightRect.minY + 0.026 * d, width: 0.076 * d, height: 0.011 * d), cornerRadius: 0.005 * d),
                with: .color(bondGold.opacity(0.75))
            )
            layer.fill(
                Path(roundedRect: CGRect(x: rightRect.minX + 0.024 * d, y: rightRect.minY + 0.050 * d, width: 0.048 * d, height: 0.011 * d), cornerRadius: 0.005 * d),
                with: .color(bondGold.opacity(0.45))
            )
        }

        // Midground: Classical 3-Column Treasury Portico (1.0x)
        drawTransformedLayer(in: &context, center: center, d: d, stepIndex: 1, progress: progress, parallax: 1.0) { layer in
            // Ground shadow
            layer.fill(
                Path(ellipseIn: CGRect(x: -0.34 * d, y: 0.22 * d, width: 0.68 * d, height: 0.09 * d)),
                with: .color(shadowColor)
            )

            // Two-tier civic base steps
            layer.fill(
                Path(roundedRect: CGRect(x: -0.30 * d, y: 0.20 * d, width: 0.60 * d, height: 0.055 * d), cornerRadius: 0.016 * d),
                with: .color(stoneDeep)
            )
            layer.fill(
                Path(roundedRect: CGRect(x: -0.26 * d, y: 0.155 * d, width: 0.52 * d, height: 0.05 * d), cornerRadius: 0.014 * d),
                with: .color(stoneMid)
            )

            // Three classical columns
            let colXs: [CGFloat] = [-0.185, 0.0, 0.185]
            for cx in colXs {
                let colRect = CGRect(x: (cx - 0.036) * d, y: -0.065 * d, width: 0.072 * d, height: 0.225 * d)
                layer.fill(Path(roundedRect: colRect, cornerRadius: 0.012 * d), with: .color(stoneLight))
                // Capital & flute line
                layer.fill(
                    Path(roundedRect: CGRect(x: (cx - 0.048) * d, y: -0.082 * d, width: 0.096 * d, height: 0.024 * d), cornerRadius: 0.008 * d),
                    with: .color(stoneMid)
                )
                var flute = Path()
                flute.move(to: CGPoint(x: cx * d, y: -0.045 * d))
                flute.addLine(to: CGPoint(x: cx * d, y: 0.14 * d))
                layer.stroke(flute, with: .color(stoneDeep.opacity(0.28)), lineWidth: 1.4)
            }

            // Architrave beam
            layer.fill(
                Path(roundedRect: CGRect(x: -0.285 * d, y: -0.115 * d, width: 0.57 * d, height: 0.042 * d), cornerRadius: 0.014 * d),
                with: .color(stoneMid)
            )

            // Pediment roof triangle framing the Salt Crystal keystone
            var pediment = Path()
            pediment.move(to: CGPoint(x: -0.305 * d, y: -0.115 * d))
            pediment.addLine(to: CGPoint(x: 0, y: -0.265 * d))
            pediment.addLine(to: CGPoint(x: 0.305 * d, y: -0.115 * d))
            pediment.closeSubpath()
            layer.fill(pediment, with: .color(stoneDeep))

            var innerPediment = Path()
            innerPediment.move(to: CGPoint(x: -0.225 * d, y: -0.132 * d))
            innerPediment.addLine(to: CGPoint(x: 0, y: -0.232 * d))
            innerPediment.addLine(to: CGPoint(x: 0.225 * d, y: -0.132 * d))
            innerPediment.closeSubpath()
            layer.fill(innerPediment, with: .color(stoneLight.opacity(0.25)))
        }

        // Foreground: small golden yield emblem badge on bottom-right plinth (1.22x)
        drawTransformedLayer(in: &context, center: center, d: d, stepIndex: 1, progress: progress, parallax: 1.22) { layer in
            let badgeCenter = CGPoint(x: 0.255 * d, y: 0.145 * d)
            let badgeRadius = 0.068 * d
            layer.fill(
                Path(ellipseIn: CGRect(x: badgeCenter.x - badgeRadius, y: badgeCenter.y - badgeRadius, width: badgeRadius * 2, height: badgeRadius * 2)),
                with: .color(bondGold)
            )
            var check = Path()
            check.move(to: CGPoint(x: badgeCenter.x - 0.026 * d, y: badgeCenter.y + 0.002 * d))
            check.addLine(to: CGPoint(x: badgeCenter.x - 0.005 * d, y: badgeCenter.y + 0.022 * d))
            check.addLine(to: CGPoint(x: badgeCenter.x + 0.030 * d, y: badgeCenter.y - 0.020 * d))
            layer.stroke(check, with: .color(Color.white), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
        }
    }

    // MARK: - Scene 2: Stocks, ETFs & Real Ownership (Ascending Architectural Prisms + Diversified Arc)

    private func drawEquitiesScene(
        in context: inout GraphicsContext,
        center: CGPoint,
        d: CGFloat,
        progress: CGFloat
    ) {
        let leafLight = scheme == .dark ? Color(red: 0.45, green: 0.92, blue: 0.67) : Color(red: 0.21, green: 0.72, blue: 0.45)
        let leafMid = scheme == .dark ? Color(red: 0.24, green: 0.74, blue: 0.49) : Color(red: 0.11, green: 0.54, blue: 0.31)
        let leafDeep = scheme == .dark ? Color(red: 0.14, green: 0.50, blue: 0.32) : Color(red: 0.07, green: 0.38, blue: 0.21)
        let gridStroke = leafLight.opacity(scheme == .dark ? 0.22 : 0.26)

        // Background: minimalist horizontal chart baselines (0.60x)
        drawTransformedLayer(in: &context, center: center, d: d, stepIndex: 2, progress: progress, parallax: 0.60) { layer in
            for row in [-0.14, 0.01, 0.16] as [CGFloat] {
                var line = Path()
                line.move(to: CGPoint(x: -0.32 * d, y: row * d))
                line.addLine(to: CGPoint(x: 0.32 * d, y: row * d))
                layer.stroke(line, with: .color(gridStroke), style: StrokeStyle(lineWidth: 1.2, dash: [4, 5]))
            }
        }

        // Midground: 4 Ascending Architectural Growth Prisms (1.0x)
        drawTransformedLayer(in: &context, center: center, d: d, stepIndex: 2, progress: progress, parallax: 1.0) { layer in
            let baselineY = 0.23 * d
            let bars: [(x: CGFloat, height: CGFloat, color: Color)] = [
                (-0.24, 0.14, leafLight.opacity(0.65)),
                (-0.08, 0.23, leafLight.opacity(0.85)),
                (0.08, 0.32, leafMid),
                (0.24, 0.42, leafDeep)
            ]

            // Ground shadow
            layer.fill(
                Path(ellipseIn: CGRect(x: -0.33 * d, y: 0.215 * d, width: 0.66 * d, height: 0.08 * d)),
                with: .color(leafDeep.opacity(scheme == .dark ? 0.35 : 0.12))
            )

            for bar in bars {
                let w = 0.105 * d
                let h = bar.height * d
                let rect = CGRect(x: bar.x * d - w / 2, y: baselineY - h, width: w, height: h)
                layer.fill(Path(roundedRect: rect, cornerRadius: 0.026 * d), with: .color(bar.color))

                // Top specular cap
                let capRect = CGRect(x: rect.minX + 0.012 * d, y: rect.minY + 0.010 * d, width: rect.width - 0.024 * d, height: 0.016 * d)
                layer.fill(Path(roundedRect: capRect, cornerRadius: 0.008 * d), with: .color(Color.white.opacity(0.32)))
            }
        }

        // Foreground: Smooth Diversified ETF Trend Arc leading into the Salt Crystal apex (1.20x)
        drawTransformedLayer(in: &context, center: center, d: d, stepIndex: 2, progress: progress, parallax: 1.20) { layer in
            var trend = Path()
            trend.move(to: CGPoint(x: -0.28 * d, y: 0.07 * d))
            trend.addCurve(
                to: CGPoint(x: 0.22 * d, y: -0.22 * d),
                control1: CGPoint(x: -0.08 * d, y: 0.04 * d),
                control2: CGPoint(x: 0.06 * d, y: -0.18 * d)
            )
            layer.stroke(
                trend,
                with: .color(leafLight),
                style: StrokeStyle(lineWidth: 3.2, lineCap: .round)
            )

            // Node dots representing diversified index holdings
            for pt in [CGPoint(x: -0.28 * d, y: 0.07 * d), CGPoint(x: -0.05 * d, y: -0.02 * d), CGPoint(x: 0.10 * d, y: -0.13 * d)] {
                layer.fill(
                    Path(ellipseIn: CGRect(x: pt.x - 0.022 * d, y: pt.y - 0.022 * d, width: 0.044 * d, height: 0.044 * d)),
                    with: .color(Color.white)
                )
                layer.stroke(
                    Path(ellipseIn: CGRect(x: pt.x - 0.022 * d, y: pt.y - 0.022 * d, width: 0.044 * d, height: 0.044 * d)),
                    with: .color(leafDeep),
                    lineWidth: 2.0
                )
            }
        }
    }

    // MARK: - Scene 3: Bitcoin & Regulated Stablecoins (Elliptical 24/7 Orbital Hub)

    private func drawDigitalMoneyScene(
        in context: inout GraphicsContext,
        center: CGPoint,
        d: CGFloat,
        progress: CGFloat
    ) {
        let btcAmber = scheme == .dark ? Color(red: 1.0, green: 0.69, blue: 0.28) : Color(red: 0.92, green: 0.51, blue: 0.08)
        let btcDeep = scheme == .dark ? Color(red: 0.78, green: 0.44, blue: 0.08) : Color(red: 0.68, green: 0.32, blue: 0.03)
        let usdcEmerald = scheme == .dark ? Color(red: 0.34, green: 0.88, blue: 0.62) : Color(red: 0.11, green: 0.64, blue: 0.42)
        let orbitStroke = btcAmber.opacity(scheme == .dark ? 0.38 : 0.32)

        // Midground: Tilted elliptical 24/7 global settlement rings (0.85x)
        drawTransformedLayer(in: &context, center: center, d: d, stepIndex: 3, progress: progress, parallax: 0.85) { layer in
            layer.drawLayer { orbitLayer in
                orbitLayer.rotate(by: .degrees(-18))
                let outerOrbit = Path(ellipseIn: CGRect(x: -0.36 * d, y: -0.17 * d, width: 0.72 * d, height: 0.34 * d))
                orbitLayer.stroke(outerOrbit, with: .color(orbitStroke), style: StrokeStyle(lineWidth: 2.0, dash: [6, 5]))

                let innerOrbit = Path(ellipseIn: CGRect(x: -0.25 * d, y: -0.11 * d, width: 0.50 * d, height: 0.22 * d))
                orbitLayer.stroke(innerOrbit, with: .color(usdcEmerald.opacity(0.28)), lineWidth: 1.4)
            }
        }

        // Foreground: Orbiting Bitcoin & 1:1 Stablecoin Medallions driven live by swipe progress (1.22x)
        drawTransformedLayer(in: &context, center: center, d: d, stepIndex: 3, progress: progress, parallax: 1.22) { layer in
            let swipePhase = reduceMotion ? 0 : Double(progress - 3.0) * 1.15
            let btcAngle = (-2.35) + swipePhase
            let usdcAngle = (0.78) + swipePhase

            let rx = 0.33 * d
            let ry = 0.175 * d
            let tilt = -18.0 * .pi / 180.0

            func orbitPoint(_ angle: Double) -> CGPoint {
                let ux = cos(angle) * Double(rx)
                let uy = sin(angle) * Double(ry)
                return CGPoint(
                    x: CGFloat(ux * cos(tilt) - uy * sin(tilt)),
                    y: CGFloat(ux * sin(tilt) + uy * cos(tilt))
                )
            }

            // Bitcoin Medallion (upper-left)
            let btcPos = orbitPoint(btcAngle)
            let coinR = 0.095 * d
            layer.fill(
                Path(ellipseIn: CGRect(x: btcPos.x - coinR, y: btcPos.y - coinR, width: coinR * 2, height: coinR * 2)),
                with: .color(btcAmber)
            )
            layer.stroke(
                Path(ellipseIn: CGRect(x: btcPos.x - coinR * 0.80, y: btcPos.y - coinR * 0.80, width: coinR * 1.60, height: coinR * 1.60)),
                with: .color(Color.white.opacity(0.45)),
                lineWidth: 1.4
            )
            layer.draw(
                Text("₿")
                    .font(.system(size: coinR * 1.12, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.white),
                at: btcPos
            )

            // Regulated 1:1 Stablecoin Medallion (lower-right)
            let usdcPos = orbitPoint(usdcAngle)
            let usdcR = 0.088 * d
            layer.fill(
                Path(ellipseIn: CGRect(x: usdcPos.x - usdcR, y: usdcPos.y - usdcR, width: usdcR * 2, height: usdcR * 2)),
                with: .color(usdcEmerald)
            )
            layer.stroke(
                Path(ellipseIn: CGRect(x: usdcPos.x - usdcR * 0.80, y: usdcPos.y - usdcR * 0.80, width: usdcR * 1.60, height: usdcR * 1.60)),
                with: .color(Color.white.opacity(0.45)),
                lineWidth: 1.4
            )
            layer.draw(
                Text("$")
                    .font(.system(size: usdcR * 1.10, weight: .bold, design: .rounded))
                    .foregroundStyle(Color.white),
                at: usdcPos
            )

            // Subtle balance floor shadow beneath coins
            layer.fill(
                Path(ellipseIn: CGRect(x: -0.20 * d, y: 0.24 * d, width: 0.40 * d, height: 0.055 * d)),
                with: .color(btcDeep.opacity(scheme == .dark ? 0.25 : 0.10))
            )
        }
    }

    // MARK: - Scene 4: Cashu eCash, NFC Cards & Digital Deeds (NTAG215 Card + Hexagonal Medal)

    private func drawECashAndDeedsScene(
        in context: inout GraphicsContext,
        center: CGPoint,
        d: CGFloat,
        progress: CGFloat
    ) {
        let plumLight = scheme == .dark ? Color(red: 0.82, green: 0.62, blue: 1.00) : Color(red: 0.57, green: 0.30, blue: 0.86)
        let plumDeep = scheme == .dark ? Color(red: 0.45, green: 0.25, blue: 0.72) : Color(red: 0.36, green: 0.14, blue: 0.62)
        let goldAccent = scheme == .dark ? Color(red: 0.98, green: 0.82, blue: 0.46) : Color(red: 0.86, green: 0.58, blue: 0.14)

        // Midground: Tilted Isometric NTAG215 NFC Card where the Salt Crystal embeds (1.0x)
        drawTransformedLayer(in: &context, center: center, d: d, stepIndex: 4, progress: progress, parallax: 1.0) { layer in
            // Ground shadow
            layer.fill(
                Path(ellipseIn: CGRect(x: -0.34 * d, y: 0.22 * d, width: 0.56 * d, height: 0.08 * d)),
                with: .color(plumDeep.opacity(scheme == .dark ? 0.32 : 0.14))
            )

            layer.drawLayer { cardLayer in
                cardLayer.translateBy(x: -0.07 * d, y: 0.05 * d)
                cardLayer.rotate(by: .degrees(-10))

                let cardRect = CGRect(x: -0.23 * d, y: -0.14 * d, width: 0.46 * d, height: 0.28 * d)
                let cardPath = Path(roundedRect: cardRect, cornerRadius: 0.042 * d)
                cardLayer.fill(
                    cardPath,
                    with: .linearGradient(
                        Gradient(colors: [plumLight, plumDeep]),
                        startPoint: CGPoint(x: cardRect.minX, y: cardRect.minY),
                        endPoint: CGPoint(x: cardRect.maxX, y: cardRect.maxY)
                    )
                )
                cardLayer.stroke(cardPath, with: .color(Color.white.opacity(0.32)), lineWidth: 1.2)

                // Recessed cryptographic chip window that frames the floating Salt Crystal
                let chipRect = CGRect(x: -0.125 * d, y: -0.078 * d, width: 0.145 * d, height: 0.125 * d)
                cardLayer.fill(Path(roundedRect: chipRect, cornerRadius: 0.024 * d), with: .color(Color.white.opacity(0.22)))

                // Minimalist NFC card line details
                cardLayer.fill(
                    Path(roundedRect: CGRect(x: -0.175 * d, y: 0.072 * d, width: 0.16 * d, height: 0.018 * d), cornerRadius: 0.009 * d),
                    with: .color(Color.white.opacity(0.45))
                )
                cardLayer.fill(
                    Path(roundedRect: CGRect(x: 0.02 * d, y: 0.072 * d, width: 0.14 * d, height: 0.018 * d), cornerRadius: 0.009 * d),
                    with: .color(Color.white.opacity(0.28))
                )

                // Three concentric contactless NFC radio arcs on card top-right
                let waveOrigin = CGPoint(x: 0.115 * d, y: -0.042 * d)
                for idx in 1...3 {
                    let wr = CGFloat(idx) * 0.026 * d
                    var arc = Path()
                    arc.addArc(center: waveOrigin, radius: wr, startAngle: .degrees(-48), endAngle: .degrees(48), clockwise: false)
                    cardLayer.stroke(
                        arc,
                        with: .color(Color.white.opacity(0.90 - Double(idx) * 0.18)),
                        style: StrokeStyle(lineWidth: 2.0, lineCap: .round)
                    )
                }
            }
        }

        // Foreground: Floating Hexagonal Ethereum Digital Deed / Academy Medal (1.24x)
        drawTransformedLayer(in: &context, center: center, d: d, stepIndex: 4, progress: progress, parallax: 1.24) { layer in
            let hexCenter = CGPoint(x: 0.25 * d, y: -0.17 * d)
            let hexR = 0.092 * d
            let outerHex = polygonPath(center: hexCenter, radius: hexR, sides: 6, rotationOffset: -.pi / 2)
            layer.fill(outerHex, with: .color(goldAccent))
            layer.stroke(outerHex, with: .color(Color.white.opacity(0.55)), lineWidth: 1.4)

            let innerHex = polygonPath(center: hexCenter, radius: hexR * 0.64, sides: 6, rotationOffset: -.pi / 2)
            layer.fill(innerHex, with: .color(Color.white.opacity(0.28)))

            // Tiny diamond emblem inside the medal
            let deedMark = diamondPath(center: hexCenter, radius: hexR * 0.30)
            layer.fill(deedMark, with: .color(Color.white))
        }
    }

    // MARK: - Scene 5: Offline-Ready Security & Auto-Redemption (Secure Enclave Shield + Sync Orbit)

    private func drawSecurityShieldScene(
        in context: inout GraphicsContext,
        center: CGPoint,
        d: CGFloat,
        progress: CGFloat
    ) {
        let tealLight = scheme == .dark ? Color(red: 0.42, green: 0.88, blue: 0.92) : Color(red: 0.14, green: 0.62, blue: 0.68)
        let tealDeep = scheme == .dark ? Color(red: 0.16, green: 0.52, blue: 0.58) : Color(red: 0.06, green: 0.38, blue: 0.43)

        // Background: Dual-arc Auto-Redemption Sync Ring (0.72x)
        drawTransformedLayer(in: &context, center: center, d: d, stepIndex: 5, progress: progress, parallax: 0.72) { layer in
            let ringR = 0.355 * d
            let spin = reduceMotion ? 0 : Double(progress - 5.0) * 35.0
            for startDeg in [-40.0, 140.0] {
                var arc = Path()
                arc.addArc(
                    center: .zero,
                    radius: ringR,
                    startAngle: .degrees(startDeg + spin),
                    endAngle: .degrees(startDeg + 125.0 + spin),
                    clockwise: false
                )
                layer.stroke(
                    arc,
                    with: .color(tealLight.opacity(0.55)),
                    style: StrokeStyle(lineWidth: 2.5, lineCap: .round)
                )
            }
        }

        // Midground: Translucent Layered Geometric Secure Enclave Shield (1.0x)
        drawTransformedLayer(in: &context, center: center, d: d, stepIndex: 5, progress: progress, parallax: 1.0) { layer in
            let shield = shieldPath(width: 0.44 * d, height: 0.52 * d)
            layer.fill(
                shield,
                with: .linearGradient(
                    Gradient(colors: [tealLight.opacity(0.32), tealDeep.opacity(0.42)]),
                    startPoint: CGPoint(x: 0, y: -0.26 * d),
                    endPoint: CGPoint(x: 0, y: 0.26 * d)
                )
            )
            layer.stroke(shield, with: .color(tealLight), lineWidth: 2.2)

            let innerShield = shieldPath(width: 0.34 * d, height: 0.40 * d)
            layer.stroke(innerShield, with: .color(Color.white.opacity(0.38)), lineWidth: 1.2)
        }
    }

    // MARK: - Scene 6: Choose Your Mode (Harbor Dual-Path Compass Rose)

    private func drawCompassModeScene(
        in context: inout GraphicsContext,
        center: CGPoint,
        d: CGFloat,
        progress: CGFloat
    ) {
        let indigoLight = scheme == .dark ? Color(red: 0.68, green: 0.67, blue: 1.00) : Color(red: 0.36, green: 0.34, blue: 0.85)
        let indigoDeep = scheme == .dark ? Color(red: 0.42, green: 0.40, blue: 0.86) : Color(red: 0.22, green: 0.20, blue: 0.65)
        let emeraldHint = scheme == .dark ? Color(red: 0.45, green: 0.90, blue: 0.66) : Color(red: 0.12, green: 0.60, blue: 0.38)

        drawTransformedLayer(in: &context, center: center, d: d, stepIndex: 6, progress: progress, parallax: 1.0) { layer in
            // Outer compass bezel ring
            let bezelR = 0.34 * d
            layer.stroke(
                Path(ellipseIn: CGRect(x: -bezelR, y: -bezelR, width: bezelR * 2, height: bezelR * 2)),
                with: .color(indigoLight.opacity(0.45)),
                lineWidth: 2.0
            )

            // 8 cardinal & intercardinal tick marks
            for i in 0..<8 {
                let angle = Double(i) * (.pi / 4.0)
                let innerR = (i % 2 == 0 ? 0.24 : 0.285) * d
                let outerR = 0.34 * d
                var tick = Path()
                tick.move(to: CGPoint(x: cos(angle) * innerR, y: sin(angle) * innerR))
                tick.addLine(to: CGPoint(x: cos(angle) * outerR, y: sin(angle) * outerR))
                layer.stroke(
                    tick,
                    with: .color(i % 2 == 0 ? indigoDeep : indigoLight.opacity(0.55)),
                    style: StrokeStyle(lineWidth: i % 2 == 0 ? 2.4 : 1.4, lineCap: .round)
                )
            }

            // Dual-mode horizon arc highlight (left = Simple Mode, right = Advanced Mode)
            var leftArc = Path()
            leftArc.addArc(center: .zero, radius: bezelR, startAngle: .degrees(135), endAngle: .degrees(225), clockwise: false)
            layer.stroke(
                leftArc,
                with: .color(selectedMode == .simple ? emeraldHint : indigoLight.opacity(0.22)),
                style: StrokeStyle(lineWidth: selectedMode == .simple ? 4.0 : 2.0, lineCap: .round)
            )

            var rightArc = Path()
            rightArc.addArc(center: .zero, radius: bezelR, startAngle: .degrees(-45), endAngle: .degrees(45), clockwise: false)
            layer.stroke(
                rightArc,
                with: .color(selectedMode == .advanced ? indigoDeep : indigoLight.opacity(0.22)),
                style: StrokeStyle(lineWidth: selectedMode == .advanced ? 4.0 : 2.0, lineCap: .round)
            )
        }
    }

    // MARK: - Shared Floating Hero: Faceted Isometric Salt Crystal

    private func drawFloatingSaltCrystal(
        in context: inout GraphicsContext,
        center: CGPoint,
        d: CGFloat,
        pose: SaltCrystalPose
    ) {
        let crystalCenter = CGPoint(
            x: center.x + pose.normalizedX * d,
            y: center.y + pose.normalizedY * d
        )
        let baseRadius = d * 0.145 * pose.scale

        // Soft floating elevation shadow projected beneath the crystal
        let shadowWidth = baseRadius * 1.42
        let shadowHeight = baseRadius * 0.36
        let shadowCenter = CGPoint(x: crystalCenter.x, y: crystalCenter.y + baseRadius + pose.shadowOffsetY * 0.38)
        context.drawLayer { shadowLayer in
            shadowLayer.addFilter(.blur(radius: pose.shadowRadius * 0.45))
            shadowLayer.fill(
                Path(ellipseIn: CGRect(
                    x: shadowCenter.x - shadowWidth / 2,
                    y: shadowCenter.y - shadowHeight / 2,
                    width: shadowWidth,
                    height: shadowHeight
                )),
                with: .color(
                    scheme == .dark
                        ? Color.black.opacity(0.42)
                        : pose.facetTint.color.opacity(0.26)
                )
            )
        }

        // Faceted isometric halite cube / prism
        context.drawLayer { layer in
            layer.translateBy(x: crystalCenter.x, y: crystalCenter.y)
            layer.rotate(by: .degrees(pose.rotationDegrees))

            let r = baseRadius
            let dx = r * 0.866
            let dy = r * 0.50

            let top = CGPoint(x: 0, y: -r)
            let topRight = CGPoint(x: dx, y: -dy)
            let bottomRight = CGPoint(x: dx, y: dy)
            let bottom = CGPoint(x: 0, y: r)
            let bottomLeft = CGPoint(x: -dx, y: dy)
            let topLeft = CGPoint(x: -dx, y: -dy)
            let mid = CGPoint.zero

            let topFacetColor = OnboardingInterpolationEngine.lerpRGB(
                pose.facetTint,
                SaltContrastCalculator.pureWhite,
                t: scheme == .dark ? 0.55 : 0.72
            ).color
            let leftFacetColor = OnboardingInterpolationEngine.lerpRGB(
                pose.facetTint,
                SaltContrastCalculator.pureWhite,
                t: scheme == .dark ? 0.18 : 0.34
            ).color
            let rightFacetColor = OnboardingInterpolationEngine.lerpRGB(
                pose.facetTint,
                SaltRGBColor(hex: 0x1A1412),
                t: scheme == .dark ? 0.20 : 0.18
            ).color

            // Top lit crystal plane
            var topFace = Path()
            topFace.move(to: top)
            topFace.addLine(to: topRight)
            topFace.addLine(to: mid)
            topFace.addLine(to: topLeft)
            topFace.closeSubpath()
            layer.fill(topFace, with: .color(topFacetColor))

            // Left translucent plane
            var leftFace = Path()
            leftFace.move(to: topLeft)
            leftFace.addLine(to: mid)
            leftFace.addLine(to: bottom)
            leftFace.addLine(to: bottomLeft)
            leftFace.closeSubpath()
            layer.fill(leftFace, with: .color(leftFacetColor))

            // Right shaded plane
            var rightFace = Path()
            rightFace.move(to: topRight)
            rightFace.addLine(to: bottomRight)
            rightFace.addLine(to: bottom)
            rightFace.addLine(to: mid)
            rightFace.closeSubpath()
            layer.fill(rightFace, with: .color(rightFacetColor))

            // Crisp internal cubic salt lattice facets & specular rim
            var innerRidges = Path()
            innerRidges.move(to: topLeft)
            innerRidges.addLine(to: mid)
            innerRidges.addLine(to: topRight)
            innerRidges.move(to: mid)
            innerRidges.addLine(to: bottom)
            layer.stroke(innerRidges, with: .color(Color.white.opacity(0.82)), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))

            // Outer crystalline outline
            var outline = Path()
            outline.move(to: top)
            outline.addLine(to: topRight)
            outline.addLine(to: bottomRight)
            outline.addLine(to: bottom)
            outline.addLine(to: bottomLeft)
            outline.addLine(to: topLeft)
            outline.closeSubpath()
            layer.stroke(outline, with: .color(Color.white.opacity(scheme == .dark ? 0.55 : 0.72)), lineWidth: 1.4)

            // Inner specular prism highlight on top face
            var glint = Path()
            glint.move(to: CGPoint(x: 0, y: -r * 0.72))
            glint.addLine(to: CGPoint(x: dx * 0.42, y: -dy * 0.72))
            glint.addLine(to: CGPoint(x: 0, y: -r * 0.24))
            glint.addLine(to: CGPoint(x: -dx * 0.42, y: -dy * 0.72))
            glint.closeSubpath()
            layer.fill(glint, with: .color(Color.white.opacity(0.45)))
        }
    }

    // MARK: - Geometric Path Helpers

    private func diamondPath(center: CGPoint, radius: CGFloat) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: center.x, y: center.y - radius))
        path.addLine(to: CGPoint(x: center.x + radius * 0.85, y: center.y))
        path.addLine(to: CGPoint(x: center.x, y: center.y + radius))
        path.addLine(to: CGPoint(x: center.x - radius * 0.85, y: center.y))
        path.closeSubpath()
        return path
    }

    private func polygonPath(center: CGPoint, radius: CGFloat, sides: Int, rotationOffset: Double) -> Path {
        var path = Path()
        for i in 0..<sides {
            let angle = rotationOffset + Double(i) * (2.0 * .pi / Double(sides))
            let pt = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
            if i == 0 {
                path.move(to: pt)
            } else {
                path.addLine(to: pt)
            }
        }
        path.closeSubpath()
        return path
    }

    private func shieldPath(width: CGFloat, height: CGFloat) -> Path {
        let halfW = width / 2
        let halfH = height / 2
        var path = Path()
        path.move(to: CGPoint(x: 0, y: -halfH))
        path.addLine(to: CGPoint(x: halfW, y: -halfH * 0.62))
        path.addCurve(
            to: CGPoint(x: 0, y: halfH),
            control1: CGPoint(x: halfW, y: halfH * 0.28),
            control2: CGPoint(x: halfW * 0.48, y: halfH * 0.76)
        )
        path.addCurve(
            to: CGPoint(x: -halfW, y: -halfH * 0.62),
            control1: CGPoint(x: -halfW * 0.48, y: halfH * 0.76),
            control2: CGPoint(x: -halfW, y: halfH * 0.28)
        )
        path.closeSubpath()
        return path
    }
}
