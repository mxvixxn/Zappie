// Throwaway mockup 3: Apple-style floating Liquid Glass. Content is full-bleed on a plain dark
// canvas; glass is the floating layer (controls + flow nodes), and the content blurs through it.
import SwiftUI
import AppKit

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

enum T {
    static let bg = Color(hex: 0x161618)
    static let text = Color(hex: 0xF5F5F7)
    static let sub = Color(hex: 0xA8A8AE)
    static let adapter = Color(hex: 0x967CEC)
    static let battery = Color(hex: 0x0FAA7B)
    static let usb = Color(hex: 0x2563C9)
    static let systemLine = Color(hex: 0xD1D1D6)
}

/// Glass strength. "a" = a little frostier than the last round, "b" = a little clearer.
struct G { var fill, top, inner, blur, rim: Double }
let g = G(fill: 0.0, top: 0.02, inner: 0.06, blur: 6, rim: 0.45)

enum St: String { case charging, battery, bypass }
let st = St(rawValue: CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "charging") ?? .charging
let adapterOn = st != .battery
let batteryOn = st != .bypass
let idle = Color(hex: 0x6C6C72)

let W: CGFloat = 1200, H: CGFloat = 860
let midX: CGFloat = (236 + W) / 2

struct Panel { var rect: CGRect; var radius: CGFloat; var dim: Bool = false; var tint: Color = .clear }

let sidebar = Panel(rect: CGRect(x: 10, y: 44, width: 206, height: 806), radius: 24)
let titlePill = Panel(rect: CGRect(x: 248, y: 16, width: 236, height: 44), radius: 22)
let rangePill = Panel(rect: CGRect(x: 852, y: 16, width: 226, height: 44), radius: 22)
let buttonPill = Panel(rect: CGRect(x: 1090, y: 16, width: 96, height: 44), radius: 22)
let statsPill = Panel(rect: CGRect(x: midX - 390, y: 748, width: 780, height: 90), radius: 45)

struct NodeInfo { var icon, title, value: String; var tint: Color; var foot: String?; var center: CGPoint; var off = false; var on = true }
let nodeSize = CGSize(width: 168, height: 116)
let nodes: [NodeInfo] = [
    .init(icon: "powerplug.portrait.fill", title: "어댑터", value: adapterOn ? (st == .bypass ? "28.1 W" : "42.9 W") : "—",
          tint: T.adapter, foot: adapterOn ? nil : "연결 안 됨", center: CGPoint(x: midX - 150, y: 146), on: adapterOn),
    .init(icon: "battery.75percent", title: st == .bypass ? "배터리 80%" : "배터리 62%",
          value: st == .charging ? "+31.4 W" : st == .battery ? "−28.1 W" : "0.0 W",
          tint: T.battery, foot: st == .bypass ? "충전 한도 · 대기" : nil, center: CGPoint(x: midX + 150, y: 146), on: batteryOn),
    .init(icon: "laptopcomputer", title: "시스템", value: st == .charging ? "15.9 W" : "28.1 W", tint: T.systemLine, foot: st == .charging ? "Mac 본체 4.0 W" : "Mac 본체 16.2 W", center: CGPoint(x: midX, y: 306)),
    .init(icon: "applelogo", title: "왼쪽 뒤", value: "2.9 W", tint: T.usb, foot: "Apple 기기 · 100%", center: CGPoint(x: midX - 190, y: 468)),
    .init(icon: "iphone", title: "왼쪽 앞", value: "9.0 W", tint: T.usb, foot: "iPhone · 88%", center: CGPoint(x: midX, y: 468)),
    .init(icon: "cable.connector", title: "오른쪽", value: "—", tint: .gray, foot: "출력 없음", center: CGPoint(x: midX + 190, y: 468), off: true),
]
func rect(_ n: NodeInfo) -> CGRect {
    CGRect(x: n.center.x - nodeSize.width / 2, y: n.center.y - nodeSize.height / 2, width: nodeSize.width, height: nodeSize.height)
}

let panels: [Panel] = [sidebar, titlePill, rangePill, buttonPill, statsPill] + nodes.map { Panel(rect: rect($0), radius: 24, dim: $0.off, tint: ($0.off || !$0.on) ? .clear : $0.tint.opacity($0.tint == T.systemLine ? 0.05 : 0.18)) }

extension View {
    func at(_ r: CGRect) -> some View { frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY) }
}

// MARK: content layer (what sits under the glass)

