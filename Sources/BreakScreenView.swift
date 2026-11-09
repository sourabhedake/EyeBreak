import AppKit
import SwiftUI

/**
 * @brief How a world in the Milky Way scene is painted.
 */
private enum PlanetKind {
    /// @brief Banded gas giant with a ring.
    case giant
    /// @brief Blue world with soft clouds.
    case ocean
    /// @brief Reddish rocky world.
    case rust
    /// @brief Small pale moon.
    case moon
}

/**
 * @brief A world, or a moon orbiting one.
 */
private struct PlanetBody: Identifiable {
    /// @brief Stable identity for ForEach.
    let id: Int
    /// @brief Orbit-center horizontal position, from 0 on the left to 1 on the right.
    let centerX: CGFloat
    /// @brief Orbit-center vertical position, from 0 at the top to 1 at the bottom.
    let centerY: CGFloat
    /// @brief Orbit radius as a fraction of the shorter screen side. Zero keeps the world in place.
    let orbit: CGFloat
    /// @brief Seconds for one revolution. Zero means the world does not travel.
    let period: Double
    /// @brief Starting angle, in radians.
    let phase: Double
    /// @brief Diameter as a fraction of the shorter screen side.
    let diameter: CGFloat
    /// @brief Surface style.
    let kind: PlanetKind

    /**
     * @brief Center of the world at a moment in time.
     * @param time Animation clock, in seconds. Pass 0 when motion is reduced.
     * @param canvas Size of the display, in points.
     * @return Center point in the display's coordinate space.
     */
    func center(at time: Double, in canvas: CGSize) -> CGPoint {
        let span = min(canvas.width, canvas.height)
        let angle = period > 0 ? (time / period) * (2 * Double.pi) + phase : phase
        let breathe = period > 0 ? 1 + 0.03 * sin(time * 0.05 + phase) : 1
        let x = centerX * canvas.width + CGFloat(cos(angle)) * orbit * span * breathe
        let y = centerY * canvas.height + CGFloat(sin(angle)) * orbit * span * 0.62 * breathe
        return CGPoint(x: x, y: y)
    }
}

/**
 * @brief One star in the field or in the galactic band.
 */
private struct GalaxyStar: Identifiable {
    /// @brief Stable identity for ForEach.
    let id: Int
    /// @brief Position along the band, or across the sky, from 0 to 1.
    let along: CGFloat
    /// @brief Offset across the band, from -1 to 1. Ignored for field stars.
    let across: CGFloat
    /// @brief Diameter in points.
    let size: CGFloat
    /// @brief Twinkle phase, in radians.
    let phase: Double
    /// @brief When true, the star is drawn in the Milky Way band and moves with it.
    let inBand: Bool
    /// @brief Warmth from 0 (blue) to 1 (gold).
    let warmth: CGFloat
}

/**
 * @brief Milky Way shown behind the stopwatch: a star band, planets, and orbiting moons.
 *
 * Motion stays slow so the minute is a rest. Reduce Motion holds the sky still.
 */
private struct MilkyWayView: View {
    /// @brief When true, planets and the band stay on their starting pose.
    var reduceMotion: Bool

    /// @brief Worlds placed away from the bottom corners, where Skip and the signature sit.
    private let planets: [PlanetBody] = [
        PlanetBody(id: 0, centerX: 0.18, centerY: 0.40, orbit: 0, period: 0, phase: 0.4, diameter: 0.20, kind: .giant),
        PlanetBody(id: 1, centerX: 0.18, centerY: 0.40, orbit: 0.155, period: 520, phase: 0.8, diameter: 0.034, kind: .moon),
        PlanetBody(id: 2, centerX: 0.82, centerY: 0.24, orbit: 0, period: 0, phase: 1.2, diameter: 0.125, kind: .ocean),
        PlanetBody(id: 3, centerX: 0.82, centerY: 0.24, orbit: 0.105, period: 680, phase: 2.4, diameter: 0.026, kind: .moon),
        PlanetBody(id: 4, centerX: 0.73, centerY: 0.66, orbit: 0, period: 0, phase: 0.3, diameter: 0.072, kind: .rust),
        PlanetBody(id: 5, centerX: 0.46, centerY: 0.16, orbit: 0, period: 0, phase: 0, diameter: 0.042, kind: .ocean)
    ]

