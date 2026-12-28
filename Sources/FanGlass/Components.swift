import Charts
import FanLogic
import SwiftUI

/// Neutral while normal; color appears only when the temperature deserves attention.
func heatColor(_ celsius: Double) -> Color {
    switch celsius {
    case ..<85: return .primary
    case ..<95: return .orange
    default: return .red
    }
}

func degrees(_ value: Double?) -> String { value.map { "\(Int($0.rounded()))°" } ?? "–" }

extension View {
    /// Native Liquid Glass button, tinted when selected.
    /// Native Liquid Glass button, filled with the accent color when selected.
    /// (Tinting `.glass(_:)` instead does not show up on real glass.)
    @ViewBuilder func glassButton(selected: Bool) -> some View {
        if selected { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
    }
}

/// A row of native glass buttons where one is selected.
struct GlassSegments<Value: Hashable>: View {
    let options: [(title: String, value: Value)]
    @Binding var selection: Value
    var body: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                ForEach(options, id: \.value) { option in
                    Button { selection = option.value } label: { Text(option.title).frame(maxWidth: .infinity) }
                        .glassButton(selected: selection == option.value)
                        .accessibilityAddTraits(selection == option.value ? .isSelected : [])
                }
            }
        }
        .controlSize(.large)
    }
}

private struct FanBlades: Shape {
    func path(in rect: CGRect) -> Path {
        let r = min(rect.width, rect.height) / 2
        var blade = Path()
        blade.move(to: CGPoint(x: -r * 0.04, y: -r * 0.2))
        blade.addCurve(to: CGPoint(x: r * 0.5, y: -r * 0.84),
                       control1: CGPoint(x: -r * 0.2, y: -r * 0.6), control2: CGPoint(x: r * 0.1, y: -r))
        blade.addCurve(to: CGPoint(x: r * 0.12, y: -r * 0.16),
                       control1: CGPoint(x: r * 0.34, y: -r * 0.66), control2: CGPoint(x: r * 0.12, y: -r * 0.5))
        blade.closeSubpath()
        var path = Path()
        for i in 0..<7 {
            path.addPath(blade, transform: CGAffineTransform(translationX: rect.midX, y: rect.midY)
                .rotated(by: Double(i) * 2 * .pi / 7))
        }
        path.addEllipse(in: CGRect(x: rect.midX - r * 0.2, y: rect.midY - r * 0.2, width: r * 0.4, height: r * 0.4))
        return path
    }
}

/// Ring and blades drawn by Core Animation, so the app does no work per frame.
/// Drawing this in SwiftUI kept a fifth of a CPU core busy, which is no good in a cooling app.
private struct DialFace: NSViewRepresentable {
    let rpm: Double
    /// Actual speed: the solid arc.
    let level: Double
    /// Requested speed: a faint arc, shown at once.
    let target: Double
    let bladeOpacity: Double
    let spins: Bool

    func makeNSView(context: Context) -> BladesView { BladesView() }
    func updateNSView(_ view: BladesView, context: Context) {
        view.setSpeed(spins ? rpm : 0)
        view.setArcs(level: level, target: target, bladeOpacity: bladeOpacity)
    }

