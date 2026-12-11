import DynamicStoryCore
import SwiftUI

/// Visual side-by-side thumbnail cards for macOS Light/Dark static appearance & Finder file cover.
/// Switching either cover immediately updates its preview thumbnail so the user sees the exact effect.
struct StaticCoversPreviewGrid: View {
    @Bindable var store: WorkspaceStore
    /// Optional callback when user taps a cover thumbnail to jump the main stage to that moment.
    var onPreviewFrame: ((KeyframeSpec) -> Void)? = nil

    private var sortedFrames: [KeyframeSpec] {
        store.sortedKeyframes
    }

    private func closestKeyframe(to target: TimeOfDay) -> KeyframeSpec? {
        sortedFrames.min(by: { a, b in
            let da = min(
                abs(a.time.minutesSinceMidnight - target.minutesSinceMidnight),
                1440 - abs(a.time.minutesSinceMidnight - target.minutesSinceMidnight)
            )
            let db = min(
                abs(b.time.minutesSinceMidnight - target.minutesSinceMidnight),
                1440 - abs(b.time.minutesSinceMidnight - target.minutesSinceMidnight)
            )
            return da < db
        })
    }

    var body: some View {
        if let recipe = store.recipe, !sortedFrames.isEmpty {
            let lightFrame = closestKeyframe(to: recipe.schedule.lightAppearanceFrame) ?? sortedFrames[0]
            let darkFrame = closestKeyframe(to: recipe.schedule.darkAppearanceFrame) ?? sortedFrames[sortedFrames.count - 1]
            let driver = recipe.schedule.effectiveDriver

            HStack(spacing: 10) {
                coverCard(
                    title: store.t("浅色 / 文件封面", "Light & Finder"),
                    icon: "sun.max.fill",
                    iconColor: .orange,
                    selectedFrame: lightFrame,
                    driver: driver
                ) { chosen in
                    guard store.recipe?.schedule.lightAppearanceFrame != chosen.time else { return }
                    store.recipe?.schedule.lightAppearanceFrame = chosen.time
                    store.markRecipeDirty()
                }

                coverCard(
                    title: store.t("深色静态外观", "Dark Still"),
                    icon: "moon.fill",
                    iconColor: .indigo,
                    selectedFrame: darkFrame,
                    driver: driver
                ) { chosen in
                    guard store.recipe?.schedule.darkAppearanceFrame != chosen.time else { return }
                    store.recipe?.schedule.darkAppearanceFrame = chosen.time
                    store.markRecipeDirty()
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func coverCard(
        title: String,
        icon: String,
        iconColor: Color,
        selectedFrame: KeyframeSpec,
        driver: ScheduleDriver,
        onSelect: @escaping (KeyframeSpec) -> Void
    ) -> some View {
        let selectedIndex = (sortedFrames.firstIndex(where: { $0.id == selectedFrame.id }) ?? 0) + 1

        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(iconColor)
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            // Live 16:9 thumbnail preview (click to inspect on the main stage)
            Button {
                onPreviewFrame?(selectedFrame)
            } label: {
                ZStack {
                    if let thumb = store.frameThumbnails[selectedFrame.id] ?? store.frameImages[selectedFrame.id] {
                        Image(nsImage: thumb)
                            .resizable()
                            .aspectRatio(16.0 / 9.0, contentMode: .fill)
                            .clipped()
                    } else {
                        Rectangle()
                            .fill(.quaternary.opacity(0.6))
                            .overlay {
                                Image(systemName: "photo")
                                    .foregroundStyle(.secondary)
                            }
                    }
                }
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(iconColor.opacity(0.35), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .help(store.t("点击在主画布查看这张封面", "Click to view this cover on the main canvas"))

            // Compact inline frame switcher menu
            Menu {
                ForEach(Array(sortedFrames.enumerated()), id: \.element.id) { idx, kf in
                    Button {
                        onSelect(kf)
                    } label: {
                        let label = frameLabel(index: idx + 1, frame: kf, driver: driver)
                        if kf.id == selectedFrame.id {
                            Label(label, systemImage: "checkmark")
                        } else {
                            Text(label)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(frameLabel(index: selectedIndex, frame: selectedFrame, driver: driver))
                        .font(.caption.weight(.medium))
                        .monospacedDigit()
                        .lineLimit(1)
                    Spacer(minLength: 2)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(8)
        .background(.quaternary.opacity(0.28), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .frame(maxWidth: .infinity)
    }

    private func frameLabel(index: Int, frame: KeyframeSpec, driver: ScheduleDriver) -> String {
        if driver == .solar {
            return "\(store.solarPhaseLabel(frame.effectiveSolarPhase)) · \(frame.time.formatted)"
        }
        return "#\(index) · \(frame.time.formatted)"
    }
}
