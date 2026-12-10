import SwiftUI
import WebKit

private struct EngineView: UIViewRepresentable {
    let web: WKWebView
    func makeUIView(context: Context) -> WKWebView { web }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
private struct LegacyGame: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> LegacyPeerController { LegacyPeerController() }
    func updateUIViewController(_ controller: LegacyPeerController, context: Context) {}
}
private struct ShareSheet: UIViewControllerRepresentable {
    let value: String
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [value], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
private let paper = Color(red:0.94, green:0.95, blue:0.91)
private let sage = Color(red:0.73, green:0.85, blue:0.68)
private let field = Color(red:0.08, green:0.125, blue:0.115)

struct GameScreen: View {
    @ObservedObject var game: GameSession
    @AppStorage("difficulty") private var level = 5
    @AppStorage("matchLength") private var length = 1
    @AppStorage("timeLimit") private var timer = 0
    @AppStorage("side") private var side = 0
    @AppStorage("positions") private var positions = 0
    @AppStorage("provider") private var provider = 0
    @AppStorage("symbols") private var symbols = false
    @AppStorage("3d") private var perspective = false
    @State private var expanded = false
    @State private var relayOpen = false
    @State private var rules = false
    @State private var leaving = false
    @State private var link = ""
    @State private var relay = ""
    @State private var resetCamera = 0
    private let lengths = ["1","3","7","15"], seconds = ["0","60","180","300","600","1800"]
    private let sides = ["random","black","white"], starts = ["standard","fill","random"]

