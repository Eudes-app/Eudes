import SwiftUI

/// Petit avatar vectoriel vivant et customisable, rendu nativement en SwiftUI.
/// Les animations s'adaptent à l'état du chat et respectent « Réduire les animations ».
struct PersonaAvatarView: View {
    let avatar: PersonaAvatar
    var size: CGFloat = 42
    var state: PersonaAvatarState = .idle

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { timeline in
            let time = reduceMotion ? 0.0 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, canvasSize in
                drawAvatar(in: &context, size: canvasSize, time: time)
            }
            .frame(width: size, height: size)
        }
        .accessibilityHidden(true)
    }

    private func drawAvatar(in context: inout GraphicsContext, size canvasSize: CGSize, time: TimeInterval) {
        let side = min(canvasSize.width, canvasSize.height)
        let scale = side / 64.0
        let compact = side <= 28
        let cornerRadius = compact ? side * 0.5 : side * 0.28

        // Fond teinté arrondi
        let bgRect = CGRect(x: 2 * scale, y: 2 * scale, width: 60 * scale, height: 60 * scale)
        context.fill(
            Path(roundedRect: bgRect, cornerRadius: cornerRadius, style: .continuous),
            with: .color(avatar.tint.backgroundColor)
        )

        // Paramètres d'animation selon l'état
        var offsetY: CGFloat = 0
        var rotation: Double = 0
        var scaleX: CGFloat = 1
        var scaleY: CGFloat = 1
        var pupilOffset = CGSize.zero
        var eyeScaleY: CGFloat = 1

        switch state {
        case .idle:
            let breath = sin(time * 1.85)
            offsetY = CGFloat(-breath * 1.1)
            scaleX = CGFloat(1.0 + breath * 0.012)
            scaleY = CGFloat(1.0 - breath * 0.012)
            // Clignement discret toutes les ~4.6 secondes
            let blinkPhase = time.truncatingRemainder(dividingBy: 4.6)
            if blinkPhase > 2.0 && blinkPhase < 2.18 {
                let mid = abs(blinkPhase - 2.09) / 0.09
                eyeScaleY = max(0.14, CGFloat(mid))
            }
        case .thinking:
            let wave = sin(time * 3.0)
            offsetY = CGFloat(-abs(wave) * 2.0)
            rotation = wave * 3.8
            pupilOffset = CGSize(width: CGFloat(wave * 1.8), height: -2.0)
        case .responding:
            let bounce = sin(time * 8.4)
            offsetY = CGFloat(-abs(bounce) * 1.9)
            scaleX = CGFloat(1.0 + bounce * 0.02)
            scaleY = CGFloat(1.0 - bounce * 0.02)
        case .searching:
            let scan = sin(time * 3.8)
            offsetY = CGFloat(-abs(scan) * 1.6)
            pupilOffset = CGSize(width: CGFloat(scan * 2.2), height: 0)
        }

        // Corps du personnage avec transformation animée autour du centre (32, 36)
        var bodyCtx = context
        bodyCtx.translateBy(x: 32 * scale, y: (36 + offsetY) * scale)
        bodyCtx.rotate(by: .degrees(rotation))
        bodyCtx.scaleBy(x: scaleX, y: scaleY)
        bodyCtx.translateBy(x: -32 * scale, y: -36 * scale)

        let bodyColor = avatar.tint.bodyColor
        let faceColor = avatar.tint.faceColor
        let cheekColor = avatar.tint.cheekColor

        drawBody(in: &bodyCtx, scale: scale, color: bodyColor)

        if !compact {
            let leftCheek = CGRect(x: 18.1 * scale, y: 36.1 * scale, width: 4.8 * scale, height: 4.8 * scale)
            let rightCheek = CGRect(x: 41.1 * scale, y: 36.1 * scale, width: 4.8 * scale, height: 4.8 * scale)
            bodyCtx.fill(Path(ellipseIn: leftCheek), with: .color(cheekColor.opacity(0.45)))
            bodyCtx.fill(Path(ellipseIn: rightCheek), with: .color(cheekColor.opacity(0.45)))
        }

        drawEyes(in: &bodyCtx, scale: scale, color: faceColor, pupilOffset: pupilOffset, eyeScaleY: eyeScaleY)
        drawMouth(in: &bodyCtx, scale: scale, color: faceColor, time: time)

        if !compact {
            drawAccessory(in: &bodyCtx, scale: scale, bodyColor: bodyColor, faceColor: faceColor, bgColor: avatar.tint.backgroundColor)
        }

        if !compact {
            drawStateEffects(in: &context, scale: scale, color: bodyColor, time: time)
        }
    }

    private func drawBody(in context: inout GraphicsContext, scale: CGFloat, color: Color) {
        switch avatar.shape {
        case .round:
            let rect = CGRect(x: 12 * scale, y: 15 * scale, width: 40 * scale, height: 40 * scale)
            context.fill(Path(ellipseIn: rect), with: .color(color))

        case .squircle:
            let rect = CGRect(x: 12 * scale, y: 15 * scale, width: 40 * scale, height: 40 * scale)
            context.fill(Path(roundedRect: rect, cornerRadius: 15 * scale, style: .continuous), with: .color(color))

        case .cloud:
            var path = Path()
            path.addEllipse(in: CGRect(x: 12 * scale, y: 24 * scale, width: 22 * scale, height: 22 * scale))
            path.addEllipse(in: CGRect(x: 30 * scale, y: 24 * scale, width: 22 * scale, height: 22 * scale))
            path.addEllipse(in: CGRect(x: 19 * scale, y: 16 * scale, width: 26 * scale, height: 24 * scale))
            path.addRoundedRect(in: CGRect(x: 16 * scale, y: 30 * scale, width: 32 * scale, height: 18 * scale),
                                cornerSize: CGSize(width: 9 * scale, height: 9 * scale))
            context.fill(path, with: .color(color))

        case .cat:
            var ears = Path()
            ears.move(to: CGPoint(x: 15 * scale, y: 28 * scale))
            ears.addLine(to: CGPoint(x: 18.5 * scale, y: 12 * scale))
            ears.addLine(to: CGPoint(x: 28 * scale, y: 21 * scale))
            ears.closeSubpath()
            ears.move(to: CGPoint(x: 49 * scale, y: 28 * scale))
            ears.addLine(to: CGPoint(x: 45.5 * scale, y: 12 * scale))
            ears.addLine(to: CGPoint(x: 36 * scale, y: 21 * scale))
            ears.closeSubpath()
            context.fill(ears, with: .color(color))
            let head = CGRect(x: 13 * scale, y: 17 * scale, width: 38 * scale, height: 37 * scale)
            context.fill(Path(ellipseIn: head), with: .color(color))

        case .bot:
            var antenna = Path()
            antenna.move(to: CGPoint(x: 32 * scale, y: 10 * scale))
            antenna.addLine(to: CGPoint(x: 32 * scale, y: 17 * scale))
            context.stroke(antenna, with: .color(color),
                           style: StrokeStyle(lineWidth: 2.6 * scale, lineCap: .round))
            context.fill(Path(ellipseIn: CGRect(x: 29 * scale, y: 6.5 * scale, width: 6 * scale, height: 6 * scale)),
                         with: .color(color))
            let head = CGRect(x: 13 * scale, y: 16 * scale, width: 38 * scale, height: 36 * scale)
            context.fill(Path(roundedRect: head, cornerRadius: 12 * scale, style: .continuous), with: .color(color))
        }
    }

    private func drawEyes(in context: inout GraphicsContext, scale: CGFloat, color: Color,
                          pupilOffset: CGSize, eyeScaleY: CGFloat) {
        var eyeCtx = context
        eyeCtx.translateBy(x: 32 * scale, y: 33 * scale)
        eyeCtx.scaleBy(x: 1, y: eyeScaleY)
        eyeCtx.translateBy(x: -32 * scale, y: -33 * scale)

        let px = pupilOffset.width * scale
        let py = pupilOffset.height * scale

        switch avatar.expression {
        case .calm:
            var arcs = Path()
            arcs.move(to: CGPoint(x: 22 * scale, y: 33 * scale))
            arcs.addQuadCurve(to: CGPoint(x: 29 * scale, y: 33 * scale), control: CGPoint(x: 25.5 * scale, y: 29.5 * scale))
            arcs.move(to: CGPoint(x: 35 * scale, y: 33 * scale))
            arcs.addQuadCurve(to: CGPoint(x: 42 * scale, y: 33 * scale), control: CGPoint(x: 38.5 * scale, y: 29.5 * scale))
            eyeCtx.stroke(arcs, with: .color(color), style: StrokeStyle(lineWidth: 2.5 * scale, lineCap: .round))

        case .curious:
            let left = CGRect(x: (22.3 * scale) + px, y: (29.8 * scale) + py, width: 6.4 * scale, height: 6.4 * scale)
            let right = CGRect(x: (34.5 * scale) + px, y: (28.2 * scale) + py, width: 8.0 * scale, height: 8.0 * scale)
            eyeCtx.fill(Path(ellipseIn: left), with: .color(color))
            eyeCtx.fill(Path(ellipseIn: right), with: .color(color))

        case .smart:
            let left = CGRect(x: (22.6 * scale) + px, y: (30.1 * scale) + py, width: 5.8 * scale, height: 5.8 * scale)
            let right = CGRect(x: (35.6 * scale) + px, y: (30.1 * scale) + py, width: 5.8 * scale, height: 5.8 * scale)
            eyeCtx.fill(Path(ellipseIn: left), with: .color(color))
            eyeCtx.fill(Path(ellipseIn: right), with: .color(color))
            var brows = Path()
            brows.move(to: CGPoint(x: 22 * scale, y: 27.3 * scale))
            brows.addLine(to: CGPoint(x: 28.5 * scale, y: 28.1 * scale))
            brows.move(to: CGPoint(x: 35.5 * scale, y: 28.1 * scale))
            brows.addLine(to: CGPoint(x: 42 * scale, y: 27.3 * scale))
            eyeCtx.stroke(brows, with: .color(color), style: StrokeStyle(lineWidth: 2.0 * scale, lineCap: .round))

        case .happy:
            let left = CGRect(x: (22.4 * scale) + px, y: (29.9 * scale) + py, width: 6.2 * scale, height: 6.2 * scale)
            let right = CGRect(x: (35.4 * scale) + px, y: (29.9 * scale) + py, width: 6.2 * scale, height: 6.2 * scale)
            eyeCtx.fill(Path(ellipseIn: left), with: .color(color))
            eyeCtx.fill(Path(ellipseIn: right), with: .color(color))
        }
    }

    private func drawMouth(in context: inout GraphicsContext, scale: CGFloat, color: Color, time: TimeInterval) {
        switch state {
        case .responding:
            let open = 0.7 + 0.65 * abs(sin(time * 12.0))
            let height = CGFloat(5.2 * open) * scale
            let rect = CGRect(x: 27.8 * scale, y: (41.5 * scale) - height / 2, width: 8.4 * scale, height: height)
            context.fill(Path(ellipseIn: rect), with: .color(color))
        case .thinking:
            let rect = CGRect(x: 31.4 * scale, y: 39.4 * scale, width: 4.2 * scale, height: 4.2 * scale)
            context.fill(Path(ellipseIn: rect), with: .color(color))
        case .idle, .searching:
            if avatar.expression == .curious {
                let rect = CGRect(x: 29.7 * scale, y: 39.2 * scale, width: 4.6 * scale, height: 4.6 * scale)
                context.fill(Path(ellipseIn: rect), with: .color(color))
            } else {
                var smile = Path()
                smile.move(to: CGPoint(x: 27.5 * scale, y: 40.5 * scale))
                smile.addQuadCurve(to: CGPoint(x: 36.5 * scale, y: 40.5 * scale),
                                   control: CGPoint(x: 32 * scale, y: 44.8 * scale))
                context.stroke(smile, with: .color(color), style: StrokeStyle(lineWidth: 2.4 * scale, lineCap: .round))
            }
        }
    }

    private func drawAccessory(in context: inout GraphicsContext, scale: CGFloat,
                               bodyColor: Color, faceColor: Color, bgColor: Color) {
        switch avatar.accessory {
        case .none:
            break
        case .glasses:
            let style = StrokeStyle(lineWidth: 1.8 * scale, lineCap: .round)
            context.stroke(Path(ellipseIn: CGRect(x: 19.9 * scale, y: 27.4 * scale, width: 11.2 * scale, height: 11.2 * scale)),
                           with: .color(faceColor.opacity(0.92)), style: style)
            context.stroke(Path(ellipseIn: CGRect(x: 32.9 * scale, y: 27.4 * scale, width: 11.2 * scale, height: 11.2 * scale)),
                           with: .color(faceColor.opacity(0.92)), style: style)
            var bridge = Path()
            bridge.move(to: CGPoint(x: 31.1 * scale, y: 33 * scale))
            bridge.addLine(to: CGPoint(x: 32.9 * scale, y: 33 * scale))
            context.stroke(bridge, with: .color(faceColor.opacity(0.92)), style: style)

        case .sparkle:
            var star = Path()
            star.move(to: CGPoint(x: 50 * scale, y: 10 * scale))
            star.addLine(to: CGPoint(x: 51.4 * scale, y: 13.6 * scale))
            star.addLine(to: CGPoint(x: 55 * scale, y: 15 * scale))
            star.addLine(to: CGPoint(x: 51.4 * scale, y: 16.4 * scale))
            star.addLine(to: CGPoint(x: 50 * scale, y: 20 * scale))
            star.addLine(to: CGPoint(x: 48.6 * scale, y: 16.4 * scale))
            star.addLine(to: CGPoint(x: 45 * scale, y: 15 * scale))
            star.addLine(to: CGPoint(x: 48.6 * scale, y: 13.6 * scale))
            star.closeSubpath()
            context.fill(star, with: .color(bodyColor))

        case .beret:
            let cap = CGRect(x: 18 * scale, y: 11 * scale, width: 28 * scale, height: 10 * scale)
            context.fill(Path(ellipseIn: cap), with: .color(bodyColor))
            context.stroke(Path(ellipseIn: cap), with: .color(bgColor), lineWidth: 1.8 * scale)
            var stem = Path()
            stem.move(to: CGPoint(x: 32 * scale, y: 9.5 * scale))
            stem.addLine(to: CGPoint(x: 33.5 * scale, y: 12.2 * scale))
            context.stroke(stem, with: .color(bodyColor), style: StrokeStyle(lineWidth: 2.2 * scale, lineCap: .round))

        case .lens:
            let outer = CGRect(x: 40 * scale, y: 39 * scale, width: 12 * scale, height: 12 * scale)
            let inner = CGRect(x: 43.5 * scale, y: 42.5 * scale, width: 5 * scale, height: 5 * scale)
            context.fill(Path(ellipseIn: outer), with: .color(bgColor))
            context.stroke(Path(ellipseIn: outer), with: .color(bodyColor), lineWidth: 2.0 * scale)
            context.fill(Path(ellipseIn: inner), with: .color(bodyColor))

        case .leaf:
            var leaf = Path()
            leaf.move(to: CGPoint(x: 32 * scale, y: 16 * scale))
            leaf.addCurve(to: CGPoint(x: 43 * scale, y: 12.5 * scale),
                          control1: CGPoint(x: 32 * scale, y: 9 * scale),
                          control2: CGPoint(x: 40 * scale, y: 7.5 * scale))
            leaf.addCurve(to: CGPoint(x: 32 * scale, y: 16 * scale),
                          control1: CGPoint(x: 39 * scale, y: 15.5 * scale),
                          control2: CGPoint(x: 35 * scale, y: 16 * scale))
            context.fill(leaf, with: .color(Color(red: 34 / 255, green: 197 / 255, blue: 94 / 255)))
        }
    }

    private func drawStateEffects(in context: inout GraphicsContext, scale: CGFloat, color: Color, time: TimeInterval) {
        switch state {
        case .idle:
            break
        case .thinking:
            let dots: [(x: CGFloat, y: CGFloat, r: CGFloat, phase: Double)] = [
                (49, 18, 2.2, 0.0),
                (54, 12, 3.0, 0.7),
                (44, 11, 1.8, 1.4),
            ]
            for dot in dots {
                let float = sin(time * 4.2 + dot.phase)
                let dy = CGFloat(-float * 2.2)
                let opacity = 0.45 + 0.55 * ((float + 1) / 2)
                let rect = CGRect(
                    x: (dot.x - dot.r) * scale,
                    y: (dot.y - dot.r + dy) * scale,
                    width: dot.r * 2 * scale,
                    height: dot.r * 2 * scale
                )
                context.fill(Path(ellipseIn: rect), with: .color(color.opacity(opacity)))
            }

        case .responding:
            let phase1 = (time * 1.4).truncatingRemainder(dividingBy: 1.0)
            let phase2 = (time * 1.4 + 0.45).truncatingRemainder(dividingBy: 1.0)
            for (phase, xBase) in [(phase1, CGFloat(54)), (phase2, CGFloat(57.5))] {
                var wave = Path()
                let x = (xBase + CGFloat(phase) * 3.0) * scale
                wave.move(to: CGPoint(x: x, y: 28 * scale))
                wave.addQuadCurve(to: CGPoint(x: x, y: 40 * scale), control: CGPoint(x: x + 4 * scale, y: 34 * scale))
                context.stroke(wave, with: .color(color.opacity(1.0 - phase)),
                               style: StrokeStyle(lineWidth: 2.0 * scale, lineCap: .round))
            }

        case .searching:
            var ringCtx = context
            ringCtx.translateBy(x: 52 * scale, y: 14 * scale)
            ringCtx.rotate(by: .radians(time * 2.4))
            ringCtx.translateBy(x: -52 * scale, y: -14 * scale)
            let ring = Path(ellipseIn: CGRect(x: 47 * scale, y: 9 * scale, width: 10 * scale, height: 10 * scale))
            ringCtx.stroke(ring, with: .color(color.opacity(0.85)),
                           style: StrokeStyle(lineWidth: 2.0 * scale, lineCap: .round, dash: [6 * scale, 4 * scale]))
        }
    }
}
