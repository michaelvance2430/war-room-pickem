import SwiftUI

struct SyncedPostseasonView: View {
    let membership: LeagueMembership
    let compact: Bool
    @EnvironmentObject private var auth: AuthStore
    @Environment(\.scenePhase) private var phase
    @State private var data: PostseasonSync?
    @State private var section = 0
    @State private var saving = false
    @State private var refreshing = false
    @State private var failure: String?
    @State private var message: String?
    @State private var showLock = false
    @State private var revision = 0
    @State private var season = PostseasonSync.year()

    var body: some View {
        Group {
            if compact {
                summary
            } else {
                ScrollView {
                    LazyVStack(spacing: 14) {
                        summary
                        if failure != nil {
                            Button("Retry sync") { Task { await refresh() } }
                        }
                        if let data {
                            Picker("Pick group", selection: $section) {
                                Text("Marquee").tag(0)
                                Text("Sicko").tag(1)
                                Text("CFP").tag(2)
                            }.pickerStyle(.segmented)
                            Text(section == 2 ? "Pick the winner. Later rounds use official winners as games finish." : "Pick the team that covers the frozen spread. Each cover earns 4 points. Pushes earn 0.")
                                .font(.footnote).foregroundStyle(.secondary)
                            Text("Picks save when tapped. Each game locks at kickoff.").font(.footnote.weight(.semibold))
                            if section == 2 {
                                ForEach(0..<4, id: \.self) { index in
                                    Text(["First round","Quarterfinals","Semifinals","Championship"][index]).font(.headline)
                                    ForEach(PostseasonSync.rounds[index],id: \.self) { id in
                                        game(data, id:id, title:"\(CfbPostseasonRules.cfpPoints(round:index)) pts", teams:data.teams(id), playoff:true)
                                    }
                                }
                            } else {
                                ForEach(data.games.filter { $0.tier == (section == 0 ? .marquee : .sicko) }) { item in
                                    game(data,id:item.id,title:item.name,teams:[item.away,item.home],playoff:false)
                                }
                            }
                        }
                        Link("Open War Room on the web", destination: URL(string:"https://www.war-room-picks.com/postseason")!)
                    }.padding()
                }
                .navigationTitle("CFB Postseason")
                .navigationBarTitleDisplayMode(.inline)
                .preferredColorScheme(.dark)
                .refreshable { await refresh() }
                .safeAreaInset(edge:.bottom) {
                    if saving || message != nil {
                        Text(saving ? "Saving…" : message ?? "").font(.footnote.bold())
                            .frame(maxWidth:.infinity).padding(10).background(.ultraThinMaterial)
                    }
                }
                .alert("this game is locked due to kickoff",isPresented:$showLock) { Button("OK",role:.cancel) {} }
            }
        }
        .task(id: "\(membership.leagueId)-\(auth.user?.id.uuidString ?? "")-\(phase == .active)") {
            guard phase == .active else { return }
            while !Task.isCancelled {
                await refresh()
                do { try await Task.sleep(for:.seconds(60)) } catch { return }
            }
        }
    }

    private var summary: some View {
        VStack(alignment:.leading, spacing:8) {
            Text("CFB POSTSEASON").font(.caption.weight(.black)).tracking(1.4)
            if let data {
                let remaining = data.remaining(at:Date())
                Label(remaining == 0 ? "You’re all set" : "\(remaining) picks remaining", systemImage:remaining == 0 ? "checkmark.circle.fill" : "ticket.fill")
                    .font(.title2.bold()).foregroundStyle(remaining == 0 ? Color.green : Color.yellow)
                Text("\(data.bowls.count)/25 bowls · \(data.bracket.count)/11 CFP picks saved").font(.subheadline.bold())
                Text("\(data.bowlPoints + data.cfpPoints) points · \(data.covers.count + data.winners.count)/36 final").font(.headline.monospacedDigit())
                Text("Bowls \(data.bowlPoints) pts  ·  CFP \(data.cfpPoints) pts").font(.caption)
                if compact { Text("Review picks and scores →").font(.footnote.bold()) }
            } else if failure == nil { ProgressView("Syncing picks…") }
            if let failure { Text(failure).font(.footnote).foregroundStyle(.orange) }
        }
        .frame(maxWidth:.infinity,alignment:.leading).padding()
        .background((data?.remaining(at:Date()) == 0 && failure == nil ? Color.green : Color.gray).opacity(0.15),in:RoundedRectangle(cornerRadius:16))
        .overlay(RoundedRectangle(cornerRadius:16).stroke(data?.remaining(at:Date()) == 0 && failure == nil ? Color.green : Color.gray))
    }

