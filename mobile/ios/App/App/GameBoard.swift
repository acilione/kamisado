import UIKit
import SwiftUI

struct NativeBoard: UIViewRepresentable {
    let packet: BoardPacket, art: GameArt
    let symbols: Bool, perspective: Bool, reset: Int
    let onMove: (Int, Int) -> Void, hint: (String) -> Void
    func makeUIView(context: Context) -> BoardSurface { BoardSurface(art: art) }
    func updateUIView(_ view: BoardSurface, context: Context) {
        view.update(packet, symbols: symbols, perspective: perspective, reset: reset)
        view.move = onMove; view.hint = hint
    }
}

private struct AtlasLayout: Decodable {
    let size: Int, angles: Int, printSize: Int, span: CGFloat, focusHeight: CGFloat
    let elevations: [CGFloat], crownHeight: CGFloat, crownRadius: CGFloat, colors: [String]
}
private final class TowerAtlas {
    static let shared = TowerAtlas()
    let layout: AtlasLayout
    let bodies: CGImage, prints: CGImage
    private let tiles = NSCache<NSString, UIImage>()
    private init?() {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("public/towers"),
              let data = try? Data(contentsOf: dir.appendingPathComponent("layout.json")),
              let layout = try? JSONDecoder().decode(AtlasLayout.self, from: data),
              let bodies = UIImage(contentsOfFile: dir.appendingPathComponent("bodies.webp").path)?.cgImage,
              let prints = UIImage(contentsOfFile: dir.appendingPathComponent("prints.png").path)?.cgImage else { return nil }
        self.layout = layout; self.bodies = bodies; self.prints = prints
        tiles.totalCostLimit = 12 * 1024 * 1024
    }
    func tile(body: Bool, row: Int, col: Int) -> UIImage? {
        let key = "\(body)-\(row)-\(col)" as NSString
        if let image = tiles.object(forKey: key) { return image }
        let size = body ? layout.size : layout.printSize
        let rect = CGRect(x: col * size, y: row * size, width: size, height: size)
        guard let crop = (body ? bodies : prints).cropping(to: rect) else { return nil }
        let image = UIImage(cgImage: crop)
        tiles.setObject(image, forKey: key, cost: size * size * 4)
        return image
    }
}

// The shared printed characters use absolute M, L and C commands plus closed subpaths.
private func glyph(_ svg: String) -> CGPath {
    let pattern = #"[MLCz]|-?\d+(?:\.\d+)?"#
    let text = svg as NSString
    let tokens = (try? NSRegularExpression(pattern: pattern))?.matches(in: svg, range: NSRange(location: 0, length: text.length)).map { text.substring(with: $0.range) } ?? []
    var i = 0, cmd = ""
    let path = CGMutablePath()
    func point() -> CGPoint? {
        guard i + 1 < tokens.count, let x = Double(tokens[i]), let y = Double(tokens[i + 1]) else { return nil }
        i += 2
        return CGPoint(x: x, y: y)
    }
    while i < tokens.count {
        if ["M","L","C","z"].contains(tokens[i]) { cmd = tokens[i]; i += 1 }
        if cmd == "z" { path.closeSubpath(); cmd = ""; continue }
        guard let a = point() else { break }
        switch cmd {
        case "M": path.move(to: a); cmd = "L"
        case "L": path.addLine(to: a)
        case "C":
            guard let b = point(), let end = point() else { return path }
            path.addCurve(to: end, control1: a, control2: b)
        default: return path
        }
    }
    return path
}

private final class SquareElement: UIAccessibilityElement {
    var activate: (() -> Void)?
    override func accessibilityActivate() -> Bool { activate?(); return true }
}

