import SwiftUI
import Combine
import UIKit
import CoreMotion

@main struct SnowApp: App {
    var body: some Scene { WindowGroup { SnowScreen().preferredColorScheme(.dark) } }
}

final class SnowSettings: ObservableObject {
    @Published var enabled = true
    @Published var intensity = 1
    @Published var drifts = true
    @Published var lights = true
    @Published var plow = true
    @Published var snowman = true
    @Published var clearID = 0
    @Published var plowID = 0
    @Published var snowmanID = 0
}

struct SnowScreen: View {
    @StateObject private var settings = SnowSettings()
    @State private var preview = false
    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color(red: 0.035, green: 0.045, blue: 0.09).ignoresSafeArea()
                if preview {
                    VStack {
                        Spacer()
                        Image(systemName: "snowflake").font(.system(size: 90, weight: .ultraLight)).foregroundStyle(.white.opacity(0.6))
                        Text("Снег").font(.largeTitle.bold())
                        Text("Интерактивный просмотр эффектов").font(.footnote).foregroundStyle(.secondary)
                        Spacer()
                        Text("Перетаскивай снежки · встряхни телефон").font(.caption).foregroundStyle(.secondary).padding(.bottom, 48)
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            HStack(spacing: 14) {
                                Image(systemName: "snowflake").font(.system(size: 42)).frame(width: 72, height: 72).background(.blue.gradient, in: RoundedRectangle(cornerRadius: 20))
                                VStack(alignment: .leading) { Text("Снег").font(.title.bold()); Text("Зимние эффекты").foregroundStyle(.secondary) }
                                Spacer()
                            }
                            group {
                                Toggle("Снегопад", isOn: $settings.enabled)
                                Divider()
                                Text("Сила снегопада").font(.subheadline).foregroundStyle(.secondary)
                                Picker("Сила снегопада", selection: $settings.intensity) {
                                    Text("Лёгкий").tag(0); Text("Обычный").tag(1); Text("Метель").tag(2)
                                }.pickerStyle(.segmented)
                            }
                            Text("Эффекты").font(.subheadline).foregroundStyle(.secondary)
                            group {
                                Toggle("Сугробы", isOn: $settings.drifts); Divider()
                                Toggle("Гирлянда", isOn: $settings.lights); Divider()
                                Toggle("Снегоуборщик", isOn: $settings.plow); Divider()
                                Toggle("Снеговик", isOn: $settings.snowman)
                            }
                            Text("Снег накапливается внизу экрана. Встряхни телефон, чтобы стряхнуть его. В режиме просмотра можно перетаскивать снежки и складывать их.").font(.footnote).foregroundStyle(.secondary)
                            action("Снегоуборщик сейчас", color: .blue) { settings.plow = true; settings.plowID += 1 }
                            action("Слепить снеговика") { settings.snowman = true; settings.snowmanID += 1; preview = true }
                            action("Стряхнуть снег") { settings.clearID += 1 }
                            action("Открыть снегопад", color: .blue) { preview = true }
                            Text("Эта версия работает внутри приложения. Системный рабочий стол iOS не изменяется.").font(.caption).foregroundStyle(.secondary)
                        }.padding(20).padding(.bottom, 30)
                    }
                }
                SnowOverlay(settings: settings, interactive: preview).ignoresSafeArea().allowsHitTesting(preview)
                if preview {
                    VStack { HStack { Button { preview = false } label: { Label("Настройки", systemImage: "chevron.left").padding(12).background(.ultraThinMaterial, in: Capsule()) }; Spacer() }.padding(16); Spacer() }
                }
            }
        }
    }
    func group<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14, content: content).padding(16).background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 18))
    }
    func action(_ title: String, color: Color = .gray.opacity(0.35), _ handler: @escaping () -> Void) -> some View {
        Button(action: handler) { Text(title).font(.headline).frame(maxWidth: .infinity).padding(15).background(color, in: RoundedRectangle(cornerRadius: 18)) }.buttonStyle(.plain)
    }
}

struct SnowOverlay: UIViewRepresentable {
    @ObservedObject var settings: SnowSettings
    var interactive: Bool
    func makeUIView(context: Context) -> SnowView { SnowView(settings: settings) }
    func updateUIView(_ view: SnowView, context: Context) { view.interactive = interactive; view.sync() }
    static func dismantleUIView(_ view: SnowView, coordinator: ()) { view.stop() }
}

