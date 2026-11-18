import SwiftUI

/// The Anees owl, drawn rather than imported.
///
/// This is the mascot from the logo: a round head with a heart-shaped face,
/// a cream body outlined in coral, a teal wing, an orange beak and feet. It is
/// built from paths instead of shipped as an image for two reasons. The wing
/// has to move on its own, which a flat image cannot do; and the same owl is
/// drawn at 38 points in the header and at 140 in the middle of the orbit, and
/// a path is sharp at both.
///
/// The drawing does not mirror in Arabic. It is a character, not a control —
/// the owl in the logo faces one way and so does this one. That has to be
/// stated rather than assumed: SwiftUI flips the coordinate space of every
/// `Shape` under a right-to-left layout, so left alone the wing changes sides
/// in the only language the app ships in.
struct AneesOwl: View {

    enum Mood: Equatable {
        /// Standing in the middle of the orbit. Eyes closed in a smile, wing
        /// stirring slowly.
        case calm
        /// Picked up. Eyes open, wing beating.
        case excited
        /// On its way into an activity.
        case flying

        /// The wing's two positions, in degrees out from the body.
        var wingSweep: (rest: Double, raised: Double) {
            switch self {
            case .calm:    return (0, 7)
            case .excited: return (14, 40)
            case .flying:  return (22, 52)
            }
        }

        /// Seconds for one half of a beat.
        var beat: Double {
            switch self {
            case .calm:    return 1.5
            case .excited: return 0.16
            case .flying:  return 0.12
            }
        }

        var eyesOpen: Bool { self != .calm }
    }

    var mood: Mood = .calm

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The artwork's own coordinate space. Every number in `Part` is in these
    /// units, and the view scales them to whatever frame it is given.
    static let canvas = CGSize(width: 100, height: 110)

    /// Where the wing joins the body — the point it swings about.
    private static let shoulder = UnitPoint(x: 0.31, y: 0.455)

