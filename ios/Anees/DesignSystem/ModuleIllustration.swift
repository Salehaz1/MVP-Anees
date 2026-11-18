import SwiftUI

/// The illustrated icon for a learning module, as drawn in the approved orbit
/// mockup: an open book, a microphone, a page with a check, a pen writing, a
/// game controller, a book with sparkles rising out of it.
///
/// Drawn in paths rather than cut out of the mockup. The mockup is one
/// flattened picture in which each icon is about 55 × 40 pixels with the
/// bubble's colour baked in behind it; the bubble needs roughly twice that to
/// be sharp on a phone. Paths are sharp at any size.
///
/// The mockup paints every icon in the same purple-and-cream. Here each is
/// painted in its own module's accent instead, so a child who cannot yet read
/// the label still tells the activities apart by colour — the rule the rest
/// of the app's module palette exists for. The two details that carry meaning
/// of their own keep their meaning's colour: the sparkles are amber, the check
/// is the success green.
struct ModuleIllustration: View {
    let module: LearningModule

    /// The artwork's own coordinate space: a 100 × 100 square.
    static let canvas: CGFloat = 100

    var body: some View {
        Group {
            if let layers = Self.layers(for: module) {
                Canvas { context, size in
                    let scale = min(size.width, size.height) / Self.canvas
                    context.translateBy(
                        x: (size.width - Self.canvas * scale) / 2,
                        y: (size.height - Self.canvas * scale) / 2
                    )
                    context.scaleBy(x: scale, y: scale)
                    for layer in layers {
                        layer.draw(in: &context)
                    }
                }
                // A picture, not a layout: SwiftUI would otherwise mirror it
                // under the app's right-to-left direction, and the pen would
                // be held in the other hand.
                .environment(\.layoutDirection, .leftToRight)
            } else {
                // `voiceBuddy` has no illustration; it is not on the ring.
                Image(systemName: module.icon)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(module.accent)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Layers

extension ModuleIllustration {

    /// One shape, filled and/or outlined, in canvas units.
    struct Layer {
        let path: Path
        var fill: Color?
        var stroke: Color?
        var lineWidth: CGFloat = 2.5

        func draw(in context: inout GraphicsContext) {
            if let fill {
                context.fill(path, with: .color(fill))
            }
            if let stroke {
                context.stroke(
                    path,
                    with: .color(stroke),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)
                )
            }
        }
    }

    /// The artwork for `module`, back to front. `nil` for a module with none.
    static func layers(for module: LearningModule) -> [Layer]? {
        let ink = module.accent
        let faint = module.accent.opacity(0.4)
        let paper = AppColors.surface
        let shine = AppColors.surface.opacity(0.5)
        let shadow = Layer(
            path: Path(ellipseIn: CGRect(x: 18, y: 86, width: 64, height: 7)),
            fill: AppColors.ink.opacity(0.08)
        )

        switch module {
        case .reading:
            return [
                shadow,
                Layer(path: Path(roundedRect: CGRect(x: 8, y: 32, width: 84, height: 48), cornerRadius: 8), fill: ink),
                Layer(path: openPage(spine: 50, outer: 12, top: 26, bottom: 74), fill: paper, stroke: ink, lineWidth: 2),
                Layer(path: openPage(spine: 50, outer: 88, top: 26, bottom: 74), fill: paper, stroke: ink, lineWidth: 2),
                Layer(path: lines(x: 20...42, ys: [38, 47, 56]), stroke: faint, lineWidth: 3),
                Layer(path: lines(x: 58...80, ys: [38, 47, 56]), stroke: faint, lineWidth: 3),
                Layer(path: line(from: CGPoint(x: 50, y: 32), to: CGPoint(x: 50, y: 74)), stroke: faint, lineWidth: 1.5),
            ]

        case .pronunciation:
            return [
                shadow,
                Layer(path: Path(roundedRect: CGRect(x: 28, y: 78, width: 34, height: 9), cornerRadius: 4.5), fill: ink),
                Layer(path: line(from: CGPoint(x: 45, y: 60), to: CGPoint(x: 45, y: 80)), stroke: ink, lineWidth: 6),
                Layer(path: holder(), stroke: ink, lineWidth: 6),
                Layer(path: Path(ellipseIn: CGRect(x: 34, y: 8, width: 42, height: 42)), fill: ink),
                Layer(path: Path(ellipseIn: CGRect(x: 43, y: 15, width: 13, height: 8)), fill: shine),
            ]

        case .writing:
            let pen = pen(tip: CGPoint(x: 58, y: 50), angle: -1.15, length: 34, width: 8)
            return [
                shadow,
                Layer(path: Path(roundedRect: CGRect(x: 14, y: 16, width: 50, height: 64), cornerRadius: 7), fill: paper, stroke: ink),
                Layer(path: lines(x: 23...51, ys: [30, 40, 50]), stroke: faint, lineWidth: 3),
                Layer(path: lines(x: 23...39, ys: [60]), stroke: faint, lineWidth: 3),
                Layer(path: pen.body, fill: ink),
                Layer(path: pen.nib, fill: AppColors.ink.opacity(0.7)),
                Layer(path: Path(ellipseIn: CGRect(x: 56, y: 56, width: 30, height: 30)), fill: AppColors.success, stroke: paper, lineWidth: 3),
                Layer(path: check(), stroke: paper, lineWidth: 4),
            ]

        case .handwriting:
            let pen = pen(tip: CGPoint(x: 60, y: 58), angle: -0.85, length: 40, width: 9)
            return [
                shadow,
                Layer(path: Path(roundedRect: CGRect(x: 8, y: 38, width: 74, height: 44), cornerRadius: 7), fill: paper, stroke: ink),
                Layer(path: squiggle(), stroke: ink, lineWidth: 3.5),
                Layer(path: pen.body, fill: ink),
                Layer(path: pen.nib, fill: AppColors.ink.opacity(0.7)),
            ]

        case .game:
            return [
                shadow,
                Layer(path: controller(), fill: ink),
                Layer(path: Path(ellipseIn: CGRect(x: 24, y: 33, width: 52, height: 8)), fill: shine),
                Layer(path: plus(center: CGPoint(x: 32, y: 50)), fill: paper),
                Layer(path: Path(ellipseIn: CGRect(x: 64, y: 41, width: 8, height: 8)), fill: AppColors.amber),
                Layer(path: Path(ellipseIn: CGRect(x: 72, y: 49, width: 8, height: 8)), fill: paper),
                Layer(path: dots(), fill: paper.opacity(0.8)),
            ]

        case .story:
            return [
                shadow,
                Layer(path: storyCover(), fill: ink),
                Layer(path: storyPage(outer: 12), fill: paper, stroke: ink, lineWidth: 2),
                Layer(path: storyPage(outer: 88), fill: paper, stroke: ink, lineWidth: 2),
                Layer(path: sparkle(CGPoint(x: 50, y: 30), 12), fill: AppColors.amber),
                Layer(path: sparkle(CGPoint(x: 31, y: 22), 7), fill: AppColors.amber),
                Layer(path: sparkle(CGPoint(x: 70, y: 18), 8), fill: AppColors.amber),
                Layer(path: sparkle(CGPoint(x: 66, y: 44), 6), fill: AppColors.amber),
                Layer(path: sparkle(CGPoint(x: 36, y: 44), 5), fill: AppColors.amber),
            ]

        case .voiceBuddy:
            return nil
        }
    }

    // MARK: - Pieces

    private static func line(from start: CGPoint, to end: CGPoint) -> Path {
        var path = Path()
        path.move(to: start)
        path.addLine(to: end)
        return path
    }

    /// Horizontal text lines on a page.
    private static func lines(x: ClosedRange<CGFloat>, ys: [CGFloat]) -> Path {
        var path = Path()
        for y in ys {
            path.move(to: CGPoint(x: x.lowerBound, y: y))
            path.addLine(to: CGPoint(x: x.upperBound, y: y))
        }
        return path
    }

    /// One page of a book seen from the front, curling up at its outer edge.
    private static func openPage(spine: CGFloat, outer: CGFloat, top: CGFloat, bottom: CGFloat) -> Path {
        let lean = (outer - spine) * 0.3
        var path = Path()
        path.move(to: CGPoint(x: outer, y: top))
        path.addCurve(
            to: CGPoint(x: spine, y: top + 6),
            control1: CGPoint(x: outer - lean, y: top - 6),
            control2: CGPoint(x: spine + lean, y: top - 4)
        )
        path.addLine(to: CGPoint(x: spine, y: bottom))
        path.addCurve(
            to: CGPoint(x: outer, y: bottom - 4),
            control1: CGPoint(x: spine + lean, y: bottom - 8),
            control2: CGPoint(x: outer - lean, y: bottom - 10)
        )
        path.closeSubpath()
        return path
    }

    /// A pen: a rounded barrel and a pointed nib, the nib at `tip`, the barrel
    /// running off at `angle` radians (screen coordinates, so negative is up).
    private static func pen(tip: CGPoint, angle: Double, length: CGFloat, width: CGFloat) -> (body: Path, nib: Path) {
        let place = CGAffineTransform(translationX: tip.x, y: tip.y).rotated(by: angle)
        let nibLength = width * 1.1
        let body = Path(
            roundedRect: CGRect(x: nibLength, y: -width / 2, width: length, height: width),
            cornerRadius: width / 2
        ).applying(place)
        var nib = Path()
        nib.move(to: .zero)
        nib.addLine(to: CGPoint(x: nibLength + 1, y: -width / 2))
        nib.addLine(to: CGPoint(x: nibLength + 1, y: width / 2))
        nib.closeSubpath()
        return (body, nib.applying(place))
    }

    /// The microphone's cradle: an arc from beside the head down to the stem.
    private static func holder() -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 30, y: 34))
        path.addQuadCurve(to: CGPoint(x: 52, y: 60), control: CGPoint(x: 28, y: 60))
        return path
    }

