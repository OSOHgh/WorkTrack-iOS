import SwiftUI
import SwiftData
import Combine
import UIKit

enum FocusTimerMode: String, CaseIterable, Identifiable {
    case pomodoro
    case countdown
    case countup

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .pomodoro: return "番茄钟"
        case .countdown: return "倒计时"
        case .countup: return "正计时"
        }
    }
}

enum FocusTimerVisualStyle: String, CaseIterable, Identifiable {
    case ring
    case flip

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .ring: return "极简圆环"
        case .flip: return "翻页时钟"
        }
    }
}

struct FocusTimerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var notificationManager: NotificationManager

    @Bindable var task: WorkTask
    var onOpenOutcomeSheet: (() -> Void)? = nil

    @State private var selectedMode: FocusTimerMode = .pomodoro
    @State private var visualStyle: FocusTimerVisualStyle = .ring
    @State private var targetMinutes: Int = 25
    @State private var elapsedSeconds: Int = 0
    @State private var isRunning: Bool = false
    @State private var didCompleteAndLog: Bool = false
    @State private var loggedMinutesSummary: Int = 0

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private let presetMinutesOptions: [Int] = [15, 25, 45, 60]

    private var targetTotalSeconds: Int {
        max(60, targetMinutes * 60)
    }

    private var displayedSeconds: Int {
        switch selectedMode {
        case .pomodoro, .countdown:
            return max(0, targetTotalSeconds - elapsedSeconds)
        case .countup:
            return elapsedSeconds
        }
    }

    private var progressFraction: Double {
        guard selectedMode != .countup else {
            return Double(elapsedSeconds % 60) / 60.0
        }
        return min(1.0, Double(elapsedSeconds) / Double(targetTotalSeconds))
    }

    private var formattedTimeTuple: (minutes: String, seconds: String) {
        let m = displayedSeconds / 60
        let s = displayedSeconds % 60
        return (String(format: "%02d", m), String(format: "%02d", s))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                MinimalPaperBackground()

                VStack(spacing: 22) {
                    // Task Header
                    VStack(spacing: 6) {
                        TagColorBadge(categoryTag: task.categoryTag, tagColor: task.tagColor)
                        Text(task.title)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                    }
                    .padding(.top, 8)

                    if didCompleteAndLog {
                        completedSummaryView
                    } else {
                        // Mode Picker
                        Picker("计时模式", selection: $selectedMode) {
                            ForEach(FocusTimerMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .disabled(isRunning)
                        .onChange(of: selectedMode) { _, newMode in
                            if !isRunning {
                                elapsedSeconds = 0
                                if newMode == .pomodoro {
                                    targetMinutes = 25
                                }
                            }
                        }

                        // Duration Presets (countdown / pomodoro)
                        if selectedMode == .countdown && !isRunning {
                            HStack(spacing: 10) {
                                ForEach(presetMinutesOptions, id: \.self) { mins in
                                    Button {
                                        targetMinutes = mins
                                        elapsedSeconds = 0
                                    } label: {
                                        Text("\(mins) 分钟")
                                            .font(.caption.weight(.semibold))
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 6)
                                            .foregroundStyle(targetMinutes == mins ? .white : task.tagColor.swiftUIColor)
                                            .background(
                                                Capsule(style: .continuous)
                                                    .fill(
                                                        targetMinutes == mins
                                                            ? AnyShapeStyle(task.tagColor.gradient)
                                                            : AnyShapeStyle(task.tagColor.swiftUIColor.opacity(0.12))
                                                    )
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        Spacer(minLength: 8)

                        // Timer Visual Face
                        if visualStyle == .ring {
                            ringClockFace
                        } else {
                            flipClockFace
                        }

                        Spacer(minLength: 8)

                        // Style Toggle
                        Picker("时钟样式", selection: $visualStyle) {
                            ForEach(FocusTimerVisualStyle.allCases) { style in
                                Text(style.displayName).tag(style)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 220)

                        // Primary Controls
                        HStack(spacing: 14) {
                            Button {
                                if isRunning {
                                    isRunning = false
                                } else {
                                    isRunning = true
                                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                }
                            } label: {
                                Label(
                                    isRunning ? "暂停" : (elapsedSeconds > 0 ? "继续" : "开始专注"),
                                    systemImage: isRunning ? "pause.fill" : "play.fill"
                                )
                                .font(.subheadline.weight(.bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .foregroundStyle(.white)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(task.tagColor.gradient)
                                )
                            }
                            .buttonStyle(.plain)

                            if elapsedSeconds > 0 {
                                Button {
                                    finishAndRecordLog()
                                } label: {
                                    Label("完成记录", systemImage: "checkmark.circle.fill")
                                        .font(.subheadline.weight(.bold))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 14)
                                        .foregroundStyle(TaskTagColor.emerald.swiftUIColor)
                                        .background(
                                            Capsule(style: .continuous)
                                                .fill(TaskTagColor.emerald.swiftUIColor.opacity(0.14))
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        if elapsedSeconds > 0 && !isRunning {
                            Button("重置计时") {
                                elapsedSeconds = 0
                            }
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
            .navigationTitle("专注计时")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") {
                        dismiss()
                    }
                }
            }
            .onReceive(timer) { _ in
                guard isRunning else { return }
                elapsedSeconds += 1
                if selectedMode != .countup && elapsedSeconds >= targetTotalSeconds {
                    isRunning = false
                    finishAndRecordLog()
                }
            }
        }
    }

    private var ringClockFace: some View {
        let time = formattedTimeTuple
        return ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.08), lineWidth: 5)
                .frame(width: 230, height: 230)

            Circle()
                .trim(from: 0, to: progressFraction)
                .stroke(
                    task.tagColor.gradient,
                    style: StrokeStyle(lineWidth: 6, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .frame(width: 230, height: 230)
                .animation(.linear(duration: 0.4), value: progressFraction)

            VStack(spacing: 6) {
                Text("\(time.minutes):\(time.seconds)")
                    .font(.system(size: 52, weight: .light, design: .rounded).monospacedDigit())
                    .foregroundStyle(.primary)

                Text(selectedMode.displayName)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var flipClockFace: some View {
        let time = formattedTimeTuple
        return HStack(spacing: 12) {
            flipDigitCard(value: time.minutes, label: "分")
            Text(":")
                .font(.system(size: 40, weight: .bold, design: .rounded))
                .foregroundStyle(.secondary)
                .padding(.bottom, 18)
            flipDigitCard(value: time.seconds, label: "秒")
        }
    }

    private func flipDigitCard(value: String, label: String) -> some View {
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(
                        colorScheme == .dark
                            ? Color(red: 0.14, green: 0.16, blue: 0.21)
                            : Color.white
                    )
                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.35 : 0.08), radius: 12, x: 0, y: 5)
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                    )

                Text(value)
                    .font(.system(size: 58, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(task.tagColor.swiftUIColor)

                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 1)
            }
            .frame(width: 112, height: 126)

            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }

    private var completedSummaryView: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 64))
                .foregroundStyle(TaskTagColor.emerald.gradient)

            Text("专注已记录")
                .font(.title2.weight(.bold))

            Text("本次 \(selectedMode.displayName) 共计 \(loggedMinutesSummary) 分钟，已自动写入该任务的进展时间线。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Spacer()

            VStack(spacing: 12) {
                if let onOpenOutcomeSheet {
                    Button {
                        dismiss()
                        onOpenOutcomeSheet()
                    } label: {
                        Label("去记录结果与归档", systemImage: "flag.checkered")
                            .font(.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .foregroundStyle(.white)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(task.tagColor.gradient)
                            )
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    dismiss()
                } label: {
                    Text("返回任务")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .foregroundStyle(.primary)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.primary.opacity(0.08))
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func finishAndRecordLog() {
        isRunning = false
        let minutes = max(1, Int((Double(elapsedSeconds) / 60.0).rounded()))
        loggedMinutesSummary = minutes
        task.addProgressLog(
            content: "完成专注计时 \(minutes) 分钟（\(selectedMode.displayName)）",
            type: .update
        )
        try? modelContext.save()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            didCompleteAndLog = true
        }
    }
}