struct ContentLayer: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            T.bg
            // soft light under each node, so its glass has something to bend
            Canvas { ctx, _ in
                func line(_ pts: [CGPoint], _ c: Color, dash: Bool = false) {
                    var p = Path(); p.addLines(pts)
                    ctx.stroke(p, with: .color(c), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round, dash: dash ? [5, 5] : []))
                }
                // flow lines run node centre to node centre, so they pass behind the glass
                let h = nodeSize.height / 2
                line([CGPoint(x: midX - 150, y: 146 + h), CGPoint(x: midX - 150, y: 226), CGPoint(x: midX, y: 226)], adapterOn ? T.adapter : idle, dash: !adapterOn)
                line([CGPoint(x: midX + 150, y: 146 + h), CGPoint(x: midX + 150, y: 226), CGPoint(x: midX, y: 226)], batteryOn ? T.battery : idle, dash: !batteryOn)
                line([CGPoint(x: midX, y: 226), CGPoint(x: midX, y: 306 - h)], adapterOn ? T.adapter : T.battery)
                line([CGPoint(x: midX, y: 306 + h), CGPoint(x: midX, y: 468 - h)], T.usb)
                line([CGPoint(x: midX, y: 390), CGPoint(x: midX - 190, y: 390), CGPoint(x: midX - 190, y: 468 - h)], T.usb)
                line([CGPoint(x: midX, y: 390), CGPoint(x: midX + 190, y: 390), CGPoint(x: midX + 190, y: 468 - h)], .gray, dash: true)
                // chart, full-bleed so it runs under the sidebar and the stats pill
                func wave(_ y0: CGFloat, _ amp: CGFloat, _ c: Color, _ ph: CGFloat) {
                    var p = Path()
                    for x in stride(from: 0.0, through: W, by: 4) {
                        let y = y0 - amp * sin(x / 110 + ph)
                        x == 0 ? p.move(to: CGPoint(x: x, y: y)) : p.addLine(to: CGPoint(x: x, y: y))
                    }
                    ctx.stroke(p, with: .color(c), lineWidth: 2.5)
                    var fill = p; fill.addLine(to: CGPoint(x: W, y: H)); fill.addLine(to: CGPoint(x: 0, y: H)); fill.closeSubpath()
                    ctx.fill(fill, with: .linearGradient(Gradient(colors: [c.opacity(0.28), c.opacity(0)]),
                                                         startPoint: CGPoint(x: 0, y: y0 - amp), endPoint: CGPoint(x: 0, y: H)))
                }
                wave(640, 10, T.adapter, 0); wave(745, 16, T.systemLine, 1.3); wave(790, 4, T.usb, 2)
                for (i, y) in [620.0, 700, 780].enumerated() {
                    ctx.stroke(Path { $0.move(to: CGPoint(x: 236, y: y)); $0.addLine(to: CGPoint(x: W - 20, y: y)) },
                               with: .color(.white.opacity(0.05)), lineWidth: 1)
                    ctx.draw(Text(["60 W", "40 W", "20 W"][i]).font(.system(size: 10)).foregroundColor(T.sub), at: CGPoint(x: W - 40, y: y - 8))
                }
            }
            HStack(spacing: 14) {
                Text("전력 기록").font(.system(size: 15, weight: .semibold))
                legend("어댑터 입력", T.adapter); legend("시스템 소비", T.systemLine); legend("USB 기기 출력", T.usb)
            }
            .offset(x: 252, y: 572)
        }
        .frame(width: W, height: H, alignment: .topLeading)
    }
    func legend(_ s: String, _ c: Color) -> some View {
        HStack(spacing: 6) { Capsule().fill(c).frame(width: 14, height: 3); Text(s).font(.system(size: 12)).foregroundStyle(T.sub) }
    }
}

// MARK: glass layer

struct PanelShapes: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(panels.indices, id: \.self) { i in
                RoundedRectangle(cornerRadius: panels[i].radius, style: .continuous).at(panels[i].rect)
            }
        }
        .frame(width: W, height: H, alignment: .topLeading)
    }
}

/// Glass surfaces: shadow, blurred + saturated content seen through them, a faint lift,
/// a bright specular rim at the top-left and a softer one at the bottom-right.
struct GlassLayer: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            PanelShapes().foregroundStyle(.black.opacity(0.35)).blur(radius: 20).offset(y: 10)
            ContentLayer()
                .scaleEffect(1.04)
                .blur(radius: g.blur)
                .saturation(1.5)
                .brightness(-0.02)
                .mask(PanelShapes())
            PanelShapes().foregroundStyle(Color.white.opacity(g.fill))
            ForEach(panels.indices, id: \.self) { i in
                let p = panels[i]
                let shape = RoundedRectangle(cornerRadius: p.radius, style: .continuous)
                ZStack {
                    shape.fill(p.tint)
                    shape.fill(LinearGradient(colors: [.white.opacity(g.top), .clear], startPoint: .top, endPoint: .center))
                    shape.stroke(Color.white.opacity(g.inner), lineWidth: 6).blur(radius: 5).mask(shape)
                    shape.strokeBorder(LinearGradient(stops: [.init(color: .white.opacity(g.rim), location: 0),
                                                             .init(color: .white.opacity(0.06), location: 0.35),
                                                             .init(color: .white.opacity(0.03), location: 0.65),
                                                             .init(color: .white.opacity(g.rim * 0.5), location: 1)],
                                                      startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.2)
                }
                .opacity(p.dim ? 0.5 : 1)
                .at(p.rect)
            }
        }
        .frame(width: W, height: H, alignment: .topLeading)
    }
}

// MARK: what sits on the glass