    private func game(_ board: PostseasonSync,id:String,title:String,teams:[String],playoff:Bool) -> some View {
        let selected = playoff ? board.bracket[id] : board.bowls[id]
        let result = playoff ? board.winners[id] : board.covers[id]
        return TimelineView(.periodic(from:.now,by:1)) { clock in
            let locked = board.locked(id,at:clock.date)
            VStack(alignment:.leading,spacing:9) {
                HStack {
                    Text(title).font(.subheadline.bold())
                    Spacer()
                    if let line = board.lines[id] { Text(line).font(.caption.weight(.semibold)).foregroundStyle(.yellow) }
                }
                if let date = board.times[id] {
                    Text(date.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(.secondary)
                } else { Text("Kickoff pending").font(.caption) }
                HStack {
                    ForEach(teams.indices,id:\.self) { index in
                        let team = teams[index]
                        let chosen = selected == team
                        Button {
                            if board.locked(id,at:Date()) { showLock = true }
                            else if !chosen { Task { await save(id,team,playoff) } }
                        } label: {
                            Text((chosen ? "✓ " : "") + team).font(.subheadline.bold())
                                .frame(maxWidth:.infinity,minHeight:48)
                                .foregroundStyle(chosen && !locked ? Color.black : Color.white)
                                .background(locked ? Color.gray.opacity(chosen ? 0.65 : 0.24) : chosen ? Color.green : Color.white.opacity(0.1),in:RoundedRectangle(cornerRadius:10))
                        }.buttonStyle(.plain).disabled(!locked && (team == "TBD" || saving || board.times[id] == nil))
                    }
                }
                if let selected, !teams.contains(selected) { Text("Saved pick · " + selected).font(.caption.bold()) }
                if let result {
                    Text(result == "PUSH" ? "Final · Push · 0 pts" : "Final · \(result) \(playoff ? "won" : "covered") · \(selected == result ? "Correct" : "0 pts")")
                        .font(.caption.bold()).foregroundStyle(result == selected ? Color.green : Color.secondary)
                } else if locked { Text(selected == nil ? "Missed · 0 pts" : "Locked at kickoff").font(.caption) }
            }.padding(14).background(Color.white.opacity(0.06),in:RoundedRectangle(cornerRadius:14))
        }
    }

    @MainActor private func refresh() async {
        guard !saving, !refreshing else { return }
        guard let token = auth.token, let user = auth.user else { failure = "Sign in to sync your picks."; return }
        refreshing = true
        defer { refreshing = false }
        let version = revision
        let year = PostseasonSync.year()
        do {
            let latest = try await SupabaseAPI.loadPostseasonSync(token:token,league:membership.leagueId,player:user.id,season:year)
            guard !Task.isCancelled, version == revision, user.id == auth.user?.id else { return }
            data = latest
            season = year
            failure = nil
        } catch {
            if !Task.isCancelled && version == revision { failure = "Sync delayed. " + error.localizedDescription }
        }
    }

    @MainActor private func save(_ id:String,_ team:String,_ playoff:Bool) async {
        guard !saving, let board = data, let token = auth.token, let user = auth.user else { return }
        guard !board.locked(id,at:Date()) else { showLock = true; return }
        revision += 1
        saving = true
        do {
            let receipt = try await SupabaseAPI.savePostseasonChoice(token:token,league:membership.leagueId,player:user.id,season:season,current:board,id:id,team:team,playoff:playoff)
            if playoff { data?.bracket = receipt } else { data?.bowls = receipt }
            message = "Saved · " + team
        } catch {
            message = error.localizedDescription
            if error.localizedDescription.contains("locked due to kickoff") { showLock = true }
        }
        saving = false
        await refresh()
    }
}
