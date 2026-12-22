import AppKit

/// 菜单栏图标：18×18 模板图，斜置屏幕 + 双向弧形旋转箭头（延续 Windows 版视觉）。
/// 已连接：屏幕实心；未连接：屏幕空心。
enum StatusIcon {
    static func make(connected: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            NSColor.black.setStroke()
            NSColor.black.setFill()

            let center = NSPoint(x: 9.0, y: 9.0)
            let strokeWidth: CGFloat = 1.45

            // 1. 中心斜置屏幕（左上到右下倾斜 45°，与 Windows 版 logo 方向一致）
            NSGraphicsContext.saveGraphicsState()
            let transform = NSAffineTransform()
            transform.translateX(by: center.x, yBy: center.y)
            transform.rotate(byDegrees: 45)
            transform.concat()

            let screenRect = NSRect(x: -2.6, y: -4.4, width: 5.2, height: 8.8)
            let screen = NSBezierPath(roundedRect: screenRect, xRadius: 1.15, yRadius: 1.15)
            screen.lineWidth = strokeWidth
            if connected {
                // 填充并描边，保证已连接/未连接两种状态外轮廓尺寸完全一致
                screen.fill()
                screen.stroke()
            } else {
                screen.stroke()
            }
            NSGraphicsContext.restoreGraphicsState()

            // 2. 右上 & 左下两条对称逆时针弧形旋转箭头（留足边距，避免顶边裁切）
            drawRotationArc(
                center: center,
                radius: 6.75,
                startAngle: 4,
                endAngle: 92,
                lineWidth: strokeWidth
            )
            drawRotationArc(
                center: center,
                radius: 6.75,
                startAngle: 184,
                endAngle: 272,
                lineWidth: strokeWidth
            )

            return true
        }
        image.isTemplate = true
        return image
    }

    /// 绘制一段逆时针圆弧，并在终点处绘制贴合圆周切线的圆润内勾箭头。
    private static func drawRotationArc(
        center: NSPoint,
        radius: CGFloat,
        startAngle: CGFloat,
        endAngle: CGFloat,
        lineWidth: CGFloat
    ) {
        let arc = NSBezierPath()
        arc.appendArc(
            withCenter: center,
            radius: radius,
            startAngle: startAngle,
            endAngle: endAngle,
            clockwise: false
        )
        arc.lineWidth = lineWidth
        arc.lineCapStyle = .round
        arc.stroke()

        // 终点与逆时针切线反方向（沿弧回退方向）
        let endRad = endAngle * .pi / 180.0
        let tip = NSPoint(
            x: center.x + radius * cos(endRad),
            y: center.y + radius * sin(endRad)
        )
        let backAngle = endRad - .pi / 2.0

        // 类似 Windows 图标的圆润单侧内勾 + 微外翼，既清晰又不越过 18x18 画布边界
        let innerWing = NSPoint(
            x: tip.x + 2.55 * cos(backAngle + 0.62),
            y: tip.y + 2.55 * sin(backAngle + 0.62)
        )
        let outerWing = NSPoint(
            x: tip.x + 1.95 * cos(backAngle - 0.16),
            y: tip.y + 1.95 * sin(backAngle - 0.16)
        )

        let arrow = NSBezierPath()
        arrow.move(to: innerWing)
        arrow.line(to: tip)
        arrow.line(to: outerWing)
        arrow.lineWidth = lineWidth
        arrow.lineCapStyle = .round
        arrow.lineJoinStyle = .round
        arrow.stroke()
    }
}
