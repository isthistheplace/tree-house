import SwiftUI

/// The Tree House logo: a tree drawn with one unbroken line.
struct TreeMark: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            let s = min(rect.width, rect.height) / 100
            return CGPoint(x: rect.midX + (x - 50) * s, y: rect.midY + (y - 50) * s)
        }
        func curve(_ a: (CGFloat, CGFloat), _ b: (CGFloat, CGFloat), _ end: (CGFloat, CGFloat)) {
            p.addCurve(to: pt(end.0, end.1), control1: pt(a.0, a.1), control2: pt(b.0, b.1))
        }
        p.move(to: pt(10, 91))
        curve((24, 88), (38, 93), (43, 83)) // ground into the trunk
        curve((46, 76), (46, 68), (44, 59))
        curve((36, 68), (18, 65), (20, 51)) // around the leaves
        curve((7, 45), (11, 27), (26, 29))
        curve((27, 12), (46, 6), (54, 18))
        curve((66, 8), (84, 18), (78, 33))
        curve((94, 36), (93, 57), (77, 57))
        curve((73, 67), (59, 66), (57, 54)) // and in, up a branch
        curve((55, 45), (58, 40), (65, 37))
        curve((56, 41), (53, 48), (54, 59)) // back down the trunk
        curve((54, 70), (54, 77), (58, 84))
        curve((63, 92), (77, 88), (90, 91))
        return p
    }
}