    final class BladesView: NSView {
        /// Fades normally; the blades inside run on their own clock, which stops with the fan.
        private let bladeHost = CALayer()
        private let blades = CAShapeLayer()
        private let track = CAShapeLayer()
        private let targetArc = CAShapeLayer()
        private let arc = CAShapeLayer()

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            for ring in [track, targetArc, arc] {
                ring.fillColor = nil
                ring.lineWidth = 3
                ring.lineCap = .round
                layer?.addSublayer(ring)
            }
            for ring in [targetArc, arc] {
                ring.strokeEnd = 0
                ring.opacity = 0
            }
            bladeHost.addSublayer(blades)
            layer?.addSublayer(bladeHost)
            blades.speed = 0
        }
        required init?(coder: NSCoder) { fatalError("not used") }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            let circle = CGMutablePath()
            circle.addArc(center: center, radius: bounds.width / 2 - 1.5,
                          startAngle: .pi / 2, endAngle: -1.5 * .pi, clockwise: true)
            for ring in [track, targetArc, arc] {
                ring.frame = bounds
                ring.path = circle
            }
            let inner = CGRect(origin: .zero, size: bounds.insetBy(dx: bounds.width * 0.09, dy: bounds.width * 0.09).size)
            bladeHost.frame = bounds
            blades.bounds = inner
            blades.position = center
            // Layers here have a bottom-left origin, so flip the shape to match SwiftUI.
            var flip = CGAffineTransform(translationX: 0, y: inner.height).scaledBy(x: 1, y: -1)
            blades.path = FanBlades().path(in: inner).cgPath.copy(using: &flip)
            CATransaction.commit()
            updateColor()
        }

        // Removed from a window, a layer loses its animations.
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil, blades.animation(forKey: "spin") == nil else { return }
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0
            spin.toValue = -2 * Double.pi
            spin.duration = 1
            spin.repeatCount = .infinity
            spin.isRemovedOnCompletion = false
            blades.add(spin, forKey: "spin")
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            updateColor()
        }

        private func updateColor() {
            effectiveAppearance.performAsCurrentDrawingAppearance {
                blades.fillColor = NSColor.labelColor.cgColor
                track.strokeColor = NSColor.labelColor.withAlphaComponent(0.14).cgColor
                targetArc.strokeColor = NSColor.controlAccentColor.cgColor
                arc.strokeColor = NSColor.controlAccentColor.cgColor
            }
        }

        func setArcs(level: Double, target: Double, bladeOpacity: Double) {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.6)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeInEaseOut))
            arc.strokeEnd = level
            targetArc.strokeEnd = target
            // A round line cap would draw a dot even at zero length.
            arc.opacity = level > 0 ? 1 : 0
            targetArc.opacity = target > 0 ? 0.3 : 0
            bladeHost.opacity = Float(bladeOpacity)
            CATransaction.commit()
        }

        /// Changes speed without a jump in angle.
        func setSpeed(_ rpm: Double) {
            // Slowed down: real speeds would only flicker on screen.
            let new = Float(rpm < 1 ? 0 : rpm / 6800 * 1.5)
            guard abs(new - blades.speed) > 0.02 || (new == 0 && blades.speed != 0) else { return }
            let now = CACurrentMediaTime()
            let local = blades.convertTime(now, from: nil)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            blades.timeOffset = local
            blades.beginTime = now
            blades.speed = new
            CATransaction.commit()
        }
    }
}

struct FanDial: View {
    @Environment(FanModel.self) private var model
    let fan: FanReading
    var size: CGFloat = 132
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isOn: Bool { fan.rpm >= 1 }
    private var target: Double? { model.targets.flatMap { $0.indices.contains(fan.id) ? $0[fan.id] : nil } }
    private var isActive: Bool { isOn || target != nil }
    private func level(_ rpm: Double) -> Double {
        fan.max > 0 ? (min(rpm / fan.max, 1) * 50).rounded() / 50 : 0
    }
    private var label: String {
        if isOn { return "\(Int((fan.rpm / 20).rounded() * 20).formatted()) RPM" }
        return "Off"
    }