final class SnowView: UIView {
    struct Flake { var x, y, r, speed, phase: CGFloat }
    struct Ball { var center: CGPoint; var r: CGFloat }
    let settings: SnowSettings
    var interactive = false
    private var flakes: [Flake] = []
    private var piles = Array(repeating: CGFloat(0), count: 80)
    private var balls: [Ball] = []
    private var dragging: Int?
    private var plowX: CGFloat? = nil
    private var time: CGFloat = 0
    private var spawn: CGFloat = 0
    private var lastPlow: CGFloat = 0
    private var last: CFTimeInterval = 0
    private var lastShake: CGFloat = -10
    private var lastClearID = 0, lastPlowID = 0, lastSnowmanID = 0
    private let motion = CMMotionManager()
    private var link: CADisplayLink?
    private var wind: CGFloat = 0
    init(settings: SnowSettings) {
        self.settings = settings
        super.init(frame: .zero)
        isOpaque = false; backgroundColor = .clear; contentMode = .redraw
        isMultipleTouchEnabled = false
        motion.deviceMotionUpdateInterval = 1.0 / 30
        if motion.isDeviceMotionAvailable { motion.startDeviceMotionUpdates() }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil && link == nil {
            let display = CADisplayLink(target: self, selector: #selector(tick(_:)))
            display.preferredFramesPerSecond = 60; display.add(to: .main, forMode: .common); link = display
        } else if window == nil { link?.invalidate(); link = nil; last = 0 }
    }
    func stop() { link?.invalidate(); link = nil; motion.stopDeviceMotionUpdates() }
    func sync() {
        if lastClearID != settings.clearID { lastClearID = settings.clearID; shake() }
        if lastPlowID != settings.plowID { lastPlowID = settings.plowID; startPlow() }
        if lastSnowmanID != settings.snowmanID { lastSnowmanID = settings.snowmanID; makeBalls() }
        if !settings.snowman { balls.removeAll(); dragging = nil }
        if !settings.plow { plowX = nil }
        if !settings.drifts { piles = Array(repeating: 0, count: 80) }
    }
    private func startPlow() { plowX = -56; lastPlow = time }
    private func makeBalls() {
        let w = bounds.width, h = bounds.height
        guard w > 0 && h > 0 else { return }
        balls = [Ball(center: CGPoint(x: w*0.25, y: h-62), r: 24), Ball(center: CGPoint(x: w*0.50, y: h-55), r: 18), Ball(center: CGPoint(x: w*0.72, y: h-50), r: 13)]
    }
    private func shake() {
        piles = Array(repeating: 0, count: 80); balls.removeAll(); dragging = nil
        for i in flakes.indices { flakes[i].y = max(0, flakes[i].y - CGFloat.random(in: 40...200)) }
    }
    @objc private func tick(_ display: CADisplayLink) {
        let dt = CGFloat(last == 0 ? 1.0/60 : min(0.05, display.timestamp-last)); last = display.timestamp
        let w = bounds.width, h = bounds.height
        guard w > 1 && h > 1 else { return }
        time += dt
        if let m = motion.deviceMotion {
            wind = CGFloat(m.gravity.x) * 110
            let a = m.userAcceleration
            if a.x*a.x+a.y*a.y+a.z*a.z > 4 && time-lastShake > 0.8 { shake(); lastShake = time }
        }
        if settings.enabled {
            let rates: [CGFloat] = [22, 60, 130]
            spawn += dt*rates[max(0,min(2,settings.intensity))]
            while spawn >= 1 && flakes.count < 900 {
                spawn -= 1
                flakes.append(Flake(x: .random(in: 0...w), y: -5, r: .random(in: 0.8...3.0), speed: .random(in: 38...115), phase: .random(in: 0...6.28)))
            }
            spawn = min(spawn, 1)
        } else { flakes.removeAll(); spawn = 0 }
        let floor = h-18
        let cell = w/CGFloat(piles.count)
        var survivors: [Flake] = []
        for var f in flakes {
            f.x += dt*(wind+sin(time*1.5+f.phase)*24); f.y += dt*f.speed
            if f.x < -5 { f.x = w+5 }; if f.x > w+5 { f.x = -5 }
            let bin = max(0,min(piles.count-1, Int(f.x/cell)))
            if f.y >= floor-piles[bin] {
                if settings.drifts { piles[bin] = min(40,piles[bin]+f.r*0.4) }
            } else { survivors.append(f) }
        }
        flakes = survivors
        if settings.enabled && settings.plow && time-lastPlow > 35 && plowX == nil { startPlow() }
        if let x = plowX {
            let next = x+dt*85; plowX = next
            for i in piles.indices where abs(CGFloat(i)*cell-next) < 27 { piles[i] = max(0,piles[i]-dt*90) }
            if next > w+60 { plowX = nil }
        }
        setNeedsDisplay()
    }
    override func draw(_ rect: CGRect) {
        guard let c = UIGraphicsGetCurrentContext() else { return }
        let w = bounds.width, h = bounds.height
        if settings.lights && settings.enabled {
            let colors: [UIColor] = [.systemRed,.systemYellow,.systemGreen,.systemBlue,.systemPink]
            c.setStrokeColor(UIColor.systemGreen.withAlphaComponent(0.6).cgColor); c.setLineWidth(1.5)
            c.move(to: CGPoint(x: 0,y: 48))
            for i in 1...12 { let x = w*CGFloat(i)/12; c.addQuadCurve(to: CGPoint(x:x,y:48), control: CGPoint(x:x-w/24,y:64)) }; c.strokePath()
            for i in 0..<12 {
                let x = w*(CGFloat(i)+0.5)/12, y: CGFloat = 56
                let color = colors[i%colors.count].withAlphaComponent(0.55+0.4*(sin(time*2+CGFloat(i))+1)/2)
                c.saveGState(); c.setShadow(offset: .zero, blur: 12, color: color.cgColor); c.setFillColor(color.cgColor); c.fillEllipse(in: CGRect(x:x-4,y:y-6,width:8,height:13)); c.restoreGState()
            }
        }
        c.setFillColor(UIColor.white.withAlphaComponent(0.85).cgColor)
        for f in flakes { c.fillEllipse(in: CGRect(x:f.x-f.r,y:f.y-f.r,width:f.r*2,height:f.r*2)) }
        if settings.drifts && piles.contains(where: {$0 > 0}) {
            c.setFillColor(UIColor.white.withAlphaComponent(0.92).cgColor)
            c.move(to: CGPoint(x:0,y:h)); c.addLine(to: CGPoint(x:0,y:h-18-piles[0]))
            for i in piles.indices { c.addLine(to: CGPoint(x:w*CGFloat(i+1)/CGFloat(piles.count),y:h-18-piles[i])) }; c.addLine(to: CGPoint(x:w,y:h)); c.closePath(); c.fillPath()
        }
        if settings.snowman {
            for b in balls { c.setFillColor(UIColor.white.cgColor); c.fillEllipse(in: CGRect(x:b.center.x-b.r,y:b.center.y-b.r,width:b.r*2,height:b.r*2)) }
            if balls.count == 3 {
                let a = balls[0], b = balls[1], head = balls[2]
                if abs(a.center.x-b.center.x)<25 && abs(b.center.x-head.center.x)<25 && head.center.y<b.center.y && b.center.y<a.center.y {
                    c.setFillColor(UIColor.black.cgColor)
                    for dx: CGFloat in [-5,5] { c.fillEllipse(in: CGRect(x:head.center.x+dx-1.5,y:head.center.y-4,width:3,height:3)) }
                    c.setFillColor(UIColor.systemOrange.cgColor); c.move(to: CGPoint(x:head.center.x,y:head.center.y)); c.addLine(to: CGPoint(x:head.center.x+10,y:head.center.y+3)); c.addLine(to: CGPoint(x:head.center.x,y:head.center.y+5)); c.closePath(); c.fillPath()
                    c.setFillColor(UIColor.systemRed.cgColor); c.fill(CGRect(x:head.center.x-12,y:head.center.y+10,width:24,height:5))
                }
            }
        }
        if let x = plowX {
            let y = h-45
            c.setFillColor(UIColor.systemYellow.cgColor); c.fill(CGRect(x:x,y:y,width:35,height:19)); c.fill(CGRect(x:x+4,y:y-11,width:17,height:12))
            c.setFillColor(UIColor.systemGray.cgColor); c.fill(CGRect(x:x+32,y:y+7,width:14,height:12))
            c.setFillColor(UIColor.black.cgColor); for dx: CGFloat in [5,23] { c.fillEllipse(in: CGRect(x:x+dx,y:y+14,width:10,height:10)) }
        }
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard interactive, settings.snowman, let p = touches.first?.location(in:self) else { return }
        dragging = balls.indices.reversed().first { hypot(balls[$0].center.x-p.x,balls[$0].center.y-p.y) < balls[$0].r+15 }
        if dragging == nil && p.y > bounds.height-100 && balls.count<8 { balls.append(Ball(center:p,r:14)); dragging = balls.count-1 }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let i = dragging, balls.indices.contains(i), let p = touches.first?.location(in:self) { balls[i].center = p }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { dragging = nil }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { dragging = nil }
}
