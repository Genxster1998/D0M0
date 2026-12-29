//
//  DeviceRadar.swift
//  Domo
//
//  Ripples that go out from this Mac, and the devices they come across.
//

import SwiftUI

/// Whether things may move by themselves.
struct CalmReader<Content: View>: View {
    @AppStorage(MotionPreference.key) private var reducesInDomo = false
    @Environment(\.accessibilityReduceMotion) private var reducesOnMac
    @ViewBuilder let content: (Bool) -> Content

    var body: some View { content(reducesInDomo || reducesOnMac) }
}

/// The Mac's own spinner with its spokes, and the seconds that are left in the
/// middle. The spokes that time has passed stay lit.
struct ScanSpokes: View {
    let scan: DeviceScan
    var size: CGFloat = 30
    private static let count = 12

    private func strength(of spoke: Int, at time: Date, isCalm: Bool) -> Double {
        let isPassed = Double(spoke) < scan.progress(at: time) * Double(Self.count)
        let rest = isPassed ? 0.5 : 0.16
        guard !isCalm else { return isPassed ? 0.9 : rest }
        // Once around in a second, with a tail behind it.
        let head = Int(time.timeIntervalSinceReferenceDate * Double(Self.count)) % Self.count
        let behind = (head - spoke + Self.count) % Self.count
        return max(rest, 1 - Double(behind) * 0.17)
    }

