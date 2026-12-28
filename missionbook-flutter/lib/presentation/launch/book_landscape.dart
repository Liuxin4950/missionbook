import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme/app_tokens.dart';
import '../../core/theme/colors.dart';

/// 书脊延伸成林间小径。封面自动展开一次，引导翻页时由手势驱动天色。
class BookLandscape extends StatelessWidget {
  const BookLandscape({super.key, this.chapter = 0, this.unfold = false});

  final double chapter;
  final bool unfold;

  @override
  Widget build(BuildContext context) {
    final colors = context.appColors;
    final night = Theme.of(context).brightness == Brightness.dark;
    final duration = AppMotion.resolve(context, AppMotion.bookOpening);
    Widget frame(double t) => CustomPaint(
      painter: _Landscape(colors, night, t, chapter),
      size: const Size(600, 396),
    );
    return RepaintBoundary(
      child: FittedBox(
        fit: BoxFit.contain,
        child: !unfold || duration == Duration.zero
            ? frame(1)
            : TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: 1),
                duration: duration,
                builder: (_, t, _) => frame(t),
              ),
      ),
    );
  }
}

class _Landscape extends CustomPainter {
  const _Landscape(this.colors, this.night, this.time, this.chapter);

  final AppColors colors;
  final bool night;
  final double time;
  final double chapter;

