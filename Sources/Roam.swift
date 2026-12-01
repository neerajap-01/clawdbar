import Cocoa

// MARK: - Free roam (idle a while on the mascot page)
//
// After `startAfter` seconds idle, the text goes away and the mascot gets the whole page: a seeded,
// random-looking run of activities (walk, look around, hop, wave, laptop, ball, nap), and every so
// often a friend walks in to play catch. Like the other animations, everything is a pure function
// of the time since idle started, so frames never stutter.
// Same 1-unit grid as Mascot.swift: the mascot spans x 0...107 at its position, feet on y = 86.

enum Roam {
    static let startAfter: Double = 60
    static let firstVisit: Double = 180     // seconds of roaming before the friend first comes
    static let visitEvery: Double = 300
    static let visitLength: Double = 42
    private static let mascotWidth: CGFloat = 107
    private static let friendGap: CGFloat = 280     // the friend stands this far away (units)
    private static let friendScale: CGFloat = 0.88  // a little smaller, so it reads as a visitor
    private static let walkSpeed: CGFloat = 110     // units per second

    enum Kind { case walk, look, hop, wave, laptop, ball, nap, rest, visit }

    struct Step {
        let kind: Kind, start: Double, length: Double, fromX: CGFloat, toX: CGFloat
        var end: Double { start + length }
    }

    private struct Plan { var steps: [Step]; var rng: LCG; var lastActivity: Kind }
    /// Plans by idle period and room, extended as time goes on.
    private static var plans: [String: Plan] = [:]
    private static let activities: [(kind: Kind, length: Double)] =
        [(.look, 3.4), (.hop, 2.3), (.wave, 3.0), (.laptop, 10), (.ball, 7.5), (.nap, 11)]

    /// `rt`: seconds since roaming began. `room`: units from the mascot's idle spot to the page's right edge.
    static func draw(_ c: CGContext, rt: Double, room: CGFloat, seed: Int) {
        let maxX = max(0, room - mascotWidth)
        let s = step(at: rt, maxX: maxX, seed: seed)
        let u = rt - s.start
        if s.kind == .visit {
            drawVisit(c, u: u, x: s.fromX, maxX: maxX, room: room)
        } else {
            drawSolo(c, s, u: u, t: rt)
        }
    }

    // MARK: Plan

    private static func step(at rt: Double, maxX: CGFloat, seed: Int) -> Step {
        let key = "\(seed)-\(Int(maxX))"
        var plan = plans[key] ?? {
            if plans.count > 4 { plans.removeAll() }
            let x = min(maxX, max(0, idlePose(startAfter).gx))   // start where the idle loop left off
            return Plan(steps: [Step(kind: .rest, start: 0, length: 1.2, fromX: x, toX: x)], rng: LCG(seed), lastActivity: .rest)
        }()
        while let last = plan.steps.last, last.end <= rt { append(&plan, maxX: maxX) }
        plans[key] = plan
        return plan.steps.last { $0.start <= rt } ?? plan.steps[0]
    }

    /// Walk somewhere new, then do something there (never the same thing twice in a row);
    /// stop and wait where we are when it's time for the friend's visit.
    private static func append(_ p: inout Plan, maxX: CGFloat) {
        guard let last = p.steps.last else { return }
        let x = last.toX, now = last.end
        let nextVisit = now <= firstVisit ? firstVisit
            : firstVisit + ((now - firstVisit) / visitEvery).rounded(.up) * visitEvery
        let next: Step
        if last.kind == .walk {
            var pick = activities[0]
            repeat { pick = activities[min(activities.count - 1, Int(p.rng.next() * Double(activities.count)))] }
            while pick.kind == p.lastActivity
            p.lastActivity = pick.kind
            next = Step(kind: pick.kind, start: now, length: pick.length, fromX: x, toX: x)
        } else {
            let minHop = min(200, maxX / 2)
            var to = CGFloat(p.rng.next()) * maxX
            if abs(to - x) < minHop { to = x < maxX / 2 ? min(maxX, x + max(minHop, maxX / 2)) : max(0, x - max(minHop, maxX / 2)) }
            next = Step(kind: .walk, start: now, length: max(1.4, Double(abs(to - x) / walkSpeed)), fromX: x, toX: to)
        }
        if next.end > nextVisit {
            if nextVisit > now { p.steps.append(Step(kind: .rest, start: now, length: nextVisit - now, fromX: x, toX: x)) }
            p.steps.append(Step(kind: .visit, start: nextVisit, length: visitLength, fromX: x, toX: x))
        } else {
            p.steps.append(next)
        }
    }