    var body: some View {
        GeometryReader { geo in
            ZStack {
                field.ignoresSafeArea()
                if let web = game.runtime { EngineView(web:web).id(ObjectIdentifier(web)).frame(width:1,height:1).allowsHitTesting(false).accessibilityHidden(true) }
                ScrollView {
                    VStack(alignment:.leading,spacing:12) {
                        if let packet = game.board, let art = game.art {
                            if packet.state.roundState == "waiting_start" { lobby }
                            else { boardPage(packet,art,min(max(1,geo.size.width-16),max(160,geo.size.height*0.8))) }
                        } else { menu }
                    }.frame(maxWidth:720, alignment:.leading)
                    .padding(.horizontal,game.board == nil ? 18 : 8).padding(.vertical,12)
                    .frame(maxWidth:.infinity)
                }
            }
        }
        .preferredColorScheme(.dark).tint(sage).foregroundColor(paper)
        .sheet(item:$game.sheet) { item in
            switch item {
            case .share(let value): ShareSheet(value:value)
            case .legacy:
                VStack { HStack { Spacer(); Button("Back to menu") { leaving = true }.padding() }
                    LegacyGame()
                }.alert("Leave this match?",isPresented:$leaving) { Button("Keep playing",role:.cancel) {}; Button("Leave",role:.destructive) { game.reset() } }
            }
        }
        .alert("How to play",isPresented:$rules) { Button("Got it") {} } message: {
            Text("Reach your opponent’s home row. Tap a tower, then a marked square straight ahead or diagonally. Its landing color decides which tower your opponent must move. Promoted towers can push weaker towers. The player who loses a round starts the next one.")
        }
        .alert("Leave this match?",isPresented:$leaving) {
            Button("Keep playing",role:.cancel) {}
            Button("Leave",role:.destructive) { game.reset() }
        }
        .alert("Open your friend’s invitation?",isPresented:Binding(get:{game.incoming != nil},set:{ if !$0 { game.incoming = nil } }),presenting:game.incoming) { url in
            Button("Keep playing",role:.cancel) {}
            Button("Leave and join") { game.accept(url) }
        } message: { _ in Text("Opening the invitation ends your current session.") }
        .alert("Send your reply to the host",isPresented:Binding(get:{game.reply != nil},set:{ if !$0 { game.reply = nil } }),presenting:game.reply) { reply in
            Button("Share reply") { game.sheet = .share(reply) }
            Button("Cancel",role:.cancel) { game.reset() }
        } message: { _ in Text("Return here after sharing. The host pastes your reply to connect.") }
        .onChange(of:game.mode) { _ in link = ""; relay = ""; relayOpen = false; game.note = "" }
        .onChange(of:game.art == nil) { empty in if empty { relay = ""; link = ""; resetCamera += 1 } }
    }
    private func title(_ text: String) -> some View {
        Text(text).font(.system(.largeTitle,design:.serif)).accessibilityAddTraits(.isHeader)
    }
    private func primary(_ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action:action) { Text(label).fontWeight(.semibold).frame(maxWidth:.infinity,minHeight:38) }
            .buttonStyle(.borderedProminent).foregroundColor(field)
    }
    private func choices(_ title: String, _ binding: Binding<Int>, _ items: [String]) -> some View {
        HStack {
            Text(title); Spacer()
            Picker(title,selection:binding) { ForEach(items.indices,id:\.self) { i in Text(items[i]).tag(i) } }
                .pickerStyle(.menu).accessibilityLabel(title)
        }.frame(minHeight:40)
    }
    private var displayOptions: some View {
        HStack(spacing:24) {
            Toggle("Symbols",isOn:$symbols); Toggle("3D view",isOn:$perspective)
        }.font(.subheadline).frame(minHeight:44)
    }
    @ViewBuilder private var notice: some View {
        if !game.note.isEmpty { Text(game.note).font(.callout).fixedSize(horizontal:false,vertical:true) }
    }
    private var menu: some View {
        VStack(alignment:.leading,spacing:14) {
            title("Kamisado")
            Picker("Play mode",selection:$game.mode) { ForEach(MenuMode.allCases,id:\.self) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).disabled(game.busy)
            if game.mode == .join {
                Text("Open a friend’s invitation").font(.title3)
                TextField("Invitation link",text:$link).textFieldStyle(.roundedBorder)
                    .keyboardType(.URL).textInputAutocapitalization(.never).disableAutocorrection(true)
                primary("Join game") { game.join(link,relay:relay) }.disabled(game.art == nil)
                DisclosureGroup("Relay settings",isExpanded:$relayOpen) {
                    SecureField("Temporary TURN settings (ICE servers JSON)",text:$relay).textFieldStyle(.roundedBorder)
                        .textInputAutocapitalization(.never).disableAutocorrection(true)
                }
            } else {
                if game.mode == .computer {
                    HStack { Text("Difficulty"); Spacer()
                        Picker("Difficulty",selection:$level) {
                            ForEach(1...10,id:\.self) { n in
                                Text("\(n) · " + (game.art?.levels[safe:n-1] ?? "")).tag(n)
                            }
                        }.pickerStyle(.menu)
                    }
                } else { choices("Invitation service",$provider,["tunnl.gg","Cloudflare"]) }
                DisclosureGroup("Match settings",isExpanded:$expanded) {
                    choices("Match length",$length,["Single round","3 points","7 points","15 points"])
                    choices("Time per player",$timer,["No limit","1 minute","3 minutes","5 minutes","10 minutes","30 minutes"])
                    choices("Your side",$side,["Random","Black","White"])
                    choices("Starting positions",$positions,["Standard","Fill","Random"])
                }.disabled(game.busy)
                primary(game.mode == .computer ? "Start game" : "Create game & invite") {
                    game.start(settings:["matchType":lengths[safe:length] ?? "3","timer":seconds[safe:timer] ?? "0",
                        "colorMode":sides[safe:side] ?? "random","positionMode":starts[safe:positions] ?? "standard",
                        "opponent":game.mode == .computer ? "computer":"human","aiLevel":level],
                        provider:provider == 0 ? "tunnl":"cloudflare")
                }.disabled(game.busy || game.art == nil)
                if game.busy { Button("Cancel") { game.reset() } }
                displayOptions
                if game.mode == .host && !game.busy { Button("Legacy WebRTC setup") { game.sheet = .legacy } }
            }
            notice
            Button("How to play") { rules = true }.buttonStyle(.bordered)
        }
    }

