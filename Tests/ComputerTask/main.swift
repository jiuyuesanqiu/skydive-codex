import Foundation

let id = UUID().uuidString
let prompt = "打开计算器，核对 123 × 456"
var job = ComputerTask(id:id,instruction:prompt)
let early = try job.submission(hasFrame:true)
precondition(early == nil)
job.consume(["type":"session.created"])
let noFrame = try job.submission(hasFrame:false)
precondition(noFrame == nil)
let bytes = try job.submission(hasFrame:true)!
let body = try JSONSerialization.jsonObject(with:bytes) as! [String:String]
precondition(body["text"] == prompt && body["type"] == "input.text.append" && body["source"] == "typed")
precondition(body["submission_id"] == id && body["event_id"] == job.eventID)
let replay = try job.submission(hasFrame:true)
precondition(replay == nil && job.instruction.isEmpty)
job.consume(["type":"input.accepted","client_event_id":"wrong"])
job.report(SessionNote(.done,"错误回执")!)
precondition(job.phase == .submitted)
job.consume(["type":"input.accepted","client_event_id":job.eventID])
precondition(job.phase == .running && !job.phase.terminal)
job.report(SessionNote(.progress,"打开计算器")!)
precondition(job.detail == "打开计算器")
var blocked = job
blocked.report(SessionNote.ink(["type":"computer.ink","tool":"text1","text":"[help] 请解锁"])!)
precondition(blocked.phase == .needsHelp && blocked.detail == "请解锁")
var cancelled = job
cancelled.end("已取消",cancelled:true)
cancelled.report(SessionNote(.done,"迟到的结果")!)
precondition(cancelled.phase == .cancelled)
job.report(SessionNote.ink(["type":"computer.ink","tool":"text1","text":"[done] 结果为 56088"])!)
job.end("断开",cancelled:false)
precondition(job.phase == .completed && job.detail == "结果为 56088")
print("通过：中文任务、首帧、单次提交、回执匹配、进度、求助、取消和完成")
