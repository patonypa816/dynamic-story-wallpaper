import DynamicStoryCore
import SwiftUI

struct ReviewStudioView: View {
    @Bindable var store: WorkspaceStore

    private var activeFrame: KeyframeSpec? {
        guard let recipe = store.recipe else { return nil }
        if let selected = store.selectedFrameID,
           let match = recipe.keyframes.first(where: { $0.id == selected }) {
            return match
        }
        return store.activeKeyframeAtCurrentTime ?? recipe.keyframes.first
    }

    var body: some View {
        if let recipe = store.recipe {
            HSplitView {
                // Center: 16:9 Canvas + Safe Area Overlay + 24h Scrubber
                VStack(spacing: 14) {
                    // Top review controls
                    HStack {
                        Toggle("macOS Safe Area & 16:10 Guides", isOn: $store.showSafeAreaOverlay)
                        Spacer()
                        Button("Run Alignment QA") {
                            store.runQA(autoAlign: false)
                        }
                        .disabled(store.isBusy)

                        if recipe.mode == .lighting {
                            Button("QA + Auto-Align") {
                                store.runQA(autoAlign: true)
                            }
                            .disabled(store.isBusy)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)

                    // Canvas viewport
                    ZStack {
                        RoundedRectangle(cornerRadius: 10)
                            .fill(Color.black.opacity(0.88))

                        if let frame = activeFrame, let nsImg = store.frameImages[frame.id] {
                            Image(nsImage: nsImg)
                                .resizable()
                                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                                .overlay {
                                    if store.showSafeAreaOverlay {
                                        SafeAreaOverlayView()
                                    }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        } else {
                            VStack(spacing: 10) {
                                Image(systemName: "photo.on.rectangle.angled")
                                    .font(.system(size: 40))
                                    .foregroundStyle(.secondary)
                                Text("No image rendered for '\(activeFrame?.id ?? "-")' yet")
                                    .foregroundStyle(.secondary)
                                HStack {
                                    if let id = activeFrame?.id {
                                        Button("Generate Frame") {
                                            store.generateFrames(targetFrameID: id)
                                        }
                                        Button("Import Local Image...") {
                                            store.importFrameImage(for: id)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .padding(.horizontal, 16)

                    // 24-hour Timeline Scrubber
                    VStack(spacing: 8) {
                        HStack {
                            Button {
                                store.toggleTimelinePlayback()
                            } label: {
                                Image(systemName: store.isPlayingTimeline ? "pause.fill" : "play.fill")
                                    .frame(width: 24)
                            }
                            .buttonStyle(.borderedProminent)

                            let tod = TimeOfDay(minutesSinceMidnight: Int(store.currentMinute.rounded()))
                            Text(tod.formatted)
                                .font(.system(.title2, design: .monospaced).bold())
                                .frame(width: 78, alignment: .leading)

                            Slider(value: $store.currentMinute, in: 0...1439) { _ in
                                if let active = store.activeKeyframeAtCurrentTime {
                                    store.selectedFrameID = active.id
                                }
                            }
                        }

                        // Keyframe pills along the strip
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(recipe.keyframes.sorted(by: { $0.time < $1.time })) { kf in
                                    let isSelected = (activeFrame?.id == kf.id)
                                    let qaStatus = store.qaReport?.frames.first(where: { $0.frameID == kf.id })?.status
                                    Button {
                                        store.stopTimelinePlayback()
                                        store.selectedFrameID = kf.id
                                        store.currentMinute = Double(kf.time.minutesSinceMidnight)
                                    } label: {
                                        HStack(spacing: 5) {
                                            Circle()
                                                .fill(statusColor(qaStatus, hasImage: store.frameImages[kf.id] != nil))
                                                .frame(width: 8, height: 8)
                                            Text("\(kf.time.formatted) \(kf.id)")
                                                .font(.system(.caption, design: .monospaced))
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(
                                            isSelected ? Color.accentColor.opacity(0.22) : Color.secondary.opacity(0.12),
                                            in: Capsule()
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(14)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
                    .padding([.horizontal, .bottom], 16)
                }
                .frame(minWidth: 560)

                // Right Inspector: QA Diagnostics, Single-Frame Rework & History
                if let frame = activeFrame,
                   let frameIdx = recipe.keyframes.firstIndex(where: { $0.id == frame.id }) {
                    Form {
                        Section("Selected Frame: \(frame.id) (\(frame.time.formatted))") {
                            if let qa = store.qaReport?.frames.first(where: { $0.frameID == frame.id }) {
                                LabeledContent("QA Status") {
                                    Text(qa.status.rawValue)
                                        .font(.caption.bold())
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 2)
                                        .background(statusColor(qa.status, hasImage: true).opacity(0.2), in: Capsule())
                                }
                                Text(qa.message)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            Picker("Reference Strategy", selection: Binding(
                                get: { store.recipe?.keyframes[frameIdx].reference ?? .anchor },
                                set: { store.recipe?.keyframes[frameIdx].reference = $0 }
                            )) {
                                Text("Anchor Only").tag(ReferenceStrategy.anchor)
                                Text("Anchor + Previous").tag(ReferenceStrategy.anchorAndPrevious)
                            }

                            TextField("Prompt Override (Optional)", text: Binding(
                                get: { store.recipe?.keyframes[frameIdx].promptOverride ?? "" },
                                set: { store.recipe?.keyframes[frameIdx].promptOverride = $0.isEmpty ? nil : $0 }
                            ), axis: .vertical)
                            .lineLimit(3...6)

                            HStack {
                                Button("Regenerate Frame") {
                                    store.generateFrames(targetFrameID: frame.id)
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(store.isBusy)

                                Button("Replace with File...") {
                                    store.importFrameImage(for: frame.id)
                                }
                            }
                        }

                        Section("Rework History (`history/\(frame.id)/`)") {
                            let versions = store.historyByFrame[frame.id] ?? []
                            if versions.isEmpty {
                                Text("No archived versions yet. Overwriting or regenerating a frame automatically archives the previous version here.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                ForEach(versions) { version in
                                    HStack {
                                        if let thumb = NSImage(contentsOf: version.url) {
                                            Image(nsImage: thumb)
                                                .resizable()
                                                .aspectRatio(16.0 / 9.0, contentMode: .fill)
                                                .frame(width: 64, height: 36)
                                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                        }
                                        VStack(alignment: .leading) {
                                            Text(version.filename)
                                                .font(.system(.caption, design: .monospaced))
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                        Button("Restore") {
                                            store.restoreHistoryVersion(version, for: frame.id)
                                        }
                                        .controlSize(.small)
                                    }
                                }
                            }
                        }
                    }
                    .formStyle(.grouped)
                    .frame(minWidth: 300, idealWidth: 330, maxWidth: 380)
                }
            }
        }
    }

    private func statusColor(_ status: QAStatus?, hasImage: Bool) -> Color {
        switch status {
        case .passed: return .green
        case .autoAligned, .needsAutoAlign: return .orange
        case .rejected, .missing: return .red
        case nil: return hasImage ? .blue : .gray
        }
    }
}

/// Native SwiftUI overlay replicating macOS menu bar / notch, Dock, desktop icons, and 16:10 crop margins.
struct SafeAreaOverlayView: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let menuH = h * 0.038
            let notchW = w * 0.13
            let notchH = h * 0.045
            let dockH = h * 0.11
            let iconW = w * 0.08
            let cropInset = w * 0.05

            ZStack(alignment: .topLeading) {
                // Top Menu Bar
                Rectangle()
                    .fill(Color.red.opacity(0.22))
                    .frame(width: w, height: menuH)

                // Centered MacBook Notch
                Rectangle()
                    .fill(Color.red.opacity(0.42))
                    .frame(width: notchW, height: notchH)
                    .offset(x: (w - notchW) / 2.0, y: 0)

                // Bottom Dock
                Rectangle()
                    .fill(Color.orange.opacity(0.22))
                    .frame(width: w, height: dockH)
                    .offset(x: 0, y: h - dockH)

                // Right Desktop Icons Zone
                Rectangle()
                    .fill(Color.cyan.opacity(0.14))
                    .frame(width: iconW, height: max(0, h - menuH - dockH))
                    .offset(x: w - iconW, y: menuH)

                // 16:10 MacBook Built-in Display Crop Guides
                Rectangle()
                    .stroke(Color.green.opacity(0.85), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    .frame(width: max(0, w - cropInset * 2), height: h)
                    .offset(x: cropInset, y: 0)

                // Core Subject Safe Area Box
                Rectangle()
                    .stroke(Color.white.opacity(0.65), lineWidth: 1)
                    .frame(width: max(0, w - cropInset - max(cropInset, iconW)), height: max(0, h - menuH - dockH))
                    .offset(x: cropInset, y: menuH)
            }
        }
        .allowsHitTesting(false)
    }
}
