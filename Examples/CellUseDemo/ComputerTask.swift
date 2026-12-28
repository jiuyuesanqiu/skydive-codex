import Foundation

/// A task is scoped to one Skydive WebRTC session. No automatic replay.
struct ComputerTask {
    enum Phase: String {
        case connecting, submitted, running, completed, needsHelp = "needs_help", cancelled, failed
        var terminal: Bool { self != .connecting && self != .submitted && self != .running }
        var title: String {
            switch self {
            case .connecting: "正在建立 AI 会话"
            case .submitted: "等待服务确认"
            case .running: "正在执行电脑任务"
            case .completed: "任务已完成"
            case .needsHelp: "需要协助"
            case .cancelled: "任务已取消"
            case .failed: "任务未完成"
            }
        }
    }
    let id: String
    let eventID = "evt_" + UUID().uuidString.replacingOccurrences(of:"-",with:"").lowercased()
    private(set) var instruction: String
    private(set) var phase = Phase.connecting
    private(set) var detail = ""
    private(set) var created = false
    init(id: String, instruction: String) {
        self.id = id
        self.instruction = instruction
    }
    mutating func consume(_ event: [String:Any]) {
        guard !phase.terminal else { return }
        switch event["type"] as? String {
        case "session.created": created = true
        case "input.accepted" where phase == .submitted && event["client_event_id"] as? String == eventID:
            phase = .running
        default: break
        }
    }
    mutating func submission(hasFrame: Bool) throws -> Data? {
        guard created, hasFrame, phase == .connecting else { return nil }
        let event = ["type":"input.text.append","event_id":eventID,"submission_id":id,
                     "source":"typed","text":instruction]
        let data = try JSONSerialization.data(withJSONObject:event)
        instruction = ""
        phase = .submitted
        return data
    }
    mutating func report(_ note: SessionNote) {
        guard phase == .running else { return }
        detail = note.text
        if note.kind == .done { phase = .completed }
        if note.kind == .help { phase = .needsHelp }
    }
    mutating func end(_ reason: String, cancelled: Bool) {
        guard !phase.terminal else { return }
        phase = cancelled ? .cancelled : .failed
        detail = reason
        instruction = ""
    }
    func snapshot(inputs: Int) -> [String:Any] {
        ["task_id":id,"status":phase.rawValue,"message":detail.isEmpty ? phase.title : detail,
         "actions":inputs,"terminal":phase.terminal]
    }
}