    // MARK: On its own

    private static func drawSolo(_ c: CGContext, _ s: Step, u: Double, t: Double) {
        var p = Pose()
        p.gx = s.fromX
        switch s.kind {
        case .walk: walk(&p, from: s.fromX, to: s.toX, u: u, length: s.length)
        case .look: look(&p, u, t)
        case .hop: hop(&p, u)
        case .wave: wave(&p, u, length: s.length, right: true)
        case .laptop: laptopPose(&p, u, length: s.length, t: t)
        case .ball: ballPose(&p, u)
        case .nap: napPose(&p, u, length: s.length)
        case .rest, .visit: breathe(&p, u); blink(&p, t)
        }
        Renderer.drawMascot(c, p)
        switch s.kind {
        case .laptop: drawLaptop(c, x: p.gx, u: u, length: s.length)
        case .ball: drawBall(c, CGPoint(x: p.gx + 118, y: 78 - 26 * CGFloat(ballHeight(u))))
        case .nap: drawZs(c, x: p.gx, u: u, length: s.length)
        default: break
        }
    }

    /// The idle loop's crouched scuttle over any distance: legs swing from the hip in alternating pairs.
    private static func walk(_ p: inout Pose, from: CGFloat, to: CGFloat, u: Double, length: Double) {
        let dir: CGFloat = to >= from ? 1 : -1
        p.gx = from + (to - from) * CGFloat(power2InOut(seg(u, 0, length - 0.2)))
        p.legHipPivot = true
        let crouch = power2Out(seg(u, 0, 0.2)) * (1 - power2Out(seg(u, length - 0.2, length)))
        let low = 9 * crouch
        let phase = u / 0.24 * 2 * .pi
        p.bodyDY = CGFloat(low + 1.5 * abs(sin(phase)) * crouch)
        p.eyeDX = 4 * dir
        for i in 0..<4 {
            let s = sin(phase + (i % 2 == 0 ? 0 : .pi)) * crouch
            p.legLift[i] = CGFloat(low) + (s > 0.15 ? 7 : 0)
        }
        p.lArm.dy = CGFloat(-2 * crouch)
        p.rArm.dy = p.lArm.dy
    }

    private static func look(_ p: inout Pose, _ u: Double, _ t: Double) {
        var k = 0.0
        if u < 1.0 { k = -power2Out(seg(u, 0, 0.35)) }
        else if u < 2.0 { k = lerp(-1, 1, power2InOut(seg(u, 1.0, 1.35))) }
        else { k = 1 - power2Out(seg(u, 2.0, 2.4)) }
        lean(&p, k)
        blink(&p, t)
    }

    /// Two happy hops.
    private static func hop(_ p: inout Pose, _ u: Double) {
        hopOnce(&p, u.truncatingRemainder(dividingBy: 1.15))
    }

    private static func hopOnce(_ p: inout Pose, _ k: Double) {
        guard k >= 0 else { return }
        if k < 0.15 {
            let c = power3In(seg(k, 0, 0.15))
            p.bodyDY = CGFloat(7 * c); p.lArm.dy = CGFloat(4 * c); p.rArm.dy = p.lArm.dy
        } else if k < 0.75 {
            let h = k < 0.45 ? sineOut(seg(k, 0.15, 0.45)) : 1 - power3In(seg(k, 0.45, 0.75))
            p.gy = CGFloat(-16 * h); p.lArm.dy = CGFloat(-5 * h); p.rArm.dy = p.lArm.dy
            p.eyes = .happy
        } else {
            p.bodyDY = CGFloat(5 * (1 - power2Out(seg(k, 0.75, 1.1))))
        }
    }

    private static func wave(_ p: inout Pose, _ u: Double, length: Double, right: Bool) {
        let up = power2Out(seg(u, 0, 0.3)) * (1 - power2InOut(seg(u, length - 0.4, length)))
        let rot = CGFloat((100 + 25 * sin(u * 2 * .pi * 1.8)) * up)
        if right { p.rArm.rot = -rot; p.rArm.dy = CGFloat(-6 * up) } else { p.lArm.rot = rot; p.lArm.dy = CGFloat(-6 * up) }
        p.eyes = .happy
        breathe(&p, u)
    }