  @override
  void paint(Canvas canvas, Size size) {
    final open = const Interval(
      0,
      .60,
      curve: Curves.easeInOutCubic,
    ).transform(time);
    final dawn = const Interval(
      .34,
      1,
      curve: Curves.easeOutCubic,
    ).transform(time);
    final ink = colors.primary;
    final paper = colors.background;
    final paint = Paint();
    void fill(Path path, Color color) =>
        canvas.drawPath(path, paint..color = color);
    Color shade(double amount) => Color.lerp(colors.launchNear, ink, amount)!;

    // 绕书脊旋转。每层纸比上一层稍晚落下，投影同时改变页宽和页沿高度。
    canvas.drawOval(
      Rect.fromCenter(
        center: const Offset(300, 356),
        width: 66 + 402 * open,
        height: 20,
      ),
      paint..color = colors.launchFar,
    );
    final pages = [ink, colors.launchNear, paper, colors.launchMid];
    for (final side in [-1.0, 1.0]) {
      for (var i = 0; i < pages.length; i++) {
        final progress = (open * 1.24 - i * .08).clamp(0.0, 1.0);
        final angle = (1 - progress) * (1.36 + i * .05);
        final edge = 276.0 - 8 * i;
        final y = 292.0 - i * (6 + 9 * progress);
        final spine = 356.0 - 6 * i;
        canvas.save();
        canvas.translate(300, 0);
        canvas.transform(
          (Matrix4.identity()
                ..setEntry(0, 0, side * math.cos(angle))
                ..setEntry(1, 0, -.78 * math.sin(angle)))
              .storage,
        );
        fill(
          Path()
            ..moveTo(-.5, spine)
            ..cubicTo(88, y - 6, 174, y - 10, edge, y + 4)
            ..lineTo(edge - 22, y - 56)
            ..quadraticBezierTo(106, y - 66, 0, spine - 58)
            ..close(),
          pages[i],
        );
        if (side > 0 && i == 0) {
          fill(
            Path()
              ..moveTo(103, 290)
              ..lineTo(140, 283)
              ..lineTo(147, 356)
              ..lineTo(128, 344)
              ..lineTo(110, 363)
              ..close(),
            colors.bookSun,
          );
        }
        canvas.restore();
      }
    }
    if (dawn == 0) return;
    // 山谷下沿对齐两侧书页，保留中间的折痕。
    canvas.save();
    canvas.clipPath(
      Path()
        ..moveTo(44, 0)
        ..lineTo(556, 0)
        ..lineTo(541, 240)
        ..cubicTo(452, 232, 374, 254, 300, 328)
        ..cubicTo(231, 260, 154, 232, 59, 240)
        ..close(),
    );
    canvas.translate(0, (1 - dawn) * 328);
    final sun = Offset(
      360 - chapter * 56,
      116 + 68 * (1 - dawn) - 14 * math.sin(chapter * 1.6),
    );
    canvas.drawCircle(
      sun,
      94,
      paint..color = colors.bookSun.withValues(alpha: .09),
    );
    canvas.drawCircle(
      sun,
      71,
      paint..color = colors.bookSun.withValues(alpha: .14),
    );
    canvas.drawCircle(sun, 51, paint..color = colors.bookSun);
    if (night) {
      canvas.drawCircle(
        sun + const Offset(-22, -18),
        46,
        paint..color = colors.background,
      );
    }
    for (final (x, y, length) in [
      (132.0, 110.0, 110.0),
      (108.0, 121.0, 53.0),
      (396.0, 93.0, 84.0),
      (433.0, 104.0, 61.0),
    ]) {
      final dx = (dawn - 1) * 36 + chapter * 8;
      canvas.drawRRect(
        RRect.fromLTRBR(
          x + dx,
          y,
          x + dx + length,
          y + 5,
          const Radius.circular(AppMetrics.radiusXs),
        ),
        paint..color = colors.launchMid,
      );
    }
    fill(
      Path()
        ..moveTo(58, 214)
        ..lineTo(133, 152)
        ..lineTo(165, 165)
        ..lineTo(231, 103)
        ..lineTo(246, 119)
        ..lineTo(259, 115)
        ..lineTo(336, 180)
        ..lineTo(414, 124)
        ..lineTo(531, 217)
        ..lineTo(531, 340)
        ..lineTo(58, 340)
        ..close(),
      colors.launchNear,
    );
    fill(
      Path()
        ..moveTo(170, 166)
        ..lineTo(231, 103)
        ..lineTo(219, 139)
        ..lineTo(235, 132)
        ..lineTo(215, 160)
        ..close(),
      colors.launchFar,
    );
    fill(
      Path()
        ..moveTo(110, 203)
        ..lineTo(180, 184)
        ..lineTo(228, 149)
        ..lineTo(275, 170)
        ..lineTo(295, 166)
        ..lineTo(350, 193)
        ..lineTo(459, 148)
        ..lineTo(520, 181)
        ..lineTo(520, 325)
        ..lineTo(110, 325)
        ..close(),
      shade(.22),
    );
    fill(
      Path()
        ..moveTo(60, 175)
        ..cubicTo(142, 159, 214, 205, 295, 211)
        ..cubicTo(361, 213, 404, 183, 510, 158)
        ..lineTo(536, 258)
        ..lineTo(300, 349)
        ..lineTo(56, 256)
        ..close(),
      shade(.43),
    );
    // 远林沿山坡渐变，近处只留几株层次分明的松树。
    for (var i = 0; i < 32; i++) {
      final x = 86.0 + 14 * i;
      final edge = ((x - 300) / 222).abs();
      _pine(canvas, x, 239 - 51 * edge, 17 + (i * 17 % 26) * edge, shade(.53));
    }
    fill(
      Path()
        ..moveTo(44, 179)
        ..cubicTo(154, 181, 206, 232, 295, 221)
        ..cubicTo(401, 213, 454, 183, 542, 173)
        ..lineTo(559, 345)
        ..lineTo(44, 345)
        ..close(),
      shade(.62),
    );
    fill(
      Path()
        ..moveTo(44, 196)
        ..cubicTo(170, 195, 246, 278, 325, 269)
        ..cubicTo(412, 249, 467, 196, 548, 202)
        ..lineTo(545, 350)
        ..lineTo(44, 350)
        ..close(),
      ink,
    );
    for (final (x, y, h) in [
      (115, 225, 92),
      (163, 240, 64),
      (198, 248, 41),
      (419, 248, 59),
      (470, 229, 115),
      (505, 235, 72),
      (79, 229, 64),
    ]) {
      _pine(canvas, x.toDouble(), y.toDouble(), h * (.75 + .25 * dawn), ink);
    }
    // 光沿小径落在书脊上。
    fill(
      Path()
        ..moveTo(305, 221)
        ..cubicTo(370, 229, 223, 244, 295, 258)
        ..cubicTo(396, 277, 300, 283, 321, 328)
        ..lineTo(280, 332)
        ..cubicTo(263, 288, 371, 282, 288, 265)
        ..cubicTo(207, 247, 357, 229, 305, 221)
        ..close(),
      paper,
    );
    for (final (x, y, r) in [
      (206, 238, 3),
      (218, 252, 2),
      (393, 253, 3),
      (402, 242, 2),
      (374, 266, 2),
    ]) {
      canvas.drawCircle(
        Offset(x.toDouble(), y.toDouble()),
        r.toDouble(),
        paint..color = colors.accent,
      );
    }
    canvas.restore();
    final wing = Paint()
      ..color = ink.withValues(alpha: dawn)
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 3;
    for (final (x, y, s) in [
      (196.0, 62.0, 1.0),
      (238.0, 43.0, .75),
      (257.0, 72.0, .52),
    ]) {
      canvas.save();
      canvas.translate(x + 54 * (dawn - 1) + 52 * chapter, y + 18 * (1 - dawn));
      canvas.scale(s, s * (.86 + .3 * math.cos(time * math.pi * 4)));
      canvas.drawPath(
        Path()
          ..moveTo(-14, -4)
          ..quadraticBezierTo(-4, -4, 0, 5)
          ..quadraticBezierTo(3, -6, 15, -9),
        wing,
      );
      canvas.restore();
    }
  }

  void _pine(Canvas canvas, double x, double y, double height, Color color) {
    canvas.save();
    canvas.translate(x, y);
    canvas.scale(height / 100);
    canvas.drawPath(
      Path()
        ..moveTo(0, -100)
        ..lineTo(14, -62)
        ..lineTo(7, -65)
        ..lineTo(20, -40)
        ..lineTo(10, -43)
        ..lineTo(25, -12)
        ..lineTo(4, -16)
        ..lineTo(4, 0)
        ..lineTo(-4, 0)
        ..lineTo(-4, -16)
        ..lineTo(-25, -12)
        ..lineTo(-10, -43)
        ..lineTo(-20, -40)
        ..lineTo(-7, -65)
        ..lineTo(-14, -62)
        ..close(),
      Paint()..color = color,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Landscape old) =>
      old.colors != colors ||
      old.night != night ||
      old.time != time ||
      old.chapter != chapter;
}
