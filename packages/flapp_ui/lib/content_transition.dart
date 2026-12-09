import 'package:flutter/widgets.dart';

/// Cross fades and shifts adjacent content that already shares one page surface.
class SharedXContentTransition extends StatelessWidget {
  const SharedXContentTransition({
    super.key,
    required this.animation,
    required this.secondaryAnimation,
    required this.child,
  });

  final Animation<double> animation;
  final Animation<double> secondaryAnimation;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([animation, secondaryAnimation]),
    builder: (context, child) {
      final entering = Curves.easeInOutCubic.transform(animation.value);
      final leaving = Curves.easeInOutCubic.transform(secondaryAnimation.value);
      return Opacity(
        opacity: entering * (1 - leaving),
        child: FractionalTranslation(
          translation: Offset((1 - entering - leaving) * .08, 0),
          child: child,
        ),
      );
    },
    child: child,
  );
}