    /// @brief Fixed stars so the field does not flicker between frames.
    private let stars: [GalaxyStar] = (0..<220).map { index in
        let inBand = index >= 130
        return GalaxyStar(
            id: index,
            along: Self.unit(index, salt: 1.7),
            across: (Self.unit(index, salt: 4.9) - 0.5) * 2,
            size: inBand ? 0.8 + Self.unit(index, salt: 8.2) * 1.8 : 0.6 + Self.unit(index, salt: 2.4) * 1.6,
            phase: Double(index) * 0.47,
            inBand: inBand,
            warmth: Self.unit(index, salt: 6.6)
        )
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 12.0, paused: reduceMotion)) { timeline in
            let time = reduceMotion ? 0 : timeline.date.timeIntervalSinceReferenceDate
            GeometryReader { geometry in
                let canvas = geometry.size
                ZStack {
                    Color(red: 0.012, green: 0.016, blue: 0.045)
                    galacticBand(time: time, canvas: canvas)
                    starField(time: time, canvas: canvas)
                    ForEach(planets) { planet in
                        planetView(planet, time: time, canvas: canvas)
                            .position(planet.center(at: time, in: canvas))
                    }
                    RadialGradient(
                        colors: [.clear, .black.opacity(0.62)],
                        center: .center,
                        startRadius: min(canvas.width, canvas.height) * 0.2,
                        endRadius: max(canvas.width, canvas.height) * 0.75
                    )
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    /**
     * @brief Soft diagonal glow of the Milky Way.
     * @param time Animation clock, in seconds.
     * @param canvas Size of the display, in points.
     * @return The dust band, tilted across the screen.
     */
    private func galacticBand(time: Double, canvas: CGSize) -> some View {
        let tilt = -26 + sin(time * 0.012) * 0.7
        return ZStack {
            Capsule()
                .fill(
                    LinearGradient(
                        colors: [
                            .clear,
                            Color(red: 0.28, green: 0.22, blue: 0.55).opacity(0.45),
                            Color(red: 0.85, green: 0.78, blue: 0.95).opacity(0.42),
                            Color(red: 0.25, green: 0.38, blue: 0.72).opacity(0.40),
                            .clear
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(width: canvas.width * 1.7, height: canvas.height * 0.42)
                .blur(radius: 46)
            Capsule()
                .fill(Color.white.opacity(0.16))
                .frame(width: canvas.width * 1.35, height: max(18, canvas.height * 0.045))
                .blur(radius: 14)
            Capsule()
                .fill(Color(red: 0.95, green: 0.72, blue: 0.55).opacity(0.18))
                .frame(width: canvas.width * 0.7, height: canvas.height * 0.12)
                .offset(x: canvas.width * 0.12, y: canvas.height * 0.03)
                .blur(radius: 28)
        }
        .rotationEffect(.degrees(tilt))
        .position(x: canvas.width * 0.5, y: canvas.height * 0.5)
    }

    /**
     * @brief Field stars plus a denser stream inside the galactic band.
     * @param time Animation clock, in seconds.
     * @param canvas Size of the display, in points.
     * @return The star canvas.
     */
    private func starField(time: Double, canvas: CGSize) -> some View {
        Canvas { context, _ in
            let tilt = (-26 + sin(time * 0.012) * 0.7) * Double.pi / 180
            for star in stars {
                let point = starPoint(star, tilt: tilt, canvas: canvas)
                let wave = pow(0.5 + 0.5 * sin(time * 0.18 + star.phase), 1.8)
                let twinkle = star.id.isMultiple(of: 5) ? 0.62 + 0.22 * wave : 0.74
                let color = starColor(star, opacity: twinkle * (star.inBand ? 0.95 : 0.75))
                let rect = CGRect(
                    x: point.x - star.size / 2,
                    y: point.y - star.size / 2,
                    width: star.size,
                    height: star.size
                )
                context.fill(Path(ellipseIn: rect), with: .color(color))
            }
        }
        .allowsHitTesting(false)
    }

    /**
     * @brief Draws one world, including a ring when the kind asks for it.
     * @param planet World to draw.
     * @param time Animation clock, in seconds.
     * @param canvas Size of the display, in points.
     * @return The planet view, not yet positioned.
     */
    private func planetView(_ planet: PlanetBody, time: Double, canvas: CGSize) -> some View {
        let span = min(canvas.width, canvas.height)
        let diameter = max(8, planet.diameter * span)
        let spin = Angle.degrees(time * (planet.kind == .giant ? 0.35 : 0.18))
        return ZStack {
            if planet.kind == .giant {
                ring(diameter: diameter, front: false)
            }
            sphere(kind: planet.kind, diameter: diameter, spin: spin)
            if planet.kind == .giant {
                ring(diameter: diameter, front: true)
            }
        }
        .frame(width: diameter * 2.15, height: diameter * 1.35)
        .accessibilityHidden(true)
    }

    /**
     * @brief Lit sphere for one planet kind.
     * @param kind Surface style.
     * @param diameter Sphere diameter, in points.
     * @param spin Rotation of the surface bands.
     * @return The masked sphere.
     */
    private func sphere(kind: PlanetKind, diameter: CGFloat, spin: Angle) -> some View {
        let colors = palette(kind)
        return ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [colors.light, colors.mid, colors.deep],
                        center: UnitPoint(x: 0.35, y: 0.32),
                        startRadius: 0,
                        endRadius: diameter * 0.72
                    )
                )
            bands(kind: kind, diameter: diameter)
                .rotationEffect(spin)
                .mask(Circle())
            Circle()
                .stroke(colors.light.opacity(0.45), lineWidth: max(2, diameter * 0.035))
                .blur(radius: max(1, diameter * 0.04))
        }
        .frame(width: diameter, height: diameter)
        .shadow(color: colors.mid.opacity(0.45), radius: diameter * 0.28)
    }

    /**
     * @brief Surface stripes or clouds, clipped by the caller.
     * @param kind Surface style.
     * @param diameter Sphere diameter, in points.
     * @return The unclipped surface marks.
     */
    private func bands(kind: PlanetKind, diameter: CGFloat) -> some View {
        let colors = palette(kind)
        return VStack(spacing: diameter * 0.045) {
            ForEach(0..<6, id: \.self) { index in
                Capsule()
                    .fill(index.isMultiple(of: 2) ? colors.stripe.opacity(0.55) : colors.light.opacity(0.16))
                    .frame(width: diameter * (0.7 + CGFloat(index % 3) * 0.18), height: diameter * 0.07)
            }
        }
    }

    /**
     * @brief Saturn-style ring, split so the near side crosses in front of the planet.
     * @param diameter Sphere diameter, in points.
     * @param front When true, only the near half of the ring is drawn.
     * @return The ring ellipse.
     */
    private func ring(diameter: CGFloat, front: Bool) -> some View {
        Ellipse()
            .stroke(
                LinearGradient(
                    colors: [
                        Color(red: 0.95, green: 0.86, blue: 0.62).opacity(0.15),
                        Color(red: 0.96, green: 0.90, blue: 0.72).opacity(0.9),
                        Color(red: 0.72, green: 0.58, blue: 0.36).opacity(0.35)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                ),
                lineWidth: max(3, diameter * 0.045)
            )
            .frame(width: diameter * 1.85, height: diameter * 0.48)
            .rotationEffect(.degrees(-18))
            .mask(
                VStack(spacing: 0) {
                    if front {
                        Color.clear.frame(height: diameter * 0.52)
                        Color.white
                    } else {
                        Color.white.frame(height: diameter * 0.50)
                        Color.clear
                    }
                }
                .frame(width: diameter * 2.2, height: diameter * 1.4)
            )
    }

    /**
     * @brief Colors for a planet kind.
     * @param kind Surface style.
     * @return Highlight, middle, shadow, and stripe colors.
     */
    private func palette(_ kind: PlanetKind) -> (light: Color, mid: Color, deep: Color, stripe: Color) {
        switch kind {
        case .giant:
            return (
                Color(red: 0.98, green: 0.90, blue: 0.68),
                Color(red: 0.86, green: 0.62, blue: 0.32),
                Color(red: 0.42, green: 0.24, blue: 0.12),
                Color(red: 0.55, green: 0.32, blue: 0.16)
            )
        case .ocean:
            return (
                Color(red: 0.72, green: 0.88, blue: 0.98),
                Color(red: 0.22, green: 0.48, blue: 0.86),
                Color(red: 0.05, green: 0.12, blue: 0.32),
                Color.white
            )
        case .rust:
            return (
                Color(red: 0.96, green: 0.62, blue: 0.42),
                Color(red: 0.72, green: 0.32, blue: 0.22),
                Color(red: 0.28, green: 0.10, blue: 0.08),
                Color(red: 0.45, green: 0.16, blue: 0.10)
            )
        case .moon:
            return (
                Color(red: 0.92, green: 0.93, blue: 0.96),
                Color(red: 0.62, green: 0.66, blue: 0.74),
                Color(red: 0.22, green: 0.24, blue: 0.30),
                Color(red: 0.40, green: 0.42, blue: 0.48)
            )
        }
    }

    /**
     * @brief Screen position of a star, with band stars tilted onto the galaxy.
     * @param star Star to place.
     * @param tilt Galactic tilt, in radians.
     * @param canvas Size of the display, in points.
     * @return Center point in the display's coordinate space.
     */
    private func starPoint(_ star: GalaxyStar, tilt: Double, canvas: CGSize) -> CGPoint {
        if !star.inBand {
            return CGPoint(x: star.along * canvas.width, y: star.across * 0.5 * canvas.height + canvas.height * 0.5)
        }
        let spread = 0.07 + Double(Self.unit(star.id, salt: 9.1)) * 0.06
        let cx = (Double(star.along) - 0.5) * 1.45
        let cy = Double(star.across) * spread
        let rx = cx * cos(tilt) - cy * sin(tilt)
        let ry = cx * sin(tilt) + cy * cos(tilt)
        return CGPoint(x: (0.5 + rx) * canvas.width, y: (0.5 + ry) * canvas.height)
    }

    /**
     * @brief Star color from its warmth and current twinkle.
     * @param star Star being drawn.
     * @param opacity Brightness for this frame, from 0 to 1.
     * @return The fill color.
     */
    private func starColor(_ star: GalaxyStar, opacity: Double) -> Color {
        let warm = Double(star.warmth)
        return Color(
            red: 0.75 + warm * 0.25,
            green: 0.82 + (1 - abs(warm - 0.5)) * 0.1,
            blue: 1.0 - warm * 0.35
        ).opacity(opacity)
    }

    /**
     * @brief Deterministic unit value, so stars stay put between frames.
     * @param index Star or salt index.
     * @param salt Shifts the sequence.
     * @return A value from 0 inclusive to 1 exclusive.
     */
    private static func unit(_ index: Int, salt: Double) -> CGFloat {
        let raw = sin(Double(index) * 12.9898 + salt) * 43758.5453
        return CGFloat(raw - floor(raw))
    }
}

/**
 * @brief Full-screen eye break: Milky Way, a one-minute stopwatch, and Skip.
 */
struct BreakScreenView: View {
    /// @brief Moment the stopwatch started. Shared by every display.
    let startedAt: Date

    /// @brief Stopwatch length, in seconds.
    let duration: TimeInterval

    /// @brief When true, this view tells the controller the rest is over.
    let reportsCompletion: Bool

    /// @brief Called when the user skips the rest.
    let onSkip: () -> Void

    /// @brief Called after the stopwatch and the short closing hold.
    let onComplete: () -> Void

    /// @brief True while the pointer is over Skip.
    @State private var skipIsHovering = false

    /// @brief True while the pointer is over Contribute.
    @State private var contributeIsHovering = false

    /// @brief System setting that freezes decorative motion.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            MilkyWayView(reduceMotion: reduceMotion)

            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                let elapsed = min(duration, max(0, timeline.date.timeIntervalSince(startedAt)))
                let finished = elapsed >= duration - 0.05
                restCard(elapsed: elapsed, finished: finished)
            }

            skipButton
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(.leading, 36)
                .padding(.bottom, 36)

            cornerCredit
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, 36)
                .padding(.bottom, 36)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: reportsCompletion) {
            guard reportsCompletion else {
                return
            }
            let dismissAt = startedAt.addingTimeInterval(duration + BreakTiming.completionHold)
            let remaining = dismissAt.timeIntervalSinceNow
            if remaining > 0 {
                do {
                    try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
                } catch {
                    return
                }
            }
            if Task.isCancelled {
                return
            }
            onComplete()
        }
    }

    /**
     * @brief Center card with the pause message and the stopwatch.
     * @param elapsed Seconds the stopwatch has been running.
     * @param finished True once the minute is complete.
     * @return The centered card.
     */
    private func restCard(elapsed: TimeInterval, finished: Bool) -> some View {
        VStack(spacing: 22) {
            Text("PAUSE YOUR WORK")
                .font(.system(size: 15, weight: .semibold))
                .tracking(4.5)
                .foregroundStyle(.white.opacity(0.72))

            Text(finished ? "You can look back" : "Have a healthy break")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.white)

            stopwatch(elapsed: elapsed)

            if finished {
                Text("The minute is over")
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(.white.opacity(0.72))
            } else {
                VStack(spacing: 8) {
                    Text("Drink water  ·  Take a walk")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                    Text("Look far away from the screen")
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(.white.opacity(0.62))
                }
                .multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 56)
        .padding(.vertical, 42)
        .background {
            RoundedRectangle(cornerRadius: 36, style: .continuous)
                .fill(.black.opacity(0.38))
                .overlay {
                    RoundedRectangle(cornerRadius: 36, style: .continuous)
                        .strokeBorder(.white.opacity(0.16), lineWidth: 1)
                }
        }
        .shadow(color: .black.opacity(0.35), radius: 36, y: 18)
        .allowsHitTesting(false)
    }

    /**
     * @brief Count-up stopwatch that fills a ring until one minute.
     * @param elapsed Seconds already counted, clamped by the caller.
     * @return The ring and the digits.
     */
    private func stopwatch(elapsed: TimeInterval) -> some View {
        let progress = duration > 0 ? elapsed / duration : 1
        let shown = Int(elapsed.rounded(.down))
        let minutes = shown / 60
        let seconds = shown % 60
        return ZStack {
            Circle()
                .stroke(.white.opacity(0.14), lineWidth: 3)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(
                    .white.opacity(0.92),
                    style: StrokeStyle(lineWidth: 3, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
            VStack(spacing: 4) {
                Text(String(format: "%02d:%02d", minutes, seconds))
                    .font(.system(size: 72, weight: .thin, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                Text("of 01:00")
                    .font(.system(size: 13, weight: .medium))
                    .tracking(1.5)
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
        .frame(width: 230, height: 230)
        .padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Stopwatch")
        .accessibilityValue(String(format: "%d minutes %d seconds of 1 minute", minutes, seconds))
    }

    /**
     * @brief Skip control anchored by the parent to the bottom-left of the screen.
     */
    private var skipButton: some View {
        Button(action: onSkip) {
            HStack(spacing: 8) {
                Text("Skip")
                    .font(.system(size: 15, weight: .medium))
                Text("esc")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            .foregroundStyle(.white.opacity(skipIsHovering ? 1 : 0.88))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(
                .white.opacity(skipIsHovering ? 0.20 : 0.12),
                in: Capsule()
            )
            .overlay {
                Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 1)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            skipIsHovering = hovering
        }
        .accessibilityLabel("Skip eye break")
        .help("Skip this break")
    }

    /**
     * @brief Contribute link and stage name, anchored to the bottom-right of the screen.
     */
    private var cornerCredit: some View {
        VStack(alignment: .trailing, spacing: 6) {
            Button(action: contribute) {
                Text("Contribute")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(contributeIsHovering ? 0.95 : 0.62))
                    .underline(contributeIsHovering)
            }
            .buttonStyle(.plain)
            .onHover { hovering in
                contributeIsHovering = hovering
                if hovering {
                    NSCursor.pointingHand.push()
                } else {
                    NSCursor.pop()
                }
            }
            .help(AppSignature.repository.absoluteString)
            .accessibilityLabel("Contribute")
            .accessibilityHint("Opens the repository and skips this break")
            signature
        }
    }

    /**
     * @brief Ends this rest the same way Skip does, then opens the repository in front.
     */
    private func contribute() {
        if contributeIsHovering {
            NSCursor.pop()
            contributeIsHovering = false
        }
        onSkip()
        let repository = AppSignature.repository
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            NSWorkspace.shared.open(repository)
        }
    }

    /**
     * @brief Stage-name signature under the Contribute link.
     */
    private var signature: some View {
        Text(AppSignature.credit)
            .font(.system(size: 18, weight: .regular, design: .serif))
            .italic()
            .foregroundStyle(.white.opacity(0.84))
            .shadow(color: .black.opacity(0.45), radius: 8, y: 2)
            .accessibilityLabel(AppSignature.credit)
            .allowsHitTesting(false)
    }
}
