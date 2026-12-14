import HonkSpineCore
import SwiftUI

struct DeskSetupPane: View {
    @ObservedObject var model: AppCoordinator
    @LocalState private var pendingDelete: PostureScene?
    private var busy: Bool { model.calibrating || model.countdownSeconds > 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if model.onboardingCompleted {
                saved
            } else {
                guide
            }
            if !model.notice.isEmpty {
                Text(model.notice).deskDetail()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12).background(GooseInk.softMint, in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(19).deskCard()
        .alert("删除工位？", isPresented: Binding(get: { pendingDelete != nil },
                                           set: { if !$0 { pendingDelete = nil } }), presenting: pendingDelete) { scene in
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) { model.deleteScene(scene.id) }
        } message: { scene in
            Text("「\(scene.name)」的坐姿基准将被删除，积分和战报会保留。")
        }
    }

    @ViewBuilder private var saved: some View {
        HStack {
            Text("我的工位").deskTitle()
            Spacer()
            Button { model.reopenOnboarding(newScene: true) } label: {
                Label("新建工位", systemImage: "plus")
            }
            .deskLink().disabled(busy)
        }
        if model.scenes.isEmpty {
            Text("先校准一次，换工位后就能直接切换。").deskDetail()
        } else {
            ForEach(model.scenes) { scene in
                let current = model.activeSceneID == scene.id
                HStack {
                    Button { model.selectScene(scene) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: current ? "checkmark.circle.fill" : "circle")
                                .font(.title3).foregroundStyle(GooseInk.green)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(scene.name).fontWeight(.bold).lineLimit(1).truncationMode(.middle)
                                Text(scene.layout.label + (current ? " · 正在使用" : "")).deskDetail()
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if model.scenes.count > 1 {
                        Button { pendingDelete = scene } label: {
                            Image(systemName: "trash").frame(width: 28, height: 28)
                        }
                        .buttonStyle(.plain).accessibilityLabel("删除工位 \(scene.name)")
                    }
                }
                .padding(11).background(current ? GooseInk.softMint : GooseInk.paper, in: RoundedRectangle(cornerRadius: 10))
                .disabled(busy)
            }
        }
        Divider()
        Text("重新校准").deskTitle()
        Text(model.deskLayout == .sideDisplay
             ? "点击后有 3 秒转向主屏。自然坐直，大鹅会更新当前视角。"
             : "请先看向镜头，自然坐直。点击后保持约 1.5 秒。")
            .deskDetail()
        if !model.cameraRunning { Text("先开启摄像头，再校准。").deskDetail() }
        if !model.scenes.isEmpty {
            Button(busy ? "正在校准…" : "校准当前坐姿    ⌥⌘C", action: model.calibrate)
                .buttonStyle(DeskButton(fill: GooseInk.mint, raised: true, expand: true, height: 40))
                .disabled(!model.cameraRunning || busy)
        }
        Button(model.scenes.isEmpty ? "开始工位校准" : "修改工位名称或屏幕布局") {
            model.reopenOnboarding(newScene: model.scenes.isEmpty)
        }
        .buttonStyle(DeskButton(fill: model.scenes.isEmpty ? GooseInk.mint : GooseInk.card, expand: true, height: 38))
        .disabled(busy)
    }

    @ViewBuilder private var guide: some View {
        HStack {
            Text("工位向导").deskTitle()
            Spacer()
            Text("第 \(model.onboardingStep) / 3 步").fontWeight(.semibold)
        }
        HStack(spacing: 6) {
            ForEach(1...3, id: \.self) { n in
                Capsule().fill(n <= model.onboardingStep ? GooseInk.green : GooseInk.ink.opacity(0.12))
                    .frame(height: 6)
            }
        }
        switch model.onboardingStep {
        case 1:
            Text("你平时看哪块屏幕？").font(.system(size: 22, weight: .heavy))
            Text("让脸和双肩都入镜，再用平时的坐姿校准。画面只在本机处理。").deskDetail()
            layoutButton(.facingCamera, "macbook", "正对摄像头", "镜头在常用屏幕正上方，校准一次就好。")
            layoutButton(.sideDisplay, "display.2", "外接大屏或双屏", "工作时经常侧脸，需要分别看向镜头和主屏。")
            Text("坐直 1 分钟解锁首个称号，连续 5 分钟大鹅就能戴上墨镜。").deskDetail()
        case 2:
            ReminderOptions(model: model)
            Divider()
            DetectionPreferences(model: model)
            Text("想安静地办公？选「仅耳机」或「静音」。预览始终静音，不用开摄像头。").deskDetail()
        default:
            Text("记住你坐直的样子").font(.system(size: 22, weight: .heavy))
            if !model.cameraRunning { Text("请先在左侧开启摄像头。").deskDetail() }
            sampleStep(.front, "正对镜头坐直", "保持自然坐姿约 1.5 秒。", model.draftFrontBaseline != nil)
            if model.setupLayout == .sideDisplay {
                sampleStep(.work, "转向常用屏幕", "点采集后有 3 秒转身，保持坐直。", model.draftWorkBaseline != nil)
            }
            Text("工位名称").fontWeight(.bold)
            TextField("比如家里书桌", text: $model.draftSceneName)
                .textFieldStyle(.roundedBorder).controlSize(.large)
        }
        Divider()
        HStack(spacing: 14) {
            if model.onboardingStep > 1 {
                Button("上一步") { model.onboardingStep -= 1 }.deskLink()
            }
            Button(model.scenes.isEmpty ? "稍后设置" : "取消") { model.skipOnboarding() }.deskLink()
            Spacer(minLength: 0)
            if model.onboardingStep == 3 {
                Button("保存工位") {
                    model.saveDraftSceneAndComplete()
                    if model.onboardingCompleted { model.page = .today }
                }
                .disabled(model.draftFrontBaseline == nil ||
                          (model.setupLayout == .sideDisplay && model.draftWorkBaseline == nil))
            } else {
                Button("下一步 →") { model.onboardingStep += 1 }
            }
        }
        .buttonStyle(DeskButton(fill: GooseInk.mint, raised: true, height: 38)).disabled(busy)
    }

    private func layoutButton(_ layout: DeskLayout, _ icon: String, _ title: String, _ detail: String) -> some View {
        let selected = model.setupLayout == layout
        return Button { model.chooseLayout(layout) } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.title2).frame(width: 30)
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.system(size: 14, weight: .bold))
                    Text(detail).deskDetail()
                }
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(GooseInk.green).font(.title3)
            }
            .padding(15)
            .background(selected ? GooseInk.softMint : GooseInk.card, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? GooseInk.green : GooseInk.ink.opacity(0.25), lineWidth: 1.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func sampleStep(_ target: CalibrationTarget, _ title: String, _ detail: String, _ done: Bool) -> some View {
        HStack(spacing: 9) {
            Image(systemName: done ? "checkmark.circle.fill" : (target == .front ? "1.circle" : "2.circle"))
                .font(.title2).foregroundStyle(GooseInk.green)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).fontWeight(.bold)
                Text(detail).deskDetail()
            }
            Spacer(minLength: 0)
            Button(busy && target == model.calibratingTarget ? "采集中" : done ? "重测" : "采集") {
                if target == .front { model.calibrateFrontStep() } else { model.calibrateWorkStep() }
            }
            .buttonStyle(DeskButton(fill: done ? GooseInk.card : GooseInk.mint))
            .disabled(!model.cameraRunning || busy || (target == .work && model.draftFrontBaseline == nil))
        }
        .padding(.vertical, 5)
    }
}
