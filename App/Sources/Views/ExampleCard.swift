import AppKit
import SwiftUI

struct ExampleCard: View {
    let example: ExampleProject
    let language: AppLanguage
    let open: () -> Void

    @State private var cover: NSImage?
    @State private var night: NSImage?
    @State private var hovered = false

    private var title: String {
        example == .cat ? language.t("橘猫窗边的一天", "A Day on the Windowsill") : language.t("五行晨昼暮夜", "Five Elements")
    }

    private var detail: String {
        example == .cat
            ? language.t("连环画 · 8 幕 · 按时间切换", "Story · 8 scenes on a clock schedule")
            : language.t("光影渐变 · 4 幕补至 24 帧 · 随日出日落", "Lighting · 4 scenes to 24 frames · Solar")
    }

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                Rectangle()
                    .fill(.secondary.opacity(0.08))
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .overlay {
                        if let cover {
                            Image(nsImage: cover).resizable().scaledToFill()
                        }
                        if let night {
                            Image(nsImage: night).resizable().scaledToFill()
                                .mask {
                                    GeometryReader { geo in
                                        Path { path in
                                            let w = geo.size.width, h = geo.size.height
                                            path.move(to: CGPoint(x: w * 0.59, y: 0))
                                            path.addLine(to: CGPoint(x: w, y: 0))
                                            path.addLine(to: CGPoint(x: w, y: h))
                                            path.addLine(to: CGPoint(x: w * 0.41, y: h))
                                            path.closeSubpath()
                                        }
                                    }
                                }
                        }
                    }
                    .clipped()
                    .accessibilityHidden(true)

                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(title).font(.title3.weight(.semibold))
                        Text(detail).font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: hovered ? "arrow.right.circle.fill" : "arrow.right.circle")
                        .font(.title2).foregroundStyle(.tint)
                }
                .padding(.horizontal, 18).padding(.vertical, 16)
            }
            .background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(hovered ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: hovered ? 2 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(language.t("打开示例", "Open example") + " " + title + ", " + detail)
        .help(language.t("在本机新建可编辑副本", "Create a new editable copy on this Mac"))
        .onHover { hovered = $0 }
        .onAppear {
            cover = example.preview()
            if example == .elements { night = example.preview(night: true) }
        }
    }
}