    var body: some View {
        GeometryReader { proxy in
            let unit = min(
                proxy.size.width / Self.canvas.width,
                proxy.size.height / Self.canvas.height
            )

            ZStack {
                Part.feet.shape
                    .fill(AppColors.owlOrange)
                    .overlay(Part.feet.shape.stroke(AppColors.coralDeep, lineWidth: unit * 1.1))

                Part.body.shape
                    .fill(AppColors.owlCream)
                    .overlay(Part.body.shape.stroke(AppColors.coral, lineWidth: unit * 3))

                wing(unit: unit)

                Part.head.shape
                    .fill(AppColors.owlCream)
                    .overlay(Part.head.shape.stroke(AppColors.coral, lineWidth: unit * 3))

                Part.face.shape
                    .fill(AppColors.surface)
                    .overlay(Part.face.shape.stroke(AppColors.coral, lineWidth: unit * 2.2))

                eyes(unit: unit)

                Part.beak.shape
                    .fill(AppColors.owlOrange)
                    .overlay(Part.beak.shape.stroke(AppColors.coralDeep, lineWidth: unit * 1.1))
            }
            .frame(
                width: Self.canvas.width * unit,
                height: Self.canvas.height * unit
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(Self.canvas.width / Self.canvas.height, contentMode: .fit)
        .environment(\.layoutDirection, .leftToRight)
    }

    // MARK: - Wing

    @ViewBuilder
    private func wing(unit: CGFloat) -> some View {
        let art = Part.wing.shape
            .fill(AppColors.teal)
            .overlay(
                Part.wing.shape.stroke(
                    AppColors.coral,
                    style: StrokeStyle(lineWidth: unit * 2.4, lineJoin: .round)
                )
            )
        let sweep = mood.wingSweep
        let beat = mood.beat

        if reduceMotion {
            // The mood still shows — a raised wing — it just does not beat.
            art.rotationEffect(.degrees(sweep.rest), anchor: Self.shoulder)
        } else {
            // A phase animator rather than `repeatForever`: the sweep and the
            // tempo both change with the mood, and a repeating animation keeps
            // the values it was started with. This picks the new ones up at
            // the next half-beat.
            art.phaseAnimator([false, true]) { wing, raised in
                wing.rotationEffect(
                    .degrees(raised ? sweep.raised : sweep.rest),
                    anchor: Self.shoulder
                )
            } animation: { _ in
                .easeInOut(duration: beat)
            }
        }
    }

    // MARK: - Eyes

    private func eyes(unit: CGFloat) -> some View {
        ZStack {
            Part.eyesClosed.shape
                .stroke(
                    AppColors.coralDeep,
                    style: StrokeStyle(lineWidth: unit * 2.2, lineCap: .round)
                )
                .opacity(mood.eyesOpen ? 0 : 1)

            ZStack {
                Part.eyesOpen.shape.fill(AppColors.ink)
                Part.eyeGlints.shape.fill(AppColors.surface)
            }
            .opacity(mood.eyesOpen ? 1 : 0)
        }
        .appAnimation(AppMotion.transition, value: mood.eyesOpen, reduceMotion: reduceMotion)
    }
}

// MARK: - Artwork

extension AneesOwl {

    /// One piece of the owl, in `canvas` units.
    ///
    /// Separate shapes rather than one path because each is filled and
    /// outlined in its own colours, and the wing moves independently.
    enum Part: Sendable {
        case feet, body, wing, head, face, eyesClosed, eyesOpen, eyeGlints, beak

        var shape: PartShape { PartShape(part: self) }

        func path() -> Path {
            var path = Path()
            switch self {
            case .feet:
                // Three toes a foot. The body is drawn over their tops, so
                // only the rounded ends show.
                let toes: [(CGFloat, CGFloat)] = [(-4.6, 0), (0, 1.2), (4.6, 0)]
                for foot in [CGFloat(43), 61] {
                    for (toe, drop) in toes {
                        path.addEllipse(in: CGRect(
                            x: foot + toe - 3.1, y: 96.5 + drop,
                            width: 6.2, height: 9.5
                        ))
                    }
                }

            case .body:
                // An egg, a little fuller below the middle than above it.
                path.move(to: CGPoint(x: 52, y: 40))
                path.addCurve(
                    to: CGPoint(x: 81, y: 73),
                    control1: CGPoint(x: 70, y: 40), control2: CGPoint(x: 81, y: 54)
                )
                path.addCurve(
                    to: CGPoint(x: 52, y: 101),
                    control1: CGPoint(x: 81, y: 91), control2: CGPoint(x: 68, y: 101)
                )
                path.addCurve(
                    to: CGPoint(x: 23, y: 73),
                    control1: CGPoint(x: 36, y: 101), control2: CGPoint(x: 23, y: 91)
                )
                path.addCurve(
                    to: CGPoint(x: 52, y: 40),
                    control1: CGPoint(x: 23, y: 54), control2: CGPoint(x: 34, y: 40)
                )
                path.closeSubpath()

            case .wing:
                // A leaf hanging from the shoulder, tip down and outward.
                path.move(to: CGPoint(x: 31, y: 50))
                path.addCurve(
                    to: CGPoint(x: 15, y: 87),
                    control1: CGPoint(x: 16, y: 54), control2: CGPoint(x: 8, y: 75)
                )
                path.addCurve(
                    to: CGPoint(x: 31, y: 50),
                    control1: CGPoint(x: 31, y: 86), control2: CGPoint(x: 43, y: 66)
                )
                path.closeSubpath()

            case .head:
                path.addEllipse(in: CGRect(x: 25, y: 6, width: 54, height: 54))

            case .face:
                // The barn-owl heart: two lobes above, a soft point below.
                path.move(to: CGPoint(x: 52, y: 23.5))
                path.addCurve(
                    to: CGPoint(x: 30.5, y: 31),
                    control1: CGPoint(x: 48, y: 11.5), control2: CGPoint(x: 30.5, y: 12)
                )
                path.addCurve(
                    to: CGPoint(x: 52, y: 56),
                    control1: CGPoint(x: 30.5, y: 46), control2: CGPoint(x: 42, y: 56)
                )
                path.addCurve(
                    to: CGPoint(x: 73.5, y: 31),
                    control1: CGPoint(x: 62, y: 56), control2: CGPoint(x: 73.5, y: 46)
                )
                path.addCurve(
                    to: CGPoint(x: 52, y: 23.5),
                    control1: CGPoint(x: 73.5, y: 12), control2: CGPoint(x: 56, y: 11.5)
                )
                path.closeSubpath()

            case .eyesClosed:
                // Two upward arcs: eyes shut in a smile.
                for eye in [CGFloat(42.5), 61.5] {
                    path.move(to: CGPoint(x: eye - 4.2, y: 35.5))
                    path.addQuadCurve(
                        to: CGPoint(x: eye + 4.2, y: 35.5),
                        control: CGPoint(x: eye, y: 29.5)
                    )
                }

            case .eyesOpen:
                for eye in [CGFloat(42.5), 61.5] {
                    path.addEllipse(in: CGRect(x: eye - 3.3, y: 30.7, width: 6.6, height: 6.6))
                }

            case .eyeGlints:
                for eye in [CGFloat(42.5), 61.5] {
                    path.addEllipse(in: CGRect(x: eye + 0.2, y: 31.6, width: 2.2, height: 2.2))
                }

            case .beak:
                path.move(to: CGPoint(x: 52, y: 39.5))
                path.addLine(to: CGPoint(x: 55.4, y: 43.6))
                path.addLine(to: CGPoint(x: 52, y: 48.4))
                path.addLine(to: CGPoint(x: 48.6, y: 43.6))
                path.closeSubpath()
            }
            return path
        }
    }

    /// Scales a `Part` from canvas units to the frame it is drawn in.
    struct PartShape: Shape {
        let part: Part

        func path(in rect: CGRect) -> Path {
            let scale = min(
                rect.width / AneesOwl.canvas.width,
                rect.height / AneesOwl.canvas.height
            )
            return part.path().applying(CGAffineTransform(scaleX: scale, y: scale))
        }
    }
}

#Preview("Moods") {
    HStack(spacing: AppSpacing.lg) {
        AneesOwl(mood: .calm)
        AneesOwl(mood: .excited)
        AneesOwl(mood: .flying)
    }
    .frame(height: 140)
    .padding(AppSpacing.lg)
    .background(AppColors.background)
}
