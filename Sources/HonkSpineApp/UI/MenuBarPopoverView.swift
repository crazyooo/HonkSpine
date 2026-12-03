import SwiftUI
import HonkSpineCore

struct MenuBarPopoverView: View {
    @ObservedObject var model: AppCoordinator
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("大鹅督察").font(.title2.bold())
                Spacer()
                Text(model.state.rawValue).foregroundStyle(.secondary)
            }
            if let s = model.snapshot {
                HStack {
                    Text("Lv.\(s.level)").font(.title.bold())
                    Spacer()
                    VStack(alignment: .trailing) {
                        Text("今日 \(s.todayXP) XP · 累计 \(s.totalXP) XP")
                        Text(s.deltaVsYesterdayAtSameTime.map { String(format: "较昨日同时段 %+d XP", $0) } ?? "首日建档中")
                            .foregroundStyle(.secondary)
                    }
                }
                Text("连续 \(Int(s.streak) / 60)分\(Int(s.streak) % 60)秒 · 今日最长 \(s.longestStreak)秒 · 暴击 \(s.critiques)次")
                    .font(.caption).monospacedDigit()
            }
            Divider()
            Button(model.calibrating ? "正在校准…" : "坐直并校准　⌥⌘C", action: model.calibrate).disabled(model.calibrating)
            HStack {
                Button(model.truceUntil == nil ? "休战 30m　⌥⌘P" : "结束休战　⌥⌘P", action: model.toggleTruce)
                Button(model.closed ? "睁眼　⌥⌘E" : "闭眼　⌥⌘E", action: model.toggleEyes)
            }
            if model.state == .batteryPaused { Button("本次电池供电继续使用", action: model.resumeBattery) }
            if model.state == .cameraUnavailable { Button("重试摄像头", action: model.retry) }
            if !model.notice.isEmpty { Text(model.notice).font(.caption) }
            if !model.storageNotice.isEmpty { Text(model.storageNotice).font(.caption).foregroundStyle(.orange) }
            Divider()
            Picker("灵敏度", selection: $model.sensitivity) {
                ForEach(Sensitivity.allCases, id: \.self) { Text($0.label).tag($0) }
            }.pickerStyle(.segmented)
            Picker("提醒声音", selection: $model.audioPolicy) {
                ForEach(AudioPolicy.allCases, id: \.self) { Text($0.label).tag($0) }
            }.pickerStyle(.segmented)
            Toggle("拔电自动休眠", isOn: $model.batterySleep)
            HStack {
                Button("模拟一次暴击", action: model.simulate)
                Button("打开语音包目录", action: model.openPacks)
            }
            DisclosureGroup("实时调试面板", isExpanded: $model.debugExpanded) {
                let g = model.geometry
                VStack(alignment: .leading, spacing: 3) {
                    Text("slouch \(fmt(g?.slouch))   zoom \(fmt(g?.zoom))")
                    Text("roll \(fmt(g?.roll))°   yaw \(fmt(g?.yaw))°")
                    Text("luma \(fmt(model.luma))   ipdStd \(fmt(g?.ipdStd))")
                    Text("idleSec \(Int(model.idle))   state \(model.state.rawValue)")
                    if g?.ipdUnstable == true { Text("眼距波动，已切换到脸框判定") }
                }.font(.system(.caption, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            Button("退出大鹅督察") { NSApp.terminate(nil) }.buttonStyle(.link)
        }.padding(18).frame(width: 340)
    }
    private func fmt(_ value: Double?) -> String { value.map { String(format: "%.2f", $0) } ?? "—" }
}