    private var lobby: some View {
        VStack(alignment:.leading,spacing:14) {
            title("Waiting for your friend")
            if let invite = game.invitation {
                Text("Share this link or scan the code to join.")
                Text(invite.link).font(.callout).textSelection(.enabled)
                Canvas { ctx, size in
                    let n = invite.size
                    guard n > 0, n < 180, invite.dots.count == n*n else { return }
                    let pixel = size.width/CGFloat(n+8)
                    ctx.fill(Path(CGRect(origin:.zero,size:size)),with:.color(.white))
                    var path = Path()
                    for i in invite.dots.indices where invite.dots[i] != 0 {
                        path.addRect(CGRect(x:CGFloat(i%n+4)*pixel,y:CGFloat(i/n+4)*pixel,width:pixel,height:pixel))
                    }
                    ctx.fill(path,with:.color(.black),style:FillStyle(antialiased:false))
                }.frame(width:188,height:188).accessibilityHidden(true)
                primary("Share link") { game.sheet = .share(invite.link) }
            }
            notice
            Button("Cancel lobby") { game.reset("Lobby closed.") }
        }
    }

    @ViewBuilder private func boardPage(_ p: BoardPacket,_ art: GameArt,_ size: CGFloat) -> some View {
        let s = p.state
        HStack { Text("Kamisado").font(.system(.title3,design:.serif)); Spacer()
            Text(p.color == nil ? "Spectating" : s.computer == nil ? "Friend match":"Computer match").font(.subheadline) }
        Divider()
        Text(s.finished ? "\(s.winner?.capitalized ?? "Draw") · Match over" :
            s.roundState == "waiting_confirmation" ? "\(s.roundWinner?.capitalized ?? "") won this round" :
            s.roundState == "waiting_fill_choice" ? "Choose the next starting positions" :
            p.color == s.turn ? "Your turn" : "\(s.turn.capitalized) to move").font(.system(.title2,design:.serif))
        if !s.finished && s.roundState == "playing" {
            Text(s.requiredColor.map {"Move the \($0) tower"} ?? "Free choice of tower").font(.subheadline)
        }
        HStack {
            Text("Round \(s.round)").foregroundColor(sage)
            ForEach(["black","white"],id:\.self) { who in
                Spacer(); Text("\(who.capitalized) \(s.scores[who] ?? 0)" + (who == p.color ? " · You":""))
                    .fontWeight(s.turn == who ? .bold : .regular)
            }
        }.font(.subheadline)
        if s.timer.enabled || s.roundState == "waiting_confirmation" && game.deadline != nil {
            TimelineView(.periodic(from:.now,by:1)) { context in
                Text(clockText(p,now:context.date)).font(.system(.footnote,design:.monospaced))
            }
        }
        NativeBoard(packet:p,art:art,symbols:symbols,perspective:perspective,reset:resetCamera,onMove:{ from,to in
            game.command(["action":"move","move":["fromR":from/8,"fromC":from%8,"toR":to/8,"toC":to%8]])
        },hint:{ game.note=$0; UIAccessibility.post(notification:.announcement,argument:$0) })
            .frame(width:size,height:size).frame(maxWidth:.infinity)
        notice
        if let who = p.color, !s.finished {
            if s.roundState == "waiting_confirmation" && !s.confirmations.contains(who) {
                primary("Ready for next round") { game.command(["action":"confirm"]) }
            }
            if s.roundState == "waiting_fill_choice" && who == s.defender {
                HStack { ForEach(["left","right"],id:\.self) { d in
                    Button("Fill from \(d)") { game.command(["action":"fill","value":d]) }.buttonStyle(.bordered)
                } }
            }
        }
        Divider(); displayOptions
        HStack {
            if perspective { Button("Reset view") { resetCamera += 1 } }
            Spacer(); Button(s.finished ? "Back to menu":"End game") { if s.finished { game.reset() } else { leaving = true } }
        }.buttonStyle(.bordered)
    }
    private func clockText(_ p: BoardPacket, now: Date) -> String {
        var labels: [String] = []
        if p.state.timer.enabled {
            for who in ["black","white"] {
                var ms = p.state.timer.remaining[who] ?? 0
                if p.state.roundState == "playing", !p.state.finished, p.state.turn == who, p.state.timer.lastTimestamp != nil {
                    ms -= (ProcessInfo.processInfo.systemUptime-p.received)*1000
                }
                let sec = Int(max(0,ceil(ms/1000)))
                labels.append(String(format:"%@ %d:%02d",who.capitalized,sec/60,sec%60))
            }
        }
        if p.state.roundState == "waiting_confirmation", let deadline = game.deadline {
            labels.append("Next round · \(max(0, Int(deadline/1000-now.timeIntervalSince1970)))s")
        }
        return labels.joined(separator:"   ")
    }
}
private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