final class BoardSurface: UIView {
    private let art: GameArt, atlas = TowerAtlas.shared
    private let inks: [String: UIColor], marks: [String: CGPath]
    private var packet: BoardPacket?
    private var perspective = false, symbols = false, rotation: CGFloat = 0, zoom: CGFloat = 1
    private var resetCount = 0, selected: Int?
    private var squares: [SquareElement] = []
    private lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(drag(_:)))
    private lazy var pinch = UIPinchGestureRecognizer(target: self, action: #selector(scale(_:)))
    var move: ((Int, Int) -> Void)?, hint: ((String) -> Void)?
    init(art: GameArt) {
        self.art = art; marks = art.symbols.mapValues(glyph)
        inks = art.palette.mapValues { value in
            let n = Int(value.dropFirst(), radix: 16) ?? 0
            return UIColor(red: CGFloat(n >> 16) / 255, green: CGFloat((n >> 8) & 255) / 255, blue: CGFloat(n & 255) / 255, alpha: 1)
        }
        super.init(frame: .zero)
        isOpaque = true; isAccessibilityElement = false
        backgroundColor = UIColor(red: 0.078, green: 0.125, blue: 0.118, alpha: 1)
        let tap = UITapGestureRecognizer(target: self, action: #selector(touch(_:)))
        pan.maximumNumberOfTouches = 1
        tap.require(toFail: pan)
        addGestureRecognizer(tap); addGestureRecognizer(pan); addGestureRecognizer(pinch)
        for id in 0..<64 {
            let item = SquareElement(accessibilityContainer: self)
            item.accessibilityIdentifier = "square-\(id)"
            item.activate = { [weak self] in self?.choose(id) }
            squares.append(item)
        }
    }
    required init?(coder: NSCoder) { nil }
    func update(_ next: BoardPacket, symbols: Bool, perspective: Bool, reset: Int) {
        let changed = packet?.received != next.received
        guard changed || self.symbols != symbols || self.perspective != perspective || resetCount != reset else { return }
        if changed { selected = nil }
        if resetCount != reset { rotation = 0; zoom = 1; resetCount = reset }
        packet = next; self.symbols = symbols; self.perspective = perspective
        pan.isEnabled = perspective; pinch.isEnabled = perspective
        refresh()
    }
    override func layoutSubviews() { super.layoutSubviews(); refresh() }
    private var angle: CGFloat { (perspective ? rotation : 0) + (packet?.color == "white" ? 0 : .pi) }
    private var unit: CGFloat { bounds.width * (perspective ? 0.096 * zoom : 0.1175) }
    private func project(_ x: CGFloat, _ z: CGFloat, _ y: CGFloat = 0) -> CGPoint {
        let u = x * cos(angle) - z * sin(angle), v = x * sin(angle) + z * cos(angle)
        let depth: CGFloat = perspective ? 12 / (12 - v * 0.44 - y * 0.89) : 1
        return CGPoint(x: bounds.midX + u * unit * depth, y: bounds.midY + (perspective ? v * 0.89 - y * 0.44 : v) * unit * depth)
    }
    private func cell(_ id: Int) -> [CGPoint] {
        let x = CGFloat(id % 8 - 4), z = CGFloat(id / 8 - 4)
        return [project(x,z),project(x+1,z),project(x+1,z+1),project(x,z+1)]
    }
    private func polygon(_ points: [CGPoint]) -> UIBezierPath {
        let path = UIBezierPath(); path.move(to: points[0])
        for p in points.dropFirst() { path.addLine(to: p) }
        path.close(); return path
    }
    private func target(_ id: Int) -> Bool { packet?.legal.contains { $0.source == selected && $0.destination == id } == true }
    private func movable(_ id: Int) -> Bool { packet?.legal.contains { $0.source == id } == true }
    private func refresh() {
        setNeedsDisplay()
        guard let game = packet else { return }
        for (id, item) in squares.enumerated() {
            let r = id / 8, c = id % 8
            var label = "\(Character(UnicodeScalar(65 + c)!))\(r + 1), \(art.squares[r][c])"
            if let tower = game.state.board[r][c] { label += ", \(tower.player) \(tower.color) tower" }
            if target(id) { label += ", legal destination" }
            item.accessibilityLabel = label
            item.accessibilityTraits = selected == id ? [.button, .selected] : .button
            item.accessibilityFrameInContainerSpace = polygon(cell(id)).bounds
        }
        accessibilityElements = packet?.color == "white" ? squares : Array(squares.reversed())
    }
    @objc private func drag(_ g: UIPanGestureRecognizer) {
        rotation += g.translation(in: self).x * 0.009; g.setTranslation(.zero, in: self); refresh()
    }
    @objc private func scale(_ g: UIPinchGestureRecognizer) { zoom = min(1.7,max(0.75,zoom*g.scale)); g.scale = 1; refresh() }
    @objc private func touch(_ g: UITapGestureRecognizer) {
        let point = g.location(in: self)
        if let id = (0..<64).first(where: { polygon(cell($0)).contains(point) }) { choose(id) }
    }
    private func choose(_ id: Int) {
        guard let packet = packet else { return }
        if target(id), let from = selected { selected = nil; move?(from,id) }
        else if movable(id) { selected = selected == id ? nil : id; hint?(selected == nil ? "Selection cleared." : "Choose a marked destination.") }
        else {
            selected = nil
            hint?(packet.color != packet.state.turn ? "Wait for your turn." : packet.state.requiredColor.map { "Move the \($0) tower." } ?? "Choose one of your marked towers.")
        }
        refresh()
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), let game = packet else { return }
        backgroundColor?.setFill(); ctx.fill(bounds)
        let layers: [(CGFloat,CGFloat,UIColor)] = [(4.24,-0.10,.darkGray),(4.24,0,.systemBrown),(4.21,0,UIColor(red:0.29,green:0.23,blue:0.17,alpha:1))]
        for (radius,y,tint) in layers {
            tint.setFill(); polygon([project(-radius,-radius,y),project(radius,-radius,y),project(radius,radius,y),project(-radius,radius,y)]).fill()
        }
        if !perspective {
            let white = game.color == "white"
            let attrs: [NSAttributedString.Key:Any] = [.font:UIFont.systemFont(ofSize:bounds.width * 0.022),.foregroundColor:UIColor(white:0.91,alpha:1)]
            for i in 0..<8 {
                let v = CGFloat(i) - 3.5
                for (s,p) in [(String(Character(UnicodeScalar(65+i)!)),project(v,white ? 4.12 : -4.12)), (String(i+1),project(white ? -4.12 : 4.12,v))] {
                    let t = s as NSString, size = t.size(withAttributes: attrs)
                    t.draw(at: CGPoint(x:p.x-size.width/2,y:p.y-size.height/2),withAttributes:attrs)
                }
            }
        }
        var occupied: [(Int,CGFloat)] = []
        for id in 0..<64 {
            let q = cell(id), color = art.squares[id/8][id%8]
            inks[color]?.setFill(); polygon(q).fill()
            if symbols, let mark = marks[color] {
                for j in [0,2] {
                    let a = q[j], b = q[(j+1)%4], d = q[(j+2)%4]
                    ctx.saveGState(); ctx.translateBy(x:a.x*0.82+d.x*0.18,y:a.y*0.82+d.y*0.18)
                    ctx.rotate(by:atan2(b.y-a.y,b.x-a.x))
                    let size = hypot(b.x-a.x,b.y-a.y)*0.29/24
                    ctx.scaleBy(x:size,y:size); ctx.translateBy(x:-12,y:-12)
                    ctx.setLineWidth(1.7); ctx.setLineJoin(.round)
                    ctx.setStrokeColor(UIColor.darkGray.cgColor); ctx.setFillColor(UIColor(white:0.96,alpha:1).cgColor)
                    ctx.addPath(mark); ctx.drawPath(using:.fillStroke); ctx.restoreGState()
                }
            }
            if target(id) {
                let p = project(CGFloat(id%8)-3.5,CGFloat(id/8)-3.5), r = bounds.width * 0.014
                let dot = UIBezierPath(ovalIn:CGRect(x:p.x-r,y:p.y-r,width:2*r,height:2*r))
                UIColor.white.setFill(); dot.fill(); UIColor.darkGray.setStroke(); dot.stroke()
            }
            if game.state.board[id/8][id%8] != nil { occupied.append((id,q[0].y+q[2].y)) }
        }
        for (id,_) in occupied.sorted(by:{ $0.1 < $1.1 }) {
            if let piece = game.state.board[id/8][id%8] { drawTower(ctx,id,piece) }
        }
    }
    private func drawTower(_ ctx: CGContext, _ id: Int, _ piece: Tower) {
        let x = CGFloat(id%8)-3.5, z = CGFloat(id/8)-3.5, foot = project(x,z)
        let black = piece.player == "black", rank = max(0,min(3,piece.sumo))
        guard let atlas = atlas else {
            let size = unit*0.68, disk = UIBezierPath(ovalIn:CGRect(x:foot.x-size/2,y:foot.y-size/2,width:size,height:size))
            inks[piece.color]?.setFill(); disk.fill(); (black ? UIColor.black : .white).setStroke(); disk.lineWidth=3; disk.stroke(); return
        }
        let l = atlas.layout, crown = project(x,z,l.crownHeight), deg = CGFloat(180)/CGFloat.pi
        var pitch: CGFloat = 90, yaw = angle*deg, roll: CGFloat = 0, scale = unit
        if perspective {
            let u = x*cos(angle)-z*sin(angle), v = x*sin(angle)+z*cos(angle), f = 12*0.44-v
            pitch = atan2(12*0.89-l.focusHeight,hypot(u,f))*deg; yaw += atan2(-u,f)*deg
            roll = atan2(crown.x-foot.x,foot.y-crown.y); scale *= 12/(12-v*0.44-l.focusHeight*0.89)
        }
        if id == selected || movable(id) {
            let r = scale*0.4, h = sin(pitch/deg)*r
            let ring = UIBezierPath(ovalIn:CGRect(x:foot.x-r,y:foot.y-h,width:2*r,height:2*h))
            (id == selected ? UIColor.white : UIColor(red:0.90,green:0.85,blue:0.66,alpha:1)).setStroke()
            ring.lineWidth = id == selected ? 2.5 : 1.4; ring.stroke()
        }
        let view = l.elevations.indices.min(by:{abs(l.elevations[$0]-pitch)<abs(l.elevations[$1]-pitch)}) ?? 0
        let column = (Int((yaw/45*CGFloat(l.angles)).rounded()) % l.angles + l.angles) % l.angles
        let row = ((black ? 0 : 2)+(rank>0 ? 1 : 0))*l.elevations.count+view
        let half = l.span*scale/2, offset = cos(l.elevations[view]/deg)*(l.crownHeight-l.focusHeight)*scale
        ctx.saveGState(); ctx.translateBy(x:crown.x,y:crown.y); ctx.rotate(by:roll)
        atlas.tile(body:true,row:row,col:column)?.draw(in:CGRect(x:-half,y:offset-half,width:2*half,height:2*half))
        ctx.restoreGState()
        let r = black ? -l.crownRadius : l.crownRadius
        let a = project(x-r,z-r,l.crownHeight), b = project(x+r,z-r,l.crownHeight), d = project(x-r,z+r,l.crownHeight)
        if let col = l.colors.firstIndex(of:piece.color) {
            ctx.saveGState()
            ctx.concatenate(CGAffineTransform(a:b.x-a.x,b:b.y-a.y,c:d.x-a.x,d:d.y-a.y,tx:a.x,ty:a.y))
            atlas.tile(body:false,row:((black ? 0 : 4)+rank)*2+(symbols ? 1 : 0),col:col)?.draw(in:CGRect(x:0,y:0,width:1,height:1))
            ctx.restoreGState()
        }
    }
}