    var body: some View {
        CalmReader { isCalm in
            TimelineView(.animation(minimumInterval: isCalm ? 1 : 1 / Double(Self.count), paused: !scan.isRunning)) { time in
                ZStack {
                    ForEach(0..<Self.count, id: \.self) { spoke in
                        Capsule()
                            .fill(.primary)
                            .frame(width: size * 0.085, height: size * 0.2)
                            .offset(y: -size * 0.4)
                            .rotationEffect(.degrees(Double(spoke) / Double(Self.count) * 360))
                            .opacity(strength(of: spoke, at: time.date, isCalm: isCalm))
                    }
                    Text("\(scan.seconds(at: time.date))")
                        .font(.system(size: size * 0.36, weight: .semibold))
                        .monospacedDigit()
                }
                .frame(width: size, height: size)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Looking for devices")
    }
}

struct DeviceRadar: View {
    let scan: DeviceScan
    /// In the order they were found.
    let devices: [DeviceViewModel]
    let choose: (DeviceViewModel) -> Void

    /// Where they appear, from the middle to an edge. None is on the way of
    /// the title, the countdown or another one.
    private static let places: [CGPoint] = [
        CGPoint(x: 0.56, y: 0.34), CGPoint(x: -0.58, y: 0.02), CGPoint(x: 0.42, y: -0.60),
        CGPoint(x: -0.32, y: 0.66), CGPoint(x: 0.88, y: -0.12), CGPoint(x: -0.90, y: 0.52),
    ]
    static var mostShown: Int { places.count }

    private var chosen: DeviceViewModel? { devices.first(where: \.isAwaitingPairing) }

    var body: some View {
        GeometryReader { space in
            let middle = CGPoint(x: space.size.width / 2, y: space.size.height / 2)
            let reach = CGSize(width: middle.x - 44, height: middle.y - 34)
            ZStack {
                Ripples(isMoving: scan.isRunning)
                    // The buttons are below.
                    .mask { LinearGradient(stops: [.init(color: .black, location: 0.72), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
                ThisMac(isLooking: scan.isRunning, gaze: devices.indices.last.map { Self.places[min($0, Self.places.count - 1)] })
                    .position(middle)
                ForEach(Array(devices.prefix(Self.places.count).enumerated()), id: \.element.id) { index, device in
                    let place = Self.places[index]
                    DevicePebble(device: device, index: index, scan: scan, isFaded: chosen.map { $0 !== device } ?? false) { choose(device) }
                        .transition(.scale(scale: 0.2).combined(with: .opacity))
                        .position(x: middle.x + place.x * reach.width, y: middle.y + place.y * reach.height)
                }
            }
        }
        .animation(.spring(duration: 0.5, bounce: 0.35), value: devices.map(\.id))
        .animation(.easeInOut(duration: 0.25), value: chosen?.id)
    }
}

private struct Ripples: View {
    let isMoving: Bool
    private static let count = 4, period = 3.6

    var body: some View {
        CalmReader { isCalm in
            TimelineView(.animation(minimumInterval: 1.0 / 40, paused: !isMoving || isCalm)) { time in
                let now = time.date.timeIntervalSinceReferenceDate
                Canvas { canvas, size in
                    let middle = CGPoint(x: size.width / 2, y: size.height / 2), start = 30.0, end = size.width / 2
                    func ring(_ share: Double, _ strength: Double) {
                        let radius = start + (end - start) * share
                        let path = Path(ellipseIn: CGRect(x: middle.x - radius, y: middle.y - radius, width: radius * 2, height: radius * 2))
                        canvas.fill(path, with: .color(.primary.opacity(strength * 0.07)))
                        canvas.stroke(path, with: .color(.primary.opacity(strength * 0.55)), lineWidth: 1.2)
                    }
                    if isMoving, !isCalm {
                        for index in 0..<Self.count {
                            let share = (now / Self.period + Double(index) / Double(Self.count)).truncatingRemainder(dividingBy: 1)
                            // Quick at first, like on water, and gone before the edge.
                            let eased = 1 - pow(1 - share, 1.7)
                            ring(eased, pow(1 - share, 1.6) * min(share * 8, 1))
                        }
                    } else {
                        for index in 1...3 { ring(Double(index) / 3.4, 0.34 - Double(index) * 0.08) }
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct ThisMac: View {
    let isLooking: Bool
    /// Where the newest device is.
    let gaze: CGPoint?

    var body: some View {
        Image(systemName: "laptopcomputer")
            .font(.system(size: 24, weight: .light))
            .foregroundStyle(AnyShapeStyle.mark)
            .symbolEffect(.pulse, isActive: isLooking)
            .frame(width: 64, height: 64)
            .pebble(Pebble(kind: .cookie))
            // The mascot sits on top and keeps watch.
            .background(alignment: .top) {
                LivingMascot(mood: .searching, width: 34, gaze: gaze)
                    .offset(y: -23)
            }
            .accessibilityLabel("This Mac")
    }
}

private struct DevicePebble: View {
    let device: DeviceViewModel
    let index: Int
    let scan: DeviceScan
    let isFaded: Bool
    let action: () -> Void
    @State private var isHovered = false

    private func shape(at time: Date, isCalm: Bool) -> Pebble {
        var shape = Pebble.ofDevice(index, after: isCalm ? 0 : scan.progress(at: time) * scan.length)
        if device.isAwaitingPairing, !isCalm {
            // Sways, as the tip of a teardrop would run into the name below.
            shape.turn = sin(time.timeIntervalSinceReferenceDate * 3) * 14
        }
        return shape
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                CalmReader { isCalm in
                    // It turns while the device is asked, and the symbol stays upright.
                    TimelineView(.animation(minimumInterval: 1.0 / 40, paused: !(scan.isRunning || device.isAwaitingPairing) || isCalm)) { time in
                        Image(systemName: device.deviceType.systemImageName)
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(AnyShapeStyle.mark)
                            .frame(width: 52, height: 52)
                            .pebble(shape(at: time.date, isCalm: isCalm))
                    }
                }
                .scaleEffect(isHovered && !isFaded || device.isAwaitingPairing ? 1.1 : 1)
                Text(device.name)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                    .frame(maxWidth: 104)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .opacity(isFaded ? 0.3 : 1)
        // Not disabled, which would gray out the one that everything is about.
        .allowsHitTesting(!isFaded && !device.isAwaitingPairing)
        .onHover { isHovered = $0 }
        .animation(.spring(duration: 0.25, bounce: 0.4), value: isHovered)
        .help("Pair with \(device.name)")
        .accessibilityLabel("Pair with \(device.name)")
    }
}