    // MARK: Laptop

    private static func laptopPose(_ p: inout Pose, _ u: Double, length: Double, t: Double) {
        let sit = power2Out(seg(u, 0, 0.4)) * (1 - power2InOut(seg(u, length - 0.4, length)))
        p.bodyDY = CGFloat(8 * sit)
        p.eyeDY = CGFloat(3 * sit)
        p.eyes = .focused
        p.lArm.dy = CGFloat((4 + 3 * sin(u * 15)) * sit)          // typing: hands bob in turn
        p.rArm.dy = CGFloat((4 + 3 * sin(u * 15 + .pi)) * sit)
        blink(&p, t)
    }

    /// Seen from behind its lid, in front of the mascot's lower body, so the eyes peek over it.
    private static func drawLaptop(_ c: CGContext, x: CGFloat, u: Double, length: Double) {
        let k = power2Out(seg(u, 0, 0.4)) * (1 - power2InOut(seg(u, length - 0.4, length)))
        guard k > 0 else { return }
        c.saveGState()
        c.translateBy(x: x, y: CGFloat(30 * (1 - k)))
        c.setAlpha(CGFloat(k))
        c.setFillColor(C.steel)
        c.fill(CGRect(x: 8, y: 78, width: 91, height: 6))        // base
        c.setFillColor(C.steelDark)
        c.fill(CGRect(x: 18, y: 40, width: 71, height: 40))      // lid
        c.setFillColor(C.steel)
        c.fill(CGRect(x: 18, y: 40, width: 71, height: 3))       // lid edge
        c.setFillColor(C.paper.copy(alpha: 0.35) ?? C.paper)
        c.fillEllipse(in: CGRect(x: 48, y: 54, width: 11, height: 11))
        c.restoreGState()
    }

    // MARK: Ball

    /// 1 = up at the hand, 0 = bouncing off the ground.
    private static func ballHeight(_ u: Double) -> Double { abs(cos(u * .pi / 0.55)) }

    private static func ballPose(_ p: inout Pose, _ u: Double) {
        let h = ballHeight(u)
        p.rArmReach = 4
        p.rArm.dy = CGFloat(5 * (1 - h))
        p.eyeDX = 3
        p.eyeDY = CGFloat(2 + 2 * (1 - h))
        breathe(&p, u)
    }

    private static func drawBall(_ c: CGContext, _ centre: CGPoint) {
        c.setFillColor(C.gold)
        c.fillEllipse(in: CGRect(x: centre.x - 8, y: centre.y - 8, width: 16, height: 16))
        c.setFillColor(C.clay)
        c.fill(CGRect(x: centre.x - 8, y: centre.y - 1.5, width: 16, height: 3))   // a stripe, so it reads as a ball
    }

    // MARK: Nap

    private static func napPose(_ p: inout Pose, _ u: Double, length: Double) {
        let down = power2InOut(seg(u, 0, 0.8)) * (1 - power2InOut(seg(u, length - 1.4, length - 0.8)))
        p.bodyDY = CGFloat(14 * down)
        p.legHipPivot = true
        for i in 0..<4 { p.legLift[i] = CGFloat(14 * down) }   // feet stay on the ground as the body sinks
        if down > 0.5 { p.blink = 0.15 }
        p.bodySY = 1 + 0.03 * CGFloat(sin(u * 2 * .pi / 3.2) * down)
        let stretch = sin(seg(u, length - 0.8, length) * .pi)      // wake up with a stretch
        p.lArm.dy = CGFloat(-10 * stretch); p.rArm.dy = p.lArm.dy
        p.lArm.rot = CGFloat(40 * stretch); p.rArm.rot = CGFloat(-40 * stretch)
    }

    private static func drawZs(_ c: CGContext, x: CGFloat, u: Double, length: Double) {
        guard u < length - 1.4 else { return }
        for i in 0..<3 {
            let v = u - 0.8 - Double(i) * 0.8
            guard v >= 0 else { continue }
            let k = v.truncatingRemainder(dividingBy: 2.4) / 2.4
            let size = CGFloat(7 + 5 * k)
            drawZ(c, at: CGPoint(x: x + 92 + CGFloat(18 * k), y: 14 - CGFloat(32 * k)), size: size, alpha: CGFloat(sin(k * .pi)))
        }
    }

