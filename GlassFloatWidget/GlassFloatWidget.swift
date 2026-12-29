import ActivityKit
import SwiftUI
import WidgetKit

@main
struct GlassFloatWidgetBundle: WidgetBundle {
    var body: some Widget {
        GlassFloatLiveActivity()
    }
}

struct GlassFloatLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: GlassFloatAttributes.self) { context in
            // 锁屏 / 横幅样式：左帧率，右流量
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(context.state.fps)")
                        .font(.system(size: 34, weight: .bold, design: .rounded))
                        .foregroundColor(.mint)
                    Text("FPS 帧率")
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.7))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    Text("↓ \(context.state.downText)")
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .foregroundColor(.white)
                    Text("↑ \(context.state.upText)")
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .foregroundColor(.white.opacity(0.85))
                    Text(context.state.timeText)
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.6))
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .activityBackgroundTint(Color(red: 0.05, green: 0.08, blue: 0.25).opacity(0.85))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                // 展开样式
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(context.state.fps)")
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                            .foregroundColor(.mint)
                        Text("FPS")
                            .font(.caption2)
                            .foregroundColor(.white.opacity(0.7))
                    }
                    .padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("↓ \(context.state.downText)")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .foregroundColor(.white)
                        Text("↑ \(context.state.upText)")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .foregroundColor(.white.opacity(0.85))
                    }
                    .padding(.trailing, 6)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text("液态悬浮窗 · \(context.state.timeText)")
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.6))
                }
            } compactLeading: {
                // 紧凑样式左边：帧率
                Text("\(context.state.fps) FPS")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundColor(.mint)
            } compactTrailing: {
                // 紧凑样式右边：流量（下行）
                Text("↓\(context.state.downText)")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundColor(.white)
            } minimal: {
                Text("\(context.state.fps)")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundColor(.mint)
            }
            .keylineTint(.mint)
        }
    }
}
