import DynamicStoryCore
import SwiftUI

/// Precision 24-hour / solar sky scrubber with live continuous scrubbing,
/// atmospheric day-night rail, and proportional keyframe anchor markers.
struct TimelineScrubberView: View {
    let currentMinute: Double
    let keyframes: [KeyframeSpec]
    let activeFrameID: String?
    let hasImageForFrame: (String) -> Bool
    let driver: ScheduleDriver
    let scrubCalloutText: String
    let onScrub: (Double) -> Void

    @State private var isDragging: Bool = false
    @State private var isHovering: Bool = false

    private let thumbDiameter: CGFloat = 16
    private let trackHeight: CGFloat = 8

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                let horizontalInset = thumbDiameter / 2.0
                let usableWidth = max(1, geo.size.width - thumbDiameter)
                let fraction = max(0.0, min(1.0, currentMinute / 1440.0))
                let thumbX = horizontalInset + usableWidth * fraction
                let calloutX = min(max(thumbX, 42), max(42, geo.size.width - 42))

                ZStack(alignment: .leading) {
                    // Subtle atmospheric 24h sky rail (adaptive border for both Dark & Light appearance)
                    Capsule()
                        .fill(skyGradient)
                        .frame(height: trackHeight)
                        .overlay(
                            Capsule()
                                .strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.75)
                        )
                        .padding(.horizontal, horizontalInset)

                    // Keyframe anchor pips positioned proportionally along the 24h cycle
                    ForEach(keyframes) { kf in
                        let kfFraction = Double(kf.time.minutesSinceMidnight) / 1440.0
                        let x = horizontalInset + usableWidth * kfFraction
                        let isActive = kf.id == activeFrameID
                        let hasImage = hasImageForFrame(kf.id)

                        Circle()
                            .fill(hasImage ? Color.white : Color.clear)
                            .overlay(
                                Circle()
                                    .strokeBorder(
                                        isActive ? Color.accentColor : Color.white.opacity(0.88),
                                        lineWidth: isActive ? 2 : 1.2
                                    )
                            )
                            .frame(width: isActive ? 8 : 5.5, height: isActive ? 8 : 5.5)
                            .shadow(color: .black.opacity(0.45), radius: 2, y: 0.5)
                            .position(x: x, y: geo.size.height / 2.0)
                    }

                    // Tactile playhead knob
                    Circle()
                        .fill(Color.white)
                        .overlay(
                            Circle()
                                .strokeBorder(Color.black.opacity(0.18), lineWidth: 0.75)
                        )
                        .frame(
                            width: isDragging ? thumbDiameter + 2 : (isHovering ? thumbDiameter + 1 : thumbDiameter),
                            height: isDragging ? thumbDiameter + 2 : (isHovering ? thumbDiameter + 1 : thumbDiameter)
                        )
                        .shadow(color: .black.opacity(isDragging ? 0.35 : 0.24), radius: isDragging ? 6 : 3, y: 1.5)
                        .position(x: thumbX, y: geo.size.height / 2.0)
                        .animation(.snappy(duration: 0.14), value: isDragging)
                        .animation(.snappy(duration: 0.14), value: isHovering)

