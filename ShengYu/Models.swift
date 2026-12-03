import Foundation

/// 房间成员 / 对端
struct Peer: Identifiable, Equatable {
    var id: String
    var name: String = ""
    var avatar: String = ""
    var role: String = "member"      // owner / admin / member
    var userId: String = ""
    var mic: Bool = false
    var chatBanned: Bool = false
    var level: Int = 0
}

/// 麦位（0-8，0 为主麦）
struct Seat: Identifiable, Equatable {
    var index: Int
    var id: String?                  // nil 表示空麦
    var name: String = ""
    var avatar: String = ""
    var role: String = "member"
    var mic: Bool = false
    var level: Int = 0
    var id_value: String { "seat-\(index)" }
}

/// 大厅房间
struct RoomInfo: Identifiable, Equatable {
    var id: String { room }
    var room: String = ""
    var name: String = ""
    var count: Int = 0
    var owner: String = ""
}

/// 公屏消息
struct ChatMessage: Identifiable, Equatable {
    let id = UUID()
    var name: String
    var text: String
    var system: Bool = false
    var selfSend: Bool = false
}

/// 当前用户
struct UserInfo: Equatable {
    var username: String = ""
    var nickname: String = ""
    var avatar: String = ""
    var roomCode: String = ""
}

/// 解析 JSON 工具
func parseJSON(_ json: String) -> [String: Any] {
    guard let data = json.data(using: .utf8),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
    return obj
}