struct Controls: View {
    let items: [(String, String)] = [
        ("개요", "bolt.horizontal.circle"), ("기록", "chart.xyaxis.line"), ("어댑터", "powerplug.portrait"),
        ("배터리", "battery.75percent"), ("설정", "gearshape"),
    ]
    var body: some View {
        ZStack(alignment: .topLeading) {
            HStack(spacing: 8) {
                ForEach([Color(hex: 0xFF5F57), Color(hex: 0xFEBC2E), Color(hex: 0x28C840)], id: \.self) { Circle().fill($0).frame(width: 12) }
            }
            .offset(x: 20, y: 18)
            // sidebar starts below the traffic lights
            VStack(alignment: .leading, spacing: 4) {
                ForEach(items, id: \.0) { item in
                    let sel = item.0 == "개요"
                    Label(item.0, systemImage: item.1)
                        .font(.system(size: 13, weight: sel ? .semibold : .regular))
                        .foregroundStyle(sel ? T.text : T.text.opacity(0.75))
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                        .background {
                            if sel {
                                Capsule().fill(Color.white.opacity(0.10))
                                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.6))
                            }
                        }
                }
                Spacer()
            }
            .padding(.horizontal, 12).padding(.top, 20)
            .at(sidebar.rect)

            HStack(spacing: 10) {
                Text("개요").font(.system(size: 17, weight: .bold))
                HStack(spacing: 5) {
                    Circle().fill(st == .bypass ? T.adapter : T.battery).frame(width: 7)
                    Text(st == .charging ? "충전 중" : st == .battery ? "배터리 사용 중" : "어댑터 전원")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(st == .bypass ? Color(hex: 0xC4B5FD) : Color(hex: 0x6EE7B7))
                }
                Text("방금 갱신").font(.system(size: 11)).foregroundStyle(T.sub)
            }
            .at(titlePill.rect)

            HStack(spacing: 0) {
                ForEach(["1시간", "6시간", "24시간"], id: \.self) { s in
                    let sel = s == "1시간"
                    Text(s).font(.system(size: 12, weight: sel ? .semibold : .regular))
                        .frame(width: 70, height: 34)
                        .background {
                            if sel {
                                Capsule().fill(Color.white.opacity(0.12))
                                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.6))
                            }
                        }
                }
            }
            .at(rangePill.rect)

            HStack(spacing: 14) { Image(systemName: "arrow.clockwise"); Image(systemName: "gearshape") }
                .font(.system(size: 15, weight: .medium))
                .at(buttonPill.rect)

            ForEach(nodes.indices, id: \.self) { i in
                let n = nodes[i]
                VStack(spacing: 6) {
                    Image(systemName: n.icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(n.on ? n.tint : T.sub)
                        .frame(width: 34, height: 34).background((n.on ? n.tint : Color.white).opacity(n.on ? 0.22 : 0.08), in: Circle())
                    Text(n.title).font(.system(size: 12)).foregroundStyle(T.text.opacity(0.7))
                    Text(n.value).font(.system(size: 20, weight: .bold))
                    if let foot = n.foot { Text(foot).font(.system(size: 11)).foregroundStyle(T.text.opacity(0.6)) }
                }
                .opacity(n.off ? 0.45 : n.on ? 1 : 0.6)
                .at(rect(n))
            }

            HStack(spacing: 0) {
                stat("입력", adapterOn ? (st == .bypass ? "28.1 W" : "42.9 W") : "—", adapterOn ? T.adapter : idle); divider
                stat("시스템", st == .charging ? "15.9 W" : "28.1 W", T.systemLine); divider
                stat("배터리", st == .charging ? "+31.4 W" : st == .battery ? "−28.1 W" : "0.0 W", batteryOn ? T.battery : idle); divider
                stat("USB 기기", "11.9 W", T.usb); divider
                stat(st == .charging ? "완료까지" : st == .battery ? "남은 시간" : "충전 한도", st == .charging ? "약 24분" : st == .battery ? "약 3시간 10분" : "80%", T.text)
            }
            .at(statsPill.rect)
        }
        .frame(width: W, height: H, alignment: .topLeading)
    }
    var divider: some View { Rectangle().fill(Color.white.opacity(0.14)).frame(width: 1, height: 40) }
    func stat(_ label: String, _ value: String, _ c: Color) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                if c != T.text { Circle().fill(c).frame(width: 8) }
                Text(label).font(.system(size: 13, weight: .medium)).foregroundStyle(T.text.opacity(0.75))
            }
            Text(value).font(.system(size: 21, weight: .bold)).foregroundStyle(T.text)
        }
        .frame(maxWidth: .infinity)
    }
}

struct Window: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            ContentLayer()
            GlassLayer()
            Controls()
        }
        .foregroundStyle(T.text)
        .monospacedDigit()
        .environment(\.colorScheme, .dark)
        .frame(width: W, height: H)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(30)
        .background(Color(hex: 0x0B0B0C))
    }
}

MainActor.assumeIsolated {
    let r = ImageRenderer(content: Window())
    r.scale = 2
    let img = r.cgImage!
    let rep = NSBitmapImageRep(cgImage: img)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
    print("saved \(img.width)x\(img.height)")
}