    private static func drawZ(_ c: CGContext, at o: CGPoint, size: CGFloat, alpha: CGFloat) {
        c.setStrokeColor(C.paper.copy(alpha: alpha) ?? C.paper)
        c.setLineWidth(size * 0.22)
        c.move(to: o)
        c.addLine(to: CGPoint(x: o.x + size, y: o.y))
        c.addLine(to: CGPoint(x: o.x, y: o.y + size))
        c.addLine(to: CGPoint(x: o.x + size, y: o.y + size))
        c.strokePath()
    }

    // MARK: The friend's visit

    /// 0-5 s the friend walks in, 5-7 hop hello, 7-33 play catch, 33-36 wave, then it walks off.
    private static func drawVisit(_ c: CGContext, u: Double, x: CGFloat, maxX: CGFloat, room: CGFloat) {
        let side: CGFloat = x + friendGap <= maxX ? 1 : -1      // which side the friend comes from
        let meet = x + side * friendGap
        let edge = side > 0 ? room + 10 : -mascotWidth - 10
        var me = Pose(), friend = Pose()
        me.gx = x
        friend.gx = meet
        var ball: CGPoint?
        switch u {
        case ..<5:
            walk(&friend, from: edge, to: meet, u: u, length: 5)
            me.eyeDX = 4 * side * CGFloat(power2Out(seg(u, 1, 1.4)))
            breathe(&me, u)
        case ..<7:
            hopOnce(&me, u - 5); hopOnce(&friend, u - 5.15)
            me.eyeDX = 4 * side; friend.eyeDX = -4 * side
        case ..<33:
            me.eyeDX = 4 * side; friend.eyeDX = -4 * side
            ball = playCatch(&me, &friend, u: u - 7, side: side, meet: meet)
        case ..<36:
            wave(&me, u - 33, length: 3, right: side > 0)
            wave(&friend, u - 33, length: 3, right: side < 0)
        default:
            walk(&friend, from: meet, to: edge, u: u - 36, length: visitLength - 36)
            breathe(&me, u)
            me.eyeDX = 4 * side
        }
        Renderer.drawMascot(c, me)
        c.saveGState()   // the friend is drawn a little smaller, feet on the same ground
        c.translateBy(x: friend.gx + mascotWidth / 2, y: 86)
        c.scaleBy(x: friendScale, y: friendScale)
        c.translateBy(x: -mascotWidth / 2, y: -86)
        friend.gx = 0
        Renderer.drawMascot(c, friend)
        c.restoreGState()
        if let ball { drawBall(c, ball) }
    }

    /// Throws back and forth (0.9 s each); the catching arm comes up as the ball arrives.
    private static func playCatch(_ me: inout Pose, _ friend: inout Pose, u: Double, side: CGFloat, meet: CGFloat) -> CGPoint {
        let myHand = CGPoint(x: me.gx + (side > 0 ? mascotWidth : 0), y: 30)
        let half = mascotWidth / 2
        let theirHand = CGPoint(x: meet + half + (side > 0 ? -half : half) * friendScale, y: 86 - (86 - 30) * friendScale)
        let n = Int(u / 0.9), f = (u / 0.9) - Double(n)
        let (a, b) = n % 2 == 0 ? (myHand, theirHand) : (theirHand, myHand)
        let bx = a.x + (b.x - a.x) * CGFloat(f)
        let by = a.y + (b.y - a.y) * CGFloat(f) - CGFloat(45 * 4 * f * (1 - f))
        let near = { (h: CGPoint) in max(0, 1 - abs(bx - h.x) / 60) }
        let mine = near(myHand), theirs = near(theirHand)
        if side > 0 { me.rArm.dy = -6 * mine; me.rArm.rot = -20 * mine; friend.lArm.dy = -6 * theirs; friend.lArm.rot = 20 * theirs }
        else { me.lArm.dy = -6 * mine; me.lArm.rot = 20 * mine; friend.rArm.dy = -6 * theirs; friend.rArm.rot = -20 * theirs }
        me.eyes = .happy; friend.eyes = .happy
        return CGPoint(x: bx, y: by)
    }
}
