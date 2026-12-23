import SwiftUI

@main
struct ExpansionPlaygroundApp: App {
    var body: some Scene {
        WindowGroup { PlaygroundHost().ignoresSafeArea() }
    }
}

private struct PlaygroundHost: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> PlaygroundController { PlaygroundController() }
    func updateUIViewController(_ controller: PlaygroundController, context: Context) {}
    static func dismantleUIViewController(_ controller: PlaygroundController, coordinator: ()) {
        controller.resetPresentation()
    }
}

struct CourseDetail: View {
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("课程详情").font(.headline)
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark").font(.headline)
                        .frame(width: 44, height: 44).background(.quaternary, in: Circle())
                }
                .accessibilityLabel("关闭")
            }.padding(.horizontal, 20).padding(.vertical, 12)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                        .font(.system(size: 42)).foregroundStyle(.indigo)
                    Text("机器学习").font(.largeTitle.bold())
                    Text("第 1–16 周 · 每周二").foregroundStyle(.secondary)
                    Divider()
                    Label("14:00 – 15:40    第 5–6 节", systemImage: "clock")
                    Label("明理楼 302", systemImage: "mappin.and.ellipse")
                    Label("陈老师", systemImage: "person")
                    Divider()
                    Text("课堂笔记").font(.headline)
                    Text("本周讨论分类模型的评价方法。请提前准备实验数据和上周的笔记。")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: 540, alignment: .leading)
                .frame(maxWidth: .infinity).padding(24)
            }
        }
        .tint(.primary)
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
    }
}

#Preview { PlaygroundHost().ignoresSafeArea() }