    private static func check() -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 64, y: 71))
        path.addLine(to: CGPoint(x: 69.5, y: 76.5))
        path.addLine(to: CGPoint(x: 78.5, y: 65.5))
        return path
    }

    /// Joined-up writing.
    private static func squiggle() -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 18, y: 68))
        path.addCurve(to: CGPoint(x: 31, y: 54), control1: CGPoint(x: 22, y: 60), control2: CGPoint(x: 27, y: 52))
        path.addCurve(to: CGPoint(x: 40, y: 66), control1: CGPoint(x: 36, y: 56), control2: CGPoint(x: 34, y: 70))
        path.addCurve(to: CGPoint(x: 56, y: 58), control1: CGPoint(x: 46, y: 62), control2: CGPoint(x: 50, y: 56))
        return path
    }

    /// The controller body: a wide rounded bar with a grip under each end.
    /// Separate subpaths filled together, so the overlaps merge.
    private static func controller() -> Path {
        var path = Path()
        path.addRoundedRect(in: CGRect(x: 12, y: 30, width: 76, height: 34), cornerSize: CGSize(width: 17, height: 17))
        path.addEllipse(in: CGRect(x: 12, y: 46, width: 28, height: 30))
        path.addEllipse(in: CGRect(x: 60, y: 46, width: 28, height: 30))
        return path
    }

    private static func plus(center: CGPoint) -> Path {
        var path = Path()
        path.addRoundedRect(in: CGRect(x: center.x - 8, y: center.y - 2.5, width: 16, height: 5), cornerSize: CGSize(width: 2, height: 2))
        path.addRoundedRect(in: CGRect(x: center.x - 2.5, y: center.y - 8, width: 5, height: 16), cornerSize: CGSize(width: 2, height: 2))
        return path
    }

    private static func dots() -> Path {
        var path = Path()
        path.addEllipse(in: CGRect(x: 44, y: 49, width: 4, height: 4))
        path.addEllipse(in: CGRect(x: 52, y: 49, width: 4, height: 4))
        return path
    }

    /// The cover of a book lying open, seen from slightly above.
    private static func storyCover() -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 8, y: 64))
        path.addLine(to: CGPoint(x: 50, y: 74))
        path.addLine(to: CGPoint(x: 92, y: 64))
        path.addLine(to: CGPoint(x: 92, y: 73))
        path.addLine(to: CGPoint(x: 50, y: 84))
        path.addLine(to: CGPoint(x: 8, y: 73))
        path.closeSubpath()
        return path
    }

    /// One page of the lying-open book, bowed upward.
    private static func storyPage(outer: CGFloat) -> Path {
        let mid = (outer + 50) / 2
        var path = Path()
        path.move(to: CGPoint(x: outer, y: 60))
        path.addQuadCurve(to: CGPoint(x: 50, y: 66), control: CGPoint(x: mid, y: 50))
        path.addLine(to: CGPoint(x: 50, y: 75))
        path.addQuadCurve(to: CGPoint(x: outer, y: 68), control: CGPoint(x: mid, y: 62))
        path.closeSubpath()
        return path
    }

    /// A four-pointed sparkle with concave sides.
    private static func sparkle(_ center: CGPoint, _ radius: CGFloat) -> Path {
        let c = center
        var path = Path()
        path.move(to: CGPoint(x: c.x, y: c.y - radius))
        path.addQuadCurve(to: CGPoint(x: c.x + radius, y: c.y), control: c)
        path.addQuadCurve(to: CGPoint(x: c.x, y: c.y + radius), control: c)
        path.addQuadCurve(to: CGPoint(x: c.x - radius, y: c.y), control: c)
        path.addQuadCurve(to: CGPoint(x: c.x, y: c.y - radius), control: c)
        path.closeSubpath()
        return path
    }
}

#Preview {
    LazyVGrid(columns: Array(repeating: GridItem(.fixed(110)), count: 3), spacing: AppSpacing.lg) {
        ForEach(LearningModule.available) { module in
            ModuleIllustration(module: module)
                .frame(width: 80, height: 80)
                .padding(AppSpacing.md)
                .background(Circle().fill(module.fill))
        }
    }
    .padding(AppSpacing.lg)
    .background(AppColors.background)
}
