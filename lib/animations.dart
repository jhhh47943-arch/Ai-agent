import 'package:flutter/material.dart';

class AppAnimations {
  static const Duration fast = Duration(milliseconds: 200);
  static const Duration normal = Duration(milliseconds: 350);
  static const Duration slow = Duration(milliseconds: 500);
  static const Duration pageTransition = Duration(milliseconds: 400);
  static const Duration staggerDelay = Duration(milliseconds: 60);
  static const Duration bouncePeriod = Duration(milliseconds: 800);

  static const Curve easeOut = Curves.easeOutCubic;
  static const Curve easeInOut = Curves.easeInOutCubic;
  static const Curve bouncy = Curves.elasticOut;
  static const Curve smooth = Curves.easeOutBack;
}

class SlideFadeTransition extends StatelessWidget {
  final Widget child;
  final int index;
  final AxisDirection direction;
  final Duration delay;

  const SlideFadeTransition({
    super.key,
    required this.child,
    this.index = 0,
    this.direction = AxisDirection.down,
    this.delay = Duration.zero,
  });

  @override
  Widget build(BuildContext context) {
    final offset = _getOffset();
    final totalDelay = delay + AppAnimations.staggerDelay * index;

    return TweenAnimationBuilder<double>(
      duration: AppAnimations.normal,
      curve: AppAnimations.smooth,
      tween: Tween(begin: 0.0, end: 1.0),
      builder: (context, value, _) {
        return Opacity(
          opacity: Curves.easeIn.transform(
            ((value * AppAnimations.normal.inMilliseconds - totalDelay.inMilliseconds).clamp(0, AppAnimations.normal.inMilliseconds)) / AppAnimations.normal.inMilliseconds,
          ),
          child: Transform.translate(
            offset: offset * (1 - value),
            child: child,
          ),
        );
      },
    );
  }

  Offset _getOffset() {
    switch (direction) {
      case AxisDirection.up:
        return const Offset(0, 30);
      case AxisDirection.down:
        return const Offset(0, -30);
      case AxisDirection.left:
        return const Offset(30, 0);
      case AxisDirection.right:
        return const Offset(-30, 0);
    }
  }
}

class ScaleFadeTransition extends StatelessWidget {
  final Widget child;
  final Duration delay;
  final int index;

  const ScaleFadeTransition({
    super.key,
    required this.child,
    this.delay = Duration.zero,
    this.index = 0,
  });

  @override
  Widget build(BuildContext context) {
    final totalDelay = delay + AppAnimations.staggerDelay * index;

    return TweenAnimationBuilder<double>(
      duration: AppAnimations.slow,
      curve: AppAnimations.bouncy,
      tween: Tween(begin: 0.0, end: 1.0),
      builder: (context, value, _) {
        final clamped = (value * AppAnimations.slow.inMilliseconds - totalDelay.inMilliseconds).clamp(0, AppAnimations.slow.inMilliseconds) / AppAnimations.slow.inMilliseconds;
        final curved = Curves.easeOut.transform(clamped);
        return Opacity(
          opacity: curved,
          child: Transform.scale(
            scale: 0.7 + 0.3 * curved,
            child: child,
          ),
        );
      },
    );
  }
}

class StaggeredListWrapper extends StatelessWidget {
  final List<Widget> children;
  final AxisDirection direction;

  const StaggeredListWrapper({
    super.key,
    required this.children,
    this.direction = AxisDirection.up,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: List.generate(children.length, (i) {
        return SlideFadeTransition(
          index: i,
          direction: direction,
          child: children[i],
        );
      }),
    );
  }
}

class PulsingGlow extends StatefulWidget {
  final Widget child;
  final Color glowColor;
  final double maxRadius;

  const PulsingGlow({
    super.key,
    required this.child,
    required this.glowColor,
    this.maxRadius = 8.0,
  });

  @override
  State<PulsingGlow> createState() => _PulsingGlowState();
}

class _PulsingGlowState extends State<PulsingGlow>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 2000),
      vsync: this,
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return Container(
          decoration: BoxDecoration(
            boxShadow: [
              BoxShadow(
                color: widget.glowColor.withOpacity(0.15 + 0.1 * _controller.value),
                blurRadius: widget.maxRadius * (0.7 + 0.3 * _controller.value),
                spreadRadius: 2 * _controller.value,
              ),
            ],
          ),
          child: widget.child,
        );
      },
    );
  }
}

class BouncingDots extends StatefulWidget {
  final Color color;
  final double size;

  const BouncingDots({
    super.key,
    this.color = Colors.indigoAccent,
    this.size = 8.0,
  });

  @override
  State<BouncingDots> createState() => _BouncingDotsState();
}

class _BouncingDotsState extends State<BouncingDots>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 1200),
      vsync: this,
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(3, (i) {
        final delay = i * 0.2;
        final value = ((_controller.value - delay) % 1.0).clamp(0.0, 1.0);
        final curved = Curves.easeOutBack.transform(
          (value < 0.5 ? value * 2 : 2 - value * 2),
        );

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: Transform.translate(
            offset: Offset(0, -6 * curved),
            child: Container(
              width: widget.size,
              height: widget.size,
              decoration: BoxDecoration(
                color: widget.color,
                shape: BoxShape.circle,
              ),
            ),
          ),
        );
      }),
    );
  }
}