                    // Floating live scrub callout pill (QuickTime / Final Cut style, visible during drag)
                    if isDragging && !scrubCalloutText.isEmpty {
                        Text(scrubCalloutText)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .studioGlassCapsule()
                            .shadow(color: .black.opacity(0.22), radius: 6, y: 2)
                            .position(x: calloutX, y: -12)
                            .allowsHitTesting(false)
                            .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onHover { hovering in
                    isHovering = hovering
                }
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .onChanged { value in
                            if !isDragging {
                                isDragging = true
                            }
                            let rawFraction = (value.location.x - horizontalInset) / usableWidth
                            let clamped = max(0.0, min(1.0, rawFraction))
                            onScrub(min(1439.99, clamped * 1440.0))
                        }
                        .onEnded { value in
                            let dragDistance = abs(value.location.x - value.startLocation.x)
                            if dragDistance < 4.0,
                               let snapped = nearestKeyframeMinute(
                                   toX: value.location.x,
                                   horizontalInset: horizontalInset,
                                   usableWidth: usableWidth,
                                   snapRadius: 8.0
                               ) {
                                onScrub(snapped)
                            } else {
                                let rawFraction = (value.location.x - horizontalInset) / usableWidth
                                let clamped = max(0.0, min(1.0, rawFraction))
                                onScrub(min(1439.99, clamped * 1440.0))
                            }
                            isDragging = false
                        }
                )
            }
            .frame(height: 24)

            // Crisp single-line micro-scale legend (adapts to Solar vs 24h Clock, never wraps)
            HStack(spacing: 0) {
                if driver == .solar {
                    Image(systemName: "moon.stars.fill")
                    Spacer(minLength: 4)
                    Image(systemName: "sunrise.fill")
                    Spacer(minLength: 4)
                    Image(systemName: "sun.max.fill")
                    Spacer(minLength: 4)
                    Image(systemName: "sunset.fill")
                    Spacer(minLength: 4)
                    Image(systemName: "moon.stars.fill")
                } else {
                    Text("00").lineLimit(1).fixedSize()
                    Spacer(minLength: 4)
                    Text("06").lineLimit(1).fixedSize()
                    Spacer(minLength: 4)
                    Text("12").lineLimit(1).fixedSize()
                    Spacer(minLength: 4)
                    Text("18").lineLimit(1).fixedSize()
                    Spacer(minLength: 4)
                    Text("24").lineLimit(1).fixedSize()
                }
            }
            .font(.system(size: 10, weight: .medium, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.tertiary)
            .padding(.horizontal, thumbDiameter / 2.0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(driver == .solar ? "Solar timeline" : "24-hour timeline")
        .accessibilityValue(TimeOfDay(minutesSinceMidnight: min(1439, max(0, Int(currentMinute.rounded(.down))))).formatted)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                onScrub(min(1439.0, currentMinute + 30.0))
            case .decrement:
                onScrub(max(0.0, currentMinute - 30.0))
            @unknown default:
                break
            }
        }
    }

    private func nearestKeyframeMinute(
        toX x: CGFloat,
        horizontalInset: CGFloat,
        usableWidth: CGFloat,
        snapRadius: CGFloat
    ) -> Double? {
        var bestMinute: Double?
        var bestDist: CGFloat = snapRadius
        for kf in keyframes {
            let kfX = horizontalInset + usableWidth * (Double(kf.time.minutesSinceMidnight) / 1440.0)
            let dist = abs(x - kfX)
            if dist <= bestDist {
                bestDist = dist
                bestMinute = Double(kf.time.minutesSinceMidnight)
            }
        }
        return bestMinute
    }

    private var skyGradient: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: Color(red: 0.11, green: 0.14, blue: 0.28), location: 0.00), // 00:00 Midnight
                .init(color: Color(red: 0.16, green: 0.19, blue: 0.36), location: 0.18), // 04:20 Pre-dawn
                .init(color: Color(red: 0.88, green: 0.54, blue: 0.44), location: 0.27), // 06:30 Sunrise
                .init(color: Color(red: 0.42, green: 0.72, blue: 0.96), location: 0.39), // 09:20 Morning
                .init(color: Color(red: 0.28, green: 0.66, blue: 0.98), location: 0.52), // 12:30 Noon
                .init(color: Color(red: 0.48, green: 0.74, blue: 0.92), location: 0.65), // 15:35 Afternoon
                .init(color: Color(red: 0.94, green: 0.56, blue: 0.30), location: 0.76), // 18:15 Sunset
                .init(color: Color(red: 0.32, green: 0.25, blue: 0.50), location: 0.84), // 20:10 Dusk
                .init(color: Color(red: 0.11, green: 0.14, blue: 0.28), location: 0.94), // 22:30 Night
                .init(color: Color(red: 0.11, green: 0.14, blue: 0.28), location: 1.00), // 24:00 Midnight
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }
}