    var body: some View {
        VStack(spacing: 10) {
            DialFace(rpm: fan.rpm, level: level(fan.rpm), target: level(target ?? 0),
                     bladeOpacity: isOn ? 0.9 : isActive ? 0.55 : 0.3, spins: !reduceMotion)
            .frame(width: size, height: size)
            Text(label)
                .font(.callout.weight(.medium)).monospacedDigit()
                .foregroundStyle(isOn ? .primary : .secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(fan.name) fan, \(isOn ? "\(Int(fan.rpm)) RPM" : "off")")
    }
}

/// CPU and GPU over the last ten minutes at most, with the live values as the legend.
struct HistoryChart: View {
    @Environment(FanModel.self) private var model
    private static let cpuColor = Color.blue, gpuColor = Color.mint

    var body: some View {
        let end = model.history.last?.id ?? Date()
        // Grows from one minute to ten, so a fresh launch does not show an empty graph.
        let span = min(max(end.timeIntervalSince(model.history.first?.id ?? end), 60), 600)
        let minutes = Int((span / 60).rounded())
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 18) {
                legend("CPU", model.cpu, Self.cpuColor)
                legend("GPU", model.gpu, Self.gpuColor)
                Spacer()
                Text(minutes == 1 ? "Last minute" : "Last \(minutes) minutes").font(.caption).foregroundStyle(.secondary)
            }
            Chart {
                ForEach(model.history) { point in
                    if let gpu = point.gpu { line(point.id, gpu, "GPU", Self.gpuColor) }
                    if let cpu = point.cpu { line(point.id, cpu, "CPU", Self.cpuColor) }
                }
            }
            .chartXScale(domain: end.addingTimeInterval(-span)...end)
            .chartYScale(domain: 30...110)
            .chartXAxis(.hidden)
            .chartYAxis {
                AxisMarks(values: [40, 70, 100]) { value in
                    AxisGridLine().foregroundStyle(.quaternary)
                    AxisValueLabel { Text("\(value.as(Int.self) ?? 0)°").foregroundStyle(.secondary) }
                }
            }
            .accessibilityLabel("CPU and GPU temperature history")
        }
    }

    private func line(_ date: Date, _ celsius: Double, _ name: String, _ color: Color) -> some ChartContent {
        LineMark(x: .value("Time", date), y: .value("Temperature", celsius), series: .value("Sensor", name))
            .foregroundStyle(color)
            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            .interpolationMethod(.monotone)
    }

    private func legend(_ name: String, _ value: Double?, _ color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(name).foregroundStyle(.secondary)
            Text(degrees(value)).fontWeight(.medium).monospacedDigit()
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }
}

struct PresetPicker: View {
    @Environment(FanModel.self) private var model
    var minimum: CGFloat = 124
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minimum), spacing: 8)], spacing: 8) {
            ForEach(model.presets) { preset in
                let isActive = model.activePreset.id == preset.id
                Button { model.select(preset) } label: {
                    Label(preset.name, systemImage: preset.symbol).lineLimit(1).frame(maxWidth: .infinity)
                }
                .glassButton(selected: isActive)
                .controlSize(.extraLarge)
                .accessibilityAddTraits(isActive ? .isSelected : [])
            }
        }
    }
}

/// Appears only when something needs the user's attention.
struct StatusBanner: View {
    @Environment(FanModel.self) private var model
    var body: some View {
        if model.isOverheated {
            banner("flame.fill", "Very hot. Fans are at maximum until the chip cools.", .red)
        } else if model.conflict {
            banner("exclamationmark.triangle.fill", "Quit Macs Fan Control to let FanGlass take over.", .orange)
        } else if model.helperState == .missing || model.helperState == .outdated {
            let isMissing = model.helperState == .missing
            banner(model.problem == nil ? "lock.fill" : "exclamationmark.triangle.fill",
                   model.problem ?? (isMissing ? "Install the helper to control your fans." : "The helper needs an update."),
                   model.problem == nil ? .secondary : .orange) {
                Button(isMissing ? "Install…" : "Update…") { model.installHelper() }
                    .buttonStyle(.glassProminent).buttonBorderShape(.capsule)
                    .disabled(model.isInstalling)
            }
        } else if let problem = model.problem {
            banner("exclamationmark.triangle.fill", problem, .orange)
        }
    }

    private func banner(_ symbol: String, _ text: String, _ color: Color,
                        @ViewBuilder action: () -> some View = { EmptyView() }) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            action()
        }
        .padding(.leading, 16).padding(.trailing, 10).padding(.vertical, 9)
        .frame(minHeight: 44)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
    }
}

struct CurveEditor: View {
    @Binding var points: [CurvePoint]
    let current: Double?
    private let temps = 30.0...105.0
    private let inset = EdgeInsets(top: 12, leading: 40, bottom: 24, trailing: 14)

