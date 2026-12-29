import ActivityKit
import Foundation

/// Live Activity 数据：岛上左边帧率、右边流量。
struct GlassFloatAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var fps: Int
        var downText: String
        var upText: String
        var timeText: String
    }
    var title: String
}
