import SwiftUI

struct WorkGoal: Codable, Sendable, Equatable {
    let threadId:String
    let objective:String
    var status:String
    let tokensUsed:Int
    let seconds:Int
    let scope:String
    // Resume and clear operate on the original thread with its own settings.
    // Older records have no snapshot. Only accept a reconstructed choice if
    // the original workspace, grants and model still yield exactly this scope.
    let settings: WorkOptions?
    func controlOptions(agent: WorkAgent, current: WorkOptions, legacyModel: String?,
                        scopeFor: (WorkOptions) -> String) -> WorkOptions? {
        guard !threadId.isEmpty, status != "cleared" else { return nil }
        let candidates = settings.map { [$0] } ?? ([current] + [legacyModel].compactMap { model in
            guard let model, WorkOptions.valid(model) else { return nil }
            return WorkOptions(model: model, effort: "", tier: "")
        })
        return candidates.first { ConversationConfiguration(agent, $0).valid && scopeFor($0) == scope }
    }
    init?(_ data:[String:Any],scope:String, settings: WorkOptions? = nil) {
        self.settings = settings
        guard let id=data["threadId"] as? String,!id.isEmpty,let title=data["objective"] as? String,
              let status=data["status"] as? String else{return nil}
        self.threadId=id; self.objective=title; self.status=status; self.scope=scope
        tokensUsed=data["tokensUsed"] as? Int ?? 0
        seconds=data["timeUsedSeconds"] as? Int ?? 0
    }
    func label(_ en:Bool)->String {
        switch status {
        case "active": return en ? "In progress":"执行中"
        case "paused": return en ? "Paused":"已暂停"
        case "complete": return en ? "Completed":"已完成"
        case "cleared": return en ? "Goal removed":"已移除目标"
        case "budgetLimited","usageLimited": return en ? "Usage limit reached":"已达用量上限"
        default:return en ? "Blocked":"受阻"
        }
    }
}
struct GoalRequest:Sendable {
    let objective:String
    let scope:String
    var history:String = ""
    var prior:WorkGoal?
    var clear=false
    var english:Bool
}
extension WorkSession {
    var currentGoal:WorkGoal? {
        guard agent == .codex || agent == .dsh else{return nil}
        guard !journals.isEmpty else{return nil}
        for row in lines.reversed() where row.mine {
            if let goal=journals[row.id]?.goal {return goal.status=="cleared" ? nil : goal}
        }
        return nil
    }
    var goalScope:String { goalScope(for: options) }
    func goalScope(for selection: WorkOptions) -> String {
        let source=memoryApp.map {WorkMemoryGrant($0,scope:memoryScope,owner:address,turn:runID).sourceKey}
        return WorkLaunch.digest([address.uuidString,folder?.standardizedFileURL.path ?? "",access.rawValue,
                                  source ?? memoryScope.signature, String(toolsEnabled),selection.model])
    }
    @discardableResult func startGoal(_ argument:String,english:Bool)->Bool {
        let action=argument.lowercased()
        let prior=currentGoal
        if active {
            if ["pause","clear"].contains(action),live?.controlGoal(clear:action=="clear")==true {return true}
            error=english ? "Wait for this turn or pause the current goal." : "请等待本轮结束，或暂停当前目标。"
            return false
        }
        if agent == .dsh,action=="clear",let prior,
           let line=lines.last(where:{$0.mine && journals[$0.id]?.goal == prior}) {
            // The goal is managed by Oddot. Forget the local objective even
            // if the native DSH session was removed or now has different access.
            journals[line.id]?.goal?.status="cleared"
            WorkHistory.shared.remember(self)
            error=nil
            return true
        }
        let control=["pause","resume","clear"].contains(action)
        guard files.isEmpty,followUps.isEmpty,!argument.isEmpty,
              !control || (prior != nil && action != "pause"),
              control || prior == nil || prior?.status == "complete" else {
            error=english ? "Check the current goal, queued tasks and attachments." : "请先处理当前目标、排队任务和附件。"
            return false
        }
        var selection = composerOptions
        if control, let prior {
            let row = lines.last { $0.mine && journals[$0.id]?.goal == prior }
            let model = row.flatMap { journals[$0.id]?.primary?.model }
            guard let original = prior.controlOptions(agent: agent, current: options, legacyModel: model,
                                                      scopeFor: { goalScope(for: $0) }) else {
                error = english ? "Check the original model, workspace and permissions. The goal is unchanged."
                                : "请检查原目标的模型、工作目录和权限。目标已保留。"
                return false
            }
            selection = original
        }
        return submit("/goal "+argument,english:english,goal:GoalRequest(objective:argument,scope:goalScope(for: selection),
            prior:control ? prior:nil,clear:action=="clear",english:english),turnOptions:selection)
    }
}

struct WorkGoalBar:View {
    @ObservedObject var work:WorkSession
    let goal:WorkGoal
    let en:Bool
    var body:some View {
        let running=work.active && (work.live?.goalRequest != nil || work.live?.intentGoalScope != nil)
        HStack(spacing:9) {
            Image(systemName:goal.status=="complete" ? "checkmark.circle.fill":"target").foregroundStyle(.tint)
            VStack(alignment:.leading,spacing:3) {
                Text(verbatim:goal.objective).lineLimit(2).font(.callout.weight(.medium)).help(goal.objective)
                let label=goal.status=="active" && !running ? (en ? "Interrupted":"已中断"):goal.label(en)
                Text(work.agent == .dsh ? (en ? "Oddot Goal" : "奇异点目标") + " · \(label) · \(goal.seconds)s" : "Goal · \(label) · \(goal.tokensUsed) tokens · \(goal.seconds)s").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength:0)
            if goal.status != "complete" {
                Button { work.startGoal(running ? "pause":"resume",english:en) } label:{
                    Image(systemName:running ? "pause.fill":"play.fill")
                }.help(running ? (work.agent == .dsh ? (en ? "Pause now":"立即暂停") : (en ? "Pause after this turn":"本轮后暂停")) : (en ? "Resume":"继续"))
                .disabled(work.active && (!running || goal.status != "active"))
            }
            Button {work.startGoal("clear",english:en)} label:{Image(systemName:"xmark")}
                .help(en ? "Clear goal":"移除目标").disabled(work.active && !running)
        }.buttonStyle(.borderless).padding(10).printSurface(Aizuri.well, radius: 8)
    }
}