    var body: some View {
        GeometryReader { geo in
            let plot = CGRect(x: inset.leading, y: inset.top,
                              width: geo.size.width - inset.leading - inset.trailing,
                              height: geo.size.height - inset.top - inset.bottom)
            ZStack(alignment: .topLeading) {
                Color.clear.contentShape(.rect)
                    .onTapGesture(count: 2) { add(at: $0, plot) }
                grid(plot)
                line(plot).stroke(.tint, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    .allowsHitTesting(false)
                if let current {
                    let x = position(CurvePoint(current, 0), plot).x
                    Path { $0.move(to: CGPoint(x: x, y: plot.minY)); $0.addLine(to: CGPoint(x: x, y: plot.maxY)) }
                        .stroke(heatColor(current), style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                        .allowsHitTesting(false)
                }
                ForEach(points) { point in
                    Circle().fill(.tint).frame(width: 14, height: 14)
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                        .frame(width: 32, height: 32).contentShape(.circle)
                        .position(position(point, plot))
                        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("curve"))
                            .onChanged { move(point.id, to: $0.location, plot) })
                        .contextMenu {
                            Button("Delete Point") { points.removeAll { $0.id == point.id } }
                                .disabled(points.count <= 2)
                        }
                        .help("\(Int(point.celsius))° → \(Int(point.speed * 100))%")
                }
            }
            .coordinateSpace(.named("curve"))
        }
    }

    private func position(_ p: CurvePoint, _ plot: CGRect) -> CGPoint {
        let span = temps.upperBound - temps.lowerBound
        let t = min(max((p.celsius - temps.lowerBound) / span, 0), 1)
        return CGPoint(x: plot.minX + t * plot.width, y: plot.maxY - p.speed * plot.height)
    }

    private func value(_ location: CGPoint, _ plot: CGRect) -> (celsius: Double, speed: Double) {
        let span = temps.upperBound - temps.lowerBound
        let x = min(max((location.x - plot.minX) / plot.width, 0), 1)
        let y = min(max((plot.maxY - location.y) / plot.height, 0), 1)
        return ((temps.lowerBound + x * span).rounded(), (y * 100).rounded() / 100)
    }

    /// Points stay in order and never drop as it gets hotter.
    private func move(_ id: UUID, to location: CGPoint, _ plot: CGRect) {
        guard let i = points.firstIndex(where: { $0.id == id }) else { return }
        let new = value(location, plot)
        let low = i > 0 ? points[i - 1] : CurvePoint(temps.lowerBound - 1, 0)
        let high = i < points.count - 1 ? points[i + 1] : CurvePoint(temps.upperBound + 1, 1)
        points[i].celsius = max(min(new.celsius, high.celsius - 1), low.celsius + 1)
        points[i].speed = max(min(new.speed, high.speed), low.speed)
    }

    private func add(at location: CGPoint, _ plot: CGRect) {
        let celsius = value(location, plot).celsius
        guard points.count < 10, !points.contains(where: { abs($0.celsius - celsius) < 2 }) else { return }
        points.append(CurvePoint(celsius, Curve.speed(points, at: celsius)))
        points.sort { $0.celsius < $1.celsius }
    }

    private func line(_ plot: CGRect) -> Path {
        Path { path in
            guard let first = points.first, let last = points.last else { return }
            path.move(to: CGPoint(x: plot.minX, y: position(first, plot).y))
            points.forEach { path.addLine(to: position($0, plot)) }
            path.addLine(to: CGPoint(x: plot.maxX, y: position(last, plot).y))
        }
    }

    private func grid(_ plot: CGRect) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach([0.0, 0.5, 1.0], id: \.self) { speed in
                let y = plot.maxY - speed * plot.height
                Path { $0.move(to: CGPoint(x: plot.minX, y: y)); $0.addLine(to: CGPoint(x: plot.maxX, y: y)) }
                    .stroke(.quaternary)
                Text(speed == 0 ? "Min" : speed == 1 ? "Max" : "50%").position(x: 18, y: y)
            }
            ForEach([40.0, 60, 80, 100], id: \.self) { celsius in
                Text("\(Int(celsius))°").position(x: position(CurvePoint(celsius, 0), plot).x, y: plot.maxY + 14)
            }
        }
        .font(.caption2).foregroundStyle(.secondary).allowsHitTesting(false)
    }
}
